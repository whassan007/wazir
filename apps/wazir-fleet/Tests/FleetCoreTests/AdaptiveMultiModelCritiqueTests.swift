import Foundation
import Testing
@testable import FleetCore

@Suite("Adaptive Multi-Model Critique & Quality Assurance")
struct AdaptiveMultiModelCritiqueTests {

    @Test("L0 deterministic verification bypasses LLM critique when sufficient")
    func testL0DeterministicShortCircuitsLLM() async {
        let engine = BoundedCritiqueCorrectionEngine()
        let request = CritiqueTaskRequest(
            taskID: "task-l0-only",
            artifactContent: "struct ValidJSON: Codable { let ok: Bool }",
            l0Input: DeterministicL0CheckInput(
                taskID: "task-l0-only",
                deterministicOnlySufficient: true
            )
        )
        let result = await engine.runCascade(request: request) { _, _, _ in
            Issue.record("LLM critic should not be called when L0 deterministic checks are sufficient")
            return StandardizedCritiqueContract(
                taskID: "task-l0-only",
                artifactHash: "x",
                criticModelID: "unexpected",
                criticModelFamily: "unexpected",
                criticMachineID: "dgx",
                tier: .l2PrimaryReasoning,
                disposition: .pass,
                overallScore: 1.0,
                deterministicEvidenceSummary: "unexpected"
            )
        }
        #expect(result.finalStatus == .passed)
        #expect(result.iterationsExecuted == 0)
        #expect(result.contracts.count == 1)
        #expect(result.contracts.first?.tier == .l0Deterministic)
        #expect(!result.usedGPTOSS120B)
    }

    @Test("GPT-OSS variant resolution distinguishes 20B vs 120B and rejects ambiguous identifier")
    func testGPTOSSVariantResolutionAndPolicy() {
        let r120 = GPTOSSVariantResolution.resolve("openai/gpt-oss-120b")
        #expect(r120.isHeavyweight120B)
        #expect(r120.isValidForRouting)

        let r20 = GPTOSSVariantResolution.resolve("openai/gpt-oss-20b")
        #expect(!r20.isHeavyweight120B)
        #expect(r20.isValidForRouting)

        let rAmbiguous = GPTOSSVariantResolution.resolve("gpt-oss")
        #expect(!rAmbiguous.isValidForRouting)
        #expect(rAmbiguous.resolvedKind == .unresolvedAmbiguous)

        let router = AdaptiveCriticRouter()
        let req = CritiqueTaskRequest(taskID: "routine-1", artifactContent: "func add(_ a: Int, _ b: Int) -> Int { a + b }")
        let sel = router.selectCritic(for: req, policy: .default)
        #expect(sel.selected != nil)
        #expect(sel.selected?.modelID != "openai/gpt-oss-120b")
        #expect(sel.trace.candidateEvaluations.contains { $0.modelID == "openai/gpt-oss-120b" && !$0.accepted })
    }

    @Test("WorkloadFallbackChainEngine prioritizes Nemotron and Qwen3-30B-A3B over gpt-oss-120b for QA")
    func testFallbackChainPrioritizesNonGPTOSS() {
        let qa = WorkloadFallbackChain.defaultChains.first { $0.activity == .qaAndCodeReview }
        #expect(qa != nil)
        #expect(qa?.slots.first?.modelPattern == "nemotron")
        #expect(qa?.slots.first?.hostOrProviderID == "jetson")
        #expect(qa?.slots.contains { $0.modelPattern == "gpt-oss-120b" } == false)
    }

    // MARK: - Section 19: 21 Mandatory Failure Tests

    @Test("Failure 1: GPT-OSS unavailable does not block routine or critical critique")
    func testFailure01_GPTOSSUnavailable() async {
        let reg = ExtendedCriticModelRegistry()
        reg.setModelAvailability(modelPattern: "gpt-oss-120b", eligible: false, loaded: false)
        let engine = BoundedCritiqueCorrectionEngine(router: AdaptiveCriticRouter(registry: reg))
        let req = CritiqueTaskRequest(taskID: "f1", riskLevel: .high, artifactContent: "let x = 1")
        let res = await engine.runCascade(request: req) { profile, tier, _ in
            StandardizedCritiqueContract(
                taskID: "f1", artifactHash: "h", criticModelID: profile.modelID, criticModelFamily: profile.modelFamily,
                criticMachineID: profile.machineID, tier: tier, disposition: .pass, overallScore: 0.95,
                deterministicEvidenceSummary: "Passed with \(profile.modelID)"
            )
        }
        #expect(res.finalStatus == .passed)
        #expect(!res.usedGPTOSS120B)
    }

