import FleetCore
import SwiftUI

/// Team destination ("Who's on your team and how good are they?").
/// Shows local machines and cloud specialists with availability, discovered models,
/// cost notes, and mission track records.
@MainActor
struct TeamView: View {
    @Environment(FleetStore.self) private var store

    private let gridColumns = [
        GridItem(.adaptive(minimum: 280), spacing: FleetTheme.Spacing.m)
    ]

    private var roster: [TeamMember] {
        store.teamRoster
    }

    private var localMachines: [TeamMember] {
        sortedMembers(roster.filter { $0.kind == .localMachine })
    }

    private var cloudSpecialists: [TeamMember] {
        sortedMembers(roster.filter { $0.kind == .cloudService })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FleetTheme.Spacing.l) {
                SimplePageHeader(
                    title: "Team",
                    subtitle: "Who's on your team and how good are they?"
                ) {
                    Button {
                        Task { await store.refreshAll() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .disabled(store.isRefreshing)
                    .help("Probe your machines and cloud specialists for current availability and models")
                    .accessibilityLabel("Refresh")
                }

                if roster.isEmpty {
                    emptyRosterState
                } else {
                    teamSection(
                        title: "Your machines",
                        members: localMachines,
                        emptyMessage: "No local machines configured yet."
                    )

                    teamSection(
                        title: "Cloud specialists",
                        members: cloudSpecialists,
                        emptyMessage: "No cloud specialists configured yet."
                    )
                }

                explainerCard
            }
            .frame(maxWidth: 960, alignment: .leading)
            .padding(FleetTheme.Spacing.page)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Sections

    private func teamSection(
        title: String,
        members: [TeamMember],
        emptyMessage: String
    ) -> some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.m) {
            HStack(alignment: .firstTextBaseline, spacing: FleetTheme.Spacing.s) {
                Text(title)
                    .font(FleetTheme.Typography.sectionTitle)

                let availableCount = members.filter(\.isAvailable).count
                if !members.isEmpty {
                    StatusBadge(
                        "\(availableCount) of \(members.count) available",
                        status: availableCount > 0 ? .ok : .neutral
                    )
                }
            }

            if members.isEmpty {
                FleetCard {
                    Text(emptyMessage)
                        .font(FleetTheme.Typography.content)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            } else {
                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: FleetTheme.Spacing.m) {
                    ForEach(members) { member in
                        TeamMemberCard(member: member)
                    }
                }
            }
        }
    }

    // MARK: - Empty State

    private var emptyRosterState: some View {
        FleetCard(padding: FleetTheme.Spacing.xl) {
            ContentUnavailableView {
                Label("No team members configured", systemImage: "person.3")
            } description: {
                Text("Add your local machines or connect cloud specialists in Settings, or refresh to scan for available members.")
                    .font(FleetTheme.Typography.content)
            } actions: {
                HStack(spacing: FleetTheme.Spacing.s) {
                    Button("Refresh") {
                        Task { await store.refreshAll() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isRefreshing)
                    .accessibilityLabel("Refresh")

                    SettingsLink {
                        Text("Open Settings")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Open Settings")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 220)
        }
    }

    // MARK: - Explainer

    private var explainerCard: some View {
        FleetCard {
            HStack(alignment: .firstTextBaseline, spacing: FleetTheme.Spacing.s) {
                Image(systemName: "info.circle")
                    .font(FleetTheme.Typography.content)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                Text("Local machines are free to run. Cloud specialists cost money per use; Fleet tracks it in Business.")
                    .font(FleetTheme.Typography.content)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Sorting

    private func sortedMembers(_ members: [TeamMember]) -> [TeamMember] {
        members.enumerated().sorted { lhs, rhs in
            if lhs.element.isAvailable != rhs.element.isAvailable {
                return lhs.element.isAvailable && !rhs.element.isAvailable
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
}

// MARK: - Team Member Card

@MainActor
private struct TeamMemberCard: View {
    let member: TeamMember
    @State private var showAllModels = false

    private var availabilityBadge: StatusBadge {
        if member.isAvailable {
            StatusBadge("Available", status: .ok)
        } else {
            StatusBadge("Offline", status: .neutral)
        }
    }

    private var topModelsSummary: String {
        guard !member.models.isEmpty else {
            return "No models discovered"
        }
        let topThree = Array(member.models.prefix(3))
        let extraCount = max(0, member.models.count - topThree.count)
        let joined = topThree.joined(separator: ", ")
        if extraCount > 0 {
            return "\(joined) (+\(extraCount) more)"
        }
        return joined
    }

    private var reportCardText: String {
        guard let card = member.reportCard, card.runs > 0 else {
            return "No track record yet"
        }
        let runsLabel = "\(card.runs) \(card.runs == 1 ? "run" : "runs")"
        let acceptancePct = Int(((card.acceptanceRate ?? 0) * 100).rounded())
        let acceptedLabel = "\(acceptancePct)% accepted"
        let costLabel = "avg \(FleetFormat.usd(card.avgCostUSD))"

        var parts = [runsLabel, acceptedLabel, costLabel]
        if let duration = card.avgDurationSeconds {
            parts.append("avg \(FleetFormat.duration(duration))")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        FleetCard {
            HStack(alignment: .firstTextBaseline, spacing: FleetTheme.Spacing.s) {
                Image(systemName: member.kind == .localMachine ? "desktopcomputer" : "cloud")
                    .font(FleetTheme.Typography.content)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                Text(member.displayName)
                    .font(FleetTheme.Typography.cardTitle)
                    .lineLimit(1)

                Spacer(minLength: FleetTheme.Spacing.xs)

                availabilityBadge
            }

            Text(member.costNote)
                .font(FleetTheme.Typography.content)
                .foregroundStyle(.secondary)

            HStack(alignment: .firstTextBaseline, spacing: FleetTheme.Spacing.s) {
                Text(topModelsSummary)
                    .font(FleetTheme.Typography.content)
                    .foregroundStyle(member.models.isEmpty ? .tertiary : .primary)
                    .lineLimit(2)

                Spacer(minLength: FleetTheme.Spacing.xs)

                if !member.models.isEmpty {
                    Button("All models") {
                        showAllModels = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("All models for \(member.displayName)")
                    .popover(isPresented: $showAllModels, arrowEdge: .bottom) {
                        allModelsPopover
                    }
                }
            }

            Divider()

            Text(reportCardText)
                .font(FleetTheme.Typography.content)
                .foregroundStyle(member.reportCard == nil ? .secondary : .primary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        let availability = member.isAvailable ? "Available" : "Offline"
        return "\(member.displayName), \(availability). \(member.costNote). Models: \(topModelsSummary). Track record: \(reportCardText)."
    }

    private var allModelsPopover: some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(member.displayName)
                    .font(FleetTheme.Typography.cardTitle)
                Spacer()
                Text("\(member.models.count) \(member.models.count == 1 ? "model" : "models")")
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                    ForEach(Array(member.models.enumerated()), id: \.offset) { _, modelName in
                        Text(modelName)
                            .font(FleetTheme.Typography.content.monospaced())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 2)
                    }
                }
            }
            .frame(maxHeight: 260)
        }
        .padding(FleetTheme.Spacing.l)
        .frame(minWidth: 260, idealWidth: 320, maxWidth: 400)
    }
}
