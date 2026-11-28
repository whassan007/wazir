import Foundation

// MARK: - Orchestration phase state machine
//
// A planner reply is an intermediate artifact. A run only reaches `.completed` after it has passed
// through scheduling, execution and verification, and the final answer has passed
// `PlannerResponseContract.finalAnswerViolation`. Returning JSON alone never completes a run.

public enum OrchestrationPhase: String, Codable, Sendable, CaseIterable {
    case planning = "PLANNING"
    case validating = "VALIDATING"
    case replanning = "REPLANNING"
    case scheduling = "SCHEDULING"
    case executing = "EXECUTING"
    case verifying = "VERIFYING"
    case critiquing = "CRITIQUING"
    case recovering = "RECOVERING"
    case completed = "COMPLETED"
    case failed = "FAILED"
    case cancelled = "CANCELLED"

    public var isTerminal: Bool { self == .completed || self == .failed || self == .cancelled }

    /// Allowed forward edges. Every non-terminal phase may also move to `.failed` or `.cancelled`.
    public var successors: Set<OrchestrationPhase> {
        let exits: Set<OrchestrationPhase> = [.failed, .cancelled]
        switch self {
        case .planning: return exits.union([.validating])
        case .validating: return exits.union([.scheduling, .replanning])
        case .replanning: return exits.union([.validating])
        case .scheduling: return exits.union([.executing])
        case .executing: return exits.union([.verifying, .recovering])
        case .recovering: return exits.union([.executing, .verifying, .critiquing])
        case .verifying: return exits.union([.critiquing, .recovering])
        case .critiquing: return exits.union([.verifying, .completed, .recovering])
        case .completed, .failed, .cancelled: return []
        }
    }
}

public struct OrchestrationPhaseMachine: Sendable, Equatable {
    public private(set) var phase: OrchestrationPhase = .planning
    public private(set) var history: [OrchestrationPhase] = [.planning]

    public init() {}

    public mutating func transition(to next: OrchestrationPhase) throws(FleetError) {
        guard phase.successors.contains(next) else {
            throw FleetError("Illegal orchestration transition \(phase.rawValue) → \(next.rawValue)")
        }
        phase = next
        history.append(next)
    }

    /// True only if the run actually dispatched work and verified it before completing.
    public var reachedCompletionLegitimately: Bool {
        phase == .completed && history.contains(.executing) && history.contains(.verifying)
    }
}

// MARK: - Response contract

public enum ResponseArtifactKind: String, Sendable, Equatable {
    case empty
    /// A task breakdown such as {"subtasks":[…]} or a DAG {"nodes":[…],"edges":[…]}.
    case taskDecomposition
    /// Anything else: the content the user actually asked for.
    case answer
}

/// Decides whether a model reply is a plan (intermediate) or an answer (deliverable), and normalizes
/// fenced or prose-wrapped JSON so every provider is held to the same contract.
public enum PlannerResponseContract {
    private static let planKeys: Set<String> = ["subtasks", "workstreams", "tasks", "steps", "plan", "items", "nodes"]
    private static let itemKeys: Set<String> = ["title", "name", "heading", "task", "description", "objective",
                                                "prompt", "instructions", "role"]

