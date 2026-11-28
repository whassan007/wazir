import AppKit
import FleetCore
import SwiftUI

/// Ambient menu bar "foreman" for the Simple interface (width 320).
/// Summarizes safety mode, missions needing the operator, running missions with progress,
/// today's spend, machines online, and quick actions.
struct SimpleMenuBarView: View {
    @Environment(FleetStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    private var needsYouMissions: [Mission] {
        store.missionsNeedingOperator
    }

    private var runningMissions: [Mission] {
        store.missions.filter { $0.status == .running }
    }

    private var spendTodayUSD: Double {
        let calendar = Calendar.current
        return store.missions
            .flatMap(\.runs)
            .filter { calendar.isDateInToday($0.startedAt) }
            .reduce(0) { $0 + $1.estimatedCostUSD }
    }

    private var onlineMachineCount: Int {
        store.state.onlineCount
    }

    private var totalMachineCount: Int {
        max(store.state.hostOrder.count, store.config.hosts.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.m) {
            headerSection

            Divider()

            if needsYouMissions.isEmpty && runningMissions.isEmpty {
                emptyStateSection
            } else {
                needsYouSection

                if !runningMissions.isEmpty {
                    Divider()
                    runningSection
                }
            }

            Divider()

            metricsSection

            Divider()

            actionsSection
        }
        .padding(FleetTheme.Spacing.m)
        .frame(width: 320)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .center, spacing: FleetTheme.Spacing.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Fleet")
                    .font(FleetTheme.Typography.sectionTitle)
                Text(store.activeProjectName)
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            StatusBadge(
                store.safetyMode.title,
                status: store.safetyMode.themeStatus,
                systemImage: store.safetyMode.systemImage
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Fleet, project \(store.activeProjectName), safety mode \(store.safetyMode.title)")
    }

    // MARK: - Empty State

    private var emptyStateSection: some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
            HStack {
                Text("Needs you")
                    .font(FleetTheme.Typography.cardTitle)
                Spacer()
                StatusBadge("0 waiting", status: .ok)
            }

            ContentUnavailableView {
                Label("Nothing needs you", systemImage: "checkmark.circle")
            } description: {
                Text("No missions are waiting on your approval or running right now.")
            } actions: {
                Button("New Mission…") {
                    openNewMission()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityLabel("New Mission")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, FleetTheme.Spacing.xs)
        }
    }

    // MARK: - Needs You

    private var needsYouSection: some View {
        let items = Array(needsYouMissions.prefix(3))
        return VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
            HStack {
                Text("Needs you")
                    .font(FleetTheme.Typography.cardTitle)
                Spacer()
                StatusBadge(
                    needsYouMissions.isEmpty ? "All clear" : "\(needsYouMissions.count)",
                    status: needsYouMissions.isEmpty ? .ok : .attention
                )
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Needs you, \(needsYouMissions.count) missions")

            if items.isEmpty {
                Text("Nothing waiting on your review right now.")
                    .font(FleetTheme.Typography.content)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                    ForEach(items) { mission in
                        needsYouRow(mission)
                    }
                }

                if needsYouMissions.count > 3 {
                    let extraCount = needsYouMissions.count - 3
                    Button {
                        openToday(selecting: nil)
                    } label: {
                        Text("See \(extraCount) more in Today…")
                            .font(FleetTheme.Typography.meta.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("See \(extraCount) more missions needing you in Today")
                }
            }
        }
    }

    private func needsYouRow(_ mission: Mission) -> some View {
        Button {
            openToday(selecting: mission.id)
        } label: {
            FleetCard(padding: FleetTheme.Spacing.s) {
                HStack(alignment: .top, spacing: FleetTheme.Spacing.s) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mission.title)
                            .font(FleetTheme.Typography.content.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(missionSubtitle(for: mission))
                            .font(FleetTheme.Typography.meta)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: FleetTheme.Spacing.xs)
                    StatusBadge(
                        mission.status.title,
                        status: themeStatus(for: mission.status)
                    )
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: FleetTheme.Radius.card))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(mission.title), \(mission.status.title)")
        .accessibilityHint("Opens this mission in Today")
    }

    // MARK: - Running Missions

    private var runningSection: some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
            HStack {
                Text("Running")
                    .font(FleetTheme.Typography.cardTitle)
                Spacer()
                StatusBadge("\(runningMissions.count) active", status: .running)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Running missions, \(runningMissions.count) active")

            VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                ForEach(runningMissions.prefix(3)) { mission in
                    runningRow(mission)
                }
            }
        }
    }

    private func runningRow(_ mission: Mission) -> some View {
        let progress = runningProgress(for: mission)
        return Button {
            openMission(mission.id)
        } label: {
            FleetCard(padding: FleetTheme.Spacing.s) {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                    HStack(spacing: FleetTheme.Spacing.s) {
                        Text(mission.title)
                            .font(FleetTheme.Typography.content.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: FleetTheme.Spacing.xs)
                        Text(progress.label)
                            .font(FleetTheme.Typography.meta.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: progress.fraction)
                        .progressViewStyle(.linear)
                        .tint(FleetTheme.Status.running.color)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: FleetTheme.Radius.card))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(mission.title), running, \(progress.label)")
        .accessibilityHint("Opens this mission in Fleet")
    }

    private func runningProgress(for mission: Mission) -> (fraction: Double, label: String) {
        if mission.id == store.activeMissionID {
            let quantification = store.flowLiveMode
                ? store.flowLive.progressQuantification
                : store.flowDemo.progressQuantification
            let clamped = min(1.0, max(0.05, quantification.fractionComplete))
            let pct = quantification.percentComplete
            let label = pct > 0 ? "\(pct)%" : "Starting…"
            return (clamped, label)
        }
        if let startedAt = mission.runs.last?.startedAt {
            let elapsed = max(0, Date().timeIntervalSince(startedAt))
            return (0.15, FleetFormat.duration(elapsed))
        }
        return (0.1, "In progress")
    }

    // MARK: - Metrics (Spend Today & Machines Online)

    private var metricsSection: some View {
        HStack(spacing: FleetTheme.Spacing.s) {
            FleetCard(padding: FleetTheme.Spacing.s) {
                Text("Spend today")
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)
                Text(FleetFormat.usd(spendTodayUSD))
                    .font(FleetTheme.Typography.content.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Spend today, \(FleetFormat.usd(spendTodayUSD))")

            FleetCard(padding: FleetTheme.Spacing.s) {
                Text("Machines online")
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)
                HStack(spacing: FleetTheme.Spacing.xs) {
                    Image(systemName: onlineMachineCount > 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(FleetTheme.Typography.meta)
                        .foregroundStyle(onlineMachineCount > 0 ? FleetTheme.Status.ok.color : FleetTheme.Status.warning.color)
                    Text(machinesOnlineText)
                        .font(FleetTheme.Typography.content.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Machines online, \(machinesOnlineText)")
        }
    }

    private var machinesOnlineText: String {
        if totalMachineCount > 0 {
            return "\(onlineMachineCount) of \(totalMachineCount)"
        }
        return "\(onlineMachineCount)"
    }

    // MARK: - Actions

    private var actionsSection: some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
            Button {
                openNewMission()
            } label: {
                Label("New Mission…", systemImage: "plus")
                    .font(FleetTheme.Typography.content.weight(.medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .accessibilityLabel("New Mission")

            HStack(spacing: FleetTheme.Spacing.s) {
                Button("Open Fleet") {
                    showMainWindow()
                }
                .accessibilityLabel("Open Fleet")

                SettingsLink {
                    Text("Settings…")
                }
                .accessibilityLabel("Settings")

                Spacer()

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .accessibilityLabel("Quit Fleet")
            }
            .controlSize(.small)
        }
    }

    // MARK: - Helpers

    private func missionSubtitle(for mission: Mission) -> String {
        if let client = mission.clientName?.trimmingCharacters(in: .whitespacesAndNewlines), !client.isEmpty {
            return "\(client) · \(mission.projectName)"
        }
        return mission.projectName.isEmpty ? store.activeProjectName : mission.projectName
    }

    private func themeStatus(for status: Mission.Status) -> FleetTheme.Status {
        switch status {
        case .draft: .neutral
        case .running: .running
        case .needsApproval: .attention
        case .needsDecision: .failure
        case .readyForReview: .warning
        case .accepted: .ok
        case .discarded: .neutral
        }
    }

    private func openToday(selecting missionID: UUID?) {
        store.simpleSelection = .today
        if let missionID {
            store.selectedMissionID = missionID
        }
        showMainWindow()
    }

    private func openMission(_ missionID: UUID) {
        store.simpleSelection = .missions
        store.selectedMissionID = missionID
        showMainWindow()
    }

    private func openNewMission() {
        store.showNewMissionSheet = true
        showMainWindow()
    }

    private func showMainWindow() {
        openWindow(id: "main")
        NSApp.activate()
    }
}
