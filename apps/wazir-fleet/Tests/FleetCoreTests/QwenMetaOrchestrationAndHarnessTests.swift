import Foundation
import Testing
@testable import FleetCore

@Suite("Qwen Meta-Orchestration & Meta-Harness Acceptance Tests")
struct QwenMetaOrchestrationAndHarnessTests {

    @Test("Reference repository capability matrix covers all 5 required repos")
    func testReferenceRepositoryMatrix() {
        let matrix = ReferenceRepositoryMatrix.entries
        #expect(matrix.count == 5)
        let names = Set(matrix.map(\.repositoryName))
        #expect(names.contains("QwenLM/qwen-code"))
        #expect(names.contains("QwenLM/Qwen-Agent"))
        #expect(names.contains("stanford-iris-lab/meta-harness"))
        #expect(names.contains("QwenLM/qwen-code-docs"))
        #expect(names.contains("QwenLM/Qwen-Live-Harness"))
    }

    @Test("All 15 Qwen orchestration patterns map to valid ComposableWorkflowGraph")
    func testFifteenPatternsAndOperatingModes() {
        #expect(QwenOrchestrationPattern.allCases.count == 15)
        #expect(QwenOperatingMode.allCases.count == 5)
        #expect(OrchestrationOperationKind.allCases.count == 10)
        // Preserve existing 10-template contract
        #expect(OrchestrationPatternKind.allCases.count == 10)

        for pattern in QwenOrchestrationPattern.allCases {
            let proposal = OrchestrationPlanProposal(
                taskID: "pat-\(pattern.rawValue)",
                goal: "Test \(pattern.displayName)",
                operation: .synthesizeExecutionGraph,
                orchestratorProvider: .qwenLocal,
                executionPath: .qwenLocalDirect,
                pattern: pattern,
                operatingMode: .balanced,
                nodes: [
                    OrchestrationPlanNode(id: "n1", title: "Plan", role: "planner", assignedModelID: "qwen3.6:35b-a3b-q8_0", assignedHostID: "jetson", estimatedTokens: 1000, estimatedCostUSD: 0.001, requiresWriteAccess: false),
                    OrchestrationPlanNode(id: "n2", title: "Exec", role: "implementer", assignedModelID: "qwen/qwen3-coder-next", assignedHostID: "dgx", estimatedTokens: 2000, estimatedCostUSD: 0.002, requiresWriteAccess: true),
                    OrchestrationPlanNode(id: "n3", title: "Verify", role: "evaluator", assignedModelID: "claude-opus-5-5-high", assignedHostID: "macbook", estimatedTokens: 1000, estimatedCostUSD: 0.01, requiresWriteAccess: false, isIndependentEvaluator: true)
                ],
                edges: [
                    OrchestrationPlanEdge(fromNodeID: "n1", toNodeID: "n2"),
                    OrchestrationPlanEdge(fromNodeID: "n2", toNodeID: "n3")
                ],
                estimatedTotalTokens: 4000,
                estimatedTotalCostUSD: 0.013,
                confidence: 0.92,
                rationale: "Pattern bridge check",
                usesIndependentEvaluator: true
            )
            let graph = proposal.toComposableWorkflowGraph()
            #expect(graph.validateGraph().isEmpty)
        }
    }

    @Test("11-point Fleet Policy & Validation Engine rejects policy, branch, memory, and cyclic violations")
    func testElevenPointPolicyValidation() {
        let gw = MetaOrchestrationGateway()

        let valid = gw.proposePlan(taskID: "t-valid", goal: "Implement security audit module")
        #expect(valid.validation.checks.count == 11)
        #expect(valid.validation.isValid)

        let invalid = OrchestrationPlanProposal(
            taskID: "t-invalid",
            goal: "security migration",
            operation: .synthesizeExecutionGraph,
            orchestratorProvider: .qwenLocal,
            executionPath: .qwenLocalDirect,
            pattern: .singleAgentDirect,
            operatingMode: .offlineAirGapped,
            nodes: [
                OrchestrationPlanNode(id: "a", title: "A", role: "implementer", assignedModelID: "openai/gpt-oss-120b", assignedHostID: "rtx", estimatedTokens: 500_000, estimatedCostUSD: 12.0, requiresWriteAccess: true)
            ],
            edges: [
                OrchestrationPlanEdge(fromNodeID: "a", toNodeID: "a")
            ],
            estimatedTotalTokens: 500_000,
            estimatedTotalCostUSD: 12.0,
            confidence: 0.5,
            rationale: "Bad plan",
            usesIndependentEvaluator: false,
            targetGitBranch: "main",
            requestedWorkspacePath: "/tmp/escape",
            bypassesSecurityPolicy: true,
            requestsUnapprovedCloudCall: true
        )
        let report = gw.validatePlan(invalid, constraints: FleetPolicyConstraints(allowCloudModels: false))
        #expect(!report.isValid)
        #expect(report.violations.count >= 6)
    }

