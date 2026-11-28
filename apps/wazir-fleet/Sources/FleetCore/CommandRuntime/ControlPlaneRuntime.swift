import Foundation

public enum FleetSlashCommand: String, CaseIterable, Sendable, Codable {
    case goal, plan, execute, audit, evaluate, optimize, loop, workflow
    case learn, experiment, monitor
    case ontology, framework, resources, machines, models, allocate, rebalance
    case benchmark, topology, compare, replay, release, project, history
    case pause, resume, stop
}

public struct ControlPlaneResponse: Codable, Sendable, Equatable {
    public var command: String
    public var status: String
    public var summary: String
    public var data: [String: String]

    public init(command: String, status: String = "ok", summary: String, data: [String: String] = [:]) {
        self.command = command
        self.status = status
        self.summary = summary
        self.data = data
    }
}

/// Shared runtime APIs invoked by the macOS UI, FleetCLI, Wazir, and coding agents.
public actor ControlPlaneRuntime {
    public let storage: FleetStorage
    public let scheduler: ResourceAwareScheduler
    public let evaluationEngine = EvaluationEngine()
    public let loopEngine = OptimizationLoopEngine()
    public let ontologyEngine = OntologyEngine()
    public let policyRegistry = FrameworkPolicyRegistry()
    public let workflowRegistry = WorkflowRegistry()
    public let projectEngine = ProjectIntelligenceEngine()
    public let orchestrator = MetaOrchestrator()
    public let extensionManager = ExtensionManager()
    public let worktreeCoordinator = GitWorktreeCoordinator()
    public let machineRegistry = PhysicalMachineRegistry()
    public let modelRegistry = InstalledModelRegistry()
    public let allocator = AutonomousResourceAllocator()
    public let modelSwitcher = DynamicModelSwitcher()
    public let resilience = ResilienceAndMigrationEngine()
    public let repoIntrospector = RepositoryIntrospector()
    public let repoExecutor = RepoCodeExecutor()
    public let gitOperations: GitOperationsCoordinator
    public let missionManager: MissionManager
    public let modeRegistry = OperatingModeRegistry()
    public let patternRegistry = PatternRegistry()
    public let patternSelector = MetaPatternSelector()
    public let governanceEngine: GovernanceEngine
    public let capabilityRegistry: ModelCapabilityRegistry
    public let constrainedRouter: ConstrainedModelRouter
    public let l1Engine = WorkProductImprovementEngine()
    public let l2Engine = OrchestrationImprovementEngine()
    public let l3Registry: PersistentLearningRegistry
    public let learningMemory: BehavioralMemoryAndPromptStore
    public let replayEngine: HistoricalExecutionReplayEngine
    public let driftDetector = LearningDriftDetector()
    public let curriculumEngine = AutomaticCurriculumEngine()
    public let learningBenchmark = LearningExperimentBenchmarkEngine()
    public let qualityAuditEngine = ComprehensiveQualityAuditEngine()
    public let auditAssuranceEngine: GenericAuditAssuranceEngine
    public let unifiedQualityEngine: UnifiedQualityAssuranceEngine
    public let outcomeQualityEngine: OutcomeDrivenQualityEngine
    public let telemetryBuilder = MissionOperationalTelemetryBuilder()
    public let demoRunner: MetaOrchestrationDemoRunner
    public let escalationCoordinator = EscalationLadderCoordinator()
    public let policyLab = PolicyLaboratoryEngine()
    public let studioBehavioralMemory = BehavioralMemoryStore()
    public let concurrentCoordinator = ConcurrentMissionCoordinator()
    public let paretoOptimizer = MultiObjectiveParetoOptimizer()
    public nonisolated let qwenGateway: MetaOrchestrationGateway
    public nonisolated let qwenBenchmarkProgramme = QwenBenchmarkProgramme()
    public nonisolated let adaptiveCritiqueEngine = BoundedCritiqueCorrectionEngine()
    public nonisolated let featureMaturityRegistry = FeatureMaturityRegistry()
    public nonisolated let productMaturityEngine = ProductMaturityEngine()
    public nonisolated let operationsCoordinator = UnifiedOperationsCoordinator()
    public let behavioralLearningStore: UserBehavioralLearningStore
    public let persistentLearningEngine: PersistentLearningAndGlobalIntelligenceEngine
    public let startupCrashEngine: StartupAndCrashResilienceEngine
    public nonisolated let projectContextCoordinator: ProjectContextCoordinator
    public private(set) var lastTailscaleWakeSnapshot: TailscaleWakeAuthSnapshot?

    public init(storage: FleetStorage = FleetStorage.inMemoryOrFallback()) {
        self.storage = storage
        self.qwenGateway = MetaOrchestrationGateway(storage: storage)
        self.scheduler = ResourceAwareScheduler()
        self.behavioralLearningStore = UserBehavioralLearningStore(storage: storage)
        self.persistentLearningEngine = PersistentLearningAndGlobalIntelligenceEngine(storage: storage)
        self.startupCrashEngine = StartupAndCrashResilienceEngine(storage: storage)
        self.projectContextCoordinator = ProjectContextCoordinator(storage: storage)
        self.gitOperations = GitOperationsCoordinator(storage: storage)
        self.missionManager = MissionManager(storage: storage)
        self.governanceEngine = GovernanceEngine(storage: storage)
        self.capabilityRegistry = ModelCapabilityRegistry(storage: storage)
        self.constrainedRouter = ConstrainedModelRouter(storage: storage)
        self.l3Registry = PersistentLearningRegistry(storage: storage)
        self.auditAssuranceEngine = GenericAuditAssuranceEngine(storage: storage)
        self.unifiedQualityEngine = UnifiedQualityAssuranceEngine(storage: storage)
        self.outcomeQualityEngine = OutcomeDrivenQualityEngine(storage: storage)
        self.learningMemory = BehavioralMemoryAndPromptStore(storage: storage)
        self.replayEngine = HistoricalExecutionReplayEngine(storage: storage)
        self.demoRunner = MetaOrchestrationDemoRunner(
            missionManager: self.missionManager,
            modeRegistry: self.modeRegistry,
            patternRegistry: self.patternRegistry,
            patternSelector: self.patternSelector,
            governance: self.governanceEngine,
            l1Engine: self.l1Engine,
            l3Registry: self.l3Registry,
            capabilityRegistry: self.capabilityRegistry,
            router: self.constrainedRouter
        )
    }

    public func recordTailscaleWakeSnapshot(_ snapshot: TailscaleWakeAuthSnapshot) async {
        lastTailscaleWakeSnapshot = snapshot
        for rec in snapshot.deviceRecords {
            if let peer = rec.matchedPeer, peer.online, rec.isAuthenticatedForExecution {
                await machineRegistry.setState(.available, for: rec.hostID)
                await machineRegistry.recordHeartbeat(for: rec.hostID, at: snapshot.verifiedAt)
            } else if !rec.isAuthenticatedForExecution {
                await machineRegistry.setState(.unreachable, for: rec.hostID)
            }
        }
        try? storage.save(snapshot, namespace: "tailscale_wake_auth", id: "latest")
    }

    public func ensureTailscaleAuthenticatedOnWake(
        config: FleetConfig = DefaultFleet.config,
        trigger: String = "wake"
    ) async -> TailscaleWakeAuthSnapshot {
        let result = await TailscaleWakeAuthenticationEngine.verifyAndEnsureAuthenticatedOnWake(
            config: config,
            trigger: trigger,
            attemptAutoReconnect: true
        )
        await recordTailscaleWakeSnapshot(result.snapshot)
        return result.snapshot
    }

    public func handleSlashCommand(_ raw: String) async -> ControlPlaneResponse {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: " ", maxSplits: 1).map(String.init)
        let head = (parts.first ?? "").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let arg = parts.count > 1 ? parts[1] : ""

        if head == "git" {
            return await handleGitSubcommand(arg)
        }
        if head == "tailscale" {
            let snap = await ensureTailscaleAuthenticatedOnWake(config: DefaultFleet.config, trigger: "slash_command")
            return ControlPlaneResponse(
                command: "/tailscale",
                status: snap.allExecutionDevicesAuthenticated ? "ok" : "error",
                summary: snap.summary,
                data: [
                    "backendState": snap.backendState.rawValue,
                    "tailnetName": snap.tailnetName ?? "unknown",
                    "authenticatedCount": "\(snap.deviceRecords.filter(\.isAuthenticatedForExecution).count)",
                    "totalTailscaleDevices": "\(snap.deviceRecords.count)",
                    "unauthenticated": snap.unauthenticatedHostIDs.joined(separator: ",")
                ]
            )
        }

        guard let cmd = FleetSlashCommand(rawValue: head) else {
            return ControlPlaneResponse(command: head, status: "error", summary: "Unknown slash command '/\(head)'")
        }

        switch cmd {
        case .project:
            return ControlPlaneResponse(command: "/project", summary: "Fleet Core Control Plane active (domain-agnostic)")
        case .ontology:
            let count = await ontologyEngine.allEntities().count
            return ControlPlaneResponse(command: "/ontology", summary: "Ontology registry: \(count) entities", data: ["entities": "\(count)"])
        case .framework:
            let count = await policyRegistry.allRules().count
            return ControlPlaneResponse(command: "/framework", summary: "Policy registry: \(count) rules", data: ["rules": "\(count)"])
        case .workflow:
            let count = await workflowRegistry.all().count
            return ControlPlaneResponse(command: "/workflow", summary: "Workflow registry: \(count) workflows", data: ["workflows": "\(count)"])
        case .resources:
            let snap = await scheduler.statusSnapshot()
            return ControlPlaneResponse(command: "/resources", summary: "Active: \(snap.active), Queued: \(snap.queued), Tokens: \(snap.totalTokens)")
        case .history:
            let decisions = await orchestrator.decisionJournal().count
            return ControlPlaneResponse(command: "/history", summary: "Recorded decisions: \(decisions)")
        case .machines:
            let count = await machineRegistry.allMachines().count
            return ControlPlaneResponse(command: "/machines", summary: "Registered physical machines: \(count)", data: ["machines": "\(count)"])
        case .models:
            return ControlPlaneResponse(command: "/models", summary: "Machine-scoped model registry active")
        case .audit:
            let targetPath = arg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? FileManager.default.currentDirectoryPath
                : arg.trimmingCharacters(in: .whitespacesAndNewlines)
            let rep = await qualityAuditEngine.runComprehensiveAudit(projectPath: targetPath)
            return ControlPlaneResponse(
                command: "/audit",
                status: rep.readinessDecision == .noGo ? "error" : "ok",
                summary: String(format: "Quality Audit [%@]: %.1f/100 (%@) — Decision: %@ · Evidence %.1f%%",
                                rep.id, rep.verifiedQualityScore, rep.qualityBand.rawValue,
                                rep.readinessDecision.rawValue, rep.evidenceCoveragePercent),
                data: [
                    "auditID": rep.id,
                    "verifiedScore": String(format: "%.1f", rep.verifiedQualityScore),
                    "qualityBand": rep.qualityBand.rawValue,
                    "readinessDecision": rep.readinessDecision.rawValue,
                    "evidenceCoveragePercent": String(format: "%.1f", rep.evidenceCoveragePercent),
                    "htmlDashboardPath": rep.htmlDashboardPath,
                    "reportDirectoryPath": rep.reportDirectoryPath,
                ]
            )
        case .learn, .experiment:
            if arg.lowercased().contains("benchmark") || arg.lowercased().contains("audit") {
                do {
                    let result = try await learningBenchmark.runFullValidationProtocol()
                    let reportDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                        .appendingPathComponent("reports/learning-system/latest", isDirectory: true)
                    try? FileManager.default.createDirectory(at: reportDir, withIntermediateDirectories: true)
                    let enc = JSONEncoder()
                    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                    enc.dateEncodingStrategy = .iso8601
                    if let mData = try? enc.encode(result.manifest) {
                        try? mData.write(to: reportDir.appendingPathComponent("capability-manifest.json"), options: .atomic)
                    }
                    if let rData = try? enc.encode(result.report) {
                        try? rData.write(to: reportDir.appendingPathComponent("benchmark-report.json"), options: .atomic)
                    }
                    let passed = result.report.acceptanceGateResults.values.filter { $0 }.count
                    let total = result.report.acceptanceGateResults.count
                    return ControlPlaneResponse(
                        command: "/\(cmd.rawValue)",
                        status: result.report.allAcceptanceGatesPassed ? "ok" : "error",
                        summary: "Learning validation: ArmA=\(String(format: "%.3f", result.report.armA.meanCorrectnessScore)), ArmB=\(String(format: "%.3f", result.report.armB.meanCorrectnessScore)), ArmC=\(String(format: "%.3f", result.report.armC.meanCorrectnessScore)), Gates=\(passed)/\(total)",
                        data: [
                            "armACorrectness": String(format: "%.3f", result.report.armA.meanCorrectnessScore),
                            "armBCorrectness": String(format: "%.3f", result.report.armB.meanCorrectnessScore),
                            "armCCorrectness": String(format: "%.3f", result.report.armC.meanCorrectnessScore),
                            "gatesPassed": "\(passed)/\(total)",
                            "persistedAcrossRestart": "\(result.report.persistedAcrossRestartVerified)",
                            "manifestPath": reportDir.appendingPathComponent("capability-manifest.json").path,
                            "reportPath": reportDir.appendingPathComponent("benchmark-report.json").path,
                        ]
                    )
                } catch {
                    return ControlPlaneResponse(command: "/\(cmd.rawValue)", status: "error", summary: "Learning benchmark failed: \(error.localizedDescription)")
                }
            }
            let lessons = await learningMemory.allLessons().count
            let obs = await capabilityRegistry.allObservations().count
            return ControlPlaneResponse(
                command: "/\(cmd.rawValue)",
                summary: "Learning system active: \(lessons) behavioral lesson(s), \(obs) capability observation(s)",
                data: ["lessons": "\(lessons)", "observations": "\(obs)"]
            )
        case .replay:
            let traces = await replayEngine.allTraces().count
            let replays = await replayEngine.allReplayReports().count
            return ControlPlaneResponse(
                command: "/replay",
                summary: "Historical execution replay engine active: \(traces) trace(s), \(replays) replay report(s)",
                data: ["traces": "\(traces)", "replayReports": "\(replays)"]
            )
        case .monitor:
            let q = await quantifyMonitorCommand(arg: arg)
            return ControlPlaneResponse(
                command: "/monitor",
                summary: "Running task progress: \(q.formatted) (\(q.percentComplete)% complete, \(q.timeDelayLabel) potential time delay)",
                data: [
                    "quantified": q.formatted,
                    "percentComplete": "\(q.percentComplete)",
                    "remainingMinutes": "\(q.remainingMinutes)",
                    "remainingSeconds": "\(Int(q.remainingSeconds.rounded()))",
                    "confidence": q.confidence.rawValue,
                ]
            )
        case .benchmark:
            let report = qwenBenchmarkProgramme.runProgramme(gateway: qwenGateway)
            let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("reports/orchestration", isDirectory: true)
            let exported = (try? qwenBenchmarkProgramme.exportArtifacts(report: report, toDirectory: outDir)) ?? []
            let configE = report.configurationSummaries.last
            return ControlPlaneResponse(
                command: "/benchmark",
                summary: "Qwen Meta-Orchestration Benchmark (A–E): Config E success=\(String(format: "%.0f%%", (configE?.taskSuccessRate ?? 0) * 100)), cost=$\(String(format: "%.2f", configE?.estimatedCostUSD ?? 0)), local=\(String(format: "%.0f%%", (configE?.localExecutionRatio ?? 0) * 100)) · Exported \(exported.count) artifacts",
                data: [
                    "workloads": "\(report.workloads.count)",
                    "configurations": "\(report.configurationSummaries.count)",
                    "configESuccessRate": String(format: "%.2f", configE?.taskSuccessRate ?? 0),
                    "configECostUSD": String(format: "%.2f", configE?.estimatedCostUSD ?? 0),
                    "configELocalRatio": String(format: "%.2f", configE?.localExecutionRatio ?? 0),
                    "reportDirectory": outDir.path,
                    "exportedCount": "\(exported.count)",
                ]
            )
        case .optimize:
            let verifiedIDs = Array(qwenGateway.metaHarnessEngine.verifiedExecutions.keys).sorted()
            let proposal = qwenGateway.metaHarnessEngine.runOptimizationCycle(
                governanceLevel: qwenGateway.activeGovernanceLevel,
                humanApproved: qwenGateway.activeGovernanceLevel == .humanApprovedPromotion,
                evidenceTraceIDs: verifiedIDs
            )
            let current = qwenGateway.metaHarnessEngine.currentPolicyVersion
            return ControlPlaneResponse(
                command: "/optimize",
                summary: "Meta-Harness cycle: v\(current.versionNumber) quality=\(String(format: "%.2f", current.qualityScore)), promoted=\(proposal.promoted) (\(qwenGateway.activeGovernanceLevel.rawValue))",
                data: [
                    "policyVersion": "v\(current.versionNumber)",
                    "qualityScore": String(format: "%.2f", current.qualityScore),
                    "promoted": "\(proposal.promoted)",
                    "governanceLevel": qwenGateway.activeGovernanceLevel.rawValue,
                ]
            )
        default:
            return ControlPlaneResponse(command: "/\(cmd.rawValue)", summary: "Dispatched /\(cmd.rawValue)\(arg.isEmpty ? "" : " (\(arg))")")
        }
    }

    private func handleGitSubcommand(_ arg: String) async -> ControlPlaneResponse {
        let sub = arg.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch sub {
        case "benchmark":
            let report = await gitOperations.runAllAcceptanceScenarios()
            return ControlPlaneResponse(
                command: "/git benchmark",
                status: report.failedCount == 0 ? "ok" : "error",
                summary: "Git Operations acceptance benchmark: \(report.passedCount)/\(report.totalScenarios) passed",
                data: [
                    "passed": "\(report.passedCount)",
                    "total": "\(report.totalScenarios)",
                    "reportHTML": report.reportHTMLPath,
                    "improvement": report.improvementLoopSummary,
                ]
            )
        default:
            let cwd = FileManager.default.currentDirectoryPath
            let root = URL(fileURLWithPath: cwd).deletingLastPathComponent().path
            let disc = await gitOperations.discovery.discoverWorkspace(rootPath: root, extraRepoPaths: [cwd])
            return ControlPlaneResponse(
                command: "/git status",
                summary: "Git Operations active: \(disc.repositories.count) repos, \(disc.branches.count) branches, \(disc.worktrees.count) worktrees, \(disc.subtrees.count) subtrees",
                data: [
                    "repositories": "\(disc.repositories.count)",
                    "branches": "\(disc.branches.count)",
                    "worktrees": "\(disc.worktrees.count)",
                    "subtrees": "\(disc.subtrees.count)",
                ]
            )
        }
    }

    private func quantifyMonitorCommand(arg: String) async -> TaskProgressQuantification {
        let trimmed = arg.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            if let parsed = TaskProgressQuantification.parse(trimmed) {
                return parsed
            }
            let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
            var progress: Double?
            var elapsed: Double = 0
            var expected: Double?
            var remaining: Double?
            for token in tokens {
                let parts = token.split(separator: "=", maxSplits: 1).map(String.init)
                if parts.count == 2, let val = Double(parts[1]) {
                    switch parts[0].lowercased() {
                    case "progress", "p": progress = val > 1.0 ? val / 100.0 : val
                    case "elapsed", "e": elapsed = val
                    case "expected", "total": expected = val
                    case "remaining", "rem", "delay": remaining = val
                    default: break
                    }
                }
            }
            if let rem = remaining, let p = progress {
                return TaskProgressQuantification(fractionComplete: p, elapsedSeconds: elapsed, remainingSeconds: rem, confidence: .measured)
            }
            if progress != nil || elapsed > 0 || expected != nil {
                return RunningFunctionProgressQuantifier.quantify(
                    functionName: "cli-monitor",
                    explicitProgress: progress,
                    elapsedSeconds: elapsed,
                    expectedDurationSeconds: expected
                )
            }
            if tokens.count == 2, let pct = Double(tokens[0]), let remSec = Double(tokens[1]) {
                let frac = pct > 1.0 ? pct / 100.0 : pct
                return TaskProgressQuantification(fractionComplete: frac, elapsedSeconds: 0, remainingSeconds: remSec, confidence: .measured)
            }
        }

        let missions = await missionManager.allMissions()
        if let active = missions.last(where: { $0.lifecycleState == .running || $0.lifecycleState == .planning || $0.lifecycleState == .evaluating || $0.lifecycleState == .improving }) {
            let doneCount = active.completedTaskIDs.count
            let totalCount = max(1, doneCount + 1)
            let elapsed = max(1.0, Date().timeIntervalSince(active.createdAt))
            return RunningFunctionProgressQuantifier.quantifyUnits(
                functionName: active.configuration.name,
                completedUnits: Double(doneCount),
                totalUnits: Double(totalCount),
                elapsedSeconds: elapsed,
                unitName: "tasks"
            )
        }

        let snap = await scheduler.statusSnapshot()
        let total = max(1, snap.active + snap.queued)
        return RunningFunctionProgressQuantifier.quantify(
            functionName: "scheduler",
            explicitProgress: snap.active > 0 ? Double(snap.active) / Double(total) : 0.0,
            elapsedSeconds: 0,
            expectedDurationSeconds: Double(total) * 60.0,
            isPending: snap.active == 0 && snap.queued == 0
        )
    }
}
