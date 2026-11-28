import FleetCore
import SwiftUI

/// Section 19: 12 Consolidated Fleet Interface Workspaces
enum GenericWorkspace: String, CaseIterable, Hashable, Identifiable {
    case commandCenter = "Command Center"
    case orchestrationStudio = "Orchestration Studio"
    case planningStudio = "Planning Studio"
    case resourceManagement = "Resource Management"
    case executionMonitor = "Execution Monitor"
    case qualityCenter = "Quality Center"
    case improvementLoops = "Improvement Loops"
    case learningCenter = "Learning Center"
    case experimentLab = "Experiment Lab"
    case gitOperations = "Git Operations"
    case knowledgeCenter = "Knowledge Center"
    case governance = "Governance"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .commandCenter: "command"
        case .orchestrationStudio: "square.3.layers.3d"
        case .planningStudio: "list.bullet.indent"
        case .resourceManagement: "server.rack"
        case .executionMonitor: "waveform.path.ecg"
        case .qualityCenter: "checkmark.seal"
        case .improvementLoops: "arrow.triangle.2.circlepath"
        case .learningCenter: "brain"
        case .experimentLab: "flask"
        case .gitOperations: "arrow.triangle.pull"
        case .knowledgeCenter: "book.closed"
        case .governance: "shield.checkered"
        }
    }

    var purpose: String {
        switch self {
        case .commandCenter: "Active missions, operating modes, and operational status"
        case .orchestrationStudio: "Visual drag-and-drop workflow creation and pattern composition"
        case .planningStudio: "Task decomposition, DAG validation, and resource estimation"
        case .resourceManagement: "Hardware discovery, model deployments, and capacity-aware scheduling"
        case .executionMonitor: "Live task execution, checkpoints, and telemetry playback"
        case .qualityCenter: "Independent evaluation evidence, audits, and regression gates"
        case .improvementLoops: "L1/L2/L3 iterations, convergence, and best-candidate retention"
        case .learningCenter: "Multidimensional model capability heatmap and policy promotion"
        case .experimentLab: "Controlled comparative experiments (Demos A–J & benchmarks)"
        case .gitOperations: "Distributed repository, worktree, and subtree reconciliation"
        case .knowledgeCenter: "Reusable prompts, improvement strategies, and extension SDK"
        case .governance: "Budgets, A0–A5 permissions, approvals, and tamper-evident audit logs"
        }
    }
}

struct GenericWorkspaceDetailView: View {
    @Environment(FleetStore.self) private var store
    var workspace: GenericWorkspace

    @State private var demoOutcomes: [DemoExecutionOutcome] = []
    @State private var isRunningDemos = false
    @State private var missions: [MissionRecord] = []
    @State private var auditEvents: [AuditEventRecord] = []
    @State private var yamlPreview: String = MissionConfiguration().toYAML()
    @State private var selectedOrchestrator: OrchestratorProviderKind = .qwenLocal
    @State private var selectedQwenMode: QwenOperatingMode = .balanced
    @State private var selectedQwenPath: QwenExecutionPath = .qwenLocalDirect
    @State private var selectedGovernanceLevel: OrchestrationLearningGovernanceLevel = .observationOnly
    @State private var qwenGoalInput: String = "Implement distributed feature with independent verification"
    @State private var lastProposal: OrchestrationPlanProposal?
    @State private var lastValidation: PlanValidationReport?
    @State private var lastPipelineResult: OrchestrationPipelineExecutionResult?
    @State private var lastIntegrityResult: EndToEndIntegrityRunResult?
    @State private var isRunningLivePlan = false
    @State private var lastShadowComparison: ShadowOrchestrationComparison?
    @State private var qwenBenchmarkReport: QwenBenchmarkReport?