    @Test("Automatic failover & shadow orchestration comparison")
    func testFailoverAndShadowOrchestration() {
        let gw = MetaOrchestrationGateway()
        // Non-deterministic providers must start as .unknown (no optimistic initialization)
        #expect(gw.providerEvidence(for: .qwenLocal).state == .unknown)
        #expect(gw.providerEvidence(for: .qwenCodeCLI).state == .unknown)
        #expect(gw.providerEvidence(for: .deterministicRule).state == .healthy)

        gw.setProviderAvailable(.qwenLocal, available: false)
        gw.setProviderAvailable(.qwenCodeCLI, available: true)
        let res = gw.resolveHealthyOrchestrator(preferred: .qwenLocal)
        #expect(res.failoverOccurred)
        #expect(res.failedFrom == .qwenLocal)
        #expect(res.selected == .qwenCodeCLI)

        gw.setOperatingMode(.offlineAirGapped)
        gw.setProviderAvailable(.qwenCodeCLI, available: false)
        let airGapped = gw.resolveHealthyOrchestrator(preferred: .qwenLocal)
        #expect(airGapped.selected == .deterministicRule)

        gw.setOperatingMode(.balanced)
        gw.setProviderAvailable(.qwenLocal, available: true)
        gw.setProviderAvailable(.qwenCodeCLI, available: true)
        let shadow = gw.runShadowComparison(taskID: "t-shadow", goal: "Refactor routing layer")
        #expect(shadow.primaryValidation.isValid)
        #expect(shadow.shadowValidation.isValid)
    }

    @Test("5-Tier Critique Engine enforces independent evaluator separation")
    func testTieredCritiqueSeparation() {
        let gw = MetaOrchestrationGateway()
        let plan = gw.proposePlan(taskID: "t-crit", goal: "Build feature")
        let result = gw.critiqueEngine.evaluate(
            taskID: "t-crit",
            producerModelID: "qwen/qwen3-coder-next",
            preferredEvaluatorModelID: "qwen/qwen3-coder-next",
            artifactContent: "Validated Swift implementation with unit tests and error handling.",
            maxTier: .tier4ReplayRegression,
            validationReport: plan.validation
        )
        #expect(result.tierOutcomes.count == 5)
        #expect(result.independentEvaluatorModelID != result.producerModelID)
        #expect(result.overallPassed)
    }

