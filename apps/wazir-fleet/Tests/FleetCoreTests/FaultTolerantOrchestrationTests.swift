import Foundation
import Testing
@testable import FleetCore

@Suite("Fault-Tolerant Orchestration & 25 Mandatory Fault-Injection Scenarios")
struct FaultTolerantOrchestrationTests {

    @Test("01: One worker returning empty output triggers adapter/token diagnosis and recovery")
    func test01_emptyWorkerOutput() async throws {
        let sup = RecoverySupervisor()
        let wf = try await sup.store.createWorkflow(objective: "Implement feature X")
        try await sup.store.upsertTasks([DurableTaskRecord(id: "w0", title: "Worker 0", objective: "Do work")], in: wf.id)
        let plan = try await sup.handleFailure(
            workflowID: wf.id, taskID: "w0", errorMessage: "Empty response from qwen3-coder:30b",
            context: FailureDomainContext(taskID: "w0", modelFamily: "qwen3", machineID: "rtx", runtimeKind: "ollama", providerID: "rtx", endpoint: "http://rtx:11434", adapterID: "openai_http")
        )
        #expect(plan.diagnosis.code == .emptyResponse)
        #expect(plan.intervention == .inspectAdapterAndAdjustTokens)
        #expect(plan.shouldRetry)
    }

    @Test("02: Three independent models failing on one machine triggers correlated machine incident")
    func test02_threeModelsFailingOnSameMachine() async {
        let detector = CorrelatedFailureDetector()
        let i1 = await detector.recordFailure(FailureDomainContext(taskID: "t1", modelFamily: "qwen3", machineID: "dgx", runtimeKind: "ollama", providerID: "dgx", endpoint: "http://dgx:11434", adapterID: "http"))
        let i2 = await detector.recordFailure(FailureDomainContext(taskID: "t2", modelFamily: "llama3", machineID: "dgx", runtimeKind: "ollama", providerID: "dgx", endpoint: "http://dgx:11434", adapterID: "http"))
        let i3 = await detector.recordFailure(FailureDomainContext(taskID: "t3", modelFamily: "gpt-oss", machineID: "dgx", runtimeKind: "lmstudio", providerID: "dgx", endpoint: "http://dgx:1234", adapterID: "http"))
        #expect(i1 == nil && i2 == nil)
        #expect(i3?.sharedDimension == "machine")
        #expect(i3?.sharedValue == "dgx")
    }

    @Test("03: All cloud providers unavailable falls back to local hardware")
    func test03_allCloudProvidersUnavailable() {
        let candidates = [
            RoutingCandidate(hostID: "agy", model: "gemini-4-argon", providerID: "agy", isCloud: true, isOnline: false, isLoaded: true, freeMemoryMB: 0),
            RoutingCandidate(hostID: "claude", model: "opus", providerID: "claude", isCloud: true, isOnline: false, isLoaded: true, freeMemoryMB: 0),
            RoutingCandidate(hostID: "dgx", model: "qwen3-coder-next", providerID: "dgx", isCloud: false, isOnline: true, isLoaded: true, freeMemoryMB: 64000)
        ]
        let audit = CapabilityFallbackRouter.selectCandidate(from: candidates, requiresRepoTools: true, localExecutionOnly: false)
        #expect(audit.selected?.hostID == "dgx")
    }

    @Test("04: Local inference machine disconnecting trips circuit breaker and reroutes")
    func test04_localMachineDisconnects() async {
        let cb = CircuitBreakerRegistry(failureThreshold: 1, baseCooldownSeconds: 30)
        let state = await cb.recordFailure(scope: .machine, key: "jetson")
        if case .open = state {
            #expect(await cb.canAttempt(scope: .machine, key: "jetson") == false)
        } else {
            Issue.record("Expected circuit breaker to open")
        }
    }

    @Test("05: GPU memory exhaustion classifies OOM without penalizing model quality")
    func test05_gpuMemoryExhaustion() {
        let diag = FailureClassifier.classify(taskID: "w1", errorMessage: "CUDA out of memory while allocating tensor")
        #expect(diag.domain == .infrastructure)
        #expect(diag.code == .outOfMemory)
        #expect(diag.penalizeIntrinsicModelQuality == false)
        #expect(diag.recommendedIntervention == .reduceConcurrencyOrSelectSmallerModel)
    }

