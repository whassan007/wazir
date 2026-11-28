import FleetCore
import SwiftUI

/// The Simple home screen answering "What needs me?".
/// Presents a quick mission composer, a ranked inbox of actionable mission cards,
/// ship readiness, and team machine health.
@MainActor
struct TodayView: View {
    @Environment(FleetStore.self) private var store
    @State private var quickGoalText: String = ""

    private var needsApprovalMissions: [Mission] {
        store.missions.filter { $0.status == .needsApproval }
    }

    private var needsDecisionMissions: [Mission] {
        store.missions.filter { $0.status == .needsDecision }
    }

    private var readyForReviewMissions: [Mission] {
        store.missions.filter { $0.status == .readyForReview }
    }

    private var runningMissions: [Mission] {
        store.missions.filter { $0.status == .running }
    }

    private var hasInboxItems: Bool {
        !needsApprovalMissions.isEmpty
            || !needsDecisionMissions.isEmpty
            || !readyForReviewMissions.isEmpty
            || !runningMissions.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FleetTheme.Spacing.l) {
                SimplePageHeader(
                    title: "Today",
                    subtitle: headerSubtitle
                )

                quickMissionPromptCard

                if hasInboxItems {
                    VStack(alignment: .leading, spacing: FleetTheme.Spacing.m) {
                        ForEach(needsApprovalMissions) { mission in
                            needsApprovalCard(for: mission)
                        }

                        ForEach(needsDecisionMissions) { mission in
                            needsDecisionCard(for: mission)
                        }

                        ForEach(readyForReviewMissions) { mission in
                            readyForReviewCard(for: mission)
                        }

                        ForEach(runningMissions) { mission in
                            runningMissionCard(for: mission)
                        }
                    }
                } else {
                    caughtUpEmptyState
                }

                if let snapshot = store.unifiedQualitySnapshot {
                    shipStatusCard(for: snapshot)
                }

                teamHealthCard
            }
            .frame(maxWidth: 900, alignment: .leading)
            .padding(FleetTheme.Spacing.page)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Header Subtitle

    private var headerSubtitle: String {
        let greeting = timeOfDayGreeting()
        let attentionCount = store.missionsNeedingOperator.count
        let runningCount = runningMissions.count

        let attentionPart: String = switch attentionCount {
        case 0: "Nothing waiting on you"
        case 1: "1 thing needs you"
        default: "\(attentionCount) things need you"
        }

        if runningCount > 0 {
            let runningPart = runningCount == 1 ? "1 mission running" : "\(runningCount) missions running"
            return "\(greeting) · \(attentionPart) · \(runningPart)"
        }
        return "\(greeting) · \(attentionPart)"
    }