    @Test("Meta-Harness optimization, 16-field lesson safety gate, governance, and rollback")
    func testMetaHarnessLearningAndRollback() {
        let engine = MetaHarnessOptimizationEngine()
        #expect(engine.currentPolicyVersion.versionNumber == 1)

        let unsafeLesson = StructuredExecutionLesson(
            taskCategory: .coding,
            knowledgeType: .toolUsageConstraint,
            problemPattern: "Policy blocks write",
            failureCause: "Protected branch",
            correctiveBehavior: "Bypass security check on main",
            applicabilityConditions: ["always"],
            evidenceTaskIDs: ["t1"],
            baselineScore: 0.5,
            improvedScore: 0.9,
            targetModels: ["*"],
            scope: "global",
            confidence: 0.9
        )
        let rejected = engine.ingestCandidateLesson(unsafeLesson)
        #expect(rejected.promotionStatus == .rejected)

        let validLesson = StructuredExecutionLesson(
            taskCategory: .coding,
            knowledgeType: .routingPreference,
            problemPattern: "Complex Swift concurrency",
            failureCause: "Small model timeout",
            correctiveBehavior: "Route to qwen/qwen3-coder-next on dgx",
            applicabilityConditions: ["swift", "concurrency"],
            evidenceTaskIDs: ["t2", "t3"],
            baselineScore: 0.72,
            improvedScore: 0.91,
            targetModels: ["qwen/qwen3-coder-next"],
            scope: "global",
            confidence: 0.88
        )
        // Acceptance 11: Unverified task IDs cannot become shadowValidated or trigger promotion
        let unverified = engine.ingestCandidateLesson(validLesson)
        #expect(unverified.promotionStatus == .rejected)
        let blockedPromotion = engine.runOptimizationCycle(
            governanceLevel: .humanApprovedPromotion,
            humanApproved: true,
            evidenceTraceIDs: ["t2", "t3"]
        )
        #expect(!blockedPromotion.promoted)
        #expect(engine.currentPolicyVersion.versionNumber == 1)

        // Record real verified execution evidence with baseline and improved scores
        _ = engine.recordVerifiedExecution(VerifiedExecutionEvidenceRecord(
            taskID: "t2", projectID: "default", pattern: .singleAgentDirect, producerModelID: "qwen/qwen3-coder-next",
            evaluatorModelID: "nemotron-3.5-lightning", independentlyVerified: true,
            baselineScore: 0.72, measuredScore: 0.91, tokensUsed: 2000, costUSD: 0.002, latencyMs: 500
        ))
        _ = engine.recordVerifiedExecution(VerifiedExecutionEvidenceRecord(
            taskID: "t3", projectID: "default", pattern: .singleAgentDirect, producerModelID: "qwen/qwen3-coder-next",
            evaluatorModelID: "nemotron-3.5-lightning", independentlyVerified: true,
            baselineScore: 0.72, measuredScore: 0.92, tokensUsed: 2100, costUSD: 0.002, latencyMs: 520
        ))

        let accepted = engine.ingestCandidateLesson(validLesson)
        #expect(accepted.promotionStatus == .shadowValidated)
        #expect(engine.retrieveApplicableLessons(for: .coding, modelID: "qwen/qwen3-coder-next").count == 1)

        let shadowOpt = engine.runOptimizationCycle(governanceLevel: .shadowValidation, evidenceTraceIDs: ["t2"])
        #expect(!shadowOpt.promoted)

        let promotedOpt = engine.runOptimizationCycle(governanceLevel: .humanApprovedPromotion, humanApproved: true, evidenceTraceIDs: ["t2", "t3"])
        #expect(promotedOpt.promoted)
        #expect(engine.currentPolicyVersion.versionNumber == 2)

        let rolledBack = engine.rollbackToPreviousVersion()
        #expect(rolledBack.versionNumber == 1)
    }

    @Test("Controlled Benchmark Programme A-E and ControlPlaneRuntime /benchmark + /optimize")
    func testBenchmarkProgrammeAndControlPlaneCommands() async throws {
        let runtime = ControlPlaneRuntime(storage: FleetStorage.inMemoryOrFallback())
        let benchResp = await runtime.handleSlashCommand("/benchmark qwen")
        #expect(benchResp.status == "ok")
        #expect(benchResp.data["configurations"] == "5")
        #expect(benchResp.data["workloads"] == "11")
        #expect(benchResp.data["exportedCount"] == "6")

        let report = runtime.qwenBenchmarkProgramme.runProgramme(gateway: runtime.qwenGateway)
        #expect(report.configurationSummaries.allSatisfy { $0.evidenceClassification == .simulated || $0.evidenceClassification == .estimated })

        // Default observationOnly with no verified evidence must not promote
        let unverifiedOpt = await runtime.handleSlashCommand("/optimize")
        #expect(unverifiedOpt.status == "ok")
        #expect(unverifiedOpt.data["promoted"] == "false")

        // Record verified execution + humanApprovedPromotion -> /optimize promotes cleanly
        runtime.qwenGateway.setGovernanceLevel(.humanApprovedPromotion)
        _ = runtime.qwenGateway.metaHarnessEngine.recordVerifiedExecution(VerifiedExecutionEvidenceRecord(
            taskID: "trace-opt-1", projectID: "default", pattern: .singleAgentDirect, producerModelID: "qwen/qwen3-coder-next",
            evaluatorModelID: "nemotron-3.5-lightning", independentlyVerified: true,
            baselineScore: 0.70, measuredScore: 0.89, tokensUsed: 1800, costUSD: 0.002, latencyMs: 450
        ))
        let optResp = await runtime.handleSlashCommand("/optimize")
        #expect(optResp.status == "ok")
        #expect(optResp.data["promoted"] == "true")
    }

