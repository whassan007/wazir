import FleetCore
import SwiftUI

/// Fleet Orchestration Studio (Section 8):
/// Top toolbar + Left inventory/palette + Central interactive graph canvas + Right inspector + Bottom telemetry/artifacts.
struct VisualOrchestrationStudioView: View {
    @Environment(FleetStore.self) private var store

    enum StudioViewLayer: String, CaseIterable, Identifiable {
        case logicalWorkflow = "Logical Workflow"
        case physicalHardware = "Physical Hardware"
        case modelAllocation = "Model Allocation"
        case executionDependencies = "Execution Dependencies"
        case improvementLoops = "Improvement Loops"
        case gitBranches = "Git Branches"
        case artifactLineage = "Artifact Lineage"
        var id: String { rawValue }
    }

    enum BottomPanelTab: String, CaseIterable, Identifiable {
        case execution = "Live Execution"
        case evaluation = "Evaluation"
        case telemetry = "16 Visual Artifacts"
        case logs = "Logs"
        var id: String { rawValue }
    }

    enum CritiqueComponentPreset: String, CaseIterable, Identifiable {
        case deterministicValidator = "Deterministic Validator (L0)"
        case lightweightCritic = "Lightweight Critic (L1)"
        case reasoningCritic = "Reasoning Critic (L2)"
        case independentCritic = "Independent Critic (L3)"
        case qualityGate = "Quality Gate"
        case correctionLoop = "Correction Loop"
        case arbitration = "Arbitration (L4)"
        case modelBenchmark = "Model Benchmark"
        case learningFeedback = "Learning Feedback"

        var id: String { rawValue }

        var nodeKind: WorkflowNodeKind {
            switch self {
            case .deterministicValidator, .qualityGate: return .deterministicTool
            case .lightweightCritic, .reasoningCritic, .independentCritic, .arbitration, .modelBenchmark: return .evaluator
            case .correctionLoop: return .improvementLoop
            case .learningFeedback: return .knowledgeSource
            }
        }

        var defaultMachineID: String {
            switch self {
            case .deterministicValidator, .qualityGate, .learningFeedback: return "macbook"
            case .lightweightCritic: return "rtx"
            case .reasoningCritic: return "jetson"
            case .independentCritic: return "studio"
            case .correctionLoop: return "jetson"
            case .arbitration, .modelBenchmark: return "dgx"
            }
        }

        var defaultModelID: String {
            switch self {
            case .deterministicValidator, .qualityGate, .learningFeedback: return "deterministic-l0"
            case .lightweightCritic: return "nemotron-nano-4b"
            case .reasoningCritic: return "nemotron-3.5-lightning"
            case .independentCritic: return "qwen3-30b-a3b"
            case .correctionLoop: return "nemotron-3.5-lightning"
            case .arbitration: return "openai/gpt-oss-120b"
            case .modelBenchmark: return "champion-challenger-eval"
            }
        }

        var tierLabel: String {
            switch self {
            case .deterministicValidator, .qualityGate: return "L0"
            case .lightweightCritic: return "L1"
            case .reasoningCritic, .correctionLoop: return "L2"
            case .independentCritic: return "L3"
            case .arbitration: return "L4"
            case .modelBenchmark, .learningFeedback: return "QA"
            }
        }
    }

    @State private var selectedMode: OperatingModeID = .fullAutonomousExecution
    @State private var selectedPattern: OrchestrationPatternKind = .plannerExecutorReviewer
    @State private var automaticPatternSelection: Bool = true
    @State private var selectedAutonomy: AutonomyLevel = .a4
    @State private var viewLayer: StudioViewLayer = .logicalWorkflow
    @State private var bottomTab: BottomPanelTab = .execution
    @State private var zoomLevel: Double = 1.0
    @State private var graph: ComposableWorkflowGraph = PatternRegistry.defaultGraph(for: .plannerExecutorReviewer)
    @State private var undoStack: [ComposableWorkflowGraph] = []
    @State private var redoStack: [ComposableWorkflowGraph] = []
    @State private var selectedNodeID: String?
    @State private var validationMessage: String?
    @State private var executionTrace: [PatternNodeTrace] = []
    @State private var executionLogs: [String] = []
    @State private var showPlannedVsActual: Bool = false
    @State private var isExecuting: Bool = false
    @State private var exportedJSONPreview: String?

