import Foundation
import OSLog
import SwiftUI
import WazirControlCenterCore

@MainActor
@Observable
final class ControlCenterStore {
    enum NavigationItem: String, CaseIterable, Identifiable {
        case overview
        case fleet
        case models
        case endpoints
        case runs

        var id: String { rawValue }

        var title: String {
            switch self {
            case .overview: return "Overview"
            case .fleet: return "Fleet"
            case .models: return "Models"
            case .endpoints: return "Endpoints"
            case .runs: return "Runs"
            }
        }

        var systemImage: String {
            switch self {
            case .overview: return "house"
            case .fleet: return "network"
            case .models: return "brain"
            case .endpoints: return "link"
            case .runs: return "play.circle"
            }
        }
    }

    enum ConnectionState: Equatable {
        case connecting
        case loading
        case connected
        case unauthorized(String)
        case backendUnavailable(String)
        case invalidAPIResponse(String)
        case timedOut(String)
        case partiallyAvailable(String)

        var label: String {
            switch self {
            case .connecting: return "Connecting"
            case .loading: return "Loading"
            case .connected: return "Connected"
            case .unauthorized: return "Unauthorized"
            case .backendUnavailable: return "Backend unavailable"
            case .invalidAPIResponse: return "Invalid API response"
            case .timedOut: return "Timed out"
            case .partiallyAvailable: return "Partially available"
            }
        }

        var detailMessage: String? {
            switch self {
            case .connecting, .loading, .connected:
                return nil
            case .unauthorized(let msg),
                 .backendUnavailable(let msg),
                 .invalidAPIResponse(let msg),
                 .timedOut(let msg),
                 .partiallyAvailable(let msg):
                return msg
            }
        }

        var color: Color {
            switch self {
            case .connected: return .green
            case .connecting, .loading: return .blue
            case .partiallyAvailable: return .orange
            case .unauthorized, .backendUnavailable, .invalidAPIResponse, .timedOut: return .red
            }
        }

        var isBusy: Bool {
            switch self {
            case .connecting, .loading: return true
            default: return false
            }
        }
    }

    enum SectionLoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    var selectedNavigationItem: NavigationItem = .overview
    var connectionState: ConnectionState = .connecting

    var overviewState: SectionLoadState = .idle
    var fleetState: SectionLoadState = .idle
    var modelsState: SectionLoadState = .idle
    var endpointsState: SectionLoadState = .idle
    var runsState: SectionLoadState = .idle

    var overview: OverviewDTO?
    var machines: [MachineDTO] = []
    var endpoints: [EndpointDTO] = []
    var models: [ModelInstanceDTO] = []
    var runs: [RunDTO] = []
    var analyticsStats: BenchmarkStatsDTO?

    var selectedMachineDetail: MachineDTO?
    var selectedRunDetail: RunDetailResponse?
    var endpointTestResults: [String: EndpointTestResponse] = [:]
    var liveEvents: [ControlCenterSSEEvent] = []

    var apiBaseURL: String = ControlPlaneConfiguration.defaultLocalBaseURLString + ControlPlaneConfiguration.controlCenterPathPrefix
    var backendVersion: String?
    var authRole: ControlPlaneRole?
    var credentialSource: CredentialSource?
    var lastSuccessfulRequestAt: Date?
    var startupDurationMs: Int?
    var appBuildIdentifier: String

    var isDiscovering = false
    var discoveryStatusMessage: String?
    var isRunningInference = false
    var lastActionError: String?

    private var client: ControlPlaneClient?
    private var started = false
    private var activeLoadTask: Task<Void, Never>?
    private var sseTask: Task<Void, Never>?
    private var discoveryTask: Task<Void, Never>?
    private var inferenceTask: Task<Void, Never>?

    private let logger = Logger(subsystem: "ai.wazir.control-center", category: "app")
    private let logFileURL: URL

