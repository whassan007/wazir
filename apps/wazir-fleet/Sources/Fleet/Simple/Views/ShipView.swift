import FleetCore
import SwiftUI

/// The Simple "Ship" destination answering "Can I deliver this to my client?".
/// Collapses quality gates, pre-commit checks, test results, and launch health into one
/// checklist with a clear verdict and real Commit / Commit & Push actions.
@MainActor
struct ShipView: View {
    @Environment(FleetStore.self) private var store
    @State private var commitMessage: String = ""
    @State private var hasEditedCommitMessage: Bool = false
    @State private var isEvidenceExpanded: Bool = false

    private var report: ShipReadinessReport {
        store.shipReadiness
    }

    private var isChecking: Bool {
        store.isRunningUnifiedQuality || store.isRunningQualityAudit
    }

    private var hasActiveProject: Bool {
        !store.projectFolderPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasNeverCheckedProject: Bool {
        store.unifiedQualitySnapshot == nil
            && store.lastPreCommitInspection == nil
            && store.activeLaunchStatus == nil
    }

    private var uncommittedFileCount: Int {
        if store.projectContext != nil {
            return store.changedProjectFiles.count
        }
        if let inspection = store.lastPreCommitInspection {
            return inspection.changedFiles.filter { $0 != "HANDOFF.md" }.count
        }
        return 0
    }

    private var hasChangedFiles: Bool {
        uncommittedFileCount > 0
    }

    private var resolvedCommitMessage: String {
        let trimmed = commitMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let suggested = store.lastPreCommitInspection?.suggestedCommitMessage
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !suggested.isEmpty {
            return suggested
        }
        return ""
    }

    private var deliveryDisabledReason: String? {
        if store.safetyMode == .rehearse {
            return "Delivery is disabled while Safety Mode is set to Rehearse. Switch to Ask Me or Autopilot to commit or push changes."
        }
        if report.verdict == .blocked {
            return "Delivery is blocked. Resolve the failing required checks above before committing or pushing."
        }
        if !hasChangedFiles {
            return "Nothing changed in the working copy to commit."
        }
        if resolvedCommitMessage.isEmpty {
            return "Enter a commit message or review changes to suggest one before committing."
        }
        return nil
    }

    private var canDeliver: Bool {
        deliveryDisabledReason == nil && !store.isRunningGitQuickAction
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FleetTheme.Spacing.l) {
                SimplePageHeader(
                    title: "Ship",
                    subtitle: "Can I deliver \(store.activeProjectName) to my client?"
                ) {
                    checkAgainButton
                }

                if !hasActiveProject {
                    noProjectEmptyState
                } else {
                    if store.unifiedQualitySnapshot == nil || hasNeverCheckedProject {
                        uncheckedProjectCard
                    }

                    verdictCard

                    checklistSection

                    deliverSection

                    evidenceSection
                }
            }
            .frame(maxWidth: 900, alignment: .leading)
            .padding(FleetTheme.Spacing.page)
            .frame(maxWidth: .infinity)
        }
        .onAppear {
            syncSuggestedCommitMessageIfNeeded()
        }
        .onChange(of: store.lastPreCommitInspection?.suggestedCommitMessage) { _, _ in
            syncSuggestedCommitMessageIfNeeded()
        }
        .onChange(of: store.projectFolderPath) { _, _ in
            hasEditedCommitMessage = false
            commitMessage = store.lastPreCommitInspection?.suggestedCommitMessage ?? ""
        }
    }

    // MARK: - Header Action

    private var checkAgainButton: some View {
        Button {
            runReadinessCheck()
        } label: {
            HStack(spacing: FleetTheme.Spacing.s) {
                if isChecking {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .accessibilityHidden(true)
                }
                Text("Check Again")
            }
        }
        .buttonStyle(.borderedProminent)
        .disabled(isChecking || !hasActiveProject)
        .accessibilityLabel(isChecking ? "Checking ship readiness" : "Check Again")
    }

    // MARK: - Empty & Unknown States

    private var noProjectEmptyState: some View {
        FleetCard(padding: FleetTheme.Spacing.xl) {
            ContentUnavailableView {
                Label("No project selected", systemImage: "folder.badge.questionmark")
            } description: {
                Text("Open a project folder so Fleet can check quality gates, tests, and changes before delivery.")
                    .font(FleetTheme.Typography.content)
            } actions: {
                Button("Open Project Folder…") {
                    store.promptForProjectFolder()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel("Open project folder")
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var uncheckedProjectCard: some View {
        FleetCard(padding: FleetTheme.Spacing.xl) {
            ContentUnavailableView {
                Label("Fleet hasn't checked this project yet", systemImage: "shippingbox")
            } description: {
                Text("Run a readiness check to verify required quality gates, automated tests, and working-copy changes for \(store.activeProjectName).")
                    .font(FleetTheme.Typography.content)
            } actions: {
                Button {
                    runReadinessCheck()
                } label: {
                    HStack(spacing: FleetTheme.Spacing.s) {
                        if isChecking {
                            ProgressView()
                                .controlSize(.small)
                                .accessibilityHidden(true)
                        }
                        Text("Run Check")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isChecking)
                .accessibilityLabel("Run Check")
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Verdict Card

    private var verdictCard: some View {
        let status = themeStatus(for: report.verdict)
        let word = verdictWord(for: report.verdict)

        return FleetCard(padding: FleetTheme.Spacing.xl) {
            HStack(alignment: .center, spacing: FleetTheme.Spacing.l) {
                Image(systemName: status.systemImage)
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(status.color)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                    HStack(spacing: FleetTheme.Spacing.s) {
                        StatusBadge(word, status: status)
                        if !store.selectedTargetBranch.isEmpty {
                            Text(store.selectedTargetBranch)
                                .font(FleetTheme.Typography.meta)
                                .monospaced()
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text(word)
                        .font(FleetTheme.Typography.sectionTitle)

                    Text(report.headline)
                        .font(FleetTheme.Typography.body)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: FleetTheme.Spacing.m)

                if isChecking {
                    HStack(spacing: FleetTheme.Spacing.s) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Checking…")
                            .font(FleetTheme.Typography.content)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Checking project readiness")
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Ship verdict: \(word). \(report.headline)")
    }

    // MARK: - Checklist Section

    private var checklistSection: some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.m) {
            HStack(alignment: .firstTextBaseline) {
                Text("Readiness Checklist")
                    .font(FleetTheme.Typography.sectionTitle)
                Spacer()
                Text(checklistSummaryText)
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
                ForEach(report.checks) { check in
                    checkRowCard(for: check)
                }
            }
        }
    }

    private var checklistSummaryText: String {
        let total = report.checks.count
        let passed = report.checks.filter { $0.status == .pass }.count
        return "\(passed) of \(total) checks passing"
    }

    private func checkRowCard(for check: ShipReadinessReport.Check) -> some View {
        let status = themeStatus(for: check.status)
        let badgeText = statusLabel(for: check.status)

        return FleetCard(padding: FleetTheme.Spacing.m) {
            HStack(alignment: .top, spacing: FleetTheme.Spacing.m) {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                    HStack(spacing: FleetTheme.Spacing.s) {
                        StatusBadge(badgeText, status: status)
                        Text(check.title)
                            .font(FleetTheme.Typography.cardTitle)
                        Text(check.isMandatory ? "Required" : "Advisory")
                            .font(FleetTheme.Typography.meta)
                            .foregroundStyle(.secondary)
                    }

                    Text(check.detail)
                        .font(FleetTheme.Typography.content)
                        .foregroundStyle(.secondary)

                    if let evidence = check.evidence?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !evidence.isEmpty {
                        Text(evidence)
                            .font(FleetTheme.Typography.meta)
                            .monospaced()
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                }

                Spacer(minLength: FleetTheme.Spacing.m)

                if let action = resolvedAction(for: check) {
                    Button(action.title) {
                        action.perform()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(action.isDisabled)
                    .accessibilityLabel("\(action.title) for \(check.title)")
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private struct CheckAction {
        var title: String
        var isDisabled: Bool = false
        var perform: () -> Void
    }

    private func resolvedAction(for check: ShipReadinessReport.Check) -> CheckAction? {
        switch check.id {
        case "changes":
            if check.fixActionTitle != nil || check.status != .pass {
                return CheckAction(
                    title: check.fixActionTitle ?? "Review changes",
                    perform: {
                        store.inspectPreCommitSafety()
                        syncSuggestedCommitMessageIfNeeded(force: true)
                    }
                )
            }
            return nil

        case "launch":
            if check.status != .pass {
                return CheckAction(
                    title: check.fixActionTitle ?? "Test launch",
                    perform: {
                        store.launchActiveProject()
                    }
                )
            }
            return nil

        case "quality", "revision":
            if check.status != .pass {
                return CheckAction(
                    title: check.fixActionTitle ?? "Run Check",
                    isDisabled: isChecking,
                    perform: {
                        runReadinessCheck()
                    }
                )
            }
            return nil

        case "tests":
            if check.status == .fail {
                return CheckAction(
                    title: check.fixActionTitle ?? "Start fix mission…",
                    perform: {
                        openFixMission(for: check)
                    }
                )
            }
            if check.status == .notRun {
                return CheckAction(
                    title: "Run Check",
                    isDisabled: isChecking,
                    perform: {
                        runReadinessCheck()
                    }
                )
            }
            return nil

        default:
            if check.status == .fail || check.status == .warn {
                return CheckAction(
                    title: check.fixActionTitle ?? "Start fix mission…",
                    perform: {
                        openFixMission(for: check)
                    }
                )
            }
            return nil
        }
    }

    // MARK: - Deliver Section

    private var deliverSection: some View {
        FleetCard {
            VStack(alignment: .leading, spacing: FleetTheme.Spacing.m) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                        Text("Deliver")
                            .font(FleetTheme.Typography.sectionTitle)
                        Text("Commit verified changes to \(store.selectedTargetBranch.isEmpty ? "main" : store.selectedTargetBranch) or push them to your remote repository.")
                            .font(FleetTheme.Typography.content)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button("Review changes") {
                        store.inspectPreCommitSafety()
                        syncSuggestedCommitMessageIfNeeded(force: true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Review changes before committing")
                }

                if let inspection = store.lastPreCommitInspection {
                    HStack(spacing: FleetTheme.Spacing.s) {
                        StatusBadge(
                            inspection.safeToCommit ? "Pre-commit check passed" : "Needs review",
                            status: inspection.potentialSecretsDetected.isEmpty
                                ? (inspection.safeToCommit ? .ok : .neutral)
                                : .failure
                        )
                        Text(inspection.summary)
                            .font(FleetTheme.Typography.content)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                    Text("Commit message")
                        .font(FleetTheme.Typography.cardTitle)

                    TextField(
                        store.lastPreCommitInspection?.suggestedCommitMessage ?? "Describe what you are delivering…",
                        text: Binding(
                            get: {
                                if hasEditedCommitMessage || !commitMessage.isEmpty {
                                    return commitMessage
                                }
                                return store.lastPreCommitInspection?.suggestedCommitMessage ?? ""
                            },
                            set: { newValue in
                                hasEditedCommitMessage = true
                                commitMessage = newValue
                            }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(FleetTheme.Typography.content)
                    .accessibilityLabel("Commit message")
                }

                if let reason = deliveryDisabledReason {
                    Label(reason, systemImage: store.safetyMode == .rehearse ? "theatermasks.fill" : "info.circle")
                        .font(FleetTheme.Typography.content)
                        .foregroundStyle(
                            report.verdict == .blocked
                                ? FleetTheme.Status.failure.color
                                : (store.safetyMode == .rehearse ? FleetTheme.Status.simulated.color : .secondary)
                        )
                        .accessibilityLabel("Delivery unavailable: \(reason)")
                }

                if let actionMessage = store.lastGitActionMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !actionMessage.isEmpty {
                    Text(actionMessage)
                        .font(FleetTheme.Typography.content)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Last delivery result: \(actionMessage)")
                }

                HStack(spacing: FleetTheme.Spacing.m) {
                    Button {
                        let msg = resolvedCommitMessage
                        Task {
                            await store.commitProjectChanges(message: msg, push: false)
                        }
                    } label: {
                        HStack(spacing: FleetTheme.Spacing.xs) {
                            if store.isRunningGitQuickAction {
                                ProgressView()
                                    .controlSize(.small)
                                    .accessibilityHidden(true)
                            }
                            Text("Commit")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canDeliver)
                    .accessibilityLabel("Commit project changes")

                    Button {
                        let msg = resolvedCommitMessage
                        Task {
                            await store.commitProjectChanges(message: msg, push: true)
                        }
                    } label: {
                        Text("Commit & Push")
                    }
                    .buttonStyle(.bordered)
                    .disabled(!canDeliver)
                    .accessibilityLabel("Commit and push project changes")
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Evidence Section

    private var evidenceSection: some View {
        let evidenceItems = store.shipReadinessEvidence

        return FleetCard {
            DisclosureGroup("Evidence", isExpanded: $isEvidenceExpanded) {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
                    if evidenceItems.isEmpty {
                        Text("No verification evidence has been recorded for \(store.activeProjectName) yet. Run a readiness check to collect evidence.")
                            .font(FleetTheme.Typography.content)
                            .foregroundStyle(.secondary)
                            .padding(.top, FleetTheme.Spacing.xs)
                    } else {
                        ForEach(Array(evidenceItems.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .firstTextBaseline, spacing: FleetTheme.Spacing.s) {
                                Image(systemName: "doc.text.magnifyingglass")
                                    .font(FleetTheme.Typography.meta)
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                                Text(line)
                                    .font(FleetTheme.Typography.content)
                                    .foregroundStyle(.primary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
                .padding(.top, FleetTheme.Spacing.s)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(FleetTheme.Typography.cardTitle)
            .accessibilityLabel("Evidence")
        }
    }

    // MARK: - Helpers

    private func runReadinessCheck() {
        store.inspectPreCommitSafety()
        syncSuggestedCommitMessageIfNeeded(force: true)
        store.runUnifiedQualityWorkflow(.fullQualityAudit, scope: .fullRepository, forceFresh: true)
    }

    private func syncSuggestedCommitMessageIfNeeded(force: Bool = false) {
        guard force || !hasEditedCommitMessage || commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        if let suggested = store.lastPreCommitInspection?.suggestedCommitMessage
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !suggested.isEmpty {
            commitMessage = suggested
        }
    }

    private func openFixMission(for check: ShipReadinessReport.Check) {
        store.newMissionDraftGoal = "Resolve \(check.title.lowercased()) in \(store.activeProjectName): \(check.detail)"
        store.showNewMissionSheet = true
    }

    private func themeStatus(for verdict: ShipReadinessReport.Verdict) -> FleetTheme.Status {
        switch verdict {
        case .ready: .ok
        case .readyWithRisks: .warning
        case .blocked: .failure
        case .unknown: .neutral
        }
    }

    private func verdictWord(for verdict: ShipReadinessReport.Verdict) -> String {
        switch verdict {
        case .ready: "Ready"
        case .readyWithRisks: "Ready with Risks"
        case .blocked: "Blocked"
        case .unknown: "Not Checked"
        }
    }

    private func themeStatus(for checkStatus: ShipReadinessReport.Check.Status) -> FleetTheme.Status {
        switch checkStatus {
        case .pass: .ok
        case .warn: .warning
        case .fail: .failure
        case .notRun: .neutral
        }
    }

    private func statusLabel(for checkStatus: ShipReadinessReport.Check.Status) -> String {
        switch checkStatus {
        case .pass: "Pass"
        case .warn: "Risk"
        case .fail: "Fail"
        case .notRun: "Not run"
        }
    }
}
