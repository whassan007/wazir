import Foundation

/// The unit of work for a solo operator: a goal, its acceptance criteria, the runs that
/// pursued it, what it cost, and the operator's verdict.
public struct Mission: Codable, Sendable, Identifiable, Equatable, Hashable {
    public enum Status: String, Codable, Sendable, CaseIterable {
        case draft          // written, not started
        case running        // a run is in progress
        case needsApproval  // waiting on the operator to approve a plan or mutation
        case needsDecision  // a run failed or stalled and needs a recovery choice
        case readyForReview // a result exists and has not been accepted or discarded
        case accepted
        case discarded

        public var title: String {
            switch self {
            case .draft: "Draft"
            case .running: "Running"
            case .needsApproval: "Needs approval"
            case .needsDecision: "Needs a decision"
            case .readyForReview: "Ready to review"
            case .accepted: "Accepted"
            case .discarded: "Discarded"
            }
        }

        /// Whether the operator has to do something.
        public var needsOperator: Bool {
            self == .needsApproval || self == .needsDecision || self == .readyForReview
        }

        public var isOpen: Bool { self != .accepted && self != .discarded }
    }

    public struct RunRecord: Codable, Sendable, Equatable, Hashable, Identifiable {
        public var id: UUID
        public var startedAt: Date
        public var finishedAt: Date?
        public var safetyMode: SafetyMode
        public var tokens: Int
        public var estimatedCostUSD: Double
        public var modelsUsed: [String]
        public var machinesUsed: [String]
        public var outcomeSummary: String?
        public var failureReason: String?

        public init(id: UUID = UUID(), startedAt: Date = Date(), finishedAt: Date? = nil,
                    safetyMode: SafetyMode, tokens: Int = 0, estimatedCostUSD: Double = 0,
                    modelsUsed: [String] = [], machinesUsed: [String] = [],
                    outcomeSummary: String? = nil, failureReason: String? = nil) {
            self.id = id
            self.startedAt = startedAt
            self.finishedAt = finishedAt
            self.safetyMode = safetyMode
            self.tokens = tokens
            self.estimatedCostUSD = estimatedCostUSD
            self.modelsUsed = modelsUsed
            self.machinesUsed = machinesUsed
            self.outcomeSummary = outcomeSummary
            self.failureReason = failureReason
        }

        public var duration: TimeInterval? { finishedAt.map { $0.timeIntervalSince(startedAt) } }
    }

    public var id: UUID
    public var title: String
    public var goal: String
    public var acceptanceCriteria: [String]
    public var projectPath: String
    public var clientName: String?
    public var branch: String?
    public var status: Status
    public var createdAt: Date
    public var updatedAt: Date
    public var runs: [RunRecord]
    public var resultSummary: String?

    public init(id: UUID = UUID(), title: String, goal: String, acceptanceCriteria: [String] = [],
                projectPath: String, clientName: String? = nil, branch: String? = nil,
                status: Status = .draft, createdAt: Date = Date(), updatedAt: Date? = nil,
                runs: [RunRecord] = [], resultSummary: String? = nil) {
        self.id = id
        self.title = title
        self.goal = goal
        self.acceptanceCriteria = acceptanceCriteria
        self.projectPath = projectPath
        self.clientName = clientName
        self.branch = branch
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.runs = runs
        self.resultSummary = resultSummary
    }

    public var totalTokens: Int { runs.reduce(0) { $0 + $1.tokens } }
    public var totalCostUSD: Double { runs.reduce(0) { $0 + $1.estimatedCostUSD } }
    public var totalRunTime: TimeInterval { runs.compactMap(\.duration).reduce(0, +) }
    public var projectName: String { URL(fileURLWithPath: projectPath).lastPathComponent }

    /// A short title derived from a goal when the operator didn't give one.
    public static func suggestedTitle(for goal: String, maxLength: Int = 60) -> String {
        let firstLine = goal.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Untitled mission" }
        guard trimmed.count > maxLength else { return trimmed }
        let cut = trimmed.prefix(maxLength)
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > maxLength / 2 {
            return String(cut[..<space]) + "…"
        }
        return String(cut) + "…"
    }
}

/// Durable, crash-safe store of missions (one JSON file, written atomically).
/// Corrupt or unreadable files never trap: they are moved aside and an empty ledger starts.
public final class MissionLedger: @unchecked Sendable {
    public let fileURL: URL
    private let lock = NSLock()
    private var cache: [Mission]

    public init(directory: URL) {
        self.fileURL = directory.appendingPathComponent("missions.json")
        self.cache = MissionLedger.load(from: fileURL)
    }

    /// In-memory ledger for tests and previews.
    public init(inMemory missions: [Mission] = []) {
        self.fileURL = URL(fileURLWithPath: "/dev/null")
        self.cache = missions
        self.isInMemory = true
    }

    private var isInMemory = false

    public var all: [Mission] {
        lock.lock(); defer { lock.unlock() }
        return cache.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func missions(forProject path: String) -> [Mission] {
        all.filter { $0.projectPath == path }
    }

    public func mission(id: UUID) -> Mission? {
        lock.lock(); defer { lock.unlock() }
        return cache.first { $0.id == id }
    }

    @discardableResult
    public func upsert(_ mission: Mission) -> Mission {
        var m = mission
        m.updatedAt = Date()
        lock.lock()
        if let idx = cache.firstIndex(where: { $0.id == m.id }) {
            cache[idx] = m
        } else {
            cache.append(m)
        }
        let snapshot = cache
        lock.unlock()
        persist(snapshot)
        return m
    }

    public func delete(id: UUID) {
        lock.lock()
        cache.removeAll { $0.id == id }
        let snapshot = cache
        lock.unlock()
        persist(snapshot)
    }

    private func persist(_ missions: [Mission]) {
        guard !isInMemory else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(missions).write(to: fileURL, options: .atomic)
        } catch {
            // Persistence failure must not crash the UI; the in-memory copy stays authoritative.
        }
    }

    private static func load(from url: URL) -> [Mission] {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let missions = try? decoder.decode([Mission].self, from: data) {
            // De-duplicate by id without trapping (last write wins).
            var byID: [UUID: Mission] = [:]
            for m in missions { byID[m.id] = m }
            return Array(byID.values)
        }
        let aside = url.deletingLastPathComponent()
            .appendingPathComponent("missions.corrupt-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        return []
    }
}
