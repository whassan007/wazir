import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Canonical bridge between Wazir Fleet (SwiftUI / FleetCore) and Wazir's
/// authoritative TypeScript/Node.js control plane (`~/.wazir` state directory
/// and `/api/v1/fleet/*` / `/api/v1/studio/*` endpoints).
public struct WazirControlPlaneBridge: Sendable {
    public static let wireVersion: Int = 2
    public let wazirHomeURL: URL
    public let controllerURL: URL
    public let bearerToken: String?
    public let projectId: String

    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) {
        if let customHome = environment["WAZIR_HOME"], !customHome.isEmpty {
            self.wazirHomeURL = URL(fileURLWithPath: customHome, isDirectory: true)
        } else {
            self.wazirHomeURL = fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".wazir", isDirectory: true)
        }

        let rawUrl = environment["WAZIR_CONTROLLER_URL"]
            ?? environment["WAZIR_API_URL"]
            ?? "http://127.0.0.1:4800"
        self.controllerURL = URL(string: rawUrl) ?? URL(string: "http://127.0.0.1:4800")!
        self.bearerToken = environment["WAZIR_API_TOKEN"]
        self.projectId = environment["WAZIR_PROJECT_ID"] ?? "default"
    }

    public var sharedFleetStateURL: URL {
        wazirHomeURL.appendingPathComponent("fleet-state.json")
    }

    public var sharedHostsConfigURL: URL {
        wazirHomeURL.appendingPathComponent("hosts.json")
    }

    public struct SharedFleetSnapshot: Codable, Sendable, Equatable {
        public var schemaVersion: Int
        public var updatedAt: String
        public var source: String
        public var hosts: [SharedHostRecord]

        public init(
            schemaVersion: Int = 1,
            updatedAt: String = ISO8601DateFormatter().string(from: Date()),
            source: String = "wazir-fleet-swiftui",
            hosts: [SharedHostRecord]
        ) {
            self.schemaVersion = schemaVersion
            self.updatedAt = updatedAt
            self.source = source
            self.hosts = hosts
        }
    }

    public struct SharedHostRecord: Codable, Sendable, Equatable {
        public var id: String
        public var name: String
        public var online: Bool
        public var address: String?
        public var latencyMS: Double?
        public var loadedModels: [String]
        public var installedModels: [String]

        public init(
            id: String,
            name: String,
            online: Bool,
            address: String? = nil,
            latencyMS: Double? = nil,
            loadedModels: [String] = [],
            installedModels: [String] = []
        ) {
            self.id = id
            self.name = name
            self.online = online
            self.address = address
            self.latencyMS = latencyMS
            self.loadedModels = loadedModels
            self.installedModels = installedModels
        }
    }

    public func exportSnapshot(from config: FleetConfig, state: FleetState) throws {
        try FileManager.default.createDirectory(at: wazirHomeURL, withIntermediateDirectories: true)
        let records: [SharedHostRecord] = config.hosts.map { host in
            let hs = state.hosts[host.id]
            let online: Bool
            let address: String?
            let latencyMS: Double?
            if case .online(let ms, let addr)? = hs?.reachability {
                online = true
                address = addr
                latencyMS = ms
            } else {
                online = false
                address = nil
                latencyMS = nil
            }
            let models = hs?.runtimes.values.flatMap(\.models) ?? []
            let loaded = models.filter(\.isLoaded).map(\.name)
            let installed = models.map(\.name)
            return SharedHostRecord(
                id: host.id,
                name: host.name,
                online: online,
                address: address,
                latencyMS: latencyMS,
                loadedModels: loaded,
                installedModels: installed
            )
        }
        let snapshot = SharedFleetSnapshot(hosts: records)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot)
        try data.write(to: sharedFleetStateURL, options: .atomic)
    }

    public func readSnapshot() throws -> SharedFleetSnapshot? {
        guard FileManager.default.fileExists(atPath: sharedFleetStateURL.path) else {
            return nil
        }
        let data = try Data(contentsOf: sharedFleetStateURL)
        return try JSONDecoder().decode(SharedFleetSnapshot.self, from: data)
    }

    // MARK: - Unified Control-Plane v2 Wire Client

    public struct ControlPlaneSnapshotDTO: Codable, Sendable, Equatable {
        public var wireVersion: Int
        public var generatedAt: String
        public var source: String
        public var surfaces: [String]
        public var hosts: [SharedHostRecord]
        public var learning: LearningGovernanceDTO
    }

    public struct LearningGovernanceDTO: Codable, Sendable, Equatable {
        public var governanceLevel: Int
        public var governanceMode: String
        public var activePolicyVersion: Int
        public var observationCount: Int
        public var infrastructureEventCount: Int
        public var promotedLessonCount: Int
        public var totalLessonCount: Int
    }

    public struct PreFlightCheckDTO: Codable, Sendable, Equatable {
        public var id: Int
        public var name: String
        public var passed: Bool
        public var detail: String
    }

    public struct PreFlightValidationDTO: Codable, Sendable, Equatable {
        public var valid: Bool
        public var checks: [PreFlightCheckDTO]
        public var blockers: [String]
    }

    public struct ControlPlanePlanResponseDTO: Codable, Sendable, Equatable {
        public var wireVersion: Int
        public var dryRun: Bool
        public var input: String
        public var projectId: String
        public var selectedHostId: String
        public var selectedModelId: String
        public var preFlight: PreFlightValidationDTO
    }

    public struct BehavioralLessonDTO: Codable, Sendable, Equatable, Identifiable {
        public var id: String
        public var scope: String
        public var projectId: String
        public var taskCategory: String
        public var role: String
        public var correctiveDirective: String
        public var confidence: Double
        public var status: String
    }

    private func authorizedRequest(path: String, method: String = "GET", body: Data? = nil) -> URLRequest {
        let url = controllerURL.appendingPathComponent(path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = bearerToken, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = body
        return req
    }

    public func fetchSnapshot(session: URLSession = .shared) async throws -> ControlPlaneSnapshotDTO {
        let req = authorizedRequest(path: "api/v1/control-plane/snapshot?projectId=\(projectId)")
        let (data, _) = try await session.data(for: req)
        return try JSONDecoder().decode(ControlPlaneSnapshotDTO.self, from: data)
    }

    public func submitPreFlightPlan(
        input: String,
        localOnly: Bool = false,
        dryRun: Bool = true,
        session: URLSession = .shared
    ) async throws -> ControlPlanePlanResponseDTO {
        let payload: [String: Any] = [
            "input": input,
            "projectId": projectId,
            "localOnly": localOnly,
            "dryRun": dryRun
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let req = authorizedRequest(path: "api/v1/control-plane/plan", method: "POST", body: body)
        let (data, _) = try await session.data(for: req)
        return try JSONDecoder().decode(ControlPlanePlanResponseDTO.self, from: data)
    }

    public func triggerHostWake(hostId: String, session: URLSession = .shared) async throws -> Data {
        let req = authorizedRequest(path: "api/v1/control-plane/hosts/\(hostId)/wake", method: "POST", body: Data("{}".utf8))
        let (data, _) = try await session.data(for: req)
        return data
    }
}