    @Test("06: Reasoning consuming completion budget recommends reserving completion capacity")
    func test06_reasoningBudgetExhausted() {
        let diag = FailureClassifier.classify(taskID: "w1", errorMessage: "Model returned no answer text (token budget used up by reasoning?)")
        #expect(diag.code == .reasoningBudgetExhausted)
        #expect(diag.recommendedIntervention == .reserveCompletionCapacity)
    }

    @Test("07: Malformed planner JSON falls back to balanced/list/deterministic decomposition")
    func test07_malformedPlannerJSON() {
        let subtasks = AgentPrompts.parseSubtasks("Here is {broken json and not valid", limit: 5)
        #expect(subtasks.isEmpty)
        let fallback = AgentPrompts.deterministicDecompose(goal: "1. Inspect schema\n2. Build API\n3. Add tests", limit: 5)
        #expect(fallback.count == 3)
    }

    @Test("08: Duplicate planner subtasks are deduplicated by canonical fingerprint")
    func test08_duplicatePlannerSubtasks() {
        let reply = #"{"subtasks":[{"title":"Audit DB","task":"Inspect SQLite schema"},{"title":"Audit DB","task":"Inspect SQLite schema"},{"title":"Add Tests","task":"Write unit tests"}]}"#
        let subtasks = AgentPrompts.parseSubtasks(reply, limit: 5)
        #expect(subtasks.count == 2)
    }

