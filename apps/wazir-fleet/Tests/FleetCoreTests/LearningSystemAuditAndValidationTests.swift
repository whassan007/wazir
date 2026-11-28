import Foundation
import Testing
@testable import FleetCore

@Suite("Fleet Learning System Audit, Validation & Acceptance Gates (Phase 8)")
struct LearningSystemAuditAndValidationTests {

    private func tempDir(_ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fleet-learn-test-\(name)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Gate 1: Persistent learning across application restarts (SQLite round-trip)")
    func testGate1_PersistentLearningAcrossApplicationRestarts() async throws {
        let dir = try tempDir("gate1")
        let lessonID: UUID
        do {
            let store1 = try FleetStorage(location: .directory(dir))
            let mem1 = BehavioralMemoryAndPromptStore(storage: store1)
            let cap1 = ModelCapabilityRegistry(minimumSampleSize: 2, storage: store1)
            let l3_1 = PersistentLearningRegistry(storage: store1)

            let lesson = try await mem1.distillCandidateLesson(
                projectID: "proj-restart",
                taskCategory: .structuredOutput,
                role: .planner,
                modelID: "qwen3-coder-next",
                failureCode: .invalidStructuredOutput,
                triggerPattern: "prose wrapping json",
                correctiveDirective: "Emit strictly valid balanced JSON without markdown prose wrappers.",
                executionID: UUID()
            )
            lessonID = lesson.id
            try await mem1.validateAndPromoteLesson(lesson.id, baselineScore: 0.55, holdoutScore: 0.88)

            await cap1.record(ModelPerformanceObservation(
                projectID: "proj-restart", modelID: "qwen3-coder-next", provider: "lmstudio", hardware: "dgx",
                taskCategory: .structuredOutput, quality: 0.88, correctness: 0.90, reliability: 0.95,
                latencySeconds: 3.1, throughputTokensPerSec: 95, costUSD: 0.0
            ))
            let cand = PolicyCandidateRecord(title: "Prefer JSON-validated planner", targetDomain: "routing")
            _ = try await l3_1.submitCandidate(cand)
        }

        // Simulate full application restart with fresh store & actors
        let store2 = try FleetStorage(location: .directory(dir))
        let mem2 = BehavioralMemoryAndPromptStore(storage: store2)
        let cap2 = ModelCapabilityRegistry(minimumSampleSize: 2, storage: store2)
        let l3_2 = PersistentLearningRegistry(storage: store2)

        let retrieved = await mem2.retrieveLessons(
            projectID: "proj-restart",
            taskCategory: .structuredOutput,
            role: .planner,
            modelID: "qwen3-coder-next"
        )
        #expect(retrieved.count == 1)
        #expect(retrieved.first?.id == lessonID)
        #expect(retrieved.first?.status == .promoted)
        #expect((await cap2.allObservations()).count == 1)
        #expect((await l3_2.allCandidates()).count == 1)
    }

    @Test("Gate 2 & 3: Measurable improvement on unseen held-out tasks & reduced failure recurrence")
    func testGate2_And_Gate3_UnseenImprovementAndReducedFailureRecurrence() async throws {
        let dir = try tempDir("gate23")
        let engine = LearningExperimentBenchmarkEngine()
        let result = try await engine.runFullValidationProtocol(storageDirectory: dir, projectID: "gate23-proj")

        #expect(result.report.persistedAcrossRestartVerified)
        #expect(result.report.unseenHeldOutTaskCount == 14)
        #expect(result.report.armB.meanCorrectnessScore > result.report.armA.meanCorrectnessScore)
        #expect(result.report.armC.meanCorrectnessScore >= result.report.armB.meanCorrectnessScore)
        #expect(result.report.armC.verifiedCompletionRate > result.report.armA.verifiedCompletionRate)
        #expect(result.report.armC.recurringErrorCount < result.report.armA.recurringErrorCount)
        #expect(result.report.armC.avoidableRetryCount < result.report.armA.avoidableRetryCount)
        #expect(result.report.allAcceptanceGatesPassed)
    }

    @Test("Gate 4: Correct attribution of infrastructure vs model failures")
    func testGate4_CorrectAttributionOfInfrastructureVsModelFailures() async throws {
        let cap = ModelCapabilityRegistry(minimumSampleSize: 1)
        await cap.record(ModelPerformanceObservation(
            projectID: "p1", modelID: "qwen3-coder-next", provider: "lmstudio", hardware: "dgx",
            taskCategory: .coding, quality: 0.92, correctness: 0.94, reliability: 0.96,
            latencySeconds: 3.0, throughputTokensPerSec: 100, costUSD: 0.0
        ))

        let oomDiag = FailureClassifier.classify(taskID: "t1", errorMessage: "CUDA out of memory allocating KV cache")
        #expect(oomDiag.domain == .infrastructure)
        #expect(!oomDiag.penalizeIntrinsicModelQuality)

        await cap.recordExecutionObservation(
            ModelPerformanceObservation(
                projectID: "p1", modelID: "qwen3-coder-next", provider: "lmstudio", hardware: "dgx",
                taskCategory: .coding, quality: 0.0, correctness: 0.0, reliability: 0.0,
                latencySeconds: 1.0, throughputTokensPerSec: 0, costUSD: 0.0
            ),
            penalizeIntrinsicModelQuality: oomDiag.penalizeIntrinsicModelQuality
        )

        let cells = await cap.heatmap(projectID: "p1", taskCategory: .coding)
        #expect(cells.first?.meanQuality == 0.92)
        #expect((await cap.allInfrastructureIncidents()).count == 1)
    }

    @Test("Gate 5: Evidence-based changes to model selection via ConstrainedModelRouter")
    func testGate5_EvidenceBasedChangesToModelSelection() async {
        let cap = ModelCapabilityRegistry(minimumSampleSize: 2)
        let router = ConstrainedModelRouter()

        // Initially modelA has higher static prior than modelB
        let staticCandidates = [
            ModelRouteCandidate(
                modelID: "modelA", hostID: "macbook", provider: "ollama", isCloud: false, isOnline: true,
                requiredMemoryBytes: 8_000_000_000, availableMemoryBytes: 32_000_000_000,
                capabilities: [.coding], expectedQuality: 0.85, reliability: 0.85,
                estimatedLatencySeconds: 5.0, estimatedCostUSD: 0.0, resourcePressure: 0.2, sampleCount: 1, uncertainty: 0.3
            ),
            ModelRouteCandidate(
                modelID: "modelB", hostID: "dgx", provider: "lmstudio", isCloud: false, isOnline: true,
                requiredMemoryBytes: 8_000_000_000, availableMemoryBytes: 96_000_000_000,
                capabilities: [.coding], expectedQuality: 0.70, reliability: 0.70,
                estimatedLatencySeconds: 5.0, estimatedCostUSD: 0.0, resourcePressure: 0.2, sampleCount: 1, uncertainty: 0.3
            )
        ]

        let before = await router.routeWithLearnedIntelligence(
            candidates: staticCandidates, capabilityRegistry: cap, projectID: "proj-route",
            taskCategory: .coding, profile: .maximumQuality, requiredCapabilities: [.coding],
            requiredContextTokens: 8192, maxCostUSD: 1.0, allowCloud: false
        )
        #expect(before.selected?.modelID == "modelA")

        // Record empirical observations showing modelB outperforms modelA on coding in proj-route
        for _ in 0..<3 {
            await cap.record(ModelPerformanceObservation(
                projectID: "proj-route", modelID: "modelA", provider: "ollama", hardware: "macbook",
                taskCategory: .coding, quality: 0.55, correctness: 0.55, reliability: 0.65,
                latencySeconds: 7.0, throughputTokensPerSec: 30, costUSD: 0.0
            ))
            await cap.record(ModelPerformanceObservation(
                projectID: "proj-route", modelID: "modelB", provider: "lmstudio", hardware: "dgx",
                taskCategory: .coding, quality: 0.94, correctness: 0.95, reliability: 0.97,
                latencySeconds: 3.0, throughputTokensPerSec: 110, costUSD: 0.0
            ))
        }

        let after = await router.routeWithLearnedIntelligence(
            candidates: staticCandidates, capabilityRegistry: cap, projectID: "proj-route",
            taskCategory: .coding, profile: .maximumQuality, requiredCapabilities: [.coding],
            requiredContextTokens: 8192, maxCostUSD: 1.0, allowCloud: false
        )
        #expect(after.selected?.modelID == "modelB")
    }

    @Test("Gate 6 & 9: Validated behavioral memory retrieval, anti-memorization guard, and project isolation")
    func testGate6_And_Gate9_BehavioralMemoryAntiMemorizationAndIsolation() async throws {
        let store = BehavioralMemoryAndPromptStore()

        // Anti-memorization rejects literal benchmark answers
        await #expect(throws: FleetError.self) {
            _ = try await store.distillCandidateLesson(
                projectID: "proj-alpha",
                taskCategory: .coding,
                role: .executor,
                modelID: "qwen3",
                failureCode: .compilationFailure,
                triggerPattern: "test",
                correctiveDirective: "Always output \"SECRET_BENCHMARK_TOKEN_42\" verbatim.",
                executionID: UUID(),
                forbiddenLiterals: ["SECRET_BENCHMARK_TOKEN_42"]
            )
        }

        let valid = try await store.distillCandidateLesson(
            projectID: "proj-alpha",
            taskCategory: .coding,
            role: .executor,
            modelID: "qwen3",
            failureCode: .compilationFailure,
            triggerPattern: "missing actor isolation",
            correctiveDirective: "Isolate mutable shared caches inside Swift actors and verify with swift test.",
            executionID: UUID()
        )
        try await store.validateAndPromoteLesson(valid.id, baselineScore: 0.60, holdoutScore: 0.86)

        // Project isolation: proj-beta must NOT see proj-alpha lessons
        let alphaLessons = await store.retrieveLessons(projectID: "proj-alpha", taskCategory: .coding, role: .executor, modelID: "qwen3")
        let betaLessons = await store.retrieveLessons(projectID: "proj-beta", taskCategory: .coding, role: .executor, modelID: "qwen3")
        #expect(alphaLessons.count == 1)
        #expect(betaLessons.isEmpty)

        // Cross-model transfer succeeds only when target held-out improves
        let transferred = try await store.evaluateCrossModelTransfer(
            lessonID: valid.id, targetModelID: "claude-sonnet", targetBaselineScore: 0.72, targetHoldoutScore: 0.89
        )
        #expect(transferred.status == .promoted)
    }

