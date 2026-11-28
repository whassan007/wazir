import FleetCore
import Foundation

/// `fleet objective` — runs an objective through the same ObjectiveLoopRunner the app uses,
/// against a real OpenAI-compatible model endpoint (LM Studio, Ollama, MLX).
///
///   fleet objective --repo <path> --model <id> [--base <url>] [--max-iterations N] [--max-files N]
///                   [--registered <path,path>] [--no-think] [--json] "<request>"
enum ObjectiveCommand {
    static func run(_ args: [String]) async -> Int32 {
        var repo = FileManager.default.currentDirectoryPath
        var model = ""
        var base = "http://127.0.0.1:1234"
        var maxIterations = 2
        var maxFiles = 12
        var registered: [String] = []
        var json = false
        var noThink = false
        var words: [String] = []
        var i = 0
        func value() -> String? {
            i += 1
            return i < args.count ? args[i] : nil
        }
        while i < args.count {
            switch args[i] {
            case "--repo": repo = value() ?? repo
            case "--model": model = value() ?? model
            case "--base": base = value() ?? base
            case "--max-iterations": maxIterations = Int(value() ?? "") ?? maxIterations
            case "--max-files": maxFiles = Int(value() ?? "") ?? maxFiles
            case "--registered": registered = (value() ?? "").split(separator: ",").map(String.init)
            case "--json": json = true
            case "--no-think": noThink = true
            default: words.append(args[i])
            }
            i += 1
        }
        let request = words.joined(separator: " ")
        guard !request.isEmpty, !model.isEmpty, let baseURL = URL(string: base) else {
            FileHandle.standardError.write(Data("usage: fleet objective --repo <path> --model <id> [--base <url>] \"<request>\"\n".utf8))
            return 2
        }
        let client = ChatClient()
        let modelID = model
        let disableThinking = noThink
        let executor: ObjectiveStageExecutor = { req in
            var content = "", reasoning = "", tokens = 0 // reasoning kept only for diagnostics
            do {
                for try await event in client.stream(base: baseURL, model: modelID, messages: req.messages,
                                                     maxTokens: req.tokenBudget, temperature: 0.2,
                                                     reasoningEffort: disableThinking ? "none" : nil) {
                    switch event {
                    case .content(let s): content += s
                    case .reasoning(let r): reasoning += r
                    case .usage(let p, let c): tokens = p + c
                    }
                }
            } catch {
                let message = String(describing: error)
                let lower = message.lowercased()
                if ["connect", "refused", "timed out", "offline", "unreachable", "404", "failed to load model", "no models loaded"].contains(where: lower.contains) {
                    return .workerUnavailable(message)
                }
                return .failed(message)
            }
            // Reasoning text is never promoted to a deliverable.
            let text = ChatStreamParser.stripThinking(content)
            guard !text.isEmpty else {
                return .failed(reasoning.isEmpty ? "model returned no text" : "model spent its budget on reasoning and returned no answer")
            }
            stderr("  [\(req.role.rawValue) \(req.stageID)] \(tokens) tok")
            return .success(.init(text: text, tokens: tokens, worker: baseURL.host ?? "local", model: modelID))
        }
        let hooks = ObjectiveRunHooks(events: { event in
            switch event {
            case .planned(let tasks, let first, let deterministic):
                stderr("plan (\(deterministic ? "deterministic" : "model")) from #\(first): " + tasks.map(\.title).joined(separator: " | "))
            case .log(let stage, let text): stderr("  \(stage): \(text)")
            case .updated(let r):
                if let it = r.latest, r.outcome != .running {
                    stderr("iteration \(it.number): verifier \(it.verification.verdict.rawValue), critic \(it.criticVerdict?.nextAction.rawValue ?? "INVALID") → \(r.outcome.rawValue)")
                }
            }
        })
        let budget = ExecutionBudget(maxIterations: maxIterations, maxFilesInspected: maxFiles)
        let config = ObjectiveRunConfiguration(request: request, requestedPath: repo, registeredProjects: registered,
                                               budget: budget, maxSubtasks: 3)
        stderr("objective: starting preflight for \(repo)")
        let record = await ObjectiveLoopRunner.run(config, executor: executor, hooks: hooks, store: .defaultStore)
        stderr("objective: run finished (\(record.outcome.rawValue))")
        if json {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            enc.dateEncodingStrategy = .iso8601
            if let data = try? enc.encode(record), let s = String(data: data, encoding: .utf8) { print(s) }
        } else {
            print(report(record))
        }
        return record.outcome == .completed ? 0 : 1
    }

    static func stderr(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

    static func report(_ r: ObjectiveRunRecord) -> String {
        var out = ["OUTCOME: \(r.outcome.rawValue)", "REASON: \(r.reason)", "REQUEST: \(r.originalRequest)", "TYPE: \(r.kind.displayName)"]
        if let p = r.preflight {
            out.append("REPOSITORY: \(p.resolvedPath)" + (p.recoveredFrom.map { " (recovered from '\($0)')" } ?? ""))
            if let prof = p.profile {
                out.append("COMMIT: \(prof.branch) @ \(prof.commit) · \(prof.trackedFileCount) tracked files")
                out.append("LANGUAGES: \(prof.languageSummary)")
                out.append("TECHNOLOGIES: \(prof.technologies.joined(separator: ", "))")
            }
            for v in p.violations { out.append("PREFLIGHT GATE: \(v.gate.rawValue) — \(v.detail)") }
        }
        if !r.inspectedFiles.isEmpty {
            out.append("INSPECTED (\(r.inspectedFiles.count) of \(max(r.candidateFileCount, r.inspectedFiles.count))): " + r.inspectedFiles.joined(separator: ", "))
        }
        for it in r.iterations {
            out.append("— iteration \(it.number) [\(it.outcome.rawValue)] \(it.reason)")
            out.append("  verifier: \(it.verification.verdict.rawValue); criteria proven: \(it.verification.criteriaSatisfied.map(\.rawValue).joined(separator: ", "))")
            out.append("  critic: \(it.criticVerdict.map { "\($0.nextAction.rawValue) (objective \($0.objectiveStatus))" } ?? "INVALID — \(it.criticInvalidReason ?? "")")")
            for v in it.verification.violations { out.append("  gate: \(v.gate.rawValue) — \(v.detail)") }
            for f in it.verification.verifiedFindings { out.append("  finding: \(f.fingerprint) \(f.summary)") }
            out.append("  progress: \(it.measurableProgress ? "measurable" : "none") · tokens \(it.metrics.tokensUsed)")
        }
        out.append("BLOCKERS: \(r.blockers.isEmpty ? "none" : r.blockers.joined(separator: "; "))")
        out.append("TOKENS: \(r.tokensUsed)")
        if let d = r.finalDeliverable { out.append("\nDELIVERABLE:\n\(d)") }
        return out.joined(separator: "\n")
    }
}