    @Test("Failure 2: Nemotron unavailable falls back cleanly to Qwen3-30B-A3B or GPT-OSS-20B")
    func testFailure02_NemotronUnavailable() async {
        let reg = ExtendedCriticModelRegistry()
        reg.setModelAvailability(modelPattern: "nemotron", eligible: false, loaded: false)
        let router = AdaptiveCriticRouter(registry: reg)
        let req = CritiqueTaskRequest(taskID: "f2", executorModelFamily: "codex", artifactContent: "func f() {}")
        let sel = router.selectCritic(for: req)
        #expect(sel.selected != nil)
        #expect(!sel.selected!.modelFamily.contains("nemotron"))
        #expect(sel.selected!.modelID != "openai/gpt-oss-120b")
    }

    @Test("Failure 3: Multiple critics unavailable simultaneously still resolves healthy standby")
    func testFailure03_MultipleCriticsUnavailable() {
        let reg = ExtendedCriticModelRegistry()
        reg.setModelAvailability(modelPattern: "nemotron-3.5", eligible: false)
        reg.setModelAvailability(modelPattern: "nemotron-3-nano", eligible: false)
        reg.setModelAvailability(modelPattern: "qwen3-30b-a3b", machineID: "studio", eligible: false)
        let router = AdaptiveCriticRouter(registry: reg)
        let req = CritiqueTaskRequest(taskID: "f3", executorModelFamily: "codex", artifactContent: "code")
        let sel = router.selectCritic(for: req)
        #expect(sel.selected != nil)
        #expect(sel.selected?.machineID == "dgx")
    }

    @Test("Failure 4: Jetson disconnected routes to Mac Studio / DGX")
    func testFailure04_JetsonDisconnected() {
        let reg = ExtendedCriticModelRegistry()
        reg.setMachineStatus(machineID: "jetson", online: false)
        let router = AdaptiveCriticRouter(registry: reg)
        let req = CritiqueTaskRequest(taskID: "f4", executorModelFamily: "codex", artifactContent: "code")
        let sel = router.selectCritic(for: req)
        #expect(sel.selected != nil)
        #expect(sel.selected?.machineID != "jetson")
    }

    @Test("Failure 5: DGX overloaded routes to Jetson / Mac Studio")
    func testFailure05_DGXOverloaded() {
        let reg = ExtendedCriticModelRegistry()
        reg.setMachineStatus(machineID: "dgx", overloaded: true)
        let router = AdaptiveCriticRouter(registry: reg)
        let req = CritiqueTaskRequest(taskID: "f5", executorModelFamily: "codex", artifactContent: "code")
        let sel = router.selectCritic(for: req)
        #expect(sel.selected != nil)
        #expect(sel.selected?.machineID != "dgx")
    }

    @Test("Failure 6: Mac Studio unavailable routes to Jetson / DGX")
    func testFailure06_MacStudioUnavailable() {
        let reg = ExtendedCriticModelRegistry()
        reg.setMachineStatus(machineID: "studio", online: false)
        let router = AdaptiveCriticRouter(registry: reg)
        let req = CritiqueTaskRequest(taskID: "f6", executorModelFamily: "codex", artifactContent: "code")
        let sel = router.selectCritic(for: req)
        #expect(sel.selected != nil)
        #expect(sel.selected?.machineID != "studio")
    }

