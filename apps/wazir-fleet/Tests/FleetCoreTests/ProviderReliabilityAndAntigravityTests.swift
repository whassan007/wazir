import Foundation
import Testing
@testable import FleetCore

private struct MockAntigravityTransport: AntigravityProcessTransport {
    let handler: @Sendable (AntigravityInvocationSpec, Double) async -> (exitCode: Int32, stdoutLines: [String], stderrLines: [String], timedOut: Bool)

    func execute(spec: AntigravityInvocationSpec, timeoutSeconds: Double) async -> (exitCode: Int32, stdoutLines: [String], stderrLines: [String], timedOut: Bool) {
        await handler(spec, timeoutSeconds)
    }
}

@Suite("Fleet Provider Reliability, Adaptive Recovery & Antigravity Integrity")
struct ProviderReliabilityAndAntigravityTests {

    @Test("01: Antigravity responds slowly but remains active with tool calls and heartbeats")
    func test01_antigravitySlowButActive() {
        let cfg = ProviderTimeoutConfiguration(firstMeaningfulActivitySeconds: 120, inactivitySeconds: 180, toolExecutionSeconds: 300, standardCodingTaskSeconds: 1200)
        let t0 = Date()
        var monitor = ActivityAwareDeadlineMonitor(config: cfg, isComplexTask: false, startedAt: t0)

        // Heartbeat at 90s keeps firstMeaningfulActivity alive (< 120s)
        monitor.recordActivity(at: t0.addingTimeInterval(90), isToolCall: true)
        #expect(monitor.checkExpired(at: t0.addingTimeInterval(200)) == nil)

        // Tool finishes at 250s; inactivity stays under 180s
        monitor.recordToolFinished(at: t0.addingTimeInterval(250))
        #expect(monitor.checkExpired(at: t0.addingTimeInterval(400)) == nil)

        // Exceeding inactivity (180s) triggers inactivityTimeout
        #expect(monitor.checkExpired(at: t0.addingTimeInterval(450)) == .inactivity)
    }

    @Test("02: Invalid model identifier triggers MODEL_UNAVAILABLE without penalizing model quality")
    func test02_invalidModelIdentifier() async {
        let transport = MockAntigravityTransport { _, _ in
            (1, [], ["Error: unknown model 'gemini-99-nonexistent'"], false)
        }
        let adapter = AntigravityCLIAdapter(transport: transport)
        let spec = AntigravityInvocationSpec(executablePath: "mock://agy", modelID: "gemini-99-nonexistent", prompt: "hi", workingDirectory: "/tmp")
        let out = await adapter.run(spec: spec)

        #expect(!out.succeeded)
        #expect(out.failure?.taxonomy == .modelUnavailable)
        #expect(out.failure?.policy.penalizeIntrinsicModelQuality == false)
    }

    @Test("03: Expired credentials trigger AUTHENTICATION_FAILURE and block in-place retries")
    func test03_expiredCredentials() async {
        let transport = MockAntigravityTransport { _, _ in
            (1, [], ["HTTP 401 Unauthorized: expired credentials, please re-authenticate"], false)
        }
        let adapter = AntigravityCLIAdapter(transport: transport)
        let spec = AntigravityInvocationSpec(executablePath: "mock://agy", modelID: "gemini-4-argon-high", prompt: "hi", workingDirectory: "/tmp")
        let out = await adapter.run(spec: spec)

        #expect(!out.succeeded)
        #expect(out.failure?.taxonomy == .authenticationFailure)
        #expect(out.failure?.policy.shouldRetryInPlace == false)
        #expect(out.failure?.policy.requiresCauseCorrectionFirst == true)
    }

    @Test("04: Malformed streaming event is diagnosed as RESPONSE_PARSE_FAILURE without penalizing model")
    func test04_malformedStreamingEvent() async {
        let transport = MockAntigravityTransport { _, _ in
            (0, ["{broken-json-stream"], [], false)
        }
        let adapter = AntigravityCLIAdapter(transport: transport)
        let spec = AntigravityInvocationSpec(executablePath: "mock://agy", modelID: "gemini-4-argon-high", prompt: "hi", workingDirectory: "/tmp")
        let out = await adapter.run(spec: spec)

        #expect(!out.succeeded)
        #expect(out.failure?.taxonomy == .responseParseFailure)
        #expect(out.failure?.policy.penalizeIntrinsicModelQuality == false)
    }

    @Test("05: Empty intermediate streaming event does not fail when followed by valid result")
    func test05_emptyIntermediateStreamingEvent() async {
        let transport = MockAntigravityTransport { _, _ in
            (0, [
                #"{"type":"message_start","conversation_id":"conv-123"}"#,
                #"{"type":"heartbeat"}"#,
                #"{"type":"content_block_delta","delta":"Verified answer"}"#,
                #"{"type":"result","usage":{"input_tokens":120,"output_tokens":45}}"#
            ], [], false)
        }
        let adapter = AntigravityCLIAdapter(transport: transport)
        let spec = AntigravityInvocationSpec(executablePath: "mock://agy", modelID: "gemini-4-argon-high", prompt: "hi", workingDirectory: "/tmp")
        let out = await adapter.run(spec: spec)

        #expect(out.succeeded)
        #expect(out.outputText == "Verified answer")
        #expect(out.conversationID == "conv-123")
        #expect(out.inputTokens == 120)
    }

