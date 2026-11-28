import FleetCore
import SwiftUI

enum GitOperationsSection: String, CaseIterable, Identifiable {
    case overview = "Repository Overview"
    case topology = "Repository Topology"
    case commitGraph = "Commit Graph"
    case branchExplorer = "Branch Explorer"
    case subtreeExplorer = "Subtree Explorer"
    case worktrees = "Worktree Management"
    case reconciliationCanvas = "Reconciliation Canvas"
    case conflictAnalysis = "Conflict Analysis"
    case mergeQueue = "Merge Queue"
    case releaseManagement = "Release Management"
    case rollbackRecovery = "Rollback and Recovery"
    case analytics = "Contribution Analytics"
    case history = "Reconciliation History"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .overview: "folder.badge.gearshape"
        case .topology: "point.3.connected.trianglepath.dotted"
        case .commitGraph: "point.topleft.down.to.point.bottomright.curvepath"
        case .branchExplorer: "arrow.triangle.branch"
        case .subtreeExplorer: "shippingbox.and.arrow.backward"
        case .worktrees: "square.stack.3d.up"
        case .reconciliationCanvas: "arrow.triangle.merge"
        case .conflictAnalysis: "exclamationmark.triangle"
        case .mergeQueue: "list.number"
        case .releaseManagement: "tag"
        case .rollbackRecovery: "arrow.uturn.backward.circle"
        case .analytics: "chart.bar.xaxis"
        case .history: "clock.arrow.circlepath"
        }
    }
}

struct GitOperationsWorkspaceView: View {
    @Environment(FleetStore.self) private var store
    @State private var section: GitOperationsSection = .reconciliationCanvas
    @State private var topologyLayout: TopologyLayoutMode = .repositoryRelationshipGraph
    @State private var selectedTopologyNodeID: String?
    @State private var commits: [GitCommitNode] = []
    @State private var selectedCommitSHAs: Set<String> = []

    // 3-panel Reconciliation Canvas state
    @State private var availableSources: [GitIntegrationCandidateNode] = []
    @State private var canvasCandidates: [GitIntegrationCandidateNode] = []
    @State private var conflictReport: ConflictAnalysisReport?
    @State private var strategyResult: StrategyGenerationResult?
    @State private var simulationAttempt: GitIntegrationAttemptNode?
    @State private var evaluationResult: GitEvaluationResultNode?
    @State private var prDraft: GitHubPullRequestDraft?
    @State private var benchmarkReport: AcceptanceBenchmarkReport?
    @State private var statusBanner: String?
    @State private var showBottomDrawer: Bool = true
    @State private var drawerLogs: [String] = []
    @State private var searchFilter: String = ""

    private var selectedRepo: GitRepositoryNode? {
        guard let repos = store.gitDiscovery?.repositories else { return nil }
        return repos.first(where: { $0.id == store.gitSelectedRepoID }) ?? repos.first
    }

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            // Top Navigation Bar (Section 20)
            topNavBar
            Divider()

            // Quick Git Action Bar (Simple Mode primary workflow)
            quickGitActionBar
            Divider()

            // Section 8: Review -> Fix -> Verify -> Merge -> Release Quality Gate Strip
            gitQualityGateStrip
            Divider()

            if let msg = store.lastGitActionMessage {
                Banner(kind: msg.hasPrefix("Git error:") ? .error : .info, text: msg)
                Divider()
            } else if let statusBanner {
                Banner(kind: .info, text: statusBanner)
                Divider()
            }

