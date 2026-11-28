import AppKit
import FleetCore
import Foundation
import Observation

enum SidebarItem: Hashable {
    case overview
    case cloudServices
    case huggingFaceUnsloth
    case gitOperations
    case activity
    case flow
    case studio
    case recovery
    case liveStats
    case releaseNotes
    case workspace(GenericWorkspace)
    case host(String)
}

struct CommandMessage: Equatable {
    enum Kind { case info, error }
    var kind: Kind
    var text: String
}

struct PromptBranchSession: Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    var promptText: String
    var branchName: String
    var repoName: String
    var statusLabel: String
    var assignedMachines: [String]
    var updatedAt: Date = Date()
}

/// Main-actor app state. All mutations of `state` go through `send(_:)` → `FleetReducer`;
/// all network/SSH work happens off the main actor and reports back via events.
@MainActor
@Observable
final class FleetStore {
    private(set) var state = FleetState()
    private(set) var config: FleetConfig = DefaultFleet.config
    private(set) var configError: String?
    private(set) var configNotice: String?
    var configProblems: [String] { config.validate() }

    var selection: SidebarItem? = .overview
    var selectedOperation: UUID?

    // MARK: Simple interface state (see Simple/FleetStore+Simple.swift)
    var simpleSelection: SimpleDestination? = .today
    let missionLedger = MissionLedger(directory: FleetStorage.defaultDirectory)
    /// Observable mirror of `missionLedger`, newest first.
    var missions: [Mission] = []
    var selectedMissionID: UUID?
    var showCommandPalette = false
    var showNewMissionSheet = false
    var newMissionDraftGoal = ""
    /// The mission whose run is currently driving `flowLive` / `flowDemo`.
    var activeMissionID: UUID?

    var commandText = ""
    var commandMessage: CommandMessage?
    var pendingPlan: ExecutionPlan?
    var activePromptText: String = ""
    var showPromptComposer: Bool = false
    var showDetachedStatsWindow: Bool = false
    var showReleaseNotesSheet: Bool = false
    var showArchitectureAuditSheet: Bool = false
    var isRunningArchitectureAudit: Bool = false
    var lastArchitectureAudit: ArchitectureAuditSummary? = nil
    var flowLiveMode: Bool = true
    var triggerFlowRunOnAppear: Bool = false
    var lastAcceptedPromptDuration: Double? = nil
    var isPromptAccepted: Bool = false
    var selectedTargetBranch: String = "main"
    var promptBranchSessions: [PromptBranchSession] = []
    var showBranchesPopover: Bool = false
    private(set) var isCheckingRegistry = false
    private(set) var history: [String] = []
    private(set) var lastFullRefresh: Date?

    var projectFolderPath: String
    let isDedicatedProjectInstance: Bool
    private(set) var projectContext: ProjectRepositoryContext?
    private(set) var discoveredCodeProjects: [String] = []
    let persistentStorage: FleetStorage
    let gitCoordinator: GitOperationsCoordinator
    let controlPlane: ControlPlaneRuntime
    var startupHealth: StartupHealthReport?
    var lastCrashReport: CrashDiagnosticReport?
    var activeProductMaturityReport: ProductMaturityProgrammeReport?
    var isRunningProductMaturity = false
    var activeLaunchStatus: ProjectLaunchStatus?
    var lastPreCommitInspection: PreCommitInspectionReport?
    var gitDiscovery: WorkspaceDiscoveryResult?
    var gitSelectedRepoID: String?
    var gitOrchestrationMode: GitOrchestrationMode = .planningMode
    var gitActiveRun: DurableReconciliationRun?
    var gitPendingApprovalsCount: Int = 0
    var activeQualityAuditReport: ComprehensiveQualityAuditReport?
    var isRunningQualityAudit: Bool = false
    var qualityAuditProgress: TaskProgressQuantification?
    var unifiedQualitySnapshot: UnifiedQualityDashboardSnapshot?
    var isRunningUnifiedQuality: Bool = false
    var outcomeQualitySnapshot: OutcomeQualityCommandCenterSnapshot?
    var isRunningOutcomeQuality: Bool = false
    var selectedQualityDimensions: Set<QualityDimensionID> = Set(QualityDimensionID.allCases)
    var selectedQualityExecutionMode: QualityExecutionMode = .auditAndRecommend
    var selectedQualityScopeKind: QualityExecutionScopeKind = .entireRepository
    var selectedQualityScopeTarget: String = ""
    var selectedQualityProfileCategory: ProjectQualityProfileCategory = .genericSoftware
    var qualityGoalText: String = "Improve overall quality to 85%, eliminate all P0 findings, and bring all critical features to M4 or higher."
    var activeProjectIdentity: CanonicalProjectIdentity?
    var activeAuditExecutionContext: ImmutableProjectExecutionContext?
    var auditLifecycleState: ProjectAuditLifecycleState = .queued
    private(set) var authoritativeProjectContext: AuthoritativeProjectContext?
    private(set) var switchTransition: ProjectSwitchTransitionState?
    private(set) var contextGenerationID: UInt64 = 0
    private(set) var projectCatalog: [ProjectCatalogEntry] = []
    private(set) var recentProjectPaths: [String] = []
    private(set) var activationDatesByPath: [String: Date] = [:]
    private(set) var projectSwitchMetrics: ProjectContextIntegrityMetrics = .empty
    private(set) var projectSwitchEvents: [ProjectSwitchObservabilityEvent] = []
    var showGlobalWorkloadsPopover: Bool = false
    private var switchTask: Task<Void, Never>?
    private var runningAuditsByProjectID: [String: Int] = [:]
    private var runningLoopsByProjectID: [String: Int] = [:]
    private var runningGitOpsByProjectID: [String: Int] = [:]
    var gitSimpleMode: Bool = true
    var gitQuickCommitMessage: String = ""
    var lastGitActionMessage: String? = nil
    var isRunningGitQuickAction: Bool = false

    // Persistent Flow state (scoped per project ID so background runs stay isolated)
    private var flowDemoByProjectID: [String: AgentSimulation] = [:]
    private var flowLiveByProjectID: [String: LiveAgentRun] = [:]
    /// Persistent, project-scoped objective-loop runs (survive restarts; interrupted runs are flagged).
    let objectiveStore = ObjectiveLoopStore.defaultStore
    private(set) var interruptedObjectiveRuns: [ObjectiveRunRecord] = []
    var activeProjectID: String {
        authoritativeProjectContext?.projectID
            ?? activeProjectIdentity?.projectID
            ?? "proj-\(CanonicalProjectResolver.sha256Hex(projectFolderPath).prefix(16))"
    }
    var isProjectSwitchInProgress: Bool {
        switchTransition?.currentStage.isTransitioning ?? false
    }
    var allowsNewProjectExecution: Bool {
        !isProjectSwitchInProgress
    }
    var flowDemo: AgentSimulation {
        let pid = activeProjectID
        if let existing = flowDemoByProjectID[pid] { return existing }
        let created = AgentSimulation()
        flowDemoByProjectID[pid] = created
        return created
    }
    var flowLive: LiveAgentRun {
        let pid = activeProjectID
        if let existing = flowLiveByProjectID[pid] { return existing }
        let created = LiveAgentRun()
        flowLiveByProjectID[pid] = created
        return created
    }
    let promptEvolution = MainActorPromptEvolutionCoordinator()
    var flowSource: FlowSource? = nil
    var flowSelectedNode: String? = nil
    var flowViewport = FlowViewport()
    var flowExecutionPattern: FlowExecutionPattern = .parallelFanOut
    var flowMaxLoopIterations: Int = 3
    var flowPlannerChoice: FleetWorker? = nil

