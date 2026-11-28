import Foundation
import Testing
@testable import FleetCore

@Suite("Fleet Meta-Orchestration Studio v2.0 Acceptance")
struct MetaOrchestrationStudioV2Tests {

    @Test("9 independent policy dimensions, 17 mission states, active mode transition versioning & finite budget validation")
    func testDimensionsModeTransitionAndSchemaValidation() async throws {
        let dims = MissionPolicyDimensions()
        #expect(dims.learningGovernanceMode == .observeOnly)
        #expect(MissionLifecycleState.allCases.count == 17)
        #expect(StudioVisualNodeState.allCases.count == 14)

        var badBudget = MissionConfiguration()
        badBudget.limits.enforceResourceBudgets = true
        badBudget.limits.maxCostUSD = 0
        #expect(!badBudget.validate().isEmpty)

        let manager = MissionManager()
        let m = try await manager.createMission(configuration: MissionConfiguration(mode: .planning, autonomy: .a1))
        let _ = try await manager.transition(m.id, to: .degraded)

        // Increasing authority without approval must fail
        await #expect(throws: FleetError.self) {
            _ = try await manager.changeModeDuringActiveMission(
                missionID: m.id, newMode: .execution, newAutonomy: .a3,
                checkpointID: "cp-1", approvedBy: nil, reason: "Escalate"
            )
        }