    private func timeOfDayGreeting(for date: Date = Date()) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        default: return "Good evening"
        }
    }

    // MARK: - Quick Mission Prompt

    private var quickMissionPromptCard: some View {
        FleetCard {
            HStack(spacing: FleetTheme.Spacing.m) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Color.accentColor)
                    .font(FleetTheme.Typography.body)
                    .accessibilityHidden(true)

                TextField("What should your team do next?", text: $quickGoalText)
                    .textFieldStyle(.plain)
                    .font(FleetTheme.Typography.body)
                    .onSubmit {
                        submitQuickGoal()
                    }
                    .accessibilityLabel("What should your team do next?")

                if !quickGoalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("Start Mission…") {
                        submitQuickGoal()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityLabel("Start mission with entered goal")
                }
            }
        }
    }

    private func submitQuickGoal() {
        let trimmed = quickGoalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.newMissionDraftGoal = trimmed
        quickGoalText = ""
        store.showNewMissionSheet = true
    }

    // MARK: - Empty State

    private var caughtUpEmptyState: some View {
        FleetCard(padding: FleetTheme.Spacing.xl) {
            ContentUnavailableView {
                Label("You're all caught up", systemImage: "checkmark.circle")
            } description: {
                Text("No approvals, decisions, or finished results are waiting on you right now.")
                    .font(FleetTheme.Typography.content)
            } actions: {
                Button("New Mission") {
                    store.showNewMissionSheet = true
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel("New Mission")
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - 1. Needs Approval Card

    private func needsApprovalCard(for mission: Mission) -> some View {
        FleetCard {
            HStack(alignment: .top, spacing: FleetTheme.Spacing.m) {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                    HStack(spacing: FleetTheme.Spacing.s) {
                        StatusBadge(mission.status.title, status: .attention)
                        missionContextLine(for: mission)
                    }

                    Text(mission.title)
                        .font(FleetTheme.Typography.cardTitle)

                    Text(mission.goal)
                        .font(FleetTheme.Typography.content)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: FleetTheme.Spacing.m)

                Button("Review plan") {
                    openMission(mission)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel("Review plan for \(mission.title)")
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - 2. Needs Decision Card

    private func needsDecisionCard(for mission: Mission) -> some View {
        let failureText = resolvedFailureReason(for: mission)
        return FleetCard {
            VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
                HStack(spacing: FleetTheme.Spacing.s) {
                    StatusBadge(mission.status.title, status: .failure)
                    missionContextLine(for: mission)
                }

                Text(mission.title)
                    .font(FleetTheme.Typography.cardTitle)

                Text(failureText)
                    .font(FleetTheme.Typography.content)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)

                HStack(spacing: FleetTheme.Spacing.s) {
                    Button("Retry") {
                        store.startMission(mission.id)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("Retry \(mission.title)")

                    Button("Open") {
                        openMission(mission)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Open \(mission.title)")
                }
                .padding(.top, FleetTheme.Spacing.xs)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func resolvedFailureReason(for mission: Mission) -> String {
        if let reason = mission.runs.last?.failureReason?.trimmingCharacters(in: .whitespacesAndNewlines),
           !reason.isEmpty {
            return reason
        }
        return "The last run stopped before finishing and needs your decision."
    }

    // MARK: - 3. Ready For Review Card

    private func readyForReviewCard(for mission: Mission) -> some View {
        let summary = resolvedResultSummary(for: mission)
        return FleetCard {
            VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
                HStack(spacing: FleetTheme.Spacing.s) {
                    StatusBadge(mission.status.title, status: .ok)
                    missionContextLine(for: mission)
                    Spacer()
                    missionCostAndDurationMeta(for: mission)
                }

                Text(mission.title)
                    .font(FleetTheme.Typography.cardTitle)

                Text(summary)
                    .font(FleetTheme.Typography.content)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)

                HStack(spacing: FleetTheme.Spacing.s) {
                    Button("Accept") {
                        store.setMissionStatus(mission.id, .accepted)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("Accept result for \(mission.title)")

                    Button("Discard") {
                        store.setMissionStatus(mission.id, .discarded)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Discard result for \(mission.title)")

                    Button("Open") {
                        openMission(mission)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Open \(mission.title)")
                }
                .padding(.top, FleetTheme.Spacing.xs)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func resolvedResultSummary(for mission: Mission) -> String {
        if let result = mission.resultSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !result.isEmpty {
            return result
        }
        if let outcome = mission.runs.last?.outcomeSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !outcome.isEmpty {
            return outcome
        }
        return "Finished run is ready for your review."
    }

    // MARK: - 4. Running Mission Card

    private func runningMissionCard(for mission: Mission) -> some View {
        let isActiveFlowMission = store.activeMissionID == mission.id
        let progressText = isActiveFlowMission
            ? store.flowLive.progressQuantification.formatted
            : "In progress"
        let progressFraction = isActiveFlowMission
            ? store.flowLive.progressQuantification.fractionComplete
            : nil

        return FleetCard {
            HStack(alignment: .center, spacing: FleetTheme.Spacing.m) {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                    HStack(spacing: FleetTheme.Spacing.s) {
                        StatusBadge(mission.status.title, status: .running)
                        if let mode = mission.runs.last?.safetyMode, mode == .rehearse {
                            StatusBadge(mode.title, status: .simulated)
                        }
                        missionContextLine(for: mission)
                    }

                    Text(mission.title)
                        .font(FleetTheme.Typography.cardTitle)

                    HStack(spacing: FleetTheme.Spacing.s) {
                        if let progressFraction {
                            ProgressView(value: progressFraction)
                                .frame(maxWidth: 180)
                                .accessibilityLabel("Mission progress")
                        } else {
                            ProgressView()
                                .controlSize(.small)
                                .accessibilityLabel("Mission in progress")
                        }
                        Text(progressText)
                            .font(FleetTheme.Typography.content)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: FleetTheme.Spacing.m)

                Button("Open") {
                    openMission(mission)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Open running mission \(mission.title)")
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - 5. Ship Status Card

    private func shipStatusCard(for snapshot: UnifiedQualityDashboardSnapshot) -> some View {
        let status = shipThemeStatus(for: snapshot)
        let badgeLabel = shipBadgeLabel(for: snapshot)
        let summary = shipOneLineSummary(for: snapshot)

        return FleetCard {
            HStack(alignment: .center, spacing: FleetTheme.Spacing.m) {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                    HStack(spacing: FleetTheme.Spacing.s) {
                        StatusBadge(badgeLabel, status: status)
                        if !snapshot.repositoryName.isEmpty {
                            Text(snapshot.repositoryName)
                                .font(FleetTheme.Typography.meta)
                                .foregroundStyle(.secondary)
                        }
                        if !snapshot.gitBranch.isEmpty {
                            Text(snapshot.gitBranch)
                                .font(FleetTheme.Typography.meta)
                                .monospaced()
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text("Ship readiness")
                        .font(FleetTheme.Typography.cardTitle)

                    Text(summary)
                        .font(FleetTheme.Typography.content)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: FleetTheme.Spacing.m)

                Button("Open Ship") {
                    store.simpleSelection = .ship
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Open Ship readiness")
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func shipThemeStatus(for snapshot: UnifiedQualityDashboardSnapshot) -> FleetTheme.Status {
        switch snapshot.readinessState {
        case .readyToRelease, .readyToMerge:
            return .ok
        case .needsReview:
            return .warning
        case .blocked:
            return .failure
        case .notAssessed:
            return .neutral
        }
    }

    private func shipBadgeLabel(for snapshot: UnifiedQualityDashboardSnapshot) -> String {
        switch snapshot.readinessState {
        case .readyToRelease:
            return "Ready to ship"
        case .readyToMerge:
            return "Ready to merge"
        case .needsReview:
            return "Needs review"
        case .blocked:
            return snapshot.criticalBlockersCount > 0
                ? "Blocked (\(snapshot.criticalBlockersCount))"
                : "Blocked"
        case .notAssessed:
            return "Not checked"
        }
    }

    private func shipOneLineSummary(for snapshot: UnifiedQualityDashboardSnapshot) -> String {
        let scorePart: String = if let score = snapshot.overallQualityScore {
            "Score \(Int(score.rounded()))/100 · "
        } else {
            ""
        }

        switch snapshot.readinessState {
        case .readyToRelease, .readyToMerge:
            return "\(scorePart)All required checks passed for \(snapshot.repositoryName)."
        case .needsReview:
            if let reason = snapshot.blockingReasons.first, !reason.isEmpty {
                return "\(scorePart)\(reason)"
            }
            return "\(scorePart)Review open items before delivering to your client."
        case .blocked:
            if let reason = snapshot.blockingReasons.first, !reason.isEmpty {
                return "\(scorePart)\(reason)"
            }
            let count = snapshot.criticalBlockersCount
            let noun = count == 1 ? "critical issue blocks" : "critical issues block"
            return "\(scorePart)\(count) \(noun) delivery."
        case .notAssessed:
            return "Run a readiness check in Ship before delivering to your client."
        }
    }

    // MARK: - 6. Team Health Card

    private var teamHealthCard: some View {
        let onlineCount = store.state.onlineCount
        let totalCount = store.state.hostOrder.count
        let isWarning = onlineCount == 0
        let status: FleetTheme.Status = isWarning ? .warning : (onlineCount < totalCount ? .attention : .ok)
        let badgeText = "\(onlineCount) / \(totalCount) machines online"
        let description: String = if totalCount == 0 {
            "No machines are configured yet. Open Team to connect your machines or cloud models."
        } else if onlineCount == 0 {
            "No machines are reachable right now. Wake a machine or check its connection before starting local runs."
        } else if onlineCount == totalCount {
            "All \(totalCount) \(totalCount == 1 ? "machine is" : "machines are") online and ready for missions."
        } else {
            "\(onlineCount) of \(totalCount) machines are online and ready for missions."
        }

        return FleetCard {
            HStack(alignment: .center, spacing: FleetTheme.Spacing.m) {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                    StatusBadge(badgeText, status: status)

                    Text("Team health")
                        .font(FleetTheme.Typography.cardTitle)

                    Text(description)
                        .font(FleetTheme.Typography.content)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: FleetTheme.Spacing.m)

                Button("Open Team") {
                    store.simpleSelection = .team
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Open Team health")
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Helpers

    private func openMission(_ mission: Mission) {
        store.selectedMissionID = mission.id
        store.simpleSelection = .missions
    }

    @ViewBuilder
    private func missionContextLine(for mission: Mission) -> some View {
        HStack(spacing: FleetTheme.Spacing.xs) {
            if let client = mission.clientName?.trimmingCharacters(in: .whitespacesAndNewlines),
               !client.isEmpty {
                Text(client)
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)
                Text("·")
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.tertiary)
            }
            if !mission.projectName.isEmpty {
                Text(mission.projectName)
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)
            }
            if let branch = mission.branch?.trimmingCharacters(in: .whitespacesAndNewlines),
               !branch.isEmpty {
                Text("·")
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.tertiary)
                Text(branch)
                    .font(FleetTheme.Typography.meta)
                    .monospaced()
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func missionCostAndDurationMeta(for mission: Mission) -> some View {
        HStack(spacing: FleetTheme.Spacing.xs) {
            if mission.totalCostUSD > 0 {
                Text(FleetFormat.usd(mission.totalCostUSD))
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)
            }
            if mission.totalRunTime > 0 {
                if mission.totalCostUSD > 0 {
                    Text("·")
                        .font(FleetTheme.Typography.meta)
                        .foregroundStyle(.tertiary)
                }
                Text(FleetFormat.duration(mission.totalRunTime))
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