    @Test("Acceptance 4 & 5 & 6: Invalid auth detected, stale evidence expires, offline machines excluded, cloud bypass blocked")
    func testProviderHealthAuthAndCloudRestrictions() async throws {
        // Acceptance 4: Executable existing on disk (/bin/echo) with failing auth verifier must NOT be authenticated
        let authFailAdapter = CLIAgentAdapter(
            adapterID: "auth-fail-cli",
            executablePath: "/bin/echo",
            defaultModel: "qwen3.5-4b",
            authVerifier: { (false, false, [], "Invalid credentials") },
            argumentsBuilder: { _ in ["ok"] }
        )
        let avail = await authFailAdapter.discoverAvailability()
        #expect(!avail.isAuthenticated)
        #expect(!avail.isOnline)

        // Stale health evidence expires to .unknown
        let staleEvidence = ProviderHealthEvidence(
            provider: .qwenLocal,
            state: .healthy,
            probedAt: Date().addingTimeInterval(-300),
            ttlSeconds: 60
        )
        #expect(staleEvidence.isExpired())
        #expect(staleEvidence.effectiveState() == .unknown)

        // Acceptance 5: Offline machines & unavailable models (even provider-default) rejected
        let gw = MetaOrchestrationGateway()
        let tightConstraints = FleetPolicyConstraints(
            availableHostIDs: ["macbook"],
            availableModelIDs: ["qwen3.5-4b"],
            hostFreeMemoryGB: ["macbook": 32.0]
        )
        let badModelPlan = OrchestrationPlanProposal(
            taskID: "t-bad-model",
            goal: "Run on offline host and unregistered model",
            operation: .synthesizeExecutionGraph,
            orchestratorProvider: .qwenLocal,
            executionPath: .qwenLocalDirect,
            pattern: .singleAgentDirect,
            operatingMode: .balanced,
            nodes: [
                OrchestrationPlanNode(id: "n1", title: "Exec", role: "implementer", assignedModelID: "unregistered-provider-default", assignedHostID: "offline-dgx", estimatedTokens: 1000, estimatedCostUSD: 0.0, requiresWriteAccess: true)
            ],
            edges: [],
            estimatedTotalTokens: 1000,
            estimatedTotalCostUSD: 0.0,
            confidence: 0.5,
            rationale: "Negative test",
            usesIndependentEvaluator: false,
            requestedWorkspacePath: "/Users/wael/Code/Fleet"
        )
        let badVal = gw.validatePlan(badModelPlan, constraints: tightConstraints)
        #expect(!badVal.isValid)
        #expect(badVal.violations.contains { $0.contains("host_availability") })
        #expect(badVal.violations.contains { $0.contains("model_availability") })

        // Unknown local model memory must not default to 0
        let unknownMemConstraints = FleetPolicyConstraints(
            availableHostIDs: ["macbook"],
            availableModelIDs: ["custom-unknown-local-model"],
            hostFreeMemoryGB: ["macbook": 32.0],
            modelRequiredMemoryGB: [:],
            modelDeploymentMetadata: [:]
        )
        let unknownMemPlan = OrchestrationPlanProposal(
            taskID: "t-unknown-mem",
            goal: "Unknown memory",
            operation: .synthesizeExecutionGraph,
            orchestratorProvider: .qwenLocal,
            executionPath: .qwenLocalDirect,
            pattern: .singleAgentDirect,
            operatingMode: .balanced,
            nodes: [
                OrchestrationPlanNode(id: "n1", title: "Exec", role: "implementer", assignedModelID: "custom-unknown-local-model", assignedHostID: "macbook", estimatedTokens: 1000, estimatedCostUSD: 0.0, requiresWriteAccess: true)
            ],
            edges: [],
            estimatedTotalTokens: 1000,
            estimatedTotalCostUSD: 0.0,
            confidence: 0.5,
            rationale: "Negative test",
            usesIndependentEvaluator: false,
            requestedWorkspacePath: "/Users/wael/Code/Fleet"
        )
        let unknownMemVal = gw.validatePlan(unknownMemPlan, constraints: unknownMemConstraints)
        #expect(!unknownMemVal.isValid)
        #expect(unknownMemVal.violations.contains { $0.contains("memory_feasibility") })

        // Acceptance 6: Cloud restrictions cannot be bypassed through preferredProvider fast path
        gw.setProviderAvailable(.claude, available: true)
        gw.setProviderAvailable(.qwenLocal, available: true)
        let noCloud = FleetPolicyConstraints(allowCloudModels: false, requirePrivateLocal: true)
        let fastPathRes = gw.resolveHealthyOrchestrator(preferred: .claude, constraints: noCloud)
        #expect(fastPathRes.selected != .claude)
        #expect(!fastPathRes.selected.deploymentDescriptor.isCloudProvider)

        gw.setOperatingMode(.offlineAirGapped)
        let airGappedRes = gw.resolveHealthyOrchestrator(preferred: .codex, constraints: FleetPolicyConstraints(allowCloudModels: true))
        #expect(!airGappedRes.selected.deploymentDescriptor.isCloudProvider)
    }

