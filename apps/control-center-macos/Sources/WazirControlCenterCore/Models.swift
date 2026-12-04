import Foundation

public enum ControlPlaneJSON {
    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let str = try container.decode(String.self)
            if let date = parseISO8601(str) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date: \(str)")
        }
        return decoder
    }

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func parseISO8601(_ string: String) -> Date? {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFractional.date(from: string) {
            return d
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let d = standard.date(from: string) {
            return d
        }
        return nil
    }
}

private extension KeyedDecodingContainer {
    func decodeFlexibleBool(forKey key: Key, default defaultValue: Bool = false) throws -> Bool {
        if let boolVal = try? decodeIfPresent(Bool.self, forKey: key) {
            return boolVal
        }
        if let intVal = try? decodeIfPresent(Int.self, forKey: key) {
            return intVal != 0
        }
        return defaultValue
    }
}

public enum JSONValue: Codable, Sendable, Equatable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([JSONValue].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: JSONValue].self) {
            self = .object(obj)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .int(let i): try container.encode(i)
        case .double(let d): try container.encode(d)
        case .bool(let b): try container.encode(b)
        case .object(let o): try container.encode(o)
        case .array(let a): try container.encode(a)
        case .null: try container.encodeNil()
        }
    }
}

public struct HealthDTO: Codable, Sendable, Equatable {
    public struct AuthStatusDTO: Codable, Sendable, Equatable {
        public let operatorToken: Bool
        public let viewerToken: Bool
        public let registrationToken: Bool
    }

    public let status: String
    public let name: String
    public let version: String
    public let auth: AuthStatusDTO
}

public struct ReadinessDTO: Codable, Sendable, Equatable {
    public struct CheckResultDTO: Codable, Sendable, Equatable {
        public let ok: Bool
        public let error: String?
    }

    public let status: String
    public let version: String
    public let checks: [String: CheckResultDTO]
}

public struct OverviewDTO: Codable, Sendable, Equatable {
    public struct MachineCounts: Codable, Sendable, Equatable {
        public let total: Int
        public let online: Int
        public let degraded: Int
        public let offline: Int
    }

    public struct ModelCounts: Codable, Sendable, Equatable {
        public let total: Int
        public let loaded: Int
        public let executing: Int
    }

    public struct EndpointCounts: Codable, Sendable, Equatable {
        public let total: Int
        public let healthy: Int
        public let degraded: Int
    }

    public struct RunCounts: Codable, Sendable, Equatable {
        public let total: Int
        public let active: Int
        public let completed: Int
        public let failed: Int
    }

    public let machines: MachineCounts
    public let models: ModelCounts
    public let endpoints: EndpointCounts
    public let runs: RunCounts
}

public struct MachineDTO: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let platform: String
    public let arch: String
    public let status: String
    public let address: String?
    public let sshAlias: String?
    public let ramGb: Double?
    public let vramGb: Double?
    public let cpuCores: Int?
    public let gpuName: String?
    public let gpuUtil: Double?
    public let memUsedGb: Double?
    public let thermalC: Double?
    public let source: String
    public let lastSeenAt: Date
    public let metadataJson: String?

    enum CodingKeys: String, CodingKey {
        case id, name, platform, arch, status, address, source
        case sshAlias = "ssh_alias"
        case ramGb = "ram_gb"
        case vramGb = "vram_gb"
        case cpuCores = "cpu_cores"
        case gpuName = "gpu_name"
        case gpuUtil = "gpu_util"
        case memUsedGb = "mem_used_gb"
        case thermalC = "thermal_c"
        case lastSeenAt = "last_seen_at"
        case metadataJson = "metadata_json"
    }
}

public struct EndpointDTO: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let machineId: String
    public let runtime: String
    public let url: String
    public let port: Int
    public let proto: String
    public let authRequired: Bool
    public let healthLevel: String
    public let reachabilityOk: Bool
    public let serviceOk: Bool
    public let modelAvailable: Bool
    public let inferenceOk: Bool
    public let workloadOk: Bool
    public let latencyMs: Double?
    public let lastCheckedAt: Date
    public let error: String?

    enum CodingKeys: String, CodingKey {
        case id, runtime, url, port, error
        case machineId = "machine_id"
        case proto = "protocol"
        case authRequired = "auth_required"
        case healthLevel = "health_level"
        case reachabilityOk = "reachability_ok"
        case serviceOk = "service_ok"
        case modelAvailable = "model_available"
        case inferenceOk = "inference_ok"
        case workloadOk = "workload_ok"
        case latencyMs = "latency_ms"
        case lastCheckedAt = "last_checked_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        machineId = try c.decode(String.self, forKey: .machineId)
        runtime = try c.decode(String.self, forKey: .runtime)
        url = try c.decode(String.self, forKey: .url)
        port = try c.decode(Int.self, forKey: .port)
        proto = try c.decode(String.self, forKey: .proto)
        authRequired = try c.decodeFlexibleBool(forKey: .authRequired)
        healthLevel = try c.decode(String.self, forKey: .healthLevel)
        reachabilityOk = try c.decodeFlexibleBool(forKey: .reachabilityOk)
        serviceOk = try c.decodeFlexibleBool(forKey: .serviceOk)
        modelAvailable = try c.decodeFlexibleBool(forKey: .modelAvailable)
        inferenceOk = try c.decodeFlexibleBool(forKey: .inferenceOk)
        workloadOk = try c.decodeFlexibleBool(forKey: .workloadOk)
        latencyMs = try c.decodeIfPresent(Double.self, forKey: .latencyMs)
        lastCheckedAt = try c.decode(Date.self, forKey: .lastCheckedAt)
        error = try c.decodeIfPresent(String.self, forKey: .error)
    }
}

