import Foundation

public enum SankeyLens: String, CaseIterable, Codable, Sendable, Identifiable {
    case attempts, tokens, latency, cost, failures, contextPressure = "context_pressure"
    
    public var id: String { rawValue }
    
    public var title: String {
        switch self {
        case .attempts: return "Attempts"
        case .tokens: return "Tokens"
        case .latency: return "Latency"
        case .cost: return "Cost"
        case .failures: return "Failures"
        case .contextPressure: return "Context Pressure"
        }
    }
}

public struct SankeySummaryDTO: Codable, Sendable {
    public let totalAttempts: Int
    public let succeeded: Int
    public let failed: Int
    public let totalTokens: Int
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let wastedTokens: Int?
    public let avgOutputTps: Double?
    public let peakOutputTps: Double?
    public let successRate: Double
    public let efficiencyInsight: String
}

public struct SankeyNodeDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let column: Int
    public let category: String
    public let value: Double
    public let successCount: Int
    public let failureCount: Int
    public let tokens: Int
}

public struct SankeySampleRunDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let projectId: String
    public let objective: String
    public let status: String
    public let machineId: String
    public let modelId: String
    public let pattern: String
    public let tokens: Int
    public let durationMs: Double?
    public let error: String?
    public let createdAt: String
}

public struct SankeyFailureReasonDTO: Codable, Sendable, Identifiable {
    public var id: String { category }
    public let category: String
    public let title: String
    public let count: Int
    public let wastedTokens: Int
    public let fix: String
}

public struct SankeyLinkDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let source: String
    public let target: String
    public let sourceLabel: String?
    public let targetLabel: String?
    public let value: Double
    public let attempts: Int
    public let succeeded: Int?
    public let tokens: Int
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let wastedTokens: Int?
    public let avgLatencyMs: Double
    public let avgOutputTps: Double?
    public let failures: Int
    public let topFailureReasons: [SankeyFailureReasonDTO]?
    public let sampleRuns: [SankeySampleRunDTO]?
}

public struct SankeyResultDTO: Codable, Sendable {
    public let lens: String
    public let windowHours: Int
    public let windowFallback: Bool?
    public let summary: SankeySummaryDTO
    public let nodes: [SankeyNodeDTO]
    public let links: [SankeyLinkDTO]
}

public struct MachineAccountingDTO: Codable, Sendable, Identifiable {
    public var id: String { machineId }
    public let machineId: String
    public let runs: Int
    public let succeeded: Int
    public let failed: Int
    public let tokens: Int
    public let avgLatencyMs: Double
    public let costUsd: Double
}

public struct ModelAccountingDTO: Codable, Sendable, Identifiable {
    public var id: String { model }
    public let model: String
    public let runs: Int
    public let succeeded: Int
    public let failed: Int
    public let tokens: Int
    public let avgLatencyMs: Double
}

public struct ExecutionAccountingDTO: Codable, Sendable {
    public let windowHours: Int
    public let totalRuns: Int
    public let succeededRuns: Int
    public let failedRuns: Int
    public let totalTokens: Int
    public let promptTokens: Int
    public let completionTokens: Int
    public let totalCostUsd: Double
    public let avgLatencyMs: Double
    public let successRate: Double
    public let byMachine: [MachineAccountingDTO]
    public let byModel: [ModelAccountingDTO]
}

public struct AgentGraphNodeDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let kind: String
    public let runs: Int
    public let successRate: Double
    public let status: String
}

public struct AgentGraphEdgeDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let source: String
    public let target: String
    public let weight: Int
    public let label: String
}

public struct AgentGraphDTO: Codable, Sendable {
    public let nodes: [AgentGraphNodeDTO]
    public let edges: [AgentGraphEdgeDTO]
}

public struct ReplayTimelineDTO: Codable, Sendable {
    public let runId: String
    public let run: RunDTO?
    public let stages: [RunStageDTO]
    public let totalDurationMs: Double
}