    init() {
        let info = Bundle.main.infoDictionary
        let buildId = (info?["WazirBuildIdentifier"] as? String)
            ?? (info?["CFBundleVersion"] as? String)
            ?? "dev"
        self.appBuildIdentifier = buildId
        self.logFileURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".wazir/logs", isDirectory: true)
            .appendingPathComponent("control-center-macos.log", isDirectory: false)
    }

    func start() async {
        guard !started else { return }
        started = true
        writeLog("App launched build=\(appBuildIdentifier)")
        await connectAndLoad()
    }

    func retry() {
        activeLoadTask?.cancel()
        activeLoadTask = Task { [weak self] in
            await self?.connectAndLoad()
        }
    }

    func cancelActiveRequests() {
        activeLoadTask?.cancel()
        discoveryTask?.cancel()
        inferenceTask?.cancel()
        isDiscovering = false
        isRunningInference = false
        writeLog("Cancelled active requests")
    }

    func connectAndLoad() async {
        let startTime = Date()
        lastActionError = nil
        connectionState = .connecting

        let activeClient: ControlPlaneClient
        do {
            if let existing = client {
                activeClient = existing
            } else {
                let config = try ControlPlaneConfiguration.resolveDefault()
                let created = ControlPlaneClient(configuration: config)
                self.client = created
                self.apiBaseURL = config.controlCenterBaseURL.absoluteString
                activeClient = created
            }
        } catch {
            let mapped = mapConnectionState(from: error)
            connectionState = mapped
            overviewState = .failed(mapped.detailMessage ?? error.localizedDescription)
            writeLog("Configuration error: \(error.localizedDescription)")
            return
        }

        writeLog("Connecting to \(apiBaseURL)")

        do {
            let health = try await activeClient.fetchHealth()
            backendVersion = health.version
            lastSuccessfulRequestAt = Date()
            writeLog("Health OK version=\(health.version)")
        } catch {
            let mapped = mapConnectionState(from: error)
            connectionState = mapped
            overviewState = .failed(mapped.detailMessage ?? error.localizedDescription)
            fleetState = .failed("Skipped: backend unreachable")
            modelsState = .failed("Skipped: backend unreachable")
            endpointsState = .failed("Skipped: backend unreachable")
            runsState = .failed("Skipped: backend unreachable")
            writeLog("Health failed state=\(mapped.label) detail=\(mapped.detailMessage ?? "-")")
            return
        }

        connectionState = .loading
        overviewState = .loading
        fleetState = .loading
        modelsState = .loading
        endpointsState = .loading
        runsState = .loading

        // Overview loads independently of fleet discovery
        do {
            let ov = try await activeClient.fetchOverview()
            overview = ov
            overviewState = .loaded
            lastSuccessfulRequestAt = Date()
            if let summary = await activeClient.currentCredentialSummary() {
                authRole = summary.role
                credentialSource = summary.source
            }
            let elapsedMs = Int(Date().timeIntervalSince(startTime) * 1000)
            startupDurationMs = elapsedMs
            writeLog("Overview loaded in \(elapsedMs)ms machines=\(ov.machines.total) runs=\(ov.runs.total)")
        } catch {
            let mapped = mapConnectionState(from: error)
            connectionState = mapped
            overviewState = .failed(mapped.detailMessage ?? error.localizedDescription)
            writeLog("Overview failed state=\(mapped.label) detail=\(mapped.detailMessage ?? "-")")
            if case .unauthorized = mapped {
                fleetState = .failed("Unauthorized")
                modelsState = .failed("Unauthorized")
                endpointsState = .failed("Unauthorized")
                runsState = .failed("Unauthorized")
                return
            }
        }

        var partialFailures: [String] = []

        async let fleetResult: Result<FleetResponse, Error> = {
            do { return .success(try await activeClient.fetchFleet()) }
            catch { return .failure(error) }
        }()
        async let modelsResult: Result<ModelsResponse, Error> = {
            do { return .success(try await activeClient.fetchModels()) }
            catch { return .failure(error) }
        }()
        async let runsResult: Result<RunsResponse, Error> = {
            do { return .success(try await activeClient.fetchRuns()) }
            catch { return .failure(error) }
        }()
        async let analyticsResult: AnalyticsHistoryResponse? = try? await activeClient.fetchAnalyticsHistory(range: "all")

        let (fleetRes, modelsRes, runsRes, analyticsRes) = await (fleetResult, modelsResult, runsResult, analyticsResult)

        switch fleetRes {
        case .success(let res):
            self.machines = res.machines
            self.endpoints = res.endpoints
            self.fleetState = .loaded
            self.endpointsState = .loaded
            self.lastSuccessfulRequestAt = Date()
        case .failure(let error):
            let msg = error.localizedDescription
            self.fleetState = .failed(msg)
            self.endpointsState = .failed(msg)
            partialFailures.append("fleet")
        }

        switch modelsRes {
        case .success(let res):
            self.models = res.models
            self.modelsState = .loaded
            self.lastSuccessfulRequestAt = Date()
        case .failure(let error):
            self.modelsState = .failed(error.localizedDescription)
            partialFailures.append("models")
        }

        switch runsRes {
        case .success(let res):
            self.runs = res.runs
            self.runsState = .loaded
            self.lastSuccessfulRequestAt = Date()
        case .failure(let error):
            self.runsState = .failed(error.localizedDescription)
            partialFailures.append("runs")
        }

        if let history = analyticsRes {
            self.analyticsStats = history.stats
        }

        if case .loaded = overviewState {
            if partialFailures.isEmpty {
                connectionState = .connected
            } else {
                connectionState = .partiallyAvailable("Failed to load: \(partialFailures.joined(separator: ", "))")
            }
        }

        startSSE(using: activeClient)
    }

    func updateControlPlane(urlString: String, allowRemote: Bool, remoteToken: String?) async {
        do {
            let config = try ControlPlaneConfiguration(baseURLString: urlString, allowRemote: allowRemote)
            if !config.isLoopback, let remoteToken, !remoteToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try DefaultCredentialProvider.saveRemoteCredential(token: remoteToken, identity: config.controlPlaneIdentity)
            }
            UserDefaults.standard.set(config.serverBaseURL.absoluteString, forKey: ControlPlaneConfiguration.userDefaultsBaseURLKey)
            UserDefaults.standard.set(allowRemote, forKey: ControlPlaneConfiguration.userDefaultsAllowRemoteKey)

            sseTask?.cancel()
            client = ControlPlaneClient(configuration: config)
            apiBaseURL = config.controlCenterBaseURL.absoluteString
            writeLog("Switched control plane to \(apiBaseURL) allowRemote=\(allowRemote)")
            await connectAndLoad()
        } catch {
            lastActionError = error.localizedDescription
            connectionState = mapConnectionState(from: error)
        }
    }

    func discoverFleet() {
        guard let client, !isDiscovering else { return }
        isDiscovering = true
        discoveryStatusMessage = "Starting fleet discovery..."
        lastActionError = nil

        discoveryTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isDiscovering = false
            }
            do {
                let res = try await client.discoverFleet(probeInference: false)
                self.machines = res.machines
                self.endpoints = res.endpoints
                self.models = res.modelInstances
                self.fleetState = .loaded
                self.endpointsState = .loaded
                self.modelsState = .loaded
                self.lastSuccessfulRequestAt = Date()
                self.discoveryStatusMessage = "Discovered \(res.machines.count) machines, \(res.endpoints.count) endpoints, \(res.modelInstances.count) models."
                if let ov = try? await client.fetchOverview() {
                    self.overview = ov
                }
                self.writeLog("Fleet discovery completed: machines=\(res.machines.count) endpoints=\(res.endpoints.count)")
            } catch {
                self.lastActionError = "Discovery failed: \(error.localizedDescription)"
                self.discoveryStatusMessage = nil
                self.writeLog("Fleet discovery failed: \(error.localizedDescription)")
            }
        }
    }

    func inspectMachine(id: String) async {
        guard let client else { return }
        do {
            selectedMachineDetail = try await client.fetchMachine(id: id)
            lastSuccessfulRequestAt = Date()
        } catch {
            lastActionError = "Machine inspection failed: \(error.localizedDescription)"
        }
    }

    func testEndpoint(id: String) async {
        guard let client else { return }
        lastActionError = nil
        do {
            let res = try await client.testEndpoint(id: id, probeInference: false)
            endpointTestResults[id] = res
            if let idx = endpoints.firstIndex(where: { $0.id == id }) {
                endpoints[idx] = res.endpoint
            }
            lastSuccessfulRequestAt = Date()
            writeLog("Endpoint tested id=\(id) health=\(res.endpoint.healthLevel)")
        } catch {
            lastActionError = "Endpoint test failed: \(error.localizedDescription)"
        }
    }

    func executeInference(objective: String, machineId: String?, modelId: String?, endpointId: String?) {
        let trimmed = objective.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let client, !trimmed.isEmpty, !isRunningInference else { return }
        isRunningInference = true
        lastActionError = nil

        inferenceTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isRunningInference = false }
            do {
                let req = ExecuteRunRequest(
                    objective: trimmed,
                    projectId: "wazir-macos",
                    machineId: machineId,
                    modelId: modelId,
                    endpointId: endpointId
                )
                let detail = try await client.executeRun(req)
                self.selectedRunDetail = detail
                if let existingIdx = self.runs.firstIndex(where: { $0.id == detail.run.id }) {
                    self.runs[existingIdx] = detail.run
                } else {
                    self.runs.insert(detail.run, at: 0)
                }
                self.runsState = .loaded
                self.lastSuccessfulRequestAt = Date()
                if let ov = try? await client.fetchOverview() {
                    self.overview = ov
                }
                self.writeLog("Inference run id=\(detail.run.id) status=\(detail.run.status)")
            } catch {
                self.lastActionError = "Inference failed: \(error.localizedDescription)"
                self.writeLog("Inference failed: \(error.localizedDescription)")
            }
        }
    }

    func inspectRun(id: String) async {
        guard let client else { return }
        do {
            selectedRunDetail = try await client.fetchRunDetail(id: id)
            lastSuccessfulRequestAt = Date()
        } catch {
            lastActionError = "Failed to load run detail: \(error.localizedDescription)"
        }
    }

    func performRunAction(id: String, action: String) async {
        guard let client else { return }
        do {
            switch action {
            case "pause": _ = try await client.pauseRun(id: id)
            case "resume": _ = try await client.resumeRun(id: id)
            case "cancel": _ = try await client.cancelRun(id: id)
            default: break
            }
            let runsRes = try await client.fetchRuns()
            self.runs = runsRes.runs
            self.selectedRunDetail = try? await client.fetchRunDetail(id: id)
            self.lastSuccessfulRequestAt = Date()
        } catch {
            lastActionError = "Run action '\(action)' failed: \(error.localizedDescription)"
        }
    }

    private func startSSE(using client: ControlPlaneClient) {
        sseTask?.cancel()
        sseTask = Task { [weak self] in
            guard let self else { return }
            do {
                let stream = try await client.streamEvents(afterSeq: 0)
                for try await event in stream {
                    if Task.isCancelled { break }
                    self.liveEvents.insert(event, at: 0)
                    if self.liveEvents.count > 50 {
                        self.liveEvents.removeLast(self.liveEvents.count - 50)
                    }
                    if event.event == "fleet.machine.discovered" {
                        self.discoveryStatusMessage = "Discovered machine event received (\(event.id ?? "-"))"
                    } else if event.event == "fleet.discovered" {
                        if let fleet = try? await client.fetchFleet() {
                            self.machines = fleet.machines
                            self.endpoints = fleet.endpoints
                        }
                        if let ov = try? await client.fetchOverview() {
                            self.overview = ov
                        }
                    } else if event.event == "run.completed" || event.event == "run.failed" {
                        if let runsRes = try? await client.fetchRuns() {
                            self.runs = runsRes.runs
                        }
                    }
                }
            } catch {
                // Non-fatal; user can retry or continue using REST
            }
        }
    }

    private func mapConnectionState(from error: Error) -> ConnectionState {
        guard let clientErr = error as? ControlPlaneClientError else {
            return .backendUnavailable(error.localizedDescription)
        }
        switch clientErr {
        case .unauthorized(let msg), .forbidden(let msg):
            return .unauthorized(msg)
        case .missingCredential(let identity):
            return .unauthorized("No credential found for \(identity). Ensure ~/.wazir/local-operator.token or Keychain item exists.")
        case .timedOut(let msg):
            return .timedOut(msg)
        case .invalidResponse(let msg):
            return .invalidAPIResponse(msg)
        case .backendUnavailable(let msg), .remoteNotAuthorized(let msg), .untrustedRedirect(let msg), .invalidConfiguration(let msg):
            return .backendUnavailable(msg)
        case .httpError(let code, let msg):
            return .invalidAPIResponse("HTTP \(code): \(msg)")
        case .notFound(let msg):
            return .invalidAPIResponse("Not found: \(msg)")
        case .cancelled:
            return .partiallyAvailable("Request cancelled.")
        }
    }

    private func writeLog(_ message: String) {
        logger.info("\(message, privacy: .public)")
        let timestamp = ISO8601DateFormatter().string(from: Date())
        let line = "[\(timestamp)] \(message)\n"
        let dir = logFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: logFileURL.path),
               let handle = try? FileHandle(forWritingTo: logFileURL) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: logFileURL, options: .atomic)
            }
        }
    }
}