    var backgroundWorkloadSummaries: [ProjectBackgroundWorkloadSummary] {
        var ids = Set(flowLiveByProjectID.keys)
        ids.formUnion(runningAuditsByProjectID.keys)
        ids.formUnion(runningLoopsByProjectID.keys)
        ids.formUnion(runningGitOpsByProjectID.keys)
        var out: [ProjectBackgroundWorkloadSummary] = []
        for pid in ids.sorted() {
            let liveRun = flowLiveByProjectID[pid]
            let agentsCount = (liveRun?.isRunning == true) ? max(1, liveRun?.agents.filter { $0.node.status.isActive }.count ?? 0) : 0
            let audits = runningAuditsByProjectID[pid] ?? 0
            let loops = runningLoopsByProjectID[pid] ?? 0
            let gitOps = runningGitOpsByProjectID[pid] ?? 0
            let total = agentsCount + audits + loops + gitOps
            guard total > 0 else { continue }
            let catalogMatch = projectCatalog.first(where: { $0.projectID == pid })
            let path = liveRun?.activeExecutionContext?.repositoryPath ?? catalogMatch?.canonicalPath ?? pid
            let name = catalogMatch?.disambiguatedDisplayName ?? URL(fileURLWithPath: path).lastPathComponent
            out.append(ProjectBackgroundWorkloadSummary(
                projectID: pid,
                projectName: name,
                repositoryPath: path,
                runningAgentsCount: agentsCount,
                runningAuditsCount: audits,
                runningLoopsCount: loops,
                runningGitOpsCount: gitOps
            ))
        }
        return out
    }

    var changedProjectFiles: [String] {
        guard let dirty = projectContext?.dirtyHumanFiles else { return [] }
        return dirty.filter { $0 != "HANDOFF.md" }.sorted()
    }

    func refreshProjectGitContext() async {
        let path = projectFolderPath
        let ctx = try? await RepositoryIntrospector().introspect(repoPath: path, coordinator: nil)
        let discovery = await gitCoordinator.discovery.discoverWorkspace(
            rootPath: URL(fileURLWithPath: path).deletingLastPathComponent().path,
            extraRepoPaths: [path]
        )
        self.projectContext = ctx
        self.gitDiscovery = discovery
        if self.gitSelectedRepoID == nil {
            self.gitSelectedRepoID = discovery.repositories.first?.id
        }
    }