            if store.gitSimpleMode {
                simpleGitDashboard
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    // Left Navigation (13 sections)
                    List(GitOperationsSection.allCases, selection: $section) { item in
                        Label(item.rawValue, systemImage: item.symbol)
                            .tag(item)
                    }
                    .listStyle(.sidebar)
                    .frame(minWidth: 190, maxWidth: 225)

                    // Central Workspace
                    VStack(spacing: 0) {
                        centralContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if showBottomDrawer {
                            Divider()
                            bottomExecutionDrawer
                                .frame(height: 135)
                        }
                    }
                    .frame(minWidth: 520, maxWidth: .infinity)

                    // Right Contextual Inspector
                    rightInspector
                        .frame(minWidth: 230, maxWidth: 280)
                }
            }
        }
        .task {
            await refreshDiscovery()
        }
        .onChange(of: store.contextGenerationID) { _, _ in
            commits = []
            selectedCommitSHAs = []
            availableSources = []
            canvasCandidates = []
            conflictReport = nil
            strategyResult = nil
            simulationAttempt = nil
            evaluationResult = nil
            prDraft = nil
            statusBanner = nil
            drawerLogs = []
            Task { await refreshDiscovery() }
        }
    }

    // MARK: - Top Navigation Bar

    private var topNavBar: some View {
        @Bindable var store = store
        return HStack(spacing: 10) {
            Picker("Repository", selection: Binding(
                get: { store.gitSelectedRepoID ?? selectedRepo?.id ?? "" },
                set: { newID in
                    store.gitSelectedRepoID = newID
                    Task { await loadRepoDetails() }
                }
            )) {
                ForEach(store.gitDiscovery?.repositories ?? []) { repo in
                    Text("\(repo.name) (\(repo.classification.rawValue))").tag(repo.id)
                }
            }
            .frame(maxWidth: 240)

            Chip(text: "Target: \(selectedRepo?.defaultBranch ?? store.selectedTargetBranch)", color: .green, systemImage: "shield.fill")

            Picker("Mode", selection: $store.gitOrchestrationMode) {
                ForEach(GitOrchestrationMode.allCases, id: \.self) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .frame(maxWidth: 190)

            if let run = store.gitActiveRun {
                Chip(text: run.state.rawValue, color: run.state == .readyForReview ? .green : .blue, systemImage: "gearshape.2")
            }

            Chip(text: "Workers: \(store.state.onlineCount)/\(store.state.hostOrder.count)", color: store.state.onlineCount > 0 ? .green : .gray)
            Chip(text: "Approvals: \(store.gitPendingApprovalsCount)", color: store.gitPendingApprovalsCount > 0 ? .orange : .gray)

            Spacer()

            Picker("View", selection: $store.gitSimpleMode) {
                Text("Simple").tag(true)
                Text("Advanced (13 Views)").tag(false)
            }
            .pickerStyle(.segmented)
            .frame(width: 210)

            Button {
                Task {
                    await store.refreshProjectGitContext()
                    await refreshDiscovery()
                }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .controlSize(.small)

            if !store.gitSimpleMode {
                Button {
                    showBottomDrawer.toggle()
                } label: {
                    Label(showBottomDrawer ? "Hide Drawer" : "Drawer", systemImage: "rectangle.bottomthird.inset.filled")
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var quickGitActionBar: some View {
        @Bindable var store = store
        return HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.merge")
                .foregroundStyle(.green)
            TextField("Commit message (optional — auto-filled if blank)…", text: $store.gitQuickCommitMessage)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 240)

            Button {
                Task { await store.commitProjectChanges(push: false) }
            } label: {
                Label("Commit All Changes (\(store.changedProjectFiles.count))", systemImage: "checkmark.circle.fill")
            }
            .buttonStyle(.bordered)
            .tint(.green)
            .disabled(store.isRunningGitQuickAction || store.changedProjectFiles.isEmpty)

            Button {
                Task { await store.mergeAllBranchesAndCommit(push: false) }
            } label: {
                Label("Merge All & Commit", systemImage: "arrow.triangle.merge")
            }
            .buttonStyle(.bordered)
            .disabled(store.isRunningGitQuickAction)

            Button {
                Task { await store.mergeAllBranchesAndCommit(push: true) }
            } label: {
                Label("Merge All, Commit & Push", systemImage: "arrow.up.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.isRunningGitQuickAction)

            if store.isRunningGitQuickAction {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.background.secondary)
    }

    @ViewBuilder
    private var gitQualityGateStrip: some View {
        let gateEval = store.unifiedQualitySnapshot?.gitGateEvaluation
        HStack(spacing: 8) {
            Text("Quality Pipeline:")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(GitQualityPipelineStage.allCases) { stage in
                let isCurrent = gateEval?.currentStage == stage
                Chip(text: stage.rawValue, color: isCurrent ? (gateEval?.readinessState == .blocked ? .red : .green) : .gray)
            }
            Spacer()
            if let gateEval {
                Chip(text: gateEval.readinessState.rawValue, color: gateEval.canRelease ? .green : (gateEval.canMerge ? .orange : .red))
                Text(gateEval.blockingSummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text("Quality gates not assessed yet")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Button("Evaluate Gates") {
                store.runUnifiedQualityWorkflow(.preReleaseVerification, scope: .preMerge)
            }
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.background.tertiary)
    }

    private var simpleGitDashboard: some View {
        let changed = store.changedProjectFiles
        let branches = (store.gitDiscovery?.branches ?? []).filter { selectedRepo == nil || $0.repoID == selectedRepo?.id }
        return HSplitView {
            // Left: Changed files ready to commit
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Changed Files (\(changed.count))").font(.headline)
                    Spacer()
                    if changed.isEmpty {
                        Chip(text: "Clean", color: .green)
                    }
                }
                if changed.isEmpty {
                    ContentUnavailableView("Working Tree Clean", systemImage: "checkmark.seal", description: Text("No uncommitted changes in \(URL(fileURLWithPath: store.projectFolderPath).lastPathComponent)."))
                } else {
                    List(changed, id: \.self) { file in
                        HStack {
                            Image(systemName: "doc.badge.plus").foregroundStyle(.orange)
                            Text(file).font(.callout.monospaced())
                        }
                    }
                }
            }
            .padding(12)
            .frame(minWidth: 260)

            // Center: Local branches & unmerged status
            VStack(alignment: .leading, spacing: 8) {
                Text("Branches (\(branches.count))").font(.headline)
                List(branches) { b in
                    HStack {
                        Image(systemName: b.isProtected ? "shield.fill" : "arrow.triangle.branch")
                            .foregroundStyle(b.isCurrent ? .green : .secondary)
                        Text(b.name).font(.callout.monospaced())
                        if b.isCurrent { Chip(text: "HEAD", color: .green) }
                        Spacer()
                        if b.aheadCount > 0 || b.behindCount > 0 {
                            Chip(text: "+\(b.aheadCount)/-\(b.behindCount)", color: .orange)
                        }
                        Text(String(b.commitSHA.prefix(7))).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
            .frame(minWidth: 260)

            // Right: Recent Commits
            VStack(alignment: .leading, spacing: 8) {
                Text("Recent Commits (\(commits.count))").font(.headline)
                List(commits.prefix(25)) { c in
                    HStack {
                        Text(c.shortSHA).font(.caption.monospaced()).foregroundStyle(.secondary)
                        Text(c.subject).font(.callout).lineLimit(1)
                        Spacer()
                        Text(c.authorName).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
            .frame(minWidth: 280)
        }
    }

    // MARK: - Central Content Router

    @ViewBuilder
    private var centralContent: some View {
        switch section {
        case .overview:
            overviewView
        case .topology:
            topologyView
        case .commitGraph:
            CommitDAGListView(commits: commits, selectedSHAs: $selectedCommitSHAs) {
                let chosen = commits.filter { selectedCommitSHAs.contains($0.sha) }
                for c in chosen where !canvasCandidates.contains(where: { $0.immutableCommitSHA == c.sha }) {
                    canvasCandidates.append(GitIntegrationCandidateNode(
                        repoID: selectedRepo?.id ?? "fleet",
                        title: c.subject,
                        immutableCommitSHA: c.sha,
                        branchName: c.branchRefs.first ?? c.shortSHA,
                        authorAgentID: c.authorName,
                        baseRevisionSHA: c.parentSHAs.first ?? ""
                    ))
                }
                section = .reconciliationCanvas
            }
        case .branchExplorer:
            branchExplorerView
        case .subtreeExplorer:
            subtreeExplorerView
        case .worktrees:
            worktreesView
        case .reconciliationCanvas:
            reconciliationCanvasView
        case .conflictAnalysis:
            ConflictHeatmapAndDiffView(report: conflictReport)
        case .mergeQueue:
            mergeQueueView
        case .releaseManagement, .rollbackRecovery:
            releaseAndRecoveryView
        case .analytics:
            analyticsView
        case .history:
            historyAndBenchmarkView
        }
    }

    // MARK: - Section Views

    private var overviewView: some View {
        let repos = store.gitDiscovery?.repositories ?? []
        return List(repos) { repo in
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(repo.name).font(.headline)
                    Text(repo.path).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                Chip(text: repo.classification.rawValue, color: .blue)
                Chip(text: repo.syncState.label, color: .green)
                if repo.dirtyFileCount > 0 {
                    Chip(text: "\(repo.dirtyFileCount) dirty", color: .orange)
                }
            }
        }
    }

    private var topologyView: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Layout", selection: $topologyLayout) {
                    ForEach(TopologyLayoutMode.allCases, id: \.self) { l in
                        Text(l.rawValue).tag(l)
                    }
                }
                .frame(maxWidth: 260)
                TextField("Filter nodes…", text: $searchFilter)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 200)
                Spacer()
            }
            .padding(8)
            Divider()
            if let disc = store.gitDiscovery {
                let snap = buildFilteredTopology(disc: disc)
                GitTopologyGraphCanvas(snapshot: snap, selectedNodeID: $selectedTopologyNodeID)
            } else {
                ProgressView("Discovering repositories…")
            }
        }
    }

    private var branchExplorerView: some View {
        let branches = (store.gitDiscovery?.branches ?? []).filter { selectedRepo == nil || $0.repoID == selectedRepo?.id }
        return List(branches) { b in
            HStack {
                Image(systemName: b.isProtected ? "shield.fill" : "arrow.triangle.branch")
                    .foregroundStyle(b.isCurrent ? .green : .secondary)
                Text(b.name).font(.callout.monospaced())
                if b.isCurrent { Chip(text: "HEAD", color: .green) }
                if b.isStale { Chip(text: "Stale", color: .gray) }
                Spacer()
                if b.aheadCount > 0 || b.behindCount > 0 {
                    Chip(text: "+\(b.aheadCount)/-\(b.behindCount)", color: .amberOrOrange)
                }
                Text(String(b.commitSHA.prefix(7))).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
        }
    }

    private var subtreeExplorerView: some View {
        let subtrees = store.gitDiscovery?.subtrees ?? []
        return List(subtrees) { s in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("\(s.repoID): \(s.prefixPath)").font(.headline.monospaced())
                    Spacer()
                    Chip(text: s.mechanism.rawValue, color: .purple)
                    Chip(text: s.divergenceStatus.label, color: .orange)
                }
                Text("Upstream: \(s.upstreamRepoURL) (\(s.upstreamRef)) · Last Sync: \(s.lastSynchronizedSHA?.prefix(7) ?? "unknown")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    private var worktreesView: some View {
        let wts = (store.gitDiscovery?.worktrees ?? []).filter { selectedRepo == nil || $0.repoID == selectedRepo?.id }
        return List(wts) { wt in
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(wt.path).font(.callout.monospaced())
                    Text("Branch: \(wt.branchName) · SHA: \(wt.headSHA.prefix(7))").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if wt.isMainWorktree { Chip(text: "Main", color: .blue) }
                if wt.isDirty { Chip(text: "Human Dirty (\(wt.dirtyFiles.count))", color: .orange) }
                if wt.isPrunable { Chip(text: "Prunable", color: .gray) }
            }
        }
    }

    /// 3-region Visual Reconciliation Canvas (Section 8)
    private var reconciliationCanvasView: some View {
        HSplitView {
            // Left Panel: Available Sources
            VStack(alignment: .leading, spacing: 8) {
                Text("Available Sources").font(.headline).padding([.top, .horizontal], 10)
                List(availableSources) { src in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(src.branchName).font(.callout.monospaced().weight(.semibold))
                            Spacer()
                            Button("Add") {
                                if !canvasCandidates.contains(where: { $0.id == src.id }) {
                                    canvasCandidates.append(src)
                                }
                            }
                            .controlSize(.mini)
                        }
                        Text("\(src.authorAgentID) · \(src.modelID) @ \(src.machineID)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .draggable(src.id)
                }
            }
            .frame(minWidth: 200, maxWidth: 250)

            // Center Panel: Reconciliation Canvas (Drag & Drop + Keyboard Accessible)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Reconciliation Canvas (\(canvasCandidates.count) candidates)").font(.headline)
                    Spacer()
                    Button("Analyze") { Task { await runAnalysis() } }.controlSize(.small)
                    Button("Simulate") { Task { await runSimulation() } }.buttonStyle(.borderedProminent).controlSize(.small)
                    Button("Create PR Draft") { Task { await createPRDraft() } }.controlSize(.small)
                }
                .padding([.top, .horizontal], 10)

                if canvasCandidates.isEmpty {
                    ContentUnavailableView(
                        "Drop or Add Integration Sources",
                        systemImage: "arrow.triangle.merge",
                        description: Text("Drag sources from the left panel or use Add / keyboard controls. Dragging never mutates Git.")
                    )
                } else {
                    List {
                        ForEach(Array(canvasCandidates.enumerated()), id: \.element.id) { idx, cand in
                            HStack {
                                Text("\(idx + 1).").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(cand.branchName).font(.callout.monospaced().weight(.semibold))
                                    Text("\(cand.immutableCommitSHA.prefix(7)) · \(cand.title)").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("↑") {
                                    if idx > 0 { canvasCandidates.swapAt(idx, idx - 1) }
                                }.controlSize(.mini).disabled(idx == 0)
                                Button("↓") {
                                    if idx + 1 < canvasCandidates.count { canvasCandidates.swapAt(idx, idx + 1) }
                                }.controlSize(.mini).disabled(idx + 1 >= canvasCandidates.count)
                                Button("Remove") {
                                    canvasCandidates.removeAll { $0.id == cand.id }
                                }.controlSize(.mini)
                            }
                            .padding(4)
                        }
                    }
                }

                if let strat = strategyResult {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Chip(text: strat.recommendedStrategy.kind.rawValue, color: .purple, systemImage: "wand.and.stars")
                            Text(strat.recommendedStrategy.rationale).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(10)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                    .padding([.horizontal, .bottom], 10)
                }
            }
            .dropDestination(for: String.self) { items, _ in
                for id in items {
                    if let src = availableSources.first(where: { $0.id == id }),
                       !canvasCandidates.contains(where: { $0.id == src.id }) {
                        canvasCandidates.append(src)
                    }
                }
                return true
            }
        }
    }

    private var mergeQueueView: some View {
        ContentUnavailableView("Merge Queue", systemImage: "list.number", description: Text("Validated, approved candidates appear here before protected-branch integration."))
    }

    private var releaseAndRecoveryView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Release Timeline & Recovery Checkpoints").font(.headline)
            if let cp = store.gitActiveRun?.recoveryCheckpoint {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pre-Integration SHA: \(cp.preIntegrationSHA.prefix(7))").font(.callout.monospaced())
                    Text("Recovery Policy: \(cp.externalSideEffectsNote)").font(.caption).foregroundStyle(.secondary)
                }
                .padding(12)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
            } else {
                Text("Run a reconciliation simulation to capture a pre-integration recovery checkpoint.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(16)
    }

    private var analyticsView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Model Contribution & Capability Profiles").font(.headline)
            Text("Tracks net engineering outcomes (penalizing regressions, reverts, and human rework) across 9 capabilities.")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(16)
    }

    private var historyAndBenchmarkView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Acceptance Scenarios & Reconciliation History").font(.headline)
                Spacer()
                Button("Run 20-Scenario Verification") {
                    Task {
                        let rep = await store.gitCoordinator.runAllAcceptanceScenarios()
                        benchmarkReport = rep
                        drawerLogs.append("Acceptance suite: \(rep.passedCount)/\(rep.totalScenarios) passed -> \(rep.reportHTMLPath)")
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            if let rep = benchmarkReport {
                Text("Passed \(rep.passedCount)/\(rep.totalScenarios) · \(rep.improvementLoopSummary)")
                    .font(.callout.weight(.semibold))
                List(rep.scenarios) { s in
                    HStack {
                        Chip(text: s.passed ? "PASS" : "FAIL", color: s.passed ? .green : .red)
                        Text("#\(s.id) \(s.title)").font(.callout)
                        Spacer()
                        Text(s.actualBehavior).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            } else {
                Spacer()
            }
        }
        .padding(16)
    }

    // MARK: - Right Inspector & Bottom Drawer

    private var rightInspector: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Evidence & Decision Inspector").font(.headline)
            if let attempt = simulationAttempt {
                Chip(text: attempt.succeeded ? "Simulation Passed" : "Simulation Conflict", color: attempt.succeeded ? .green : .red)
                Text("Isolated WT: \(URL(fileURLWithPath: attempt.isolatedWorktreePath).lastPathComponent)")
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                Text("Conflicts: \(attempt.conflictsDetected.count)").font(.caption)
            }
            if let draft = prDraft {
                Divider()
                Text("PR Draft Ready").font(.subheadline.weight(.semibold))
                Text(draft.title).font(.caption.monospaced())
            }
            if let report = conflictReport {
                Divider()
                Text("Conflicts: \(report.conflicts.filter(\.isConfirmedConflict).count) confirmed, \(report.overlappingCleanFiles.count) clean overlap")
                    .font(.caption)
            }
            Spacer()
        }
        .padding(12)
    }

    private var bottomExecutionDrawer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Execution & Agent Logs").font(.caption.weight(.semibold))
                Spacer()
                Text("\(drawerLogs.count) event(s)").font(.caption2).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(drawerLogs.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(10)
        .background(.background.secondary)
    }

    // MARK: - Actions

    private func refreshDiscovery() async {
        let root = URL(fileURLWithPath: store.projectFolderPath).deletingLastPathComponent().path
        let disc = await store.gitCoordinator.discovery.discoverWorkspace(rootPath: root, extraRepoPaths: [store.projectFolderPath])
        store.gitDiscovery = disc
        if store.gitSelectedRepoID == nil {
            store.gitSelectedRepoID = disc.repositories.first?.id
        }
        drawerLogs.append("Discovered \(disc.repositories.count) repos, \(disc.branches.count) branches, \(disc.worktrees.count) worktrees, \(disc.subtrees.count) subtrees.")
        await loadRepoDetails()
    }

    private func loadRepoDetails() async {
        guard let repo = selectedRepo else { return }
        let loadedCommits = await store.gitCoordinator.discovery.loadCommitDAG(repoPath: repo.path, repoID: repo.id, limit: 60)
        commits = loadedCommits
        let branches = (store.gitDiscovery?.branches ?? []).filter { $0.repoID == repo.id && !$0.isCurrent }
        availableSources = branches.map { b in
            GitIntegrationCandidateNode(
                repoID: repo.id,
                title: "Branch \(b.name)",
                immutableCommitSHA: b.commitSHA,
                branchName: b.name,
                authorAgentID: b.authorAgentID ?? "developer",
                modelID: b.modelID ?? "local",
                machineID: b.machineID ?? repo.machineID,
                baseRevisionSHA: repo.headSHA
            )
        }
    }

    private func runAnalysis() async {
        guard let repo = selectedRepo, !canvasCandidates.isEmpty else { return }
        let rep = await store.gitCoordinator.conflicts.analyze(
            repoPath: repo.path,
            targetBranch: repo.defaultBranch,
            targetSHA: repo.headSHA,
            candidates: canvasCandidates
        )
        conflictReport = rep
        strategyResult = await store.gitCoordinator.strategies.generateStrategies(
            targetBranch: repo.defaultBranch,
            targetRevisionSHA: repo.headSHA,
            candidates: canvasCandidates,
            conflicts: rep.conflicts
        )
        drawerLogs.append("Analyzed \(canvasCandidates.count) candidate(s): \(rep.conflicts.count) finding(s).")
    }

    private func runSimulation() async {
        guard let repo = selectedRepo, !canvasCandidates.isEmpty else { return }
        if strategyResult == nil { await runAnalysis() }
        guard let strat = strategyResult?.recommendedStrategy else { return }
        let plan = GitReconciliationPlanNode(
            repoID: repo.id,
            targetBranch: repo.defaultBranch,
            pinnedTargetSHA: repo.headSHA,
            candidates: canvasCandidates,
            selectedStrategy: strat,
            alternativeStrategies: strategyResult?.alternatives ?? []
        )
        let run = await store.gitCoordinator.stateMachine.createRun(plan: plan, mode: store.gitOrchestrationMode)
        store.gitActiveRun = run
        do {
            let attempt = try await store.gitCoordinator.stateMachine.simulateInIsolatedWorktree(runID: run.id, repoPath: repo.path)
            simulationAttempt = attempt
            store.gitActiveRun = await store.gitCoordinator.stateMachine.loadRun(id: run.id)
            drawerLogs.append("Isolated simulation \(attempt.succeeded ? "PASSED" : "CONFLICT"): \(attempt.isolatedWorktreePath)")
        } catch {
            statusBanner = error.message
            drawerLogs.append("Simulation error: \(error.message)")
        }
    }

    private func createPRDraft() async {
        guard let run = store.gitActiveRun else { return }
        let draft = await store.gitCoordinator.github.buildPullRequestDraft(
            plan: run.plan,
            evaluation: evaluationResult,
            resolvedConflicts: conflictReport?.conflicts ?? [],
            artefactLinks: []
        )
        prDraft = draft
        drawerLogs.append("Generated auditable PR draft: \(draft.title)")
    }

    private func buildFilteredTopology(disc: WorkspaceDiscoveryResult) -> RepositoryTopologySnapshot {
        let base = RepositoryTopologySnapshot(
            layout: topologyLayout,
            nodes: disc.repositories.map {
                TopologyGraphNode(
                    id: "repo:\($0.id)",
                    kind: .repository,
                    label: $0.name,
                    subtitle: $0.classification.rawValue,
                    repoID: $0.id,
                    syncState: $0.syncState,
                    machineID: $0.machineID,
                    isProtected: $0.isProtected
                )
            },
            edges: []
        )
        if searchFilter.trimmingCharacters(in: .whitespaces).isEmpty { return base }
        let q = searchFilter.lowercased()
        return RepositoryTopologySnapshot(
            layout: base.layout,
            nodes: base.nodes.filter { $0.label.lowercased().contains(q) || $0.subtitle.lowercased().contains(q) },
            edges: base.edges
        )
    }
}

private extension Color {
    static let amberOrOrange = Color.orange
}