public struct ModelInstanceDTO: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let modelId: String
    public let machineId: String
    public let runtime: String
    public let endpointId: String
    public let state: String
    public let contextLimit: Int?
    public let vramGb: Double?
    public let quantization: String?
    public let compatibility: String
    public let lastSeenAt: Date

    enum CodingKeys: String, CodingKey {
        case id, runtime, state, quantization, compatibility
        case modelId = "model_id"
        case machineId = "machine_id"
        case endpointId = "endpoint_id"
        case contextLimit = "context_limit"
        case vramGb = "vram_gb"
        case lastSeenAt = "last_seen_at"
    }
}

public struct RunDTO: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let correlationId: String
    public let projectId: String
    public let objective: String
    public let authority: String
    public let pattern: String
    public let status: String
    public let machineId: String?
    public let modelId: String?
    public let endpointId: String?
    public let output: String?
    public let ttftMs: Double?
    public let tps: Double?
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let durationMs: Double?
    public let costUsd: Double?
    public let error: String?
    public let createdAt: Date
    public let updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id, objective, authority, pattern, status, output, tps, error
        case correlationId = "correlation_id"
        case projectId = "project_id"
        case machineId = "machine_id"
        case modelId = "model_id"
        case endpointId = "endpoint_id"
        case ttftMs = "ttft_ms"
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case durationMs = "duration_ms"
        case costUsd = "cost_usd"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

public struct RunStageDTO: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let runId: String
    public let stageIndex: Int
    public let label: String
    public let status: String
    public let machineId: String?
    public let modelId: String?
    public let startedAt: Date?
    public let finishedAt: Date?
    public let detail: String?

    enum CodingKeys: String, CodingKey {
        case id, label, status, detail
        case runId = "run_id"
        case stageIndex = "stage_index"
        case machineId = "machine_id"
        case modelId = "model_id"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
    }
}

public struct FleetResponse: Codable, Sendable, Equatable {
    public let machines: [MachineDTO]
    public let endpoints: [EndpointDTO]
}

public struct FleetDiscoveryResponse: Codable, Sendable, Equatable {
    public let machines: [MachineDTO]
    public let endpoints: [EndpointDTO]
    public let modelInstances: [ModelInstanceDTO]
    public let discoveredAt: String
}

public struct ModelsResponse: Codable, Sendable, Equatable {
    public let models: [ModelInstanceDTO]
}

public struct EndpointsResponse: Codable, Sendable, Equatable {
    public let endpoints: [EndpointDTO]
}

public struct EndpointTestResponse: Codable, Sendable, Equatable {
    public let endpoint: EndpointDTO
    public let models: [ModelInstanceDTO]?
}

public struct RunsResponse: Codable, Sendable, Equatable {
    public let runs: [RunDTO]
}

public struct RunDetailResponse: Codable, Sendable, Equatable {
    public let run: RunDTO
    public let stages: [RunStageDTO]
}

public struct RunActionResponse: Codable, Sendable, Equatable {
    public let success: Bool
}

public struct TopologyNodeDTO: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let kind: String
    public let label: String
    public let status: String
    public let metrics: [String: JSONValue]
}

public struct TopologyEdgeDTO: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let source: String
    public let target: String
    public let kind: String
    public let label: String?
    public let latencyMs: Double?
}

public struct TopologyGraphDTO: Codable, Sendable, Equatable {
    public let lens: String
    public let nodes: [TopologyNodeDTO]
    public let edges: [TopologyEdgeDTO]
    public let generatedAt: String
}

public struct AdapterDTO: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let baseModel: String
    public let format: String
    public let state: String
    public let machineId: String
    public let runtime: String
    public let rank: Int?
    public let alpha: Double?
    public let memoryOverheadMB: Double?
    public let path: String?
}

public struct AdaptersResponse: Codable, Sendable, Equatable {
    public let adapters: [AdapterDTO]
}

public struct ExecutionPatternDTO: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let label: String
    public let description: String
    public let supportsLoopback: Bool
    public let defaultStages: [String]
}

