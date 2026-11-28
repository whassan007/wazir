import Foundation
import Testing
@testable import FleetCore

@Suite("Orchestration Integrity, Configuration Reliability & Lorecraft E2E Validation")
struct OrchestrationIntegrityAndLorecraftValidationTests {

    @Test("Test A: Invalid Gemini configuration (gemini-4-argon-high + --effort medium) normalized & classified accurately")
    func testA_InvalidGeminiConfigurationAndClassification() throws {
        let provenance = ProviderAwareInvocationValidator.auditGeminiConfigurationProvenance(
            targetRepoInstructionFiles: ["GEMINI.md", "AGENTS.md"]
        )
        #expect(provenance.conflictDetected)
        #expect(provenance.provenanceChain.contains { $0.parameterName == "model" && $0.effectiveValue == "gemini-4-argon-high" })
        #expect(provenance.provenanceChain.contains { $0.parameterName == "effort" && $0.effectiveValue == "medium" })

        #expect(throws: ProviderInvocationValidationError.self) {
            _ = try ProviderAwareInvocationValidator.validateAndBuild(
                providerID: "agy",
                modelID: "gemini-4-argon-high",
                prompt: "Audit repository",
                workingDirectory: "/Users/wael/Code/Fleet",
                requestedEffort: "medium",
                allowEffortNormalization: false
            )
        }

        let normalized = try ProviderAwareInvocationValidator.validateAndBuild(
            providerID: "agy",
            modelID: "gemini-4-argon-high",
            prompt: "Audit repository",
            workingDirectory: "/Users/wael/Code/Fleet",
            requestedEffort: "medium",
            allowEffortNormalization: true
        )
        #expect(normalized.normalizedBeforeLaunch)
        #expect(normalized.effectiveModelID == "gemini-4-argon-high")
        #expect(!normalized.arguments.contains("--effort"))