    /// Removes reasoning blocks and one surrounding Markdown code fence, if present.
    public static func normalize(_ reply: String) -> String {
        var text = ChatStreamParser.stripThinking(reply).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let firstNewline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: firstNewline)...])
            } else {
                text = String(text.dropFirst(3))
            }
            if let closing = text.range(of: "```", options: .backwards) {
                text = String(text[..<closing.lowerBound])
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    public static func classify(_ reply: String) -> ResponseArtifactKind {
        let text = normalize(reply)
        if text.isEmpty { return .empty }
        let visible = text.filter { !$0.isWhitespace }.count
        let candidates = AgentPrompts.extractBalancedJSON(in: text, openChar: "{", closeChar: "}")
            + AgentPrompts.extractBalancedJSON(in: text, openChar: "[", closeChar: "]")
        for candidate in candidates {
            // A small JSON example inside a long prose answer is still an answer.
            let share = Double(candidate.filter { !$0.isWhitespace }.count) / Double(max(1, visible))
            guard share >= 0.6 else { continue }
            if isPlanShaped(candidate) { return .taskDecomposition }
        }
        return .answer
    }

    /// Reason the text cannot be shown to the user as the run's result, or nil if it can.
    public static func finalAnswerViolation(_ text: String) -> String? {
        switch classify(text) {
        case .empty: return "final answer is empty"
        case .taskDecomposition: return "final answer is a task decomposition (planner JSON), not a result"
        case .answer: return nil
        }
    }

    private static func isPlanShaped(_ json: String) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { return false }
        if let dict = object as? [String: Any] {
            for key in planKeys {
                if let items = dict[key] as? [Any], itemsLookLikeTasks(items) { return true }
            }
            return false
        }
        if let items = object as? [Any] { return itemsLookLikeTasks(items) }
        return false
    }

    private static func itemsLookLikeTasks(_ items: [Any]) -> Bool {
        let dicts = items.compactMap { $0 as? [String: Any] }
        guard !dicts.isEmpty, dicts.count == items.count else { return false }
        return dicts.allSatisfy { !itemKeys.isDisjoint(with: $0.keys) }
    }
}

// MARK: - Repository grounding

/// A small, prompt-sized picture of the target repository so planners decompose against real paths.
public struct RepositoryContextSnapshot: Sendable, Equatable {
    public var rootPath: String
    public var branch: String
    public var commit: String
    /// Top-level files and directories (directories end with "/").
    public var topLevelEntries: [String]
    /// Second-level directories, e.g. "Sources/FleetCore/".
    public var nestedDirectories: [String]

    public init(rootPath: String, branch: String, commit: String, topLevelEntries: [String], nestedDirectories: [String]) {
        self.rootPath = rootPath
        self.branch = branch
        self.commit = commit
        self.topLevelEntries = topLevelEntries
        self.nestedDirectories = nestedDirectories
    }

