import FleetCore
import SwiftUI

/// First-run onboarding sheet for the Simple interface (~640×520).
/// Guides a solo operator through picking a project, meeting their local + cloud team,
/// and choosing the global Safety Mode.
struct OnboardingView: View {
    enum Step: Int, CaseIterable, Identifiable {
        case project = 0
        case team = 1
        case safety = 2

        var id: Int { rawValue }

        var stepNumber: Int { rawValue + 1 }

        var shortLabel: String {
            switch self {
            case .project: "Project"
            case .team: "Team"
            case .safety: "Safety"
            }
        }

        var title: String {
            switch self {
            case .project: "Pick your project"
            case .team: "Meet your team"
            case .safety: "Choose how careful Fleet should be"
            }
        }

        var subtitle: String {
            switch self {
            case .project:
                "Choose the repository folder you want your AI engineering team to work on."
            case .team:
                "Local machines run models on your hardware for free, while cloud models cost money."
            case .safety:
                "One global safety mode controls whether Fleet rehearses or runs live across the entire app."
            }
        }

        var previous: Step? {
            Step(rawValue: rawValue - 1)
        }

        var next: Step? {
            Step(rawValue: rawValue + 1)
        }
    }

    @Environment(FleetStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("fleet.simple.onboardingComplete") private var onboardingComplete = false

    @State private var currentStep: Step = .project
    @State private var didEnsureInitialSafetyMode = false

    var body: some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.l) {
            progressHeader

            SimplePageHeader(title: currentStep.title, subtitle: currentStep.subtitle) {
                stepHeaderTrailing
            }

            Divider()

            stepContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            footerBar
        }
        .padding(FleetTheme.Spacing.page)
        .frame(width: 640, height: 540)
        .onAppear {
            if !didEnsureInitialSafetyMode {
                didEnsureInitialSafetyMode = true
                if !onboardingComplete {
                    store.setSafetyMode(.rehearse)
                }
            }
        }
    }

    // MARK: - Header & Progress

    private var progressHeader: some View {
        HStack(spacing: FleetTheme.Spacing.m) {
            HStack(spacing: FleetTheme.Spacing.s) {
                ForEach(Step.allCases) { step in
                    stepPill(for: step)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Onboarding progress: Step \(currentStep.stepNumber) of \(Step.allCases.count), \(currentStep.title)")

            Spacer()

            Button("Skip") {
                completeOnboarding()
            }
            .buttonStyle(.plain)
            .font(FleetTheme.Typography.content)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Skip onboarding and start using Fleet")
        }
    }

    private func stepPill(for step: Step) -> some View {
        let isCurrent = step == currentStep
        let isCompleted = step.rawValue < currentStep.rawValue
        let status: FleetTheme.Status = isCurrent ? .attention : (isCompleted ? .ok : .neutral)

        return Button {
            currentStep = step
        } label: {
            HStack(spacing: FleetTheme.Spacing.xs) {
                Image(systemName: isCompleted ? "checkmark.circle.fill" : "\(step.stepNumber).circle.fill")
                    .foregroundStyle(status.color)
                Text(step.shortLabel)
                    .font(FleetTheme.Typography.meta.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? .primary : .secondary)
            }
            .padding(.horizontal, FleetTheme.Spacing.s)
            .padding(.vertical, FleetTheme.Spacing.xs)
            .background(
                status.color.opacity(isCurrent ? 0.14 : 0.06),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Step \(step.stepNumber): \(step.title)")
    }

    @ViewBuilder
    private var stepHeaderTrailing: some View {
        switch currentStep {
        case .project:
            Button {
                store.promptForProjectFolder()
            } label: {
                Label("Choose Folder…", systemImage: "folder.badge.plus")
            }
            .accessibilityLabel("Choose project folder")
        case .team:
            Button {
                Task { await store.refreshAll() }
            } label: {
                Label(store.isRefreshing ? "Refreshing…" : "Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(store.isRefreshing)
            .accessibilityLabel(store.isRefreshing ? "Refreshing team status" : "Refresh machines and cloud services")
        case .safety:
            StatusBadge(store.safetyMode.title, status: store.safetyMode.themeStatus, systemImage: store.safetyMode.systemImage)
        }
    }

    // MARK: - Step Content

    @ViewBuilder
    private var stepContent: some View {
        switch currentStep {
        case .project:
            projectStepView
        case .team:
            teamStepView
        case .safety:
            safetyStepView
        }
    }

    // MARK: Step 1 — Pick your project

    private var projectStepView: some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.m) {
            FleetCard {
                HStack(alignment: .center, spacing: FleetTheme.Spacing.m) {
                    Image(systemName: "folder.fill")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                        HStack(spacing: FleetTheme.Spacing.s) {
                            Text(store.activeProjectName)
                                .font(FleetTheme.Typography.cardTitle)
                            StatusBadge("Active Project", status: .ok)
                        }
                        Text(store.projectFolderPath)
                            .font(FleetTheme.Typography.meta.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer()

                    Button("Choose Folder…") {
                        store.promptForProjectFolder()
                    }
                    .accessibilityLabel("Choose another project folder")
                }
                .accessibilityElement(children: .combine)
            }

            Text("Projects in your Code folder")
                .font(FleetTheme.Typography.sectionTitle)

            if store.discoveredCodeProjects.isEmpty {
                ContentUnavailableView {
                    Label("No projects discovered yet", systemImage: "folder")
                } description: {
                    Text("Choose a repository folder on your Mac so Fleet knows which project to inspect and build.")
                } actions: {
                    Button("Choose Folder…") {
                        store.promptForProjectFolder()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
                        ForEach(store.discoveredCodeProjects, id: \.self) { path in
                            discoveredProjectRow(path: path)
                        }
                    }
                    .padding(.vertical, FleetTheme.Spacing.xs)
                }
            }
        }
    }

    private func discoveredProjectRow(path: String) -> some View {
        let projectName = URL(fileURLWithPath: path).lastPathComponent
        let isSelected = path == store.projectFolderPath

        return Button {
            store.loadProjectFolder(path: path)
        } label: {
            FleetCard(padding: FleetTheme.Spacing.m) {
                HStack(spacing: FleetTheme.Spacing.m) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "folder")
                        .font(.title3)
                        .foregroundStyle(isSelected ? FleetTheme.Status.ok.color : .secondary)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(projectName.isEmpty ? path : projectName)
                            .font(FleetTheme.Typography.content.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(path)
                            .font(FleetTheme.Typography.meta.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer()

                    if isSelected {
                        StatusBadge("Selected", status: .ok)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(projectName), \(path)\(isSelected ? ", currently selected" : "")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Step 2 — Meet your team

    private var teamStepView: some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.m) {
            if store.orderedHosts.isEmpty && store.orderedCloudServices.isEmpty {
                ContentUnavailableView {
                    Label("No team members detected yet", systemImage: "person.3")
                } description: {
                    Text("Refresh to scan your local machines and signed-in cloud services.")
                } actions: {
                    Button("Refresh") {
                        Task { await store.refreshAll() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: FleetTheme.Spacing.l) {
                        VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
                            HStack {
                                Text("Local Machines")
                                    .font(FleetTheme.Typography.sectionTitle)
                                StatusBadge("Free", status: .ok, systemImage: "cpu")
                            }

                            if store.orderedHosts.isEmpty {
                                FleetCard(padding: FleetTheme.Spacing.m) {
                                    Text("No local machines configured.")
                                        .font(FleetTheme.Typography.content)
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                ForEach(store.orderedHosts, id: \.0.id) { host, hostState in
                                    hostRow(host: host, state: hostState)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
                            HStack {
                                Text("Cloud Services")
                                    .font(FleetTheme.Typography.sectionTitle)
                                StatusBadge("Paid plan or usage", status: .attention, systemImage: "cloud")
                            }

                            if store.orderedCloudServices.isEmpty {
                                FleetCard(padding: FleetTheme.Spacing.m) {
                                    Text("No cloud services configured.")
                                        .font(FleetTheme.Typography.content)
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                ForEach(store.orderedCloudServices, id: \.0.id) { service, snapshot in
                                    cloudServiceRow(service: service, snapshot: snapshot)
                                }
                            }
                        }
                    }
                    .padding(.vertical, FleetTheme.Spacing.xs)
                }
            }
        }
    }

    private func hostRow(host: HostConfig, state: HostState) -> some View {
        let isOnline = state.reachability.isOnline
        let badgeText: String
        let badgeStatus: FleetTheme.Status
        if isOnline {
            badgeText = "Online"
            badgeStatus = .ok
        } else if state.isProbing {
            badgeText = "Checking…"
            badgeStatus = .running
        } else {
            badgeText = "Offline"
            badgeStatus = .neutral
        }

        return FleetCard(padding: FleetTheme.Spacing.m) {
            HStack(spacing: FleetTheme.Spacing.m) {
                Image(systemName: host.isLocal ? "laptopcomputer" : "desktopcomputer")
                    .font(.title3)
                    .foregroundStyle(isOnline ? FleetTheme.Status.ok.color : .secondary)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(host.name)
                        .font(FleetTheme.Typography.content.weight(.semibold))
                    if let detail = hostSubtitle(for: host, state: state) {
                        Text(detail)
                            .font(FleetTheme.Typography.meta)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                StatusBadge(badgeText, status: badgeStatus)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(host.name), \(badgeText)")
    }

    private func hostSubtitle(for host: HostConfig, state: HostState) -> String? {
        var parts: [String] = []
        if let hardware = host.hardware, !hardware.isEmpty {
            parts.append(hardware)
        } else if let role = host.role, !role.isEmpty {
            parts.append(role)
        }
        if state.modelCount > 0 {
            parts.append("\(state.modelCount) \(state.modelCount == 1 ? "model" : "models") available")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func cloudServiceRow(service: CloudServicePlanConfig, snapshot: CloudServiceSnapshot?) -> some View {
        let isSignedIn = snapshot?.isAuthenticated == true
        let badgeText = isSignedIn ? "Signed in" : "Not signed in"
        let badgeStatus: FleetTheme.Status = isSignedIn ? .ok : .neutral

        return FleetCard(padding: FleetTheme.Spacing.m) {
            HStack(spacing: FleetTheme.Spacing.m) {
                Image(systemName: "cloud.fill")
                    .font(.title3)
                    .foregroundStyle(isSignedIn ? FleetTheme.Status.ok.color : .secondary)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(service.displayName)
                        .font(FleetTheme.Typography.content.weight(.semibold))
                    Text(service.planName)
                        .font(FleetTheme.Typography.meta)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                StatusBadge(badgeText, status: badgeStatus)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(service.displayName), \(service.planName), \(badgeText)")
    }

    // MARK: Step 3 — Choose how careful Fleet should be

    private var safetyStepView: some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.m) {
            ForEach(SafetyMode.allCases) { mode in
                safetyModeCard(mode: mode)
            }
            Spacer(minLength: 0)
        }
    }

    private func safetyModeCard(mode: SafetyMode) -> some View {
        let isSelected = store.safetyMode == mode
        let status = mode.themeStatus

        return Button {
            store.setSafetyMode(mode)
        } label: {
            HStack(alignment: .top, spacing: FleetTheme.Spacing.m) {
                Image(systemName: mode.systemImage)
                    .font(.title2)
                    .foregroundStyle(status.color)
                    .frame(width: 32, height: 32)
                    .background(status.color.opacity(0.14), in: RoundedRectangle(cornerRadius: FleetTheme.Radius.control))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                    HStack(spacing: FleetTheme.Spacing.s) {
                        Text(mode.title)
                            .font(FleetTheme.Typography.cardTitle)
                            .foregroundStyle(.primary)

                        if mode == .rehearse {
                            StatusBadge("Recommended for first time", status: .simulated)
                        }
                    }

                    Text(mode.explanation)
                        .font(FleetTheme.Typography.content)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                if isSelected {
                    StatusBadge("Selected", status: status)
                }
            }
            .padding(FleetTheme.Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected ? status.color.opacity(0.08) : Color.clear,
                in: RoundedRectangle(cornerRadius: FleetTheme.Radius.card)
            )
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: FleetTheme.Radius.card))
            .overlay(
                RoundedRectangle(cornerRadius: FleetTheme.Radius.card)
                    .strokeBorder(isSelected ? status.color : Color.secondary.opacity(0.25), lineWidth: isSelected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(mode.title). \(mode.explanation)\(mode == .rehearse ? ". Recommended for first time." : "")\(isSelected ? ". Currently selected." : "")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Footer

    private var footerBar: some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
            HStack {
                if let previousStep = currentStep.previous {
                    Button("Back") {
                        currentStep = previousStep
                    }
                    .accessibilityLabel("Go back to \(previousStep.title)")
                }

                Spacer()

                if let nextStep = currentStep.next {
                    Button("Continue") {
                        currentStep = nextStep
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel("Continue to \(nextStep.title)")
                } else {
                    Button("Start using Fleet") {
                        completeOnboarding()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel("Finish onboarding and start using Fleet")
                }
            }

            HStack {
                Text("Prefer the full control plane? Switch to Wired in View ▸ Interface.")
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    private func completeOnboarding() {
        onboardingComplete = true
        dismiss()
    }
}
