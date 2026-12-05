import Foundation

public enum SankeyPerspective: String, CaseIterable, Codable, Sendable, Identifiable {
    case fleet, project, orchestration, verification, failure
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .fleet: return "Fleet"
        case .project: return "Project"
        case .orchestration: return "Orchestration"
        case .verification: return "Verification"
        case .failure: return "Failure"
        }
    }
}

public enum SankeyLensV7: String, CaseIterable, Codable, Sendable, Identifiable {
    case attempts
    case uniqueWorkPackages = "unique_work_packages"
    case successfulAttempts = "successful_attempts"
    case verifiedOutcomes = "verified_outcomes"
    case inputTokens = "input_tokens"
    case outputTokens = "output_tokens"
    case totalTokens = "total_tokens"
    case workerSeconds = "worker_seconds"
    case cost
    case retryOverhead = "retry_overhead"
    case failedConsumption = "failed_consumption"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .attempts: return "Attempts"
        case .uniqueWorkPackages: return "Work Packages"
        case .successfulAttempts: return "Succeeded"
        case .verifiedOutcomes: return "Verified"
        case .inputTokens: return "Input Tokens"
        case .outputTokens: return "Output Tokens"
        case .totalTokens: return "Total Tokens"
        case .workerSeconds: return "Worker Secs"
        case .cost: return "Cost (USD)"
        case .retryOverhead: return "Retry Overhead"
        case .failedConsumption: return "Failed Tokens"
        }
    }
}

public struct SankeyScopeDTO: Codable, Sendable {
    public let windowHours: Int
    public let totalInLedger: Int
    public let matchedRuns: Int
    public let timestamp: String
}

public struct SankeyV7NodeDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let column: Int
    public let category: String
    public let value: Double
    public let successCount: Int
    public let failureCount: Int
    public let tokens: Int
    public let wastedTokens: Int?
    public let foldedCount: Int?
    public let topFailureReasons: [SankeyFailureReasonDTO]?
    public let sampleRuns: [SankeySampleRunDTO]?
}

public struct SankeyV7ResultDTO: Codable, Sendable {
    public let perspective: String
    public let lens: String
    public let unitLabel: String
    public let windowHours: Int
    public let windowFallback: Bool
    public let availableProjects: [String]
    public let scope: SankeyScopeDTO
    public let summary: SankeySummaryDTO
    public let nodes: [SankeyV7NodeDTO]
    public let links: [SankeyLinkDTO]
    public let failureAnalysis: FailureDiagnosticsDTO?
}

public struct ExecutiveKPIsDTO: Codable, Sendable {
    public let canonicalMachines: Int
    public let onlineMachines: Int
    public let healthyEndpoints: Int
    public let totalEndpoints: Int
    public let uniqueModels: Int
    public let loadedModels: Int
    public let totalRuns: Int
    public let runningWorkPackages: Int
    public let succeededRuns: Int
    public let failedRuns: Int
    public let attemptSuccessRate: Double
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let totalTokens: Int
    public let wastedTokens: Int?
    public let tokensPerSuccess: Int?
    public let avgOutputTps: Double?
    public let peakOutputTps: Double?
    public let avgTtftMs: Double?
    public let avgDurationMs: Double?
    public let measuredTpsRuns: Int?
    public let totalCostUsd: Double
    public let workerSeconds: Int
}

public struct ProjectActivityDTO: Codable, Sendable, Identifiable {
    public var id: String { projectId }
    public let projectId: String
    public let runs: Int
    public let succeeded: Int
    public let failed: Int
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let tokens: Int
    public let avgOutputTps: Double?
}

public struct HourlyBucketDTO: Codable, Sendable, Identifiable {
    public var id: String { hour }
    public let hour: String
    public let succeeded: Int
    public let failed: Int
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let tokens: Int
}

public struct CanonicalMachineDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let aliases: [String]
    public let sourceRecordIds: [String]
    public let platform: String
    public let arch: String
    public let status: String
    public let address: String?
    public let sshAlias: String?
    public let accelerator: String?
    public let ramGb: Double?
    public let vramGb: Double?
    public let memoryType: String
    public let memoryBand: String
    public let cpuCores: Int?
    public let availableMemoryGb: Double?
    public let loadedMemoryGb: Double
    public let gpuUtil: Double?
    public let maxConcurrency: Int
    public let roles: [String]
    public let excludedProjects: [String]
    public let loadedModels: [String]
    public let installedModels: [String]
    public let activeRuns: Int
    public let totalRuns: Int
    public let succeededRuns: Int
    public let failedRuns: Int
    public let successRate: Double?
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let wastedTokens: Int?
    public let totalTokens: Int
    public let avgTps: Double?
    public let peakTps: Double?
    public let avgTtftMs: Double?
    public let endpointCount: Int
}