        // Approved transition creates v2 and preserves history
        let updated = try await manager.changeModeDuringActiveMission(
            missionID: m.id, newMode: .execution, newAutonomy: .a3,
            checkpointID: "cp-1", approvedBy: "operator", reason: "Plan approved"
        )
        #expect(updated.currentVersion == 2)
        #expect(updated.configuration.mode == .execution)
        #expect(await manager.versions(for: m.id).count == 2)
    }

    @Test("14 failure categories, 10-level escalation ladder, correlated multi-model pause & dead-letter handling")
    func testFailureOntologyEscalationLadderAndDeadLetter() async {
        #expect(StudioV2FailureCategory.allCases.count == 14)
        #expect(RecoveryEscalationLevel.allCases.count == 10)

        let ladder = EscalationLadderCoordinator()
        // Unverified external side effect cannot be retried
        let sideEffect = await ladder.diagnoseAndEscalate(
            missionID: UUID(), taskID: "t-ext", category: .tool,
            modelID: "m1", sharedContextKey: "git-push", attemptNumber: 1, maxRetries: 2,
            hasUnverifiedExternalSideEffect: true, preservedSiblingArtifacts: ["verified-a"]
        )
        #expect(!sideEffect.shouldRetry)
        #expect(sideEffect.sentToDeadLetter)
        #expect(sideEffect.level == .level9EscalateToHumanReview)

        // Correlated multi-model failure pauses branch and escalates to L6-L8
        _ = await ladder.diagnoseAndEscalate(
            missionID: UUID(), taskID: "t-corr", category: .architecture,
            modelID: "model-a", sharedContextKey: "ctx-1", attemptNumber: 1, maxRetries: 2,
            hasUnverifiedExternalSideEffect: false
        )
        let d2 = await ladder.diagnoseAndEscalate(
            missionID: UUID(), taskID: "t-corr", category: .architecture,
            modelID: "model-b", sharedContextKey: "ctx-1", attemptNumber: 1, maxRetries: 2,
            hasUnverifiedExternalSideEffect: false
        )
        #expect(d2.branchPaused)
        #expect(d2.level >= .level6SubstitutePattern)
        #expect(!d2.shouldRetry)
    }

    @Test("Learning governance (6 modes), Champion/Challenger promotion, circular validation guard & Behavioral Memory isolation")
    func testPolicyLaboratoryAndBehavioralMemory() async throws {
        #expect(LearningGovernanceMode.allCases.count == 6)
        let lab = PolicyLaboratoryEngine(initialMode: .observeOnly)
        let exp = ChampionChallengerExperiment(
            championPolicyID: "policy.routing.default.v1",
            challengerPolicyID: "policy.routing.v2",
            authorAgentID: "agent-a",
            evaluatorAgentID: "agent-b",
            applicableTaskCategories: [.coding],
            championScore: 0.80,
            challengerScore: 0.92,
            sampleSize: 6,
            uncertainty: 0.04,
            knownLimitations: "None",
            regressionPassed: true,
            previousPolicyID: "policy.routing.default.v1",
            rollbackProcedure: "Restore v1",
            approvedBy: "operator"
        )

        // Blocked under observe_only
        await #expect(throws: FleetError.self) {
            _ = try await lab.evaluateAndPromote(exp)
        }

        await lab.setGovernanceMode(.approvedAdaptive)

        // Circular self-validation rejected
        var selfEval = exp
        selfEval.evaluatorAgentID = "agent-a"
        await #expect(throws: FleetError.self) {
            _ = try await lab.evaluateAndPromote(selfEval)
        }

        let promoted = try await lab.evaluateAndPromote(exp)
        #expect(promoted.promoted)
        #expect(await lab.currentActivePolicyID() == "policy.routing.v2")
        let rolledBack = try await lab.rollbackToPreviousPolicy()
        #expect(rolledBack == "policy.routing.default.v1")

        // Behavioral Memory cross-project isolation
        let mem = BehavioralMemoryStore()
        await mem.store(BehavioralMemoryLesson(projectID: "lorecraft", summary: "Private lesson", evidenceRef: "ev-1", confidence: 0.9, validationState: .validatedPass, allowCrossProjectTransfer: false))
        await mem.store(BehavioralMemoryLesson(projectID: "lorecraft", summary: "Shared lesson", evidenceRef: "ev-2", confidence: 0.95, validationState: .validatedPass, allowCrossProjectTransfer: true))
        let fleetVisible = await mem.query(forProjectID: "fleet")
        #expect(fleetVisible.count == 1)
        #expect(fleetVisible.first?.summary == "Shared lesson")
    }

    @Test("Concurrent Mission Coordinator, Multi-Objective Pareto Optimizer & all 17 v2.0 Mandatory Demos")
    func testConcurrentMissionsParetoAndAll17V2Demos() async throws {
        let coord = ConcurrentMissionCoordinator()
        let exhaustedID = UUID()
        await coord.markBudgetExhausted(exhaustedID)
        await #expect(throws: FleetError.self) {
            _ = try await coord.admit(ConcurrentMissionDescriptor(
                id: UUID(), projectID: "fleet", objective: "Bypass",
                fileOwnershipScope: ["A.swift"], allocatedHardwareIDs: ["dgx"],
                parentExhaustedMissionID: exhaustedID
            ))
        }

        let optimizer = MultiObjectiveParetoOptimizer()
        let frontier = optimizer.paretoFrontier(from: [
            MultiObjectiveCandidateScore(id: "fast-cheap", quality: 0.85, latencySeconds: 2.0, throughputTokensPerSec: 90, costUSD: 0.01, memoryMB: 8000, reliability: 0.95, mandatoryRequirementsPassed: true),
            MultiObjectiveCandidateScore(id: "dominated", quality: 0.80, latencySeconds: 5.0, throughputTokensPerSec: 50, costUSD: 0.05, memoryMB: 12000, reliability: 0.90, mandatoryRequirementsPassed: true),
            MultiObjectiveCandidateScore(id: "failed-gate", quality: 0.99, latencySeconds: 1.0, throughputTokensPerSec: 120, costUSD: 0.00, memoryMB: 4000, reliability: 0.99, mandatoryRequirementsPassed: false),
        ])
        #expect(frontier.map(\.id) == ["fast-cheap"])

        let runtime = ControlPlaneRuntime()
        let v2Demos = try await runtime.demoRunner.runAllV2Demos()
        #expect(v2Demos.count == 17)
        for d in v2Demos {
            #expect(d.succeeded, "V2 Demo \(d.demoCode) failed: \(d.summary)")
        }
    }
}