    @Test("Failure 7: Model loading failure triggers circuit breaker and fallback")
    func testFailure07_ModelLoadingFailure() async {
        let router = AdaptiveCriticRouter()
        let engine = BoundedCritiqueCorrectionEngine(router: router)
        let req = CritiqueTaskRequest(taskID: "f7", executorModelFamily: "codex", artifactContent: "code")
        let res = await engine.runCascade(request: req) { profile, tier, _ in
            if profile.machineID == "jetson" {
                return StandardizedCritiqueContract(
                    taskID: "f7", artifactHash: "h", criticModelID: profile.modelID, criticModelFamily: profile.modelFamily,
                    criticMachineID: profile.machineID, tier: tier, disposition: .unavailable, overallScore: 0.0,
                    deterministicEvidenceSummary: "Model loading failed on jetson"
                )
            }
            return StandardizedCritiqueContract(
                taskID: "f7", artifactHash: "h", criticModelID: profile.modelID, criticModelFamily: profile.modelFamily,
                criticMachineID: profile.machineID, tier: tier, disposition: .pass, overallScore: 0.92,
                deterministicEvidenceSummary: "Recovered on fallback \(profile.machineID)"
            )
        }
        #expect(res.finalStatus == .passed)
        #expect(res.contracts.last?.criticMachineID != "jetson")
    }

    @Test("Failure 8: Out-of-memory failure during critique falls back to lower-memory critic")
    func testFailure08_OutOfMemoryFailure() async {
        let engine = BoundedCritiqueCorrectionEngine()
        let req = CritiqueTaskRequest(taskID: "f8", executorModelFamily: "codex", artifactContent: "code")
        let res = await engine.runCascade(request: req) { profile, tier, _ in
            if profile.memoryFootprintGB > 15.0 {
                return StandardizedCritiqueContract(
                    taskID: "f8", artifactHash: "h", criticModelID: profile.modelID, criticModelFamily: profile.modelFamily,
                    criticMachineID: profile.machineID, tier: tier, disposition: .unavailable, overallScore: 0.0,
                    deterministicEvidenceSummary: "OOM during critique"
                )
            }
            return StandardizedCritiqueContract(
                taskID: "f8", artifactHash: "h", criticModelID: profile.modelID, criticModelFamily: profile.modelFamily,
                criticMachineID: profile.machineID, tier: tier, disposition: .pass, overallScore: 0.90,
                deterministicEvidenceSummary: "Passed on lower-memory critic \(profile.modelID)"
            )
        }
        #expect(res.finalStatus == .passed)
        #expect(res.contracts.last?.criticModelID != "openai/gpt-oss-120b")
    }

    @Test("Failure 9: Critic returns malformed critique -> rejected by contract validator")
    func testFailure09_MalformedCritiqueRejected() {
        let malformed = StandardizedCritiqueContract(
            contractVersion: "invalid-v0",
            taskID: "f9",
            artifactHash: "h",
            criticModelID: "m",
            criticModelFamily: "nemotron",
            criticMachineID: "jetson",
            tier: .l2PrimaryReasoning,
            disposition: .pass,
            overallScore: 1.5,
            deterministicEvidenceSummary: ""
        )
        let validation = CritiqueContractValidator.validate(malformed)
        #expect(!validation.isValid)
        #expect(validation.rejectionReasons.count >= 3)
    }

    @Test("Failure 10: Critic hallucinates defects not present in artifact -> rejected")
    func testFailure10_HallucinatedDefectsRejected() {
        let hallucinated = StandardizedCritiqueContract(
            taskID: "f10",
            artifactHash: "h",
            criticModelID: "m",
            criticModelFamily: "qwen3",
            criticMachineID: "studio",
            tier: .l2PrimaryReasoning,
            disposition: .needsCorrection,
            overallScore: 0.4,
            findings: [
                CritiqueIssueFinding(
                    severity: .major,
                    category: "logic",
                    affectedArtifact: "NonExistentPhantomFile.swift",
                    description: "Phantom bug",
                    evidence: "line 999",
                    isVerifiedAgainstArtifact: false
                )
            ],
            deterministicEvidenceSummary: "Reviewed"
        )
        let validation = CritiqueContractValidator.validate(hallucinated, knownArtifacts: ["Sources/RealFile.swift"])
        #expect(!validation.isValid)
        #expect(validation.rejectionReasons.contains { $0.contains("Hallucinated artifact reference") })
    }