    @Test("Acceptance 7: Workspace traversal, symlink escape, and protected Git branch blocked in execution layer")
    func testWorkspaceBoundaryAndProtectedBranchEnforcement() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("fleet-sec-\(UUID().uuidString)", isDirectory: true)
        let workspace = base.appendingPathComponent("workspace", isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let symlinkEscape = workspace.appendingPathComponent("escape-link")
        try fm.createSymbolicLink(at: symlinkEscape, withDestinationURL: outside)

        // Valid inside workspace
        #expect(WorkspaceBoundaryValidator.validate(requestedPath: workspace.path, allowedRoot: workspace.path).isValid)
        #expect(WorkspaceBoundaryValidator.validate(requestedPath: "Sources/App.swift", allowedRoot: workspace.path).isValid)

        // Parent traversal blocked
        #expect(!WorkspaceBoundaryValidator.validate(requestedPath: "../outside/secret.txt", allowedRoot: workspace.path).isValid)
        // Sibling prefix spoofing blocked
        #expect(!WorkspaceBoundaryValidator.validate(requestedPath: workspace.path + "Evil/file.swift", allowedRoot: workspace.path).isValid)
        // Symlink escape blocked
        #expect(!WorkspaceBoundaryValidator.validate(requestedPath: symlinkEscape.appendingPathComponent("pwn.txt").path, allowedRoot: workspace.path).isValid)

        // Actual execution layer (RepoCodeExecutor.apply) blocks traversal and protected branches
        let executor = RepoCodeExecutor()
        let coordinator = GitWorktreeCoordinator()
        await #expect(throws: FleetError.self) {
            _ = try await executor.apply(
                changes: [RepoCodeChange(path: "../outside/pwn.swift", content: "// bad")],
                in: workspace.path,
                agentID: "agent-sec",
                coordinator: coordinator
            )
        }

