import Foundation

// MARK: - Stage execution interface

public enum ObjectiveStageRole: String, Codable, Sendable {
    case planner, worker, synthesizer, critic
}

public struct ObjectiveStageRequest: Sendable {
    public let stageID: String
    public let role: ObjectiveStageRole
    public let title: String
    public let messages: [ChatMessage]
    public let tokenBudget: Int
}

public struct ObjectiveStageOutput: Sendable, Equatable {
    public var text: String
    public var tokens: Int
    public var worker: String
    public var model: String
    public init(text: String, tokens: Int, worker: String, model: String) {
        self.text = text
        self.tokens = tokens
        self.worker = worker
        self.model = model
    }
}

public enum ObjectiveStageResult: Sendable, Equatable {
    case success(ObjectiveStageOutput)
    case workerUnavailable(String)
    case failed(String)
    case cancelled
}

public typealias ObjectiveStageExecutor = @Sendable (ObjectiveStageRequest) async -> ObjectiveStageResult

public enum ObjectiveRunEvent: Sendable {
    case updated(ObjectiveRunRecord)
    case planned([AgentPrompts.Subtask], firstIndex: Int, deterministic: Bool)
    case log(stageID: String, String)
}

public struct ObjectiveRunHooks: Sendable {
    public var events: @Sendable (ObjectiveRunEvent) async -> Void
    /// Called after the plan is built; false cancels the run.
    public var approvePlan: (@Sendable ([AgentPrompts.Subtask]) async -> Bool)?
    /// Bounded recovery for repository preflight failures. Returns a new path to try, or nil.
    public var recoverRepository: (@Sendable (PreflightResult) async -> String?)?
    /// Working-tree changes and tool runs Fleet itself observed (implementation objectives).
    public var collectExecutionEvidence: (@Sendable (ObjectiveContract) async -> (modifiedFiles: [String], tools: [ToolExecutionEvidence]))?
    /// True when the user cancelled or ended the loop.
    public var shouldStop: (@Sendable () async -> Bool)?

    public init(events: @escaping @Sendable (ObjectiveRunEvent) async -> Void = { _ in },
                approvePlan: (@Sendable ([AgentPrompts.Subtask]) async -> Bool)? = nil,
                recoverRepository: (@Sendable (PreflightResult) async -> String?)? = nil,
                collectExecutionEvidence: (@Sendable (ObjectiveContract) async -> (modifiedFiles: [String], tools: [ToolExecutionEvidence]))? = nil,
                shouldStop: (@Sendable () async -> Bool)? = nil) {
        self.events = events
        self.approvePlan = approvePlan
        self.recoverRepository = recoverRepository
        self.collectExecutionEvidence = collectExecutionEvidence
        self.shouldStop = shouldStop
    }
}

public struct ObjectiveRunConfiguration: Sendable {
    public var request: String
    public var requestedPath: String
    public var registeredProjects: [String]
    public var expectedCommit: String?
    public var budget: ExecutionBudget
    public var maxSubtasks: Int
    public var sequentialWorkers: Bool

    public init(request: String, requestedPath: String, registeredProjects: [String] = [], expectedCommit: String? = nil,
                budget: ExecutionBudget = ExecutionBudget(), maxSubtasks: Int = 4, sequentialWorkers: Bool = false) {
        self.request = request
        self.requestedPath = requestedPath
        self.registeredProjects = registeredProjects
        self.expectedCommit = expectedCommit
        self.budget = budget
        self.maxSubtasks = max(1, maxSubtasks)
        self.sequentialWorkers = sequentialWorkers
    }
}

// MARK: - Run record

public struct ObjectiveRunRecord: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var originalRequest: String
    public var kind: ObjectiveKind
    public var contract: ObjectiveContract?
    public var preflight: PreflightResult?
    public var inspectedFiles: [String]
    public var candidateFileCount: Int
    public var iterations: [IterationRecord]
    public var outcome: IntegrityOutcome
    public var stopReason: LoopStopReason?
    public var reason: String
    public var finalDeliverable: String?
    public var criticVerdictSummary: String
    public var verifierVerdictSummary: String
    public var blockers: [String]
    public var recoveryLog: [String]
    public var recoveryAttempts: Int
    public var tokensUsed: Int
    public var startedAt: Date
    public var updatedAt: Date
    public var finishedAt: Date?
    public var isActive: Bool
    public var ledger: ProjectContextLedger
    public var attribution: FailureAttribution

    public var projectKey: String { contract?.projectID ?? preflight?.profile?.projectID ?? "no-project" }
    public var latest: IterationRecord? { iterations.last }

    init(request: String, kind: ObjectiveKind) {
        id = UUID().uuidString
        originalRequest = request
        self.kind = kind
        inspectedFiles = []
        candidateFileCount = 0
        iterations = []
        outcome = .preparing
        reason = "running preflight"
        criticVerdictSummary = "—"
        verifierVerdictSummary = "—"
        blockers = []
        recoveryLog = []
        recoveryAttempts = 0
        tokensUsed = 0
        startedAt = Date()
        updatedAt = Date()
        isActive = true
        ledger = ProjectContextLedger(projectID: "no-project")
        attribution = .none
    }
}