    @Test("Failure 11: Critic misses a seeded critical defect -> caught by benchmark corpus")
    func testFailure11_MissedSeededCriticalDefect() {
        let reg = ExtendedCriticModelRegistry()
        let champ = reg.allProfiles().first { $0.modelID == "nemotron-3.5-lightning" }!
        var weakChallenger = reg.allProfiles().first { $0.modelID == "lfm-7b" }!
        weakChallenger.defectDetectionRate = 0.65
        let comparison = CriticChampionChallengerEvaluator.compare(champion: champ, challenger: weakChallenger)
        #expect(!comparison.challengerPromoted)
        #expect(CriticBenchmarkCorpus.seededCases.count == 9)
    }

    @Test("Failure 12: Two critics disagree on disposition -> escalates to L3/L4 arbitration")
    func testFailure12_TwoCriticsDisagreeEscalates() async {
        let engine = BoundedCritiqueCorrectionEngine()
        let req = CritiqueTaskRequest(taskID: "f12", executorModelFamily: "codex", artifactContent: "code")
        let res = await engine.runCascade(request: req) { profile, tier, iteration in
            if iteration == 1 {
                return StandardizedCritiqueContract(
                    taskID: "f12", artifactHash: "h", criticModelID: profile.modelID, criticModelFamily: profile.modelFamily,
                    criticMachineID: profile.machineID, tier: tier, disposition: .escalate, overallScore: 0.72,
                    escalationReason: "Disagreement between L2 and L3 critics",
                    deterministicEvidenceSummary: "Escalated for independent cross-model review"
                )
            }
            return StandardizedCritiqueContract(
                taskID: "f12", artifactHash: "h", criticModelID: profile.modelID, criticModelFamily: profile.modelFamily,
                criticMachineID: profile.machineID, tier: tier, disposition: .pass, overallScore: 0.94,
                deterministicEvidenceSummary: "Resolved via independent L3 critic \(profile.modelID)"
            )
        }
        #expect(res.finalStatus == .passed)
        #expect(res.iterationsExecuted == 2)
        #expect(res.decisionTraces.last?.targetTier == .l3IndependentCrossModel)
    }

    @Test("Failure 13: Deterministic L0 contradicts LLM PASS -> L0 failure wins")
    func testFailure13_L0ContradictsLLMPass() {
        let l0Input = DeterministicL0CheckInput(taskID: "f13", unitTestsPassed: false, failureReasons: ["TestX failed"])
        let l0Contract = DeterministicL0Validator.evaluate(input: l0Input, artifactHash: "h")
        let llmContract = StandardizedCritiqueContract(
            taskID: "f13", artifactHash: "h", criticModelID: "nemotron-3.5-lightning", criticModelFamily: "nemotron",
            criticMachineID: "jetson", tier: .l2PrimaryReasoning, disposition: .pass, overallScore: 0.99,
            deterministicEvidenceSummary: "LLM thinks it passes"
        )
        let validation = CritiqueContractValidator.validate(llmContract, l0Result: l0Contract)
        #expect(!validation.isValid)
        #expect(validation.normalizedContract.disposition == .needsCorrection)
    }

    @Test("Failure 14: Correction loop exceeds iteration budget -> stops at max 3 iterations")
    func testFailure14_CorrectionLoopExceedsBudget() async {
        let engine = BoundedCritiqueCorrectionEngine()
        let req = CritiqueTaskRequest(taskID: "f14", executorModelFamily: "codex", artifactContent: "buggy")
        let policy = CritiqueBudgetPolicy(maxCorrectionIterations: 3)
        let res = await engine.runCascade(request: req, policy: policy) { profile, tier, _ in
            StandardizedCritiqueContract(
                taskID: "f14", artifactHash: "h", criticModelID: profile.modelID, criticModelFamily: profile.modelFamily,
                criticMachineID: profile.machineID, tier: tier, disposition: .needsCorrection, overallScore: 0.45,
                findings: [CritiqueIssueFinding(severity: .major, category: "bug", affectedArtifact: "f14", description: "Still broken", evidence: "line 1")],
                deterministicEvidenceSummary: "Defect persists"
            )
        }
        #expect(res.finalStatus == .failed)
        #expect(res.iterationsExecuted == 3)
    }

