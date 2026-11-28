import FleetCore
import SwiftUI

struct WiredContentView: View {
    @Environment(FleetStore.self) private var store

    var body: some View {
        @Bindable var store = store
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 250)
        } detail: {
            VStack(spacing: 0) {
                ProjectHeaderBar()
                if let transition = store.switchTransition {
                    Divider()
                    ProjectSwitchTransitionBannerView(transition: transition)
                }
                Divider()
                CommandBar()
                Divider()
                if let err = store.configError {
                    Banner(kind: .error, text: "Config error, using last good config: \(err)")
                } else if let notice = store.configNotice {
                    Banner(kind: .info, text: notice)
                }
                ZStack {
                    detail
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if store.isProjectSwitchInProgress && isProjectDependentSelection(store.selection) {
                        ProjectSwitchingSkeletonView(transition: store.switchTransition)
                    }
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                ModeIndicator()
                Button {
                    Task { await store.refreshAll() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Refresh all hosts (⌘R)")
                .disabled(store.isRefreshing)
            }
        }
        .sheet(item: $store.pendingPlan) { plan in
            PlanSheet(plan: plan)
        }
        .sheet(isPresented: $store.showPromptComposer) {
            PromptComposerView()
                .environment(store)
                .frame(minWidth: 900, idealWidth: 940, minHeight: 680, idealHeight: 720)
        }
        .sheet(isPresented: $store.showDetachedStatsWindow) {
            AnimatedFleetStatsView()
                .environment(store)
                .frame(minWidth: 680, minHeight: 540)
        }
        .sheet(isPresented: $store.showArchitectureAuditSheet) {
            ArchitectureAuditSheetView()
                .environment(store)
                .frame(minWidth: 880, idealWidth: 940, minHeight: 660, idealHeight: 720)
        }
        .sheet(isPresented: $store.showReleaseNotesSheet) {
            ReleaseNotesView()
                .frame(minWidth: 860, idealWidth: 920, minHeight: 620, idealHeight: 680)
        }
        .navigationTitle("Fleet — \(URL(fileURLWithPath: store.projectFolderPath).lastPathComponent) [\(store.selectedTargetBranch)]")
    }

    private func isProjectDependentSelection(_ sel: SidebarItem?) -> Bool {
        switch sel ?? .overview {
        case .overview, .cloudServices, .huggingFaceUnsloth, .activity, .liveStats, .releaseNotes, .host:
            return false
        case .gitOperations, .flow, .studio, .recovery, .workspace:
            return true
        }
    }

    @ViewBuilder private var detail: some View {
        switch store.selection ?? .overview {
        case .overview: OverviewView()
        case .cloudServices: CloudServicesView()
        case .huggingFaceUnsloth: HuggingFaceAndUnslothView()
        case .gitOperations: GitOperationsWorkspaceView()
        case .activity: ActivityView()
        case .flow: FlowView()
        case .studio: VisualOrchestrationStudioView()
        case .recovery: RecoveryControlCenterView()
        case .liveStats: AnimatedFleetStatsView()
        case .releaseNotes: ReleaseNotesView()
        case .workspace(let ws): GenericWorkspaceDetailView(workspace: ws)
        case .host(let id):
            if let cfg = store.config.host(id: id), let hs = store.state.hosts[id] {
                HostDetailView(host: cfg, state: hs)
            } else {
                ContentUnavailableView("Host removed", systemImage: "questionmark.circle")
            }
        }
    }
}

struct ProjectHeaderBar: View {
    @Environment(FleetStore.self) private var store

    var body: some View {
        @Bindable var store = store
        let authCtx = store.authoritativeProjectContext
        let name = authCtx?.disambiguatedDisplayName ?? URL(fileURLWithPath: store.projectFolderPath).lastPathComponent
        let commitShort = authCtx?.shortCommitSHA ?? (store.activeProjectIdentity.map { String($0.currentCommitSHA.prefix(8)) } ?? "HEAD")
        let statusLabel: String = {
            if let t = store.switchTransition { return t.currentStage.rawValue }
            return authCtx?.initializationStatus.rawValue ?? "Active"
        }()
        let statusColor: Color = {
            if let t = store.switchTransition {
                if t.currentStage == .failed { return .red }
                if t.currentStage == .cancelled { return .orange }
                return .blue
            }
            return .green
        }()

        HStack(spacing: 10) {
            Image(systemName: "folder.fill.badge.gearshape")
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(name.isEmpty ? "No Project" : name)
                        .font(.headline)
                    Chip(text: statusLabel, color: statusColor)
                    Chip(text: "@\(commitShort)", color: .teal)
                }
                HStack(spacing: 6) {
                    Text(authCtx?.canonicalRepositoryPath ?? store.projectFolderPath)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let activated = authCtx?.activatedAt {
                        Text("·")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        RelativeTime(date: activated)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let ctx = store.projectContext {
                Button {
                    store.showBranchesPopover = true
                } label: {
                    Chip(text: "\(store.selectedTargetBranch) (\(ctx.branches.count))", color: .green, systemImage: "arrow.triangle.branch")
                }
                .buttonStyle(.plain)
                .popover(isPresented: $store.showBranchesPopover, arrowEdge: .bottom) {
                    RepoBranchesPopoverView().environment(store)
                }
                Chip(text: ctx.detectedBuildSystem.rawValue, color: .blue)
            }
            Spacer()
            if !store.backgroundWorkloadSummaries.isEmpty {
                let total = store.backgroundWorkloadSummaries.reduce(0) { $0 + $1.totalActiveWorkloads }
                Button {
                    store.showGlobalWorkloadsPopover.toggle()
                } label: {
                    Chip(
                        text: "Workloads (\(total))",
                        color: .purple,
                        systemImage: "gearshape.2.fill"
                    )
                }
                .buttonStyle(.plain)
                .popover(isPresented: $store.showGlobalWorkloadsPopover, arrowEdge: .bottom) {
                    GlobalWorkloadsMonitorPopoverView().environment(store)
                }
            }
            Menu {
                ForEach(ProjectCatalogCategory.allCases, id: \.self) { category in
                    let items = store.projectCatalog.filter { $0.category == category }
                    if !items.isEmpty {
                        Section(category.rawValue) {
                            ForEach(items) { entry in
                                Button {
                                    store.switchProject(to: entry.canonicalPath)
                                } label: {
                                    HStack {
                                        if entry.category == .currentlyActive {
                                            Image(systemName: "checkmark")
                                        } else if !entry.isAccessible {
                                            Image(systemName: "exclamationmark.triangle")
                                        }
                                        let suffix: String = {
                                            if let workload = entry.activeWorkloadSummary {
                                                return " · \(workload)"
                                            }
                                            if let br = entry.branch, let sha = entry.shortCommitSHA {
                                                return " (\(br)@\(sha))"
                                            }
                                            if let reason = entry.inaccessibleReason {
                                                return " — \(reason)"
                                            }
                                            return ""
                                        }()
                                        Text("\(entry.disambiguatedDisplayName)\(suffix)")
                                    }
                                }
                                .disabled(!entry.isAccessible || entry.category == .currentlyActive)
                            }
                        }
                    }
                }
                Divider()
                Button("Load Project Folder…") {
                    store.promptForProjectFolder()
                }
            } label: {
                Label("Switch Project", systemImage: "arrow.left.arrow.right.square")
            }
            .controlSize(.small)
            Menu {
                Button("Choose Project Folder…") {
                    store.promptAndLaunchNewInstance()
                }
                if !store.discoveredCodeProjects.isEmpty {
                    Divider()
                    ForEach(store.discoveredCodeProjects, id: \.self) { path in
                        Button("Open \(URL(fileURLWithPath: path).lastPathComponent)") {
                            store.launchNewInstance(forProjectPath: path)
                        }
                    }
                }
            } label: {
                Label("New Instance…", systemImage: "plus.square.on.square")
            }
            .controlSize(.small)
            Button {
                store.launchActiveProject()
            } label: {
                Label("Launch", systemImage: "play.circle.fill")
            }
            .controlSize(.small)
            .disabled(!store.allowsNewProjectExecution)
            .help("Detect project profile, build/launch, and verify health")
            Button {
                store.showPromptComposer = true
            } label: {
                Label("AI Prompt Studio…", systemImage: "sparkles")
            }
            .controlSize(.small)
            .disabled(!store.allowsNewProjectExecution)
            Button {
                store.runOneClickQualityAudit()
            } label: {
                Label(
                    store.isRunningQualityAudit
                        ? "Auditing \(store.qualityAuditProgress?.formatted ?? "")"
                        : "Quality Audit",
                    systemImage: "checkmark.seal.fill"
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            .controlSize(.small)
            .disabled(store.isRunningQualityAudit || !store.allowsNewProjectExecution)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.bar)
        .contextMenu {
            let projCtx = ContextActionContext(
                projectID: store.activeProjectID,
                repositoryID: store.projectFolderPath,
                objectID: store.projectFolderPath,
                objectType: .project,
                objectState: .active,
                objectDisplayName: name
            )
            ForEach(ContextMenuProvider.menu(for: projCtx)) { item in
                Button(role: item.isDestructive ? .destructive : nil) {
                    switch item.actionID {
                    case "project.open": store.promptForProjectFolder()
                    case "project.audit": store.runOneClickQualityAudit()
                    case "project.launch": store.launchActiveProject()
                    case "project.openRepository":
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: store.projectFolderPath)
                    case "project.configure": store.selection = .workspace(.commandCenter)
                    default: break
                    }
                } label: {
                    Label(item.title, systemImage: item.systemImage)
                }
            }
        }
    }
}

struct ProjectSwitchTransitionBannerView: View {
    @Environment(FleetStore.self) private var store
    var transition: ProjectSwitchTransitionState

    var body: some View {
        HStack(spacing: 12) {
            if transition.currentStage == .failed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            } else if transition.currentStage == .cancelled {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.orange)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("Switching from \(transition.sourceProjectName) to \(transition.destinationProjectName)")
                        .font(.caption.weight(.semibold))
                    Chip(text: transition.currentStage.rawValue, color: transition.currentStage == .failed ? .red : .blue)
                    Text(String(format: "%.0f ms", transition.elapsedMs))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if transition.isSlowOperation {
                        Chip(text: "Slow transition (>3s)", color: .orange)
                    }
                }
                HStack(spacing: 6) {
                    ForEach(ProjectSwitchLifecycleState.orderedPipelineStages, id: \.self) { st in
                        let done = transition.completedStages.contains(st)
                        let current = transition.currentStage == st
                        Text(st.rawValue)
                            .font(.caption2)
                            .foregroundStyle(done ? .green : (current ? .blue : .secondary))
                        if st != .active {
                            Text("→").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                if let reason = transition.failureReason {
                    Text("Failed at \(transition.failureStage?.rawValue ?? "Unknown"): \(reason)")
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
            }
            Spacer()
            if transition.canCancel {
                Button("Cancel") { store.cancelProjectSwitch() }
                    .controlSize(.small)
            }
            if transition.canRetry {
                Button("Retry") { store.retryProjectSwitch() }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
            }
            if transition.currentStage == .failed || transition.currentStage == .cancelled {
                Button("Return to \(transition.sourceProjectName)") { store.returnToPreviousProject() }
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(transition.currentStage == .failed ? Color.red.opacity(0.12) : Color.accentColor.opacity(0.08))
    }
}

struct GlobalWorkloadsMonitorPopoverView: View {
    @Environment(FleetStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Global Background Workloads Across Projects")
                .font(.headline)
            if store.backgroundWorkloadSummaries.isEmpty {
                Text("No active background workloads across any project.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(store.backgroundWorkloadSummaries) { item in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(item.projectID == store.activeProjectID ? Color.green : Color.purple)
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.badgeLabel)
                                .font(.caption.weight(.semibold))
                            Text(item.repositoryPath)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if item.projectID != store.activeProjectID {
                            Button("Switch") {
                                store.showGlobalWorkloadsPopover = false
                                store.switchProject(to: item.repositoryPath)
                            }
                            .controlSize(.mini)
                        } else {
                            Chip(text: "Active", color: .green)
                        }
                    }
                    .padding(8)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .padding(14)
        .frame(width: 440)
    }
}

struct ProjectSwitchingSkeletonView: View {
    var transition: ProjectSwitchTransitionState?

    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text("Preparing \(transition?.destinationProjectName ?? "Destination Project")…")
                .font(.headline)
            Text("Previous project data has been cleared. Stage: \(transition?.currentStage.rawValue ?? "Loading")")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background.opacity(0.95))
    }
}

struct RepoBranchesPopoverView: View {
    @Environment(FleetStore.self) private var store
    @State private var newBranchName = ""

    var body: some View {
        let currentRepoName = URL(fileURLWithPath: store.projectFolderPath).lastPathComponent
        VStack(alignment: .leading, spacing: 10) {
            Text("Repository Branches & Active Prompts (\(currentRepoName))").font(.headline)
            let branches = store.projectContext?.branches ?? []
            if branches.isEmpty {
                Text("No local git branches discovered.").font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(branches) { br in
                            let sessions = store.promptBranchSessions.filter {
                                $0.branchName == br.name && $0.repoName == currentRepoName
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Image(systemName: br.isMainBranch ? "shield.fill" : "arrow.triangle.branch")
                                        .foregroundStyle(br.isCurrent ? .green : .secondary)
                                    Text(br.name).font(.callout.monospaced().weight(.semibold))
                                    if br.isCurrent { Chip(text: "HEAD", color: .green) }
                                    if br.name == store.selectedTargetBranch { Chip(text: "target", color: .blue) }
                                    Spacer()
                                    Text(br.shortSHA).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                    Button("Checkout") { store.checkoutBranch(br.name) }
                                        .controlSize(.mini)
                                        .disabled(br.isCurrent)
                                    Button("Target") { store.selectedTargetBranch = br.name }
                                        .controlSize(.mini)
                                }
                                if !br.subject.isEmpty {
                                    Text(br.subject).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                ForEach(sessions) { s in
                                    HStack(spacing: 6) {
                                        Chip(text: s.statusLabel, color: s.statusLabel == "Running" ? .blue : .green)
                                        Text(s.promptText).font(.caption).lineLimit(1)
                                        Spacer()
                                        if !s.assignedMachines.isEmpty {
                                            Text(s.assignedMachines.joined(separator: ", ")).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.leading, 18)
                                }
                            }
                            .padding(8)
                            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                .frame(maxHeight: 260)
            }
            Divider()
            HStack {
                TextField("New branch for next prompt…", text: $newBranchName)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption.monospaced())
                Button("Create & Checkout") {
                    store.createAndSelectBranch(newBranchName)
                    newBranchName = ""
                }
                .controlSize(.small)
                .disabled(newBranchName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack(spacing: 8) {
                Button("Pull") { store.pullCurrentBranch() }.controlSize(.small)
                Button("Push") { store.pushCurrentBranch() }.controlSize(.small)
                Spacer()
                Button("Open Git Operations") {
                    store.showBranchesPopover = false
                    store.selection = .gitOperations
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .frame(width: 460)
    }
}

struct ModeIndicator: View {
    @Environment(FleetStore.self) private var store
    var body: some View {
        let autoRun = store.config.autoRunByDefault && !store.config.dryRunByDefault
        let dry = store.config.dryRunByDefault
        Chip(text: autoRun ? "Auto-Run Live" : (dry ? "Dry-run default" : "Live default"),
             color: autoRun ? .green : (dry ? .blue : .orange),
             systemImage: autoRun ? "play.circle.fill" : (dry ? "shield.lefthalf.filled" : "bolt.fill"))
            .help(autoRun ? "Plans and Flow workflows auto-run by default. Change in Settings." :
                (dry ? "Plans default to dry-run. Choose Live in the plan sheet or add --live." :
                "Plans default to live execution (still confirmed). Change in Settings."))
    }
}

struct Banner: View {
    var kind: CommandMessage.Kind
    var text: String
    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: kind == .error ? "exclamationmark.triangle.fill" : "info.circle")
            Text(text).textSelection(.enabled)
            Spacer()
        }
        .font(.callout)
        .padding(8)
        .background(kind == .error ? Color.red.opacity(0.12) : Color.blue.opacity(0.08))
        .foregroundStyle(kind == .error ? .red : .primary)
        .contextMenu {
            let errCtx = ContextActionContext(
                projectID: "Fleet",
                repositoryID: "Fleet",
                objectID: "banner",
                objectType: kind == .error ? .errorMessage : .notification,
                objectState: .active,
                objectDisplayName: text
            )
            ForEach(ContextMenuProvider.menu(for: errCtx)) { item in
                Button {
                    if item.actionID == "errorMessage.copy" {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                } label: {
                    Label(item.title, systemImage: item.systemImage)
                }
            }
        }
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @Environment(FleetStore.self) private var store
    @State private var showAdvancedControlPlane = false

    var body: some View {
        @Bindable var store = store
        List(selection: $store.selection) {
            Section("Primary Workspaces") {
                Label("Home", systemImage: "house.fill")
                    .badge(store.state.runningOperations.count)
                    .tag(SidebarItem.overview)
                Label("Flow", systemImage: "drop.halffull")
                    .badge(
                        (store.flowLive.isRunning || store.flowDemo.isRunning)
                        ? "RUN"
                        : (store.flowLive.stage == .finished ? "DONE" : nil)
                    )
                    .tag(SidebarItem.flow)
                Label("Quality", systemImage: "checkmark.seal.fill")
                    .tag(SidebarItem.workspace(.qualityCenter))
                Label("Learning", systemImage: "brain")
                    .tag(SidebarItem.workspace(.learningCenter))
                Label("Git & Releases", systemImage: "arrow.triangle.pull")
                    .badge(store.gitDiscovery?.repositories.count ?? 0)
                    .tag(SidebarItem.gitOperations)
                Label("Fleet Resources", systemImage: "server.rack")
                    .badge("\(store.state.onlineCount)/\(store.state.hostOrder.count)")
                    .tag(SidebarItem.cloudServices)
                Label("What's New", systemImage: "sparkles.rectangle.stack.fill")
                    .badge(FleetReleaseNotesCatalog.currentVersionTag)
                    .tag(SidebarItem.releaseNotes)
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
                .buttonStyle(.plain)
            }
            Section("Operations & Diagnostics") {
                Label("Activity", systemImage: "list.bullet.rectangle")
                    .badge(store.state.runningOperations.count)
                    .tag(SidebarItem.activity)
                Label("Recovery Center", systemImage: "cross.case.fill")
                    .tag(SidebarItem.recovery)
                Label("Visual Studio", systemImage: "square.3.layers.3d")
                    .tag(SidebarItem.studio)
                Label("Live Stats", systemImage: "waveform.path.ecg.rectangle")
                    .tag(SidebarItem.liveStats)
                Label("HF & Unsloth Hub", systemImage: "shippingbox.and.arrow.backward.fill")
                    .tag(SidebarItem.huggingFaceUnsloth)
            }
            Section {
                DisclosureGroup("Advanced Control Plane", isExpanded: $showAdvancedControlPlane) {
                    ForEach(GenericWorkspace.allCases.filter { $0 != .qualityCenter && $0 != .learningCenter && $0 != .gitOperations }) { ws in
                        Label(ws.rawValue, systemImage: ws.symbol)
                            .tag(SidebarItem.workspace(ws))
                    }
                }
            }
            Section("Machines") {
                ForEach(store.orderedHosts, id: \.0.id) { cfg, hs in
                    HostRow(host: cfg, state: hs)
                        .tag(SidebarItem.host(cfg.id))
                        .contextMenu {
                            let hwState: ContextObjectRuntimeState = hs.reachability.isOnline ? .online : .offline
                            let hwCtx = ContextActionContext(
                                projectID: store.projectFolderPath,
                                repositoryID: store.projectFolderPath,
                                objectID: cfg.id,
                                objectType: .hardware,
                                objectState: hwState,
                                isRuntimeAvailable: hs.reachability.isOnline,
                                objectDisplayName: cfg.name
                            )
                            ForEach(ContextMenuProvider.menu(for: hwCtx)) { item in
                                Button {
                                    switch item.actionID {
                                    case "hardware.inspectResources", "hardware.viewWorkloads":
                                        store.selection = .host(cfg.id)
                                    case "hardware.reconnect", "hardware.diagnose":
                                        Task { await store.refreshAll() }
                                    default:
                                        store.selection = .host(cfg.id)
                                    }
                                } label: {
                                    Label(item.title, systemImage: item.systemImage)
                                }
                                .disabled(!item.isEnabled)
                            }
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 6) {
                if store.isRefreshing { ProgressView().controlSize(.small) }
                if let health = store.startupHealth {
                    StatusDot(color: health.isDegradedMode ? .orange : .green, size: 7)
                    Text(health.summaryLabel).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                RelativeTime(date: store.lastFullRefresh, prefix: "")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(10)
        }
    }
}

struct HostRow: View {
    var host: HostConfig
    var state: HostState

    var body: some View {
        HStack(spacing: 8) {
            StatusDot(color: state.reachability.color, pulsing: state.isProbing)
            VStack(alignment: .leading, spacing: 1) {
                Text(host.name).lineLimit(1)
                Text("\(host.id) · \(state.reachability.shortLabel)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if state.loadedCount > 0 {
                Image(systemName: "bolt.fill").foregroundStyle(.green).imageScale(.small)
                    .help("\(state.loadedCount) model(s) loaded")
            }
            if state.modelCount > 0 {
                Text("\(state.modelCount)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct ArchitectureAuditSheetView: View {
    @Environment(FleetStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let summary = store.lastArchitectureAudit {
                HStack(spacing: 12) {
                    Image(systemName: "building.columns.fill")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(summary.projectName) — Architecture Audit")
                            .font(.title3.weight(.semibold))
                        Text("\(summary.auditID) · \(summary.gitBranch) (\(summary.commitSHA)) · v\(summary.appVersion)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Chip(text: String(format: "%.1f / 100 · %@", summary.overallWeightedScore, summary.overallMaturity),
                         color: summary.overallWeightedScore >= 75 ? .green : .orange)
                    Chip(text: String(format: "%.0f%% Evidence", summary.evidenceCoveragePercent), color: .blue)
                }

                Divider()

                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("14-Domain Weighted Scorecard").font(.headline)
                        ScrollView {
                            VStack(spacing: 6) {
                                ForEach(summary.domainScores) { d in
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(d.domain).font(.caption.weight(.semibold))
                                            Text(d.rationale).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                        }
                                        Spacer()
                                        Text("\(d.weightPercent)%")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                        Text("\(d.score)")
                                            .font(.callout.monospacedDigit().weight(.bold))
                                            .foregroundStyle(d.score >= 75 ? .green : (d.score >= 60 ? .orange : .red))
                                            .frame(width: 34, alignment: .trailing)
                                    }
                                    .padding(8)
                                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Verified Findings (\(summary.findings.count))").font(.headline)
                        ScrollView {
                            VStack(spacing: 8) {
                                ForEach(summary.findings) { f in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Chip(text: f.severity, color: f.severity == "P0" ? .red : (f.severity == "P1" ? .orange : .blue))
                                            Text(f.finding_id).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                            Spacer()
                                            Text(f.estimated_effort).font(.caption2).foregroundStyle(.secondary)
                                        }
                                        Text(f.title).font(.caption.weight(.semibold))
                                        Text(f.recommended_action).font(.caption2).foregroundStyle(.secondary)
                                    }
                                    .padding(9)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                        Text("34 Deliverables written to:")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(summary.latestDirectoryPath)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity)
                }

                Divider()

                HStack(spacing: 10) {
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: summary.htmlDashboardPath))
                    } label: {
                        Label("Open HTML Dashboard", systemImage: "safari")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(summary.generatedPrompt, forType: .string)
                    } label: {
                        Label("Copy 28-Section Prompt", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)

                    Spacer()

                    Button("Edit in AI Studio") {
                        store.activePromptText = summary.generatedPrompt
                        dismiss()
                        store.showPromptComposer = true
                    }
                    .buttonStyle(.bordered)

                    Button {
                        store.activePromptText = summary.generatedPrompt
                        store.triggerFlowRunOnAppear = true
                        store.selection = .flow
                        dismiss()
                    } label: {
                        Label("Execute Distributed Audit in Flow", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Close") { dismiss() }
                }
            } else {
                ProgressView("Running architecture audit…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(18)
    }
}