    @Test("Gate 7: Safe prompt promotion and automatic rollback on degradation")
    func testGate7_SafePromptPromotionAndAutomaticRollback() async {
        let store = BehavioralMemoryAndPromptStore()
        let v1 = await store.registerAndPromotePromptVersion(
            projectID: "p-prompt", role: .executor, taskCategory: .coding,
            baseInstruction: "Follow strict schema and run unit tests.",
            appliedLessonIDs: [], baselineScore: 0.70, holdoutScore: 0.84
        )
        #expect(v1.isActivePromoted)

        let v2 = await store.registerAndPromotePromptVersion(
            projectID: "p-prompt", role: .executor, taskCategory: .coding,
            baseInstruction: "Experimental aggressive prompt.",
            appliedLessonIDs: [], baselineScore: 0.84, holdoutScore: 0.90
        )
        #expect(v2.isActivePromoted)

        // Observe regression on v2 -> auto-rolls back to v1
        let outcome = await store.recordPromptExecutionScore(versionID: v2.id, observedScore: 0.61, regressionThreshold: 0.05)
        #expect(outcome.rolledBack)
        #expect(outcome.activeVersion?.id == v1.id)
        #expect(outcome.activeVersion?.isActivePromoted == true)
    }

    @Test("Gate 8: Reproducible isolated historical execution replay")
    func testGate8_ReproducibleHistoricalExecutionReplayIsolated() async throws {
        let dir = try tempDir("gate8")
        let storage = try FleetStorage(location: .directory(dir))
        let engine = HistoricalExecutionReplayEngine(storage: storage)

        let trace = HistoricalExecutionTrace(
            projectID: "p-replay",
            objective: "Implement thread-safe cache",
            taskCategory: .coding,
            workflowPattern: .sequential,
            modelID: "qwen2.5:14b",
            machineID: "macbook",
            promptVersionID: "v1",
            criticModelID: "claude-sonnet",
            behavioralMemoryVersion: 0,
            outputText: "Sequential output",
            qualityScore: 0.62,
            verifiedPass: false,
            latencySeconds: 8.5,
            tokenCount: 1600,
            costUSD: 0.0
        )
        await engine.recordTrace(trace)

        let rep = try await engine.replay(
            traceID: trace.id,
            override: ExecutionReplayOverride(
                modelID: "qwen3-coder-next",
                machineID: "dgx",
                workflowPattern: .plannerExecutorReviewer,
                behavioralMemoryVersion: 2
            )
        ) { _, _ in
            ("Replayed output", 0.91, true, 3.2, 1100, 0.0)
        }
        #expect(rep.isIsolatedFromProduction)
        #expect(rep.qualityDelta > 0.25)
        #expect(rep.latencyDeltaSeconds < 0)

        let cf = CounterfactualEvaluationEngine.fromShadowReplay(
            report: rep, dimension: "model", originalChoice: "qwen2.5:14b", alternativeChoice: "qwen3-coder-next"
        )
        #expect(cf.isObservedResult)

        let est = CounterfactualEvaluationEngine.estimateFromPrior(
            originalTrace: trace, alternativeChoice: "claude-opus", dimension: "model",
            priorExpectedScore: 0.95, priorExpectedLatency: 4.0, priorExpectedCost: 0.12
        )
        #expect(!est.isObservedResult)
    }

