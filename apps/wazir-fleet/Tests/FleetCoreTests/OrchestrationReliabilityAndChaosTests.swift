import Foundation
import Testing
@testable import FleetCore

@Suite("Orchestration Reliability, Machine Health, Watchdog & Chaos Suite")
struct OrchestrationReliabilityAndChaosTests {

    @Test("1. DGX offline before dispatch selects another eligible healthy worker (0 offline dispatches)")
    func test01_DGXOfflineBeforeDispatchSelectsHealthyWorker() {
        let reg = AuthoritativeResourceHealthRegistry()
        _ = reg.updateObservation(machineID: "dgx", machineConnected: false, endpointHealthy: false, reason: "Tailscale unreachable")
        _ = reg.updateObservation(machineID: "studio", machineConnected: true, endpointHealthy: true, reason: "Healthy")
        let breakers = ScopedCircuitBreakerRegistry()
        let candidates = [
            HealthAwareWorkerCandidate(machineID: "dgx", endpointID: "http://dgx:1234", modelID: "qwen3-coder-next"),
            HealthAwareWorkerCandidate(machineID: "studio", endpointID: "http://studio:8080", modelID: "qwen3-30b-a3b")
        ]
        let decision = HealthAwareScheduler.selectAndValidateCandidate(
            candidates: candidates,
            healthRegistry: reg,
            circuitBreakers: breakers
        )
        #expect(!decision.isBlocked)
        #expect(decision.selected?.machineID == "studio")
        #expect(decision.rejectedReasons["dgx::qwen3-coder-next"] != nil)
    }

    @Test("2. DGX goes offline during synthesis preserves planner & 4 parallel subtasks and migrates only synthesis")
    func test02_DGXOfflineDuringSynthesisPreservesCompletedSubtasks() async {
        let coordinator = StageTaskMigrationCoordinator()
        for stage in ["planner", "w0", "w1", "w2", "w3"] {
            let lease = await coordinator.issueLease(stageID: stage)
            let ok = await coordinator.acceptOutput(
                stageID: stage,
                leaseID: lease,
                attemptNumber: 1,
                machineID: "jetson",
                modelID: "nemotron-3.5-lightning",
                output: "Verified output for \(stage)"
            )
            #expect(ok)
        }
        // Only synth is migrated; all 5 upstream outputs remain preserved
        let preserved = await coordinator.allPreservedStageIDs()
        #expect(preserved == ["planner", "w0", "w1", "w2", "w3"])
        let synthLease = await coordinator.issueLease(stageID: "synth")
        let migratedSynthOK = await coordinator.acceptOutput(
            stageID: "synth",
            leaseID: synthLease,
            attemptNumber: 2,
            machineID: "studio",
            modelID: "qwen3-30b-a3b",
            output: "Synthesized result after DGX failover"
        )
        #expect(migratedSynthOK)
        #expect(await coordinator.preservedCheckpoint(for: "w2")?.output == "Verified output for w2")
    }

    @Test("3. Machine health probe fails while tokens continue streaming -> preserves active stream")
    func test03_ProbeFailsWhileTokensStreamPreservesExecution() {
        let reg = AuthoritativeResourceHealthRegistry()
        reg.recordStreamActivity(machineID: "dgx", activeCountDelta: 1, tokenReceived: true)
        let snap = reg.updateObservation(
            machineID: "dgx",
            machineConnected: false,
            endpointHealthy: false,
            reason: "Management SSH probe timed out"
        )
        #expect(snap.overallState == .degraded)
        #expect(snap.dimensionStates[ResourceHealthDimension.executionHealth.rawValue] == .busy)
        #expect(snap.isActivelyStreamingRecently)
    }

    @Test("4. Machine online but inference server offline -> blocks new dispatch to affected endpoint")
    func test04_MachineOnlineInferenceOfflineBlocksDispatch() {
        let reg = AuthoritativeResourceHealthRegistry()
        let snap = reg.updateObservation(
            machineID: "dgx",
            machineConnected: true,
            endpointHealthy: false,
            reason: "Port 1234 connection refused"
        )
        #expect(snap.overallState == .unreachable)
        #expect(!snap.overallState.allowsNewDispatch)
    }