public struct PatternsResponse: Codable, Sendable, Equatable {
    public let patterns: [ExecutionPatternDTO]
}

public struct ConfigVersionDTO: Codable, Identifiable, Sendable, Equatable {
    public var id: String { "\(configId):v\(version)" }
    public let configId: String
    public let version: Int
    public let parentVersion: Int?
    public let projectId: String
    public let authority: String
    public let pattern: String
    public let data: [String: JSONValue]
    public let contentHash: String
    public let status: String
    public let createdAt: String
}

public struct ConfigsResponse: Codable, Sendable, Equatable {
    public let versions: [ConfigVersionDTO]
}

public struct BenchmarkStatsDTO: Codable, Sendable, Equatable {
    public let count: Int
    public let medianMs: Double
    public let p95Ms: Double
    public let minMs: Double
    public let maxMs: Double
    public let passRate: Double
    public let avgTps: Double
}

public struct PerformanceHistoryDTO: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let runId: String?
    public let machineId: String
    public let modelId: String
    public let runtime: String
    public let workload: String
    public let ttftMs: Double?
    public let tps: Double?
    public let durationMs: Double?
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let costUsd: Double?
    public let passed: Bool
    public let coldStart: Bool
    public let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, runtime, workload, tps, passed
        case runId = "run_id"
        case machineId = "machine_id"
        case modelId = "model_id"
        case ttftMs = "ttft_ms"
        case durationMs = "duration_ms"
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case costUsd = "cost_usd"
        case coldStart = "cold_start"
        case createdAt = "created_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        runId = try c.decodeIfPresent(String.self, forKey: .runId)
        machineId = try c.decode(String.self, forKey: .machineId)
        modelId = try c.decode(String.self, forKey: .modelId)
        runtime = try c.decode(String.self, forKey: .runtime)
        workload = try c.decode(String.self, forKey: .workload)
        ttftMs = try c.decodeIfPresent(Double.self, forKey: .ttftMs)
        tps = try c.decodeIfPresent(Double.self, forKey: .tps)
        durationMs = try c.decodeIfPresent(Double.self, forKey: .durationMs)
        inputTokens = try c.decodeIfPresent(Int.self, forKey: .inputTokens)
        outputTokens = try c.decodeIfPresent(Int.self, forKey: .outputTokens)
        costUsd = try c.decodeIfPresent(Double.self, forKey: .costUsd)
        passed = try c.decodeFlexibleBool(forKey: .passed)
        coldStart = try c.decodeFlexibleBool(forKey: .coldStart)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
    }
}

public struct AnalyticsHistoryResponse: Codable, Sendable, Equatable {
    public let stats: BenchmarkStatsDTO
    public let records: [PerformanceHistoryDTO]
}

public struct OptimizationRecommendationDTO: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let category: String
    public let title: String
    public let currentConfig: [String: JSONValue]
    public let proposedConfig: [String: JSONValue]
    public let evidenceCount: Int
    public let estimatedImprovement: String
    public let confidence: Double
    public let risks: [String]
    public let rollbackProcedure: String
}

public struct OptimizationRecommendationsResponse: Codable, Sendable, Equatable {
    public let recommendations: [OptimizationRecommendationDTO]
}

public struct ControlCenterSSEEvent: Sendable, Equatable {
    public let id: String?
    public let event: String
    public let data: String

    public init(id: String? = nil, event: String, data: String) {
        self.id = id
        self.event = event
        self.data = data
    }
}

public struct FleetDiscoverRequest: Codable, Sendable, Equatable {
    public let probeInference: Bool
    public let timeoutMs: Int?

    public init(probeInference: Bool = false, timeoutMs: Int? = nil) {
        self.probeInference = probeInference
        self.timeoutMs = timeoutMs
    }
}

public struct EndpointTestRequest: Codable, Sendable, Equatable {
    public let probeInference: Bool
    public let timeoutMs: Int?

    public init(probeInference: Bool = false, timeoutMs: Int? = nil) {
        self.probeInference = probeInference
        self.timeoutMs = timeoutMs
    }
}

public struct ExecuteRunRequest: Codable, Sendable, Equatable {
    public let objective: String
    public let projectId: String?
    public let machineId: String?
    public let modelId: String?
    public let endpointId: String?
    public let authority: String?
    public let pattern: String?
    public let maxTokens: Int?
    public let temperature: Double?

    public init(
        objective: String,
        projectId: String? = nil,
        machineId: String? = nil,
        modelId: String? = nil,
        endpointId: String? = nil,
        authority: String? = nil,
        pattern: String? = nil,
        maxTokens: Int? = nil,
        temperature: Double? = nil
    ) {
        self.objective = objective
        self.projectId = projectId
        self.machineId = machineId
        self.modelId = modelId
        self.endpointId = endpointId
        self.authority = authority
        self.pattern = pattern
        self.maxTokens = maxTokens
        self.temperature = temperature
    }
}