public struct StudioNodeDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let kind: String?
    public let label: String?
}

public struct StudioEdgeDTO: Codable, Sendable, Identifiable {
    public var id: String { "\(source)->\(target)" }
    public let source: String
    public let target: String
}

public struct StudioTemplateDTO: Codable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let description: String
    public let nodes: [StudioNodeDTO]
    public let edges: [StudioEdgeDTO]
}

public struct StudioTemplatesResponse: Codable, Sendable {
    public let templates: [StudioTemplateDTO]
}

public struct StudioGraphValidationDTO: Codable, Sendable {
    public let valid: Bool
    public let errors: [String]
    public let warnings: [String]
    public let nodeCount: Int
    public let edgeCount: Int
    public let topologicalOrder: [String]
}

public struct AnalystClaimDTO: Codable, Sendable, Identifiable {
    public var id: String { text }
    public let text: String
    public let classification: String
    public let evidenceCount: Int
}

public struct AnalystChartItemDTO: Codable, Sendable, Identifiable {
    public var id: String { label }
    public let label: String
    public let value: Double
}

public struct AnalystChartSpecDTO: Codable, Sendable {
    public let type: String
    public let title: String
    public let items: [AnalystChartItemDTO]
}

public struct AnalystAnswerDTO: Codable, Sendable {
    public let question: String
    public let summary: String
    public let directAnswer: String?
    public let claims: [AnalystClaimDTO]
    public let chartSpec: AnalystChartSpecDTO?
    public let measurementPeriod: String?
    public let recommendedAction: String?
    public let remediationSteps: [String]?
    public let targetWorkspace: String?
    public let actionCategory: String?
    public let proposedRemediationPlan: RemediationPlanDTO?
    public let generatedAt: String
}

extension ControlPlaneClient {
    public func fetchSankey(lens: SankeyLens = .attempts, windowHours: Int = 24) async throws -> SankeyResultDTO {
        let url = try configuration.controlCenterURL(
            pathSegments: ["intelligence", "sankey"],
            queryItems: [
                URLQueryItem(name: "lens", value: lens.rawValue),
                URLQueryItem(name: "windowHours", value: "\(windowHours)")
            ]
        )
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }
    
    public func fetchAccounting(windowHours: Int = 24) async throws -> ExecutionAccountingDTO {
        let url = try configuration.controlCenterURL(
            pathSegments: ["intelligence", "accounting"],
            queryItems: [URLQueryItem(name: "windowHours", value: "\(windowHours)")]
        )
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }
    
    public func fetchAgentGraph(windowHours: Int = 24) async throws -> AgentGraphDTO {
        let url = try configuration.controlCenterURL(
            pathSegments: ["intelligence", "agent-graph"],
            queryItems: [URLQueryItem(name: "windowHours", value: "\(windowHours)")]
        )
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }
    
    public func fetchRunReplay(id: String) async throws -> ReplayTimelineDTO {
        let url = try configuration.controlCenterURL(
            pathSegments: ["runs", id, "replay"],
            queryItems: []
        )
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }
    
    public func fetchStudioTemplates() async throws -> StudioTemplatesResponse {
        let url = try configuration.controlCenterURL(
            pathSegments: ["studio", "templates"],
            queryItems: []
        )
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }
    
