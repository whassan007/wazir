import Foundation
import OSLog
import SwiftUI
import WazirControlCenterCore

@MainActor
@Observable
final class ControlCenterStore {
    enum NavigationItem: String, CaseIterable, Identifiable {
        case intelligence
        case universe
        case overview
        case fleet
        case models
        case endpoints
        case runs
        case studio
        case optimization
        case analyst
        case logs
        case lifecycle
        case setup

        var id: String { rawValue }

        var title: String {
            switch self {
            case .intelligence: return "Execution Flow"
            case .universe: return "Fleet Universe"
            case .overview: return "Overview"
            case .fleet: return "Fleet"
            case .models: return "Models"
            case .endpoints: return "Endpoints"
            case .runs: return "Runs & Replay"
            case .studio: return "Workflow Studio"
            case .optimization: return "Optimization Lab"
            case .analyst: return "AI Analyst"
            case .logs: return "LLM Logs"
            case .lifecycle: return "Updates & Models"
            case .setup: return "Setup & Providers"
            }
        }

        var systemImage: String {
            switch self {
            case .intelligence: return "arrow.triangle.branch"
            case .universe: return "globe"
            case .overview: return "house"
            case .fleet: return "desktopcomputer"
            case .models: return "brain"
            case .endpoints: return "link"
            case .runs: return "play.circle"
            case .studio: return "point.3.connected.trianglepath.dotted"
            case .optimization: return "wand.and.stars"
            case .analyst: return "sparkles"
            case .logs: return "doc.text.magnifyingglass"
            case .lifecycle: return "arrow.triangle.2.circlepath.circle"
            case .setup: return "slider.horizontal.3"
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

    var selectedNavigationItem: NavigationItem = .intelligence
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

    // Studio & Intelligence State
    var sankey: SankeyResultDTO?
    var sankeyV7: SankeyV7ResultDTO?
    var selectedPerspective: SankeyPerspective = .project
    var selectedLens: SankeyLens = .attempts
    var selectedLensV7: SankeyLensV7 = .attempts
    var selectedWindowHours: Int = 0
    var selectedProject: String = "all"
    var availableProjects: [String] = []
    var selectedProjectsFilter: Set<String> = []
    var executiveOverview: ExecutiveOverviewDTO?
    var canonicalFleet: CanonicalFleetResponse?
    var dataQuality: DataQualityReportDTO?
    var modelCatalog: ModelCatalogResponse?
    var modelFitResults: ModelFitResponse?
    var endpointObservatory: EndpointObservatoryResponse?
    var runsInvestigation: RunsInvestigationResponse?
    var generatedWorkflow: WorkflowGenerationResponse?
    var goalOptimization: GoalOptimizationResponse?
    var selectedOptimizationGoal: String = "balanced"
    var analystBriefing: AnalystBriefingDTO?
    var analystContextLabel: String?
    var showDiagnosticsPopover: Bool = false
    var accounting: ExecutionAccountingDTO?
    var agentGraph: AgentGraphDTO?
    var selectedReplay: ReplayTimelineDTO?
    var recommendations: [OptimizationRecommendationDTO] = []
    var studioTemplates: [StudioTemplateDTO] = []
    var selectedTemplateId: String = ""
    var studioNodes: [StudioNodeDTO] = []
    var studioEdges: [StudioEdgeDTO] = []
    var studioValidation: StudioGraphValidationDTO?
    var analystQuestion: String = ""
    var selectedAnalystMode: String = "failure"
    var isAskingAnalyst: Bool = false
    var analystError: String? = nil
    var analystAnswer: AnalystAnswerDTO?
    var llmLogs: [LlmLogEntryDTO] = []
    var llmLogStats: LlmLogStatsDTO?
    var fleetCurrency: FleetCurrencyResponse?
    var remoteOperations: [RemoteOperationJobDTO] = []
    var fleetAudit: [FleetAuditEntryDTO] = []
    var isCollectingLogs: Bool = false
    var isCheckingCurrency: Bool = false
    var activeOperationJob: RemoteOperationJobDTO?
    var inspectorTitle: String = "Inspector"
    var inspectorJSON: String = "Select any node, flow, machine, or run to inspect."
    var isCommandPalettePresented: Bool = false
    var isInspectorVisible: Bool = false

    // Setup & Cache State
    var sankeyState: SectionLoadState = .idle
    var setupState: SectionLoadState = .idle
    var setupProfile: StudioSetupProfileDTO?
    var setupFilePath: String = "~/.wazir/studio-setup.json"
    var setupStatusMessage: String?
    var isSyncingBackground: Bool = false
    var isExtractingSetup: Bool = false
    var isVerifyingSetup: Bool = false
    var isSavingSetup: Bool = false
    var loadedFromCacheAt: Date?

    var apiBaseURL: String = ControlPlaneConfiguration.defaultLocalBaseURLString + ControlPlaneConfiguration.controlCenterPathPrefix
    var backendVersion: String?
    var authRole: ControlPlaneRole?
    var credentialSource: CredentialSource?
    var lastSuccessfulRequestAt: Date?
    var startupDurationMs: Int?
    var appBuildIdentifier: String

    var isDiscovering = false
    var discoveryStatusMessage: String?

    // Remediation Command Center State
    var remediationIncidents: [RemediationIncidentDTO] = []
    var selectedRemediationIncident: RemediationIncidentDTO?
    var activeRemediationPlan: RemediationPlanDTO?
    var remediationComparison: RemediationComparisonDTO?
    var remediationPipeline: RemediationPipelineDTO?
    var compatibilityReport: ComponentCompatibilityDTO?
    var remediationTerminalLog: String = "[terminal] Ready."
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

    private static func resolveWazirHomeURL() -> URL {
        if let raw = ProcessInfo.processInfo.environment["WAZIR_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            return URL(fileURLWithPath: raw, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".wazir", isDirectory: true)
    }

    init() {
        let info = Bundle.main.infoDictionary
        let buildId = (info?["WazirBuildIdentifier"] as? String)
            ?? (info?["CFBundleVersion"] as? String)
            ?? "dev"
        self.appBuildIdentifier = buildId
        self.logFileURL = Self.resolveWazirHomeURL()
            .appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent("control-center-macos.log", isDirectory: false)
        hydrateFromLocalCache()
    }

    private func hydrateFromLocalCache() {
        let t0 = Date()
        let wazirDir = Self.resolveWazirHomeURL()
        let setupURL = wazirDir.appendingPathComponent("studio-setup.json")
        let snapshotURL = wazirDir.appendingPathComponent("studio-snapshot.json")
        let decoder = ControlPlaneJSON.makeDecoder()

        if let setupData = try? Data(contentsOf: setupURL),
           let profile = try? decoder.decode(StudioSetupProfileDTO.self, from: setupData) {
            self.setupProfile = profile
            self.setupState = .loaded
        }

        if let snapData = try? Data(contentsOf: snapshotURL),
           let snap = try? decoder.decode(StudioSnapshotCache.self, from: snapData) {
            self.overview = snap.overview
            self.sankey = snap.sankey
            self.machines = snap.machines
            self.endpoints = snap.endpoints
            self.models = snap.models
            self.runs = snap.runs
            self.accounting = snap.accounting
            self.recommendations = snap.recommendations
            self.studioTemplates = snap.studioTemplates
            if let v = snap.backendVersion { self.backendVersion = v }
            self.loadedFromCacheAt = snap.savedAt
            if snap.sankey != nil { self.sankeyState = .loaded }
            if snap.overview != nil { self.overviewState = .loaded }
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            writeLog("Hydrated from local snapshot in \(ms)ms")
        }
    }

    private func saveSnapshotToDisk() {
        let wazirDir = Self.resolveWazirHomeURL()
        try? FileManager.default.createDirectory(at: wazirDir, withIntermediateDirectories: true)
        let snapshotURL = wazirDir.appendingPathComponent("studio-snapshot.json")
        let snap = StudioSnapshotCache(
            savedAt: Date(),
            apiBaseURL: apiBaseURL,
            backendVersion: backendVersion,
            overview: overview,
            sankey: sankey,
            machines: machines,
            endpoints: endpoints,
            models: models,
            runs: Array(runs.prefix(100)),
            accounting: accounting,
            recommendations: recommendations,
            studioTemplates: studioTemplates
        )
        if let data = try? ControlPlaneJSON.makeEncoder().encode(snap) {
            try? data.write(to: snapshotURL, options: .atomic)
        }
    }

    func start() async {
        guard !started else { return }
        started = true
        writeLog("App launched build=\(appBuildIdentifier)")
        async let phase1Connect: Void = connectAndLoad()
        async let phase1Sankey: Void = loadSankey()
        _ = await (phase1Connect, phase1Sankey)
        Task { [weak self] in
            await self?.loadStudioData()
            await self?.loadV7Observatories()
        }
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
                    } else if event.event.hasPrefix("remediation.") {
                        self.remediationTerminalLog += "\n[\(event.event)] \(event.data)"
                        if let activeId = self.activeRemediationPlan?.remediationId,
                           let updated = try? await client.getRemediationPlan(remediationId: activeId) {
                            self.activeRemediationPlan = updated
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

    func refresh() async {
        async let c: Void = connectAndLoad()
        async let s: Void = loadSankey()
        async let d: Void = loadStudioData()
        async let v7: Void = loadV7Observatories()
        _ = await (c, s, d, v7)
    }

    func loadSankey() async {
        if sankey == nil { sankeyState = .loading }
        isSyncingBackground = true
        defer { isSyncingBackground = false }
        do {
            let projList = selectedProject == "all" ? Array(selectedProjectsFilter) : [selectedProject]
            async let v7Task = client?.fetchSankeyV7(perspective: selectedPerspective, lens: selectedLensV7, projects: projList, windowHours: selectedWindowHours)
            async let legacyTask = client?.fetchSankey(lens: selectedLens, windowHours: selectedWindowHours == 0 ? 720 : selectedWindowHours)
            if let v7 = try await v7Task {
                sankeyV7 = v7
                availableProjects = v7.availableProjects
            }
            sankey = try await legacyTask
            sankeyState = .loaded
            saveSnapshotToDisk()
        } catch {
            sankeyState = .failed(error.localizedDescription)
            writeLog("loadSankey failed: \(error.localizedDescription)")
        }
    }

    func loadV7Observatories() async {
        guard let activeClient = client else { return }
        async let execTask = try? activeClient.fetchExecutiveOverview(projectId: selectedProject, windowHours: selectedWindowHours)
        async let fleetTask = try? activeClient.fetchCanonicalFleet()
        async let dqTask = try? activeClient.fetchDataQuality()
        async let catTask = try? activeClient.fetchModelCatalog()
        async let epTask = try? activeClient.fetchEndpointObservatory()
        async let runsTask = try? activeClient.fetchRunsInvestigation(projectId: selectedProject, status: "all", limit: 100)
        async let optTask = try? activeClient.analyzeOptimizationGoals(goal: selectedOptimizationGoal)
        async let briefTask = try? activeClient.fetchAnalystBriefing(projectId: selectedProject)

        if let v = await execTask { executiveOverview = v }
        if let v = await fleetTask { canonicalFleet = v }
        if let v = await dqTask { dataQuality = v }
        if let v = await catTask { modelCatalog = v }
        if let v = await epTask { endpointObservatory = v }
        if let v = await runsTask { runsInvestigation = v }
        if let v = await optTask { goalOptimization = v }
        if let v = await briefTask { analystBriefing = v }
        await loadFleetLogs()
        await loadFleetCurrency(online: false)
    }

    func loadFleetLogs(machineId: String = "all", runtime: String = "all", level: String = "all") async {
        guard let activeClient = client else { return }
        if let res = try? await activeClient.fetchFleetLogs(machineId: machineId, runtime: runtime, level: level) {
            llmLogs = res.logs
            llmLogStats = res.stats
        }
    }

    func collectFleetLogs(includeRemote: Bool = true) async {
        guard let activeClient = client, !isCollectingLogs else { return }
        isCollectingLogs = true
        defer { isCollectingLogs = false }
        do {
            let res = try await activeClient.collectFleetLogs(includeRemote: includeRemote)
            llmLogStats = res.stats
            await loadFleetLogs()
        } catch {
            lastActionError = "Log collection failed: \(error.localizedDescription)"
        }
    }

    func loadFleetCurrency(online: Bool = false) async {
        guard let activeClient = client else { return }
        isCheckingCurrency = true
        defer { isCheckingCurrency = false }
        do {
            fleetCurrency = try await activeClient.fetchFleetCurrency(online: online)
            await loadFleetOperations()
        } catch {
            lastActionError = "Currency check failed: \(error.localizedDescription)"
        }
    }

    func loadFleetOperations() async {
        guard let activeClient = client else { return }
        if let res = try? await activeClient.fetchFleetOperations() {
            remoteOperations = res.operations
            fleetAudit = res.audit
        }
    }

    func runRemoteModelAction(action: String, machineId: String, modelName: String, targetModelName: String? = nil, force: Bool = false) async {
        guard let activeClient = client else { return }
        lastActionError = nil
        do {
            var job = try await activeClient.manageRemoteModel(
                action: action,
                machineId: machineId,
                modelName: modelName,
                targetModelName: targetModelName,
                removeOld: action == "upgrade",
                force: force
            )
            activeOperationJob = job
            while job.status == "running" {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                job = try await activeClient.pollFleetOperation(jobId: job.jobId)
                activeOperationJob = job
            }
            await loadFleetCurrency(online: false)
        } catch {
            lastActionError = "Model \(action) failed: \(error.localizedDescription)"
        }
    }

    func runRemoteServerUpgrade(machineId: String, runtime: String, dryRun: Bool) async {
        guard let activeClient = client else { return }
        lastActionError = nil
        do {
            var job = try await activeClient.upgradeRemoteServer(machineId: machineId, runtime: runtime, dryRun: dryRun)
            activeOperationJob = job
            while job.status == "running" {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                job = try await activeClient.pollFleetOperation(jobId: job.jobId)
                activeOperationJob = job
            }
            await loadFleetCurrency(online: false)
        } catch {
            lastActionError = "Server upgrade failed: \(error.localizedDescription)"
        }
    }

    func testAllEndpointsV7() async {
        guard let activeClient = client else { return }
        isSyncingBackground = true
        defer { isSyncingBackground = false }
        do {
            let res = try await activeClient.testAllEndpoints()
            endpointObservatory = EndpointObservatoryResponse(
                endpoints: res.endpoints,
                byRuntime: res.byRuntime ?? endpointObservatory?.byRuntime ?? [],
                lowestLatency: res.lowestLatency ?? endpointObservatory?.lowestLatency
            )
        } catch {
            lastActionError = "Endpoint test-all failed: \(error.localizedDescription)"
            writeLog("testAllEndpointsV7 failed: \(error.localizedDescription)")
        }
    }

    func evaluateModelFit(machineId: String) async {
        modelFitResults = try? await client?.fetchModelFit(machineId: machineId)
    }

    func generateWorkflowFromPrompt(objective: String, orchestrator: String, pattern: String) async {
        generatedWorkflow = try? await client?.generateWorkflow(objective: objective, orchestrator: orchestrator, pattern: pattern)
    }

    func analyzeOptimizationGoal(_ goal: String) async {
        selectedOptimizationGoal = goal
        goalOptimization = try? await client?.analyzeOptimizationGoals(goal: goal)
    }

    func applyOptimizationAction(id: String, action: String, title: String? = nil, candidateAction: String? = nil) async {
        lastActionError = nil
        do {
            _ = try await client?.applyOptimizationAction(id: id, action: action, title: title, candidateAction: candidateAction)
            await analyzeOptimizationGoal(selectedOptimizationGoal)
        } catch {
            lastActionError = "Optimization action '\(action)' failed: \(error.localizedDescription)"
            writeLog("applyOptimizationAction failed: \(error.localizedDescription)")
        }
    }

    func openAnalystWithContext(_ label: String, prompt: String, mode: String? = nil) {
        if let mode { selectedAnalystMode = mode }
        analystContextLabel = label
        analystQuestion = prompt
        selectedNavigationItem = .analyst
        Task { await askAnalyst(mode: mode) }
    }

    func loadRemediationCommandCenter() async {
        lastActionError = nil
        do {
            async let incTask = client?.listRemediationIncidents()
            async let pipeTask = client?.getRemediationPipeline()
            async let compatTask = client?.getCompatibility()
            let (incRes, pipeRes, compatRes) = try await (incTask, pipeTask, compatTask)
            if let incRes { remediationIncidents = incRes.incidents }
            if let pipeRes { remediationPipeline = pipeRes }
            if let compatRes { compatibilityReport = compatRes }
        } catch {
            lastActionError = "Failed to load remediation center: \(error.localizedDescription)"
        }
    }

    func inspectIncidentEvidence(_ incident: RemediationIncidentDTO) async {
        selectedRemediationIncident = incident
        do {
            if let ev = try await client?.getIncidentEvidence(incidentId: incident.incidentId) {
                inspect(title: "Evidence: \(incident.title)", value: ev)
                remediationTerminalLog += "\n[evidence] Loaded \(ev.evidenceRuns.count) run(s) for \(incident.incidentId)"
            }
        } catch {
            lastActionError = "Failed to load evidence: \(error.localizedDescription)"
        }
    }

    func prepareRemediationPlan(for incident: RemediationIncidentDTO) async {
        selectedRemediationIncident = incident
        lastActionError = nil
        do {
            if let plan = try await client?.createRemediationPlan(incidentId: incident.incidentId, projectId: incident.projectId) {
                activeRemediationPlan = plan
                remediationTerminalLog += "\n[plan] Created \(plan.remediationId) (\(plan.repairType))"
                await loadRemediationCommandCenter()
            }
        } catch {
            lastActionError = "Failed to create repair plan: \(error.localizedDescription)"
        }
    }

    func diagnoseIncident(_ incident: RemediationIncidentDTO) async {
        selectedRemediationIncident = incident
        lastActionError = nil
        do {
            if let plan = try await client?.diagnoseIncident(incidentId: incident.incidentId, projectId: incident.projectId) {
                activeRemediationPlan = plan
                remediationTerminalLog += "\n[diagnose] \(plan.remediationId) -> \(plan.rootCauseClassification)"
                await loadRemediationCommandCenter()
            }
        } catch {
            lastActionError = "Failed to diagnose incident: \(error.localizedDescription)"
            remediationTerminalLog += "\n[error] diagnose failed: \(error.localizedDescription)"
        }
    }

    func rejectRemediationPlan(remediationId: String, reason: String = "Rejected in macOS Control Center") async {
        await runRemediationStep("reject", remediationId: remediationId, reason: reason)
    }

    func cancelRemediationPlan(remediationId: String, reason: String? = "Cancelled in macOS Control Center") async {
        await runRemediationStep("cancel", remediationId: remediationId, reason: reason ?? "Cancelled in macOS Control Center")
    }

    func compareRemediationPlan(remediationId: String) async {
        lastActionError = nil
        do {
            if let comp = try await client?.compareRemediationPlan(remediationId: remediationId) {
                remediationComparison = comp
                remediationTerminalLog += "\n[compare] \(remediationId): \(comp.summary ?? "loaded")"
            }
        } catch {
            lastActionError = "Failed to compare remediation plan: \(error.localizedDescription)"
        }
    }

    func runRemediationStep(_ step: String, remediationId: String, reason: String? = nil) async {
        lastActionError = nil
        do {
            let plan: RemediationPlanDTO?
            switch step {
            case "preflight":
                plan = try await client?.preflightRemediationPlan(remediationId: remediationId)
            case "approve":
                plan = try await client?.approveRemediationPlan(remediationId: remediationId, reason: reason ?? "Approved in macOS Control Center")
            case "reject":
                plan = try await client?.rejectRemediationPlan(remediationId: remediationId, reason: reason ?? "Rejected in macOS Control Center")
            case "cancel":
                plan = try await client?.cancelRemediationPlan(remediationId: remediationId, reason: reason)
            case "execute":
                remediationTerminalLog += "\n[execute] Running \(remediationId)..."
                plan = try await client?.executeRemediationPlan(remediationId: remediationId)
                if let out = plan?.executionResult?.stdout, !out.isEmpty {
                    remediationTerminalLog += "\n\(out)"
                }
            case "verify":
                plan = try await client?.verifyRemediationPlan(remediationId: remediationId)
            case "rollback":
                plan = try await client?.rollbackRemediationPlan(remediationId: remediationId, reason: reason ?? "Rolled back in macOS Control Center")
            default:
                plan = nil
            }
            if let plan {
                activeRemediationPlan = plan
                remediationTerminalLog += "\n[\(step)] \(plan.remediationId) -> \(plan.state)"
                await loadRemediationCommandCenter()
            }
        } catch {
            lastActionError = "Remediation \(step) failed: \(error.localizedDescription)"
            remediationTerminalLog += "\n[error] \(step) failed: \(error.localizedDescription)"
        }
    }

    func extractLocalSetup() async {
        isExtractingSetup = true
        setupStatusMessage = nil
        defer { isExtractingSetup = false }
        do {
            let res = try await client?.extractSetup()
            if let res {
                setupProfile = res.profile
                setupFilePath = res.path
                setupState = .loaded
                setupStatusMessage = "Scanned \(res.profile.providers.filter(\.detected).count) providers and \(res.profile.fleetNodes.count) fleet nodes."
            }
        } catch {
            setupStatusMessage = "Scan failed: \(error.localizedDescription)"
        }
    }

    func verifySetup() async {
        isVerifyingSetup = true
        setupStatusMessage = nil
        defer { isVerifyingSetup = false }
        do {
            let res = try await client?.verifySetup(setupProfile)
            if let res {
                setupProfile = res.profile
                setupFilePath = res.path
                setupState = .loaded
                let okCount = res.profile.fleetNodes.filter { $0.verificationStatus == "verified" }.count
                setupStatusMessage = "Verified \(okCount)/\(res.profile.fleetNodes.count) fleet nodes."
            }
        } catch {
            setupStatusMessage = "Verify failed: \(error.localizedDescription)"
        }
    }

    func saveSetup() async {
        guard let profile = setupProfile else { return }
        isSavingSetup = true
        setupStatusMessage = nil
        defer { isSavingSetup = false }
        do {
            let res = try await client?.saveSetup(profile)
            if let res {
                setupProfile = res.profile
                setupFilePath = res.path
                setupState = .loaded
                setupStatusMessage = "Saved to \(res.path) (synced \(res.syncedMachines ?? 0) machines)."
            }
        } catch {
            setupStatusMessage = "Save failed: \(error.localizedDescription)"
        }
    }

    func toggleProvider(id: String) {
        guard var profile = setupProfile,
              let idx = profile.providers.firstIndex(where: { $0.id == id }) else { return }
        profile.providers[idx].enabled.toggle()
        setupProfile = profile
    }

    func toggleFleetNode(id: String) {
        guard var profile = setupProfile,
              let idx = profile.fleetNodes.firstIndex(where: { $0.id == id }) else { return }
        profile.fleetNodes[idx].enabled.toggle()
        setupProfile = profile
    }

    func loadStudioData() async {
        async let accTask = try? client?.fetchAccounting(windowHours: selectedWindowHours)
        async let graphTask = try? client?.fetchAgentGraph(windowHours: selectedWindowHours)
        async let tmplTask = try? client?.fetchStudioTemplates()
        async let recTask = try? client?.fetchOptimizationRecommendations()

        if let acc = await accTask { accounting = acc }
        if let g = await graphTask { agentGraph = g }
        if let tmpl = await tmplTask {
            studioTemplates = tmpl.templates
            if studioNodes.isEmpty, let first = tmpl.templates.first {
                selectStudioTemplate(id: first.id)
            }
        }
        if let rec = await recTask { recommendations = rec.recommendations }
    }

    func loadRunReplay(id: String) async {
        do {
            guard let replay = try await client?.fetchRunReplay(id: id) else { return }
            selectedReplay = replay
            inspect(title: "Replay: \(id)", value: replay)
        } catch {
            writeLog("loadRunReplay failed: \(error.localizedDescription)")
        }
    }

    func selectStudioTemplate(id: String) {
        selectedTemplateId = id
        if let tmpl = studioTemplates.first(where: { $0.id == id }) {
            studioNodes = tmpl.nodes
            studioEdges = tmpl.edges
            studioValidation = nil
        }
    }

    func validateCurrentStudioGraph() async {
        do {
            studioValidation = try await client?.validateStudioGraph(nodes: studioNodes, edges: studioEdges)
        } catch {
            writeLog("validateCurrentStudioGraph failed: \(error.localizedDescription)")
        }
    }

    func askAnalyst(mode: String? = nil) async {
        let activeMode = mode ?? selectedAnalystMode
        var q = analystQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty {
            switch activeMode {
            case "failure": q = "Why are runs failing and how do we fix the top failure causes?"
            case "model": q = "Which models perform best across task types?"
            case "performance": q = "What are our throughput (tok/s) leaders and latency bottlenecks?"
            case "cost", "context": q = "Which projects consume and waste the most tokens?"
            default: q = "Summarize fleet health, productivity, and top recommended fixes."
            }
            analystQuestion = q
        }
        isAskingAnalyst = true
        analystError = nil
        defer { isAskingAnalyst = false }
        do {
            let activeClient: ControlPlaneClient
            if let existing = client {
                activeClient = existing
            } else {
                let config = try ControlPlaneConfiguration.resolveDefault()
                let created = ControlPlaneClient(configuration: config)
                self.client = created
                activeClient = created
            }
            analystAnswer = try await activeClient.askAnalyst(
                question: q,
                mode: activeMode,
                projectId: selectedProject,
                contextObject: analystContextLabel
            )
            lastSuccessfulRequestAt = Date()
        } catch {
            analystError = error.localizedDescription
            writeLog("askAnalyst failed: \(error.localizedDescription)")
        }
    }

    func inspect<T: Encodable>(title: String, value: T) {
        inspectorTitle = title
        isInspectorVisible = true
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(value), let str = String(data: data, encoding: .utf8) {
            inspectorJSON = str
        } else {
            inspectorJSON = String(describing: value)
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