public struct AgentExecutionSourceDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let kind: String
    public let runs: Int
    public let succeeded: Int
    public let failed: Int
    public let totalTokens: Int
}

public struct CanonicalFleetResponse: Codable, Sendable {
    public let machines: [CanonicalMachineDTO]
    public let agentExecutionSources: [AgentExecutionSourceDTO]
}

public struct ResolvedDuplicateDTO: Codable, Sendable, Identifiable {
    public var id: String { canonicalId }
    public let canonicalId: String
    public let canonicalName: String
    public let mergedIds: [String]
}

public struct TelemetryCoverageDTO: Codable, Sendable {
    public let pctWithTokens: Int
    public let pctWithDuration: Int
    public let pctWithProject: Int
}

public struct DataQualityReportDTO: Codable, Sendable {
    public let rawMachineCount: Int
    public let canonicalMachineCount: Int
    public let resolvedDuplicates: [ResolvedDuplicateDTO]
    public let nonLlmSources: [AgentExecutionSourceDTO]
    public let unattributedRuns: Int
    public let unknownModelRuns: Int
    public let staleOrDegradedEndpoints: Int
    public let totalRuns: Int
    public let telemetryCoverage: TelemetryCoverageDTO
}

public struct ModelFitResultDTO: Codable, Sendable, Identifiable {
    public var id: String { modelId }
    public let modelId: String
    public let weightsGb: Double
    public let kvCacheGb: Double
    public let overheadGb: Double
    public let totalRequiredGb: Double
    public let fitStatus: String
    public let reason: String
}

public struct ModelFitResponse: Codable, Sendable {
    public let machineId: String
    public let results: [ModelFitResultDTO]
}

public struct PolicyEnforcementDTO: Codable, Sendable {
    public let wazirPolicyEnforced: Bool
    public let sandboxRestricted: Bool
    public let projectRestrictions: [String]
}

public struct ModelDeploymentDTO: Codable, Sendable, Identifiable {
    public var id: String { "\(machineId)-\(runtime)" }
    public let machineId: String
    public let machineName: String
    public let runtime: String
    public let state: String
}

public struct ModelTaskPerfDTO: Codable, Sendable, Identifiable {
    public var id: String { taskType }
    public let taskType: String
    public let attempts: Int
    public let succeeded: Int
    public let failed: Int
    public let successRate: Double?
    public let inputTokens: Int
    public let outputTokens: Int
    public let totalTokens: Int
    public let wastedTokens: Int
    public let avgOutputTps: Double?
    public let peakOutputTps: Double?
    public let avgDurationMs: Double?
    public let measuredTpsSamples: Int
}

public struct ModelMatrixCellDTO: Codable, Sendable, Identifiable {
    public var id: String { "\(model)::\(taskType)" }
    public let model: String
    public let shortModel: String
    public let family: String
    public let taskType: String
    public let attempts: Int
    public let succeeded: Int
    public let failed: Int
    public let successRate: Double?
    public let inputTokens: Int
    public let outputTokens: Int
    public let totalTokens: Int
    public let avgOutputTps: Double?
    public let avgDurationMs: Double?
}

public struct ModelCatalogSummaryDTO: Codable, Sendable {
    public let totalModels: Int
    public let totalEntries: Int
    public let loadedModels: Int
    public let totalInputTokens: Int
    public let totalOutputTokens: Int
    public let totalTokens: Int
    public let wastedTokens: Int
    public let avgOutputTps: Double?
    public let peakOutputTps: Double?
    public let avgTtftMs: Double?
    public let measuredTpsSamples: Int
    public let fastestModel: String?
    public let mostReliableModel: String?
    public let mostReliableRate: Double?
    public let mostActiveModel: String?
}