    @Test("06 & 07: Rate limit and exhausted quota trigger bounded cooldowns")
    func test06_07_rateLimitAndQuotaExhausted() {
        let rl = StandardFailureClassifier.classify(errorMessage: "HTTP 429 Too many requests - rate limit exceeded")
        #expect(rl.taxonomy == .rateLimited)
        #expect(rl.policy.maxRetries == 2)
        #expect(rl.policy.cooldownSeconds == 20)

        let q = StandardFailureClassifier.classify(errorMessage: "insufficient_quota: billing budget exhausted")
        #expect(q.taxonomy == .quotaExhausted)
        #expect(q.policy.shouldRetryInPlace == false)
        #expect(q.policy.cooldownSeconds == 300)
    }

    @Test("08: Permission denial with exit code 0 is still caught as PERMISSION_DENIED")
    func test08_permissionDenialWithExitZero() async {
        let transport = MockAntigravityTransport { _, _ in
            (0, ["Permission denied: cannot write to protected file"], [], false)
        }
        let adapter = AntigravityCLIAdapter(transport: transport)
        let spec = AntigravityInvocationSpec(executablePath: "mock://agy", modelID: "gemini-4-argon-high", prompt: "edit", workingDirectory: "/tmp")
        let out = await adapter.run(spec: spec)

        #expect(!out.succeeded)
        #expect(out.failure?.taxonomy == .permissionDenied)
    }

    @Test("09: Missing workspace triggers WORKSPACE_UNAVAILABLE before spawning CLI")
    func test09_missingWorkspace() async {
        let adapter = AntigravityCLIAdapter(transport: MockAntigravityTransport { _, _ in (0, ["ok"], [], false) })
        let spec = AntigravityInvocationSpec(executablePath: "mock://agy", modelID: "gemini-4-argon-high", prompt: "edit", workingDirectory: "/nonexistent/fleet/workspace/\(UUID().uuidString)")
        let out = await adapter.run(spec: spec)

        #expect(!out.succeeded)
        #expect(out.failure?.taxonomy == .workspaceUnavailable)
    }

    @Test("10: Simultaneous failures across multiple providers share circuit breaker state")
    func test10_simultaneousFailuresAcrossProviders() async {
        let cb = CircuitBreakerRegistry(failureThreshold: 1, baseCooldownSeconds: 60)
        _ = await cb.recordFailure(scope: .provider, key: "agy")
        _ = await cb.recordFailure(scope: .provider, key: "codex")

        let candidates = [
            ProviderEndpointCandidate(providerID: "agy", modelID: "gemini-4-argon-high", hostID: "agy", isCloud: true),
            ProviderEndpointCandidate(providerID: "codex", modelID: "gpt-6-astra", hostID: "codex", isCloud: true),
            ProviderEndpointCandidate(providerID: "dgx", modelID: "qwen3-coder-next", hostID: "dgx", isCloud: false),
        ]
        let decision = ProviderNeutralRouter.select(from: candidates, policy: .adaptiveSelection, openCircuits: ["agy", "codex"])
        #expect(decision.selected?.providerID == "dgx")
        #expect(decision.excludedReasons["agy:gemini-4-argon-high@agy"] == "Circuit breaker open")
    }

    @Test("11 & 12: Successful model prose response without implementation evidence cannot pass implementation verification")
    func test11_12_proseOnlyImplementationRejected() {
        let res = ExecutionModeVerifier.verify(
            mode: .implementation,
            workspacePath: "/Users/wael/Code/Fleet",
            modelTextResponse: "Here is how you could implement it.",
            modifiedFiles: [],
            buildAndTestPassed: false
        )
        #expect(res.status == .verificationPending)
        #expect(res.failure?.taxonomy == .acceptanceCriteriaFailed)

        let verified = ExecutionModeVerifier.verify(
            mode: .implementation,
            workspacePath: "/Users/wael/Code/Fleet",
            modelTextResponse: "Implemented",
            modifiedFiles: ["Sources/FleetCore/Resilience/AntigravityAdapterAndProviderReliability.swift"],
            buildAndTestPassed: true
        )
        if case .verifiedSuccess(let ev) = verified.status {
            #expect(ev.count >= 2)
        } else {
            Issue.record("Expected verifiedSuccess when diff and tests are present")
        }
    }