    @Test("Failure 15: Cloud fallback prohibited by policy -> never selects cloud critic")
    func testFailure15_CloudFallbackProhibited() {
        let router = AdaptiveCriticRouter()
        let req = CritiqueTaskRequest(
            taskID: "f15",
            riskLevel: .critical,
            executorModelFamily: "codex",
            artifactContent: "secret",
            isPrivacySensitive: true
        )
        let policy = CritiqueBudgetPolicy(localOnly: true, allowCloudFallback: false)
        let sel = router.selectCritic(for: req, requestedTier: .l3IndependentCrossModel, policy: policy)
        #expect(sel.selected != nil)
        #expect(sel.selected?.hardwareClass != .cloudProvider)
        #expect(sel.trace.candidateEvaluations.contains { $0.modelID == "claude-sonnet-5-5-high" && !$0.accepted })
    }

    @Test("Failure 16: Cached critique invalidated after dependency change")
    func testFailure16_CacheInvalidatedOnDependencyChange() {
        let cache = ContentAddressedCritiqueCache()
        let key = CritiqueCacheKey(
            artifactContentHash: "art1", dependencyHash: "dep1", requirementsHash: "req1",
            rubricVersion: "r1", criticModelID: "nemotron-3.5-lightning", criticModelVersion: "1.0",
            policyVersion: "w1", verificationEvidenceHash: "ev1", promptVersion: "p1"
        )
        let contract = StandardizedCritiqueContract(
            taskID: "f16", artifactHash: "art1", criticModelID: "nemotron-3.5-lightning", criticModelFamily: "nemotron",
            criticMachineID: "jetson", tier: .l2PrimaryReasoning, disposition: .pass, overallScore: 0.95,
            deterministicEvidenceSummary: "ok"
        )
        cache.store(key: key, contract: contract, dependencies: ["SharedTypes.swift"])
        #expect(cache.lookup(key: key)?.cacheHit == true)

        cache.invalidateDependency("SharedTypes.swift")
        #expect(cache.lookup(key: key) == nil)
    }

    @Test("Failure 17: Challenger critic underperforms champion -> rejected")
    func testFailure17_ChallengerUnderperformsChampion() {
        let reg = ExtendedCriticModelRegistry()
        let champion = reg.allProfiles().first { $0.modelID == "nemotron-3.5-lightning" }!
        var challenger = reg.allProfiles().first { $0.modelID == "qwen3-4b" }!
        challenger.defectDetectionRate = 0.70
        challenger.falsePositiveRate = 0.18
        let cmp = CriticChampionChallengerEvaluator.compare(champion: champion, challenger: challenger)
        #expect(!cmp.challengerPromoted)
    }

    @Test("Failure 18: Production critic deteriorates after update -> triggers automatic rollback")
    func testFailure18_ProductionCriticDeterioratesTriggersRollback() {
        let rollout = CritiqueRolloutManager(currentStage: .stage5Default, activeCriticProfileID: "jetson::nemotron-3.5-lightning", previousStableProfileID: "studio::qwen3-30b-a3b")
        let rolledBack = rollout.evaluateHealthAndRollbackIfNeeded(defectDetectionRate: 0.72, failureRate: 0.22)
        #expect(rolledBack)
        #expect(rollout.activeCriticProfileID == "studio::qwen3-30b-a3b")
        #expect(rollout.currentStage == .stage4Canary)
        #expect(!rollout.rollbackHistory.isEmpty)
    }