public struct ModelCatalogEntryDTO: Codable, Sendable, Identifiable {
    public var id: String { canonicalName }
    public let canonicalName: String
    public let shortName: String?
    public let isNonLlmRunner: Bool?
    public let publisher: String
    public let family: String
    public let distributionChannel: String
    public let totalParamsB: Double?
    public let activeParamsB: Double?
    public let sizeBand: String
    public let quantization: String?
    public let estimatedStorageGb: Double?
    public let contextLimit: Int?
    public let alignmentProfile: String
    public let policyEnforcement: PolicyEnforcementDTO
    public let capabilities: [String]
    public let runtimes: [String]
    public let deployments: [ModelDeploymentDTO]
    public let loadedCount: Int
    public let attempts: Int
    public let succeeded: Int
    public let failed: Int
    public let successRate: Double?
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let totalTokens: Int
    public let wastedTokens: Int?
    public let tokensPerSuccess: Int?
    public let avgTps: Double?
    public let avgOutputTps: Double?
    public let peakOutputTps: Double?
    public let avgTotalTps: Double?
    public let avgTtftMs: Double?
    public let avgDurationMs: Double?
    public let measuredTpsSamples: Int?
    public let byTaskType: [ModelTaskPerfDTO]?
    public let topFailureReason: String?
}

public struct FailureRootCauseDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let category: String
    public let title: String
    public let severity: String
    public let failureCount: Int
    public let shareOfFailures: Double
    public let wastedTokens: Int
    public let topModels: [String]
    public let topTasks: [String]
    public let topMachines: [String]
    public let sampleErrors: [String]
    public let whyItHappens: String
    public let recommendedFixes: [String]
    public let fixSnippet: String?
    public let expectedImpact: String
}

public struct FailureHotspotDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let model: String
    public let shortModel: String
    public let taskType: String
    public let attempts: Int
    public let failed: Int
    public let failureRate: Double
    public let wastedTokens: Int
    public let dominantCause: String
    public let betterAlternative: String?
    public let suggestedAction: String
}

public struct FailureDiagnosticsDTO: Codable, Sendable {
    public let totalRuns: Int
    public let totalFailed: Int
    public let overallFailureRate: Double
    public let totalTokens: Int
    public let totalWastedTokens: Int
    public let wastedTokenShare: Double
    public let rootCauses: [FailureRootCauseDTO]
    public let hotspots: [FailureHotspotDTO]
}

public struct ModelFamilyCountDTO: Codable, Sendable, Identifiable {
    public var id: String { family }
    public let family: String
    public let count: Int
}

public struct ModelCatalogResponse: Codable, Sendable {
    public let models: [ModelCatalogEntryDTO]
    public let families: [ModelFamilyCountDTO]
    public let summary: ModelCatalogSummaryDTO?
    public let taskTypes: [String]?
    public let matrix: [ModelMatrixCellDTO]?
    public let failureDiagnostics: FailureDiagnosticsDTO?
}

public struct ExecutiveOverviewDTO: Codable, Sendable {
    public let timestamp: String
    public let kpis: ExecutiveKPIsDTO
    public let byProject: [ProjectActivityDTO]
    public let timeSeries: [HourlyBucketDTO]
    public let machines: [CanonicalMachineDTO]
    public let topModels: [ModelCatalogEntryDTO]
}

public struct EndpointObservatoryEntryDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let machineId: String
    public let machineName: String
    public let runtime: String
    public let url: String
    public let port: Int
    public let protocolName: String
    public let authRequired: Bool
    public let healthLevel: String
    public let readinessState: String
    public let latencyMs: Double?
    public let lastCheckedAt: String
    public let error: String?

    enum CodingKeys: String, CodingKey {
        case id, machineId, machineName, runtime, url, port, authRequired, healthLevel, readinessState, latencyMs, lastCheckedAt, error
        case protocolName = "protocol"
    }
}

public struct RuntimeCountDTO: Codable, Sendable, Identifiable {
    public var id: String { runtime }
    public let runtime: String
    public let count: Int
    public let healthy: Int
}

public struct EndpointObservatoryResponse: Codable, Sendable {
    public let endpoints: [EndpointObservatoryEntryDTO]
    public let byRuntime: [RuntimeCountDTO]
    public let lowestLatency: EndpointObservatoryEntryDTO?

    public init(endpoints: [EndpointObservatoryEntryDTO], byRuntime: [RuntimeCountDTO], lowestLatency: EndpointObservatoryEntryDTO?) {
        self.endpoints = endpoints
        self.byRuntime = byRuntime
        self.lowestLatency = lowestLatency
    }
}

public struct EndpointTestAllResponse: Codable, Sendable {
    public let tested: Int
    public let healthy: Int
    public let offline: Int
    public let endpoints: [EndpointObservatoryEntryDTO]
    public let byRuntime: [RuntimeCountDTO]?
    public let lowestLatency: EndpointObservatoryEntryDTO?
}

