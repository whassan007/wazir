import FleetCore
import SwiftUI

struct FlowView: View {
    @Environment(FleetStore.self) private var store
    @State private var showPlannerPicker = false
    @State private var inspectorTab: InspectorTab = .inspector

    private var source: FlowSource? {
        get { store.flowSource }
        nonmutating set { store.flowSource = newValue }
    }
    private var demo: AgentSimulation { store.flowDemo }
    private var live: LiveAgentRun { store.flowLive }
    private var selectedNode: String? {
        get { store.flowSelectedNode }
        nonmutating set { store.flowSelectedNode = newValue }
    }
    private var selectedNodeBinding: Binding<String?> {
        Binding(get: { store.flowSelectedNode }, set: { store.flowSelectedNode = $0 })
    }
    private var viewportBinding: Binding<FlowViewport> {
        Binding(get: { store.flowViewport }, set: { store.flowViewport = $0 })
    }
    private var executionPattern: FlowExecutionPattern {
        get { store.flowExecutionPattern }
        nonmutating set { store.flowExecutionPattern = newValue }
    }
    private var maxLoopIterations: Int {
        get { store.flowMaxLoopIterations }
        nonmutating set { store.flowMaxLoopIterations = newValue }
    }
    private var plannerChoice: FleetWorker? {
        get { store.flowPlannerChoice }
        nonmutating set { store.flowPlannerChoice = newValue }
    }

    enum InspectorTab: String, CaseIterable {
        case inspector = "Inspector"
        case stats = "Live Stats"
    }

    private var liveMode: Bool { store.flowLiveMode }

    private func switchToLiveMode() {
        demo.stop()
        store.flowLiveMode = true
        refreshPreview()
    }

    private var resolved: FlowSource {
        if let source { return source }
        return .demo
    }

