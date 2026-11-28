import Foundation
import Testing
@testable import FleetCore

@Suite("Orchestration Integrity, Grounding & Configuration Reliability Regression Suite")
struct OrchestrationIntegrityRegressionTests {

    private func createTempRepo(name: String, files: [String: String]) throws -> (url: URL, commitSHA: String) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fleet-integrity-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        func gitSync(_ args: [String]) throws -> String {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            proc.arguments = args
            proc.currentDirectoryURL = dir
            let out = Pipe()
            proc.standardOutput = out
            proc.standardError = out
            try proc.run()
            proc.waitUntilExit()
            return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        _ = try gitSync(["init", "-b", "main"])
        _ = try gitSync(["config", "user.email", "test@fleet.local"])
        _ = try gitSync(["config", "user.name", "Fleet Test"])
        for (rel, content) in files {
            let fileURL = dir.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: fileURL, atomically: true, encoding: .utf8)
        }
        _ = try gitSync(["add", "."])
        _ = try gitSync(["commit", "-m", "Seeded test commit"])
        let sha = try gitSync(["rev-parse", "HEAD"])
        return (dir, sha)
    }

    @Test("Test A: Invalid Gemini configuration (gemini-4-argon-high + --effort medium) normalized and classified cleanly")
    func testA_InvalidGeminiConfiguration() throws {
        let provenance = ProviderAwareInvocationValidator.auditGeminiConfigurationProvenance(targetRepoInstructionFiles: ["GEMINI.md"])
        #expect(provenance.conflictDetected)
        #expect(provenance.targetInstructionFilesSeparatedFromProviderFlags)
        #expect(!provenance.provenanceChain.isEmpty)

        // Strict validation rejects conflict before launch
        #expect(throws: ProviderInvocationValidationError.self) {
            _ = try ProviderAwareInvocationValidator.validateAndBuild(
                providerID: "agy",
                modelID: "gemini-4-argon-high",
                prompt: "Audit repo",
                workingDirectory: "/tmp",
                requestedEffort: "medium",
                allowEffortNormalization: false
            )
        }

        // Safe normalization preserves requested model and strips conflicting --effort
        let normalized = try ProviderAwareInvocationValidator.validateAndBuild(
            providerID: "agy",
            modelID: "gemini-4-argon-high",
            prompt: "Audit repo",
            workingDirectory: "/tmp",
            requestedEffort: "medium",
            allowEffortNormalization: true
        )
        #expect(normalized.effectiveModelID == "gemini-4-argon-high")
        #expect(!normalized.arguments.contains("--effort"))
        #expect(normalized.normalizedBeforeLaunch)

        // Error classification never maps --effort conflict or non-zero exit to emptyResponse
        let errKind = OrchestrationErrorKind.classify(stderrOrMessage: "error: --model gemini-4-argon-high conflicts with --effort medium", exitCode: 1)
        #expect(errKind == .incompatibleReasoningEffort)

        let diag = FailureClassifier.classify(taskID: "t-agy", errorMessage: "Cloud CLI agy exited (1): non-zero exit")
        #expect(diag.code != .emptyResponse)
        #expect(diag.recommendedIntervention == .correctModelConfigurationAndRetrySameProvider)
    }

    @Test("Test B: Nonexistent planner paths trigger REPLANNING without recommending package creation")
    func testB_NonexistentPlannerPathsTriggerReplanning() async throws {
        let repo = try createTempRepo(name: "no-packages", files: [
            "Package.swift": "// swift-tools-version: 6.0\n",
            "Sources/App.swift": "struct App {}\n"
        ])
        defer { try? FileManager.default.removeItem(at: repo.url) }

        let inventory = try await IntegrityRepositoryDiscoveryService.discover(at: repo.url.path)
        var sm = OrchestrationFeedbackStateMachine()
        let badTask = IntegrityGroundedTask(
            taskId: "t-bad-scope",
            projectId: inventory.projectID,
            repositoryCommit: inventory.commitSHA,
            inventoryFingerprint: inventory.inventoryFingerprint,
            objective: "Review packages/core and packages/contracts",
            targetPaths: ["packages/core", "packages/contracts", "packages/platform-contracts"],
            requiredCapabilities: ["code_review"],
            requiredTools: ["read_source"],
            requiredEvidence: ["file_line_excerpt"],
            dependencies: [],
            acceptanceCriteria: ["Review shared contracts"],
            executionMode: .readOnly,
            estimatedWork: "small",
            allowsNewComponentCreation: false
        )

        let res = IntegrityGroundedPlanner.validateAndGroundTasks([badTask], inventory: inventory, stateMachine: &sm)
        #expect(res.replanned)
        #expect(res.rejectedPaths.count == 3)
        #expect(sm.recoveryTransitions.contains(.replanning))
        #expect(res.groundedTasks.first?.targetPaths.contains("Package.swift") == true)
        #expect(res.groundedTasks.first?.acceptanceCriteria.contains { $0.contains("Do not recommend creating missing packages") } == true)
    }

    @Test("Test C: False framework assumption (apps/desktop without Electron) is contradicted")
    func testC_FalseFrameworkAssumptionRejected() async throws {
        let repo = try createTempRepo(name: "tauri-desktop", files: [
            "package.json": "{\"name\":\"app\",\"workspaces\":[\"apps/desktop\"]}\n",
            "apps/desktop/package.json": "{\"name\":\"desktop\",\"devDependencies\":{\"@tauri-apps/cli\":\"^2.5.0\"}}\n"
        ])
        defer { try? FileManager.default.removeItem(at: repo.url) }

        let inventory = try await IntegrityRepositoryDiscoveryService.discover(at: repo.url.path)
        #expect(inventory.frameworks.contains("Tauri"))
        #expect(!inventory.frameworks.contains("Electron"))

        let falseElectron = IntegrityStructuredFinding(
            findingId: "f-electron",
            projectId: inventory.projectID,
            commit: inventory.commitSHA,
            runId: "run-1",
            taskId: "t-1",
            category: "architecture",
            severity: "P1",
            claim: "apps/desktop uses Electron main process IPC without contextIsolation",
            evidenceStatus: .unverified,
            evidenceRefs: ["apps/desktop/package.json"],
            file: "apps/desktop/package.json",
            lineStart: 1,
            lineEnd: 1,
            commandExecutionId: nil,
            expectedBehavior: nil,
            observedBehavior: nil,
            impact: nil,
            recommendation: nil,
            confidence: 0.9
        )
        let verified = IndependentDeterministicAndCriticVerifier.verify(findings: [falseElectron], inventory: inventory, executedCommandIDs: [])
        #expect(verified.verified.isEmpty)
        #expect(verified.rejected.first?.evidenceStatus == .contradicted)
    }

    @Test("Test D: Nonexistent nested CI workflows are rejected and distinguished from root workflows")
    func testD_NonexistentCIWorkflowsRejected() async throws {
        let repo = try createTempRepo(name: "ci-root-only", files: [
            ".github/workflows/ci.yml": "name: CI\non: [push]\njobs:\n  test:\n    runs-on: ubuntu-latest\n    steps:\n      - uses: actions/checkout@v4\n"
        ])
        defer { try? FileManager.default.removeItem(at: repo.url) }

        let inventory = try await IntegrityRepositoryDiscoveryService.discover(at: repo.url.path)
        #expect(inventory.rootCIWorkflows == [".github/workflows/ci.yml"])
        #expect(inventory.nestedCIWorkflows.isEmpty)

        let audit = CIWorkflowAuditEngine.audit(inventory: inventory, claimedWorkflowPaths: ["apps/api/.github/workflows/deploy.yml", "apps/desktop/.github/workflows/build.yml"])
        #expect(audit.findings.count == 2)
        #expect(audit.findings.allSatisfy { $0.evidenceStatus == .contradicted })
    }

    @Test("Test E & F: GEMINI.md classified as agent instructions and contradictions blocked")
    func testEF_AgentInstructionsAndContradictionRejection() async throws {
        let repo = try createTempRepo(name: "agent-docs", files: [
            "GEMINI.md": "# External Gemini Agent Policy\nFollow repo conventions.\n",
            "AGENTS.md": "# External Agents Policy\n",
            "Package.swift": "// swift-tools-version: 6.0\n"
        ])
        defer { try? FileManager.default.removeItem(at: repo.url) }

        let inventory = try await IntegrityRepositoryDiscoveryService.discover(at: repo.url.path)
        let classified = DocumentationPurposeClassifier.classify(inventory: inventory)
        let geminiDoc = classified.first { $0.path == "GEMINI.md" }
        #expect(geminiDoc?.purpose == .codingAgentInstructions)
        #expect(geminiDoc?.existsOnDisk == true)
        #expect(geminiDoc?.requiresAppRuntimeIntegration == false)

        let badDocClaim = IntegrityStructuredFinding(
            findingId: "f-gemini",
            projectId: inventory.projectID,
            commit: inventory.commitSHA,
            runId: "run-1",
            taskId: "t-docs",
            category: "documentation",
            severity: "P2",
            claim: "GEMINI.md exists so the app must embed Gemini integration",
            evidenceStatus: .unverified,
            evidenceRefs: ["GEMINI.md"],
            file: "GEMINI.md",
            lineStart: 1,
            lineEnd: 1,
            commandExecutionId: nil,
            expectedBehavior: nil,
            observedBehavior: nil,
            impact: nil,
            recommendation: "Embed Gemini SDK",
            confidence: 0.8
        )
        let verified = IndependentDeterministicAndCriticVerifier.verify(findings: [badDocClaim], inventory: inventory, executedCommandIDs: [])
        #expect(verified.verified.isEmpty)
        #expect(verified.rejected.first?.evidenceStatus == .contradicted)
    }

    @Test("Test G: Fabricated 70% consistency score without rubric/evidence is rejected")
    func testG_FabricatedScoreRejected() {
        let assessment = TransparentQualityScoringEngine.validateExternalScoreClaim(
            rawText: "Overall Consistency Score: 70%",
            evidenceRefs: [],
            rubricVersion: nil
        )
        #expect(assessment.qualityScore == nil)
        #expect(assessment.displayLabel.contains("Insufficient evidence"))
    }

    @Test("Test H: Duplicate final reports and replayed completion events are deduplicated idempotently")
    func testH_DuplicateFinalReportsIdempotent() async {
        let agg = IdempotentReportAggregatorAndDeduplicator()
        let f1 = IntegrityStructuredFinding(
            findingId: "f1", projectId: "p1", commit: "c1", runId: "r1", taskId: "t1",
            category: "security", severity: "P1", claim: "Unguarded force try",
            evidenceStatus: .verified, evidenceRefs: ["App.swift:10"], file: "App.swift",
            lineStart: 10, lineEnd: 10, commandExecutionId: nil, expectedBehavior: nil,
            observedBehavior: nil, impact: nil, recommendation: "Use do/catch", confidence: 1.0
        )
        let quality = TransparentQualityScoringEngine.evaluate(domains: [])
        let first = await agg.publishCompletion(runId: "r1", reportId: "rep1", executiveSummary: "Summary", findings: [f1, f1], evidenceRegister: ["ev1"], qualityAssessment: quality, limitations: [], rawLogs: [])
        let replay = await agg.publishCompletion(runId: "r1", reportId: "rep1", executiveSummary: "Summary", findings: [f1, f1], evidenceRegister: ["ev1"], qualityAssessment: quality, limitations: [], rawLogs: [])
        #expect(first.id == replay.id)
        #expect(first.consolidatedFindings.count == 1)
        #expect(first.duplicateFindingsRemoved == 1)

        let dedupedText = IdempotentReportAggregatorAndDeduplicator.deduplicateReportText("## Summary\nOK\n## Summary\nOK")
        #expect(dedupedText.components(separatedBy: "## Summary").count == 2)
    }

    @Test("Test I: Inference-only worker without source snapshot is blocked from claiming code review")
    func testI_InferenceOnlyWorkerBlocked() {
        let inferenceOnly = DistributedWorkerProfile(
            id: "remote-llm", machineName: "dgx", providerKind: "lmstudio",
            capabilityClass: .inferenceOnlyEndpoint, isAvailable: true, hasRepositoryCheckout: false
        )
        let blocked = ToolBackedWorkerAllocator.canExecute(worker: inferenceOnly, required: [.codeReview], hasSuppliedSourceSnapshot: false)
        #expect(!blocked.allowed)

        let allowedWithSnapshot = ToolBackedWorkerAllocator.canExecute(worker: inferenceOnly, required: [.codeReview], hasSuppliedSourceSnapshot: true)
        #expect(allowedWithSnapshot.allowed)
    }

    @Test("Test J & K: Cross-project isolation and stale application configuration fingerprint detection")
    func testJK_ProjectIsolationAndStaleConfigFingerprint() async throws {
        let repoA = try createTempRepo(name: "swift-proj", files: ["Package.swift": "// swift-tools-version: 6.0\n"])
        let repoB = try createTempRepo(name: "node-proj", files: ["package.json": "{\"name\":\"b\"}\n"])
        defer {
            try? FileManager.default.removeItem(at: repoA.url)
            try? FileManager.default.removeItem(at: repoB.url)
        }

        let resA = try await OrchestrationIntegrityPipeline.runEndToEndReview(repositoryPath: repoA.url.path, configurationFingerprint: "cfg-v2")
        let resB = try await OrchestrationIntegrityPipeline.runEndToEndReview(repositoryPath: repoB.url.path, configurationFingerprint: "cfg-v2")
        #expect(resA.envelope.projectId != resB.envelope.projectId)
        #expect(resA.inventory.programmingLanguages != resB.inventory.programmingLanguages)
        #expect(resA.tasks.first?.targetPaths != resB.tasks.first?.targetPaths)

        let buildVerifier = RunningApplicationBuildVerifier(
            sourceCommit: resA.envelope.repositoryCommit,
            applicationVersion: "2.0.0",
            executablePath: "/Applications/Fleet.app",
            configurationFingerprint: "stale-cfg-v1",
            matchesExpectedConfiguration: "stale-cfg-v1" == resA.envelope.configurationFingerprint
        )
        #expect(!buildVerifier.matchesExpectedConfiguration)
    }

    @Test("Phase 20: Real read-only end-to-end grounded validation on Fleet and Lorecraft")
    func testPhase20_RealEndToEndFleetAndLorecraft() async throws {
        let fleetPath = FileManager.default.currentDirectoryPath
        let fleetRes = try await OrchestrationIntegrityPipeline.runEndToEndReview(repositoryPath: fleetPath)
        #expect(fleetRes.inventory.programmingLanguages.contains("Swift"))
        #expect(fleetRes.inventory.buildSystems.contains("SwiftPM"))
        #expect(fleetRes.dashboardMetrics.verifiedEvidenceReferencesPercent == 100.0)
        #expect(fleetRes.dashboardMetrics.crossProjectContaminationCount == 0)

        let lorecraftPath = "/Users/wael/Code/lorecraft"
        if FileManager.default.fileExists(atPath: lorecraftPath) {
            let loreRes = try await OrchestrationIntegrityPipeline.runEndToEndReview(repositoryPath: lorecraftPath)
            #expect(loreRes.envelope.projectId != fleetRes.envelope.projectId)
            #expect(loreRes.inventory.frameworks.contains("Tauri"))
            #expect(!loreRes.inventory.frameworks.contains("Electron"))
            #expect(!loreRes.inventory.frameworks.contains("Next.js"))
            #expect(!loreRes.inventory.rootCIWorkflows.isEmpty)
            #expect(loreRes.inventory.nestedCIWorkflows.isEmpty)
            #expect(loreRes.tasks.map(\.objective) != fleetRes.tasks.map(\.objective))
        }
    }

    @Test("Review Sections 2-11: Progress DAG terminals, Capability Allocator, Per-Worker Evidence Gate, Outcome Learning & Benchmark")
    func testPipelineReviewRemediations() async throws {
        // Section 7: DAG progress must reach 100% / 0Min when nodes are .learned or .verified (never 13% / 5Min)
        let nodes = [
            DAGNodeProgressInput(id: "planner", wave: 0, isTerminal: true, isActive: false, progress: 1.0, elapsedSeconds: 17.1, expectedDurationSeconds: 45),
            DAGNodeProgressInput(id: "w0", wave: 1, isTerminal: true, isActive: false, progress: 1.0, elapsedSeconds: 10.2, expectedDurationSeconds: 90),
            DAGNodeProgressInput(id: "synth", wave: 2, isTerminal: true, isActive: false, progress: 1.0, elapsedSeconds: 41.6, expectedDurationSeconds: 75),
            DAGNodeProgressInput(id: "critic", wave: 3, isTerminal: true, isActive: false, progress: 1.0, elapsedSeconds: 66.0, expectedDurationSeconds: 60),
            DAGNodeProgressInput(id: "result", wave: 4, isTerminal: true, isActive: false, progress: 1.0, elapsedSeconds: 0.1, expectedDurationSeconds: 5)
        ]
        let q = RunningFunctionProgressQuantifier.quantifyDAG(nodes: nodes)
        #expect(q.percentComplete == 100)
        #expect(q.remainingMinutes == 0)

        // Section 3 & 2: Capability-aware allocator rejects llama3.2 for multi-platform review & avoids double Opus downstream
        let pool = [
            CapabilityAllocationCandidate(id: "rtx-llama", modelID: "llama3.2:latest", hostID: "rtx", isLoaded: true, isCloud: false),
            CapabilityAllocationCandidate(id: "dgx-qwen", modelID: "qwen3-coder:30b", hostID: "dgx", isLoaded: true, isCloud: false),
            CapabilityAllocationCandidate(id: "claude-opus", modelID: "claude-opus-4-6", hostID: "claude", isLoaded: true, isCloud: true)
        ]
        let secWorker = CapabilityAwareModelAllocator.selectBestWorker(
            forSubtask: "Review secondary platforms: Desktop, Native, Minecraft, and Roblox",
            from: pool
        )
        #expect(secWorker?.modelID == "qwen3-coder:30b")
        let fastSynth = CapabilityAwareModelAllocator.selectFastSynthesizer(from: pool, criticModelID: "claude-opus-4-6")
        #expect(fastSynth?.modelID == "qwen3-coder:30b")

        // Section 4, 5 & 6: Per-Worker Evidence Gate classifies API-001 as partiallyVerified and withholds credit from 2.8s generic checklist
        let repo = try createTempRepo(name: "lore-gate", files: [
            "package.json": "{\"name\":\"lore\",\"devDependencies\":{\"vitest\":\"^4.0.0\"}}\n",
            "playwright.config.ts": "export default {};\n",
            "functions/api/[[route]].ts": "export async function onRequest() { /* tenant fallback */ }\n",
            "tests/web/app.test.ts": "test('ok', () => {});\n"
        ])
        defer { try? FileManager.default.removeItem(at: repo.url) }
        let inv = try await IntegrityRepositoryDiscoveryService.discover(at: repo.url.path)

        let genericGate = PerWorkerEvidenceGate.evaluateWorkerOutput(
            agentID: "w2",
            subtaskTitle: "Secondary platforms",
            rawOutput: "Recommend dependency injection, configuration files, and modularization across all apps.",
            inventory: inv,
            durationSeconds: 2.8
        )
        #expect(genericGate.isGenericChecklist)
        #expect(genericGate.withholdLearningCredit)
        let genericLearning = OutcomeBasedWorkerLearningEvaluator.evaluate(
            agentID: "w2", modelID: "llama3.2:latest", gateResult: genericGate,
            durationSeconds: 2.8, estimatedCostUSD: 0.0, downstreamCorrectionsCount: 1, criticDetectedDefectsCount: 0
        )
        #expect(!genericLearning.eligibleForLearnedState)
        #expect(genericLearning.computedCreditWeight == 0.0)

        let apiGate = PerWorkerEvidenceGate.evaluateWorkerOutput(
            agentID: "w1",
            subtaskTitle: "API review",
            rawOutput: """
            [{"findingId":"API-001","file":"functions/api/[[route]].ts","line":1,"claim":"Potential client-controlled tenant selection; I didn't trace whether api.handleRequest rejects these requests earlier.","evidenceStatus":"verified","potentialSeverity":"Critical, if authorization can be bypassed","requiredVerification":"Trace upstream authentication and authorization","recommendedTest":"Cross-tenant deletion request"}]
            """,
            inventory: inv,
            durationSeconds: 10.4
        )
        #expect(apiGate.partiallyVerifiedFindings.count == 1)
        #expect(apiGate.partiallyVerifiedFindings.first?.findingId == "API-001")
        #expect(apiGate.verifiedFindings.isEmpty)

        // Section 10 & 2: Adaptive pattern selector & distributed vs single-agent benchmark
        #expect(AdaptiveExecutionPatternSelector.selectPattern(for: .simpleBugFix) == .singleToolEnabledAgent)
        #expect(AdaptiveExecutionPatternSelector.selectPattern(for: .repositoryInventory) == .deterministicToolsNoLLM)
        let bench = DistributedVsSingleAgentBenchmark.compare(
            distributedFindings: 5, distributedDurationSeconds: 90, downstreamDurationSeconds: 30,
            distributedCostUSD: 0.05, singleAgentFindings: 3, singleAgentDurationSeconds: 120, singleAgentCostUSD: 0.12
        )
        #expect(bench.distributedOutperformsBaseline)
        #expect(bench.distributedDownstreamSharePercent < 50.0)
    }

    @Test("Incident A–H Regression: Provenance, Multi-Segment Paths, Fabricated Symbols, Knowledge Store, Restraint, Authoritative State & 4-Way Benchmark")
    func testComprehensiveIncidentRegressions() async throws {
        // 1. 11-layer configuration provenance & fingerprint
        let prov = ConfigurationProvenanceResolver.resolve(
            runID: "run-p0",
            projectID: "lorecraft",
            providerID: "agy",
            modelID: "gemini-4-argon-high",
            requestedEffort: "medium",
            projectPath: FileManager.default.currentDirectoryPath
        )
        #expect(!prov.configurationFingerprint.isEmpty)
        #expect(prov.effectiveParameters["reasoning_effort"] == "high")
        #expect(prov.isolationAndCompatibilityAuthoritative)

        // 2. Incident C: Multi-segment path grounding catches `apps/minecraft/java/` while allowing `apps/minecraft-java/`
        let repo = try createTempRepo(name: "lore-paths", files: [
            "package.json": "{\"name\":\"lorecraft\"}\n",
            "apps/minecraft-java/README.md": "# Java\n",
            "packages/contracts/index.ts": "export const v = 1;\n",
            "packages/platform-contracts/index.ts": "export const p = 1;\n",
            "playwright.config.ts": "export default {};\n",
            "tests/web/smoke.test.ts": "test('ok', () => {});\n"
        ])
        defer { try? FileManager.default.removeItem(at: repo.url) }

        let snap = RepositoryContextSnapshot(
            rootPath: repo.url.path, branch: "main", commit: repo.commitSHA,
            topLevelEntries: ["apps/", "packages/", "tests/", "package.json", "playwright.config.ts"],
            nestedDirectories: ["apps/minecraft-java/", "packages/contracts/", "packages/platform-contracts/"]
        )
        let ungrounded = snap.ungroundedPaths(in: "Inspect apps/minecraft/java/Main.java and apps/minecraft-java/README.md")
        #expect(ungrounded.contains("apps/minecraft/java/Main.java"))
        #expect(!ungrounded.contains("apps/minecraft-java/README.md"))

        // 3. Incident C: Fabricated symbol names rejected by PerWorkerEvidenceGate
        let broker = RepositoryContextBroker()
        let delivered = try await broker.discoverAndDeliver(at: repo.url.path, targetPaths: ["apps/minecraft-java/README.md"])
        #expect(delivered.packet.providedFiles.contains("apps/minecraft-java/README.md"))
        let symGate = PerWorkerEvidenceGate.evaluateWorkerOutput(
            agentID: "w1",
            subtaskTitle: "Platform adapters",
            rawOutput: "MinecraftJavaPlatformAdapter and RobloxPlatformAdapter are missing validation.",
            inventory: delivered.inventory,
            durationSeconds: 12.0
        )
        #expect(!symGate.rejectedFindings.isEmpty)
        #expect(symGate.verifiedFindings.isEmpty)

        // 4. Incident B: Four-part VerifiedRepositoryKnowledgeStore blocks repeated contradicted claims at same commit and invalidates on commit change
        let knowledge = VerifiedRepositoryKnowledgeStore()
        await knowledge.recordContradictedClaim(
            projectId: "lorecraft", commitSHA: "9ba2f894",
            claimKey: "tailwind", reason: "No Tailwind dependency in package.json", evidenceRef: "package.json"
        )
        let repeated = await knowledge.isContradictedClaimRepeated("Recommend migrating Tailwind CSS config", projectId: "lorecraft", commitSHA: "9ba2f894")
        #expect(repeated != nil)
        let invalidated = await knowledge.invalidateStaleFacts(forProjectID: "lorecraft", currentCommitSHA: "newcommit999")
        #expect(invalidated == 1)

        // 5. Incident D: Architectural restraint & severity rubric
        let restraint = ArchitecturalRestraintPolicyEngine.evaluate(
            recommendationText: "Add Knex, Winston, Joi, Helmet, and Socket.IO",
            verifiedDefectCount: 0, checkedExistingCapabilities: false, hasMeasurableAcceptanceCriterion: false
        )
        #expect(!restraint.allowed)
        #expect(restraint.flaggedTechnologies.count >= 5)
        #expect(SeverityClassificationRubric.classify(claim: "Missing unit test", isVerified: true, isCriticalSecurityOrDataIntegrity: false, isMaintainabilityOrStyle: true) == .p3)
        #expect(SeverityClassificationRubric.classify(claim: "Potential tenant bypass", isVerified: false, isCriticalSecurityOrDataIntegrity: true, isMaintainabilityOrStyle: false) == .hypothesis)

        // 6. Incident E & G: AuthoritativeWorkflowRunState idempotency, node selection isolation, no terminal regression, and no Result node in task count
        var runState = AuthoritativeWorkflowRunState(projectId: "lorecraft", runId: "run-1")
        runState.setWorkflowPhase(.executing)
        let evt1 = AuthoritativeExecutionEvent(projectId: "lorecraft", runId: "run-1", taskId: "w0", nodeId: "w0", eventId: "e1", sequenceNumber: 1, state: .completed)
        let evt1Dup = AuthoritativeExecutionEvent(projectId: "lorecraft", runId: "run-1", taskId: "w0", nodeId: "w0", eventId: "e1", sequenceNumber: 1, state: .completed)
        let evtStale = AuthoritativeExecutionEvent(projectId: "lorecraft", runId: "run-1", taskId: "w0", nodeId: "w0", eventId: "e2", sequenceNumber: 2, state: .executing)
        let evtResult = AuthoritativeExecutionEvent(projectId: "lorecraft", runId: "run-1", taskId: "result", nodeId: "result", eventId: "e3", sequenceNumber: 1, state: .completed)
        #expect(runState.ingest(evt1) == true)
        #expect(runState.ingest(evt1Dup) == false)
        #expect(runState.ingest(evtStale) == false)
        #expect(runState.ingest(evtResult) == true)
        runState.selectNode("w0")
        #expect(runState.counters.completedTasks == 1)
        #expect(runState.counters.plannedTasks == 1)

        // 7. 4-Way comparative benchmark & Acceptance Scorecard
        let fourWay = FourWayBenchmarkRunner.evaluateSnapshot(repositoryName: "lorecraft", inventory: delivered.inventory)
        #expect(fourWay.count == 4)
        let scorecard = OrchestrationIntegrityAcceptanceScorecard.evaluate(from: runState, provenance: prov, gateResults: [symGate], duplicateReportsCount: 0)
        #expect(scorecard.allTargetsMet)
    }
}