    var body: some View {
        VStack(spacing: 0) {
            topToolbar
            if let validationMessage {
                Banner(kind: validationMessage.contains("failed") || validationMessage.contains("error") ? .error : .info,
                       text: validationMessage)
            }
            Divider()

            HSplitView {
                leftSidebar
                    .frame(minWidth: 230, maxWidth: 270)

                VSplitView {
                    centerCanvas
                        .frame(minHeight: 300, maxHeight: .infinity)
                    bottomPanel
                        .frame(minHeight: 150, maxHeight: 260)
                }
                .frame(minWidth: 460, maxWidth: .infinity)

                rightInspector
                    .frame(minWidth: 240, maxWidth: 300)
            }
        }
        .sheet(isPresented: Binding(get: { exportedJSONPreview != nil }, set: { if !$0 { exportedJSONPreview = nil } })) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Workflow Graph JSON").font(.headline)
                ScrollView {
                    Text(exportedJSONPreview ?? "").font(.caption.monospaced()).textSelection(.enabled)
                }
                HStack {
                    Spacer()
                    Button("Close") { exportedJSONPreview = nil }.buttonStyle(.borderedProminent)
                }
            }
            .padding(16)
            .frame(width: 620, height: 460)
        }
    }

    // MARK: - Top Toolbar

    private var topToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Picker("Mode", selection: $selectedMode) {
                    ForEach(OperatingModeID.allCases) { m in
                        Text("\(m.slashCommand) (\(m.rawValue))").tag(m)
                    }
                }
                .frame(width: 190)

                Toggle("Auto Pattern", isOn: $automaticPatternSelection)
                    .toggleStyle(.checkbox)
                    .font(.caption)

                Picker("Pattern", selection: $selectedPattern) {
                    ForEach(OrchestrationPatternKind.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .frame(width: 185)
                .disabled(automaticPatternSelection)
                .onChange(of: selectedPattern) { _, next in
                    pushUndo()
                    graph = PatternRegistry.defaultGraph(for: next)
                    selectedNodeID = graph.nodes.first?.id
                }

                Picker("Autonomy", selection: $selectedAutonomy) {
                    ForEach(AutonomyLevel.allCases, id: \.self) { a in
                        Text(a.rawValue).tag(a)
                    }
                }
                .frame(width: 90)

                Divider().frame(height: 18)

                Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(undoStack.isEmpty)
                    .help("Undo")
                Button { redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(redoStack.isEmpty)
                    .help("Redo")

                Button("Validate") {
                    let errs = graph.validateGraph()
                    validationMessage = errs.isEmpty
                        ? "Graph '\(graph.title)' validated (\(graph.nodes.count) nodes, \(graph.edges.count) edges, 0 cycles)."
                        : "Validation failed: \(errs.joined(separator: "; "))"
                }

                Button("Export JSON") {
                    if let data = try? graph.exportJSON(), let str = String(data: data, encoding: .utf8) {
                        exportedJSONPreview = str
                    }
                }

                Button(isExecuting ? "Running…" : "Execute Graph") {
                    runStudioGraph()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isExecuting)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }

    // MARK: - Left Sidebar: Hardware Inventory & 17-Item Component Palette

    private var leftSidebar: some View {
        List {
            Section("Physical Machines") {
                ForEach(store.orderedHosts, id: \.0.id) { cfg, hs in
                    HStack {
                        StatusDot(color: hs.reachability.color, pulsing: hs.isProbing)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cfg.name).font(.callout).lineLimit(1)
                            Text("\(hs.modelCount) models · \(cfg.memoryGB.map { "\($0)GB" } ?? "—")")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("+") { addMachineNode(cfg: cfg, state: hs) }
                            .buttonStyle(.borderless)
                    }
                }
            }

            Section("Critique Cascade Components (9)") {
                ForEach(CritiqueComponentPreset.allCases) { preset in
                    HStack {
                        Chip(text: preset.tierLabel, color: preset.tierLabel == "L4" ? .orange : (preset.tierLabel == "L0" ? .green : .blue))
                        Text(preset.rawValue).font(.caption).lineLimit(1)
                        Spacer()
                        Button("+") { addCritiquePresetNode(preset) }
                            .buttonStyle(.borderless)
                    }
                }
            }

            Section("Component Palette (17)") {
                ForEach(WorkflowNodeKind.allCases.filter { $0 != .subWorkflow }) { kind in
                    HStack {
                        Text(kind.displayName).font(.caption)
                        Spacer()
                        Button("+") { addPaletteNode(kind: kind) }
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    // MARK: - Central Canvas

    private var centerCanvas: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Picker("Layer", selection: $viewLayer) {
                    ForEach(StudioViewLayer.allCases) { l in Text(l.rawValue).tag(l) }
                }
                .frame(width: 220)
                Toggle("Planned vs Actual", isOn: $showPlannedVsActual)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Spacer()
                Text("Zoom \(Int(zoomLevel * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Slider(value: $zoomLevel, in: 0.5...1.6).frame(width: 100)
                Button("Auto Layout") { withAnimation { zoomLevel = 1.0 } }.controlSize(.small)
            }
            .padding(.horizontal, 12).padding(.top, 8)

            ScrollView([.horizontal, .vertical]) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220 * zoomLevel), spacing: 14)], spacing: 14) {
                    ForEach(graph.nodes) { node in
                        nodeCard(node)
                    }
                }
                .padding(14)
            }
        }
    }

    private func nodeCard(_ node: WorkflowNodeSpec) -> some View {
        let isSelected = selectedNodeID == node.id
        let trace = executionTrace.first { $0.nodeID == node.id }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(node.title).font(.headline).lineLimit(1)
                Spacer()
                Chip(text: node.assignmentPolicy.rawValue.uppercased(), color: node.assignmentPolicy == .pinned ? .orange : .blue)
            }
            Text("\(node.kind.displayName) · \(node.inputType) → \(node.outputType)")
                .font(.caption2).foregroundStyle(.secondary)
            if let reqMachine = node.assignedMachineID {
                Text("Requested: \(node.assignedModelID ?? "auto") @ \(reqMachine)")
                    .font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
            if showPlannedVsActual, let actMachine = node.actualMachineID {
                Text("Actual: \(node.actualModelID ?? "—") @ \(actMachine)")
                    .font(.caption2.monospaced()).foregroundStyle(.green)
            }
            if let sub = node.subWorkflowGraph {
                Chip(text: "Nested: \(sub.nodes.count) nodes", color: .purple)
            }
            if let loop = node.boundedLoop {
                Chip(text: "Bounded Loop ≤\(loop.maxIterations)", color: .teal)
            }
            if let trace {
                Chip(text: "\(trace.status) · \(String(format: "%.2fs", trace.durationSeconds))", color: .green)
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: isSelected ? 2 : 1))
        .onTapGesture { selectedNodeID = node.id }
    }

    // MARK: - Right Inspector

    private var rightInspector: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Component Inspector").font(.headline)
            if let id = selectedNodeID, let idx = graph.nodes.firstIndex(where: { $0.id == id }) {
                let node = graph.nodes[idx]
                Text("\(node.title) (\(node.id))").font(.callout.monospaced())
                Picker("Assignment Policy", selection: Binding(
                    get: { graph.nodes[idx].assignmentPolicy },
                    set: { pushUndo(); graph.nodes[idx].assignmentPolicy = $0 }
                )) {
                    Text("Automatic").tag(NodeAssignmentPolicy.automatic)
                    Text("Preferred").tag(NodeAssignmentPolicy.preferred)
                    Text("Pinned").tag(NodeAssignmentPolicy.pinned)
                }
                .pickerStyle(.segmented)

                if let machineID = node.assignedMachineID, let cfg = store.config.host(id: machineID) {
                    let hs = store.state.hosts[machineID]
                    let installed = hs?.allModels.map(\.1) ?? []
                    Text("Hardware: \(cfg.name) (\(cfg.memoryGB.map { "\($0) GB" } ?? "—"))")
                        .font(.caption)
                    let feasibleSlots = max(1, (cfg.memoryGB ?? 16) / max(4, node.requiredMemoryMB / 1024))
                    Text("Estimated feasible concurrency: \(feasibleSlots) slot(s)")
                        .font(.caption2).foregroundStyle(.secondary)
                    if !installed.isEmpty {
                        Picker("Model", selection: Binding(
                            get: { graph.nodes[idx].assignedModelID ?? "auto" },
                            set: { pushUndo(); graph.nodes[idx].assignedModelID = ($0 == "auto" ? nil : $0) }
                        )) {
                            Text("Automatic").tag("auto")
                            ForEach(installed) { m in
                                Text("\(m.name)\(m.isLoaded ? " ●" : "")").tag(m.name)
                            }
                        }
                    }
                }

                if let reason = node.substitutionReason {
                    Text("Substitution: \(reason)").font(.caption2).foregroundStyle(.orange)
                }

                Button("Remove Node", role: .destructive) {
                    pushUndo()
                    graph.nodes.removeAll { $0.id == id }
                    graph.edges.removeAll { $0.sourceNodeID == id || $0.targetNodeID == id }
                    selectedNodeID = graph.nodes.first?.id
                }
                .controlSize(.small)
            } else {
                Text("Select any node on the canvas to configure hardware, model policy, and capacity.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
    }

    // MARK: - Bottom Panel

    private var bottomPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Panel", selection: $bottomTab) {
                    ForEach(BottomPanelTab.allCases) { t in Text(t.rawValue).tag(t) }
                }
                .pickerStyle(.segmented)
                .frame(width: 460)
                Spacer()
                Text("Mode: \(selectedMode.slashCommand) · Autonomy: \(selectedAutonomy.rawValue)")
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            .padding(8)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    switch bottomTab {
                    case .execution:
                        if executionTrace.isEmpty {
                            Text("Click 'Execute Graph' to run the active orchestration pattern.").font(.caption).foregroundStyle(.secondary)
                        } else {
                            ForEach(executionTrace) { t in
                                Text("[\(t.status.uppercased())] \(t.nodeID) (\(t.kind.displayName)) — \(t.output)")
                                    .font(.caption.monospaced())
                            }
                        }
                    case .evaluation:
                        Text("Independent evaluation & non-negotiable rubric gates active for \(selectedMode.slashCommand).")
                            .font(.caption).foregroundStyle(.secondary)
                    case .telemetry:
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180))], spacing: 8) {
                            ForEach(MissionVisualArtifactKind.allCases) { k in
                                Text(k.displayName).font(.caption2)
                                    .padding(6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    case .logs:
                        ForEach(Array(executionLogs.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Actions

    private func pushUndo() {
        undoStack.append(graph)
        redoStack.removeAll()
    }

    private func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(graph)
        graph = prev
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(graph)
        graph = next
    }

    private func addMachineNode(cfg: HostConfig, state: HostState) {
        pushUndo()
        let id = "node-\(cfg.id)-\(graph.nodes.count + 1)"
        let topModel = state.allModels.first(where: { $0.1.isLoaded })?.1.name ?? state.allModels.first?.1.name
        let node = WorkflowNodeSpec(
            id: id,
            title: cfg.name,
            kind: .physicalMachine,
            assignedMachineID: cfg.id,
            assignedModelID: topModel,
            assignmentPolicy: .preferred
        )
        if let last = graph.nodes.last {
            graph.edges.append(WorkflowEdgeSpec(sourceNodeID: last.id, targetNodeID: id))
        }
        graph.nodes.append(node)
        selectedNodeID = id
    }

    private func addPaletteNode(kind: WorkflowNodeKind) {
        pushUndo()
        let id = "\(kind.rawValue)-\(graph.nodes.count + 1)"
        let loop: BoundedLoopConstruct? = kind == .improvementLoop ? BoundedLoopConstruct(maxIterations: 5) : nil
        let node = WorkflowNodeSpec(id: id, title: kind.displayName, kind: kind, boundedLoop: loop)
        if let last = graph.nodes.last {
            graph.edges.append(WorkflowEdgeSpec(sourceNodeID: last.id, targetNodeID: id))
        }
        graph.nodes.append(node)
        selectedNodeID = id
    }

    private func addCritiquePresetNode(_ preset: CritiqueComponentPreset) {
        pushUndo()
        let id = "critique-\(preset.tierLabel.lowercased())-\(graph.nodes.count + 1)"
        let loop: BoundedLoopConstruct? = preset == .correctionLoop ? BoundedLoopConstruct(maxIterations: 3) : nil
        let node = WorkflowNodeSpec(
            id: id,
            title: preset.rawValue,
            kind: preset.nodeKind,
            inputType: "ArtifactDiff",
            outputType: "CritiqueContract",
            assignedMachineID: preset.defaultMachineID,
            assignedModelID: preset.defaultModelID,
            assignmentPolicy: .automatic,
            boundedLoop: loop
        )
        if let last = graph.nodes.last {
            graph.edges.append(WorkflowEdgeSpec(sourceNodeID: last.id, targetNodeID: id))
        }
        graph.nodes.append(node)
        selectedNodeID = id
    }

    private func runStudioGraph() {
        isExecuting = true
        executionLogs.append("Starting graph '\(graph.title)' in mode \(selectedMode.slashCommand) (\(selectedAutonomy.rawValue))...")
        let currentGraph = graph
        Task {
            do {
                let res = try await store.controlPlane.patternRegistry.executeGraph(currentGraph, input: store.activePromptText) { node, _ in
                    "Executed \(node.title) (\(node.kind.displayName))"
                }
                await MainActor.run {
                    executionTrace = res.nodeTraces
                    executionLogs.append("Completed \(res.nodeTraces.count) node(s) successfully.")
                    isExecuting = false
                }
            } catch {
                await MainActor.run {
                    executionLogs.append("Execution failed: \(error.localizedDescription)")
                    isExecuting = false
                }
            }
        }
    }
}