    /// Captures the snapshot, or returns nil when `path` is not a git working tree.
    public static func capture(at path: String) async -> RepositoryContextSnapshot? {
        let fm = FileManager.default
        guard !path.isEmpty, path != "/", fm.fileExists(atPath: (path as NSString).appendingPathComponent(".git")) else {
            return nil
        }
        func git(_ args: [String]) async -> String {
            let out = try? await ProcessRunner.capture("/usr/bin/git", ["-C", path] + args, timeout: 5)
            return out?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        let branch = await git(["rev-parse", "--abbrev-ref", "HEAD"])
        let commit = await git(["rev-parse", "--short", "HEAD"])
        let skip: Set<String> = [".git", ".build", ".build-test", "node_modules", "build", "DerivedData", ".swiftpm"]
        func listing(_ dir: String) -> [String] {
            let names = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
            return names.filter { !skip.contains($0) && !$0.hasPrefix(".") }.sorted().map { name in
                var isDir: ObjCBool = false
                fm.fileExists(atPath: (dir as NSString).appendingPathComponent(name), isDirectory: &isDir)
                return isDir.boolValue ? name + "/" : name
            }
        }
        let top = listing(path)
        var nested: [String] = []
        for dir in top where dir.hasSuffix("/") {
            let sub = listing((path as NSString).appendingPathComponent(String(dir.dropLast())))
            nested += sub.filter { $0.hasSuffix("/") }.prefix(12).map { dir + $0 }
        }
        return RepositoryContextSnapshot(rootPath: path, branch: branch.isEmpty ? "unknown" : branch,
                                         commit: commit.isEmpty ? "unknown" : commit,
                                         topLevelEntries: Array(top.prefix(40)),
                                         nestedDirectories: Array(nested.prefix(60)))
    }

    /// The block injected into planner and worker prompts.
    public var promptBlock: String {
        """
        Target repository (inspected by Fleet, authoritative):
        - name: \((rootPath as NSString).lastPathComponent)
        - branch: \(branch) @ \(commit)
        - top level: \(topLevelEntries.joined(separator: ", "))
        - directories: \(nestedDirectories.joined(separator: ", "))
        Only reference paths that exist in this listing (new files must go under an existing directory). \
        Do not invent directories such as packages/ or src/ unless they are listed.
        """
    }

    /// Path-like references in `text` whose leading directory does not exist in the repository.
    public func ungroundedPaths(in text: String) -> [String] {
        let fm = FileManager.default
        let codeRoots: Set<String> = ["packages", "src", "lib", "libs", "apps", "app", "cmd", "internal", "pkg",
                                      "services", "modules", "sources", "tests", "test", "crates", "web", "server"]
        var out: [String] = []
        for match in text.matches(of: /[A-Za-z0-9_.\-]+(?:\/[A-Za-z0-9_.\-]+)+/) {
            var token = String(match.output)
            while token.hasSuffix(".") { token.removeLast() } // sentence punctuation
            let start = match.range.lowerBound
            if start > text.startIndex, ["/", ":", "@", "."].contains(text[text.index(before: start)]) { continue }
            let parts = token.split(separator: "/").map(String.init)
            guard let first = parts.first, !first.contains(".") else { continue } // domains, "./x", "../x"
            let looksLikePath = (parts.last?.contains(".") ?? false) || codeRoots.contains(first.lowercased()) || parts.count >= 3
            guard looksLikePath else { continue }
            let hasFileExtension = parts.last?.contains(".") ?? false
            let checkPath: String
            if parts.count >= 3 && hasFileExtension {
                // For nested file paths like `Sources/FleetCore/New.swift`, verify the parent directory exists.
                checkPath = parts.dropLast().joined(separator: "/")
            } else if parts.count >= 2 && !hasFileExtension {
                // For directory paths like `apps/minecraft/java`, verify the directory itself exists.
                checkPath = token
            } else {
                checkPath = first
            }
            let pathExists = fm.fileExists(atPath: (rootPath as NSString).appendingPathComponent(checkPath))
            if !pathExists, !out.contains(token) { out.append(token) }
        }
        return out
    }
}

// MARK: - Prompts that enforce the contract

public extension AgentPrompts {
    static func planner(goal: String, maxSubtasks: Int, repository: RepositoryContextSnapshot?) -> [ChatMessage] {
        guard let repository else { return planner(goal: goal, maxSubtasks: maxSubtasks) }
        var messages = planner(goal: goal, maxSubtasks: maxSubtasks)
        messages[0] = .system(messages[0].content + "\n\n" + repository.promptBlock)
        return messages
    }

    /// Bounded correction when the planner reply could not be used as an executable plan.
    static func plannerCorrection(problem: String) -> ChatMessage {
        .user("""
        Your reply could not be used as an executable plan: \(problem). \
        Reply again with only the JSON object {"subtasks":[{"title":"…","task":"…"}]}, no prose and no code fence.
        """)
    }

    static func worker(goal: String, subtask: Subtask, repository: RepositoryContextSnapshot?) -> [ChatMessage] {
        guard let repository else { return worker(goal: goal, subtask: subtask) }
        var messages = worker(goal: goal, subtask: subtask)
        messages[0] = .system(messages[0].content + "\n\n" + repository.promptBlock)
        return messages
    }

    /// Sent when a worker, synthesizer or critic replied with another plan instead of doing the work.
    static func executeNotPlanCorrection() -> ChatMessage {
        .user("You returned a task breakdown. Do not decompose further. Carry out the work yourself and reply with the actual result in prose or code.")
    }

    static let executionRule = "Never reply with a JSON task list or plan; deliver the result itself."
}