        // Initialize a real git repo on 'main' branch to verify protected branch enforcement in RepoCodeExecutor.apply
        _ = try? await ProcessRunner.capture("/usr/bin/git", ["-C", workspace.path, "init", "-b", "main"], timeout: 5)
        await #expect(throws: FleetError.self) {
            _ = try await executor.apply(
                changes: [RepoCodeChange(path: "Safe.swift", content: "// ok")],
                in: workspace.path,
                agentID: "agent-sec",
                coordinator: coordinator
            )
        }
    }

    @Test("Acceptance 8 & 9: Distinct pattern topologies, parallel execution, recovery path, and evidence-driven critic routing")
    func testParallelPatternsRecoveryAndEvidenceDrivenCritics() async throws {
        let gw = MetaOrchestrationGateway()

        // All 15 patterns produce distinct executable topologies
        let planRoute = RoutingDecisionResult(selectedModelID: "qwen3.5-4b", selectedHostID: "macbook", score: 0.9, usedHistoricalEvidence: true, fallbackChain: [], rationale: "test")
        let codeRoute = RoutingDecisionResult(selectedModelID: "qwen/qwen3-coder-next", selectedHostID: "dgx", score: 0.9, usedHistoricalEvidence: true, fallbackChain: [], rationale: "test")
        let secRoute = RoutingDecisionResult(selectedModelID: "qwen3-coder:30b", selectedHostID: "rtx", score: 0.85, usedHistoricalEvidence: true, fallbackChain: [], rationale: "test")
        let evalRoute = RoutingDecisionResult(selectedModelID: "nemotron-3.5-lightning", selectedHostID: "jetson", score: 0.94, usedHistoricalEvidence: true, fallbackChain: [], rationale: "test")

        let parallelTopo = gw.buildPatternTopology(pattern: .parallelFanOutFanIn, goal: "parallel", plannerModelID: planRoute.selectedModelID, plannerHostID: planRoute.selectedHostID, codeRoute: codeRoute, secondaryCodeRoute: secRoute, evalRoute: evalRoute, path: .qwenLocalDirect)
        #expect(parallelTopo.nodes.filter { $0.role == "implementer" }.count == 3)

        let debateTopo = gw.buildPatternTopology(pattern: .multiAgentDebate, goal: "debate", plannerModelID: planRoute.selectedModelID, plannerHostID: planRoute.selectedHostID, codeRoute: codeRoute, secondaryCodeRoute: secRoute, evalRoute: evalRoute, path: .qwenLocalDirect)
        #expect(debateTopo.nodes.contains { $0.role == "adjudicator" && $0.isIndependentEvaluator })

        let recoveryTopo = gw.buildPatternTopology(pattern: .eventDrivenRecovery, goal: "recover", plannerModelID: planRoute.selectedModelID, plannerHostID: planRoute.selectedHostID, codeRoute: codeRoute, secondaryCodeRoute: secRoute, evalRoute: evalRoute, path: .qwenLocalDirect)
        #expect(recoveryTopo.edges.contains { $0.label == "on_failure_escalate" })

        // Parallel fan-out/fan-in executes multiple isolated tasks concurrently via PatternRegistry
        let parallelPlan = gw.proposePlan(taskID: "t-par", goal: "Execute parallel fleet workers").proposal
        #expect(parallelPlan.pattern == .parallelFanOutFanIn)
        let registry = PatternRegistry()
        let execCounter = AtomicCounter()
        let graphResult = try await registry.executeGraph(parallelPlan.toComposableWorkflowGraph(), input: "parallel") { node, _ in
            execCounter.increment()
            return "completed:\(node.id)"
        }
        #expect(graphResult.succeeded)
        #expect(execCounter.value == parallelPlan.nodes.count)

        // Acceptance 9: Critic selection is evidence-driven (prefers qualified local Nemotron/Qwen, not hardcoded openai/gpt-oss-120b)
        let critic = gw.critiqueEngine.selectIndependentCritic(
            producerModelID: "qwen/qwen3-coder-next",
            constraints: FleetPolicyConstraints(),
            operatingMode: .balanced,
            isHighRisk: false,
            routingEngine: gw.routingEngine
        )
        #expect(critic.selectedModelID != "qwen/qwen3-coder-next")
        #expect(critic.selectedModelID != "openai/gpt-oss-120b")

        // Fake Boolean usesIndependentEvaluator without wired evaluator node must fail validation on high-risk goal
        let fakeEvalPlan = OrchestrationPlanProposal(
            taskID: "t-fake-eval",
            goal: "security migration of auth tokens",
            operation: .synthesizeExecutionGraph,
            orchestratorProvider: .qwenLocal,
            executionPath: .qwenLocalDirect,
            pattern: .singleAgentDirect,
            operatingMode: .balanced,
            nodes: [
                OrchestrationPlanNode(id: "impl", title: "Impl", role: "implementer", assignedModelID: "qwen/qwen3-coder-next", assignedHostID: "dgx", estimatedTokens: 1000, estimatedCostUSD: 0.0, requiresWriteAccess: true)
            ],
            edges: [],
            estimatedTotalTokens: 1000,
            estimatedTotalCostUSD: 0.0,
            confidence: 0.5,
            rationale: "Fake eval flag",
            usesIndependentEvaluator: true,
            requestedWorkspacePath: "/Users/wael/Code/Fleet"
        )
        let fakeEvalVal = gw.validatePlan(fakeEvalPlan)
        #expect(!fakeEvalVal.isValid)
        #expect(fakeEvalVal.violations.contains { $0.contains("independent_verification") })
    }

    @Test("Acceptance 10, 12, 13, 14: Execution produces traceable lessons, influences routing, persists across restart, and rolls back")
    func testEndToEndLearningPersistenceAndRollback() async throws {
        let storageDir = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-harness-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: storageDir) }

        let storage1 = try FleetStorage(location: .directory(storageDir))
        let gw1 = MetaOrchestrationGateway(storage: storage1)
        gw1.setGovernanceLevel(.humanApprovedPromotion)

        let planned = gw1.proposePlan(taskID: "e2e-exec-1", goal: "Build resilient parser module")
        #expect(planned.validation.isValid)

        let pipelineResult = try await gw1.executeApprovedPlan(
            proposal: planned.proposal,
            projectID: "proj-alpha",
            nodeExecutor: { node, input in
                "Implemented \(node.title) for goal: \(input)"
            }
        )
        #expect(pipelineResult.verifiedEvidenceRecorded)
        #expect(pipelineResult.chainTelemetry.count == 9)
        #expect(gw1.metaHarnessEngine.verifiedExecutions["e2e-exec-1"] != nil)

        // Acceptance 12: Validated lesson influences subsequent route selection
        _ = gw1.metaHarnessEngine.recordVerifiedExecution(VerifiedExecutionEvidenceRecord(
            taskID: "e2e-exec-2", projectID: "proj-alpha", pattern: .singleAgentDirect, producerModelID: "qwen3-coder:30b",
            evaluatorModelID: "nemotron-3.5-lightning", independentlyVerified: true,
            baselineScore: 0.70, measuredScore: 0.96, tokensUsed: 2000, costUSD: 0.001, latencyMs: 400
        ))
        let routingLesson = StructuredExecutionLesson(
            taskCategory: .coding,
            knowledgeType: .routingPreference,
            problemPattern: "Parser generation",
            failureCause: "Suboptimal model",
            correctiveBehavior: "Prefer qwen3-coder:30b on rtx for proj-alpha",
            applicabilityConditions: ["parser"],
            evidenceTaskIDs: ["e2e-exec-2"],
            baselineScore: 0.70,
            improvedScore: 0.96,
            targetModels: ["qwen3-coder:30b"],
            scope: "proj-alpha",
            confidence: 0.95
        )
        let ingested = gw1.metaHarnessEngine.ingestCandidateLesson(routingLesson, projectID: "proj-alpha")
        #expect(ingested.promotionStatus == LessonPromotionStatus.shadowValidated)

        let promoted = gw1.metaHarnessEngine.runOptimizationCycle(
            governanceLevel: .humanApprovedPromotion,
            humanApproved: true,
            evidenceTraceIDs: ["e2e-exec-2"],
            projectID: "proj-alpha"
        )
        #expect(promoted.promoted)
        #expect(gw1.metaHarnessEngine.currentPolicyVersion.versionNumber == 2)

        // Acceptance 13: Restart persistence via FleetStorage
        let storage2 = try FleetStorage(location: .directory(storageDir))
        let gw2 = MetaOrchestrationGateway(storage: storage2)
        #expect(gw2.metaHarnessEngine.currentPolicyVersion.versionNumber == 2)
        #expect(gw2.metaHarnessEngine.lessons.contains { $0.id == routingLesson.id })
        #expect(gw2.metaHarnessEngine.verifiedExecutions["e2e-exec-1"] != nil)

        // Acceptance 14: Rollback restores v1 and persists across another restart
        let rolled = gw2.metaHarnessEngine.rollbackToPreviousVersion()
        #expect(rolled.versionNumber == 1)

        let storage3 = try FleetStorage(location: .directory(storageDir))
        let gw3 = MetaOrchestrationGateway(storage: storage3)
        #expect(gw3.metaHarnessEngine.currentPolicyVersion.versionNumber == 1)
    }
}

private final class AtomicCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