    public func validateStudioGraph(nodes: [StudioNodeDTO], edges: [StudioEdgeDTO]) async throws -> StudioGraphValidationDTO {
        let url = try configuration.controlCenterURL(
            pathSegments: ["studio", "validate"],
            queryItems: []
        )
        struct ValidateBody: Encodable {
            let nodes: [StudioNodeDTO]
            let edges: [StudioEdgeDTO]
        }
        let body = try encoder.encode(ValidateBody(nodes: nodes, edges: edges))
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.requestTimeout)
    }
    
    public func askAnalyst(question: String, mode: String? = nil, projectId: String? = nil, contextObject: String? = nil) async throws -> AnalystAnswerDTO {
        let url = try configuration.controlCenterURL(
            pathSegments: ["analyst", "ask"],
            queryItems: []
        )
        struct AskBody: Encodable {
            let question: String
            let mode: String?
            let projectId: String?
            let contextObject: String?
        }
        let body = try encoder.encode(AskBody(question: question, mode: mode, projectId: projectId, contextObject: contextObject))
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchSetup() async throws -> SetupLoadResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["setup"])
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func extractSetup() async throws -> SetupMutationResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["setup", "extract"])
        return try await performRequest(url: url, method: "POST", body: Data("{}".utf8), requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func saveSetup(_ profile: StudioSetupProfileDTO) async throws -> SetupMutationResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["setup", "save"])
        let body = try encoder.encode(profile)
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func verifySetup(_ profile: StudioSetupProfileDTO? = nil) async throws -> SetupMutationResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["setup", "verify"])
        let body = try profile.map { try encoder.encode($0) } ?? Data("{}".utf8)
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: 10)
    }
}

public struct SetupProviderEntryDTO: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let category: String
    public var enabled: Bool
    public let detected: Bool
    public let authConfigured: Bool
    public let configPaths: [String]
    public let binaryPath: String?
    public let endpointUrl: String?
    public let detectedModels: [String]
    public let notes: [String]
    public let verificationStatus: String
    public let latencyMs: Double?
    public let lastVerifiedAt: String?
    public let error: String?
}

public struct SetupFleetNodeEntryDTO: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let host: String?
    public let endpointUrl: String
    public let runtime: String
    public let models: [String]
    public var enabled: Bool
    public let verificationStatus: String
    public let latencyMs: Double?
}

public struct StudioSetupProfileDTO: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public var controlPlaneUrl: String
    public var setupCompleted: Bool
    public var savedAt: String
    public var lastVerifiedAt: String?
    public var providers: [SetupProviderEntryDTO]
    public var fleetNodes: [SetupFleetNodeEntryDTO]
}

public struct SetupLoadResponse: Codable, Sendable {
    public let exists: Bool
    public let path: String
    public let profile: StudioSetupProfileDTO?
}

public struct SetupMutationResponse: Codable, Sendable {
    public let path: String
    public let profile: StudioSetupProfileDTO
    public let syncedMachines: Int?
    public let syncedEndpoints: Int?
}

public struct StudioSnapshotCache: Codable, Sendable {
    public let savedAt: Date
    public let apiBaseURL: String
    public let backendVersion: String?
    public let overview: OverviewDTO?
    public let sankey: SankeyResultDTO?
    public let machines: [MachineDTO]
    public let endpoints: [EndpointDTO]
    public let models: [ModelInstanceDTO]
    public let runs: [RunDTO]
    public let accounting: ExecutionAccountingDTO?
    public let recommendations: [OptimizationRecommendationDTO]
    public let studioTemplates: [StudioTemplateDTO]

    public init(
        savedAt: Date,
        apiBaseURL: String,
        backendVersion: String?,
        overview: OverviewDTO?,
        sankey: SankeyResultDTO?,
        machines: [MachineDTO],
        endpoints: [EndpointDTO],
        models: [ModelInstanceDTO],
        runs: [RunDTO],
        accounting: ExecutionAccountingDTO?,
        recommendations: [OptimizationRecommendationDTO],
        studioTemplates: [StudioTemplateDTO]
    ) {
        self.savedAt = savedAt
        self.apiBaseURL = apiBaseURL
        self.backendVersion = backendVersion
        self.overview = overview
        self.sankey = sankey
        self.machines = machines
        self.endpoints = endpoints
        self.models = models
        self.runs = runs
        self.accounting = accounting
        self.recommendations = recommendations
        self.studioTemplates = studioTemplates
    }
}
