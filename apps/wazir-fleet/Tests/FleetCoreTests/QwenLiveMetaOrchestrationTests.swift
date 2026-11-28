import Foundation
import Testing
@testable import FleetCore

@Suite("Qwen Live Meta-Orchestration Integration Tests", .enabled(if: ProcessInfo.processInfo.environment["FLEET_LIVE_QWEN"] == "1"))
struct QwenLiveMetaOrchestrationTests {

    private func makeLiveHTTPGateway() async -> (gateway: MetaOrchestrationGateway, endpointURL: String, modelID: String)? {
        let gw = MetaOrchestrationGateway()
        let lmsEvidence = await gw.probeProviderHealth(.qwenLocal)
        if lmsEvidence.state == .healthy, let url = lmsEvidence.activeEndpointURL {
            let model = lmsEvidence.discoveredModels.first(where: { $0.lowercased().contains("qwen") && !$0.lowercased().contains("embed") })
                ?? lmsEvidence.discoveredModels.first
                ?? "qwen3.5-4b"
            return (gw, url, model)
        }
        return nil
    }

    @Test("Acceptance 1 & 2: Actual Qwen inference produces valid, task-differentiated orchestration proposals")
    func testLiveQwenInferenceProducesTaskDifferentiatedProposals() async throws {
        guard let live = await makeLiveHTTPGateway() else {
            Issue.record("No live local Qwen HTTP endpoint reachable for FLEET_LIVE_QWEN=1 test")
            return
        }
        let gw = live.gateway
        gw.setPrimaryOrchestrator(.qwenLocal)
        gw.setExecutionPath(.qwenLocalDirect)

        let simple = await gw.proposePlanLive(
            taskID: "live-simple-\(Int(Date().timeIntervalSince1970))",
            goal: "trivial quick helper function to format ISO timestamps in Swift",
            preferredProvider: .qwenLocal,
            timeoutSeconds: 60
        )
        #expect(!simple.proposal.isDeterministicFallback)
        #expect(simple.proposal.actualProvider == .qwenLocal)
        #expect(simple.proposal.evidenceClassification == .liveMeasured)
        #expect(simple.validation.isValid)
        #expect(!simple.proposal.nodes.isEmpty)

        let highRisk = await gw.proposePlanLive(
            taskID: "live-security-\(Int(Date().timeIntervalSince1970))",
            goal: "parallel security audit and database migration across distributed fleet workers with red-team verification",
            preferredProvider: .qwenLocal,
            timeoutSeconds: 60
        )
        #expect(!highRisk.proposal.isDeterministicFallback)
        #expect(highRisk.proposal.actualProvider == .qwenLocal)
        #expect(highRisk.proposal.evidenceClassification == .liveMeasured)
        #expect(highRisk.validation.isValid)
        #expect(highRisk.proposal.usesIndependentEvaluator)
        #expect(highRisk.proposal.nodes.contains(where: { $0.isIndependentEvaluator && !$0.requiresWriteAccess }))

        // Proposals must differ meaningfully for different task requirements
        let differs = simple.proposal.pattern != highRisk.proposal.pattern
            || simple.proposal.nodes.count != highRisk.proposal.nodes.count
            || simple.proposal.rationale != highRisk.proposal.rationale
        #expect(differs)
    }

    @Test("Acceptance 3: Qwen Code CLI v0.25.3 invocation produces real process, session, and token evidence")
    func testLiveQwenCodeCLIProcessEvidence() async throws {
        let gw = MetaOrchestrationGateway()
        let cliEv = await gw.probeProviderHealth(.qwenCodeCLI)
        guard cliEv.state == .healthy else {
            Issue.record("Qwen Code CLI not healthy: \(cliEv.state.rawValue) - \(cliEv.errorDetail ?? "")")
            return
        }

        let model = cliEv.discoveredModels.first(where: { $0.lowercased().contains("qwen") && !$0.lowercased().contains("embed") })
            ?? "qwen3.5-4b"
        let baseURL = cliEv.activeEndpointURL.map { $0.hasSuffix("/v1") ? $0 : "\($0)/v1" } ?? "http://127.0.0.1:1234/v1"
        let adapter = CLIAgentAdapter.qwenCodeCLI(
            model: model,
            openAIBaseURL: baseURL,
            permissionMode: .readOnlyPlanning,
            workingDirectory: FileManager.default.currentDirectoryPath,
            maxToolCalls: 0,
            maxSessionTurns: 1,
            timeoutSeconds: 45
        )
        let availability = await adapter.discoverAvailability()
        #expect(availability.isOnline)
        #expect(availability.isAuthenticated)

        let req = ExecutionRequest(
            model: model,
            messages: [
                ChatMessage(role: "system", content: "Reply with a single compact JSON object {\"status\":\"ok\",\"mode\":\"plan\"}."),
                ChatMessage(role: "user", content: "Verify read-only planning execution.")
            ],
            maxTokens: 128,
            temperature: 0.0
        )

        let result = try await adapter.executeCorrelated(req)
        let corr = result.correlation
        #expect((corr.processIdentifier ?? 0) > 0)
        #expect(corr.exitCode == 0)
        #expect(corr.sessionID != nil)
        #expect(corr.permissionMode == .readOnlyPlanning)
        #expect(corr.tokensMeasured == true)
        #expect(corr.totalTokens > 0)
        #expect(!result.outputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        // Also verify end-to-end proposePlanLive over qwenCodeCLI produces QwenInvocationTrace
        gw.setPrimaryOrchestrator(.qwenCodeCLI)
        gw.setExecutionPath(.qwenCodeHarness)
        let cliPlan = await gw.proposePlanLive(
            taskID: "live-cli-\(Int(Date().timeIntervalSince1970))",
            goal: "Implement isolated Swift module with unit tests",
            preferredProvider: .qwenCodeCLI,
            overridePath: .qwenCodeHarness,
            timeoutSeconds: 45
        )
        #expect(!cliPlan.proposal.isDeterministicFallback)
        #expect(cliPlan.proposal.actualProvider == .qwenCodeCLI)
        #expect(cliPlan.proposal.evidenceClassification == .liveMeasured)
        #expect(cliPlan.validation.isValid)
        #expect((cliPlan.proposal.measuredTotalTokens ?? 0) > 0)
        #expect(!gw.invocationTraces.isEmpty)
    }
}