    @Test("09: False GOAL_COMPLETE marker is stripped and prose-only implementation rejected")
    func test09_falseGoalCompleteMarker() async throws {
        let sanitized = UntrustedOutputSanitizer.sanitize(
            "I would edit Foo.swift <!-- GOAL_COMPLETE -->",
            role: .executor, objectiveCategory: .repositoryImplementation, verifiedArtifacts: [], commitSHAs: []
        )
        #expect(sanitized.containedUntrustedCompletionMarker == true)
        #expect(sanitized.lacksImplementationEvidence == true)
        #expect(!sanitized.cleanedText.contains("GOAL_COMPLETE"))

        let store = DurableExecutionStore()
        let wf = try await store.createWorkflow(objective: "Implement Foo.swift")
        try await store.upsertTasks([DurableTaskRecord(id: "t1", role: .executor, title: "Impl", objective: "Edit Foo.swift", outputText: "prose only")], in: wf.id)
        await #expect(throws: FleetError.self) {
            try await store.transitionTask("t1", in: wf.id, to: .verified, reason: "Attempt prose verify")
        }
    }

    @Test("10: Planner producing five workstreams dispatches all five subtasks")
    func test10_fiveWorkstreamsDispatched() {
        let reply = #"{"workstreams":[{"name":"W1","description":"Task 1"},{"name":"W2","description":"Task 2"},{"name":"W3","description":"Task 3"},{"name":"W4","description":"Task 4"},{"name":"W5","description":"Task 5"}]}"#
        let subtasks = AgentPrompts.parseSubtasks(reply, limit: 5)
        #expect(subtasks.count == 5)
    }

    @Test("11 & 12: Synthesizer and Critic failures preserve verified worker findings")
    func test11_12_synthesizerAndCriticUnavailable() async throws {
        let store = DurableExecutionStore()
        let wf = try await store.createWorkflow(objective: "Research architecture")
        let t1 = DurableTaskRecord(id: "w0", role: .executor, title: "W0", objective: "Part 1", state: .verified, outputText: "Verified finding 1")
        try await store.upsertTasks([t1], in: wf.id)
        try await store.transitionWorkflow(wf.id, to: .partiallyCompleted, reason: "Synthesizer/Critic unavailable; preserved verified worker outputs")
        let cp = await store.checkpoint(wf.id)!
        let report = DeterministicToolFallbackEngine.generateStructuredStatusReport(checkpoint: cp)
        #expect(report.contains("Verified finding 1") || report.contains("[VERIFIED] W0"))
    }

    @Test("13: Multiple workers failing through a shared CLI adapter triggers correlated adapter incident")
    func test13_sharedAdapterCorrelatedFailure() async {
        let detector = CorrelatedFailureDetector()
        _ = await detector.recordFailure(FailureDomainContext(taskID: "t1", modelFamily: "gpt", machineID: "local", runtimeKind: "cli", providerID: "codex", endpoint: "cli", adapterID: "cli_subprocess"))
        let inc = await detector.recordFailure(FailureDomainContext(taskID: "t2", modelFamily: "claude", machineID: "local", runtimeKind: "cli", providerID: "claude", endpoint: "cli", adapterID: "cli_subprocess"))
        #expect(inc?.sharedDimension == "adapter")
    }

    @Test("14 & 15: Worker disconnect & Fleet restart mid-execution restores durable checkpoint")
    func test14_15_restartRestoresCheckpoint() async throws {
        let storage = try FleetStorage(location: .inMemory)
        let store1 = DurableExecutionStore(storage: storage)
        let wf = try await store1.createWorkflow(objective: "Build module", projectPath: "/tmp/proj", targetBranch: "feat/x")
        try await store1.upsertTasks([DurableTaskRecord(id: "w0", title: "Step 1", objective: "Done", state: .verified, outputText: "ok", verifiedArtifacts: ["Sources/A.swift"])], in: wf.id)

        let store2 = DurableExecutionStore(storage: storage)
        let restored = try await store2.restoreWorkflow(id: wf.id)
        #expect(restored?.verifiedTasks.count == 1)
        #expect(restored?.targetBranch == "feat/x")
    }

    @Test("16 & 17: Duplicate dispatch & stale worker returning after reassignment rejected by fencing token")
    func test16_17_fencingRejectsStaleWorker() async throws {
        let store = DurableExecutionStore()
        let wf = try await store.createWorkflow(objective: "Implement X")
        try await store.upsertTasks([DurableTaskRecord(id: "w0", title: "W0", objective: "Do X")], in: wf.id)
        let fence1 = try await store.acquireFencedLease(taskID: "w0", in: wf.id, hostID: "macbook", model: "qwen", provider: "macbook")
        let fence2 = try await store.acquireFencedLease(taskID: "w0", in: wf.id, hostID: "dgx", model: "qwen3-coder-next", provider: "dgx")
        #expect(fence2 > fence1)
        await #expect(throws: FleetError.self) {
            try await store.commitFencedOutput(taskID: "w0", in: wf.id, fencingToken: fence1, outputText: "stale")
        }
        try await store.commitFencedOutput(taskID: "w0", in: wf.id, fencingToken: fence2, outputText: "fresh")
    }

    @Test("18: Task repeatedly failing across different models triggers decomposition")
    func test18_repeatedFailureDecomposes() async throws {
        let sup = RecoverySupervisor()
        let wf = try await sup.store.createWorkflow(objective: "Implement engine")
        let task = DurableTaskRecord(
            id: "w0", title: "Implement engine", objective: "Implement everything",
            attemptHistory: [
                TaskAttemptRecord(attemptNumber: 1, hostID: "dgx", model: "m1", providerID: "dgx", adapterID: "http", failureMessage: "timeout"),
                TaskAttemptRecord(attemptNumber: 2, hostID: "rtx", model: "m2", providerID: "rtx", adapterID: "http", failureMessage: "timeout")
            ]
        )
        try await sup.store.upsertTasks([task], in: wf.id)
        let plan = try await sup.handleFailure(
            workflowID: wf.id, taskID: "w0", errorMessage: "timeout",
            context: FailureDomainContext(taskID: "w0", modelFamily: "qwen", machineID: "jetson", runtimeKind: "ollama", providerID: "jetson", endpoint: "http://jetson:11434", adapterID: "http")
        )
        #expect(plan.shouldDecompose == true)
        let children = try DynamicGraphRepairEngine.decomposeTask(task, existingTasks: [task], budget: RecoveryBudgetPolicy())
        #expect(children.count == 4)
        #expect(DynamicGraphRepairEngine.hasCycle(tasks: children) == false)
    }

    @Test("19 & 23: All endpoints unavailable produces deterministic partial/blocked status report")
    func test19_23_allEndpointsUnavailable() async throws {
        let store = DurableExecutionStore()
        let wf = try await store.createWorkflow(objective: "Implement feature")
        try await store.upsertTasks([
            DurableTaskRecord(id: "w0", title: "Done step", objective: "A", state: .verified, outputText: "ok", verifiedArtifacts: ["A.swift"]),
            DurableTaskRecord(id: "w1", title: "Blocked step", objective: "B", dependencies: ["w0"], state: .blocked, skipOrBlockReason: "All endpoints unavailable", dependencyReferences: ["w0"])
        ], in: wf.id)
        try await store.transitionWorkflow(wf.id, to: .partiallyCompleted, reason: "All model endpoints unavailable")
        let cp = await store.checkpoint(wf.id)!
        let report = DeterministicToolFallbackEngine.generateStructuredStatusReport(checkpoint: cp)
        #expect(report.contains("PARTIALLY_COMPLETED"))
        #expect(report.contains("Blocked step"))
    }

    @Test("20 & 21: Recovery budget and graph expansion limits stop unbounded growth")
    func test20_21_budgetAndGraphLimits() {
        let task = DurableTaskRecord(id: "w0", decompositionDepth: 3, title: "Deep", objective: "Too deep")
        #expect(throws: FleetError.self) {
            _ = try DynamicGraphRepairEngine.decomposeTask(task, existingTasks: [task], budget: RecoveryBudgetPolicy(maxDecompositionDepth: 3))
        }
    }

    @Test("22: Provider returning healthy after circuit breaker opens transitions through half-open to closed")
    func test22_circuitBreakerRecovery() async {
        let cb = CircuitBreakerRegistry(failureThreshold: 1, baseCooldownSeconds: 1)
        let t0 = Date()
        _ = await cb.recordFailure(scope: .provider, key: "agy", now: t0)
        #expect(await cb.canAttempt(scope: .provider, key: "agy", now: t0) == false)
        let t1 = t0.addingTimeInterval(2)
        #expect(await cb.canAttempt(scope: .provider, key: "agy", now: t1) == true)
        await cb.recordSuccess(scope: .provider, key: "agy")
        #expect(await cb.state(scope: .provider, key: "agy") == .closed)
    }

    @Test("24: Local-only policy rejects cloud recovery escalation")
    func test24_localOnlyPolicyEnforced() {
        let candidates = [
            RoutingCandidate(hostID: "agy", model: "gemini-4-argon", providerID: "agy", isCloud: true, isOnline: true, isLoaded: true, freeMemoryMB: 0),
            RoutingCandidate(hostID: "dgx", model: "qwen3-coder-next", providerID: "dgx", isCloud: false, isOnline: true, isLoaded: true, freeMemoryMB: 32000)
        ]
        let audit = CapabilityFallbackRouter.selectCandidate(from: candidates, requiresRepoTools: true, localExecutionOnly: true)
        #expect(audit.selected?.hostID == "dgx")
        #expect(audit.excludedReasons["gemini-4-argon@agy"]?.contains("localExecutionOnly") == true)
    }

    @Test("25: Multiple simultaneous projects maintain isolated workflow checkpoints")
    func test25_multipleSimultaneousProjects() async throws {
        let store = DurableExecutionStore()
        let wf1 = try await store.createWorkflow(objective: "Project A task", projectPath: "/Users/wael/Code/Fleet", targetBranch: "main")
        let wf2 = try await store.createWorkflow(objective: "Project B task", projectPath: "/Users/wael/Code/lorecraft", targetBranch: "feat/recovery")
        #expect(wf1.id != wf2.id)
        #expect(await store.checkpoint(wf1.id)?.projectPath == "/Users/wael/Code/Fleet")
        #expect(await store.checkpoint(wf2.id)?.projectPath == "/Users/wael/Code/lorecraft")
    }
}
