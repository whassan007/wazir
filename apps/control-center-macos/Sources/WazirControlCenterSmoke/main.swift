import Foundation
import WazirControlCenterCore

@main
struct WazirControlCenterSmoke {
    static func main() async throws {
        let args = CommandLine.arguments
        var urlOverride: String? = nil
        var targetRunId: String? = nil
        var runAllEndpoints = false
        var runDiscover = false
        var runTestEndpoint = false
        var inferencePrompt: String? = nil
        var expectUnavailable = false

        var i = 1
        while i < args.count {
            switch args[i] {
            case "--url" where i + 1 < args.count:
                urlOverride = args[i + 1]
                i += 2
            case "--run-id" where i + 1 < args.count:
                targetRunId = args[i + 1]
                i += 2
            case "--all-endpoints":
                runAllEndpoints = true
                i += 1
            case "--discover":
                runDiscover = true
                i += 1
            case "--test-endpoint":
                runTestEndpoint = true
                i += 1
            case "--execute-inference" where i + 1 < args.count:
                inferencePrompt = args[i + 1]
                i += 2
            case "--expect-unavailable":
                expectUnavailable = true
                i += 1
            default:
                i += 1
            }
        }

        let config: ControlPlaneConfiguration
        if let urlOverride {
            config = try ControlPlaneConfiguration(baseURLString: urlOverride, requestTimeout: 5, healthTimeout: 3)
        } else {
            config = try ControlPlaneConfiguration.resolveDefault()
        }

        let client = ControlPlaneClient(configuration: config)

        if expectUnavailable {
            do {
                _ = try await client.fetchHealth()
                fatalError("Expected backendUnavailable for \(config.serverBaseURL.absoluteString), but succeeded")
            } catch let err as ControlPlaneClientError {
                switch err {
                case .backendUnavailable, .timedOut:
                    print("SWIFT_UNAVAILABLE_OK error=\(err.localizedDescription)")
                    return
                default:
                    fatalError("Unexpected error for unavailable check: \(err)")
                }
            }
        }

        let health = try await client.fetchHealth()
        let overview = try await client.fetchOverview()
        let fleet = try await client.fetchFleet()
        let models = try await client.fetchModels()
        let runs = try await client.fetchRuns()

        print("SWIFT_SMOKE_OK version=\(health.version) url=\(config.controlCenterBaseURL.absoluteString) machines=\(fleet.machines.count) endpoints=\(fleet.endpoints.count) models=\(models.models.count) runs=\(runs.runs.count) online=\(overview.machines.online)")

        if runAllEndpoints {
            if let firstMachine = fleet.machines.first {
                let m = try await client.fetchMachine(id: firstMachine.id)
                print("SWIFT_MACHINE_OK id=\(m.id) status=\(m.status)")
            }
            let eps = try await client.fetchEndpoints()
            let topo = try await client.fetchTopology()
            let adapters = try await client.fetchAdapters()
            let patterns = try await client.fetchPatterns()
            let configs = try await client.fetchConfigs()
            let history = try await client.fetchAnalyticsHistory()
            let recs = try await client.fetchOptimizationRecommendations()
            print("SWIFT_ALL_ENDPOINTS_OK endpoints=\(eps.endpoints.count) topoNodes=\(topo.nodes.count) adapters=\(adapters.adapters.count) patterns=\(patterns.patterns.count) configs=\(configs.versions.count) history=\(history.records.count) recs=\(recs.recommendations.count)")
            let sankey = try await client.fetchSankey()
            let acc = try await client.fetchAccounting()
            let templates = try await client.fetchStudioTemplates()
            print("SWIFT_STUDIO_ENDPOINTS_OK attempts=\(sankey.summary.totalAttempts) sankeyNodes=\(sankey.nodes.count) sankeyLinks=\(sankey.links.count) accountingRuns=\(acc.totalRuns) templates=\(templates.templates.count)")
            let setup = try await client.fetchSetup()
            print("SWIFT_SETUP_OK exists=\(setup.exists) providers=\(setup.profile?.providers.count ?? 0) fleetNodes=\(setup.profile?.fleetNodes.count ?? 0)")
            let execOv = try await client.fetchExecutiveOverview()
            let canFleet = try await client.fetchCanonicalFleet()
            let cat = try await client.fetchModelCatalog()
            let epObs = try await client.fetchEndpointObservatory()
            let inv = try await client.fetchRunsInvestigation()
            let brief = try await client.fetchAnalystBriefing()
            let sankeyV7 = try await client.fetchSankeyV7(perspective: .project)
            let optRel = try await client.analyzeOptimizationGoals(goal: "reliability")
            let analystAns = try await client.askAnalyst(question: "Why are runs failing and how do I fix them?", mode: "failure")
            if execOv.kpis.totalRuns > 0 {
                guard let matrix = cat.matrix, !matrix.isEmpty else {
                    fatalError("Expected non-empty ModelCatalogResponse.matrix when totalRuns > 0")
                }
                guard let firstRuns = sankeyV7.links.first?.sampleRuns, !firstRuns.isEmpty else {
                    fatalError("Expected non-empty SankeyLinkDTO.sampleRuns when totalRuns > 0")
                }
            }
            if execOv.kpis.failedRuns > 0 {
                guard let causes = optRel.failureDiagnostics?.rootCauses, !causes.isEmpty else {
                    fatalError("Expected non-empty failureDiagnostics.rootCauses when failedRuns > 0")
                }
                guard let sankeyCauses = sankeyV7.failureAnalysis?.rootCauses, !sankeyCauses.isEmpty else {
                    fatalError("Expected non-empty sankeyV7.failureAnalysis.rootCauses when failedRuns > 0")
                }
            }
            guard !analystAns.summary.isEmpty, !(analystAns.remediationSteps ?? []).isEmpty else {
                fatalError("Expected non-empty analystAns.summary and remediationSteps")
            }
            print("SWIFT_V7_ENDPOINTS_OK canonicalMachines=\(canFleet.machines.count) models=\(cat.models.count) endpoints=\(epObs.endpoints.count) briefingIncidents=\(brief.criticalIncidents.count) execRuns=\(execOv.kpis.totalRuns) invRuns=\(inv.totalMatched) sankeyProjects=\(sankeyV7.availableProjects.count) matrixCells=\(cat.matrix?.count ?? 0) inTok=\(execOv.kpis.inputTokens ?? 0) outTok=\(execOv.kpis.outputTokens ?? 0) avgTps=\(String(format: "%.1f", cat.summary?.avgOutputTps ?? 0)) peakTps=\(String(format: "%.1f", cat.summary?.peakOutputTps ?? 0)) failCauses=\(optRel.failureDiagnostics?.rootCauses.count ?? 0) sankeyFailCauses=\(sankeyV7.failureAnalysis?.rootCauses.count ?? 0) analystFixes=\(analystAns.remediationSteps?.count ?? 0)")
        }

        if runTestEndpoint, let localEp = fleet.endpoints.first(where: { $0.machineId.contains("127.0.0.1") }) ?? fleet.endpoints.first {
            let tested = try await client.testEndpoint(id: localEp.id, probeInference: false)
            print("SWIFT_ENDPOINT_TEST_OK id=\(tested.endpoint.id) health=\(tested.endpoint.healthLevel) latencyMs=\(tested.endpoint.latencyMs ?? 0)")
        }

        if runDiscover {
            let stream = try await client.streamEvents(afterSeq: 0)
            let sseTask = Task {
                var count = 0
                for try await evt in stream {
                    if evt.event.hasPrefix("fleet.") {
                        count += 1
                    }
                    if count >= 2 { break }
                }
                return count
            }
            let discovered = try await client.discoverFleet(probeInference: false, timeoutMs: 1500)
            try? await Task.sleep(nanoseconds: 700_000_000)
            sseTask.cancel()
            print("SWIFT_DISCOVER_OK machines=\(discovered.machines.count) endpoints=\(discovered.endpoints.count) models=\(discovered.modelInstances.count) at=\(discovered.discoveredAt)")
        }

        if let prompt = inferencePrompt {
            let result = try await client.executeRun(ExecuteRunRequest(objective: prompt, projectId: "wazir-smoke"))
            print("SWIFT_INFERENCE_OK id=\(result.run.id) status=\(result.run.status) model=\(result.run.modelId ?? "-") durationMs=\(result.run.durationMs ?? 0)")
        }

        if let runId = targetRunId {
            let detail = try await client.fetchRunDetail(id: runId)
            guard detail.run.id == runId else {
                fatalError("Run ID mismatch: expected \(runId), got \(detail.run.id)")
            }
            print("SWIFT_RUN_MATCH id=\(detail.run.id) status=\(detail.run.status) model=\(detail.run.modelId ?? "-")")
        }
    }
}