public struct RunInvestigationItemDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let projectId: String
    public let objective: String
    public let authority: String
    public let pattern: String
    public let status: String
    public let machineId: String
    public let modelId: String
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let tokens: Int
    public let tps: Double?
    public let ttftMs: Double?
    public let durationMs: Double?
    public let costUsd: Double
    public let error: String?
    public let createdAt: String
}

public struct RunsInvestigationResponse: Codable, Sendable {
    public let totalMatched: Int
    public let runs: [RunInvestigationItemDTO]
}

public struct WorkflowPipelineNodeDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let kind: String
    public let label: String
    public let detail: String

    public init(id: String, kind: String, label: String, detail: String) {
        self.id = id
        self.kind = kind
        self.label = label
        self.detail = detail
    }
}

public struct WorkflowGenerationResponse: Codable, Sendable {
    public let objective: String
    public let orchestrator: String
    public let pattern: String
    public let rationale: String
    public let nodes: [WorkflowPipelineNodeDTO]
    public let edges: [StudioEdgeDTO]
}

public struct GoalOptimizationCandidateDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let category: String
    public let severity: String?
    public let sampleSize: Int
    public let evidenceStatus: String
    public let baselineMetric: String
    public let candidateAction: String
    public let confidence: Double
    public let risks: [String]
    public let rollbackProcedure: String
    public let fixSnippet: String?
    public let canAutoFix: Bool?
    public let workflow: WorkflowGenerationResponse?
    public let lifecycleState: String
}

public struct ParetoPointDTO: Codable, Sendable, Identifiable {
    public var id: String { label }
    public let label: String
    public let avgLatencyMs: Double
    public let successRate: Double
    public let costUsd: Double
    public let isCandidate: Bool
}

public struct GoalOptimizationResponse: Codable, Sendable {
    public let goal: String
    public let mandatoryGates: [String]
    public let candidates: [GoalOptimizationCandidateDTO]
    public let paretoPoints: [ParetoPointDTO]
    public let failureDiagnostics: FailureDiagnosticsDTO?
}

public struct OptimizationActionResponse: Codable, Sendable {
    public let id: String
    public let lifecycleState: String
    public let updatedAt: String
    public let workflow: WorkflowGenerationResponse?
}

public struct BriefingIncidentDTO: Codable, Sendable, Identifiable {
    public var id: String { title }
    public let title: String
    public let severity: String
    public let evidence: String
    public let targetWorkspace: String
}

public struct BriefingPerformerDTO: Codable, Sendable, Identifiable {
    public var id: String { label }
    public let label: String
    public let metric: String
}

public struct BriefingUnderutilizedDTO: Codable, Sendable, Identifiable {
    public var id: String { machineId }
    public let machineId: String
    public let name: String
    public let ramGb: Double?
    public let runs: Int
}

public struct BriefingTopProjectDTO: Codable, Sendable {
    public let projectId: String
    public let tokens: Int
}

public struct BriefingNextActionDTO: Codable, Sendable, Identifiable {
    public var id: String { title }
    public let title: String
    public let reason: String
    public let targetWorkspace: String
}

public struct AnalystBriefingDTO: Codable, Sendable {
    public let generatedAt: String
    public let measurementPeriod: String
    public let fleetHealthSummary: String
    public let criticalIncidents: [BriefingIncidentDTO]
    public let topPerformers: [BriefingPerformerDTO]
    public let underutilizedMachines: [BriefingUnderutilizedDTO]
    public let topTokenProject: BriefingTopProjectDTO?
    public let telemetryGaps: [String]
    public let nextActions: [BriefingNextActionDTO]
}