    @Test("13 & 14: Strict model pinning refuses substitution; preferred model records auditable substitution")
    func test13_14_pinningAndPreferredFallback() {
        let candidates = [
            ProviderEndpointCandidate(providerID: "agy", modelID: "gemini-4-argon-high", hostID: "agy", isCloud: true, isOnline: false),
            ProviderEndpointCandidate(providerID: "claude", modelID: "claude-opus-5-5-high", hostID: "claude", isCloud: true, isOnline: true),
        ]
        let pinned = ProviderNeutralRouter.select(from: candidates, policy: .strictlyPinned(providerID: "agy", modelID: "gemini-4-argon-high"))
        #expect(pinned.selected == nil)

        let preferred = ProviderNeutralRouter.select(from: candidates, policy: .preferredProvider(providerID: "agy", modelID: "gemini-4-argon-high"))
        #expect(preferred.selected?.providerID == "claude")
        #expect(preferred.substitutionAudit != nil)
        #expect(preferred.substitutionAudit?.requestedProviderID == "agy")
    }

    @Test("15 & 16: Antigravity discovery excludes Claude models & 7-dimension learning separates infra from model quality")
    func test15_16_agyExcludesClaudeAndSeparatedLearning() async {
        let agyCfg = CloudServicePlanConfig.defaultServices.first { $0.id == "agy" }!
        let snap = CloudServiceBudgetEngine(homeDirectory: "/nonexistent-home").discover(config: agyCfg)
        #expect(!snap.discoveredModels.contains { $0.id.lowercased().contains("claude") })
        #expect(snap.discoveredModels.contains { $0.id == "gemini-4-argon-high" })

        let ledger = SeparatedProviderLearningLedger()
        await ledger.record(SeparatedExecutionRecord(
            requestedProviderID: "agy", requestedModelID: "gemini-4-argon-high",
            executedProviderID: "agy", executedModelID: "gemini-4-argon-high",
            verifiedSuccess: true, firstResponseLatencySeconds: 4.2, intrinsicModelScore: 0.92
        ))
        // Infrastructure timeout must NOT reduce intrinsic model score
        await ledger.record(SeparatedExecutionRecord(
            requestedProviderID: "agy", requestedModelID: "gemini-4-argon-high",
            executedProviderID: "agy", executedModelID: "gemini-4-argon-high",
            verifiedSuccess: false, failureTaxonomy: .startupTimeout, retryCount: 1, recovered: false,
            firstResponseLatencySeconds: 120.0, intrinsicModelScore: 0.0
        ))
        let meanIntrinsic = await ledger.meanIntrinsicModelScore(modelID: "gemini-4-argon-high")
        #expect(meanIntrinsic == 0.92)

        let dash = await ledger.dashboardSnapshot()
        #expect(dash.totalRuns == 2)
        #expect(dash.claudeDependencyRatio == 0.0)
        #expect(dash.failureTaxonomyCounts[StandardFailureTaxonomy.startupTimeout.rawValue] == 1)
    }

    @Test("Controlled comparative concurrency scales 1 -> 2 -> 4 -> 8 and stops on saturation")
    func testProgressiveConcurrencySaturation() async {
        let steps = await ControlledComparativeExperimentRunner.runProgressiveConcurrency { level in
            if level >= 8 { return (succeeded: 3, failed: 5, durationSeconds: 2.0) }
            return (succeeded: level, failed: 0, durationSeconds: 1.0)
        }
        #expect(steps.map(\.concurrency) == [1, 2, 4, 8])
        #expect(steps.last?.saturated == true)
    }

    @Test("AntigravityInvocationSpec omits --effort for models with embedded reasoning effort (e.g. gemini-4-argon-high)")
    func testEmbeddedReasoningEffortOmitsConflictingFlag() throws {
        let argsHigh = CanonicalProviderInvocationBuilder.buildCLIArguments(
            providerID: "agy",
            modelID: "gemini-4-argon-high",
            prompt: "Verify plan",
            workingDirectory: "/tmp",
            requestedEffort: "medium"
        )
        #expect(!argsHigh.contains("--effort"))
        #expect(argsHigh.contains("gemini-4-argon-high"))
        try CanonicalProviderInvocationBuilder.validateArgumentVector(argsHigh, providerID: "agy")

        // Manually constructed conflicting vector is caught before launch
        var threwConflict = false
        do {
            try CanonicalProviderInvocationBuilder.validateArgumentVector(
                ["--model", "gemini-4-argon-high", "--effort", "medium", "-p", "hi"],
                providerID: "agy"
            )
        } catch let e as InvalidModelConfigurationError {
            if case .conflictingEffortFlag = e { threwConflict = true }
        }
        #expect(threwConflict)
    }

    @Test("FailureClassifier classifies --effort / --model conflicts as invalidModelConfiguration, never emptyResponse")
    func testEffortConflictClassifiedAsInvalidModelConfiguration() {
        let diag = FailureClassifier.classify(
            taskID: "planner",
            errorMessage: "Cloud CLI agy exited (1) with no output: error: --model gemini-4-argon-high conflicts with --effort medium"
        )
        #expect(diag.code == .invalidModelConfiguration)
        #expect(diag.recommendedIntervention == .correctModelConfigurationAndRetrySameProvider)
        #expect(!diag.penalizeIntrinsicModelQuality)
    }
}
