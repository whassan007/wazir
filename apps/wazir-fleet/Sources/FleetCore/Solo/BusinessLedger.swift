import Foundation

/// Pure reporting over recorded missions. All periods are half-open: [start, end).
/// Spend, runs and completed run time belong to the run's start date (not prorated).
/// Accepted/discarded counts use updatedAt as a proxy for the latest verdict date:
/// Mission does not yet persist verdict history. Editing an accepted mission can move it
/// between reporting periods. Recorded costs are estimates; rehearsals incur no spend.
public enum BusinessLedger {
    public struct Totals: Sendable, Equatable {
        public var spendUSD: Double = 0
        public var missions: Int = 0
        public var runs: Int = 0
        public var accepted: Int = 0
        public var discarded: Int = 0
        public var runTime: TimeInterval = 0
        public var estimatedHoursSaved: Double = 0

        /// Only decided missions enter the denominator. Nil means no verdicts recorded.
        public var acceptanceRate: Double? {
            let decided = accepted + discarded
            return decided > 0 ? Double(accepted) / Double(decided) : nil
        }
    }

    public struct Breakdown: Sendable, Equatable, Identifiable {
        /// Client label or full project path; projects with equal names stay separate.
        public let id: String
        public let name: String
        public let totals: Totals
    }

    public struct Summary: Sendable, Equatable {
        public let period: DateInterval
        public let totals: Totals
        public let perClient: [Breakdown]
        public let perProject: [Breakdown]
        public let hoursSavedPerAcceptedMission: Double
    }

    /// A mission is active in the period if created, updated, or run during it.
    /// Estimated hours saved is accepted missions × the configurable planning assumption;
    /// it is not measured labour or billable time. Unfinished runs have no measured duration.
    public static func summarize(
        missions: [Mission], period: DateInterval, hoursSavedPerAcceptedMission: Double = 1.5
    ) -> Summary {
        let hours = nonnegativeFinite(hoursSavedPerAcceptedMission)
        var totals = Totals()
        var clients: [String: Totals] = [:]
        var projects: [String: Totals] = [:]
        for mission in missions {
            let runs = mission.runs.filter { contains($0.startedAt, in: period) }
            guard contains(mission.createdAt, in: period)
                    || contains(mission.updatedAt, in: period) || !runs.isEmpty else { continue }
            var row = Totals()
            row.missions = 1
            row.runs = runs.count
            row.spendUSD = runs.reduce(0) { $0 + recordedSpend(for: $1) }
            row.runTime = runs.reduce(0) { $0 + nonnegativeFinite($1.duration ?? 0) }
            if contains(mission.updatedAt, in: period) {
                row.accepted = mission.status == .accepted ? 1 : 0
                row.discarded = mission.status == .discarded ? 1 : 0
            }
            row.estimatedHoursSaved = Double(row.accepted) * hours
            add(row, to: &totals)
            add(row, to: &clients[clientLabel(mission.clientName), default: Totals()])
            add(row, to: &projects[mission.projectPath, default: Totals()])
        }
        return Summary(
            period: period, totals: totals,
            perClient: clients.map { Breakdown(id: $0.key, name: $0.key, totals: $0.value) }
                .sorted { $0.id < $1.id },
            perProject: projects.map {
                let name = URL(fileURLWithPath: $0.key).lastPathComponent
                return Breakdown(id: $0.key, name: name.isEmpty ? "No project" : name, totals: $0.value)
            }.sorted { $0.name == $1.name ? $0.id < $1.id : $0.name < $1.name },
            hoursSavedPerAcceptedMission: hours
        )
    }

    public static func clientLabel(_ client: String?) -> String {
        let label = client?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return label.isEmpty ? "No client" : label
    }

    public static func contains(_ date: Date, in period: DateInterval) -> Bool {
        date >= period.start && date < period.end
    }

    public static func recordedSpend(for run: Mission.RunRecord) -> Double {
        run.safetyMode == .rehearse ? 0 : nonnegativeFinite(run.estimatedCostUSD)
    }

    private static func nonnegativeFinite(_ value: Double) -> Double {
        value.isFinite ? max(0, value) : 0
    }

    private static func add(_ row: Totals, to total: inout Totals) {
        total.spendUSD += row.spendUSD
        total.missions += row.missions
        total.runs += row.runs
        total.accepted += row.accepted
        total.discarded += row.discarded
        total.runTime += row.runTime
        total.estimatedHoursSaved += row.estimatedHoursSaved
    }
}