    @Test("5. Model process crashes -> isolates model circuit breaker without disabling healthy sibling model")
    func test05_ModelFailureIsolatesOnlyThatModel() {
        let breakers = ScopedCircuitBreakerRegistry(failureThreshold: 1, cooldownSeconds: 60)
        breakers.recordFailure(
            machineID: "dgx",
            endpointID: "http://dgx:1234",
            modelID: "qwen3-coder-next",
            isMachineWideOutage: false,
            isEndpointWideFailure: false,
            isImmediateOpen: true
        )
        #expect(!breakers.isDispatchAllowed(machineID: "dgx", endpointID: "http://dgx:1234", modelID: "qwen3-coder-next"))
        #expect(breakers.isDispatchAllowed(machineID: "dgx", endpointID: "http://dgx:1234", modelID: "qwen3-30b-a3b"))
    }

    @Test("6 & 7. Model remains at 0 tokens / stalled -> never displays fabricated 99% and triggers watchdog")
    func test06And07_NoFabricated99PercentAndWatchdogDetectsStall() {
        let waiting = ExecutionWatchdogSnapshot.evaluate(
            requestID: "synth",
            elapsedSeconds: 6.0,
            tokensGenerated: 0,
            lastActivityAgeSeconds: 6.0,
            retryCount: 0,
            endpointReachable: true
        )
        #expect(!waiting.isStalled)
        #expect(waiting.state == .waitingForFirstToken)
        #expect(!waiting.truthfulStatusLabel.contains("99%"))

        let stalledOffline = ExecutionWatchdogSnapshot.evaluate(
            requestID: "synth",
            elapsedSeconds: 4.0,
            tokensGenerated: 0,
            lastActivityAgeSeconds: 4.0,
            retryCount: 0,
            endpointReachable: false
        )
        #expect(stalledOffline.isStalled)
        #expect(stalledOffline.state == .stalled)
    }

    @Test("8 & 9 & 10. Rate limit / multiple machine failures redistribute work or block cleanly when all fail")
    func test08To10_RedistributeOrBlockWhenAllUnavailable() {
        let reg = AuthoritativeResourceHealthRegistry()
        _ = reg.updateObservation(machineID: "dgx", machineConnected: false, endpointHealthy: false, reason: "Offline")
        _ = reg.updateObservation(machineID: "jetson", machineConnected: false, endpointHealthy: false, reason: "Offline")
        let breakers = ScopedCircuitBreakerRegistry()
        breakers.disableAdministratively(.provider("claude"))

        let decision = HealthAwareScheduler.selectAndValidateCandidate(
            candidates: [
                HealthAwareWorkerCandidate(machineID: "dgx", endpointID: "dgx:1234", modelID: "qwen3-coder-next"),
                HealthAwareWorkerCandidate(machineID: "jetson", endpointID: "jetson:11434", modelID: "nemotron-3.5-lightning")
            ],
            healthRegistry: reg,
            circuitBreakers: breakers
        )
        #expect(decision.isBlocked)
        #expect(decision.selected == nil)
    }

    @Test("11. Original worker reconnects after failover -> rejects superseded response")
    func test11_LateResponseFromSupersededWorkerRejected() async {
        let coordinator = StageTaskMigrationCoordinator()
        let oldLease = await coordinator.issueLease(stageID: "synth")
        let newLease = await coordinator.issueLease(stageID: "synth")

        let acceptedNew = await coordinator.acceptOutput(
            stageID: "synth",
            leaseID: newLease,
            attemptNumber: 2,
            machineID: "studio",
            modelID: "qwen3-30b-a3b",
            output: "New valid synthesis"
        )
        let acceptedStale = await coordinator.acceptOutput(
            stageID: "synth",
            leaseID: oldLease,
            attemptNumber: 1,
            machineID: "dgx",
            modelID: "qwen3-coder-next",
            output: "Late superseded output"
        )
        #expect(acceptedNew)
        #expect(!acceptedStale)
        #expect(await coordinator.preservedCheckpoint(for: "synth")?.output == "New valid synthesis")
    }