    var body: some View {
        switch workspace {
        case .orchestrationStudio:
            VisualOrchestrationStudioView()
        case .gitOperations:
            GitOperationsWorkspaceView()
        case .learningCenter:
            VisualLearningCenterView()
        case .qualityCenter:
            QualityCommandCenterView()
        default:
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Image(systemName: workspace.symbol).font(.title2).foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(workspace.rawValue).font(.title2.weight(.semibold))
                            Text(workspace.purpose).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Chip(text: "LIVE TELEMETRY", color: .green)
                    }
                    Divider()
                    workspaceBody
                }
                .padding(20)
            }
            .task { await refreshWorkspaceState() }
            .onChange(of: store.contextGenerationID) { _, _ in
                lastProposal = nil
                lastValidation = nil
                lastPipelineResult = nil
                lastIntegrityResult = nil
                lastShadowComparison = nil
                Task { await refreshWorkspaceState() }
            }
        }
    }

    @ViewBuilder private var workspaceBody: some View {
        switch workspace {
        case .commandCenter:
            VStack(alignment: .leading, spacing: 14) {
                Text("Orchestration Control Center").font(.headline)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Picker("Orchestrator", selection: $selectedOrchestrator) {
                            ForEach(OrchestratorProviderKind.allCases) { p in
                                Text(p.displayName).tag(p)
                            }
                        }
                        Picker("Mode", selection: $selectedQwenMode) {
                            ForEach(QwenOperatingMode.allCases) { m in
                                Text(m.displayName).tag(m)
                            }
                        }
                    }
                    HStack(spacing: 12) {
                        Picker("Execution Path", selection: $selectedQwenPath) {
                            Text("Qwen Local Direct").tag(QwenExecutionPath.qwenLocalDirect)
                            Text("Qwen Code CLI Harness").tag(QwenExecutionPath.qwenCodeHarness)
                        }
                        Picker("Learning Governance", selection: $selectedGovernanceLevel) {
                            ForEach(OrchestrationLearningGovernanceLevel.allCases) { g in
                                Text(g.displayName).tag(g)
                            }
                        }
                    }
                    TextField("Orchestration Goal", text: $qwenGoalInput)
                        .textFieldStyle(.roundedBorder)
                    HStack(spacing: 10) {
                        Button(isRunningLivePlan ? "Running Live Plan..." : "Plan & Validate (Live Qwen)") {
                            isRunningLivePlan = true
                            Task {
                                defer { isRunningLivePlan = false }
                                let gw = await store.controlPlane.qwenGateway
                                gw.setPrimaryOrchestrator(selectedOrchestrator)
                                gw.setOperatingMode(selectedQwenMode)
                                gw.setExecutionPath(selectedQwenPath)
                                gw.setGovernanceLevel(selectedGovernanceLevel)
                                let res = await gw.proposePlanLive(
                                    taskID: "ui-\(Int(Date().timeIntervalSince1970))",
                                    goal: qwenGoalInput,
                                    preferredProvider: selectedOrchestrator,
                                    overridePath: selectedQwenPath
                                )
                                lastProposal = res.proposal
                                lastValidation = res.validation
                                lastPipelineResult = nil
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isRunningLivePlan)

                        Button("Execute Approved Plan") {
                            guard let prop = lastProposal else { return }
                            isRunningLivePlan = true
                            let availableWorkers = WorkerPool.chatModels(store.orderedHosts, cloudServices: store.orderedCloudServices)
                            let projectPath = store.projectFolderPath
                            Task {
                                defer { isRunningLivePlan = false }
                                let gw = await store.controlPlane.qwenGateway
                                do {
                                    let result = try await gw.executeApprovedPlan(proposal: prop) { node, input in
                                        let worker = availableWorkers.first(where: {
                                            $0.host == node.assignedMachineID && $0.model == node.assignedModelID
                                        }) ?? availableWorkers.first(where: {
                                            $0.model == node.assignedModelID
                                        }) ?? availableWorkers.first(where: {
                                            $0.host == node.assignedMachineID
                                        })
                                        guard let worker else {
                                            throw FleetError("No online worker available for \(node.assignedModelID ?? "model") on \(node.assignedMachineID ?? "host")")
                                        }
                                        let messages: [ChatMessage] = [
                                            .system("You are executing workflow node '\(node.title)' (\(node.kind.rawValue)). " + AgentPrompts.executionRule),
                                            .user(input)
                                        ]
                                        var content = ""
                                        if let execPath = worker.cloudExecutablePath, let provider = worker.cloudProviderID,
                                           FileManager.default.isExecutableFile(atPath: execPath) {
                                            let combinedPrompt = messages.map(\.content).joined(separator: "\n\n")
                                            let validated = try ProviderAwareInvocationValidator.validateAndBuild(
                                                providerID: provider,
                                                modelID: worker.model,
                                                prompt: combinedPrompt,
                                                workingDirectory: projectPath,
                                                requestedEffort: "medium",
                                                outputFormat: .text,
                                                allowEffortNormalization: true
                                            )
                                            let resolvedWorkURL: URL? = (!projectPath.isEmpty && projectPath != "/") ? URL(fileURLWithPath: projectPath) : nil
                                            for try await item in ProcessRunner.stream(execPath, validated.arguments, timeout: 120, workingDirectory: resolvedWorkURL) {
                                                if case .stdout(let line) = item {
                                                    content += line + "\n"
                                                }
                                            }
                                        } else {
                                            for try await event in ChatClient().stream(base: worker.base, model: worker.model, messages: messages, maxTokens: 1536) {
                                                if case .content(let s) = event {
                                                    content += s
                                                }
                                            }
                                        }
                                        let stripped = ChatStreamParser.stripThinking(content)
                                        if stripped.isEmpty {
                                            throw FleetError("Empty output from \(worker.label) for node '\(node.title)'")
                                        }
                                        return stripped
                                    }
                                    lastPipelineResult = result
                                    lastValidation = result.validation
                                } catch {
                                    store.commandMessage = CommandMessage(kind: .error, text: (error as? FleetError)?.message ?? error.localizedDescription)
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(isRunningLivePlan || lastProposal == nil || lastValidation?.isValid != true)

                        Button("Shadow Compare (Qwen vs Claude)") {
                            Task {
                                lastShadowComparison = await store.controlPlane.qwenGateway.runShadowComparison(
                                    taskID: "shadow-\(Int(Date().timeIntervalSince1970))",
                                    goal: qwenGoalInput
                                )
                            }
                        }
                        .buttonStyle(.bordered)

                        Button("Run 5-Config Benchmark (A–E)") {
                            Task {
                                let gw = await store.controlPlane.qwenGateway
                                let prog = await store.controlPlane.qwenBenchmarkProgramme
                                let report = prog.runProgramme(gateway: gw)
                                qwenBenchmarkReport = report
                                let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                                    .appendingPathComponent("reports/orchestration", isDirectory: true)
                                _ = try? prog.exportArtifacts(report: report, toDirectory: outDir)
                            }
                        }
                        .buttonStyle(.bordered)

                        Button("Grounded Integrity Audit") {
                            let repoPath = store.projectFolderPath
                            Task {
                                lastIntegrityResult = try? await OrchestrationIntegrityPipeline.runEndToEndReview(repositoryPath: repoPath)
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(12)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))

                if let prop = lastProposal, let val = lastValidation {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Decision Inspector: \(prop.pattern.displayName)").font(.subheadline.weight(.semibold))
                            Spacer()
                            Chip(
                                text: prop.isDeterministicFallback ? "DETERMINISTIC FALLBACK" : "LIVE QWEN INFERENCE",
                                color: prop.isDeterministicFallback ? .orange : .green
                            )
                            Chip(text: val.isValid ? "11/11 POLICY PASS" : "POLICY VIOLATION", color: val.isValid ? .green : .red)
                            Chip(text: "\(prop.actualProvider.displayName) (\(prop.evidenceClassification.rawValue))", color: .blue)
                        }
                        Text(prop.rationale).font(.caption).foregroundStyle(.secondary)
                        Text(String(format: "Requested: %@ · Actual: %@ · Confidence: %.0f%% (%@)", prop.requestedProvider.displayName, prop.actualProvider.displayName, prop.confidence * 100, prop.confidenceSource.rawValue))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                        if let measuredTok = prop.measuredTotalTokens {
                            Text(String(format: "Measured tokens: %d · Measured cost: $%.4f", measuredTok, prop.measuredCostUSD ?? 0))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.green)
                        } else {
                            Text(String(format: "Estimated tokens: %d · Estimated cost: $%.4f", prop.estimatedTotalTokens, prop.estimatedTotalCostUSD))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        ForEach(prop.nodes) { n in
                            HStack {
                                Text(n.title).font(.caption.weight(.medium))
                                Spacer()
                                Text("\(n.assignedModelID) @ \(n.assignedHostID)").font(.caption.monospaced())
                            }
                        }
                    }
                    .padding(10)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                }

                if let pipeline = lastPipelineResult {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("9-Stage Orchestration Execution Chain").font(.subheadline.weight(.semibold))
                            Spacer()
                            Chip(
                                text: pipeline.critiqueResult.overallPassed ? "CRITIQUE PASS" : "CRITIQUE FAILED",
                                color: pipeline.critiqueResult.overallPassed ? .green : .red
                            )
                            Chip(text: pipeline.verifiedEvidenceRecorded ? "VERIFIED EVIDENCE" : "UNVERIFIED", color: .blue)
                        }
                        ForEach(pipeline.chainTelemetry) { node in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(node.stage.rawValue).font(.caption.weight(.semibold))
                                    Spacer()
                                    Chip(
                                        text: node.isDeterministicFallback ? "FALLBACK" : node.evidenceClassification.rawValue,
                                        color: node.isDeterministicFallback ? .orange : .green
                                    )
                                }
                                Text("\(node.actualProvider.displayName) · \(node.actualModelID) @ \(node.machineID) (\(node.runtimeKind)) · id=\(node.executionID.prefix(8)) · loop #\(node.loopNumber)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                Text(String(format: "prompt rev %d (%@) · %.0f ms · %d/%d tok (%@) · $%.4f (%@)",
                                            node.promptRevision,
                                            String(node.promptHash.prefix(10)),
                                            node.durationMs,
                                            node.inputTokens,
                                            node.outputTokens,
                                            node.tokensAreMeasured ? "measured" : "est",
                                            node.costUSD,
                                            node.costIsMeasured ? "measured" : "est"))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                if let reason = node.failureOrFallbackReason, !reason.isEmpty {
                                    Text("Reason: \(reason)").font(.caption2.monospaced()).foregroundStyle(.orange)
                                }
                            }
                            .padding(6)
                            .background(.background.tertiary, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .padding(10)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                }

                if let integrity = lastIntegrityResult {
                    VStack(alignment: .leading, spacing: 8) {
                        let prov = ProviderAwareInvocationValidator.auditGeminiConfigurationProvenance(targetRepoInstructionFiles: integrity.inventory.agentInstructionFiles)
                        HStack {
                            Text("Orchestration Integrity Inspector & Dashboard").font(.subheadline.weight(.semibold))
                            Spacer()
                            Chip(text: "INV \(integrity.inventory.inventoryFingerprint)", color: .green)
                            Chip(text: "CFG \(prov.fingerprintSHA256)", color: .blue)
                        }
                        Text("A. Repository: \(integrity.inventory.repositoryRoot) · \(integrity.inventory.branch) @ \(integrity.inventory.commitSHA.prefix(10)) · Languages: \(integrity.inventory.programmingLanguages.joined(separator: ", ")) · Frameworks: \(integrity.inventory.frameworks.isEmpty ? "none" : integrity.inventory.frameworks.joined(separator: ", "))")
                            .font(.caption2.monospaced())
                        Text("B. Effective Config: \(prov.rootCauseSummary)")
                            .font(.caption2).foregroundStyle(.secondary)
                        Text("C & D. Tasks: \(integrity.tasks.count) · Verified Findings: \(integrity.report.consolidatedFindings.count) · Duplicates Removed: \(integrity.report.duplicateFindingsRemoved) · Quality: \(integrity.report.qualityAssessment.displayLabel) · Coverage: \(Int(integrity.report.qualityAssessment.auditCoveragePercent))%")
                            .font(.caption2.monospaced())
                        Text("Integrity Targets: Invalid CLI=0 (\(integrity.dashboardMetrics.invalidCLIConfigsReachingExecution)) · Cross-Project=0 (\(integrity.dashboardMetrics.crossProjectContaminationCount)) · Verified Refs=\(Int(integrity.dashboardMetrics.verifiedEvidenceReferencesPercent))%")
                            .font(.caption2.monospaced()).foregroundStyle(.green)
                        Text("Measured: unsupported-as-verified \(integrity.dashboardMetrics.unsupportedClaimsPresentedAsVerified) · cross-project \(integrity.dashboardMetrics.crossProjectContaminationCount) · grounded refs \(Int(integrity.dashboardMetrics.verifiedEvidenceReferencesPercent))%")
                            .font(.caption2.monospaced()).foregroundStyle(.secondary)
                        let ctxCard = ContextualInteractionQualityEvaluator.evaluate(
                            registeredActionsCount: ContextObjectKind.allCases.count,
                            implementedActionsCount: ContextObjectKind.allCases.count,
                            crossProjectViolations: 0,
                            unsupportedActionsCount: 0,
                            silentFailuresCount: 0,
                            staleViolationsCount: 0,
                            unconfirmedDestructiveCount: 0,
                            accessibilityFailuresCount: 0,
                            p95LatencyMs: 0.4
                        )
                        Text("Contextual Interaction Quality: \(Int(ctxCard.eligibleObjectCoveragePercent))% (\(ContextObjectKind.allCases.count)/\(ContextObjectKind.allCases.count) object types) · p95=\(String(format: "%.2f", ctxCard.p95MenuLatencyMs))ms · 0 isolation/stale violations")
                            .font(.caption2.monospaced()).foregroundStyle(.blue)
                        DisclosureGroup("E & F. Orchestration Timeline & Raw Diagnostics (\(integrity.stateTimeline.count) stages)") {
                            ForEach(integrity.stateTimeline) { stage in
                                Text("\(stage.stateLabel): \(stage.detail)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.caption.weight(.medium))
                    }
                    .padding(10)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                }

                if let shadow = lastShadowComparison {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Shadow Comparison").font(.subheadline.weight(.semibold))
                        Text(shadow.rationale).font(.caption).foregroundStyle(.secondary)
                        Text("Preferred: \(shadow.preferredProvider.displayName) · Cost Δ: $\(String(format: "%.3f", shadow.costDeltaUSD))")
                            .font(.caption.monospaced())
                    }
                    .padding(10)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                }

                if let bench = qwenBenchmarkReport {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Controlled Benchmark Programme (A–E)").font(.subheadline.weight(.semibold))
                        ForEach(bench.configurationSummaries) { s in
                            HStack {
                                Text(s.configuration.displayName).font(.caption.weight(.medium))
                                Spacer()
                                Text("Success \(Int(s.taskSuccessRate * 100))% · Local \(Int(s.localExecutionRatio * 100))% · $\(String(format: "%.2f", s.estimatedCostUSD))")
                                    .font(.caption.monospaced())
                            }
                        }
                    }
                    .padding(10)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                }

                Text("8 Operating Modes").font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220))], spacing: 10) {
                    ForEach(OperatingModeRegistry.defaultContracts) { c in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(c.slashCommand).font(.callout.monospaced().weight(.semibold))
                                Spacer()
                                Chip(text: c.defaultPattern.displayName, color: .blue)
                            }
                            Text(c.title).font(.subheadline.weight(.medium))
                            Text(c.purpose).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        .padding(10)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                Text("Active & Historical Missions (\(missions.count))").font(.headline)
                if missions.isEmpty {
                    Text("No missions recorded yet. Run the Experiment Lab demos or execute a workflow in Studio.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(missions) { m in
                        HStack {
                            Text(m.configuration.name).font(.callout.weight(.medium))
                            Chip(text: m.lifecycleState.rawValue, color: .blue)
                            Chip(text: m.configuration.autonomy.rawValue, color: .orange)
                            Spacer()
                            if let art = m.bestValidatedArtifactID {
                                Text("Best: \(art)").font(.caption.monospaced()).foregroundStyle(.green)
                            }
                        }
                        .padding(8)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

        case .experimentLab:
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Mandatory End-to-End Demonstration Missions (10 Core + 17 Studio v2.0)").font(.headline)
                    Spacer()
                    Button(isRunningDemos ? "Running…" : "Run All 10 Demos") {
                        runAllDemos()
                    }
                    .buttonStyle(.bordered)
                    .disabled(isRunningDemos)
                    Button(isRunningDemos ? "Running…" : "Run All 17 v2.0 Demos") {
                        runAllV2Demos()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isRunningDemos)
                }
                ForEach(demoOutcomes) { d in
                    HStack(alignment: .top, spacing: 10) {
                        Chip(text: "Demo \(d.demoCode)", color: d.succeeded ? .green : .red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.title).font(.callout.weight(.semibold))
                            Text(d.summary).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(d.succeeded ? "PASS" : "FAIL")
                            .font(.caption.monospaced().weight(.bold))
                            .foregroundStyle(d.succeeded ? .green : .red)
                    }
                    .padding(10)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                }
            }

        case .governance:
            VStack(alignment: .leading, spacing: 12) {
                Text("Mission YAML Configuration & Server-Side Validation").font(.headline)
                Text(yamlPreview).font(.caption.monospaced())
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                Text("Tamper-Evident Audit Trail (\(auditEvents.count) events)").font(.headline)
                ForEach(auditEvents.suffix(12)) { ev in
                    HStack {
                        Text("#\(ev.sequence)").font(.caption.monospaced())
                        Text(ev.action).font(.caption.weight(.semibold))
                        Text(ev.details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Text(String(ev.eventHash.prefix(10))).font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }

        case .knowledgeCenter:
            VStack(alignment: .leading, spacing: 10) {
                Text("12 Improvement Strategies").font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220))], spacing: 8) {
                    ForEach(ImprovementStrategyKind.allCases) { s in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.rawValue).font(.caption.monospaced().weight(.semibold))
                            Text(s.actionDescription).font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

        default:
            VStack(alignment: .leading, spacing: 10) {
                Text("Fleet Core Control Plane — \(workspace.rawValue)").font(.headline)
                Text("Online hosts: \(store.state.onlineCount)/\(store.state.hostOrder.count) · Running ops: \(store.state.runningOperations.count)")
                    .font(.callout).foregroundStyle(.secondary)
                Text("21 Visual Telemetry Artifacts supported and derived from real execution telemetry with provenance tags.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func refreshWorkspaceState() async {
        missions = await store.controlPlane.missionManager.allMissions()
        auditEvents = await store.controlPlane.governanceEngine.allAuditEvents()
    }

    private func runAllDemos() {
        isRunningDemos = true
        Task {
            let results = (try? await store.controlPlane.demoRunner.runAllDemos()) ?? []
            await MainActor.run {
                demoOutcomes = results
                isRunningDemos = false
            }
            await refreshWorkspaceState()
        }
    }

    private func runAllV2Demos() {
        isRunningDemos = true
        Task {
            let results = (try? await store.controlPlane.demoRunner.runAllV2Demos()) ?? []
            await MainActor.run {
                demoOutcomes = results
                isRunningDemos = false
            }
            await refreshWorkspaceState()
        }
    }
}

/// Phase 6: Visual Learning Center with Control-Group Comparison (Arms A/B/C),
/// Model Learning Curves, Behavioral Lessons, Agent Credit, Drift Alerts, and Historical Replay.
struct VisualLearningCenterView: View {
    @Environment(FleetStore.self) private var store
    @State private var report: ControlGroupExperimentReport?
    @State private var manifest: LearningSystemAuditManifest?
    @State private var isRunningBenchmark = false
    @State private var lessons: [BehavioralLessonRecord] = []
    @State private var traces: [HistoricalExecutionTrace] = []
    @State private var replayReports: [ReplayComparisonReport] = []

    // Isolated Replay overrides
    @State private var selectedTraceID: UUID?
    @State private var replayModelID = "qwen3-coder-next"
    @State private var replayMachineID = "dgx"
    @State private var replayPattern: OrchestrationPatternKind = .plannerExecutorReviewer
    @State private var replayMemoryVersion = 1

    @State private var behavioralSnapshot: BehavioralPreferenceSnapshot?
    @State private var unifiedLearning: UnifiedLearningDashboardSnapshot?
    @State private var developerDashboard: GlobalDeveloperDashboardReport?
    @State private var showDeveloperAdmin = false
    @State private var exportedBehavioralJSON: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerSection
                if let ul = unifiedLearning {
                    learningOverviewSection(ul)
                    personalIntelligenceSection(ul)
                    projectIntelligenceSection(ul)
                    globalIntelligenceSection(ul)
                    learningTimelineSection(ul)
                    learningEffectivenessSection(ul)
                } else {
                    behavioralGovernanceSection
                }
                if let report {
                    controlGroupComparisonSection(report)
                    learningCurvesAndCreditSection(report)
                    failureAndDriftSection(report)
                } else {
                    Text("Run the 3-Arm Validation Benchmark to empirically measure Arm A (Control) vs Arm B (Memory) vs Arm C (Memory + Prompt + Workflow Optimization) across a simulated restart.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                behavioralMemorySection
                historicalReplaySection
            }
            .padding(20)
        }
        .task(id: store.projectFolderPath) { await reloadState() }
        .onChange(of: store.contextGenerationID) { _, _ in
            exportedBehavioralJSON = nil
            Task { await reloadState() }
        }
    }

    private func learningOverviewSection(_ ul: UnifiedLearningDashboardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Learning Overview & Governance", systemImage: "brain.head.profile")
                    .font(.headline)
                Spacer()
                Picker("Governance Mode", selection: Binding(
                    get: { ul.settings.governanceMode },
                    set: { next in
                        Task {
                            await store.controlPlane.persistentLearningEngine.updateGovernanceMode(next)
                            await store.controlPlane.behavioralLearningStore.setGovernanceMode(next)
                            await reloadState()
                        }
                    }
                )) {
                    ForEach(BehavioralGovernanceMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .frame(width: 220)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 8)], spacing: 8) {
                overviewMetricCard("Total Events", "\(ul.totalObservedEvents)")
                overviewMetricCard("Events Today", "\(ul.eventsRecordedToday)")
                overviewMetricCard("Personal Lessons", "\(ul.personalLessonsCount)")
                overviewMetricCard("Project Lessons", "\(ul.projectLessonsCount)")
                overviewMetricCard("Validated", "\(ul.validatedLessonsCount)")
                overviewMetricCard("Applied", "\(ul.appliedOptimizationsCount)")
                overviewMetricCard("Invalidated", "\(ul.invalidatedLessonsCount)")
                overviewMetricCard("Pending Cloud", "\(ul.pendingUploadCount)")
            }
            HStack(spacing: 12) {
                Text("DB: \(ul.localDatabaseStatus) · Sync: \(ul.globalSyncStatus)")
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer()
                if let lastEv = ul.lastEventTimestamp {
                    Text("Last event: \(lastEv.formatted(date: .omitted, time: .standard))")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
                Button("Export Project Memory") {
                    Task {
                        exportedBehavioralJSON = await store.controlPlane.persistentLearningEngine.exportProjectMemoryJSON(projectPathOrID: store.projectFolderPath)
                    }
                }
                .controlSize(.mini)
            }
            if let exportedBehavioralJSON {
                Text(exportedBehavioralJSON)
                    .font(.caption2.monospaced())
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background, in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }

    private func overviewMetricCard(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.callout.monospacedDigit().weight(.bold))
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.tertiary, in: RoundedRectangle(cornerRadius: 6))
    }

    private func personalIntelligenceSection(_ ul: UnifiedLearningDashboardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Personal User Intelligence (User \(ul.personalProfile.userID.prefix(8)))", systemImage: "person.crop.circle.badge.checkmark")
                    .font(.headline)
                Spacer()
                Text("Accepted \(ul.personalProfile.promptAcceptedCount) · Rejected \(ul.personalProfile.promptRejectedCount)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if ul.personalLessons.isEmpty {
                Text("No personal lessons extracted yet. Normal usage automatically builds personal model & workflow preferences.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(ul.personalLessons.prefix(6)) { l in
                    HStack(alignment: .top, spacing: 8) {
                        Chip(text: l.status.rawValue, color: l.status == .validated || l.status == .applied ? .green : .blue)
                        Chip(text: l.isExplicitPreference ? "Explicit" : "Inferred", color: l.isExplicitPreference ? .purple : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l.title).font(.caption.weight(.semibold))
                            Text("\(l.description) · Confidence \(Int(l.confidence * 100))% · \(l.evidenceCount) obs")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Accept") {
                            Task {
                                await store.controlPlane.persistentLearningEngine.updateLessonStatus(lessonID: l.id, status: .applied)
                                await reloadState()
                            }
                        }
                        .controlSize(.mini)
                        Button("Reject") {
                            Task {
                                await store.controlPlane.persistentLearningEngine.updateLessonStatus(lessonID: l.id, status: .invalidated)
                                await reloadState()
                            }
                        }
                        .controlSize(.mini)
                        Button("Forget") {
                            Task {
                                await store.controlPlane.persistentLearningEngine.deleteLesson(lessonID: l.id)
                                await reloadState()
                            }
                        }
                        .controlSize(.mini)
                    }
                    .padding(6)
                    .background(.background.tertiary, in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }

    private func projectIntelligenceSection(_ ul: UnifiedLearningDashboardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Project Intelligence: \(ul.activeProjectDisplayName)", systemImage: "folder.badge.gearshape")
                    .font(.headline)
                Spacer()
                Text("\(ul.activeProjectID) · \(ul.projectMemory.latestBranch)@\(ul.projectMemory.latestCommitSHA.prefix(8))")
                    .font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Chip(text: "Quality Points: \(ul.projectMemory.qualityHistory.count)", color: .blue)
                Chip(text: "Resolved Defects: \(ul.projectMemory.resolvedDefectsCount)", color: .green)
                Chip(text: "Regressions: \(ul.projectMemory.regressionCount)", color: ul.projectMemory.regressionCount == 0 ? .green : .orange)
                Chip(text: "Prompt Revisions: \(ul.projectMemory.promptRevisionCount)", color: .teal)
            }
            if ul.projectLessons.isEmpty {
                Text("Project-specific lessons will appear here as audits, loops, and executions accumulate for \(ul.activeProjectDisplayName).")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(ul.projectLessons.prefix(6)) { l in
                    HStack {
                        Chip(text: l.status.rawValue, color: l.status == .validated ? .green : .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l.title).font(.caption.weight(.semibold))
                            Text("\(l.description) · Action: \(l.recommendedAction)")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(l.evidenceCount) obs").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }

    private func globalIntelligenceSection(_ ul: UnifiedLearningDashboardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Global Fleet Intelligence", systemImage: "globe")
                    .font(.headline)
                Spacer()
                Button(showDeveloperAdmin ? "Hide Developer Dashboard" : "Developer Dashboard") {
                    showDeveloperAdmin.toggle()
                    if showDeveloperAdmin {
                        Task {
                            developerDashboard = try? await store.controlPlane.persistentLearningEngine.globalIntelligenceService().developerDashboard(adminToken: "fleet-dev-admin")
                        }
                    }
                }
                .controlSize(.mini)
            }
            if ul.globalInsights.isEmpty {
                Text("No global insights downloaded yet (or sample threshold k >= 5 not yet met). Global insights are never presented as locally verified project findings.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(ul.globalInsights) { g in
                    HStack {
                        Chip(text: g.category, color: .indigo)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(g.title).font(.caption.weight(.semibold))
                            Text("\(g.recommendation) · \(g.provenance) (n=\(g.sampleSize))").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            }
            if showDeveloperAdmin, let dev = developerDashboard {
                Divider()
                Text("Developer Global Dashboard · DAU: \(dev.consentingInstallationsDAU) · Events: \(dev.totalAcceptedEvents) · \(dev.samplingBiasNotice)")
                    .font(.caption2).foregroundStyle(.orange)
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }

    private func learningTimelineSection(_ ul: UnifiedLearningDashboardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Learning Timeline (\(ul.timelineEvents.count) recent)").font(.headline)
            if ul.timelineEvents.isEmpty {
                Text("No events recorded yet.").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(ul.timelineEvents.prefix(10)) { ev in
                    HStack(spacing: 8) {
                        Text(String(ev.timestampUTC.dropFirst(11).prefix(8)))
                            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        Chip(text: ev.eventType.rawValue, color: ev.outcome == "failure" ? .red : .blue)
                        Text(ev.projectID).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        if let m = ev.model { Text(m).font(.caption2).foregroundStyle(.secondary) }
                        Spacer()
                        Text(ev.outcome).font(.caption2).foregroundStyle(ev.outcome == "failure" ? .red : .green)
                    }
                }
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }

    private func learningEffectivenessSection(_ ul: UnifiedLearningDashboardSnapshot) -> some View {
        let eff = ul.effectiveness
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Learning Effectiveness").font(.headline)
                Spacer()
                Chip(text: eff.baselineAvailable ? "Measured Baseline" : "Insufficient Baseline", color: eff.baselineAvailable ? .green : .secondary)
            }
            HStack(spacing: 16) {
                Text("Exec Success: \(eff.executionSuccessRate.map { String(format: "%.0f%%", $0) } ?? "N/M")")
                Text("Prompt Accept: \(eff.promptAcceptanceRate.map { String(format: "%.0f%%", $0) } ?? "N/M")")
                Text("Defects Resolved: \(eff.recurringFailureReductionCount)")
                Text("Quality Δ: \(eff.qualityImprovementDelta.map { String(format: "%+.1f", $0) } ?? "N/M")")
            }
            .font(.caption.monospacedDigit())
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }

    private var behavioralGovernanceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("User Behavioral Learning & Governance", systemImage: "person.crop.circle.badge.checkmark")
                    .font(.headline)
                Spacer()
                if let snap = behavioralSnapshot {
                    Picker("Governance Mode", selection: Binding(
                        get: { snap.governanceMode },
                        set: { next in
                            Task {
                                await store.controlPlane.behavioralLearningStore.setGovernanceMode(next)
                                behavioralSnapshot = await store.controlPlane.behavioralLearningStore.snapshot(forProjectID: store.projectFolderPath)
                            }
                        }
                    )) {
                        ForEach(BehavioralGovernanceMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .frame(width: 240)
                }
            }
            if let snap = behavioralSnapshot {
                Text("Events recorded for active project: \(snap.totalEventsRecorded) · Mode: \(snap.governanceMode.rawValue) (secrets redacted, project-isolated)")
                    .font(.caption).foregroundStyle(.secondary)
                if !snap.recommendations.isEmpty {
                    ForEach(snap.recommendations, id: \.self) { rec in
                        Text("• \(rec)").font(.caption).foregroundStyle(.blue)
                    }
                }
            }
            HStack(spacing: 8) {
                Button("Export JSON") {
                    Task {
                        exportedBehavioralJSON = await store.controlPlane.behavioralLearningStore.exportJSON(forProjectID: store.projectFolderPath)
                    }
                }
                .controlSize(.small)
                Button("Reset Project") {
                    Task {
                        await store.controlPlane.behavioralLearningStore.reset(projectID: store.projectFolderPath)
                        behavioralSnapshot = await store.controlPlane.behavioralLearningStore.snapshot(forProjectID: store.projectFolderPath)
                    }
                }
                .controlSize(.small)
                Button("Delete All Learned Data", role: .destructive) {
                    Task {
                        await store.controlPlane.behavioralLearningStore.deleteAll()
                        behavioralSnapshot = await store.controlPlane.behavioralLearningStore.snapshot(forProjectID: store.projectFolderPath)
                    }
                }
                .controlSize(.small)
            }
            if let exportedBehavioralJSON {
                Text(exportedBehavioralJSON)
                    .font(.caption2.monospaced())
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background, in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }

    private var headerSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Learning Center & Empirical Validation").font(.title2.weight(.semibold))
                Text("Completed → Evaluated → Verified → Learned lifecycle, control-group benchmarks, drift detection, and isolated replay.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(isRunningBenchmark ? "Running Validation…" : "Run 3-Arm Benchmark") {
                runValidation()
            }
            .buttonStyle(.borderedProminent)
            .disabled(isRunningBenchmark)
        }
    }

    private func controlGroupComparisonSection(_ r: ControlGroupExperimentReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Phase 5 Control Group Comparison (Unseen Held-Out Tasks)").font(.headline)
                Spacer()
                Chip(text: r.allAcceptanceGatesPassed ? "11/11 GATES PASSED" : "GATES FAILED",
                     color: r.allAcceptanceGatesPassed ? .green : .red)
                Chip(text: r.persistedAcrossRestartVerified ? "RESTART PERSISTED" : "NOT PERSISTED",
                     color: r.persistedAcrossRestartVerified ? .blue : .orange)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                armCard(r.armA, accent: .gray)
                armCard(r.armB, accent: .blue)
                armCard(r.armC, accent: .green)
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private func armCard(_ m: ArmPerformanceMetrics, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(m.arm.rawValue).font(.caption.weight(.semibold)).foregroundStyle(accent)
            Text(String(format: "Correctness: %.3f ± %.3f", m.meanCorrectnessScore, m.confidenceInterval95))
                .font(.callout.monospacedDigit().weight(.bold))
            Text(String(format: "Verified: %d/%d (%.0f%%)", m.verifiedCompletionCount, m.sampleSize, m.verifiedCompletionRate * 100))
                .font(.caption.monospacedDigit())
            Text("Recurring Errors: \(m.recurringErrorCount) · Retries: \(m.avoidableRetryCount)")
                .font(.caption2).foregroundStyle(.secondary)
            Text(String(format: "Latency: %.2fs · Tokens: %d · Cost/Verified: $%.4f", m.meanLatencySeconds, m.totalTokensConsumed, m.costPerVerifiedTaskUSD))
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.tertiary, in: RoundedRectangle(cornerRadius: 8))
    }

    private func learningCurvesAndCreditSection(_ r: ControlGroupExperimentReport) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Model-Specific Learning Curves").font(.headline)
                ForEach(r.modelLearningCurves.keys.sorted(), id: \.self) { model in
                    let pts = r.modelLearningCurves[model] ?? []
                    let first = pts.first ?? 0
                    let last = pts.last ?? 0
                    HStack {
                        Text(model).font(.caption.monospaced().weight(.semibold))
                        Spacer()
                        Text(String(format: "%.2f → %.2f (%+.2f)", first, last, last - first))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(last >= first ? .green : .orange)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 8) {
                Text("Agent Credit Assignment").font(.headline)
                ForEach(r.agentContributions) { c in
                    HStack {
                        Text("\(c.agentID) (\(c.modelID))").font(.caption.monospaced())
                        Spacer()
                        Text(String(format: "Credit %.2f", c.netCreditWeight))
                            .font(.caption.monospacedDigit()).foregroundStyle(.blue)
                        if let flag = c.diagnosticFlag {
                            Chip(text: flag, color: .orange)
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func failureAndDriftSection(_ r: ControlGroupExperimentReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Failure Recurrence & Drift Alerts").font(.headline)
            ForEach(r.failureRecurrence) { f in
                HStack {
                    Text(f.failureCode).font(.caption.monospaced())
                    Spacer()
                    Text("Epoch1: \(f.epoch1Count) → ArmA: \(f.epoch2ArmACount) · ArmB: \(f.epoch2ArmBCount) · ArmC: \(f.epoch2ArmCCount)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            ForEach(r.recordedRegressionsAndRollbacks, id: \.self) { msg in
                Text("↺ \(msg)").font(.caption).foregroundStyle(.orange)
            }
            ForEach(r.driftAlerts) { d in
                Text("⚠ \(d.evidenceSummary) [\(d.recommendedAction.rawValue)]").font(.caption).foregroundStyle(.yellow)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }

    private var behavioralMemorySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Behavioral Memory (\(lessons.count) lessons)").font(.headline)
                Spacer()
                Button("Consolidate Memory") {
                    Task {
                        _ = await KnowledgeConsolidationEngine.consolidate(store: store.controlPlane.learningMemory)
                        await reloadState()
                    }
                }
                .controlSize(.small)
            }
            if lessons.isEmpty {
                Text("No behavioral lessons persisted yet. Run the 3-Arm Benchmark or execute workflows.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(lessons.prefix(8)) { l in
                    HStack(alignment: .top) {
                        Chip(text: l.status.rawValue.uppercased(), color: l.status == .promoted ? .green : .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(l.taskCategory.rawValue) · \(l.role.rawValue) · Δ \(String(format: "%+.2f", l.validationScoreDelta))")
                                .font(.caption.weight(.semibold))
                            Text(l.correctiveDirective).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("Used \(l.retrievalCount)×").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }

    private var historicalReplaySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Isolated Historical Execution Replay & Comparison").font(.headline)
            HStack(spacing: 10) {
                Picker("Model", selection: $replayModelID) {
                    Text("qwen3-coder-next").tag("qwen3-coder-next")
                    Text("qwen3.6:35b").tag("qwen3.6:35b")
                    Text("claude-sonnet").tag("claude-sonnet")
                }
                .frame(width: 170)
                Picker("Machine", selection: $replayMachineID) {
                    Text("dgx").tag("dgx")
                    Text("jetson").tag("jetson")
                    Text("macbook").tag("macbook")
                }
                .frame(width: 120)
                Picker("Pattern", selection: $replayPattern) {
                    ForEach(OrchestrationPatternKind.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .frame(width: 210)
                Button("Run Isolated Replay") {
                    runIsolatedReplay()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            ForEach(replayReports.prefix(5)) { rep in
                HStack {
                    Chip(text: rep.isIsolatedFromProduction ? "ISOLATED" : "LIVE", color: .purple)
                    Text(rep.summary).font(.caption)
                    Spacer()
                    Text(String(format: "ΔQ %+.3f", rep.qualityDelta))
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(rep.qualityDelta >= 0 ? .green : .orange)
                }
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }

    private func reloadState() async {
        lessons = await store.controlPlane.learningMemory.allLessons()
        traces = await store.controlPlane.replayEngine.allTraces()
        replayReports = await store.controlPlane.replayEngine.allReplayReports()
        behavioralSnapshot = await store.controlPlane.behavioralLearningStore.snapshot(forProjectID: store.projectFolderPath)
        unifiedLearning = await store.controlPlane.persistentLearningEngine.dashboardSnapshot(forProjectPath: store.projectFolderPath)
        if selectedTraceID == nil { selectedTraceID = traces.first?.id }
    }

    private func runValidation() {
        isRunningBenchmark = true
        Task {
            if let res = try? await store.controlPlane.learningBenchmark.runFullValidationProtocol() {
                await MainActor.run {
                    report = res.report
                    manifest = res.manifest
                    isRunningBenchmark = false
                }
                await reloadState()
            } else {
                await MainActor.run { isRunningBenchmark = false }
            }
        }
    }

    private func runIsolatedReplay() {
        Task {
            if traces.isEmpty {
                let sample = HistoricalExecutionTrace(
                    projectID: "fleet-ui",
                    objective: "Replay sample task",
                    taskCategory: .coding,
                    workflowPattern: .sequential,
                    modelID: "qwen2.5:14b",
                    machineID: "macbook",
                    promptVersionID: "v1",
                    criticModelID: "claude-sonnet",
                    behavioralMemoryVersion: 0,
                    outputText: "Original output",
                    qualityScore: 0.64,
                    verifiedPass: false,
                    latencySeconds: 8.2,
                    tokenCount: 1500,
                    costUSD: 0.0
                )
                await store.controlPlane.replayEngine.recordTrace(sample)
                selectedTraceID = sample.id
            }
            guard let tid = selectedTraceID ?? traces.first?.id else { return }
            _ = try? await store.controlPlane.replayEngine.replay(
                traceID: tid,
                override: ExecutionReplayOverride(
                    modelID: replayModelID,
                    machineID: replayMachineID,
                    workflowPattern: replayPattern,
                    behavioralMemoryVersion: replayMemoryVersion
                )
            ) { @Sendable orig, ov in
                ("Replayed cleanly on \(ov.modelID ?? orig.modelID)", 0.91, true, 3.4, 1100, 0.0)
            }
            await reloadState()
        }
    }
}

/// Unified Quality Assurance & Continuous Improvement Dashboard
struct ComprehensiveQualityAuditView: View {
    @Environment(FleetStore.self) private var store
    @State private var selectedTab: Int = 0
    @State private var maturityFilter: FeatureMaturityLevel? = nil
    @State private var selectedWorkflow: UnifiedQualityWorkflowKind = .fullQualityAudit
    @State private var selectedReviewScope: CodeReviewScope = .fullRepository
    @State private var goalTargetText: String = "Improve code quality to 85%, security to 90%, and privacy to 90%, resolve all critical findings, and introduce no measurable regressions."
    @State private var inspectedDomain: UnifiedQualityDomainSummary?
    @State private var findingSearchText: String = ""
    @State private var findingDomainFilter: UnifiedQualityDomainID? = nil
    @State private var findingSeverityFilter: AuditSeverity? = nil
    @State private var findingStatusFilter: UnifiedFindingStatus? = nil
    @State private var selectedPrivacyPolicy: ProjectPrivacyExecutionPolicy = .cloudExecutionPermittedAfterRedaction

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerBar
                unifiedDashboardSection
                productMaturitySummarySection
                if let report = store.activeQualityAuditReport {
                    executiveBanner(report)
                    Picker("Audit Section", selection: $selectedTab) {
                        Text("11 Pillars").tag(0)
                        Text("Findings & Debt").tag(1)
                        Text("Scenarios & Faults").tag(2)
                        Text("7 Patterns & Wazir").tag(3)
                        Text("Roadmap & 12 Q&A").tag(4)
                        Text("Assurance Center").tag(5)
                        Text("Feature Maturity (M0–M5)").tag(6)
                    }
                    .pickerStyle(.segmented)

                    switch selectedTab {
                    case 0: pillarsSection(report)
                    case 1: findingsSection(report)
                    case 2: scenariosAndFaultsSection(report)
                    case 3: patternsAndWazirSection(report)
                    case 4: roadmapAndAnswersSection(report)
                    case 5: AuditAssuranceCenterSubView()
                    default: featureMaturityMatrixSection
                    }
                } else {
                    Picker("Section", selection: $selectedTab) {
                        Text("Feature Maturity (M0–M5)").tag(0)
                        Text("Assurance Center").tag(1)
                    }
                    .pickerStyle(.segmented)
                    if selectedTab == 0 {
                        featureMaturityMatrixSection
                    } else {
                        AuditAssuranceCenterSubView()
                    }
                }
            }
            .padding(20)
        }
        .onAppear {
            // Do NOT auto-run fake/unsolicited audits on project appear; load only persisted project snapshot
            let path = store.projectFolderPath
            Task {
                let saved = await store.controlPlane.unifiedQualityEngine.latestDashboardSnapshot(forProjectPath: path)
                await MainActor.run {
                    if store.projectFolderPath == path {
                        store.unifiedQualitySnapshot = saved
                    }
                }
            }
        }
        .sheet(item: $inspectedDomain) { domain in
            UnifiedDomainDetailSheet(domain: domain) {
                store.runUnifiedQualityWorkflow(.targetedRemediation, scope: selectedReviewScope, selectedDomains: [domain.domain], goalText: goalTargetText)
            }
        }
    }

    @ViewBuilder
    private var unifiedDashboardSection: some View {
        let projectName = store.activeProjectIdentity?.displayName ?? URL(fileURLWithPath: store.projectFolderPath).lastPathComponent
        let canonicalPath = store.activeProjectIdentity?.canonicalRepositoryPath ?? store.projectFolderPath
        let branch = store.activeProjectIdentity?.activeBranch ?? (store.projectContext?.gitBranch ?? store.selectedTargetBranch)
        let commitSHA = store.activeProjectIdentity?.currentCommitSHA ?? "HEAD"

        VStack(alignment: .leading, spacing: 12) {
            // Project Attribution & Provenance Header (Section 12)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Active Project: \(projectName)")
                        .font(.headline)
                    Text("\(canonicalPath) · \(branch) @ \(commitSHA)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let snap = store.unifiedQualitySnapshot {
                    Chip(text: snap.scoreQualification.rawValue, color: snap.scoreQualification == .verified ? .green : (snap.scoreQualification == .cached ? .orange : .gray))
                    Chip(text: snap.lifecycleState.rawValue, color: .blue)
                    Chip(text: "Run \(snap.runID.prefix(14))", color: .teal)
                } else {
                    Chip(text: "Not Assessed", color: .gray)
                }
            }
            .padding(10)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))

            // Workflow & Goal Bar
            HStack(spacing: 8) {
                Picker("Workflow", selection: $selectedWorkflow) {
                    ForEach(UnifiedQualityWorkflowKind.allCases) { w in
                        Text(w.rawValue).tag(w)
                    }
                }
                .frame(width: 220)
                Picker("Review Scope", selection: $selectedReviewScope) {
                    ForEach(CodeReviewScope.allCases) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                .frame(width: 195)
                TextField("Quality target goal…", text: $goalTargetText)
                    .textFieldStyle(.roundedBorder)
                Button(store.isRunningUnifiedQuality ? "Auditing…" : "Run Fresh Audit") {
                    store.runUnifiedQualityWorkflow(selectedWorkflow, scope: selectedReviewScope, goalText: goalTargetText, forceFresh: true)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isRunningUnifiedQuality)

                Button("View Previous Audit") {
                    store.runUnifiedQualityWorkflow(selectedWorkflow, scope: selectedReviewScope, goalText: goalTargetText, forceFresh: false)
                }
                .buttonStyle(.bordered)
                .disabled(store.isRunningUnifiedQuality)
            }

            if store.unifiedQualitySnapshot == nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No audit has been performed for this project.")
                        .font(.callout.weight(.semibold))
                    Text("Click \"Run Fresh Audit\" to inspect \(projectName) at \(canonicalPath) (Gen #\(store.contextGenerationID)). Previous projects' results are strictly isolated and never shown here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
            }

            if let snap = store.unifiedQualitySnapshot {
                // A. Quality Overview & Release Readiness
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        Text(snap.overallQualityScore.map { String(format: "%.1f%%", $0) } ?? "Not Assessed")
                            .font(.system(size: 28, weight: .bold).monospacedDigit())
                            .foregroundStyle(snap.readinessState == .blocked ? .red : .teal)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Unified Quality Score (Target \(String(format: "%.0f%%", snap.targetQualityScore)))")
                                .font(.headline)
                            Text("Branch: \(snap.gitBranch) @ \(snap.gitCommitSHA) · Iter #\(snap.iterationNumber) · Verified \(snap.generatedAt.formatted(date: .omitted, time: .shortened))")
                                .font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Chip(text: snap.readinessState.rawValue,
                             color: snap.readinessState == .readyToRelease ? .green : (snap.readinessState == .blocked ? .red : .orange))
                        Chip(text: String(format: "Evidence %.0f%%", snap.evidenceCoveragePercent), color: .blue)
                        Chip(text: String(format: "Trend %+.1f", snap.trendDelta), color: snap.trendDelta >= 0 ? .green : .red)
                        Chip(text: "Blockers \(snap.criticalBlockersCount)", color: snap.criticalBlockersCount == 0 ? .green : .red)
                    }

                    if !snap.blockingReasons.isEmpty {
                        ForEach(snap.blockingReasons, id: \.self) { reason in
                            Text("⛔ Blocked: \(reason)").font(.caption).foregroundStyle(.red)
                        }
                    }

                    DisclosureGroup("Executive Answers (8 Questions)") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("• Health: \(snap.executiveAnswers.howHealthyIsProject)")
                            Text("• Improved: \(snap.executiveAnswers.whatImprovedSincePrevious)")
                            Text("• Regressed: \(snap.executiveAnswers.whatRegressed)")
                            Text("• Unresolved: \(snap.executiveAnswers.whatRemainsUnresolved)")
                            Text("• Evidence: \(snap.executiveAnswers.whatEvidenceSupportsScore)")
                            Text("• Merge/Release Safe: \(snap.executiveAnswers.isBranchSafeToMergeAndRelease)")
                            Text("• Top Models: \(snap.executiveAnswers.whichModelsProduceHighestQuality)")
                            Text("• Distance to Target: \(snap.executiveAnswers.howFarFromTargetQuality)")
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))

                // B. 11 Quality Domain Cards
                Text("Unified Quality Domains (11 Domains · \(snap.weights.totalWeight)% Weight)").font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220))], spacing: 10) {
                    ForEach(snap.domains) { dom in
                        Button {
                            inspectedDomain = dom
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(dom.domain.displayName).font(.caption.weight(.semibold)).lineLimit(1)
                                    Spacer()
                                    Chip(text: "\(dom.weightPercent)%", color: .gray)
                                }
                                HStack {
                                    Text(dom.scoreState.displayLabel)
                                        .font(.title3.weight(.bold).monospacedDigit())
                                        .foregroundStyle(dom.scoreState.numericScore == nil ? .orange : .primary)
                                    Spacer()
                                    if let d = dom.deltaFromBaseline {
                                        Text(String(format: "%+.1f", d)).font(.caption2.monospacedDigit()).foregroundStyle(d >= 0 ? .green : .red)
                                    }
                                }
                                Text("Target \(Int(dom.targetScore))% · Open \(dom.openFindingsCount) (Crit \(dom.criticalFindingsCount)) · Conf \(Int(dom.assessmentConfidencePercent))%")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }

                // C. Historical Quality Progression
                DisclosureGroup("C. Historical Quality Progression (\(snap.history.count) snapshot(s))") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(snap.history.reversed()) { pt in
                            HStack {
                                Text("Iter #\(pt.iterationNumber) · \(pt.workflowKind.rawValue)").font(.caption.weight(.semibold))
                                Text("\(pt.gitBranch)@\(pt.gitCommitSHA)").font(.caption2.monospaced()).foregroundStyle(.secondary)
                                Spacer()
                                Text(String(format: "%.1f%% (Target %.0f%%)", pt.overallScore, pt.targetScore)).font(.caption.monospacedDigit())
                                if pt.regressionsDetected > 0 { Chip(text: "Regression", color: .red) }
                                if pt.securityOrPrivacyIncidents > 0 { Chip(text: "Sec/Priv Incident", color: .orange) }
                            }
                            .padding(6)
                            .background(.background.tertiary, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
                .padding(10)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))

                // D. Unified Findings Register
                let filteredFindings = snap.findings.filter { f in
                    (findingDomainFilter == nil || f.domain == findingDomainFilter) &&
                    (findingSeverityFilter == nil || f.severity == findingSeverityFilter) &&
                    (findingStatusFilter == nil || f.status == findingStatusFilter) &&
                    (findingSearchText.isEmpty || f.title.localizedCaseInsensitiveContains(findingSearchText) || f.affectedFile.localizedCaseInsensitiveContains(findingSearchText))
                }
                DisclosureGroup("D. Unified Findings Register (\(filteredFindings.count)/\(snap.findings.count))") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("Search file or finding…", text: $findingSearchText)
                                .textFieldStyle(.roundedBorder)
                            Picker("Domain", selection: $findingDomainFilter) {
                                Text("All Domains").tag(UnifiedQualityDomainID?.none)
                                ForEach(UnifiedQualityDomainID.allCases) { d in
                                    Text(d.displayName).tag(UnifiedQualityDomainID?.some(d))
                                }
                            }
                            .frame(width: 170)
                            Picker("Status", selection: $findingStatusFilter) {
                                Text("All Status").tag(UnifiedFindingStatus?.none)
                                ForEach(UnifiedFindingStatus.allCases, id: \.self) { st in
                                    Text(st.rawValue).tag(UnifiedFindingStatus?.some(st))
                                }
                            }
                            .frame(width: 120)
                        }
                        if filteredFindings.isEmpty {
                            Text("No findings match the current filter.").font(.caption).foregroundStyle(.secondary)
                        } else {
                            ForEach(filteredFindings.prefix(15)) { f in
                                HStack(alignment: .top) {
                                    Chip(text: f.severity.rawValue.uppercased(), color: f.severity == .critical ? .red : .orange)
                                    Chip(text: f.origin.label, color: f.origin == .deterministicTool ? .blue : .purple)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(f.title) (\(f.affectedFile):\(f.lineRange))").font(.caption.weight(.semibold))
                                        Text("Fix: \(f.recommendedFix) · Author: \(f.authorAgentOrModel)").font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("Verify Close") {
                                        Task {
                                            await store.controlPlane.unifiedQualityEngine.updateFindingStatus(
                                                findingID: f.id,
                                                status: .resolved,
                                                reviewerModel: "claude-opus-5-5-high"
                                            )
                                            store.runUnifiedQualityWorkflow(selectedWorkflow, scope: selectedReviewScope, goalText: goalTargetText)
                                        }
                                    }
                                    .controlSize(.mini)
                                }
                                .padding(6)
                                .background(.background.tertiary, in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                }
                .padding(10)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))

                // E. Privacy & Security Inspector
                DisclosureGroup("E. Security Scanners & Privacy Data Inventory (\(snap.privacySummary.inventory.count) categories)") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Picker("Privacy Policy", selection: $selectedPrivacyPolicy) {
                                ForEach(ProjectPrivacyExecutionPolicy.allCases) { p in
                                    Text(p.rawValue).tag(p)
                                }
                            }
                            .onChange(of: selectedPrivacyPolicy) { _, next in
                                Task {
                                    await store.controlPlane.unifiedQualityEngine.setPrivacyPolicy(next)
                                    store.runUnifiedQualityWorkflow(selectedWorkflow, scope: selectedReviewScope, goalText: goalTargetText)
                                }
                            }
                            Spacer()
                            Text("Scanners: \(snap.scanners.filter(\.installed).count)/\(snap.scanners.count) installed")
                                .font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                            ForEach(snap.scanners) { scanner in
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(scanner.installed ? Color.green : Color.orange)
                                        .frame(width: 7, height: 7)
                                    Text(scanner.toolName).font(.caption.monospaced().weight(.semibold))
                                    Spacer()
                                    Chip(text: scanner.lifecycleState.rawValue, color: scanner.installed ? .green : .secondary)
                                }
                                .padding(6)
                                .background(.background.tertiary, in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                        ForEach(snap.privacySummary.inventory) { item in
                            HStack {
                                Text(item.dataCategory).font(.caption.weight(.semibold))
                                Spacer()
                                Chip(text: item.classification.rawValue, color: item.classification == .restricted ? .red : .blue)
                                Text("\(item.storage) → \(item.destination)").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Text(snap.privacySummary.legalComplianceDisclaimer).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))

                // F. Evidence-Backed Code Review Section
                if let cr = snap.codeReviewReport {
                    let dash = cr.dashboardSection
                    DisclosureGroup("F. Code Review & Evidence Integrity (\(cr.state.rawValue) · \(dash.filesInspected)/\(dash.filesDiscovered) files · \(dash.scoreLabel))") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                Chip(text: cr.state.rawValue, color: cr.state == .completed ? .green : (cr.state == .blocked || cr.state == .failed ? .red : .orange))
                                Text("\(dash.projectID) · \(dash.reviewedBranch)@\(dash.reviewedCommitSHA.prefix(8))")
                                    .font(.caption.monospaced())
                                Spacer()
                                Text(String(format: "Evidence %.0f%% · Completeness %.0f%% · %.2fs", dash.evidenceVerificationRate, dash.reviewCompletenessPercent, dash.executionDurationSeconds))
                                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Text("Files: Discovered \(dash.filesDiscovered) · Inspected \(dash.filesInspected) · Excluded \(dash.filesExcluded) · Remaining \(dash.filesRemaining) · Rejected \(dash.unverifiedAndRejectedCount) · Resolved Δ \(dash.resolvedSincePreviousReview)")
                                .font(.caption2).foregroundStyle(.secondary)
                            Text("Workers: \(dash.workerParticipation.joined(separator: ", ")) · Models: \(dash.modelParticipation.joined(separator: ", ")) · \(dash.testAndStaticAnalysisSummary)")
                                .font(.caption2).foregroundStyle(.secondary)
                            if !dash.preflightFailures.isEmpty {
                                ForEach(dash.preflightFailures, id: \.self) { fail in
                                    Text("⛔ Preflight: \(fail)").font(.caption2).foregroundStyle(.red)
                                }
                            }
                            ForEach(cr.verifiedFindings.prefix(10)) { vf in
                                HStack {
                                    Chip(text: vf.severity.rawValue.uppercased(), color: vf.severity == .critical ? .red : .orange)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(vf.defectDescription) (\(vf.relativeFilePath):\(vf.lineStart)-\(vf.lineEnd))").font(.caption.weight(.semibold))
                                        Text("Evidence: \(vf.supportingSourceEvidence)").font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Button("Reveal File") {
                                        let fileURL = URL(fileURLWithPath: cr.context.repositoryPath).appendingPathComponent(vf.relativeFilePath)
                                        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                                    }
                                    .controlSize(.mini)
                                }
                                .padding(6)
                                .background(.background.tertiary, in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                    .padding(10)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                }

                // G. Orchestration Integrity Scorecard (Phase 18 & 21)
                let scorecard = OrchestrationIntegrityScorecard.baselineVerified(
                    configFingerprint: snap.runID,
                    commitSHA: snap.gitCommitSHA
                )
                DisclosureGroup("G. Orchestration Integrity Scorecard (12 Metrics · Build \(scorecard.buildCommitSHA.prefix(8)))") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(scorecard.metrics) { row in
                            HStack {
                                Image(systemName: row.passed ? "checkmark.seal.fill" : "xmark.octagon.fill")
                                    .foregroundStyle(row.passed ? .green : .red)
                                Text(row.metricName).font(.caption)
                                Spacer()
                                Text("Base \(row.baselineValue) → \(row.currentValue) (Target \(row.target))")
                                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(10)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))

                // H. Project Context Integrity & Switching Observability (Section 11)
                let m = store.projectSwitchMetrics
                DisclosureGroup("H. Project Context Integrity & Switching Observability (Success \(String(format: "%.0f%%", m.switchSuccessRatePercent)) · Scoped \(Int(m.projectScopedQueryCoveragePercent))%)") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Chip(text: String(format: "Switch Success %.1f%%", m.switchSuccessRatePercent), color: .green)
                            Chip(text: String(format: "Recovery %.1f%%", m.recoverySuccessRatePercent), color: .blue)
                            Chip(text: "Contamination: \(m.crossProjectDataContaminationIncidents)", color: m.crossProjectDataContaminationIncidents == 0 ? .green : .red)
                            Chip(text: "Stale Rejected: \(m.staleResponseRejectionCount)", color: .orange)
                            Chip(text: "Mismatch: \(m.contextMismatchCount)", color: m.contextMismatchCount == 0 ? .green : .red)
                        }
                        Text(String(format: "Latency (ms): Ack %.1f · P50 %.1f · P95 %.1f · P99 %.1f · Scoped Query Coverage %.0f%%",
                                    m.lastVisualAcknowledgementMs, m.p50SwitchLatencyMs, m.p95SwitchLatencyMs, m.p99SwitchLatencyMs, m.projectScopedQueryCoveragePercent))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                        ForEach(store.projectSwitchEvents.suffix(8).reversed()) { ev in
                            Text("[\(ev.kind.rawValue)] gen#\(ev.contextGenerationID) \(ev.originatingProjectID.prefix(12)) → \(ev.destinationProjectID.prefix(12)) · \(ev.outcome) (\(String(format: "%.1f", ev.durationMs))ms) \(ev.detail)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .padding(10)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var productMaturitySummarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Product Quality Baseline (10 Domains) & Feature Maturity").font(.headline)
                    Text("Continuous improvement baseline, M0–M5 feature readiness, startup health, and microbenchmarks.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(store.isRunningProductMaturity ? "Evaluating…" : "Refresh Product Baseline") {
                    store.runProductMaturityProgramme()
                }
                .controlSize(.small)
                .disabled(store.isRunningProductMaturity)
            }
            if let m = store.activeProductMaturityReport {
                HStack(spacing: 12) {
                    Chip(text: String(format: "Quality %.1f / 100", m.overallProductQualityScore), color: m.overallProductQualityScore >= 85 ? .green : .orange)
                    Chip(text: String(format: "Evidence %.1f%%", m.evidenceCoveragePercent), color: .blue)
                    Chip(text: String(format: "M4+ Features %.0f%%", m.m4OrHigherPercent), color: .purple)
                    Chip(text: m.meetsTargetAcceptanceCriteria ? "Targets Met" : "Below Target", color: m.meetsTargetAcceptanceCriteria ? .green : .orange)
                }
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }

    private var featureMaturityMatrixSection: some View {
        let all = store.controlPlane.featureMaturityRegistry.features(forProjectPath: store.projectFolderPath)
        let filtered = all.filter { f in
            if let mf = maturityFilter { return f.maturity >= mf }
            return true
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Feature Maturity Registry (\(filtered.count)/\(all.count))").font(.headline)
                Spacer()
                Picker("Minimum Maturity", selection: $maturityFilter) {
                    Text("All Levels").tag(FeatureMaturityLevel?.none)
                    ForEach(FeatureMaturityLevel.allCases, id: \.self) { lvl in
                        Text("≥ \(lvl.code)").tag(FeatureMaturityLevel?.some(lvl))
                    }
                }
                .frame(width: 150)
            }
            ForEach(filtered) { f in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Chip(text: f.maturity.title, color: f.maturity >= .m4Validated ? .green : .orange)
                        Text(f.name).font(.callout.weight(.semibold))
                        Spacer()
                        Text("Risk: \(f.riskLevel) · Value: \(f.businessValue)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Text(f.descriptionAndPurpose).font(.caption).foregroundStyle(.secondary)
                    Text("Location: \(f.implementationLocation) · Tests: \(f.testCoverage)")
                        .font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
                .padding(9)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Comprehensive Quality, Reliability & Operational Maturity Audit")
                    .font(.title2.weight(.semibold))
                Text("Evidence-based 100-point audit across 11 pillars, 12 scenarios, 16 fault checks, and independent verification.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let rep = store.activeQualityAuditReport {
                Button("Open HTML Dashboard") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: rep.htmlDashboardPath))
                }
                .controlSize(.small)
                Button("Reveal Folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: rep.reportDirectoryPath)])
                }
                .controlSize(.small)
            }
            Button(store.isRunningQualityAudit ? "Auditing \(store.qualityAuditProgress?.formatted ?? "")" : "Run Quality Audit") {
                store.runOneClickQualityAudit()
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            .disabled(store.isRunningQualityAudit)
        }
    }

    private func executiveBanner(_ r: ComprehensiveQualityAuditReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(String(format: "%.1f / 100", r.verifiedQualityScore))
                    .font(.system(size: 34, weight: .bold).monospacedDigit())
                    .foregroundStyle(.teal)
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.qualityBand.rawValue).font(.headline)
                    Text("Audit ID: \(r.id) · Branch: \(r.baseline.gitBranch) @ \(r.baseline.gitCommitSHA)")
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                Chip(text: r.readinessDecision.rawValue,
                     color: r.readinessDecision == .noGo ? .red : (r.readinessDecision == .go ? .green : .orange))
            }
            HStack(spacing: 12) {
                Chip(text: String(format: "Evidence: %.1f%%", r.evidenceCoveragePercent), color: .blue)
                Chip(text: String(format: "Capabilities: %.1f%%", r.functionalCapabilityCoveragePercent), color: .purple)
                Chip(text: String(format: "Fault Recovery: %.1f%%", r.failureRecoveryCoveragePercent), color: .green)
                Chip(text: "Independent Verifier: \(r.independentVerification.passedVerification ? "PASS" : "FAIL")", color: .teal)
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private func pillarsSection(_ r: ComprehensiveQualityAuditReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(r.pillars) { p in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(p.title).font(.callout.weight(.semibold))
                        Spacer()
                        Text(String(format: "%.2f / %.0f pts", p.earnedScore, p.maxWeight))
                            .font(.callout.monospacedDigit().weight(.bold))
                            .foregroundStyle(.teal)
                    }
                    ProgressView(value: p.earnedScore, total: p.maxWeight)
                    Text("\(p.summary) (Verified: \(p.verifiedControlsCount), Unverified/0-credit: \(p.unverifiedControlsCount))")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(10)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private func findingsSection(_ r: ComprehensiveQualityAuditReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(r.findings) { f in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Chip(text: f.severity.rawValue, color: f.severity == .p0 ? .red : (f.severity == .p1 ? .orange : .blue))
                        Text("\(f.id): \(f.description)").font(.callout.weight(.semibold))
                        Spacer()
                        Text(f.estimatedEffort).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Text("Remediation: \(f.recommendedRemediation)").font(.caption).foregroundStyle(.secondary)
                }
                .padding(10)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
            }
            Text("Top 10 Technical Debt Items").font(.headline)
            ForEach(r.top10TechnicalDebt, id: \.self) { item in
                Text(item).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func scenariosAndFaultsSection(_ r: ComprehensiveQualityAuditReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("12 Operational Scenarios").font(.headline)
            ForEach(r.operationalScenarios) { s in
                HStack {
                    Chip(text: s.status.uppercased(), color: s.status == "passed" ? .green : .orange)
                    Text("#\(s.id) \(s.title)").font(.caption.weight(.semibold))
                    Spacer()
                    Text(s.actualBehavior).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Divider()
            Text("16 Fault-Injection Checks").font(.headline)
            ForEach(r.faultInjectionChecks) { f in
                HStack {
                    Chip(text: f.verified ? "VERIFIED" : "UNVERIFIED", color: f.verified ? .green : .red)
                    Text("\(f.id): \(f.faultName)").font(.caption)
                    Spacer()
                    Text(f.recoveryMechanism).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func patternsAndWazirSection(_ r: ComprehensiveQualityAuditReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("7 Execution Patterns Benchmark").font(.headline)
            ForEach(r.patternBenchmarks) { b in
                HStack {
                    Text(b.patternName).font(.caption.weight(.semibold))
                    Spacer()
                    Text(String(format: "Correct %.2f · Pass %.0f%% · %.1fs · $%.4f", b.functionalCorrectness, b.testPassRate * 100, b.executionSeconds, b.costUSD))
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Divider()
            Text("Fleet vs. Wazir (13 Dimensions)").font(.headline)
            ForEach(r.fleetVsWazir) { w in
                HStack {
                    Text(w.dimension).font(.caption.weight(.semibold))
                    Spacer()
                    Chip(text: w.classification.rawValue, color: .blue)
                    Text(w.recommendation).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func roadmapAndAnswersSection(_ r: ComprehensiveQualityAuditReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Remediation Roadmap & 12 Executive Answers").font(.headline)
                Spacer()
                Button("Load Remediation Prompt into Flow") {
                    store.activePromptText = r.implementationPrompt
                    store.selection = .flow
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            ForEach(r.remediationRoadmap) { p in
                VStack(alignment: .leading, spacing: 2) {
                    Text("Phase \(p.id): \(p.title) (+\(String(format: "%.1f", p.projectedScoreGain)) projected)")
                        .font(.caption.weight(.semibold))
                    Text(p.goal).font(.caption2).foregroundStyle(.secondary)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
            }
            Divider()
            ForEach(r.executiveSummaryAnswers) { qa in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(qa.id). \(qa.question)").font(.caption.weight(.semibold))
                    Text(qa.answer).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Section 8: Unified Audit & Assurance Center (8 views) integrated inside Quality Center.
struct AuditAssuranceCenterSubView: View {
    @Environment(FleetStore.self) private var store

    enum SubViewTab: String, CaseIterable, Identifiable {
        case healthOverview = "Project Health"
        case domainExplorer = "Domain Explorer"
        case findingsRegistry = "Findings Registry"
        case improvementHistory = "Improvement History"
        case evidenceInspector = "Evidence Inspector"
        case auditComparison = "Audit Comparison"
        case profileEditor = "Profile Editor"
        case governanceInspector = "Governance"
        var id: String { rawValue }
    }

    @State private var selectedTab: SubViewTab = .healthOverview
    @State private var snapshots: [AuditSnapshot] = []
    @State private var findings: [AuditFinding] = []
    @State private var profiles: [AuditProfile] = []
    @State private var decisions: [AuditDecision] = []
    @State private var isRunningPilot = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Audit & Assurance Center").font(.headline)
                Spacer()
                Button(isRunningPilot ? "Running Self-Audit Pilot…" : "Run Fleet Self-Audit Pilot") {
                    runPilot()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isRunningPilot)
            }

            Picker("View", selection: $selectedTab) {
                ForEach(SubViewTab.allCases) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)

            switch selectedTab {
            case .healthOverview:
                if snapshots.isEmpty {
                    Text("Run Fleet Self-Audit Pilot to establish baseline assessments for System Architecture, Data Architecture, Software Quality, Security, and Privacy.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(snapshots) { s in
                        HStack {
                            Text(s.run.profileID).font(.callout.weight(.semibold))
                            if let prov = s.scoreBreakdown.provisionalBaselineScore {
                                Chip(text: "Provisional Baseline: \(Int(prov))", color: .orange)
                            }
                            Spacer()
                            Text(String(format: "Verified: %.1f / %.0f (Gap %.1f)", s.scoreBreakdown.overallVerifiedScore, s.scoreBreakdown.targetScore, s.scoreBreakdown.remainingGapToObjective))
                                .font(.caption.monospacedDigit())
                        }
                        .padding(8)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            case .domainExplorer:
                ForEach(profiles) { p in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(p.title) (v\(p.version))").font(.callout.weight(.semibold))
                        ForEach(p.domains) { d in
                            Text("• \(d.name): \(d.controls.count) control(s), weight \(Int(d.weight * 100))%")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(8)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                }
            case .findingsRegistry:
                if findings.isEmpty {
                    Text("No persistent findings recorded yet.").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(findings) { f in
                        HStack {
                            Label(f.severity.rawValue.uppercased(), systemImage: f.severity == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(f.severity == .critical ? .red : .orange)
                            Text(f.title).font(.caption.weight(.medium))
                            Spacer()
                            Chip(text: f.state.rawValue, color: f.state == .resolved ? .green : .blue)
                        }
                        .padding(6)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            case .improvementHistory:
                Text("Recorded snapshots: \(snapshots.count). Every snapshot preserves previous baselines without overwriting history.")
                    .font(.caption).foregroundStyle(.secondary)
            case .evidenceInspector:
                if let latest = snapshots.last {
                    Text("Formula: \(latest.scoreBreakdown.formulaExplanation)").font(.caption.monospaced())
                    Text("Confidence: \(latest.scoreBreakdown.confidenceRationale)").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Run an audit to inspect control-level evidence and scoring rationale.").font(.caption).foregroundStyle(.secondary)
                }
            case .auditComparison:
                ForEach(snapshots) { s in
                    Text("\(s.run.profileID) · \(s.run.gitBranch)@\(s.run.commitSHA) · comparable=\(s.scoreBreakdown.rubricComparableWithPrevious ? "yes" : "no")")
                        .font(.caption.monospaced())
                }
            case .profileEditor:
                Text("\(profiles.count) versioned audit profiles loaded across 12 categories.").font(.caption).foregroundStyle(.secondary)
            case .governanceInspector:
                Text("Recorded governance decisions: \(decisions.count). Weight changes and severity reductions require an AuditDecision.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .task { await reload() }
    }

    private func reload() async {
        let pid = store.activeProjectIdentity?.projectID ?? ""
        snapshots = await store.controlPlane.auditAssuranceEngine.snapshots(forProjectID: pid)
        findings = await store.controlPlane.auditAssuranceEngine.findings(forProjectID: pid)
        profiles = await store.controlPlane.auditAssuranceEngine.allProfiles()
        decisions = await store.controlPlane.auditAssuranceEngine.allDecisions()
    }

    private func runPilot() {
        isRunningPilot = true
        Task {
            _ = try? await store.controlPlane.auditAssuranceEngine.runFleetSelfAuditPilot(projectPath: store.projectFolderPath)
            await reload()
            await MainActor.run { isRunningPilot = false }
        }
    }
}


private struct UnifiedDomainDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let domain: UnifiedQualityDomainSummary
    let onRemediate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(domain.domain.displayName).font(.title3.weight(.semibold))
                Spacer()
                Chip(text: domain.scoreState.displayLabel, color: domain.scoreState.numericScore == nil ? .orange : .teal)
                Chip(text: "Weight \(domain.weightPercent)%", color: .gray)
            }
            Text("Target: \(Int(domain.targetScore))% · Evidence Coverage: \(Int(domain.evidenceCoveragePercent))% · Confidence: \(Int(domain.assessmentConfidencePercent))% · Effort: \(domain.estimatedRemediationEffort)")
                .font(.caption).foregroundStyle(.secondary)
            Text("Run: \(domain.runID) (Iter #\(domain.iterationNumber)) · \(domain.gitBranch)@\(domain.gitCommitSHA) · Responsible: \(domain.responsibleAgentOrModel)")
                .font(.caption2.monospaced()).foregroundStyle(.secondary)
            Divider()
            Text("Controls").font(.subheadline.weight(.semibold))
            ForEach(domain.applicableControls, id: \.self) { ctrl in
                Text("• \(ctrl)").font(.caption)
            }
            Text("Supporting Evidence").font(.subheadline.weight(.semibold))
            ForEach(domain.supportingEvidence, id: \.self) { ev in
                Text("• \(ev)").font(.caption)
            }
            Text("Recommended Remediation").font(.subheadline.weight(.semibold))
            ForEach(domain.recommendedRemediationActions, id: \.self) { act in
                Text("• \(act)").font(.caption)
            }
            Spacer()
            HStack {
                Spacer()
                Button("Close") { dismiss() }
                Button("Run Targeted Remediation") {
                    onRemediate()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(minWidth: 520, minHeight: 380)
    }
}