extension ControlPlaneClient {
    public func fetchSankeyV7(
        perspective: SankeyPerspective = .project,
        lens: SankeyLensV7 = .attempts,
        projects: [String] = [],
        windowHours: Int = 0
    ) async throws -> SankeyV7ResultDTO {
        var query = [
            URLQueryItem(name: "perspective", value: perspective.rawValue),
            URLQueryItem(name: "lens", value: lens.rawValue),
            URLQueryItem(name: "windowHours", value: "\(windowHours)")
        ]
        if !projects.isEmpty {
            query.append(URLQueryItem(name: "projects", value: projects.joined(separator: ",")))
        }
        let url = try configuration.controlCenterURL(pathSegments: ["intelligence", "sankey"], queryItems: query)
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchExecutiveOverview(projectId: String = "all", windowHours: Int = 0) async throws -> ExecutiveOverviewDTO {
        let query = [
            URLQueryItem(name: "projectId", value: projectId),
            URLQueryItem(name: "windowHours", value: "\(windowHours)")
        ]
        let url = try configuration.controlCenterURL(pathSegments: ["intelligence", "executive-overview"], queryItems: query)
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchCanonicalFleet() async throws -> CanonicalFleetResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["intelligence", "canonical-fleet"])
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchDataQuality() async throws -> DataQualityReportDTO {
        let url = try configuration.controlCenterURL(pathSegments: ["intelligence", "data-quality"])
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchModelCatalog() async throws -> ModelCatalogResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["intelligence", "model-catalog"])
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchModelFit(machineId: String) async throws -> ModelFitResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["intelligence", "model-fit", machineId])
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchEndpointObservatory() async throws -> EndpointObservatoryResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["intelligence", "endpoint-observatory"])
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func testAllEndpoints() async throws -> EndpointTestAllResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["endpoints", "test-all"])
        return try await performRequest(url: url, method: "POST", body: Data("{}".utf8), requiresAuth: true, timeout: 10)
    }

    public func fetchRunsInvestigation(projectId: String = "all", status: String = "all", limit: Int = 100) async throws -> RunsInvestigationResponse {
        let query = [
            URLQueryItem(name: "projectId", value: projectId),
            URLQueryItem(name: "status", value: status),
            URLQueryItem(name: "limit", value: "\(limit)")
        ]
        let url = try configuration.controlCenterURL(pathSegments: ["runs", "investigation"], queryItems: query)
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func generateWorkflow(objective: String, orchestrator: String = "gemini", pattern: String = "fan_out_fan_in") async throws -> WorkflowGenerationResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["studio", "generate"])
        let body = try encoder.encode(["objective": objective, "orchestrator": orchestrator, "pattern": pattern])
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func analyzeOptimizationGoals(goal: String = "balanced") async throws -> GoalOptimizationResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["optimization", "analyze"])
        let body = try encoder.encode(["goal": goal])
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func applyOptimizationAction(
        id: String,
        action: String,
        title: String? = nil,
        candidateAction: String? = nil
    ) async throws -> OptimizationActionResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["optimization", "action"])
        var payload: [String: String] = ["id": id, "action": action]
        if let title, !title.isEmpty { payload["title"] = title }
        if let candidateAction, !candidateAction.isEmpty { payload["candidateAction"] = candidateAction }
        let body = try encoder.encode(payload)
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchAnalystBriefing(projectId: String = "all") async throws -> AnalystBriefingDTO {
        let query = [URLQueryItem(name: "projectId", value: projectId)]
        let url = try configuration.controlCenterURL(pathSegments: ["analyst", "briefing"], queryItems: query)
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchFleetLogs(machineId: String = "all", runtime: String = "all", level: String = "all", limit: Int = 200) async throws -> LlmLogsResponse {
        let query = [
            URLQueryItem(name: "machineId", value: machineId),
            URLQueryItem(name: "runtime", value: runtime),
            URLQueryItem(name: "level", value: level),
            URLQueryItem(name: "limit", value: "\(limit)")
        ]
        let url = try configuration.controlCenterURL(pathSegments: ["fleet", "logs"], queryItems: query)
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func collectFleetLogs(includeRemote: Bool = true) async throws -> LlmLogCollectResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["fleet", "logs", "collect"])
        let body = try encoder.encode(["includeRemote": includeRemote])
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: 30)
    }

    public func fetchFleetCurrency(online: Bool = false) async throws -> FleetCurrencyResponse {
        let query = [URLQueryItem(name: "online", value: online ? "1" : "0")]
        let url = try configuration.controlCenterURL(pathSegments: ["fleet", "currency"], queryItems: query)
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: 20)
    }

    public func manageRemoteModel(
        action: String,
        machineId: String,
        modelName: String,
        targetModelName: String? = nil,
        removeOld: Bool = false,
        force: Bool = false
    ) async throws -> RemoteOperationJobDTO {
        let url = try configuration.controlCenterURL(pathSegments: ["fleet", "models", "manage"])
        struct Body: Encodable {
            let action: String
            let machineId: String
            let modelName: String
            let targetModelName: String?
            let removeOld: Bool
            let force: Bool
        }
        let body = try encoder.encode(Body(action: action, machineId: machineId, modelName: modelName, targetModelName: targetModelName, removeOld: removeOld, force: force))
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func upgradeRemoteServer(machineId: String, runtime: String, dryRun: Bool = true) async throws -> RemoteOperationJobDTO {
        let url = try configuration.controlCenterURL(pathSegments: ["fleet", "server", "upgrade"])
        struct Body: Encodable {
            let machineId: String
            let runtime: String
            let dryRun: Bool
        }
        let body = try encoder.encode(Body(machineId: machineId, runtime: runtime, dryRun: dryRun))
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchFleetOperations() async throws -> FleetOperationsResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["fleet", "operations"])
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func pollFleetOperation(jobId: String) async throws -> RemoteOperationJobDTO {
        let url = try configuration.controlCenterURL(pathSegments: ["fleet", "operations", jobId])
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }
}