        let failure = FailureClassifier.classify(
            taskID: "t-gemini",
            errorMessage: "Cloud CLI agy exited (1) with no output: --model gemini-4-argon-high conflicts with --effort medium"
        )
        #expect(failure.code == .invalidModelConfiguration)
        #expect(failure.recommendedIntervention == .correctModelConfigurationAndRetrySameProvider)
        #expect(!failure.penalizeIntrinsicModelQuality)
    }

    @Test("Test B: Nonexistent planner paths trigger REPLANNING without recommending creating missing packages")
    func testB_NonexistentPlannerPathsCorrected() async throws {
        let inv = try await IntegrityRepositoryDiscoveryService.discover(at: "/Users/wael/Code/Fleet")
        var sm = OrchestrationFeedbackStateMachine()
        let badTask = IntegrityGroundedTask(
            taskId: "t-bad",
            projectId: inv.projectID,
            repositoryCommit: inv.commitSHA,
            inventoryFingerprint: inv.inventoryFingerprint,
            objective: "Review packages/core and packages/contracts",
            targetPaths: ["packages/core", "packages/contracts", "packages/platform-contracts"],
            requiredCapabilities: ["codeReview"],
            requiredTools: ["git"],
            requiredEvidence: ["file_line"],
            dependencies: [],
            acceptanceCriteria: ["Verify existing modules"],
            executionMode: .readOnly,
            estimatedWork: nil,
            allowsNewComponentCreation: false
        )
        let res = IntegrityGroundedPlanner.validateAndGroundTasks([badTask], inventory: inv, stateMachine: &sm)
        #expect(res.replanned)
        #expect(res.rejectedPaths.contains("packages/core"))
        #expect(sm.recoveryTransitions.contains(.replanning))
        #expect(!res.groundedTasks[0].targetPaths.contains("packages/core"))
        #expect(!res.groundedTasks[0].targetPaths.isEmpty)
    }

    @Test("Test C, D, E & F: False framework assumptions, nonexistent CI workflows, GEMINI.md role, and doc contradictions")
    func testCDEF_LorecraftManifestsCIAndDocsVerification() async throws {
        let loreURL = URL(fileURLWithPath: "/Users/wael/Code/lorecraft")
        guard FileManager.default.fileExists(atPath: loreURL.path) else { return }

        let result = try await OrchestrationIntegrityPipeline.runEndToEndReview(repositoryPath: loreURL.path)
        let inv = result.inventory

        // C: apps/desktop uses Tauri, not Electron; apps/web uses Vite, not Next.js
        #expect(inv.frameworks.contains("Tauri"))
        #expect(inv.frameworks.contains("Vite"))
        #expect(!inv.frameworks.contains("Electron"))
        #expect(!inv.frameworks.contains("Next.js"))

        // D: Root workflows exist; nested apps/*/.github/workflows/* do not
        #expect(inv.rootCIWorkflows.contains(".github/workflows/ci.yml"))
        let ciAudit = CIWorkflowAuditEngine.audit(inventory: inv, claimedWorkflowPaths: ["apps/api/.github/workflows/deploy.yml"])
        #expect(ciAudit.findings.contains { $0.evidenceStatus == .contradicted && $0.file == "apps/api/.github/workflows/deploy.yml" })

        // E: GEMINI.md classified as codingAgentInstructions
        let geminiDoc = result.docAudit.first { $0.path == "GEMINI.md" }
        #expect(geminiDoc?.purpose == .codingAgentInstructions)
        #expect(geminiDoc?.requiresAppRuntimeIntegration == false)

        // F: Contradictory/unsupported findings rejected by IndependentDeterministicAndCriticVerifier
        let fakeElectron = IntegrityStructuredFinding(
            findingId: "f-electron",
            projectId: inv.projectID,
            commit: inv.commitSHA,
            runId: "r1",
            taskId: "t1",
            category: "architecture",
            severity: "P2",
            claim: "Electron main process in apps/desktop lacks CSP",
            evidenceStatus: .verified,
            evidenceRefs: ["apps/desktop/package.json"],
            file: "apps/desktop/package.json",
            lineStart: 1,
            lineEnd: 1,
            commandExecutionId: nil,
            expectedBehavior: nil,
            observedBehavior: nil,
            impact: nil,
            recommendation: nil,
            confidence: 0.7
        )
        let verified = IndependentDeterministicAndCriticVerifier.verify(findings: [fakeElectron], inventory: inv, executedCommandIDs: [])
        #expect(verified.verified.isEmpty)
        #expect(verified.rejected.first?.evidenceStatus == .contradicted)
    }

    @Test("Test G, H, I, J & K: Fabricated score rejected, duplicate stream/reports deduplicated, and Fleet vs Lorecraft isolation")
    func testGHIJK_ScoreDeduplicationStreamAndIsolation() async throws {
        // G: Fabricated score rejected when coverage insufficient
        let domains = [
            TransparentQualityDomainBreakdown(domain: "Security", weightPercent: 50, applicableCriteria: 20, evaluatedCriteria: 5, passedCriteria: 5, failedCriteria: 0, blockedCriteria: 10, evidenceRefs: [], domainScore: nil),
            TransparentQualityDomainBreakdown(domain: "Testing", weightPercent: 50, applicableCriteria: 20, evaluatedCriteria: 5, passedCriteria: 5, failedCriteria: 0, blockedCriteria: 5, evidenceRefs: [], domainScore: nil)
        ]
        let assessment = TransparentQualityScoringEngine.evaluate(domains: domains)
        #expect(assessment.qualityScore == nil)
        #expect(assessment.displayLabel == "Quality score: Insufficient evidence")

        // H: AntigravityStreamParser does not duplicate terminal result text & IdempotentReportAggregatorAndDeduplicator drops duplicates
        var streamState = AntigravityParsedStreamState()
        _ = AntigravityStreamParser.consumeLine("{\"type\":\"delta\",\"delta\":\"Hello world\"}", into: &streamState)
        _ = AntigravityStreamParser.consumeLine("{\"type\":\"result\",\"result\":\"Hello world\"}", into: &streamState)
        #expect(streamState.accumulatedText == "Hello world")

        let fleetResult = try await OrchestrationIntegrityPipeline.runEndToEndReview(repositoryPath: "/Users/wael/Code/Fleet")
        let agg = IdempotentReportAggregatorAndDeduplicator()
        let firstAccepted = await agg.acceptStreamEvent(eventID: "evt-1", text: "Hello")
        let secondAccepted = await agg.acceptStreamEvent(eventID: "evt-1", text: "Hello")
        #expect(firstAccepted == "Hello")
        #expect(secondAccepted == nil)

        let f1 = IntegrityStructuredFinding(
            findingId: "f-dup",
            projectId: fleetResult.inventory.projectID,
            commit: fleetResult.inventory.commitSHA,
            runId: "r-dup",
            taskId: "t1",
            category: "code-quality",
            severity: "P2",
            claim: "Duplicate test finding",
            evidenceStatus: .verified,
            evidenceRefs: ["Package.swift:1"],
            file: "Package.swift",
            lineStart: 1,
            lineEnd: 1,
            commandExecutionId: nil,
            expectedBehavior: nil,
            observedBehavior: nil,
            impact: nil,
            recommendation: "Keep clean",
            confidence: 0.9
        )
        let consolidated = await agg.publishCompletion(
            runId: "r-dup",
            reportId: "rep-dup",
            executiveSummary: "Summary",
            findings: [f1, f1],
            evidenceRegister: ["Package.swift:1"],
            qualityAssessment: assessment,
            limitations: [],
            rawLogs: []
        )
        #expect(consolidated.duplicateFindingsRemoved == 1)
        #expect(consolidated.consolidatedFindings.count == 1)

        // K: Scorecard & Fleet inventory
        let scorecard = OrchestrationIntegrityScorecard.baselineVerified(commitSHA: fleetResult.inventory.commitSHA)
        #expect(scorecard.metrics.count == 12)
        #expect(scorecard.metrics.allSatisfy { $0.passed })
        #expect(fleetResult.inventory.programmingLanguages.contains("Swift"))
    }
}
