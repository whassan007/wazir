import Foundation

public struct TeamMember: Identifiable, Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case localMachine
        case cloudService
    }

    public var id: String
    public var displayName: String
    public var kind: Kind
    public var isAvailable: Bool
    public var models: [String]
    public var costNote: String
    public var reportCard: ReportCard?

    public init(id: String, displayName: String, kind: Kind, isAvailable: Bool,
                models: [String], costNote: String, reportCard: ReportCard? = nil) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
        self.isAvailable = isAvailable
        self.models = models
        self.costNote = costNote
        self.reportCard = reportCard
    }
}

/// Run-level results across all projects. Cost is the whole participating run's estimated
/// cost, not a per-member allocation; durations average only finished, valid intervals.
public struct ReportCard: Sendable, Equatable {
    public var runs: Int
    public var accepted: Int
    public var avgCostUSD: Double
    public var avgDurationSeconds: Double?

    public var acceptanceRate: Double? {
        runs > 0 ? Double(accepted) / Double(runs) : nil
    }

    public init(runs: Int, accepted: Int, avgCostUSD: Double, avgDurationSeconds: Double?) {
        self.runs = max(0, runs)
        self.accepted = min(max(0, accepted), max(0, runs))
        self.avgCostUSD = avgCostUSD.isFinite ? max(0, avgCostUSD) : 0
        self.avgDurationSeconds = avgDurationSeconds.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }
}

/// Pure projection of inventory and mission history, with no storage or UI dependencies.
public enum TeamRosterBuilder {
    public static func build(members: [TeamMember], missions: [Mission]) -> [TeamMember] {
        members.map { member in
            var result = member
            result.reportCard = reportCard(for: member, missions: missions)
            return result
        }
    }

    /// Machines require an explicit machine match: sharing a model doesn't prove that
    /// a particular machine did the work. Cloud services can also match discovered models.
    /// Each matching run counts once, even when several of its models match. Only the
    /// final array entry in an accepted mission earns acceptance credit. Unreviewed and
    /// unfinished runs remain in the denominator; rehearsal runs are included too.
    public static func reportCard(for member: TeamMember, missions: [Mission],
                                  machineAliases: [String] = [], modelAliases: [String] = []) -> ReportCard? {
        let machineNames = normalized([member.id, member.displayName] + machineAliases)
        let modelNames: Set<String> = member.kind == .cloudService ? normalized(member.models + modelAliases) : []
        var runs = 0
        var accepted = 0
        var averageCost = 0.0
        var averageDuration = 0.0
        var durationCount = 0

        for mission in missions {
            for (index, run) in mission.runs.enumerated() {
                let matchesMachine = !machineNames.isDisjoint(with: normalized(run.machinesUsed))
                let matchesModel = !modelNames.isDisjoint(with: normalized(run.modelsUsed))
                guard matchesMachine || matchesModel else { continue }
                runs += 1
                if mission.status == .accepted && index == mission.runs.count - 1 {
                    accepted += 1
                }
                let cost = run.estimatedCostUSD.isFinite ? max(0, run.estimatedCostUSD) : 0
                averageCost += (cost - averageCost) / Double(runs)
                if let duration = run.duration, duration.isFinite, duration >= 0 {
                    durationCount += 1
                    averageDuration += (duration - averageDuration) / Double(durationCount)
                }
            }
        }

        guard runs > 0 else { return nil }
        return ReportCard(runs: runs, accepted: accepted, avgCostUSD: averageCost,
                          avgDurationSeconds: durationCount > 0 ? averageDuration : nil)
    }

    private static func normalized(_ values: [String]) -> Set<String> {
        Set(values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty })
    }
}