// MARK: - Persistence

/// Project-scoped JSON persistence for objective runs and verified routing history.
public actor ObjectiveLoopStore {
    nonisolated public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public static var defaultStore: ObjectiveLoopStore {
        ObjectiveLoopStore(directory: FleetStorage.defaultDirectory.appendingPathComponent("objective-runs", isDirectory: true))
    }

    private func projectDir(_ key: String) -> URL {
        let safe = key.replacingOccurrences(of: "/", with: "_")
        return directory.appendingPathComponent(safe, isDirectory: true)
    }

    private func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    public func save(_ record: ObjectiveRunRecord) {
        let dir = projectDir(record.projectKey).appendingPathComponent("runs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? encoder().encode(record) else { return }
        try? data.write(to: dir.appendingPathComponent("\(record.id).json"), options: .atomic)
    }

    public func runs(projectKey: String) -> [ObjectiveRunRecord] {
        let dir = projectDir(projectKey).appendingPathComponent("runs", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder().decode(ObjectiveRunRecord.self, from: Data(contentsOf: $0)) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    public func allRuns() -> [ObjectiveRunRecord] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return dirs.flatMap { runs(projectKey: $0.lastPathComponent) }.sorted { $0.startedAt > $1.startedAt }
    }

    /// Call on launch: a run still marked active was interrupted by a restart. It is never resumed
    /// silently; resuming starts a new run that must pass preflight again.
    @discardableResult
    public func markInterruptedRuns() -> [ObjectiveRunRecord] {
        var out: [ObjectiveRunRecord] = []
        for var r in allRuns() where r.isActive {
            r.isActive = false
            r.outcome = .interrupted
            r.reason = "Fleet restarted during this run; resuming requires a new preflight"
            r.updatedAt = Date()
            r.finishedAt = Date()
            save(r)
            out.append(r)
        }
        return out
    }

    public func routingHistory(projectKey: String) -> VerifiedRoutingHistory {
        let url = projectDir(projectKey).appendingPathComponent("routing.json")
        return (try? decoder().decode(VerifiedRoutingHistory.self, from: Data(contentsOf: url))) ?? VerifiedRoutingHistory(projectID: projectKey)
    }

    public func saveRoutingHistory(_ h: VerifiedRoutingHistory) {
        let dir = projectDir(h.projectID)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? encoder().encode(h) else { return }
        try? data.write(to: dir.appendingPathComponent("routing.json"), options: .atomic)
    }
}

// MARK: - Prompts

public enum ObjectivePrompts {
    public static func reviewWorker(_ contract: ObjectiveContract, profile: RepositoryProfile, files: [InspectedFile]) -> [ChatMessage] {
        let blocks = files.map { f in
            "=== FILE \(f.path) (\(f.lineCount) lines, showing \(f.excerptLineCount)) ===\n\(f.excerpt)"
        }.joined(separator: "\n\n")
        return [
            .system("""
            You are a code reviewer in Fleet. Fleet has read the source below from \(profile.name) at commit \(profile.commit). \
            Review ONLY this code. Languages in this repository: \(profile.languageSummary). \
            Every finding must cite `path:line` using the line numbers shown, then state the defect and why it matters. \
            If these files have no defects, reply "No defects found" and list the files you checked. \
            Do not discuss technologies that are not in this code. Do not claim to have run commands or tests. \
            Never reply with a plan or a JSON task list.
            """),
            .user("\(contract.promptHeader)\n\nSource read by Fleet:\n\n\(blocks)"),
        ]
    }

    public static func worker(_ contract: ObjectiveContract, subtask: AgentPrompts.Subtask, repository: RepositoryContextSnapshot?,
                              priorOutput: String?) -> [ChatMessage] {
        var messages = AgentPrompts.worker(goal: contract.originalRequest, subtask: subtask, repository: repository)
        messages[1] = .user(contract.promptHeader + "\n\nYour subtask (\(subtask.title)): \(subtask.task)"
                            + (priorOutput.map { "\n\nPrior step output (unverified):\n\($0)" } ?? ""))
        return messages
    }

    public static func synthesizer(_ contract: ObjectiveContract, findings: [(String, String)], iteration: Int,
                                   remediation: [String], rejectedClaims: [String], previousDraft: String?) -> [ChatMessage] {
        let body = findings.map { "## \($0.0)\n\($0.1)" }.joined(separator: "\n\n")
        var user = "\(contract.promptHeader)\n\nFindings from the team:\n\n\(body)"
        if iteration > 1 {
            if !remediation.isEmpty { user += "\n\nRemaining work identified for this iteration:\n- " + remediation.joined(separator: "\n- ") }
            if let previousDraft { user += "\n\nPrevious draft (UNVERIFIED, keep only what the findings support):\n\(previousDraft.prefix(4000))" }
        }
        if !rejectedClaims.isEmpty {
            user += "\n\nRejected claims (verified false, do not repeat them):\n- " + rejectedClaims.prefix(20).joined(separator: "\n- ")
        }
        let reviewRule = contract.kind == .codeReview
            ? " Keep every `path:line` citation exactly as the findings give it. Do not add findings the team did not report."
            : ""
        return [.system("You are the synthesizer. Merge the findings into one deliverable that directly fulfils the original objective. Remove repetition; keep specifics." + reviewRule + " " + AgentPrompts.executionRule),
                .user(user)]
    }

    public static func critic(_ contract: ObjectiveContract, draft: String, verification: DeliverableVerification) -> [ChatMessage] {
        let criteria = contract.acceptanceCriteria.map { "- \($0.check.rawValue): \($0.text)" }.joined(separator: "\n")
        let gates = verification.violations.isEmpty ? "none" : verification.violations.map { "- \($0.gate.rawValue): \($0.detail)" }.joined(separator: "\n")
        let satisfied = verification.criteriaSatisfied.map(\.rawValue).joined(separator: ", ")
        return [
            .system("""
            You are the critic. Judge the draft ONLY against the original objective and the evidence Fleet verified. \
            Coherent or well-formatted text is not completion; an acknowledged limitation is a failure, not success. \
            Reply with one JSON object and nothing else:
            {"objective_status":"met|partially_met|unmet","execution_status":"executed|partial|not_executed|failed",\
            "evidence_status":"sufficient|insufficient|absent","project_context_valid":true,\
            "acceptance_criteria_satisfied":["<criterion id>"],"acceptance_criteria_outstanding":["<criterion id>"],\
            "verified_findings":["path:line summary"],"unsupported_claims":["..."],"blocking_conditions":["..."],\
            "remediation":["specific remaining work"],\
            "next_action":"COMPLETE|CONTINUE|RETRY_EXECUTION|REROUTE_WORKER|RECOVER_CONTEXT|REQUEST_USER_INPUT|BLOCK|FAIL",\
            "evidence_references":["path:line"]}
            Use COMPLETE only if the objective is met, execution happened, evidence is sufficient and nothing is outstanding.
            """),
            .user("""
            \(contract.promptHeader)

            Acceptance criteria:
            \(criteria)

            Fleet verification: verdict \(verification.verdict.rawValue); files inspected \(verification.filesInspected); \
            verified findings \(verification.verifiedFindings.count); criteria proven by Fleet: \(satisfied.isEmpty ? "none" : satisfied)
            Failed mandatory gates:
            \(gates)

            Draft:
            \(draft.prefix(8000))
            """),
        ]
    }

    public static func criticCorrection(_ reason: String) -> ChatMessage {
        .user("Your verdict was rejected: \(reason). Reply again with only the JSON object in the required schema.")
    }
}

// MARK: - Runner

public enum ObjectiveLoopRunner {
    public static func run(_ config: ObjectiveRunConfiguration, executor: @escaping ObjectiveStageExecutor,
                           hooks: ObjectiveRunHooks = ObjectiveRunHooks(), store: ObjectiveLoopStore? = nil) async -> ObjectiveRunRecord {
        let mentioned = RepositoryPreflight.mentionedProjects(in: config.request, registeredProjects: config.registeredProjects)
        let kind = ObjectiveKindClassifier.classify(config.request, mentionsRegisteredProject: !mentioned.isEmpty)
        var record = ObjectiveRunRecord(request: config.request, kind: kind)
        let started = Date()

        func publish() async {
            record.updatedAt = Date()
            await store?.save(record)
            await hooks.events(.updated(record))
        }
        func log(_ stage: String, _ text: String) async { await hooks.events(.log(stageID: stage, text)) }
        func finish(_ outcome: IntegrityOutcome, _ reason: String, stop: LoopStopReason? = nil) async -> ObjectiveRunRecord {
            record.outcome = outcome
            record.reason = reason
            record.stopReason = stop
            record.isActive = false
            record.finishedAt = Date()
            let last = record.latest
            record.attribution = LearningEligibilityPolicy.attribute(
                outcome: outcome,
                violations: (record.preflight?.violations ?? []) + (last?.verification.violations ?? []),
                criticMisclassified: last?.criticMisclassified ?? false)
            if outcome != .completed, outcome != .cancelled {
                record.ledger.quarantine(runID: record.id, reason: "\(outcome.rawValue): \(reason)")
            }
            if let store, let last {
                var history = await store.routingHistory(projectKey: record.projectKey)
                history.record(model: last.model, role: "synthesizer", outcome: outcome, attribution: record.attribution)
                if last.criticMisclassified, let criticModel = last.actions.first(where: { $0.hasPrefix("critic:") })?.dropFirst(7) {
                    history.record(model: String(criticModel), role: "critic", outcome: .failed, attribution: .criticMisclassification)
                }
                await store.saveRoutingHistory(history)
            }
            await publish()
            return record
        }
        func stopRequested() async -> Bool { await hooks.shouldStop?() ?? false }

        // 1. Preflight (with bounded recovery). No model is called until it passes.
        let requireRepo = kind.requiresRepository || !mentioned.isEmpty
        var preflight = await RepositoryPreflight.run(request: config.request, requestedPath: config.requestedPath,
                                                      registeredProjects: config.registeredProjects,
                                                      expectedCommit: config.expectedCommit, requireRepository: requireRepo)
        record.preflight = preflight
        if let from = preflight.recoveredFrom {
            record.recoveryLog.append("Resolved \(preflight.resolvedPath) from Fleet's registered projects (requested '\(from)')")
        }
        while !preflight.violations.isEmpty, preflight.violations.allSatisfy({ $0.gate.isRecoverableInfrastructure }),
              record.recoveryAttempts < config.budget.maxRecoveryAttempts, let recover = hooks.recoverRepository {
            record.recoveryAttempts += 1
            record.outcome = .recovering
            record.reason = "recovering repository access (attempt \(record.recoveryAttempts)/\(config.budget.maxRecoveryAttempts))"
            await publish()
            guard let newPath = await recover(preflight) else { break }
            record.recoveryLog.append("Recovery attempt \(record.recoveryAttempts): retrying preflight at \(newPath)")
            preflight = await RepositoryPreflight.run(request: config.request, requestedPath: newPath,
                                                      registeredProjects: config.registeredProjects,
                                                      expectedCommit: config.expectedCommit, requireRepository: requireRepo)
            record.preflight = preflight
        }
        if !preflight.violations.isEmpty {
            record.blockers = preflight.violations.map { "\($0.gate.rawValue): \($0.detail)" }
            let outcome = preflight.violations.map(\.gate.classification).contains(.invalid) ? IntegrityOutcome.invalid : .blocked
            return await finish(outcome, "preflight failed: \(record.blockers.joined(separator: "; "))", stop: .prerequisiteMissing)
        }
        let profile = preflight.profile
        let scope = profile.map { RepositoryPreflight.reviewScope(for: config.request, in: $0) } ?? []
        let contract = ObjectiveContract(originalRequest: config.request, kind: kind, profile: profile, reviewScope: scope,
                                         budget: config.budget)
        record.contract = contract
        record.ledger = ProjectContextLedger(projectID: contract.projectID)
        try? record.ledger.record(config.request, provenance: .userInstruction, runID: record.id, iteration: 0, projectID: contract.projectID)
        if let profile {
            let facts = ["Repository \(profile.name) at \(profile.branch)@\(profile.commit), \(profile.trackedFileCount) tracked files",
                         "Languages: \(profile.languageSummary)", "Technologies: \(profile.technologies.joined(separator: ", "))"]
            for f in facts { try? record.ledger.record(f, provenance: .verifiedRepositoryFact, runID: record.id, iteration: 0, projectID: contract.projectID) }
        }
        if let store {
            // Claims rejected in earlier runs of this project stay rejected.
            let prior = await store.runs(projectKey: contract.projectID).flatMap(\.ledger.rejectedClaims)
            for claim in Set(prior) {
                try? record.ledger.record(claim, provenance: .rejectedFinding, runID: record.id, iteration: 0, projectID: contract.projectID)
            }
        }
        let otherProjects = config.registeredProjects.filter { $0 != profile?.path }
        var toolEvidence = preflight.toolEvidence
        record.outcome = .running
        record.reason = "preflight passed"
        await publish()

        // 2. Evidence & plan
        var evidence: SourceEvidence?
        var subtasks: [AgentPrompts.Subtask] = []
        var reviewBatches: [[InspectedFile]] = []
        if kind == .codeReview, let profile {
            let (ev, tool) = await SourceEvidenceCollector.collect(profile: profile, scope: scope, budget: config.budget)
            if let tool { toolEvidence.append(tool) }
            evidence = ev
            record.inspectedFiles = ev.files.map(\.path)
            record.candidateFileCount = ev.candidateFileCount
            for f in ev.files {
                try? record.ledger.record("inspected \(f.path) sha256:\(f.sha256)", provenance: .executionEvidence,
                                          runID: record.id, iteration: 0, projectID: contract.projectID)
            }
            guard !ev.files.isEmpty else {
                record.blockers = ["zero_files_inspected: no reviewable source files in scope"]
                return await finish(.failed, "no reviewable source files in \(scope.isEmpty ? "the repository" : scope.joined(separator: ", "))",
                                    stop: .prerequisiteMissing)
            }
            reviewBatches = partition(ev.files, into: config.maxSubtasks)
            subtasks = reviewBatches.map { batch in
                AgentPrompts.Subtask(title: "Review " + commonDirectory(batch.map(\.path)),
                                     task: "Review " + batch.map(\.path).joined(separator: ", "))
            }
            await hooks.events(.planned(subtasks, firstIndex: 0, deterministic: true))
            await log("planner", "deterministic review partition: \(ev.files.count) files read by Fleet in \(subtasks.count) batches")
        } else {
            let snapshot: RepositoryContextSnapshot? = profile == nil ? nil : await RepositoryContextSnapshot.capture(at: profile?.path ?? "")
            var messages = AgentPrompts.planner(goal: contract.promptHeader, maxSubtasks: config.maxSubtasks, repository: snapshot)
            var planText = ""
            switch await executor(.init(stageID: "planner", role: .planner, title: "Planner", messages: messages, tokenBudget: 4096)) {
            case .success(let out):
                planText = out.text
                record.tokensUsed += out.tokens
            case .workerUnavailable(let why):
                record.blockers = ["worker_unavailable: \(why)"]
                return await finish(.blocked, "planner worker unavailable: \(why)", stop: .prerequisiteMissing)
            case .failed(let why):
                await log("planner", "planner failed (\(why)); using deterministic decomposition")
            case .cancelled:
                return await finish(.cancelled, "cancelled during planning", stop: .cancelled)
            }
            subtasks = AgentPrompts.parseSubtasks(planText, limit: config.maxSubtasks)
            let unknown = snapshot.map { s in s.ungroundedPaths(in: subtasks.map { "\($0.title) \($0.task)" }.joined(separator: "\n")) } ?? []
            if subtasks.isEmpty || !unknown.isEmpty, !planText.isEmpty {
                let issue = subtasks.isEmpty ? "no subtasks could be parsed" : "it references paths that do not exist: \(unknown.prefix(5).joined(separator: ", "))"
                await log("planner", "plan rejected (\(issue)); asking for one correction")
                messages += [ChatMessage(role: "assistant", content: planText), AgentPrompts.plannerCorrection(problem: issue)]
                if case .success(let out) = await executor(.init(stageID: "planner", role: .planner, title: "Planner", messages: messages, tokenBudget: 4096)) {
                    record.tokensUsed += out.tokens
                    let reparsed = AgentPrompts.parseSubtasks(out.text, limit: config.maxSubtasks)
                    let stillUnknown = snapshot.map { s in s.ungroundedPaths(in: reparsed.map { "\($0.title) \($0.task)" }.joined(separator: "\n")) } ?? []
                    subtasks = stillUnknown.isEmpty ? reparsed : []
                } else {
                    subtasks = []
                }
            }
            if subtasks.isEmpty {
                subtasks = AgentPrompts.deterministicDecompose(goal: config.request, limit: config.maxSubtasks)
                await log("planner", "using deterministic decomposition")
            }
            await hooks.events(.planned(subtasks, firstIndex: 0, deterministic: false))
        }
        if let approve = hooks.approvePlan, !(await approve(subtasks)) {
            return await finish(.cancelled, "plan not approved", stop: .cancelled)
        }

        // 3. Execute workers
        let snapshotForWorkers: RepositoryContextSnapshot? = (kind == .codeReview || profile == nil) ? nil
            : await RepositoryContextSnapshot.capture(at: profile?.path ?? "")
        func runWorkers(_ tasks: [AgentPrompts.Subtask], batches: [[InspectedFile]], firstIndex: Int) async -> (findings: [(String, String)], unavailable: [String], models: [String]) {
            func messages(_ i: Int, prior: String?) -> [ChatMessage] {
                if kind == .codeReview, let profile, i < batches.count {
                    return ObjectivePrompts.reviewWorker(contract, profile: profile, files: batches[i])
                }
                return ObjectivePrompts.worker(contract, subtask: tasks[i], repository: snapshotForWorkers, priorOutput: prior)
            }
            func runOne(_ i: Int, prior: String?) async -> (Int, ObjectiveStageResult, Int) {
                let id = "w\(firstIndex + i)"
                let base = messages(i, prior: prior)
                var tokens = 0
                var result = await executor(.init(stageID: id, role: .worker, title: tasks[i].title, messages: base, tokenBudget: 2048))
                if case .workerUnavailable = result {
                    // Bounded recovery: one re-dispatch; the executor may fail over to another worker.
                    result = await executor(.init(stageID: id, role: .worker, title: tasks[i].title, messages: base, tokenBudget: 2048))
                }
                if case .success(let out) = result, PlannerResponseContract.classify(out.text) == .taskDecomposition {
                    tokens += out.tokens
                    let retry = base + [ChatMessage(role: "assistant", content: out.text), AgentPrompts.executeNotPlanCorrection()]
                    result = await executor(.init(stageID: id, role: .worker, title: tasks[i].title, messages: retry, tokenBudget: 2048))
                    if case .success(let again) = result, PlannerResponseContract.classify(again.text) == .taskDecomposition {
                        result = .failed("returned a task breakdown twice instead of doing the work")
                    }
                }
                return (i, result, tokens)
            }
            var results: [(Int, ObjectiveStageResult, Int)] = []
            if config.sequentialWorkers {
                var prior: String?
                for i in tasks.indices {
                    let r = await runOne(i, prior: prior)
                    if case .success(let out) = r.1 { prior = out.text }
                    results.append(r)
                }
            } else {
                results = await withTaskGroup(of: (Int, ObjectiveStageResult, Int).self) { group in
                    for i in tasks.indices { group.addTask { await runOne(i, prior: nil) } }
                    var acc: [(Int, ObjectiveStageResult, Int)] = []
                    for await r in group { acc.append(r) }
                    return acc.sorted { $0.0 < $1.0 }
                }
            }
            var findings: [(String, String)] = [], unavailable: [String] = [], models: [String] = []
            for (i, r, extra) in results {
                record.tokensUsed += extra
                switch r {
                case .success(let out):
                    record.tokensUsed += out.tokens
                    findings.append((tasks[i].title, out.text))
                    models.append(out.model)
                    try? record.ledger.record(out.text, provenance: .modelHypothesis, runID: record.id,
                                              iteration: record.iterations.count + 1, projectID: contract.projectID)
                case .workerUnavailable(let why): unavailable.append("\(tasks[i].title): \(why)")
                case .failed(let why): await log("w\(firstIndex + i)", "failed: \(why)")
                case .cancelled: break
                }
            }
            return (findings, unavailable, models)
        }

        var (findings, unavailable, _) = await runWorkers(subtasks, batches: reviewBatches, firstIndex: 0)
        if await stopRequested() { return await finish(.cancelled, "cancelled by user", stop: .cancelled) }
        if findings.isEmpty {
            if !unavailable.isEmpty {
                record.blockers = unavailable.map { "worker_unavailable: \($0)" }
                return await finish(.blocked, "no worker was available after bounded recovery", stop: .prerequisiteMissing)
            }
            record.blockers = ["no_execution_evidence: every worker failed"]
            return await finish(.failed, "every worker failed, so there was nothing to verify", stop: .prerequisiteMissing)
        }
        if !unavailable.isEmpty {
            record.recoveryLog.append("Workers unavailable after recovery: \(unavailable.joined(separator: "; "))")
        }

        // 4. Iterate: synthesize → verify (deterministic) → critic (typed) → adjudicate
        var remediation: [String] = []
        var previousDraft: String?
        var nextWorkerIndex = subtasks.count
        var foundSoFar = Set<String>()
        while true {
            let iteration = record.iterations.count + 1
            let iterStart = Date()
            var actions: [String] = []
            let rejected = record.ledger.rejectedClaims
            let synthMessages = ObjectivePrompts.synthesizer(contract, findings: findings, iteration: iteration,
                                                             remediation: remediation, rejectedClaims: rejected,
                                                             previousDraft: previousDraft)
            var draft = findings.map { "## \($0.0)\n\($0.1)" }.joined(separator: "\n\n")
            var worker = "fleet", model = "deterministic-merge"
            var iterTokens = 0
            switch await executor(.init(stageID: "synth", role: .synthesizer, title: "Synthesizer", messages: synthMessages, tokenBudget: 4096)) {
            case .success(let out):
                if PlannerResponseContract.classify(out.text) != .taskDecomposition { draft = out.text }
                worker = out.worker
                model = out.model
                iterTokens += out.tokens
                actions.append("synthesizer:\(out.model)")
            case .cancelled:
                return await finish(.cancelled, "cancelled by user", stop: .cancelled)
            case .workerUnavailable(let why), .failed(let why):
                actions.append("synthesizer failed (\(why)); merged worker findings deterministically")
            }

            var execModified: [String] = []
            if let collect = hooks.collectExecutionEvidence {
                let observed = await collect(contract)
                execModified = observed.modifiedFiles
                toolEvidence += observed.tools
                if !observed.tools.isEmpty { actions.append("observed \(observed.tools.count) tool run(s)") }
            }
            let inputs = VerificationInputs(contract: contract, profile: profile, evidence: evidence, toolEvidence: toolEvidence,
                                            rejectedClaims: rejected, otherProjectPaths: otherProjects, modifiedFiles: execModified)
            var verification = DeliverableVerifier.verify(draft, inputs)
            actions.append("verifier: \(verification.verdict.rawValue)")

            var criticResult = CriticParseResult.invalid(reason: "critic not run")
            var criticModel = ""
            var criticMessages = ObjectivePrompts.critic(contract, draft: draft, verification: verification)
            for attempt in 0..<2 {
                guard case .success(let out) = await executor(.init(stageID: "critic", role: .critic, title: "Critic", messages: criticMessages, tokenBudget: 2048)) else {
                    criticResult = .invalid(reason: "critic unavailable")
                    break
                }
                iterTokens += out.tokens
                criticModel = out.model
                criticResult = CriticVerdictParser.parse(out.text)
                guard let reason = criticResult.invalidReason, attempt == 0 else { break }
                criticMessages += [ChatMessage(role: "assistant", content: out.text), ObjectivePrompts.criticCorrection(reason)]
            }
            if !criticModel.isEmpty { actions.append("critic:\(criticModel)") }
            // A critic rewrite is only used if it also passes every deterministic check.
            if let revised = criticResult.verdict?.revisedAnswer?.trimmingCharacters(in: .whitespacesAndNewlines), !revised.isEmpty {
                let rv = DeliverableVerifier.verify(revised, inputs)
                if rv.violations.isEmpty && rv.criteriaSatisfied.count >= verification.criteriaSatisfied.count {
                    draft = revised
                    verification = rv
                }
            }
            record.tokensUsed += iterTokens
            let decision = CompletionAdjudicator.decide(contract: contract, verification: verification, critic: criticResult)

            // Rejected claims are remembered so they cannot silently return.
            var rejectedNow: [String] = verification.fabricatedReferences + verification.foreignProjectReferences
            for family in verification.unsupportedTechnologies {
                rejectedNow += DeliverableVerifier.technologyFamilies.first { $0.family == family }?.keywords.prefix(4).map { $0 } ?? []
            }
            for claim in rejectedNow {
                try? record.ledger.record(claim, provenance: .rejectedFinding, runID: record.id, iteration: iteration, projectID: contract.projectID)
            }
            if verification.violations.contains(where: { [.crossProjectContamination, .fabricatedSourceReferences, .unsupportedTechnology].contains($0.gate) }) {
                record.ledger.quarantine(runID: record.id, reason: "context integrity failure in iteration \(iteration)")
                // Rebuild authoritative context from verified repository facts only.
                if let profile {
                    try? record.ledger.record("Rebuilt from preflight: \(profile.name)@\(profile.commit); technologies \(profile.technologies.joined(separator: ", "))",
                                              provenance: .verifiedRepositoryFact, runID: record.id, iteration: iteration, projectID: contract.projectID)
                }
            }

            let objectiveComplete = decision.outcome == .completed
            var metrics = IterationMetrics.from(verification, tokens: iterTokens, duration: Date().timeIntervalSince(iterStart),
                                                objectiveComplete: objectiveComplete, tests: toolEvidence, previousFindings: foundSoFar)
            let current = Set(verification.verifiedFindings.map(\.fingerprint))
            let newFindings = current.subtracting(foundSoFar).count
            foundSoFar.formUnion(current)
            if let prev = record.latest?.metrics, prev.testsPassed > metrics.testsPassed {
                metrics.regressions = prev.testsPassed - metrics.testsPassed
            }
            let progress = record.latest.map { ProgressComparator.hasMeasurableProgress(from: $0.metrics, to: metrics, newFindings: newFindings) } ?? true
            let iterRecord = IterationRecord(
                number: iteration, startedAt: iterStart, finishedAt: Date(),
                promptVersion: String(PromptHashing.sha256(synthMessages.map(\.content).joined()).prefix(10)),
                promptExcerpt: String(synthMessages.last?.content.prefix(600) ?? ""),
                worker: worker, model: model, actions: actions,
                evidence: ["\(verification.filesInspected) files inspected", "\(verification.verifiedReferences.count) references verified",
                           "\(verification.verifiedFindings.count) grounded findings"] + toolEvidence.suffix(3).map { "ran: \($0.command) (exit \($0.exitCode))" },
                metrics: metrics, verification: verification, criticVerdict: criticResult.verdict,
                criticInvalidReason: criticResult.invalidReason, rejectedClaims: rejectedNow, outcome: decision.outcome,
                reason: decision.reason, deliverableExcerpt: String(draft.prefix(3000)),
                deliverableFingerprint: String(PromptHashing.sha256(draft).prefix(12)), measurableProgress: progress,
                criticMisclassified: decision.criticMisclassified)
            record.iterations.append(iterRecord)
            record.verifierVerdictSummary = verification.violations.isEmpty
                ? "PASSED · \(verification.criteriaSatisfied.count) criteria proven"
                : "\(verification.verdict.rawValue) · \(verification.violations.map(\.gate.rawValue).joined(separator: ", "))"
            record.criticVerdictSummary = criticResult.verdict.map { "\($0.nextAction.rawValue) · objective \($0.objectiveStatus)" }
                ?? "INVALID · \(criticResult.invalidReason ?? "")"
            record.blockers = verification.violations.map { "\($0.gate.rawValue): \($0.detail)" }
            if verification.violations.isEmpty { record.finalDeliverable = draft }
            record.reason = decision.reason
            await publish()

            // Terminal decisions
            if decision.outcome == .completed {
                var reason = decision.reason
                if kind == .codeReview {
                    // Never let a sampled review read as a full one.
                    let total = max(record.candidateFileCount, record.inspectedFiles.count)
                    reason += " · scope: \(record.inspectedFiles.count) of \(total) source files inspected"
                        + (record.inspectedFiles.count < total ? " (sampled review)" : "")
                }
                return await finish(.completed, reason, stop: .objectiveComplete)
            }
            if [.blocked, .failed, .invalid, .awaitingUser].contains(decision.outcome) {
                return await finish(decision.outcome, decision.reason,
                                    stop: decision.outcome == .awaitingUser ? .userAuthorizationRequired : .integrityGateFailed)
            }
            if decision.outcome == .recovering {
                return await finish(.blocked, "critic reports invalid project context; restart after preflight", stop: .prerequisiteMissing)
            }
            if let (stop, outcome, why) = LoopTerminationEngine.evaluate(history: record.iterations, budget: config.budget,
                                                                        tokensUsed: record.tokensUsed,
                                                                        elapsedSeconds: Date().timeIntervalSince(started)) {
                return await finish(outcome, why, stop: stop)
            }
            if await stopRequested() { return await finish(.cancelled, "loop ended by user", stop: .cancelled) }

            // Continue: carry forward remediation, never the previous answer as fact.
            record.outcome = .continuing
            await publish()
            remediation = criticResult.verdict?.remediation ?? ["Address: \(decision.reason)"]
            previousDraft = draft
            if kind == .codeReview, let profile, let current = evidence {
                let (more, tool) = await SourceEvidenceCollector.collect(profile: profile, scope: scope, budget: config.budget,
                                                                          excluding: current.inspectedPaths)
                if let tool { toolEvidence.append(tool) }
                if !more.files.isEmpty {
                    evidence?.files += more.files
                    record.inspectedFiles = evidence?.files.map(\.path) ?? []
                    let batches = partition(more.files, into: config.maxSubtasks)
                    let tasks = batches.map { AgentPrompts.Subtask(title: "Review " + commonDirectory($0.map(\.path)), task: "Review " + $0.map(\.path).joined(separator: ", ")) }
                    await hooks.events(.planned(tasks, firstIndex: nextWorkerIndex, deterministic: true))
                    let more = await runWorkers(tasks, batches: batches, firstIndex: nextWorkerIndex)
                    nextWorkerIndex += tasks.count
                    findings += more.findings
                    unavailable = more.unavailable
                }
            }
        }
    }

    static func partition(_ files: [InspectedFile], into n: Int) -> [[InspectedFile]] {
        let count = max(1, min(n, files.count))
        var out = Array(repeating: [InspectedFile](), count: count)
        for (i, f) in files.enumerated() { out[i % count].append(f) }
        return out.filter { !$0.isEmpty }
    }

    static func commonDirectory(_ paths: [String]) -> String {
        let dirs = paths.map { ($0 as NSString).deletingLastPathComponent }
        guard var prefix = dirs.first?.split(separator: "/").map(String.init) else { return "files" }
        for d in dirs.dropFirst() {
            let parts = d.split(separator: "/").map(String.init)
            prefix = Array(zip(prefix, parts).prefix { $0 == $1 }.map(\.0))
        }
        let shown = prefix.isEmpty ? "\(paths.count) files" : prefix.joined(separator: "/")
        return shown.count > 32 ? String(shown.suffix(32)) : shown
    }
}