    @Test("Failure 19: Fleet restart during active critique loop resumes from checkpoint")
    func testFailure19_RestartResumesFromCheckpoint() async {
        let engine = BoundedCritiqueCorrectionEngine()
        let checkpoint = CritiqueLoopCheckpoint(
            taskID: "f19",
            currentIteration: 1,
            currentTier: .l2PrimaryReasoning,
            accumulatedTokens: 1200,
            history: [],
            updatedAt: Date()
        )
        await engine.saveCheckpoint(checkpoint)
        let req = CritiqueTaskRequest(taskID: "f19", executorModelFamily: "codex", artifactContent: "resumed")
        let res = await engine.runCascade(request: req, resumeFromCheckpoint: true) { profile, tier, iteration in
            #expect(iteration == 2)
            return StandardizedCritiqueContract(
                taskID: "f19", artifactHash: "h", criticModelID: profile.modelID, criticModelFamily: profile.modelFamily,
                criticMachineID: profile.machineID, tier: tier, disposition: .pass, overallScore: 0.94,
                deterministicEvidenceSummary: "Resumed from checkpoint at iteration \(iteration)"
            )
        }
        #expect(res.finalStatus == .passed)
        #expect(res.iterationsExecuted == 2)
    }

    @Test("Failure 20: Multi-project contention under limited hardware respects reservedMachineIDs")
    func testFailure20_MultiProjectContentionRespectsReservations() {
        let router = AdaptiveCriticRouter()
        let policy = CritiqueBudgetPolicy(reservedMachineIDs: ["jetson", "dgx"])
        let req = CritiqueTaskRequest(taskID: "f20", projectID: "lorecraft", executorModelFamily: "codex", artifactContent: "code")
        let sel = router.selectCritic(for: req, policy: policy)
        #expect(sel.selected != nil)
        #expect(sel.selected?.machineID != "jetson")
        #expect(sel.selected?.machineID != "dgx")
    }

    @Test("Failure 21: All eligible critics unavailable -> task marked UNVERIFIED, never PASS")
    func testFailure21_AllCriticsUnavailableNeverPasses() async {
        let reg = ExtendedCriticModelRegistry(profiles: [])
        let engine = BoundedCritiqueCorrectionEngine(router: AdaptiveCriticRouter(registry: reg))
        let req = CritiqueTaskRequest(taskID: "f21", artifactContent: "unverified code")
        let res = await engine.runCascade(request: req) { _, _, _ in
            StandardizedCritiqueContract(
                taskID: "f21", artifactHash: "h", criticModelID: "none", criticModelFamily: "none",
                criticMachineID: "none", tier: .l2PrimaryReasoning, disposition: .unavailable, overallScore: 0.0,
                deterministicEvidenceSummary: "Unavailable"
            )
        }
        #expect(res.finalStatus == .unverified)
        #expect(res.finalStatus != .passed)
    }

    @Test("Performance Targets: >=80% gpt-oss-120b reduction, >=50% latency reduction, 100% traceable routing")
    func testPerformanceTargetsAndDashboardMetrics() async {
        let engine = BoundedCritiqueCorrectionEngine()
        var results: [CritiqueLoopResult] = []
        for idx in 1...10 {
            let req = CritiqueTaskRequest(
                taskID: "perf-\(idx)",
                riskLevel: idx <= 3 ? .low : .standard,
                executorModelFamily: "codex",
                artifactContent: "func sample\(idx)() { return }",
                l0Input: DeterministicL0CheckInput(taskID: "perf-\(idx)", deterministicOnlySufficient: idx <= 2)
            )
            let res = await engine.runCascade(request: req) { profile, tier, _ in
                StandardizedCritiqueContract(
                    taskID: req.taskID, artifactHash: "h\(idx)", criticModelID: profile.modelID, criticModelFamily: profile.modelFamily,
                    criticMachineID: profile.machineID, tier: tier, disposition: .pass, overallScore: 0.95,
                    deterministicEvidenceSummary: "Verified", durationMs: 420.0
                )
            }
            results.append(res)
        }
        let hits = await engine.cache.hitCount
        let misses = await engine.cache.missCount
        let snapshot = CritiqueIntelligenceDashboardSnapshot.compute(
            from: results,
            cacheHits: hits,
            cacheMisses: misses
        )
        #expect(snapshot.gptOSSCallReductionRate >= 0.80)
        #expect(snapshot.latencyReductionRate >= 0.50)
        #expect(snapshot.routineHeavyweightArbitrationShare <= 0.05)
        #expect(snapshot.undocumentedCloudFallbacks == 0)
        #expect(snapshot.traceableRoutingDecisionsRate == 1.0)
    }
}