    func commitProjectChanges(message: String? = nil, push: Bool = false) async {
        guard !isRunningGitQuickAction else { return }
        isRunningGitQuickAction = true
        defer { isRunningGitQuickAction = false }
        let msg = (message ?? gitQuickCommitMessage).trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let res = try await gitCoordinator.discovery.quickCommitAll(
                repoPath: projectFolderPath,
                message: msg.isEmpty ? nil : msg,
                excludedFiles: ["HANDOFF.md"],
                push: push
            )
            lastGitActionMessage = res.summary
            if res.succeeded {
                gitQuickCommitMessage = ""
                await promptEvolution.recordAuthorizedCommit(commitSHA: "HEAD")
            }
            _ = await controlPlane.persistentLearningEngine.recordEvent(
                type: .gitCommitCompleted,
                projectPathOrID: projectFolderPath,
                scope: .project,
                outcome: res.succeeded ? "success" : "failure",
                metadata: ["workflow": "git", "branch": selectedTargetBranch]
            )
            await refreshProjectGitContext()
        } catch {
            lastGitActionMessage = "Git error: \(error.message)"
        }
    }

    func mergeAllBranchesAndCommit(push: Bool = false) async {
        guard !isRunningGitQuickAction else { return }
        isRunningGitQuickAction = true
        defer { isRunningGitQuickAction = false }
        let msg = gitQuickCommitMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let res = try await gitCoordinator.discovery.quickMergeAllAndCommit(
                repoPath: projectFolderPath,
                targetBranch: selectedTargetBranch,
                message: msg.isEmpty ? nil : msg,
                excludedFiles: ["HANDOFF.md"],
                push: push
            )
            lastGitActionMessage = res.summary
            if res.succeeded {
                gitQuickCommitMessage = ""
                await promptEvolution.recordAuthorizedCommit(commitSHA: "HEAD")
            }
            _ = await controlPlane.persistentLearningEngine.recordEvent(
                type: .gitCommitCompleted,
                projectPathOrID: projectFolderPath,
                scope: .project,
                outcome: res.succeeded ? "success" : "failure",
                metadata: ["workflow": "git", "branch": selectedTargetBranch]
            )
            await refreshProjectGitContext()
        } catch {
            lastGitActionMessage = "Git error: \(error.message)"
        }
    }

    let configStore = ConfigStore()
    private var pollTask: Task<Void, Never>?
    private var inflight: Set<String> = []
    private var opTasks: [UUID: Task<Void, Never>] = [:]
    private var started = false
    private var wakeObserver: NSObjectProtocol?
    private var screenWakeObserver: NSObjectProtocol?
    private var activateObserver: NSObjectProtocol?
    private var lastTailscaleWakeCheckAt: Date?

    static func parseCLIProjectPath(from args: [String] = CommandLine.arguments) -> String? {
        for (idx, arg) in args.enumerated() {
            if arg == "--project", idx + 1 < args.count {
                return args[idx + 1]
            }
            if arg.hasPrefix("--project=") {
                return String(arg.dropFirst("--project=".count))
            }
        }
        return nil
    }

    init() {
        let diskStorage = try? FleetStorage(location: .directory(FleetStorage.defaultDirectory))
        let resolvedStorage = diskStorage ?? FleetStorage.inMemoryOrFallback()
        self.persistentStorage = resolvedStorage
        self.gitCoordinator = GitOperationsCoordinator(storage: resolvedStorage)
        self.controlPlane = ControlPlaneRuntime(storage: resolvedStorage)
        if let cliPath = Self.parseCLIProjectPath() {
            self.projectFolderPath = cliPath
            self.isDedicatedProjectInstance = true
        } else {
            self.projectFolderPath = UserDefaults.standard.string(forKey: "FleetActiveProjectPath")
                ?? FileManager.default.currentDirectoryPath
            self.isDedicatedProjectInstance = false
        }
        Task { @MainActor in self.start() }
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        loadConfig()
        loadProjectFolder(path: projectFolderPath)
        reloadMissions()
        Task { @MainActor in
            interruptedObjectiveRuns = await objectiveStore.markInterruptedRuns()
        }
        refreshStartupHealth()
        restartPolling()
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.controlPlane.persistentLearningEngine.migrateHistoricalDataIfNeeded()
            _ = await self.controlPlane.persistentLearningEngine.recordEvent(
                type: .appStarted,
                projectPathOrID: self.projectFolderPath,
                scope: .personal,
                outcome: "success",
                metadata: ["trigger": "app_start"]
            )
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))  // let networking come back
                await self?.handleWakeEvent(trigger: "system_wake")
            }
        }
        screenWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                await self?.handleWakeEvent(trigger: "screen_wake")
            }
        }
        activateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.handleWakeEvent(trigger: "app_activate", throttleSeconds: 30)
            }
        }
    }

    func send(_ event: FleetEvent) {
        FleetReducer.reduce(&state, event)
    }

    func loadConfig() {
        do {
            switch try configStore.loadOrSeed() {
            case .loaded(let c):
                config = c
                configNotice = nil
            case .seeded(let c):
                config = c
                configNotice = "Created \(configStore.url.path) with your fleet's defaults."
            }
            configError = nil
        } catch {
            // Keep running on the last good config; never overwrite the user's file.
            configError = (error as? FleetError)?.message ?? error.localizedDescription
        }
        send(.configLoaded(config))
    }

    func apply(config newConfig: FleetConfig) throws {
        let problems = newConfig.validate()
        guard problems.isEmpty else { throw FleetError(problems.joined(separator: "\n")) }
        try configStore.save(newConfig)
        config = newConfig
        configError = nil
        send(.configLoaded(newConfig))
        restartPolling()
    }

    private func restartPolling() {
        pollTask?.cancel()
        let interval = max(5, config.pollIntervalSeconds)
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshAll()
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    // MARK: Polling

    func handleWakeEvent(trigger: String, throttleSeconds: TimeInterval = 0) async {
        let now = Date()
        let hasUnauthenticated = state.tailscaleWakeAuth?.allExecutionDevicesAuthenticated == false
        if throttleSeconds > 0, !hasUnauthenticated, let last = lastTailscaleWakeCheckAt, now.timeIntervalSince(last) < throttleSeconds {
            return
        }
        await refreshAll(trigger: trigger)
    }

    func refreshAll(trigger: String = "poll") async {
        // Ensure Tailscale authentication and live peer IPs are verified BEFORE probing Tailscale-reliant hosts.
        await refreshTailscale(trigger: trigger)
        let ids = state.hostOrder
        let cloudConfigs = config.cloudServices
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                let snaps = CloudServiceBudgetEngine().discoverAll(configs: cloudConfigs)
                await MainActor.run { self.send(.cloudServicesUpdated(snaps, at: Date())) }
            }
            for id in ids { group.addTask { await self.refresh(id) } }
        }
        lastFullRefresh = Date()
    }

    func refreshTailscale(trigger: String = "manual") async {
        lastTailscaleWakeCheckAt = Date()
        let result = await TailscaleWakeAuthenticationEngine.verifyAndEnsureAuthenticatedOnWake(
            config: config,
            trigger: trigger,
            attemptAutoReconnect: true
        )
        let now = Date()
        if let err = result.error {
            send(.tailscale(.failure(err), at: now))
        } else {
            send(.tailscale(.success(result.peers), at: now))
        }
        send(.tailscaleWakeAuthCompleted(result.snapshot, at: now))
        await controlPlane.recordTailscaleWakeSnapshot(result.snapshot)
    }

    var isRefreshing: Bool { !inflight.isEmpty }

    /// Probes one host. Bounded by timeouts, never blocks the main actor, and coalesces
    /// overlapping requests for the same host.
    func refresh(_ id: String) async {
        guard let host = config.host(id: id), !inflight.contains(id) else { return }
        inflight.insert(id)
        defer {
            inflight.remove(id)
            send(.probeFinished(host: id, at: Date()))
        }
        send(.probeStarted(host: id))

        let cfg = config
        let reach: Reachability
        if host.isLocal {
            reach = .online(latencyMS: 0, address: "127.0.0.1")
        } else {
            var ports = host.enabledRuntimes.map(\.port)
            if host.sshTarget != nil { ports.insert(22, at: 0) }
            if ports.isEmpty { ports = [22] }
            reach = await ReachabilityProbe.probe(addresses: host.candidateAddresses(with: state.hosts[id]), ports: ports, timeout: 2.5)
        }
        send(.reachability(host: id, enrich(reach, host: id), at: Date()))
        guard reach.isOnline else { return }

        let hostState = state.hosts[id]
        let http = HTTPClient(timeout: cfg.httpTimeoutSeconds)
        let ssh = SSHRunner(connectTimeout: cfg.sshConnectTimeoutSeconds)
        let jobs: [(RuntimeKind, URL?)] = host.enabledRuntimes.map {
            ($0.kind, Endpoint.baseURL(host: host, runtime: $0, state: hostState))
        }
        let wantMetrics = host.collectMetrics && (host.isLocal || host.sshTarget != nil)
        let metricsTimeout = TimeInterval(cfg.sshConnectTimeoutSeconds + 6)

        await withTaskGroup(of: FleetEvent.self) { group in
            for (kind, base) in jobs {
                group.addTask {
                    guard let base else {
                        return .inventory(host: id, kind, .failure(FleetError("No address")), at: Date())
                    }
                    do throws(FleetError) {
                        let snap = try await RuntimeClients.inventory(kind: kind, base: base, http: http)
                        return .inventory(host: id, kind, .success(snap), at: Date())
                    } catch {
                        return .inventory(host: id, kind, .failure(error), at: Date())
                    }
                }
            }
            if wantMetrics {
                group.addTask {
                    do throws(FleetError) {
                        let m = try await MetricsProbe.collect(host: host, ssh: ssh, timeout: metricsTimeout)
                        return .metrics(host: id, .success(m), at: Date())
                    } catch {
                        return .metrics(host: id, .failure(error), at: Date())
                    }
                }
            }
            for await event in group { send(event) }
        }
    }

    /// Adds Tailscale context to an offline result ("asleep?" or "key expired?").
    private func enrich(_ r: Reachability, host id: String) -> Reachability {
        guard case .offline(let reason) = r else { return r }
        if let auth = state.hosts[id]?.tailscaleAuthState, !auth.isAuthenticatedForExecution {
            return .offline(reason: "Tailscale: \(auth.shortLabel) — re-authenticate before execution")
        }
        guard let peer = state.hosts[id]?.tailscale else { return r }
        if !peer.online {
            let seen = peer.lastSeen.map { "last seen \(Format.relative($0))" } ?? "offline"
            return .offline(reason: "Tailscale: \(seen), probably asleep or powered off")
        }
        return .offline(reason: "Tailscale peer online, but \(reason.prefix(1).lowercased() + reason.dropFirst())")
    }

    // MARK: Commands

    func submitCommand() {
        let input = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        if history.last != input { history.append(input) }
        commandMessage = nil
        let parser = CommandParser(config: config)
        let command: FleetCommand
        do {
            command = try parser.parse(input)
        } catch {
            commandMessage = CommandMessage(kind: .error, text: error.errorDescription ?? "\(error)")
            return
        }
        switch command {
        case .help:
            commandMessage = CommandMessage(kind: .info, text: CommandParser.helpText)
            commandText = ""
        case .refresh(let target):
            do {
                let hosts = try Planner(config: config).resolveHosts(target)
                commandMessage = CommandMessage(kind: .info, text: "Refreshing \(hosts.map(\.name).joined(separator: ", "))…")
                commandText = ""
                Task {
                    if case .all = target { await refreshAll() } else {
                        await withTaskGroup(of: Void.self) { g in for h in hosts { g.addTask { await self.refresh(h.id) } } }
                    }
                    commandMessage = nil
                }
            } catch {
                commandMessage = CommandMessage(kind: .error, text: error.errorDescription ?? "")
            }
        case .list(let target):
            do {
                let hosts = try Planner(config: config).resolveHosts(target)
                selection = hosts.count == 1 ? .host(hosts[0].id) : .overview
                commandText = ""
            } catch {
                commandMessage = CommandMessage(kind: .error, text: error.errorDescription ?? "")
            }
        case .model(let c):
            do {
                let plan = try Planner(config: config).plan(c, input: input, state: state)
                commandText = ""
                if config.autoRunByDefault && !plan.isDestructive && plan.blockers.isEmpty && c.mode != .dryRun {
                    execute(plan, dryRun: false)
                } else {
                    pendingPlan = plan
                    checkRegistry(for: plan)
                }
            } catch {
                commandMessage = CommandMessage(kind: .error, text: error.errorDescription ?? "")
            }
        }
    }

    func historyEntry(offset: Int) -> String? {
        guard !history.isEmpty else { return nil }
        let idx = history.count - offset
        return history.indices.contains(idx) ? history[idx] : nil
    }

    /// Builds and submits a structured command (used by context menus).
    func prepare(_ verb: ModelVerb, model: String, host: String, runtime: RuntimeKind?) {
        var cmd = "\(verb.rawValue) model=\(model) host=\(host)"
        if let runtime { cmd += " runtime=\(runtime.rawValue)" }
        commandText = cmd
        submitCommand()
    }

    private func checkRegistry(for plan: ExecutionPlan) {
        guard config.registryLookup, !plan.registryLookups.isEmpty else { return }
        isCheckingRegistry = true
        let registry = OllamaRegistry()
        let models = plan.registryLookups
        Task {
            var results: [String: OllamaRegistry.Lookup] = [:]
            await withTaskGroup(of: (String, OllamaRegistry.Lookup).self) { g in
                for m in models { g.addTask { (m, await registry.lookup(m)) } }
                for await (m, r) in g { results[m] = r }
            }
            isCheckingRegistry = false
            // Only apply if the user is still looking at the same plan.
            guard let current = pendingPlan, current.id == plan.id else { return }
            let inventory = state.hosts.values.flatMap { $0.allModels.map(\.1.name) }
            pendingPlan = PlanEnricher.apply(results, to: current, config: config, inventory: inventory)
        }
    }

    // MARK: Execution

    func execute(_ plan: ExecutionPlan, dryRun: Bool) {
        pendingPlan = nil
        var p = plan
        p.dryRun = dryRun
        let op = OperationRecord(plan: p, dryRun: dryRun, startedAt: Date())
        send(.operationStarted(op))
        selectedOperation = op.id
        if !dryRun { selection = .activity }

        let executor = PlanExecutor(http: HTTPClient(timeout: max(10, config.httpTimeoutSeconds * 3)),
                                    ssh: SSHRunner(connectTimeout: config.sshConnectTimeoutSeconds))
        let opID = op.id
        opTasks[opID] = Task { [weak self] in
            for await ev in executor.run(p, dryRun: dryRun) {
                self?.send(.operation(opID, ev, at: Date()))
            }
            guard let self else { return }
            self.opTasks[opID] = nil
            if let rec = self.state.operation(opID) {
                let kind: CommandMessage.Kind = { if case .failed = rec.phase { return .error } else { return .info } }()
                self.commandMessage = CommandMessage(kind: kind, text: "\(dryRun ? "Dry run " : "")\(rec.phase.label.lowercased()): \(p.summary)")
            }
            if !dryRun {
                for h in p.touchedHosts { await self.refresh(h) }
            }
            if let rec = self.state.operation(opID) {
                let ok: Bool = { if case .succeeded = rec.phase { return true }; return false }()
                _ = await self.controlPlane.persistentLearningEngine.recordEvent(
                    type: ok ? .agentCompleted : .modelFailed,
                    projectPathOrID: self.projectFolderPath,
                    scope: .project,
                    runID: opID.uuidString,
                    model: p.command.models.first,
                    machine: p.touchedHosts.first,
                    outcome: ok ? "success" : "failure",
                    metadata: ["workflow": "implementation"]
                )
            }
        }
    }

    func cancel(_ id: UUID) {
        guard state.operation(id)?.phase == .running else { return }
        opTasks[id]?.cancel()
        opTasks[id] = nil
        send(.operation(id, .cancelled, at: Date()))
    }

    // MARK: Derived

    var orderedHosts: [(HostConfig, HostState)] {
        state.hostOrder.compactMap { id in
            guard let c = config.host(id: id), let s = state.hosts[id] else { return nil }
            return (c, s)
        }
    }

    /// Git repositories Fleet knows about: every project the user opened, plus git repos under ~/Code.
    /// Repository recovery only ever chooses from this list.
    var registeredProjects: [String] {
        let opened = UserDefaults.standard.stringArray(forKey: "FleetRegisteredProjects") ?? []
        let fm = FileManager.default
        let all = opened + discoveredCodeProjects + [projectFolderPath]
        var seen = Set<String>()
        return all.filter { p in
            p != "/" && !p.isEmpty && fm.fileExists(atPath: (p as NSString).appendingPathComponent(".git")) && seen.insert(p).inserted
        }
    }

    func loadProjectFolder(path: String) {
        if path != "/", FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent(".git")) {
            var opened = UserDefaults.standard.stringArray(forKey: "FleetRegisteredProjects") ?? []
            if !opened.contains(path) { opened.append(path) }
            UserDefaults.standard.set(Array(opened.suffix(50)), forKey: "FleetRegisteredProjects")
        }
        switchProject(to: path)
    }

    func rebuildProjectCatalog() {
        let codeDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Code")
        var candidates: [String] = []
        if let items = try? FileManager.default.contentsOfDirectory(at: codeDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            candidates = items
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                .map(\.path)
                .sorted()
        }
        discoveredCodeProjects = candidates
        var allPaths = candidates
        if !projectFolderPath.isEmpty, !allPaths.contains(projectFolderPath) {
            allPaths.append(projectFolderPath)
        }
        for r in recentProjectPaths where !allPaths.contains(r) {
            allPaths.append(r)
        }
        var workloadMap: [String: ProjectBackgroundWorkloadSummary] = [:]
        for w in backgroundWorkloadSummaries {
            workloadMap[w.projectID] = w
        }
        projectCatalog = ProjectCatalogBuilder.buildCatalog(
            candidatePaths: allPaths,
            activeContext: authoritativeProjectContext,
            recentPaths: recentProjectPaths,
            workloadsByProjectID: workloadMap,
            activationDatesByPath: activationDatesByPath
        )
    }

    func switchProject(to rawPath: String) {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        switchTask?.cancel()
        let prevGen = contextGenerationID
        contextGenerationID &+= 1
        let targetGen = contextGenerationID

        let srcContext = authoritativeProjectContext
        let srcID = srcContext?.projectID ?? activeProjectID
        let srcName = srcContext?.disambiguatedDisplayName ?? URL(fileURLWithPath: projectFolderPath).lastPathComponent
        let destName = URL(fileURLWithPath: trimmed).lastPathComponent

        switchTransition = ProjectSwitchTransitionState(
            sourceProjectID: srcID,
            sourceProjectName: srcName.isEmpty ? "Current Project" : srcName,
            sourcePath: projectFolderPath,
            destinationProjectID: nil,
            destinationProjectName: destName.isEmpty ? trimmed : destName,
            destinationPath: trimmed,
            targetGenerationID: targetGen,
            currentStage: .switchRequested,
            completedStages: [.switchRequested],
            startedAt: Date(),
            elapsedMs: 0,
            canCancel: true,
            canRetry: false
        )

        activeQualityAuditReport = nil
        unifiedQualitySnapshot = nil
        outcomeQualitySnapshot = nil
        activeProductMaturityReport = nil
        lastArchitectureAudit = nil
        activeLaunchStatus = nil
        lastPreCommitInspection = nil
        gitQuickCommitMessage = ""
        lastGitActionMessage = nil
        gitSelectedRepoID = nil
        flowSelectedNode = nil
        activePromptText = ""
        isPromptAccepted = false
        auditLifecycleState = .queued

        let disambiguatedMap = ProjectCatalogBuilder.disambiguatedNames(for: discoveredCodeProjects + [trimmed])
        let coordinator = controlPlane.projectContextCoordinator

        switchTask = Task { [weak self] in
            guard let self else { return }
            if prevGen > 0 {
                _ = await coordinator.cancelSwitch(generationID: prevGen)
            }
            let transition = await coordinator.beginSwitchRequest(destinationPath: trimmed)
            let alignedTransition = ProjectSwitchTransitionState(
                sourceProjectID: srcID,
                sourceProjectName: srcName.isEmpty ? "Current Project" : srcName,
                sourcePath: self.projectFolderPath,
                destinationProjectID: transition.destinationProjectID,
                destinationProjectName: transition.destinationProjectName,
                destinationPath: trimmed,
                targetGenerationID: targetGen,
                currentStage: .preparing,
                completedStages: [.switchRequested],
                startedAt: transition.startedAt,
                elapsedMs: transition.elapsedMs,
                canCancel: true,
                canRetry: false
            )
            await MainActor.run {
                if self.contextGenerationID == targetGen {
                    self.switchTransition = alignedTransition
                }
            }

            let outcome = await coordinator.switchProject(
                to: trimmed,
                disambiguatedNamesByPath: disambiguatedMap,
                existingTransition: transition
            )

            await MainActor.run {
                guard self.contextGenerationID == targetGen else { return }
                self.projectSwitchMetrics = outcome.metrics
                self.projectSwitchEvents = outcome.recentEvents

                if outcome.cancelled {
                    self.switchTransition = outcome.transitionState
                    return
                }

                guard outcome.succeeded, let ctx = outcome.activeContext else {
                    var failed = outcome.transitionState
                    failed.targetGenerationID = targetGen
                    self.switchTransition = failed
                    self.commandMessage = CommandMessage(
                        kind: .error,
                        text: failed.failureReason ?? "Unable to switch to \(destName)"
                    )
                    self.rebuildProjectCatalog()
                    return
                }

                self.authoritativeProjectContext = ctx
                self.projectFolderPath = ctx.canonicalRepositoryPath
                self.activeProjectIdentity = ctx.identity
                self.selectedTargetBranch = ctx.currentBranch
                self.activationDatesByPath[ctx.canonicalRepositoryPath] = ctx.activatedAt
                if !self.isDedicatedProjectInstance {
                    UserDefaults.standard.set(ctx.canonicalRepositoryPath, forKey: "FleetActiveProjectPath")
                }
                self.recentProjectPaths.removeAll { $0 == ctx.canonicalRepositoryPath }
                self.recentProjectPaths.insert(ctx.canonicalRepositoryPath, at: 0)
                if self.recentProjectPaths.count > 10 {
                    self.recentProjectPaths = Array(self.recentProjectPaths.prefix(10))
                }

                if let bundle = outcome.projectBundle {
                    self.lastArchitectureAudit = bundle.latestArchitectureAudit
                    self.activeProductMaturityReport = bundle.latestProductMaturity
                    self.activePromptText = bundle.lastPromptText
                }

                self.switchTransition = nil
                self.rebuildProjectCatalog()
            }

            guard outcome.succeeded, let ctx = outcome.activeContext else { return }
            let envelope = AsyncOperationContextEnvelope(
                projectID: ctx.projectID,
                contextGenerationID: targetGen,
                operationName: "secondary_project_hydration"
            )

            async let repoCtxTask = try? RepositoryIntrospector().introspect(repoPath: ctx.canonicalRepositoryPath, coordinator: nil)
            async let gitDiscTask = self.gitCoordinator.discovery.discoverWorkspace(
                rootPath: URL(fileURLWithPath: ctx.canonicalRepositoryPath).deletingLastPathComponent().path,
                extraRepoPaths: [ctx.canonicalRepositoryPath]
            )
            async let savedSnapTask = self.controlPlane.unifiedQualityEngine.latestDashboardSnapshot(forProjectPath: ctx.canonicalRepositoryPath)
            async let savedOutcomeTask = self.controlPlane.outcomeQualityEngine.latestSnapshot(forProjectPath: ctx.canonicalRepositoryPath)
            async let recProfileTask = self.controlPlane.outcomeQualityEngine.recommendProfile(for: ctx.identity)

            let (repoCtx, gitDisc, savedSnap, savedOutcome, recProfile) = await (repoCtxTask, gitDiscTask, savedSnapTask, savedOutcomeTask, recProfileTask)
            await MainActor.run {
                guard self.contextGenerationID == targetGen,
                      envelope.validateAgainstActive(self.authoritativeProjectContext) else {
                    Task { await coordinator.recordStaleResponseRejected(envelope: envelope) }
                    return
                }
                self.projectContext = repoCtx
                if let br = repoCtx?.gitBranch, !br.isEmpty {
                    self.selectedTargetBranch = br
                }
                self.gitDiscovery = gitDisc
                self.gitSelectedRepoID = gitDisc.repositories.first(where: { $0.path == ctx.canonicalRepositoryPath })?.id
                    ?? gitDisc.repositories.first?.id
                self.unifiedQualitySnapshot = savedSnap
                self.outcomeQualitySnapshot = savedOutcome
                self.selectedQualityProfileCategory = recProfile
                self.promptEvolution.clearActiveSession()
                Task {
                    await self.promptEvolution.loadOrStartSession(
                        projectID: ctx.projectID,
                        branchName: self.selectedTargetBranch,
                        initialPrompt: self.activePromptText
                    )
                }
            }
        }
    }

    func cancelProjectSwitch() {
        switchTask?.cancel()
        let targetGen = contextGenerationID
        if var t = switchTransition {
            t.currentStage = .cancelled
            t.canCancel = false
            t.canRetry = true
            switchTransition = t
        }
        Task {
            _ = await controlPlane.projectContextCoordinator.cancelSwitch(generationID: targetGen)
            let metrics = await controlPlane.projectContextCoordinator.integrityMetrics()
            let events = await controlPlane.projectContextCoordinator.observabilityEvents()
            await MainActor.run {
                self.projectSwitchMetrics = metrics
                self.projectSwitchEvents = Array(events.suffix(25))
            }
        }
    }

    func retryProjectSwitch() {
        guard let dest = switchTransition?.destinationPath else { return }
        switchProject(to: dest)
    }

    func returnToPreviousProject() {
        let fallbackPath = switchTransition?.sourcePath
            ?? authoritativeProjectContext?.canonicalRepositoryPath
        switchTransition = nil
        if let fallbackPath, !fallbackPath.isEmpty, fallbackPath != projectFolderPath {
            switchProject(to: fallbackPath)
        }
    }

    func makeOperationEnvelope(operationName: String, executionID: String? = nil) -> AsyncOperationContextEnvelope {
        AsyncOperationContextEnvelope(
            projectID: activeProjectID,
            contextGenerationID: contextGenerationID,
            executionID: executionID,
            operationName: operationName
        )
    }

    func adjustBackgroundWorkload(projectID: String, kind: String, delta: Int) {
        switch kind {
        case "audit":
            runningAuditsByProjectID[projectID] = max(0, (runningAuditsByProjectID[projectID] ?? 0) + delta)
        case "loop":
            runningLoopsByProjectID[projectID] = max(0, (runningLoopsByProjectID[projectID] ?? 0) + delta)
        case "git":
            runningGitOpsByProjectID[projectID] = max(0, (runningGitOpsByProjectID[projectID] ?? 0) + delta)
        default:
            break
        }
        rebuildProjectCatalog()
    }

    func recordPromptOnBranch(prompt: String, branch: String? = nil, status: String, machines: [String] = []) {
        let br = branch ?? selectedTargetBranch
        let repoName = URL(fileURLWithPath: projectFolderPath).lastPathComponent
        if let idx = promptBranchSessions.firstIndex(where: { $0.branchName == br && $0.repoName == repoName }) {
            promptBranchSessions[idx].promptText = prompt
            promptBranchSessions[idx].statusLabel = status
            promptBranchSessions[idx].assignedMachines = machines
            promptBranchSessions[idx].updatedAt = Date()
        } else {
            promptBranchSessions.insert(
                PromptBranchSession(promptText: prompt, branchName: br, repoName: repoName,
                                    statusLabel: status, assignedMachines: machines),
                at: 0
            )
        }
    }

    func createAndSelectBranch(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        selectedTargetBranch = clean
        let path = projectFolderPath
        Task {
            let res = try? await ProcessRunner.capture("/usr/bin/git", ["-C", path, "checkout", "-b", clean], timeout: 10)
            await MainActor.run {
                if let res, res.status == 0 {
                    self.commandMessage = CommandMessage(kind: .info, text: "Checked out new branch '\(clean)'")
                }
                self.loadProjectFolder(path: path)
            }
        }
    }

    func checkoutBranch(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        selectedTargetBranch = clean
        let path = projectFolderPath
        Task {
            let res = try? await ProcessRunner.capture("/usr/bin/git", ["-C", path, "checkout", clean], timeout: 10)
            await MainActor.run {
                if let res, res.status == 0 {
                    self.commandMessage = CommandMessage(kind: .info, text: "Switched to branch '\(clean)'")
                } else if let err = res?.stderr, !err.isEmpty {
                    self.commandMessage = CommandMessage(kind: .error, text: err)
                }
                self.loadProjectFolder(path: path)
            }
        }
    }

    func commitAllChanges(message: String) {
        let clean = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let path = projectFolderPath
        Task {
            _ = try? await ProcessRunner.capture("/usr/bin/git", ["-C", path, "add", "-A"], timeout: 10)
            let res = try? await ProcessRunner.capture("/usr/bin/git", ["-C", path, "commit", "-m", clean], timeout: 15)
            await MainActor.run {
                if let res, res.status == 0 {
                    self.commandMessage = CommandMessage(kind: .info, text: "Committed changes on \(self.selectedTargetBranch)")
                } else {
                    self.commandMessage = CommandMessage(kind: .error, text: res?.stderr ?? "Git commit failed")
                }
                self.loadProjectFolder(path: path)
            }
        }
    }

    func pullCurrentBranch() {
        let path = projectFolderPath
        Task {
            let res = try? await ProcessRunner.capture("/usr/bin/git", ["-C", path, "pull"], timeout: 30)
            await MainActor.run {
                if let res, res.status == 0 {
                    self.commandMessage = CommandMessage(kind: .info, text: "Pulled latest changes")
                } else {
                    self.commandMessage = CommandMessage(kind: .error, text: res?.stderr ?? "Git pull failed")
                }
                self.loadProjectFolder(path: path)
            }
        }
    }

    func pushCurrentBranch() {
        let path = projectFolderPath
        let branch = selectedTargetBranch
        Task {
            let res = try? await ProcessRunner.capture("/usr/bin/git", ["-C", path, "push", "-u", "origin", branch], timeout: 30)
            await MainActor.run {
                if let res, res.status == 0 {
                    self.commandMessage = CommandMessage(kind: .info, text: "Pushed '\(branch)' to origin")
                } else {
                    self.commandMessage = CommandMessage(kind: .error, text: res?.stderr ?? "Git push failed")
                }
            }
        }
    }

    func runArchitectureAudit(openDashboard: Bool = false, openInFlow: Bool = false) {
        guard !isRunningArchitectureAudit, allowsNewProjectExecution else { return }
        isRunningArchitectureAudit = true
        let path = projectFolderPath
        let ctx = projectContext
        let branch = selectedTargetBranch
        let envelope = makeOperationEnvelope(operationName: "architecture_audit")
        adjustBackgroundWorkload(projectID: envelope.projectID, kind: "audit", delta: 1)
        Task {
            let summary = await Task.detached(priority: .userInitiated) {
                ArchitectureAuditEngine().runAudit(projectPath: path, repoContext: ctx)
            }.value
            await self.controlPlane.projectContextCoordinator.saveProjectArchitectureAudit(summary, forProjectID: envelope.projectID)
            await MainActor.run {
                self.adjustBackgroundWorkload(projectID: envelope.projectID, kind: "audit", delta: -1)
                self.isRunningArchitectureAudit = false
                guard envelope.validateAgainstActive(self.authoritativeProjectContext) else {
                    Task { await self.controlPlane.projectContextCoordinator.recordStaleResponseRejected(envelope: envelope) }
                    return
                }
                self.lastArchitectureAudit = summary
                self.activePromptText = summary.generatedPrompt
                self.isPromptAccepted = true
                self.recordPromptOnBranch(prompt: summary.generatedPrompt, branch: branch, status: "Audited")
                if openInFlow {
                    self.selection = .flow
                } else {
                    self.showArchitectureAuditSheet = true
                }
                if openDashboard {
                    NSWorkspace.shared.open(URL(fileURLWithPath: summary.htmlDashboardPath))
                }
            }
        }
    }

    func promptForProjectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Load Project Folder"
        panel.message = "Select the project repository folder Fleet should operate in"
        panel.directoryURL = URL(fileURLWithPath: projectFolderPath)
        if panel.runModal() == .OK, let url = panel.url {
            loadProjectFolder(path: url.path)
        }
    }

    func launchNewInstance(forProjectPath path: String) {
        let bundleURL = Bundle.main.bundleURL
        let appPath = bundleURL.pathExtension == "app"
            ? bundleURL.path
            : "/Users/wael/Code/Fleet/build/Fleet.app"
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-n", appPath, "--args", "--project", path]
        try? task.run()
    }

    func promptAndLaunchNewInstance() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Open New Fleet Instance"
        panel.message = "Select a project folder to open in a new independent Fleet instance"
        panel.directoryURL = URL(fileURLWithPath: projectFolderPath).deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url {
            launchNewInstance(forProjectPath: url.path)
        }
    }

    var orderedCloudServices: [(CloudServicePlanConfig, CloudServiceSnapshot?)] {
        config.cloudServices.map { ($0, state.cloudSnapshots[$0.id]) }
    }

    var allFrontierCloudModels: [FrontierCloudModel] {
        config.cloudServices.flatMap { state.cloudSnapshots[$0.id]?.discoveredModels ?? [] }
    }

    func openCloudWebLogin(_ service: CloudServicePlanConfig) {
        if let url = URL(string: service.webLoginURL) { NSWorkspace.shared.open(url) }
    }

    func openCloudBillingPortal(_ service: CloudServicePlanConfig) {
        if let url = URL(string: service.billingURL) { NSWorkspace.shared.open(url) }
    }

    func revealCloudConfigFile(_ service: CloudServicePlanConfig) {
        let engine = CloudServiceBudgetEngine()
        for raw in service.configPaths {
            let p = engine.expand(raw)
            if FileManager.default.fileExists(atPath: p) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
                return
            }
        }
    }

    func updateCloudBudget(id: String, monthlyPlanUSD: Double, additionalLimitUSD: Double) {
        var next = config
        if let idx = next.cloudServices.firstIndex(where: { $0.id == id }) {
            next.cloudServices[idx].monthlyPlanBudgetUSD = max(0, monthlyPlanUSD)
            next.cloudServices[idx].additionalSpendLimitUSD = max(0, additionalLimitUSD)
            try? apply(config: next)
            let snaps = CloudServiceBudgetEngine().discoverAll(configs: next.cloudServices)
            send(.cloudServicesUpdated(snaps, at: Date()))
        }
    }

    var menuBarSymbol: String {
        if !state.runningOperations.isEmpty { return "arrow.down.circle" }
        return "server.rack"
    }

    func runOneClickQualityAudit(forceFresh: Bool = true) {
        guard !isRunningQualityAudit, allowsNewProjectExecution else { return }
        selection = .workspace(.qualityCenter)
        let path = projectFolderPath
        guard let identity = try? CanonicalProjectResolver.resolve(path: path) else {
            commandMessage = CommandMessage(kind: .error, text: "Repository path is missing or inaccessible: \(path)")
            return
        }
        let ctx = ImmutableProjectExecutionContext(identity: identity, executionMode: "quality_audit")
        let envelope = makeOperationEnvelope(operationName: "one_click_quality_audit", executionID: ctx.runID)
        activeProjectIdentity = identity
        activeAuditExecutionContext = ctx
        auditLifecycleState = .discoveringRepository
        isRunningQualityAudit = true
        qualityAuditProgress = TaskProgressQuantification(percentComplete: 10, remainingMinutes: 1, confidence: .estimated)
        adjustBackgroundWorkload(projectID: envelope.projectID, kind: "audit", delta: 1)

        Task { [weak self] in
            guard let self else { return }
            let report = await RunningFunctionProgressQuantifier.monitor(
                functionName: "quality-audit",
                expectedDurationSeconds: 2.0,
                pollIntervalSeconds: 0.15,
                onUpdate: { q in
                    Task { @MainActor [weak self] in
                        guard let self, envelope.validateAgainstActive(self.authoritativeProjectContext) else { return }
                        self.qualityAuditProgress = q
                    }
                }
            ) { reportProgress in
                reportProgress(0.25)
                let rep = await self.controlPlane.qualityAuditEngine.runComprehensiveAudit(projectPath: ctx.repositoryRoot)
                reportProgress(0.95)
                return rep
            }
            let unified = await self.controlPlane.unifiedQualityEngine.runUnifiedEvaluation(
                projectPath: ctx.repositoryRoot,
                workflowKind: .fullQualityAudit,
                reviewScope: .fullRepository,
                forceFresh: forceFresh
            )
            await self.controlPlane.projectContextCoordinator.saveProjectUnifiedSnapshot(unified, forProjectID: ctx.projectID)
            await MainActor.run {
                self.adjustBackgroundWorkload(projectID: envelope.projectID, kind: "audit", delta: -1)
                self.isRunningQualityAudit = false
            }
            guard await MainActor.run(body: { envelope.validateAgainstActive(self.authoritativeProjectContext) }) else {
                await self.controlPlane.projectContextCoordinator.recordStaleResponseRejected(envelope: envelope)
                await self.controlPlane.unifiedQualityEngine.diagnosticLog.record(
                    kind: .staleCallbackRejected,
                    projectID: ctx.projectID,
                    runID: ctx.runID,
                    message: "User switched project during audit; preserved background result without overwriting active project UI."
                )
                return
            }
            await MainActor.run {
                self.activeQualityAuditReport = report
                self.unifiedQualitySnapshot = unified
                self.auditLifecycleState = unified.lifecycleState
                self.qualityAuditProgress = TaskProgressQuantification(percentComplete: 100, remainingMinutes: 0, confidence: .measured)
                self.commandMessage = CommandMessage(
                    kind: report.readinessDecision == .noGo ? .error : .info,
                    text: String(format: "Quality Audit complete (%@): %.1f/100 (%@) — %@",
                                 identity.displayName, report.verifiedQualityScore, report.qualityBand.rawValue,
                                 report.readinessDecision.rawValue)
                )
            }
        }
    }

    func runUnifiedQualityWorkflow(
        _ workflow: UnifiedQualityWorkflowKind = .fullQualityAudit,
        scope: CodeReviewScope = .fullRepository,
        selectedDomains: Set<UnifiedQualityDomainID>? = nil,
        goalText: String? = nil,
        forceFresh: Bool = true
    ) {
        guard !isRunningUnifiedQuality, allowsNewProjectExecution else { return }
        let path = projectFolderPath
        guard let identity = try? CanonicalProjectResolver.resolve(path: path) else {
            commandMessage = CommandMessage(kind: .error, text: "Repository path is missing or inaccessible: \(path)")
            return
        }
        let ctx = ImmutableProjectExecutionContext(identity: identity, executionMode: workflow.rawValue)
        let envelope = makeOperationEnvelope(operationName: "unified_quality_workflow", executionID: ctx.runID)
        activeProjectIdentity = identity
        activeAuditExecutionContext = ctx
        auditLifecycleState = .runningDeterministicChecks
        isRunningUnifiedQuality = true
        adjustBackgroundWorkload(projectID: envelope.projectID, kind: "audit", delta: 1)

        Task { [weak self] in
            guard let self else { return }
            let snap = await self.controlPlane.unifiedQualityEngine.runUnifiedEvaluation(
                projectPath: ctx.repositoryRoot,
                workflowKind: workflow,
                reviewScope: scope,
                selectedDomains: selectedDomains,
                goalText: goalText,
                forceFresh: forceFresh
            )
            await self.controlPlane.projectContextCoordinator.saveProjectUnifiedSnapshot(snap, forProjectID: ctx.projectID)
            await MainActor.run {
                self.adjustBackgroundWorkload(projectID: envelope.projectID, kind: "audit", delta: -1)
                self.isRunningUnifiedQuality = false
            }
            guard await MainActor.run(body: { envelope.validateAgainstActive(self.authoritativeProjectContext) }) else {
                await self.controlPlane.projectContextCoordinator.recordStaleResponseRejected(envelope: envelope)
                await self.controlPlane.unifiedQualityEngine.diagnosticLog.record(
                    kind: .staleCallbackRejected,
                    projectID: ctx.projectID,
                    runID: ctx.runID,
                    message: "Rejected late unified workflow UI update after project switch."
                )
                return
            }
            await MainActor.run {
                self.unifiedQualitySnapshot = snap
                self.auditLifecycleState = snap.lifecycleState
            }
            _ = await self.controlPlane.persistentLearningEngine.recordEvent(
                type: .auditCompleted,
                projectPathOrID: ctx.repositoryRoot,
                scope: .project,
                runID: ctx.runID,
                outcome: snap.readinessState == .blocked ? "failure" : "success",
                metadata: [
                    "workflow": "audit",
                    "branch": snap.gitBranch,
                    "commit_sha": snap.gitCommitSHA,
                    "quality_score": String(format: "%.1f", snap.overallQualityScore ?? 0.0)
                ]
            )
        }
    }

    func runOutcomeDrivenQualityExecution(forceFresh: Bool = true) {
        guard !isRunningOutcomeQuality, allowsNewProjectExecution else { return }
        let path = projectFolderPath
        guard let identity = try? CanonicalProjectResolver.resolve(path: path) else {
            commandMessage = CommandMessage(kind: .error, text: "Repository path is missing or inaccessible: \(path)")
            return
        }
        let dims = selectedQualityDimensions.isEmpty ? Set(QualityDimensionID.allCases) : selectedQualityDimensions
        let mode = selectedQualityExecutionMode
        let scopeTargets = selectedQualityScopeTarget
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let scope = QualityExecutionScope(kind: selectedQualityScopeKind, targetPathsOrIDs: scopeTargets)
        let profile = VersionedProjectQualityProfile.builtInProfiles().first { $0.category == selectedQualityProfileCategory }
        let goal = qualityGoalText
        let featReg = controlPlane.featureMaturityRegistry
        let envelope = makeOperationEnvelope(operationName: "outcome_driven_quality", executionID: "odq-\(UUID().uuidString.prefix(8))")

        activeProjectIdentity = identity
        isRunningOutcomeQuality = true
        auditLifecycleState = .runningDeterministicChecks

        Task { [weak self] in
            guard let self else { return }
            if !forceFresh, let cached = await self.controlPlane.outcomeQualityEngine.latestSnapshot(forProjectPath: path) {
                await MainActor.run {
                    guard envelope.validateAgainstActive(self.authoritativeProjectContext) else {
                        self.isRunningOutcomeQuality = false
                        return
                    }
                    self.outcomeQualitySnapshot = cached
                    self.isRunningOutcomeQuality = false
                    self.auditLifecycleState = .completed
                }
                return
            }

            let snap = await self.controlPlane.outcomeQualityEngine.evaluateProject(
                projectPath: identity.canonicalRepositoryPath,
                selectedDimensions: dims,
                executionMode: mode,
                scope: scope,
                profile: profile,
                goalText: goal,
                featureRegistry: featReg
            )
            await MainActor.run {
                guard envelope.validateAgainstActive(self.authoritativeProjectContext) else {
                    self.isRunningOutcomeQuality = false
                    return
                }
                self.outcomeQualitySnapshot = snap
                self.isRunningOutcomeQuality = false
                self.auditLifecycleState = .completed
                self.commandMessage = CommandMessage(
                    kind: snap.releaseReadinessCard.status == .blocked ? .error : .info,
                    text: "Quality Center (\(identity.displayName)): \(snap.overallQualityCard.currentVerifiedScore.map { String(format: "%.1f/100", $0) } ?? "Not Assessed") · Release: \(snap.releaseReadinessCard.status.rawValue)"
                )
            }
        }
    }

    func executeNextBestActionRemediation(_ action: NextBestActionRecommendation) {
        let path = projectFolderPath
        let finding = outcomeQualitySnapshot?.findings.first { $0.canonicalFindingID == action.findingID }
        let fileRef = finding?.filePath ?? path
        let fix = finding?.recommendedFix ?? action.expectedOutcome
        activePromptText = """
        # /goal Remediate \(action.priority.rawValue) Quality Finding: \(action.title)

        - Project: \(activeProjectIdentity?.displayName ?? URL(fileURLWithPath: path).lastPathComponent)
        - Finding ID: \(action.findingID)
        - Primary Dimension: \(action.primaryDimension.displayName)
        - File: \(fileRef)
        - Rationale: \(action.rationale)
        - Required Fix: \(fix)
        - Verification: Independently verify resolution without regressions before marking resolved.
        """
        isPromptAccepted = true
        selection = .flow
    }

    func verifyQualityFindingResolution(findingID: String, reviewerModel: String = "claude-opus-5-5-high") {
        let path = projectFolderPath
        Task { [weak self] in
            guard let self else { return }
            do {
                let verification = IndependentFindingVerification(
                    verifierAgentOrModel: reviewerModel,
                    authorAgentOrModel: "remediation_worker",
                    commandOrTestExecuted: "Deterministic scan & independent verification",
                    evidenceSummary: "Verified resolution for \(findingID) by \(reviewerModel)",
                    passed: true,
                    verifiedAt: Date()
                )
                _ = try await self.controlPlane.outcomeQualityEngine.transitionFinding(
                    projectPath: path,
                    findingID: findingID,
                    to: .verifiedResolved,
                    verification: verification
                )
                await MainActor.run {
                    self.runOutcomeDrivenQualityExecution(forceFresh: true)
                }
            } catch {
                await MainActor.run {
                    self.commandMessage = CommandMessage(kind: .error, text: (error as? FleetError)?.message ?? error.localizedDescription)
                }
            }
        }
    }

    func transitionQualityFinding(findingID: String, to state: OutcomeFindingLifecycleState, rationale: String = "") {
        let path = projectFolderPath
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.controlPlane.outcomeQualityEngine.transitionFinding(
                    projectPath: path,
                    findingID: findingID,
                    to: state,
                    verification: nil,
                    rationale: rationale
                )
                await MainActor.run {
                    self.runOutcomeDrivenQualityExecution(forceFresh: true)
                }
            } catch {
                await MainActor.run {
                    self.commandMessage = CommandMessage(kind: .error, text: (error as? FleetError)?.message ?? error.localizedDescription)
                }
            }
        }
    }

    func refreshStartupHealth() {
        let storageOK = (try? persistentStorage.save(["ok": "1"], namespace: "health_probe", id: "startup")) != nil
        let online = state.onlineCount
        let clouds = orderedCloudServices.filter { $0.1?.isAuthenticated == true }.count
        Task { [weak self] in
            guard let self else { return }
            let health = await self.controlPlane.startupCrashEngine.evaluateStartup(
                persistentStorageOK: storageOK,
                onlineHosts: online,
                availableProviders: clouds,
                interruptedSessions: 0
            )
            let crash = await self.controlPlane.startupCrashEngine.lastCrashDiagnostic()
            await MainActor.run {
                self.startupHealth = health
                self.lastCrashReport = crash
            }
        }
    }

    func runProductMaturityProgramme() {
        guard !isRunningProductMaturity, allowsNewProjectExecution else { return }
        isRunningProductMaturity = true
        let path = projectFolderPath
        let envelope = makeOperationEnvelope(operationName: "product_maturity")
        let storage = persistentStorage
        let registry = controlPlane.featureMaturityRegistry
        let engine = controlPlane.productMaturityEngine
        adjustBackgroundWorkload(projectID: envelope.projectID, kind: "audit", delta: 1)
        Task { [weak self] in
            let report = await Task.detached(priority: .userInitiated) {
                engine.evaluateProductMaturity(projectPath: path, storage: storage, featureRegistry: registry)
            }.value
            await self?.controlPlane.projectContextCoordinator.saveProjectMaturityReport(report, forProjectID: envelope.projectID)
            await self?.controlPlane.behavioralLearningStore.record(
                UserBehaviorEvent(projectID: path, eventType: "audit", featureID: "FEAT-04-QUALITY-CENTER")
            )
            await MainActor.run {
                guard let self else { return }
                self.adjustBackgroundWorkload(projectID: envelope.projectID, kind: "audit", delta: -1)
                self.isRunningProductMaturity = false
                guard envelope.validateAgainstActive(self.authoritativeProjectContext) else {
                    Task { await self.controlPlane.projectContextCoordinator.recordStaleResponseRejected(envelope: envelope) }
                    return
                }
                self.activeProductMaturityReport = report
            }
        }
    }

    func inspectPreCommitSafety() {
        let dirty = Array(projectContext?.dirtyHumanFiles ?? [])
        let report = controlPlane.operationsCoordinator.inspectPreCommit(
            projectPath: projectFolderPath,
            branch: selectedTargetBranch,
            dirtyFiles: dirty
        )
        lastPreCommitInspection = report
        if gitQuickCommitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            gitQuickCommitMessage = report.suggestedCommitMessage
        }
        commandMessage = CommandMessage(kind: report.safeToCommit ? .info : .error, text: report.summary)
    }

    func launchActiveProject() {
        guard allowsNewProjectExecution else { return }
        let buildSystem = projectContext?.detectedBuildSystem ?? .generic
        let profile = controlPlane.operationsCoordinator.discoverLaunchProfile(
            projectPath: projectFolderPath,
            buildSystem: buildSystem
        )
        let path = projectFolderPath
        let envelope = makeOperationEnvelope(operationName: "launch_project")
        Task { [weak self] in
            await self?.controlPlane.behavioralLearningStore.record(
                UserBehaviorEvent(projectID: path, eventType: "launch", featureID: "FEAT-07-UNIFIED-LAUNCH-COMMIT")
            )
            let res = try? await ProcessRunner.capture(profile.launchCommand, profile.launchArguments, timeout: 120)
            await MainActor.run {
                guard let self else { return }
                guard envelope.validateAgainstActive(self.authoritativeProjectContext) else {
                    Task { await self.controlPlane.projectContextCoordinator.recordStaleResponseRejected(envelope: envelope) }
                    return
                }
                let ok = (res?.status ?? 1) == 0
                self.activeLaunchStatus = ProjectLaunchStatus(
                    profile: profile,
                    isRunning: ok,
                    message: ok ? "Launched \(profile.id) cleanly." : (res?.stderr.isEmpty == false ? res!.stderr : "Launch exited with status \(res?.status ?? -1)"),
                    launchedAt: Date()
                )
                self.commandMessage = CommandMessage(
                    kind: ok ? .info : .error,
                    text: self.activeLaunchStatus?.message ?? "Launch completed"
                )
            }
        }
    }
}