public struct LlmLogEntryDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let machine_id: String
    public let runtime: String
    public let source_path: String
    public let source_kind: String
    public let level: String
    public let timestamp: String
    public let model_id: String?
    public let http_status: Int?
    public let latency_ms: Double?
    public let tokens: Int?
    public let tps: Double?
    public let message: String
    public let category: String?
    public let ingested_at: String
}

public struct LlmLogStatsDTO: Codable, Sendable {
    public let total: Int
    public let byMachine: [String: Int]
    public let byRuntime: [String: Int]
    public let byLevel: [String: Int]
    public let recentErrors: [LlmLogEntryDTO]
}

public struct LlmLogsResponse: Codable, Sendable {
    public let logs: [LlmLogEntryDTO]
    public let stats: LlmLogStatsDTO
}

public struct LlmLogCollectResponse: Codable, Sendable {
    public let collectedAt: String
    public let machinesScanned: Int
    public let remoteMachinesAttempted: Int
    public let remoteMachinesSucceeded: Int
    public let ingestedCount: Int
    public let stats: LlmLogStatsDTO
}

public struct ServerCurrencyDTO: Codable, Sendable, Identifiable {
    public var id: String { endpointId }
    public let endpointId: String
    public let machineId: String
    public let machineName: String
    public let runtime: String
    public let url: String
    public let installedVersion: String?
    public let latestVersion: String?
    public let status: String
    public let upgradeSupported: Bool
    public let error: String?
}

public struct ModelCurrencyDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let machineId: String
    public let machineName: String
    public let endpointId: String
    public let runtime: String
    public let modelName: String
    public let status: String
    public let reason: String
    public let recommendedUpgrade: String?
    public let successRate: Double?
    public let attempts: Int?
}

public struct ModelSuggestionDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let machineId: String
    public let machineName: String
    public let runtime: String
    public let modelId: String
    public let category: String
    public let paramsB: Double
    public let fitStatus: String
    public let fitReason: String
    public let rationale: String
    public let priority: Int
}

public struct FleetCurrencySummaryDTO: Codable, Sendable {
    public let totalServers: Int
    public let outdatedServers: Int
    public let totalModels: Int
    public let outdatedModels: Int
    public let underperformingModels: Int
    public let suggestionsCount: Int
}

public struct FleetCurrencyResponse: Codable, Sendable {
    public let checkedAt: String
    public let onlineCheckUsed: Bool
    public let summary: FleetCurrencySummaryDTO
    public let servers: [ServerCurrencyDTO]
    public let models: [ModelCurrencyDTO]
    public let suggestions: [ModelSuggestionDTO]
}

public struct RemoteOperationJobDTO: Codable, Sendable, Identifiable {
    public var id: String { jobId }
    public let jobId: String
    public let action: String
    public let machineId: String
    public let runtime: String
    public let modelName: String?
    public let targetModelName: String?
    public let status: String
    public let progressPct: Int
    public let progressStatus: String
    public let stdout: String
    public let stderr: String
    public let exitCode: Int?
    public let dryRun: Bool?
    public let commandPreview: String?
}

public struct FleetAuditEntryDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let actor: String
    public let action: String
    public let target_machine: String
    public let target_model: String?
    public let runtime: String?
    public let status: String
    public let detail: String?
    public let created_at: String
}

public struct FleetOperationsResponse: Codable, Sendable {
    public let operations: [RemoteOperationJobDTO]
    public let audit: [FleetAuditEntryDTO]
}