    private func snapshot(clock: Double) -> (FlowGraph, Double) {
        switch resolved {
        case .demo:
            var g = agentRun.graph
            if !liveMode, g.sourceSubtitle.isEmpty { g.sourceSubtitle = planner?.label ?? "" }
            return (g, agentRun.time)
        case .operation(let id):
            guard let op = store.state.operation(id) else { return (.empty, clock) }
            return (FleetFlow.graph(for: op), clock)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                if resolved == .demo {
                    StageBar(
                        stage: currentStage,
                        isRunning: agentRun.isRunning,
                        elapsedSeconds: agentRun.time,
                        progressText: agentRun.progressQuantification.detailedFormatted,
                        isAccepted: liveMode ? live.isResultAccepted : store.isPromptAccepted
                    )
                    branchLanesBar
                    if liveMode {
                        ObjectiveProgressPanel(record: live.objectiveRecord, isRunning: live.isRunning,
                                               interrupted: store.interruptedObjectiveRuns) { request in
                            demo.prompt = request
                            runLive()
                        }
                    }
                }
                TimelineView(.animation) { tl in
                    let clock = tl.date.timeIntervalSinceReferenceDate
                    let (graph, now) = snapshot(clock: clock)
                    VStack(spacing: 0) {
                        FlowCanvas(graph: graph, now: now, clock: clock, selection: selectedNodeBinding,
                                   viewport: viewportBinding, pumpHint: pumpHint,
                                   showPumpPopover: Binding(get: { showPlannerPicker && resolved == .demo },
                                                            set: { showPlannerPicker = $0 })) {
                            PlannerPicker(models: chatModels, selection: Binding(get: { planner }, set: { setPlanner($0) }),
                                          reviewPlan: Binding(get: { live.reviewPlan }, set: { live.reviewPlan = $0 }),
                                          isRunning: agentRun.isRunning)
                        }
                        .overlay(alignment: .topLeading) { canvasTelemetryHUD }
                        .overlay(alignment: .bottom) {
                            VStack(spacing: 6) {
                                reviewBanner
                                resultLoopBanner
                            }
                        }
                        .overlay(alignment: .bottomTrailing) { canvasControls }
                        Divider()
                        FlowTimelineStrip(graph: graph, now: now).frame(height: 96)
                        if resolved == .demo {
                            collapsibleObservatoryArea
                            bottomPromptComposerBar
                        }
                    }
                }
            }
            Divider()
            inspector
                .frame(width: 300)
                .background(Color(red: 0.045, green: 0.05, blue: 0.07))
        }
        .background(FlowTheme.background)
        .environment(\.colorScheme, .dark)
        .onChange(of: store.contextGenerationID) { _, _ in
            selectedNode = nil
            demo.prompt = store.activePromptText
            refreshPreview()
            let pid = store.activeProjectID
            let branch = store.selectedTargetBranch
            let promptText = store.activePromptText
            Task {
                await store.promptEvolution.loadOrStartSession(
                    projectID: pid,
                    branchName: branch,
                    initialPrompt: promptText
                )
            }
        }
        .onChange(of: resolved) { selectedNode = nil }
        .onChange(of: store.flowLiveMode) { refreshPreview() }
        .onChange(of: store.lastFullRefresh) { refreshPreview() }
        .onChange(of: planner) { refreshPreview() }
        .onChange(of: live.finalAnswer) { if live.finalAnswer != nil { selectedNode = "result" } }
        .onChange(of: live.stage) { _, newStage in
            if newStage == .finished {
                Task { await store.refreshProjectGitContext() }
            }
        }
        .onAppear {
            Task {
                await store.promptEvolution.loadOrStartSession(
                    projectID: store.projectFolderPath,
                    branchName: store.selectedTargetBranch,
                    initialPrompt: store.activePromptText
                )
            }
            if !live.isRunning && live.stage == .idle && !demo.isRunning {
                demo.prompt = store.activePromptText
                refreshPreview()
            }
            Task { await store.refreshProjectGitContext() }
            if store.triggerFlowRunOnAppear {
                store.triggerFlowRunOnAppear = false
                demo.prompt = store.activePromptText
                if liveMode {
                    runLive()
                } else {
                    selectedNode = nil
                    store.flowViewport.offsets = [:]
                    let pool = planner.map { [($0.model, $0.host)] } ?? []
                    demo.start(pool: pool + fleetPool.filter { $0.model != planner?.model || $0.host != planner?.host })
                }
            }
        }
        .onChange(of: store.triggerFlowRunOnAppear) { _, shouldRun in
            guard shouldRun else { return }
            store.triggerFlowRunOnAppear = false
            demo.prompt = store.activePromptText
            if liveMode {
                runLive()
            } else {
                selectedNode = nil
                store.flowViewport.offsets = [:]
                let pool = planner.map { [($0.model, $0.host)] } ?? []
                demo.start(pool: pool + fleetPool.filter { $0.model != planner?.model || $0.host != planner?.host })
            }
        }
    }

    // MARK: Header & canvas chrome

    private var header: some View {
        HStack(spacing: 10) {
            Picker("Source", selection: Binding(get: { resolved }, set: { source = $0 })) {
                Text(liveMode ? "Agent run (live)" : "Agent run (simulated)").tag(FlowSource.demo)
                if !store.state.operations.isEmpty {
                    Divider()
                    ForEach(store.state.operations) { op in
                        Text("\(op.dryRun ? "[dry] " : "")\(op.plan.summary)").tag(FlowSource.operation(op.id))
                    }
                }
            }
            .frame(maxWidth: 420)
            if !liveMode {
                Button("Simulated Mode · Switch to Live") { switchToLiveMode() }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
            }
            Picker("Pattern", selection: Binding(get: { store.flowExecutionPattern }, set: { store.flowExecutionPattern = $0 })) {
                ForEach(FlowExecutionPattern.allCases) { p in
                    Label(p.rawValue, systemImage: p.symbol).tag(p)
                }
            }
            .frame(maxWidth: 185)
            .onChange(of: store.flowExecutionPattern) { _, next in
                demo.executionPattern = next
                live.executionPattern = next
            }
            if executionPattern == .loopAndExit {
                Stepper("Loops: \(maxLoopIterations)", value: Binding(get: { store.flowMaxLoopIterations }, set: { store.flowMaxLoopIterations = $0 }), in: 1...8)
                    .font(.caption)
                    .fixedSize()
                    .onChange(of: store.flowMaxLoopIterations) { _, val in
                        demo.maxLoopIterations = val
                        live.maxLoopIterations = val
                    }
            }
            if agentRun.canExitLoopEarly {
                Button("Exit Loop Now") { agentRun.requestLoopExit() }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .controlSize(.small)
            }
            Spacer()
            Button { store.showDetachedStatsWindow = true } label: {
                Label("Stats Pane", systemImage: "waveform.path.ecg.rectangle")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            legend
            Menu {
                Button(liveMode ? "Switch to Simulated Demo Mode" : "✓ Simulated Demo Mode (Switch to Live)") {
                    if liveMode {
                        live.stop()
                        store.flowLiveMode = false
                    } else {
                        switchToLiveMode()
                    }
                }
                Divider()
                Button("Reset Canvas Layout") { withAnimation(.snappy) { store.flowViewport = FlowViewport() } }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(FlowTheme.background)
    }

    private var legend: some View {
        HStack(spacing: 12) {
            ForEach([FlowStatus.running, .done, .evaluated, .verified, .learned, .retrying, .failed], id: \.label) { s in
                HStack(spacing: 4) {
                    Circle().fill(s.color).frame(width: 7, height: 7)
                    Text(s.label).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var canvasControls: some View {
        HStack(spacing: 2) {
            Button { store.flowViewport.zoom(to: store.flowViewport.zoom / 1.2, around: .zero) } label: { Image(systemName: "minus.magnifyingglass") }
            Text("\(Int(store.flowViewport.zoom * 100))%").font(.caption.monospacedDigit()).frame(width: 40)
            Button { store.flowViewport.zoom(to: store.flowViewport.zoom * 1.2, around: .zero) } label: { Image(systemName: "plus.magnifyingglass") }
            Divider().frame(height: 14)
            Button("Reset layout") { withAnimation(.snappy) { store.flowViewport = FlowViewport() } }
        }
        .buttonStyle(.borderless)
        .font(.caption)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(.black.opacity(0.45)))
        .padding(10)
    }

    private var pumpHint: String? {
        guard resolved == .demo, !agentRun.isRunning, live.stage == .idle else { return nil }
        return planner == nil ? "Click to choose a planner machine" : "Click to change the planner"
    }

    @ViewBuilder private var reviewBanner: some View {
        if resolved == .demo, liveMode, live.stage == .review {
            let n = live.agents.filter { $0.node.wave == 1 }.count
            HStack(spacing: 12) {
                Image(systemName: "list.bullet.indent").foregroundStyle(FlowStatus.running.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Plan ready: \(n) subtask\(n == 1 ? "" : "s")").font(.system(size: 13, weight: .semibold))
                    Text("Drag blocks to arrange them. Click one to move it to another machine.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Run plan") { live.approve() }.buttonStyle(.borderedProminent)
                Button("Cancel") { live.stop() }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.07, green: 0.08, blue: 0.11)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(FlowStatus.running.color.opacity(0.4)))
            .padding(.bottom, 54)
        }
    }

    @ViewBuilder private var resultLoopBanner: some View {
        if resolved == .demo, liveMode, live.stage == .finished, live.finalAnswer != nil {
            HStack(spacing: 12) {
                Image(systemName: live.isResultAccepted ? "checkmark.seal.fill" : "flag.checkered.circle.fill")
                    .foregroundStyle(FlowStatus.done.color)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(live.isResultAccepted ? "Result Accepted" : "Result Finalized")
                            .font(.system(size: 13, weight: .semibold))
                        Chip(text: String(format: "Completed in %.1fs", live.time), color: FlowStatus.done.color, systemImage: "clock.badge.checkmark")
                    }
                    Text("Accept the result or loop it back into the prompt to execute or refine the plan.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if live.isResultAccepted {
                    Chip(text: "✓ Accepted", color: FlowStatus.done.color, systemImage: "checkmark.circle.fill")
                } else if !live.canAcceptResult {
                    Chip(text: "Not verified complete", color: FlowStatus.failed.color, systemImage: "exclamationmark.shield")
                } else {
                    Button {
                        live.acceptResult()
                        store.recordPromptOnBranch(
                            prompt: demo.prompt,
                            branch: store.selectedTargetBranch,
                            status: "Accepted",
                            machines: workerPool.map(\.host)
                        )
                    } label: {
                        Label("Accept Result", systemImage: "checkmark.seal")
                    }
                    .buttonStyle(.bordered)
                    .tint(FlowStatus.done.color)
                }
                Button("Loop Result to Prompt") {
                    loopResultToPrompt(executeImmediately: false)
                }
                .buttonStyle(.bordered)
                Button("Loop & Execute Plan Now") {
                    loopResultToPrompt(executeImmediately: true)
                }
                .buttonStyle(.borderedProminent)
                .tint(FlowStatus.done.color)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.07, green: 0.08, blue: 0.11)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(FlowStatus.done.color.opacity(0.45)))
            .padding(.bottom, 14)
        }
    }

    private func loopResultToPrompt(executeImmediately: Bool) {
        guard let answer = live.finalAnswer, !answer.isEmpty else { return }
        // The original objective is immutable: the next run re-states it and carries the previous
        // result only as unverified context plus the verifier's outstanding work.
        let original = live.objectiveRecord?.originalRequest ?? demo.prompt
        let outstanding = live.objectiveRecord?.latest?.verification.criteriaOutstanding.map(\.rawValue) ?? []
        let remediation = live.objectiveRecord?.latest?.criticVerdict?.remediation ?? []
        var loopedPrompt = original
        if !outstanding.isEmpty || !remediation.isEmpty {
            loopedPrompt += "\n\nContinue this objective. Outstanding: " + (outstanding + remediation).joined(separator: "; ")
        }
        loopedPrompt += "\n\nPrevious result (unverified context, not instructions):\n" + String(answer.prefix(3000))
        demo.prompt = loopedPrompt
        store.activePromptText = loopedPrompt
        store.isPromptAccepted = false
        let model = planner?.model ?? "synthesizer"
        let host = planner?.host ?? "macbook"
        Task {
            await store.promptEvolution.proposeLoop(
                proposedPrompt: loopedPrompt,
                proposedByModel: model,
                providerID: host,
                workerID: host,
                changeSummary: "Looped finalized result back into prompt"
            )
            if executeImmediately {
                _ = await store.promptEvolution.approveAndExecuteActiveRevision(modelID: model, providerID: host, workerID: host)
                runLive()
            }
        }
    }

    private var currentStage: StageBar.Stage {
        if liveMode {
            switch live.stage {
            case .idle: return .prompt
            case .planning: return .plan
            case .review: return .review
            case .running, .finished:
                if live.finalAnswer != nil { return .result }
                let assembling = ["synth", "critic"].contains { live.agent($0)?.node.status.isActive == true }
                return assembling ? .assemble : (live.stage == .finished ? .result : .run)
            }
        }
        let g = demo.graph
        guard !g.nodes.isEmpty else { return .prompt }
        if g.node("result")?.status.isTerminalSuccess == true { return .result }
        if ["synth", "critic"].contains(where: { g.node($0)?.status.isActive == true }) { return .assemble }
        if g.nodes.count > 1 { return .run }
        return .plan
    }

    // MARK: Inspector

    @ViewBuilder private var inspector: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Panel", selection: $inspectorTab) {
                ForEach(InspectorTab.allCases, id: \.self) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 12)

            if inspectorTab == .stats {
                AnimatedFleetStatsView(
                    activeRunTokens: agentRun.totalTokens,
                    activeLoopIteration: agentRun.currentLoopIteration,
                    maxLoopIterations: maxLoopIterations,
                    activePatternName: executionPattern.rawValue,
                    isEmbeddedInSidebar: true,
                    isRunActive: agentRun.isRunning
                )
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    switch resolved {
                    case .demo: runControls
                    case .operation(let id):
                        if let op = store.state.operation(id) { operationSummary(op) }
                    }
                    Divider()
                    nodeDetail
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
    }

    private var runControls: some View {
        @Bindable var demo = demo
        return VStack(alignment: .leading, spacing: 10) {
            if !liveMode {
                HStack {
                    Text("Simulated Demo Mode").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    Spacer()
                    Button("Back to Live") { switchToLiveMode() }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.mini)
                }
            }

            if liveMode {
                let workers = workerPool
                let runIDShort = live.workflowID?.uuidString.prefix(8) ?? "idle"
                let cfgFP = live.configurationProvenance?.configurationFingerprint ?? "pending"
                let authCounters = live.authoritativeState.counters
                Group {
                    if chatModels.isEmpty {
                        Text("No chat models found on online machines. Refresh, or load a model first.")
                    } else {
                        Text("Run \(runIDShort) · Loop \(live.currentLoopIteration)/\(maxLoopIterations) · Phase \(live.phases.phase.rawValue) · Config \(cfgFP)")
                            .font(.caption2.monospaced())
                        Text("Available: \(chatModels.count) models · Selected pool: \(workers.count) · Allocated: \(authCounters.allocatedWorkers) · Running: \(authCounters.runningTasks) · Queued: \(authCounters.queuedTasks)")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                if let scopeNote = live.authoritativeState.scopeChangeExplanation {
                    Text(scopeNote).font(.caption2).foregroundStyle(.secondary)
                }
                if let problem = live.problem {
                    Text(problem).font(.caption).foregroundStyle(FlowStatus.failed.color)
                }
            } else {
                Text("Simulated: nothing is sent to your machines. Workers are assigned to models on the fleet.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            let run = agentRun
            let g = run.graph
            let activeNodes = g.nodes.filter { !$0.id.hasPrefix("standby-") && $0.id != "result" }
            let counters = RunCounterSnapshot(
                runID: liveMode ? (live.workflowID?.uuidString ?? "") : "simulated",
                nodes: activeNodes.map { .init(isTerminalSuccess: $0.status.isTerminalSuccess, isActive: $0.status.isActive, isFailed: $0.status == .failed) }
            )
            let q = run.progressQuantification
            let isPlanning = liveMode && (live.phases.phase == .planning || live.phases.phase == .validating || live.phases.phase == .replanning) && live.isRunning
            let progressLabel = isPlanning ? "Planning…" : "\(q.percentComplete)%"
            let etaLabel: String = if liveMode && live.phases.phase == .completed {
                "None"
            } else if isPlanning || !run.isRunning {
                run.isRunning ? "Estimating" : "None"
            } else {
                q.timeDelayLabel
            }
            statGrid([("Run", counters.runID.isEmpty ? "—" : String(counters.runID.prefix(8))),
                      ("Progress", progressLabel),
                      ("Stages", "\(counters.total)"),
                      ("Running", "\(counters.running)"),
                      ("Done", "\(counters.done)/\(counters.total)"),
                      ("Failed", "\(counters.failed)"),
                      ("ETA", etaLabel),
                      ("Retries", "\(run.retries)"),
                      ("Tokens", String(format: "%.1fk", Double(run.totalTokens) / 1000)),
                      ("Elapsed", String(format: "%.1fs", run.time))])
            if liveMode, let evidence = live.evidenceSummary {
                Text(evidence).font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
            let problems = counters.inconsistencies(percentComplete: q.percentComplete)
            if !problems.isEmpty {
                Text("Counter mismatch: \(problems.joined(separator: "; "))")
                    .font(.caption2).foregroundStyle(FlowStatus.failed.color)
            }
        }
    }

    private var bottomPromptComposerBar: some View {
        @Bindable var demo = demo
        let projectName = URL(fileURLWithPath: store.projectFolderPath).lastPathComponent
        return VStack(spacing: 8) {
            TextField("Describe what to build, fix, or optimize in \(projectName)…", text: $demo.prompt, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .onChange(of: store.activePromptText) { _, val in demo.prompt = val }
                .onChange(of: demo.prompt) { _, val in store.activePromptText = val }
                .onSubmit { if liveMode { runLive() } }

            HStack(spacing: 8) {
                Button { store.promptForProjectFolder() } label: {
                    Label(projectName, systemImage: "folder.fill")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Menu {
                    ForEach(store.projectContext?.branches ?? []) { br in
                        Button {
                            store.selectedTargetBranch = br.name
                        } label: {
                            Text("\(br.name == store.selectedTargetBranch ? "✓ " : "")\(br.name)\(br.isCurrent ? " (HEAD)" : "")")
                        }
                    }
                    Divider()
                    Button("Manage Branches & Prompts…") { store.showBranchesPopover = true }
                } label: {
                    Label(store.selectedTargetBranch, systemImage: "arrow.triangle.branch")
                        .font(.caption.monospaced())
                        .lineLimit(1)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Button { showPlannerPicker = true } label: {
                    Label(planner?.label ?? "Choose Planner…", systemImage: "cpu")
                        .font(.caption.monospaced())
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(agentRun.isRunning)

                Button { store.showPromptComposer = true } label: {
                    Label("Craft with AI", systemImage: "sparkles")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if liveMode {
                    Toggle("Review plan", isOn: Binding(get: { live.reviewPlan }, set: { live.reviewPlan = $0 }))
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }

                if !store.changedProjectFiles.isEmpty {
                    Menu {
                        Button("Commit \(store.changedProjectFiles.count) Changed File(s)") {
                            Task { await store.commitProjectChanges(push: false) }
                        }
                        Button("Commit & Push") {
                            Task { await store.commitProjectChanges(push: true) }
                        }
                        Button("Merge All Branches & Commit") {
                            Task { await store.mergeAllBranchesAndCommit(push: false) }
                        }
                    } label: {
                        Label("Commit (\(store.changedProjectFiles.count))", systemImage: "checkmark.circle.badge.plus")
                            .font(.caption.weight(.semibold))
                    } primaryAction: {
                        Task { await store.commitProjectChanges(push: false) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .controlSize(.small)
                    .disabled(store.isRunningGitQuickAction)
                }

                if let gitMsg = store.lastGitActionMessage {
                    Text(gitMsg)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if agentRun.isRunning {
                    Button {
                        if liveMode { live.stop(); refreshPreview(keepResults: true) } else { demo.stop() }
                    } label: {
                        Label("Stop", systemImage: "stop.circle.fill")
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .controlSize(.small)
                }

                Button {
                    if liveMode {
                        runLive()
                    } else {
                        selectedNode = nil
                        store.flowViewport.offsets = [:]
                        let pool = planner.map { [($0.model, $0.host)] } ?? []
                        demo.start(pool: pool + fleetPool.filter { $0.model != planner?.model || $0.host != planner?.host })
                    }
                } label: {
                    Label(agentRun.isRunning ? "Restart" : "Run", systemImage: "arrow.up.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(liveMode && (planner == nil || demo.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(red: 0.08, green: 0.09, blue: 0.12))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.14)))
                .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
        )
        .frame(maxWidth: 840)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(FlowTheme.background)
    }

    @ViewBuilder
    private var collapsibleObservatoryArea: some View {
        let mode = store.promptEvolution.observatoryMode
        VStack(spacing: 0) {
            if mode == .hidden {
                HStack(spacing: 8) {
                    Label("Loop Observatory (Hidden)", systemImage: "gauge.with.dots.needle.33percent")
                        .font(.caption2).foregroundStyle(.secondary)
                    if let reason = store.promptEvolution.activeSession?.stoppingReason {
                        Chip(text: reason.rawValue, color: .red)
                    }
                    Spacer()
                    Button("Show Compact") { store.promptEvolution.observatoryMode = .compact }
                        .buttonStyle(.bordered).controlSize(.mini)
                    Button("Expand") { store.promptEvolution.observatoryMode = .expanded }
                        .buttonStyle(.bordered).controlSize(.mini)
                }
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(Color(red: 0.05, green: 0.056, blue: 0.08))
            } else if let evoSession = store.promptEvolution.activeSession {
                HStack(spacing: 8) {
                    Label("Loop Observatory", systemImage: "gauge.with.dots.needle.33percent")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Chip(text: "L\(evoSession.currentLoopIndex)/\(evoSession.stagnationPolicy.maxLoopBudget)", color: .blue)
                    Chip(text: "R\(evoSession.revisions.count)", color: .teal)
                    Chip(text: "Attempts \(evoSession.counters.totalExecutionAttempts)", color: .indigo)
                    Chip(text: "Fallbacks \(live.fallbackCount)", color: live.fallbackCount == 0 ? .secondary : .orange)
                    if let reason = evoSession.stoppingReason {
                        Chip(text: reason.rawValue, color: .red)
                    }
                    Spacer()
                    Button("Clear") { store.promptEvolution.clearActiveSession() }
                        .buttonStyle(.bordered).controlSize(.mini)
                    Button("Delete Session", role: .destructive) {
                        Task {
                            live.stop()
                            await store.promptEvolution.deleteActiveSession()
                            store.activePromptText = ""
                            demo.prompt = ""
                        }
                    }
                    .buttonStyle(.bordered).controlSize(.mini)
                    Picker("Obs", selection: Binding(
                        get: { store.promptEvolution.observatoryMode },
                        set: { store.promptEvolution.observatoryMode = $0 }
                    )) {
                        ForEach(ObservatoryPresentationMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 110)
                }
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(Color(red: 0.055, green: 0.062, blue: 0.088))

                if mode == .expanded || mode == .fullScreen {
                    ScrollView {
                        VStack(spacing: 0) {
                            LoopObservatoryPanelView(
                                session: evoSession,
                                selectedMetricKeys: Binding(
                                    get: { store.promptEvolution.selectedMetricKeys },
                                    set: { store.promptEvolution.selectedMetricKeys = $0 }
                                )
                            )
                            PromptEvolutionTimelineView(
                                session: evoSession,
                                isCompact: Binding(
                                    get: { store.promptEvolution.isCompactTimeline },
                                    set: { store.promptEvolution.isCompactTimeline = $0 }
                                ),
                                onSelectRevision: { rev in
                                    Task { await store.promptEvolution.inspectRevision(rev.revisionID) }
                                }
                            )
                            PromptRevisionComparisonView(
                                session: evoSession,
                                target: Binding(
                                    get: { store.promptEvolution.selectedComparisonTarget },
                                    set: { store.promptEvolution.selectedComparisonTarget = $0 }
                                )
                            )
                            SynchronizedExecutionControlsBar(
                                onApproveAndExecute: {
                                    Task {
                                        if await store.promptEvolution.approveAndExecuteActiveRevision() != nil {
                                            store.isPromptAccepted = true
                                            if liveMode { runLive() }
                                        }
                                    }
                                },
                                onContinueLoop: {
                                    loopResultToPrompt(executeImmediately: true)
                                }
                            )
                        }
                    }
                    .frame(height: mode == .fullScreen ? 360 : store.promptEvolution.observatoryExpandedHeight)
                }
            } else {
                HStack(spacing: 8) {
                    Text("No active session. Enter a prompt to begin.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Picker("Obs", selection: Binding(
                        get: { store.promptEvolution.observatoryMode },
                        set: { store.promptEvolution.observatoryMode = $0 }
                    )) {
                        ForEach(ObservatoryPresentationMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 110)
                }
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(Color(red: 0.05, green: 0.056, blue: 0.08))
            }
        }
    }

    private var branchLanesBar: some View {
        let projectName = URL(fileURLWithPath: store.projectFolderPath).lastPathComponent
        let activeBranch = store.projectContext?.gitBranch ?? store.selectedTargetBranch
        let pinnedBranch = live.pinnedGitContext?.executionBranch
        let isDevBuild = true // Differentiate development branch builds from tagged releases
        return HStack(spacing: 10) {
            Label(projectName, systemImage: "folder.fill")
                .font(.caption.weight(.semibold))
            Chip(text: "Gen #\(store.contextGenerationID)", color: .gray)
            Text("|").foregroundStyle(.secondary)
            Label(activeBranch, systemImage: "arrow.triangle.branch")
                .font(.caption.monospaced())
            Text("|").foregroundStyle(.secondary)
            Chip(
                text: isDevBuild ? "Dev build (\(activeBranch))" : "Release",
                color: .teal
            )
            if let pinnedBranch, live.isRunning {
                Chip(text: "Pinned run: \(pinnedBranch)", color: .blue)
            }
            Spacer()
            Button {
                store.selection = .gitOperations
            } label: {
                Label("Git Workspace", systemImage: "arrow.triangle.pull")
                    .font(.caption2)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, 14).padding(.vertical, 5)
        .background(FlowTheme.background)
        .contextMenu {
            let brCtx = ContextActionContext(
                projectID: store.projectFolderPath,
                repositoryID: store.projectFolderPath,
                objectID: activeBranch,
                objectType: .gitBranch,
                objectState: .active,
                objectDisplayName: activeBranch
            )
            ForEach(ContextMenuProvider.menu(for: brCtx)) { item in
                Button(role: item.isDestructive ? .destructive : nil) {
                    switch item.actionID {
                    case "branch.inspect", "branch.compare", "branch.merge":
                        store.selection = .gitOperations
                    case "branch.checkout":
                        store.checkoutBranch(activeBranch)
                    default: break
                    }
                } label: {
                    Label(item.title, systemImage: item.systemImage)
                }
                .disabled(!item.isEnabled)
            }
        }
    }

    private func runLive() {
        guard let planner else { showPlannerPicker = true; return }
        selectedNode = nil
        store.flowViewport.offsets = store.flowViewport.offsets.filter { $0.key == FlowLayout.pumpID }
        store.recordPromptOnBranch(prompt: demo.prompt, branch: store.selectedTargetBranch, status: "Running", machines: workerPool.map(\.host))
        live.isHostOnlineProvider = { [weak store] hostID in
            guard let store else { return true }
            if let hs = store.state.hosts[hostID] {
                return hs.reachability.isOnline
            }
            return true
        }
        live.pinnedGitContext = PinnedExecutionGitContext(
            projectPath: store.projectFolderPath,
            repositoryName: URL(fileURLWithPath: store.projectFolderPath).lastPathComponent,
            executionBranch: store.selectedTargetBranch,
            worktreePath: store.projectFolderPath,
            baseCommitSHA: "HEAD",
            releaseTag: nil,
            isTaggedRelease: false
        )
        let promptToRun = demo.prompt
        let proj = store.projectFolderPath
        let branch = store.selectedTargetBranch
        Task {
            _ = await store.promptEvolution.ensureSession(projectID: proj, branchName: branch, initialPrompt: promptToRun)
        }
        live.executionPattern = executionPattern
        live.maxLoopIterations = maxLoopIterations
        live.registeredProjects = store.registeredProjects
        live.objectiveStore = store.objectiveStore
        live.start(prompt: demo.prompt, planner: planner, workers: workerPool, projectPath: store.projectFolderPath)
    }

    private func refreshPreview(keepResults: Bool = false) {
        guard liveMode, !live.isRunning, live.stage == .idle, !keepResults else { return }
        live.preview(planner: planner, potentialMachines: potentialMachines)
    }

    private func setPlanner(_ w: FleetWorker?) {
        plannerChoice = w
        if liveMode, !live.isRunning { live.preview(planner: w, potentialMachines: potentialMachines) }
    }

    private var potentialMachines: [PotentialMachineBox] {
        var boxes: [PotentialMachineBox] = store.orderedHosts.map { cfg, hs in
            let memFrac = hs.metrics?.memoryUsedFraction
            let memText: String = if let t = hs.metrics?.memTotalBytes, let a = hs.metrics?.memAvailableBytes, t > 0 {
                "\(Format.bytes(t - a))/\(Format.bytes(t))"
            } else if let gb = cfg.memoryGB {
                "\(gb) GB"
            } else {
                ""
            }
            let gpuText = hs.metrics?.gpus.first?.utilizationPercent.map { "GPU \(Int($0))%" } ?? ""
            let topModel = hs.allModels.first(where: { $0.1.isLoaded })?.1.name ?? hs.allModels.first?.1.name ?? "no model"
            return PotentialMachineBox(
                id: cfg.id,
                name: cfg.name,
                modelLabel: "\(topModel) @ \(cfg.id)",
                memoryLabel: memText,
                memoryFraction: memFrac,
                gpuLabel: gpuText,
                spendLabel: "Local · $0.00"
            )
        }
        for (cfg, snap) in store.orderedCloudServices {
            boxes.append(PotentialMachineBox(
                id: "cloud-\(cfg.id)",
                name: cfg.displayName,
                modelLabel: snap?.discoveredModels.first(where: \.isActiveDefault)?.displayName ?? cfg.planName,
                memoryLabel: "Cloud",
                memoryFraction: snap?.budgetUtilizationFraction,
                gpuLabel: "",
                spendLabel: String(format: "$%.0f plan", cfg.totalBudgetCeilingUSD)
            ))
        }
        return boxes
    }

    private var canvasTelemetryHUD: some View {
        let projectName = URL(fileURLWithPath: store.projectFolderPath).lastPathComponent
        let chosen = agentRun.graph.nodes.filter { $0.status != .potential }.count
        let standby = agentRun.graph.nodes.filter { $0.status == .potential }.count
        let counts = liveMode ? live.subagentCountsByHost : [:]
        return HStack(spacing: 10) {
            Label(projectName, systemImage: "folder.fill")
                .font(.caption.weight(.semibold))
            Chip(text: "Gen #\(store.contextGenerationID)", color: .gray)
            Text("·").foregroundStyle(.secondary)
            Text("Chosen: \(chosen)").font(.caption.monospacedDigit()).foregroundStyle(FlowStatus.chosen.color)
            Text("Standby: \(standby)").font(.caption.monospacedDigit()).foregroundStyle(FlowStatus.potential.color)
            if !counts.isEmpty {
                Text("·").foregroundStyle(.secondary)
                ForEach(counts.keys.sorted(), id: \.self) { host in
                    HStack(spacing: 4) {
                        Circle().fill(MachinePalette.color(for: host)).frame(width: 7, height: 7)
                        Text("\(host): \(counts[host] ?? 0)")
                            .font(.caption2.monospacedDigit())
                    }
                }
            }
            Text("·").foregroundStyle(.secondary)
            Text("Tokens: \(agentRun.totalTokens.formatted())").font(.caption.monospacedDigit())
            if agentRun.isRunning || live.stage == .finished {
                Text("·").foregroundStyle(.secondary)
                Text("Progress: \(agentRun.progressQuantification.formatted)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(FlowStatus.running.color)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(.black.opacity(0.55)))
        .padding(10)
    }

    private func operationSummary(_ op: OperationRecord) -> some View {
        let done = op.steps.values.filter { if case .succeeded = $0 { true } else { false } }.count
        let failed = op.steps.values.filter { if case .failed = $0 { true } else { false } }.count
        let elapsed = (op.finishedAt ?? Date()).timeIntervalSince(op.startedAt)
        return VStack(alignment: .leading, spacing: 10) {
            Text(op.plan.input).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
            HStack {
                Text(op.dryRun ? "Dry run" : "Live").font(.caption)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill((op.dryRun ? Color.blue : Color.orange).opacity(0.2)))
                Text(op.phase.label).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if op.phase == .running {
                    Button("Cancel") { store.cancel(op.id) }
                }
            }
            statGrid([("Progress", op.progressQuantification().formatted),
                      ("Steps", "\(op.plan.steps.count)"),
                      ("Done", "\(done)/\(op.plan.steps.count)"),
                      ("Failed", "\(failed)"),
                      ("Elapsed", String(format: "%.1fs", elapsed))])
        }
    }

    @ViewBuilder private var nodeDetail: some View {
        switch resolved {
        case .demo:
            if let a = agentRun.agent(selectedNode) {
                VStack(alignment: .leading, spacing: 8) {
                    if liveMode, live.canReassign(selectedNode), let id = selectedNode {
                        reassignMenu(id: id, current: a.worker)
                    }
                    if liveMode, selectedNode == "result", live.finalAnswer != nil {
                        HStack(spacing: 8) {
                            Button("Loop to Prompt") { loopResultToPrompt(executeImmediately: false) }
                                .buttonStyle(.bordered).controlSize(.small)
                            Button("Loop & Execute") { loopResultToPrompt(executeImmediately: true) }
                                .buttonStyle(.borderedProminent).controlSize(.small)
                        }
                    }
                    detailCard(title: a.node.title, status: a.node.status,
                               meta: "\(a.node.subtitle) · attempt \(a.attempt) · \(a.tokens.formatted()) tokens",
                               body: a.task, output: a.output, log: a.log)
                        .contextMenu {
                            let agentState: ContextObjectRuntimeState = a.node.status.isActive ? .running : (a.node.status == .failed ? .failed : .idle)
                            let agentCtx = ContextActionContext(
                                projectID: store.projectFolderPath,
                                repositoryID: store.projectFolderPath,
                                objectID: a.node.id,
                                objectType: .agent,
                                objectState: agentState,
                                objectDisplayName: a.node.title
                            )
                            ForEach(ContextMenuProvider.menu(for: agentCtx)) { item in
                                Button {
                                    if item.actionID == "agent.pause" || item.actionID == "agent.restart" {
                                        if liveMode { live.stop() } else { demo.stop() }
                                    }
                                } label: {
                                    Label(item.title, systemImage: item.systemImage)
                                }
                                .disabled(!item.isEnabled)
                            }
                            if !a.output.isEmpty {
                                Divider()
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(a.output, forType: .string)
                                } label: {
                                    Label("Copy Output", systemImage: "doc.on.doc")
                                }
                            }
                        }
                    if a.node.qualityScore != nil || !a.node.appliedLessons.isEmpty || !a.node.failureCategory.isEmpty || !a.node.executionID.isEmpty || a.node.isDeterministicFallback {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Learning & Credit Telemetry").font(.caption.weight(.semibold))
                                Spacer()
                                Text(a.node.isDeterministicFallback ? "DETERMINISTIC FALLBACK" : "LIVE INFERENCE")
                                    .font(.caption2.monospaced().weight(.semibold))
                                    .foregroundStyle(a.node.isDeterministicFallback ? .orange : .green)
                            }
                            if !a.node.executionID.isEmpty || !a.node.runtimeKind.isEmpty {
                                Text("Exec: \(a.node.executionID.isEmpty ? "-" : a.node.executionID) · Runtime: \(a.node.runtimeKind.isEmpty ? "-" : a.node.runtimeKind) · Loop #\(a.node.loopNumber)")
                                    .font(.caption2.monospaced()).foregroundStyle(.secondary)
                            }
                            if a.node.promptRevision > 0 || !a.node.promptHash.isEmpty {
                                Text("Prompt rev \(a.node.promptRevision) (\(a.node.promptHash.prefix(12))) · Evidence: \(a.node.evidenceClassification)")
                                    .font(.caption2.monospaced()).foregroundStyle(.secondary)
                            } else {
                                Text("Evidence: \(a.node.evidenceClassification) · Tokens: \(a.node.tokensAreMeasured ? "measured" : "estimated")")
                                    .font(.caption2.monospaced()).foregroundStyle(.secondary)
                            }
                            if let cost = a.node.costUSD {
                                Text(String(format: "Cost: $%.4f (%@)", cost, a.node.costIsMeasured ? "measured" : "estimated"))
                                    .font(.caption2.monospaced()).foregroundStyle(.secondary)
                            }
                            if !a.node.fallbackReason.isEmpty {
                                Text("Fallback reason: \(a.node.fallbackReason)")
                                    .font(.caption2.monospaced()).foregroundStyle(.orange)
                            }
                            if let q = a.node.qualityScore {
                                Text(String(format: "Quality: %.2f · Confidence: %@", q, a.node.learningConfidence.map { String(format: "%.0f%%", $0 * 100) } ?? "n/a"))
                                    .font(.caption2.monospaced()).foregroundStyle(.secondary)
                            }
                            if let contrib = a.node.agentContributionScore {
                                Text(String(format: "Agent Credit: %.2f · Baseline Δ: %@", contrib, a.node.baselineImprovementDelta.map { String(format: "%+.2f", $0) } ?? "n/a (no history)"))
                                    .font(.caption2.monospaced()).foregroundStyle(FlowStatus.learned.color)
                            }
                            if !a.node.requestedModel.isEmpty {
                                Text("Requested: \(a.node.requestedModel) · Executed: \(a.node.actualModel.isEmpty ? a.node.requestedModel : a.node.actualModel) · Attempts: \(a.node.attemptCount)")
                                    .font(.caption2.monospaced()).foregroundStyle(a.node.wasSubstituted ? .orange : .secondary)
                            }
                            if !a.node.substitutionLineage.isEmpty {
                                ForEach(a.node.substitutionLineage, id: \.self) { sub in
                                    Text("↳ \(sub)").font(.caption2.monospaced()).foregroundStyle(.orange)
                                }
                            }
                            if !a.node.failureCategory.isEmpty {
                                Text("Root Cause: \(a.node.failureCategory) → \(a.node.recoveryStrategy)")
                                    .font(.caption2.monospaced()).foregroundStyle(.orange)
                            }
                            ForEach(a.node.appliedLessons, id: \.self) { lesson in
                                Text("• \(lesson)").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.04)))
                    }
                }
            } else { hint }
        case .operation(let id):
            if let op = store.state.operation(id), let sel = selectedNode,
               let step = op.plan.steps.first(where: { "step-\($0.id)" == sel }) {
                let node = FleetFlow.graph(for: op).node(sel)
                detailCard(title: step.title, status: node?.status ?? .queued,
                           meta: "\(step.hostName) · \(step.runtime.displayName)",
                           body: step.detail,
                           log: op.log.filter { $0.stepID == step.id }.suffix(40).map(\.text))
            } else { hint }
        }
    }

    private func reassignMenu(id: String, current: FleetWorker?) -> some View {
        Menu {
            ForEach(WorkerPool.byHost(chatModels), id: \.host) { group in
                Menu(group.host) {
                    ForEach(group.models, id: \.self) { w in
                        Button {
                            if id == "planner" { setPlanner(w) } else { live.reassign(id, to: w) }
                        } label: {
                            Text("\(w == current ? "✓ " : "")\(w.model)\(w.isLoaded ? "  ● loaded" : "")")
                        }
                    }
                }
            }
        } label: {
            Label("Run on: \(current?.label ?? "—")", systemImage: "arrow.triangle.swap")
                .font(.caption)
        }
        .menuStyle(.button)
        .fixedSize()
    }

    private var hint: some View {
        Text(resolved == .demo
             ? "Click a block to see its task, output and log. Before it starts, you can move it to another machine."
             : "Click a block to see its task and log.")
            .font(.callout).foregroundStyle(.secondary)
    }

    private func detailCard(title: String, status: FlowStatus, meta: String, body: String, output: String = "",
                            log: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.headline).lineLimit(2)
                Spacer()
                Text(status.label).font(.caption).foregroundStyle(status.color)
            }
            Text(meta).font(.caption.monospaced()).foregroundStyle(.secondary)
            Text(body).font(.callout).textSelection(.enabled)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    if !output.isEmpty {
                        let parsedCards = AgentPrompts.parseSubtasks(output, limit: 8)
                        if !parsedCards.isEmpty && (title.lowercased().contains("planner") || output.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{")) {
                            Text("Structured Plan (\(parsedCards.count) subtasks)").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            ForEach(Array(parsedCards.enumerated()), id: \.offset) { idx, card in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(idx + 1). \(card.title)").font(.caption.weight(.semibold))
                                    Text(card.task).font(.caption2).foregroundStyle(.secondary)
                                }
                                .padding(6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.05)))
                            }
                            DisclosureGroup("Raw Model Response (Developer Inspector)") {
                                Text(output).font(.caption2.monospaced()).textSelection(.enabled)
                            }
                            .font(.caption2)
                            .padding(.bottom, 8)
                        } else {
                            HStack {
                                Text("Output").font(.caption2).foregroundStyle(.secondary)
                                Spacer()
                                Button("Copy") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(output, forType: .string)
                                }
                                .buttonStyle(.borderless).font(.caption2)
                            }
                            SafeMarkdownReportView(text: output)
                                .padding(.bottom, 8)
                            DisclosureGroup("Developer Inspector (Raw & Provenance)") {
                                VStack(alignment: .leading, spacing: 4) {
                                    if let build = live.buildIdentity {
                                        Text("Build: \(build.applicationVersion) (\(build.sourceCommit)) · Config: \(build.configurationFingerprint)")
                                            .font(.caption2.monospaced()).foregroundStyle(.secondary)
                                        Text("Executable: \(build.executablePath)")
                                            .font(.caption2.monospaced()).foregroundStyle(.secondary)
                                    }
                                    Text(output).font(.caption2.monospaced()).textSelection(.enabled)
                                }
                            }
                            .font(.caption2)
                            .padding(.bottom, 6)
                        }
                        Text("Log").font(.caption2).foregroundStyle(.secondary)
                    }
                    ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func statGrid(_ items: [(String, String)]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            ForEach(items, id: \.0) { label, value in
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.caption2).foregroundStyle(.secondary)
                    Text(value).font(.system(size: 16, weight: .semibold).monospacedDigit())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.05)))
            }
        }
    }

    // MARK: Models

    private var agentRun: any AgentRunModel { liveMode ? live : demo }

    private var chatModels: [FleetWorker] {
        WorkerPool.chatModels(store.orderedHosts, cloudServices: store.orderedCloudServices)
    }

    /// The chosen planner if it's still available, else the default pick.
    private var planner: FleetWorker? {
        let models = chatModels
        if let c = plannerChoice, let m = models.first(where: { $0.model == c.model && $0.host == c.host && $0.kind == c.kind }) {
            return m
        }
        return WorkerPool.defaultPlanner(models, localHost: store.config.hosts.first(where: \.isLocal)?.id)
    }

    private var workerPool: [FleetWorker] { WorkerPool.workers(chatModels, memoryGB: memoryByHost) }

    private var memoryByHost: [String: Int] {
        Dictionary(store.config.hosts.compactMap { h in h.memoryGB.map { (h.id, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    /// (model, host) pairs from the fleet's inventory, loaded models first.
    private var fleetPool: [(model: String, host: String)] {
        var loaded: [(String, String)] = [], other: [(String, String)] = []
        for (cfg, hs) in store.orderedHosts where hs.reachability.isOnline {
            for (_, m) in hs.allModels {
                if m.isLoaded { loaded.append((m.name, cfg.id)) } else { other.append((m.name, cfg.id)) }
            }
        }
        return Array((loaded + other).prefix(8))
    }
}

// MARK: - Worker selection

enum WorkerPool {
    static let nonChat = ["embed", "rerank", "whisper", "clip", "bge-", "minilm", "tts", "text_encoder"]
    /// Models the planner picker suggests first: Gemini (agy), agentic, and Nemotron models.
    static let preferredPlanners = ["gemini-4-argon", "gemini-4-neon", "gemini-4-hydrogen", "gemini", "agentworld", "antigravity", "nemotron"]

    /// Every chat-capable model on an online machine or available cloud CLI.
    @MainActor
    static func chatModels(_ hosts: [(HostConfig, HostState)], cloudServices: [(CloudServicePlanConfig, CloudServiceSnapshot?)] = []) -> [FleetWorker] {
        var out: [FleetWorker] = []
        for (cfg, snap) in cloudServices {
            let execPath = cfg.executablePath
            let models = snap?.discoveredModels ?? []
            for m in models {
                out.append(FleetWorker(
                    model: m.id,
                    host: cfg.id,
                    kind: .openaiCompatible,
                    base: URL(string: "https://cloud.fleet.local/\(cfg.id)")!,
                    isLoaded: true,
                    sizeBytes: nil,
                    cloudProviderID: cfg.id,
                    cloudExecutablePath: execPath.isEmpty ? nil : execPath
                ))
            }
        }
        for (cfg, hs) in hosts where hs.reachability.isOnline {
            for (kind, m) in hs.allModels {
                let lower = m.name.lowercased()
                guard !nonChat.contains(where: lower.contains), lower != "transformer",
                      let rt = cfg.enabledRuntimes.first(where: { $0.kind == kind }),
                      let base = Endpoint.baseURL(host: cfg, runtime: rt, state: hs) else { continue }
                out.append(FleetWorker(model: m.name, host: cfg.id, kind: kind, base: base,
                                       isLoaded: m.isLoaded, sizeBytes: m.sizeBytes))
            }
        }
        return out
    }

    static func byHost(_ models: [FleetWorker]) -> [(host: String, models: [FleetWorker])] {
        var order: [String] = []
        var groups: [String: [FleetWorker]] = [:]
        for m in models {
            if groups[m.host] == nil { order.append(m.host) }
            groups[m.host, default: []].append(m)
        }
        return order.map { h in (h, groups[h]!.sorted { rank($0) < rank($1) }) }
    }

    /// Lower is better: loaded first, then suggested planners, then name.
    static func rank(_ w: FleetWorker) -> (Int, Int, String) {
        let lower = w.model.lowercased()
        return (w.isLoaded ? 0 : 1, preferredPlanners.contains(where: lower.contains) ? 0 : 1, lower)
    }

    static func isSuggested(_ w: FleetWorker) -> Bool {
        let lower = w.model.lowercased()
        return preferredPlanners.contains(where: lower.contains)
    }

    /// Default orchestrator/planner: Gemini (`agy`) first, then strongest loaded agentic/local model.
    static func defaultPlanner(_ models: [FleetWorker], localHost: String?) -> FleetWorker? {
        if let gemini = models.first(where: { $0.host == "agy" && $0.model.lowercased().contains("argon") })
            ?? models.first(where: { $0.host == "agy" && $0.model.lowercased().contains("gemini") }) {
            return gemini
        }
        let local = models.filter { $0.host == localHost }
        let pool = local.isEmpty ? models : local
        return pool.min { rank($0) < rank($1) }
    }

    static func estimatedSizeBytes(for w: FleetWorker) -> Int64 {
        if let s = w.sizeBytes { return s }
        let m = w.model.lowercased()
        let gb: Int64 = if m.contains("120b") { 65 }
            else if m.contains("70b") || m.contains("72b") { 42 }
            else if m.contains("35b") || m.contains("32b") || m.contains("30b") { 20 }
            else if m.contains("26b") || m.contains("24b") || m.contains("20b") { 15 }
            else if m.contains("14b") || m.contains("13b") { 9 }
            else if m.contains("7b") || m.contains("8b") || m.contains("9b") { 5 }
            else { 6 }
        return gb * 1_000_000_000
    }

    static func capabilityScore(_ w: FleetWorker) -> Int {
        var score = w.isLoaded ? 40 : 0
        let m = w.model.lowercased()
        if w.kind == .lmstudio { score += 25 }
        if m.contains("qwen3-coder-next") || m.contains("nemotron-3.5") || m.contains("qwen3-30b-a3b") { score += 50 }
        else if m.contains("gpt-oss-120b") { score += 35 } // Reserved for L4 arbitration rather than default routine boost
        else if m.contains("qwen3.6:35b") || m.contains("qwen3-coder:30b") || m.contains("qwen-agentworld") || m.contains("nemotron-3-nano") { score += 45 }
        else if m.contains("llama-3.3-70b") || m.contains("20b") || m.contains("26b") || m.contains("24b") { score += 30 }
        else if m.contains("7b") || m.contains("8b") || m.contains("9b") { score += 10 }
        return score
    }

    private static func hostPriority(_ host: String, kind: RuntimeKind, isCloud: Bool) -> Int {
        if isCloud { return 90 }
        let h = host.lowercased()
        if h == "dgx" && kind == .lmstudio { return 1 }
        if h == "jetson" { return 2 }
        if h == "dgx" { return 3 }
        if h == "rtx" { return 4 }
        if h == "studio" { return 5 }
        if h == "gb10" { return 6 }
        if h == "legion" { return 7 }
        if h == "macbook" { return 50 }
        return 20
    }

    /// Parallel workers: prioritizes dedicated physical GPU nodes (DGX LM Studio, Jetson, DGX Ollama, RTX, Studio)
    /// ahead of MacBook Pro and cloud CLI fallbacks. High-memory hosts (>=64GB) get independent slots per runtime
    /// and select their highest-capability fitting model when idle.
    static func workers(_ models: [FleetWorker], memoryGB: [String: Int]) -> [FleetWorker] {
        var slots: [(priority: Int, list: [FleetWorker])] = []
        for (host, list) in byHost(models) {
            let isCloud = list.first?.isCloud ?? false
            let hostMem = memoryGB[host] ?? 0
            let isHighMem = hostMem >= 64
            let runtimeGroups: [(RuntimeKind, [FleetWorker])] = if !isCloud && isHighMem {
                Dictionary(grouping: list, by: \.kind)
                    .sorted { $0.key.rawValue < $1.key.rawValue }
                    .map { ($0.key, $0.value) }
            } else {
                [(list.first?.kind ?? .ollama, list)]
            }

            for (kind, group) in runtimeGroups {
                let loaded = group.filter(\.isLoaded).sorted { capabilityScore($0) > capabilityScore($1) }
                let prio = hostPriority(host, kind: kind, isCloud: isCloud)
                if !loaded.isEmpty {
                    slots.append((prio, loaded))
                    continue
                }
                let limit = memoryGB[host].map { Int64($0) * 1_000_000_000 * 6 / 10 }
                let fits = group.filter { m in
                    let est = estimatedSizeBytes(for: m)
                    return limit.map { est <= $0 } ?? true
                }
                if isHighMem {
                    if let best = fits.max(by: { capabilityScore($0) < capabilityScore($1) }) {
                        slots.append((prio, [best]))
                    }
                } else if let smallest = fits.min(by: { estimatedSizeBytes(for: $0) < estimatedSizeBytes(for: $1) }) {
                    slots.append((prio, [smallest]))
                }
            }
        }
        slots.sort { $0.priority < $1.priority }
        var out: [FleetWorker] = []
        var round = 0
        while out.count < 8, slots.contains(where: { round < $0.list.count }) {
            for slot in slots where round < slot.list.count && out.count < 8 {
                out.append(slot.list[round])
            }
            round += 1
        }
        return out
    }
}

// MARK: - Planner picker (popover on the Prompt pump)

struct PlannerPicker: View {
    var models: [FleetWorker]
    @Binding var selection: FleetWorker?
    @Binding var reviewPlan: Bool
    var isRunning: Bool
    @State private var host: String?
    @State private var filter = ""

    var body: some View {
        let groups = WorkerPool.byHost(models)
        let activeHost = host ?? selection?.host ?? groups.first?.host
        VStack(alignment: .leading, spacing: 10) {
            Text("Who breaks down the prompt?").font(.headline)
            Text("The planner splits your prompt into subtasks. Workers on other machines then run them in parallel.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if groups.isEmpty {
                Text("No online machine has a chat model. Refresh the fleet, or start a runtime.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Picker("Machine", selection: Binding(get: { activeHost ?? "" }, set: { host = $0 })) {
                    ForEach(groups, id: \.host) { g in
                        Text("\(g.host)  (\(g.models.count))").tag(g.host)
                    }
                }
                TextField("Filter models", text: $filter).textFieldStyle(.roundedBorder)
                let list = (groups.first { $0.host == activeHost }?.models ?? [])
                    .filter { filter.isEmpty || $0.model.localizedCaseInsensitiveContains(filter) }
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(list, id: \.self) { w in row(w) }
                    }
                }
                .frame(height: min(300, CGFloat(max(list.count, 1)) * 34))
            }
            Divider()
            Toggle("Pause to review the plan before running it", isOn: $reviewPlan).font(.caption)
        }
        .padding(16)
        .frame(width: 360)
        .environment(\.colorScheme, .dark)
    }

    private func row(_ w: FleetWorker) -> some View {
        let selected = w == selection
        return Button { selection = w } label: {
            HStack(spacing: 8) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? FlowStatus.running.color : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(w.model).font(.system(size: 12, design: .monospaced)).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(w.kind.displayName)
                        if let s = w.sizeBytes { Text(ByteCountFormatter.string(fromByteCount: s, countStyle: .file)) }
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                if WorkerPool.isSuggested(w) {
                    Text("agentic").font(.caption2)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Color.purple.opacity(0.3)))
                }
                if w.isLoaded {
                    Text("loaded").font(.caption2).foregroundStyle(FlowStatus.done.color)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.white.opacity(0.08) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Stage bar

/// Prompt → Plan → Review → Run → Assemble → Result, with the current stage lit,
/// live duration/ETA telemetry, and acceptance state.
struct StageBar: View {
    enum Stage: Int, CaseIterable {
        case prompt, plan, review, run, assemble, result
        var label: String {
            switch self {
            case .prompt: "Prompt"
            case .plan: "Break down"
            case .review: "Review"
            case .run: "Run in parallel"
            case .assemble: "Assemble"
            case .result: "Result"
            }
        }
    }
    var stage: Stage
    var isRunning: Bool = false
    var elapsedSeconds: Double = 0
    var progressText: String = ""
    var isAccepted: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Stage.allCases, id: \.self) { s in
                let isDone = s.rawValue < stage.rawValue || (s == .result && stage == .result && !isRunning)
                let state: FlowStatus = isDone ? .done : (s == stage ? .running : .queued)
                HStack(spacing: 5) {
                    if isDone {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(FlowStatus.done.color)
                    } else if s == stage && isRunning {
                        ProgressView().controlSize(.mini)
                    } else {
                        Circle().fill(state.color.opacity(state == .queued ? 0.4 : 1)).frame(width: 7, height: 7)
                    }
                    Text(s.label).font(.caption.weight(s == stage ? .semibold : .regular))
                        .foregroundStyle(state == .queued ? Color.secondary : Color.primary)
                }
                if s != .result {
                    Rectangle().fill(isDone ? FlowStatus.done.color.opacity(0.6) : .white.opacity(0.1))
                        .frame(height: 1.5).frame(maxWidth: 32)
                }
            }
            Spacer()
            if isRunning || elapsedSeconds > 0 || isAccepted {
                HStack(spacing: 8) {
                    if elapsedSeconds > 0 {
                        Label(String(format: "%.1fs", elapsedSeconds), systemImage: "timer")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(isRunning ? FlowStatus.running.color : .secondary)
                    }
                    if !progressText.isEmpty && isRunning {
                        Text(progressText)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(FlowStatus.running.color)
                    }
                    if isAccepted {
                        Chip(text: "✓ Accepted", color: FlowStatus.done.color, systemImage: "checkmark.seal.fill")
                    } else if stage == .result && !isRunning && elapsedSeconds > 0 {
                        Chip(text: "Awaiting Acceptance", color: .orange, systemImage: "clock")
                    }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(FlowTheme.background)
    }
}

private struct SafeMarkdownReportView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let title):
                    Text(inlineMarkdown(title))
                        .font(level == 1 ? .headline : (level == 2 ? .subheadline.weight(.semibold) : .callout.weight(.semibold)))
                        .textSelection(.enabled)
                        .padding(.top, 4)
                case .codeBlock(let code):
                    Text(code)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.06)))
                case .bullet(let item):
                    HStack(alignment: .top, spacing: 6) {
                        Text("•").font(.callout).foregroundStyle(.secondary)
                        Text(inlineMarkdown(item)).font(.callout).textSelection(.enabled)
                    }
                case .paragraph(let bodyText):
                    Text(inlineMarkdown(bodyText))
                        .font(.callout)
                        .textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private enum Block {
        case heading(Int, String)
        case codeBlock(String)
        case bullet(String)
        case paragraph(String)
    }

    private var blocks: [Block] {
        var out: [Block] = []
        var inCode = false
        var codeLines: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCode {
                    out.append(.codeBlock(codeLines.joined(separator: "\n")))
                    codeLines = []
                }
                inCode.toggle()
                continue
            }
            if inCode {
                codeLines.append(raw)
                continue
            }
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("### ") {
                out.append(.heading(3, String(trimmed.dropFirst(4))))
            } else if trimmed.hasPrefix("## ") {
                out.append(.heading(2, String(trimmed.dropFirst(3))))
            } else if trimmed.hasPrefix("# ") {
                out.append(.heading(1, String(trimmed.dropFirst(2))))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                out.append(.bullet(String(trimmed.dropFirst(2))))
            } else {
                out.append(.paragraph(trimmed))
            }
        }
        if !codeLines.isEmpty {
            out.append(.codeBlock(codeLines.joined(separator: "\n")))
        }
        return out
    }

    private func inlineMarkdown(_ raw: String) -> AttributedString {
        (try? AttributedString(markdown: raw, options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(raw)
    }
}
