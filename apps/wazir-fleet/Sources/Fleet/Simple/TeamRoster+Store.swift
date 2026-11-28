import FleetCore
import Foundation

extension FleetStore {
    var teamRoster: [TeamMember] {
        let machines = orderedHosts.map { config, state in
            let inventory = state.runtimes.values.flatMap(\.models).sorted {
                if $0.isLoaded != $1.isLoaded { return $0.isLoaded }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            var member = TeamMember(
                id: config.id, displayName: config.name, kind: .localMachine,
                isAvailable: state.reachability.isOnline,
                models: uniqueTeamModelNames(inventory.map(\.name)),
                costNote: "Free — runs on your hardware"
            )
            member.reportCard = TeamRosterBuilder.reportCard(
                for: member, missions: missions, machineAliases: config.aliases
            )
            return member
        }
        let services = orderedCloudServices.map { config, snapshot in
            let models = (snapshot?.discoveredModels ?? []).sorted {
                if $0.isActiveDefault != $1.isActiveDefault { return $0.isActiveDefault }
                return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
            }
            let budget = config.totalBudgetCeilingUSD
            var member = TeamMember(
                id: config.id, displayName: config.displayName, kind: .cloudService,
                isAvailable: config.enabled && snapshot?.isAuthenticated == true,
                models: uniqueTeamModelNames(models.map { $0.displayName.isEmpty ? $0.id : $0.displayName }),
                costNote: "Paid — \(FleetFormat.usd(budget.isFinite ? max(0, budget) : 0)) budget"
            )
            member.reportCard = TeamRosterBuilder.reportCard(
                for: member, missions: missions, modelAliases: models.map(\.id)
            )
            return member
        }
        return machines + services
    }

    private func uniqueTeamModelNames(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.compactMap { name in
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { return nil }
            return trimmed
        }
    }
}