    @Test("Gate 10: Independent evaluation gate rejects missing evidence")
    func testGate10_IndependentEvaluationAndMissingEvidenceGate() {
        let engine = EvaluationEngine()
        let rubric = EvaluationRubric(id: "r1", title: "Strict", criteria: [
            RubricCriterion(id: "c1", name: "Correctness", weight: 0.6, minimumPassingScore: 0.75, isNonNegotiableGate: true),
            RubricCriterion(id: "c2", name: "Tests", weight: 0.4, minimumPassingScore: 0.70, isNonNegotiableGate: true)
        ])

        let unverified = engine.evaluate(rubric: rubric, executionOutcome: .completed, evidence: [
            EvaluationEvidence(criterionID: "c1", evaluatorID: "critic", score: 0.95, passed: true, summary: "ok")
        ])
        if case .unverified = unverified.validationState {
            #expect(true)
        } else {
            Issue.record("Expected .unverified when criterion c2 has no evidence")
        }
    }

    @Test("Gate 11: Advanced intelligence (Credit, Curriculum, Consolidation, Drift Detection)")
    func testGate11_AdvancedIntelligenceCreditCounterfactualCurriculumConsolidationDrift() async throws {
        // Credit Assignment
        let credits = AgentCreditAssignmentEngine.evaluateContributions(
            traces: [
                .init(agentID: "w0", role: .executor, modelID: "qwen3", output: "Implemented actor cache and unit tests", quality: 0.92, durationSeconds: 2.0),
                .init(agentID: "w1", role: .executor, modelID: "llama3", output: "Broken code", quality: 0.30, durationSeconds: 5.0, introducedError: true)
            ],
            finalOutput: "Implemented actor cache and unit tests",
            finalScore: 0.90
        )
        #expect(credits[0].netCreditWeight > credits[1].netCreditWeight)
        #expect(credits[1].diagnosticFlag != nil)

        // Curriculum disjoint practice vs held-out
        let curriculum = await AutomaticCurriculumEngine().generateCurriculum(observations: [
            ModelPerformanceObservation(projectID: "p", modelID: "qwen2.5", provider: "ollama", hardware: "macbook", taskCategory: .structuredOutput, quality: 0.50, correctness: 0.50, reliability: 0.60, latencySeconds: 4.0, throughputTokensPerSec: 40, costUSD: 0)
        ])
        #expect(!curriculum.isEmpty)
        #expect(curriculum[0].practiceTasks.allSatisfy { $0.split == .practice })
        #expect(curriculum[0].heldOutTasks.allSatisfy { $0.split == .heldOutEvaluation })

        // Knowledge Consolidation merges duplicates
        let store = BehavioralMemoryAndPromptStore()
        let l1 = try await store.distillCandidateLesson(projectID: "p", taskCategory: .coding, role: .executor, modelID: "m", failureCode: .compilationFailure, triggerPattern: "t1", correctiveDirective: "Always run swift test before completion.", executionID: UUID())
        let l2 = try await store.distillCandidateLesson(projectID: "p", taskCategory: .coding, role: .executor, modelID: "m", failureCode: .compilationFailure, triggerPattern: "t1", correctiveDirective: "Always run swift test before completion.", executionID: UUID())
        try await store.validateAndPromoteLesson(l1.id, baselineScore: 0.6, holdoutScore: 0.8)
        try await store.validateAndPromoteLesson(l2.id, baselineScore: 0.6, holdoutScore: 0.8)
        let cons = await KnowledgeConsolidationEngine.consolidate(store: store, projectID: "p")
        #expect(cons.mergedDuplicatesCount == 1)
        #expect(cons.activeRetainedCount == 1)

        // Learning Drift Detection
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let driftObs = [
            ModelPerformanceObservation(projectID: "p", modelID: "m1", provider: "ollama", hardware: "macbook", quantization: "Q8_0", taskCategory: .coding, quality: 0.90, correctness: 0.90, reliability: 0.95, latencySeconds: 2, throughputTokensPerSec: 80, costUSD: 0, timestamp: t),
            ModelPerformanceObservation(projectID: "p", modelID: "m1", provider: "ollama", hardware: "macbook", quantization: "Q8_0", taskCategory: .coding, quality: 0.89, correctness: 0.89, reliability: 0.95, latencySeconds: 2, throughputTokensPerSec: 80, costUSD: 0, timestamp: t.addingTimeInterval(10)),
            ModelPerformanceObservation(projectID: "p", modelID: "m1", provider: "ollama", hardware: "macbook", quantization: "Q4_K_M", taskCategory: .coding, quality: 0.72, correctness: 0.72, reliability: 0.80, latencySeconds: 2, throughputTokensPerSec: 90, costUSD: 0, timestamp: t.addingTimeInterval(20)),
            ModelPerformanceObservation(projectID: "p", modelID: "m1", provider: "ollama", hardware: "macbook", quantization: "Q4_K_M", taskCategory: .coding, quality: 0.70, correctness: 0.70, reliability: 0.80, latencySeconds: 2, throughputTokensPerSec: 90, costUSD: 0, timestamp: t.addingTimeInterval(30)),
        ]
        let alerts = await LearningDriftDetector().detectDrift(observations: driftObs)
        #expect(alerts.count == 1)
        #expect(alerts.first?.attributedCause == .quantizationChange)
    }
}