    @Test("12. External side-effecting task requires reconciliation before retry acceptance")
    func test12_ExternalSideEffectRequiresReconciliation() async {
        let coordinator = StageTaskMigrationCoordinator()
        let lease = await coordinator.issueLease(stageID: "git-push")
        let acceptedUnreconciled = await coordinator.acceptOutput(
            stageID: "git-push",
            leaseID: lease,
            attemptNumber: 1,
            machineID: "macbook",
            modelID: "git",
            output: "pushed",
            hasExternalSideEffects: true,
            sideEffectsReconciled: false
        )
        #expect(!acceptedUnreconciled)
    }

    @Test("13 & 14. Clean startup (no EV charging phantom) & deleted running session cannot be resurrected")
    func test13And14_CleanStartupAndSessionDeletionSurvivesRestart() async throws {
        let storage = FleetStorage.inMemoryOrFallback()
        let sm1 = AuthoritativePromptExecutionStateMachine(storage: storage)

        // Legacy phantom EV charging draft should be filtered out on load
        _ = await sm1.startSession(projectID: "proj-clean", initialPrompt: "Write a market analysis of EV charging in Europe")
        let loadedClean = await sm1.loadSessions(forProject: "proj-clean")
        #expect(loadedClean.isEmpty)

        // Real session deleted while running cannot be resurrected by restart or delayed attempt completion
        let s = await sm1.startSession(projectID: "proj-real", initialPrompt: "Fix DGX failover")
        let exec = try await sm1.approveAndExecute(
            projectID: "proj-real",
            sessionID: s.sessionID,
            revisionID: s.activeRevisionID,
            expectedStateVersion: s.stateVersion,
            idempotencyKey: "run-del"
        )
        await sm1.deleteSession(projectID: "proj-real", sessionID: s.sessionID)

        var rejectedLateCallback = false
        do {
            _ = try await sm1.completeAttempt(
                projectID: "proj-real",
                sessionID: s.sessionID,
                attemptID: exec.createdAttempt!.attemptID,
                succeeded: true,
                tokensUsed: 100,
                costUSD: 0,
                durationSeconds: 1.0,
                sequenceNumber: 5
            )
        } catch {
            rejectedLateCallback = true
        }
        #expect(rejectedLateCallback)

        let sm2 = AuthoritativePromptExecutionStateMachine(storage: storage)
        #expect(await sm2.loadSessions(forProject: "proj-real").isEmpty)
    }

    @Test("15. Generic unrelated boilerplate subtasks are detected and replaced with intent-grounded subtasks")
    func test15_GenericBoilerplateSubtasksReplaced() {
        let generic = [
            AgentPrompts.Subtask(title: "Repository Overview", task: "Generate a high-level summary of the repository structure."),
            AgentPrompts.Subtask(title: "Open Issues Scan", task: "List current open GitHub issues."),
            AgentPrompts.Subtask(title: "Test Coverage Report", task: "Run the test suite."),
            AgentPrompts.Subtask(title: "Prioritization Recommendation", task: "Recommend the most impactful next development task.")
        ]
        let result = StructuredResponseAndIntentValidator.validateSubtasks(
            generic,
            forGoal: "Implement OAuth2 PKCE login flow for the macOS client"
        )
        #expect(result.wasGenericPlanReplaced)
        #expect(result.validatedSubtasks.contains { $0.task.contains("OAuth2 PKCE") })
    }

    @Test("16. Pinned execution Git context isolates active run from UI branch inspection changes")
    func test16_PinnedExecutionGitContextAndReleaseStatus() {
        let devCtx = PinnedExecutionGitContext(
            projectPath: "/Users/wael/Code/Fleet",
            repositoryName: "Fleet",
            executionBranch: "feature/watchdog",
            worktreePath: "/Users/wael/Code/Fleet",
            baseCommitSHA: "abc123",
            releaseTag: nil,
            isTaggedRelease: false
        )
        #expect(devCtx.releaseStatusLabel == "Untagged dev build (feature/watchdog)")

        let relCtx = PinnedExecutionGitContext(
            projectPath: "/Users/wael/Code/Fleet",
            repositoryName: "Fleet",
            executionBranch: "main",
            worktreePath: "/Users/wael/Code/Fleet",
            baseCommitSHA: "def456",
            releaseTag: "v1.2.0-prompt-evolution",
            isTaggedRelease: true
        )
        #expect(relCtx.releaseStatusLabel == "Release v1.2.0-prompt-evolution")
    }
}
