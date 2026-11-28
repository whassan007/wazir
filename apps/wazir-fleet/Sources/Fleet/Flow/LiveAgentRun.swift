import FleetCore
import Foundation
import Observation

/// A candidate machine or cloud service shown in standby grey before the orchestrator chooses.
struct PotentialMachineBox: Equatable, Sendable {
    var id: String
    var name: String
    var modelLabel: String
    var memoryLabel: String
    var memoryFraction: Double?
    var gpuLabel: String
    var spendLabel: String
    var forkedSubagents: Int = 0
}

/// A chat-capable model on an online machine or frontier cloud CLI.
struct FleetWorker: Equatable, Hashable, Sendable {
    var model: String
    var host: String
    var kind: RuntimeKind
    var base: URL
    var isLoaded: Bool
    var sizeBytes: Int64? = nil
    var cloudProviderID: String? = nil
    var cloudExecutablePath: String? = nil
    var isCloud: Bool { cloudProviderID != nil }
    var label: String { isCloud ? "\(model) @ \(host)" : "\(model) @ \(host) (\(kind.displayName))" }
}

/// Shared surface of the simulated and live agent runs, so the Flow page can show either.
@MainActor
protocol AgentRunModel: AnyObject {
    var graph: FlowGraph { get }
    var time: Double { get }
    var isRunning: Bool { get }
    var totalTokens: Int { get }
    var retries: Int { get }
    var executionPattern: FlowExecutionPattern { get set }
    var maxLoopIterations: Int { get set }
    var currentLoopIteration: Int { get }
    var canExitLoopEarly: Bool { get }
    var progressQuantification: TaskProgressQuantification { get }
    func requestLoopExit()
    func agent(_ id: String?) -> AgentSimulation.Agent?
    func stop()
}

extension AgentSimulation: AgentRunModel {}

/// Real planner → parallel workers → synthesizer → critic run. Every agent is a streamed
/// chat completion against a model on the fleet; a failed agent fails over once to a model
/// on a different machine.
@MainActor
@Observable
final class LiveAgentRun: AgentRunModel {
    typealias Agent = AgentSimulation.Agent

    enum Stage: Equatable { case idle, planning, review, running, finished }

    private(set) var agents: [Agent] = []
    private(set) var isRunning = false
    private(set) var stage: Stage = .idle
    /// When on, the run pauses after planning so the plan can be inspected and reassigned.
    var reviewPlan = false
    var executionPattern: FlowExecutionPattern = .parallelFanOut
    var maxLoopIterations: Int = 3
    private(set) var currentLoopIteration: Int = 1
    private(set) var loopExitRequested: Bool = false
    private(set) var isResultAccepted: Bool = false
    private var approval: CheckedContinuation<Bool, Never>?
    private(set) var finalAnswer: String?
    private(set) var problem: String?
    /// Authoritative orchestration phase; a run is complete only after execution and verification.
    private(set) var phases = OrchestrationPhaseMachine()
    private(set) var repository: RepositoryContextSnapshot?
    private(set) var activeExecutionContext: ProjectExecutionContext?
    private(set) var authoritativeState = AuthoritativeWorkflowRunState(projectId: "default", runId: "idle")
    private(set) var separatedArtifacts = SeparatedRunArtifacts()
    private(set) var configurationProvenance: ConfigurationProvenanceReport?
    private(set) var buildIdentity: RunningApplicationBuildVerifier?
    private var eventSequenceByNode: [String: Int] = [:]
    /// Authoritative objective-loop state shown in the Objective Progress panel.
    private(set) var objectiveRecord: ObjectiveRunRecord?
    var registeredProjects: [String] = []
    var objectiveStore: ObjectiveLoopStore?
    private var workerPool: [FleetWorker] = []
    private var workerRotation: [FleetWorker] = []
    private var stageWorkers: [String: FleetWorker] = [:]
    /// Accepting is only possible for a verified, completed objective.
    var canAcceptResult: Bool { objectiveRecord?.outcome == .completed && !isRunning }
    private(set) var projectPath: String = FileManager.default.currentDirectoryPath
    private(set) var workflowID: UUID?
    var timeoutConfig = ProviderTimeoutConfiguration()
    private(set) var runVerificationStatus: RunExecutionVerificationStatus = .verificationPending
    let recoverySupervisor = RecoverySupervisor()
    let learningLedger = SeparatedProviderLearningLedger()
    let healthRegistry = AuthoritativeResourceHealthRegistry()
    let circuitBreakers = ScopedCircuitBreakerRegistry()
    let migrationCoordinator = StageTaskMigrationCoordinator()
    var watchdogPolicy = WatchdogRecoveryPolicy()
    /// Rejected claims and measured worker quality, persisted across runs and app launches.
    let claimLedger = ClaimCorrectionLedger(fileURL: ClaimCorrectionLedger.defaultFileURL)
    /// Deterministic verification summary for the last run, shown in the Inspector.
    private(set) var evidenceSummary: String?
    var pinnedGitContext: PinnedExecutionGitContext?
    private(set) var fallbackCount: Int = 0
    var isHostOnlineProvider: ((String) -> Bool)?
    private var startDate: Date?
    private var endTime: Double?
    private var runTask: Task<Void, Never>?
    private let client = ChatClient()

    var time: Double {
        guard let startDate else { return 0 }
        return endTime ?? Date().timeIntervalSince(startDate)
    }
    var canExitLoopEarly: Bool {
        isRunning && executionPattern == .loopAndExit && !loopExitRequested
    }

    func requestLoopExit() {
        loopExitRequested = true
        log("critic", "early loop exit requested by operator")
    }

    func acceptResult() {
        guard canAcceptResult else {
            log("result", "acceptance refused: the objective is not verified complete")
            return
        }
        isResultAccepted = true
        log("result", "result accepted by operator")
    }

    var graph: FlowGraph {
        let loops: [FlowFeedbackLoopEdge] = if executionPattern == .loopAndExit, agent("synth") != nil, agent("critic") != nil {
            [FlowFeedbackLoopEdge(fromID: "critic", toID: "synth", iteration: currentLoopIteration, maxIterations: maxLoopIterations, isActive: isRunning && !loopExitRequested)]
        } else {
            []
        }
        return FlowGraph(nodes: agents.map(\.node), sourceLabel: "Prompt",
                         sourceSubtitle: agent("planner")?.worker?.label ?? "",
                         sourceActiveAt: stage == .idle ? nil : 0, isActive: isRunning && stage != .review,
                         feedbackLoops: loops)
    }

    /// Before a run: shows the planner block on the chosen machine AND all potential
    /// fleet machines in standby grey until the orchestrator/planner selects them.
    func preview(planner: FleetWorker?, potentialMachines: [PotentialMachineBox] = []) {
        guard !isRunning else { return }
        agents = []
        stage = .idle
        finalAnswer = nil
        problem = nil
        isResultAccepted = false
        startDate = nil
        endTime = nil
        if let planner {
            addAgent(id: "planner", title: "Planner", wave: 0, deps: [],
                     task: "Break the prompt into parallel subtasks", worker: planner)
            agents[0].node.status = .chosen
            agents[0].node.appearedAt = nil
            agents[0].node.machineID = planner.host
            agents[0].node.forkedSubagents = 1
        }
        for m in potentialMachines {
            let pid = "standby-\(m.id)"
            var node = FlowNode(
                id: pid,
                title: m.name,
                subtitle: m.modelLabel,
                wave: 1,
                deps: planner != nil ? ["planner"] : [],
                status: .potential,
                progress: nil,
                detail: "Awaiting orchestrator",
                appearedAt: nil,
                machineID: m.id,
                memoryLabel: m.memoryLabel,
                memoryFraction: m.memoryFraction,
                gpuLabel: m.gpuLabel,
                tokenLabel: "0 tok",
                spendLabel: m.spendLabel,
                forkedSubagents: m.id == planner?.host ? 1 : 0
            )
            node.appearedAt = nil
            agents.append(Agent(node: node, task: "Standby candidate machine", duration: 0, tokenRate: 0))
        }
    }

    /// Moves a block that hasn't started yet to another model.
    func reassign(_ id: String, to worker: FleetWorker) {
        update(id) {
            guard $0.node.status == .queued else { return }
            $0.worker = worker
            $0.node.subtitle = worker.label
            if stage != .idle { $0.log.append(stamp("assigned to \(worker.label)")) }
        }
    }

    func canReassign(_ id: String?) -> Bool {
        guard let a = agent(id), id != "result" else { return false }
        return a.node.status == .queued
    }

    /// Releases the run after the plan review.
    func approve() {
        approval?.resume(returning: true)
        approval = nil
    }
    var totalTokens: Int { agents.reduce(0) { $0 + $1.tokens } }
    var retries: Int { agents.reduce(0) { $0 + $1.attempt - 1 } }
    func agent(_ id: String?) -> Agent? { agents.first { $0.node.id == id } }

    var progressQuantification: TaskProgressQuantification {
        let activeAgents = agents.filter { !$0.node.id.hasPrefix("standby-") && $0.node.id != "result" }
        if (stage == .finished || phases.phase == .completed) && !activeAgents.isEmpty {
            return TaskProgressQuantification(
                fractionComplete: 1.0,
                elapsedSeconds: time,
                remainingSeconds: 0,
                confidence: .measured
            )
        }
        if phases.phase == .planning || phases.phase == .validating || phases.phase == .replanning {
            return TaskProgressQuantification(
                percentComplete: 0,
                remainingMinutes: 1,
                elapsedSeconds: time,
                confidence: .estimated
            )
        }
        let inputs = activeAgents.map { a in
            let expected: Double = switch a.node.id {
            case "planner": 45.0
            case "synth": 75.0
            case "critic": 60.0
            default: 90.0
            }
            return DAGNodeProgressInput(
                id: a.node.id,
                wave: a.node.wave,
                isTerminal: a.node.status.isTerminal,
                isActive: a.node.status.isActive,
                progress: a.node.progress,
                elapsedSeconds: a.node.startedAt.map { max(0, time - $0) } ?? 0,
                expectedDurationSeconds: expected
            )
        }
        return RunningFunctionProgressQuantifier.quantifyDAG(nodes: inputs)
    }

    var subagentCountsByHost: [String: Int] {
        var counts: [String: Int] = [:]
        for a in agents where a.node.id != "result" && !a.node.id.hasPrefix("standby-") {
            let host = a.worker?.host ?? a.node.machineID
            if !host.isEmpty { counts[host, default: 0] += 1 }
        }
        return counts
    }

    private func refreshForkedSubagentCounts() {
        let counts = subagentCountsByHost
        for i in agents.indices {
            let host = agents[i].worker?.host ?? agents[i].node.machineID
            agents[i].node.machineID = host
            agents[i].node.forkedSubagents = counts[host] ?? 0
        }
    }

    func start(prompt: String, planner: FleetWorker, workers: [FleetWorker], projectPath: String = FileManager.default.currentDirectoryPath) {
        stop()
        agents = []
        finalAnswer = nil
        problem = nil
        phases = OrchestrationPhaseMachine()
        repository = nil
        objectiveRecord = nil
        endTime = nil
        currentLoopIteration = 1
        loopExitRequested = false
        isResultAccepted = false
        self.projectPath = projectPath
        let runUUID = UUID()
        self.workflowID = runUUID
        self.eventSequenceByNode = [:]
        self.separatedArtifacts = SeparatedRunArtifacts()
        self.authoritativeState = AuthoritativeWorkflowRunState(
            projectId: URL(fileURLWithPath: projectPath).lastPathComponent,
            runId: runUUID.uuidString
        )
        evidenceSummary = nil
        startDate = Date()
        isRunning = true
        stage = .planning
        runTask = Task { [weak self] in
            await self?.run(goal: prompt, planner: planner, workers: workers)
            self?.finish()
        }
    }

    func stop() {
        approval?.resume(returning: false)
        approval = nil
        runTask?.cancel()
        runTask = nil
        if isRunning {
            if !phases.phase.isTerminal { try? phases.transition(to: .cancelled) }
            finish()
        }
    }

    private func finish() {
        guard isRunning else { return }
        isRunning = false
        stage = .finished
        endTime = startDate.map { Date().timeIntervalSince($0) }
        for i in agents.indices where agents[i].node.status == .queued || agents[i].node.status.isActive {
            agents[i].node.status = .skipped
            agents[i].log.append(stamp("stopped"))
        }
    }

    // MARK: Pipeline

    private func run(goal: String, planner lead: FleetWorker, workers pool: [FleetWorker]) async {
        let workers = pool.isEmpty ? [lead] : pool
        workerPool = workers
        let critic = Self.selectBestCritic(from: workers, planner: lead)
        let synthesizer = Self.selectBestSynthesizer(from: workers, planner: lead)
        stageWorkers = ["synth": synthesizer, "critic": critic]
        let others = workers.filter { $0 != lead }
        workerRotation = others.isEmpty ? [lead] : others

        addAgent(id: "planner", title: "Planner", wave: 0, deps: [], task: "Preflight, objective contract and plan", worker: lead)
        log("planner", "preflight: resolving and verifying the target repository")
        refreshForkedSubagentCounts()

        let budget = ExecutionBudget(maxIterations: executionPattern == .loopAndExit ? max(1, maxLoopIterations) : 2)
        let config = ObjectiveRunConfiguration(request: goal, requestedPath: projectPath, registeredProjects: registeredProjects,
                                               budget: budget, maxSubtasks: min(5, max(3, workers.count)),
                                               sequentialWorkers: executionPattern == .sequentialChain)
        let wantsReview = reviewPlan
        let onEvent: @Sendable (ObjectiveRunEvent) async -> Void = { [weak self] event in
            await self?.handle(event)
        }
        var approve: (@Sendable ([AgentPrompts.Subtask]) async -> Bool)?
        if wantsReview {
            approve = { [weak self] _ in
                guard let self else { return false }
                return await self.awaitPlanApproval()
            }
        }
        let observe: @Sendable (ObjectiveContract) async -> (modifiedFiles: [String], tools: [ToolExecutionEvidence]) = { contract in
            await LiveAgentRun.observeWorkingTree(contract)
        }
        let shouldStop: @Sendable () async -> Bool = { [weak self] in
            guard let self else { return true }
            return await self.isStopRequested
        }
        let executor: ObjectiveStageExecutor = { [weak self] request in
            guard let self else { return .cancelled }
            return await self.runStage(request)
        }
        let hooks = ObjectiveRunHooks(events: onEvent, approvePlan: approve, collectExecutionEvidence: observe, shouldStop: shouldStop)
        let record = await ObjectiveLoopRunner.run(config, executor: executor, hooks: hooks, store: objectiveStore)
        guard !Task.isCancelled else { return }
        applyFinal(record)
    }

    // MARK: Objective loop bridge

    private var isStopRequested: Bool { Task.isCancelled || loopExitRequested || !isRunning }

    private func awaitPlanApproval() async -> Bool {
        stage = .review
        log("planner", "waiting for you to review the plan")
        let go = await withCheckedContinuation { approval = $0 }
        if go { log("planner", "plan approved") }
        stage = .running
        return go && !Task.isCancelled
    }

    private func handle(_ event: ObjectiveRunEvent) {
        switch event {
        case .log(let stageID, let text):
            if agent(stageID) != nil { log(stageID, text) } else { log("planner", "\(stageID): \(text)") }
        case .planned(let subtasks, let firstIndex, let deterministic):
            if firstIndex == 0 {
                advance(.validating)
                advance(.scheduling)
                update("planner") {
                    if deterministic {
                        $0.node.status = .done
                        $0.node.progress = 1
                        $0.node.finishedAt = time
                        $0.node.detail = "Fleet read the source; \(subtasks.count) review batches"
                        $0.output = subtasks.map { "• \($0.title): \($0.task)" }.joined(separator: "\n")
                    }
                }
            }
            let sequential = executionPattern == .sequentialChain
            for (offset, s) in subtasks.enumerated() {
                let i = firstIndex + offset
                let id = "w\(i)"
                guard agent(id) == nil else { continue }
                let deps = (sequential && i > 0) ? ["w\(i - 1)"] : ["planner"]
                let title = executionPattern == .competingModels ? "Candidate \(i + 1)" : s.title
                addAgent(id: id, title: title, wave: sequential ? 1 + i : 1, deps: deps, task: s.task,
                         worker: workerRotation[i % max(1, workerRotation.count)])
            }
            let workerIDs = agents.map(\.node.id).filter { $0.hasPrefix("w") && Int($0.dropFirst()) != nil }
            let synthWave = sequential ? 1 + workerIDs.count : 2
            if agent("synth") == nil {
                addAgent(id: "synth", title: executionPattern == .competingModels ? "Comparator" : "Synthesizer",
                         wave: synthWave, deps: workerIDs, task: "Merge the findings into a deliverable", worker: stageWorkers["synth"])
                addAgent(id: "critic", title: executionPattern == .competingModels ? "Adjudicator" : "Critic",
                         wave: synthWave + 1, deps: ["synth"], task: "Typed verdict against the original objective", worker: stageWorkers["critic"])
                addAgent(id: "result", title: "Result", wave: synthWave + 2, deps: ["critic"], task: "Verified deliverable", worker: nil)
            } else {
                update("synth") { $0.node.deps = workerIDs }
            }
            refreshForkedSubagentCounts()
        case .updated(let record):
            let previousIterations = objectiveRecord?.iterations.count ?? 0
            objectiveRecord = record
            if record.iterations.count > previousIterations, let it = record.latest {
                advance(.verifying)
                advance(.critiquing)
                currentLoopIteration = it.number
                log("critic", "iteration \(it.number): verifier \(it.verification.verdict.rawValue), critic \(it.criticVerdict?.nextAction.rawValue ?? "INVALID") → \(it.outcome.rawValue): \(it.reason)")
            }
            if record.outcome == .recovering { log("planner", record.reason) }
        }
    }

    private func runStage(_ request: ObjectiveStageRequest) async -> ObjectiveStageResult {
        if Task.isCancelled || !isRunning { return .cancelled }
        let id = request.stageID
        if request.role != .planner {
            if stage == .planning { stage = .running }
            if request.role == .worker { advance(.executing) }
        }
        guard agent(id) != nil else { return .failed("no block for stage \(id)") }
        if let text = await execute(id, request.messages, budget: request.tokenBudget, workers: workerPool) {
            let a = agent(id)
            return .success(.init(text: text, tokens: a?.tokens ?? 0, worker: a?.worker?.label ?? "fleet",
                                  model: a?.worker?.model ?? "unknown"))
        }
        if Task.isCancelled || !isRunning { return .cancelled }
        let a = agent(id)
        let detail = a?.node.detail ?? "failed"
        let lastError = a?.node.attemptHistory.last ?? detail
        let infra = detail.hasPrefix("Blocked") || ["connect", "timed out", "offline", "unreachable", "refused"]
            .contains { lastError.lowercased().contains($0) }
        return infra ? .workerUnavailable(lastError) : .failed(lastError)
    }

    /// Fleet's own observation of the working tree; models cannot supply this evidence.
    nonisolated private static func observeWorkingTree(_ contract: ObjectiveContract) async -> (modifiedFiles: [String], tools: [ToolExecutionEvidence]) {
        guard contract.kind == .implementation, !contract.repositoryPath.isEmpty,
              let out = try? await ProcessRunner.capture("/usr/bin/git", ["-C", contract.repositoryPath, "status", "--porcelain"], timeout: 10)
        else { return ([], []) }
        let files = out.stdout.split(whereSeparator: \.isNewline).map { String($0.dropFirst(3)) }
        return (files, [])
    }

    private func applyFinal(_ record: ObjectiveRunRecord) {
        objectiveRecord = record
        let positive = LearningEligibilityPolicy.isPositiveExample(outcome: record.outcome, verification: record.latest?.verification)
        // Credit assignment only from verified outcomes; nothing is learned from failed or unverified runs.
        let creditInputs: [AgentCreditAssignmentEngine.AgentTraceInput] = agents.compactMap { a in
            guard a.node.id != "result", !a.node.id.hasPrefix("standby-") else { return nil }
            let role: OrchestrationRole = switch a.node.id {
            case "planner": .planner
            case "synth": .synthesizer
            case "critic": .critic
            default: .executor
            }
            return AgentCreditAssignmentEngine.AgentTraceInput(
                agentID: a.node.id, role: role, modelID: a.worker?.model ?? "fleet", output: a.output,
                quality: a.node.status == .failed || !positive ? 0.2 : 0.85,
                durationSeconds: max(0.2, (a.node.finishedAt ?? time) - (a.node.startedAt ?? 0)),
                introducedError: a.node.status == .failed)
        }
        let score = record.latest?.metrics.evidenceCompleteness ?? 0
        let credits = AgentCreditAssignmentEngine.evaluateContributions(traces: creditInputs, finalOutput: record.finalDeliverable ?? "",
                                                                       finalScore: score)
        for c in credits {
            update(c.agentID) {
                if positive, $0.node.status == .done { $0.node.status = .learned }
                $0.node.agentContributionScore = c.netCreditWeight
                $0.node.baselineImprovementDelta = c.ablationImpactDelta
            }
        }
        let summary = "\(record.outcome.rawValue): \(record.reason)"
        let resultStatus: FlowStatus = switch record.outcome {
        case .completed: .verified
        case .blocked: .blocked
        case .stagnated, .continuing, .awaitingUser: .recovering
        default: .failed
        }
        if agent("result") == nil {
            addAgent(id: "result", title: "Result", wave: 2, deps: ["planner"], task: "Verified deliverable", worker: nil)
        }
        update("result") {
            $0.node.status = resultStatus
            $0.node.startedAt = time
            $0.node.finishedAt = time
            $0.node.progress = 1
            $0.node.verificationStatus = record.outcome.rawValue
            $0.node.detail = summary
            $0.output = record.finalDeliverable ?? ""
            $0.log.append(stamp(summary))
        }
        if record.outcome == .completed {
            runVerificationStatus = .verifiedSuccess(evidence: record.latest?.evidence ?? [])
            finalAnswer = record.finalDeliverable
            advance(.completed)
        } else {
            runVerificationStatus = .executionBlocked(reason: summary)
            if [.blocked, .failed, .invalid, .cancelled, .interrupted].contains(record.outcome) || record.finalDeliverable == nil {
                if record.outcome == .blocked || record.outcome == .invalid || record.outcome == .failed {
                    update("planner") {
                        if $0.node.status.isActive || $0.node.status == .queued || $0.node.status == .chosen { $0.node.status = .failed }
                        $0.node.detail = summary
                    }
                }
                fail(record.outcome == .cancelled ? "Cancelled." : summary)
            } else {
                // Gates passed but completion was not verified: show it, never as an accepted result.
                finalAnswer = record.finalDeliverable
                problem = "Not verified complete — \(summary)"
                if !phases.phase.isTerminal { try? phases.transition(to: .failed) }
            }
        }
    }

    // MARK: Contract enforcement

    private func advance(_ next: OrchestrationPhase) {
        do {
            try phases.transition(to: next)
            authoritativeState.setWorkflowPhase(next)
            log("planner", "phase → \(next.rawValue)")
        } catch {
            log("planner", error.message)
        }
    }

    private func fail(_ message: String) {
        problem = message
        if !phases.phase.isTerminal {
            try? phases.transition(to: .failed)
            authoritativeState.setWorkflowPhase(.failed)
        }
    }

    private func emitStateEvent(nodeID: String, state: AuthoritativeNodeLifecycleState, attempt: Int = 1, detail: String = "") {
        let seq = (eventSequenceByNode[nodeID] ?? 0) + 1
        eventSequenceByNode[nodeID] = seq
        let evt = AuthoritativeExecutionEvent(
            projectId: authoritativeState.projectId,
            runId: authoritativeState.runId,
            taskId: nodeID,
            nodeId: nodeID,
            attemptId: "attempt-\(attempt)",
            iterationId: currentLoopIteration,
            sequenceNumber: seq,
            state: state,
            detail: detail
        )
        _ = authoritativeState.ingest(evt)
    }

    /// Why a parsed plan cannot be scheduled, or nil if it can.
    private func planIssue(_ subtasks: [AgentPrompts.Subtask], planText: String) -> String? {
        if subtasks.isEmpty { return "no subtasks could be parsed from the reply" }
        if let repository {
            let text = subtasks.map { "\($0.title) \($0.task)" }.joined(separator: "\n")
            let unknown = repository.ungroundedPaths(in: text)
            if !unknown.isEmpty {
                return "it references paths that do not exist in the repository: \(unknown.prefix(5).joined(separator: ", "))"
            }
        }
        return nil
    }

    /// Runs a stage whose output must be a deliverable. If the model replies with another task
    /// breakdown it is asked once to do the work; a second plan-shaped reply counts as a failure.
    private func executeDeliverable(_ id: String, _ messages: [ChatMessage], budget: Int,
                                    workers: [FleetWorker]) async -> String? {
        guard let first = await execute(id, messages, budget: budget, workers: workers) else { return nil }
        guard PlannerResponseContract.classify(first) == .taskDecomposition else { return first }
        log(id, "reply was a task breakdown, not a result; asking for the work itself")
        let retry = messages + [ChatMessage(role: "assistant", content: first), AgentPrompts.executeNotPlanCorrection()]
        guard let second = await execute(id, retry, budget: budget, workers: workers),
              PlannerResponseContract.classify(second) == .answer else {
            update(id) {
                $0.node.status = .failed
                $0.node.detail = "Returned a plan instead of a result"
                $0.log.append(stamp("rejected: output was a task decomposition"))
            }
            return nil
        }
        return second
    }

    /// Runs one agent with up to 4-hop failover along the fleet/workload fallback chain.
    /// Returns the answer text, or nil if all attempts failed or the run was cancelled.
    private func execute(_ id: String, _ messages: [ChatMessage], budget: Int,
                         workers: [FleetWorker]) async -> String? {
        guard var worker = agent(id)?.worker else { return nil }
        var tried: [FleetWorker] = []
        let maxAttempts = min(4, max(2, workers.count))
        let leaseID = await migrationCoordinator.issueLease(stageID: id)

        for attempt in 1...maxAttempts {
            if Task.isCancelled { return nil }

            // Pre-dispatch health & circuit-breaker revalidation
            let hostOnline = isHostOnlineProvider?(worker.host) ?? true
            let circuitAllowed = circuitBreakers.isDispatchAllowed(
                machineID: worker.host,
                endpointID: worker.base.absoluteString,
                modelID: worker.model,
                providerID: worker.cloudProviderID
            )
            if !hostOnline || !circuitAllowed {
                tried.append(worker)
                if let healthyFallback = failover(from: worker, excluding: tried, in: workers, forAgentID: id) {
                    fallbackCount += 1
                    log(id, "skipped unavailable \(worker.label) before dispatch; migrated to \(healthyFallback.label)")
                    worker = healthyFallback
                } else {
                    update(id) {
                        $0.node.status = .failed
                        $0.node.detail = "Blocked: \(worker.host) offline and no healthy fallback"
                        $0.log.append(stamp("blocked: no healthy worker available"))
                    }
                    return nil
                }
            }

            tried.append(worker)
            if attempt > 1 { fallbackCount += 1 }
            healthRegistry.recordStreamActivity(machineID: worker.host, activeCountDelta: 1, tokenReceived: false)
            defer {
                healthRegistry.recordStreamActivity(machineID: worker.host, activeCountDelta: -1, tokenReceived: false)
            }

            update(id) {
                $0.attempt = attempt
                $0.worker = worker
                $0.node.subtitle = worker.label
                $0.node.machineID = worker.host
                $0.node.providerID = worker.cloudProviderID ?? worker.host
                $0.node.actualModel = worker.model
                if $0.node.requestedModel.isEmpty { $0.node.requestedModel = worker.model }
                $0.node.attemptCount = attempt
                if attempt > 1 && $0.node.requestedModel != worker.model {
                    $0.node.substitutionLineage.append("Attempt \(attempt): \(worker.label)")
                }
                $0.node.status = attempt == 1 ? .running : .retrying
                $0.node.startedAt = $0.node.startedAt ?? time
                $0.node.progress = nil
                $0.node.detail = "Connecting · 0.0s"
                $0.tokens = 0
                $0.output = ""
                $0.log.append(stamp(attempt == 1 ? "started on \(worker.label)" : "retrying on \(worker.label)"))
            }
            refreshForkedSubagentCounts()
            let began = Date()
            let role: OrchestrationRole = switch id {
            case "planner": .planner
            case "synth": .synthesizer
            case "critic": .critic
            default: .executor
            }
            do {
                let stallWatchdogFlag = WatchdogStallSignal()
                let activity = StreamActivityClock()
                let currentWorker = worker
                let isBatchCLI = worker.cloudExecutablePath != nil && worker.cloudProviderID != nil
                var policy = watchdogPolicy
                if isBatchCLI { policy.maxExecutionDurationSeconds = timeoutConfig.standardCodingTaskSeconds }

                // The stream runs in its own task so the watchdog can actually abort a stalled
                // request (which then fails over) instead of only repainting the node.
                let consumer: Task<StreamResult, Error>
                if let execPath = worker.cloudExecutablePath, let provider = worker.cloudProviderID {
                    let combinedPrompt = messages.map(\.content).joined(separator: "\n\n")
                    let effortInfo = CanonicalModelEffortResolver.hasEmbeddedReasoningEffort(worker.model)
                    let args = CanonicalProviderInvocationBuilder.buildCLIArguments(
                        providerID: provider,
                        modelID: worker.model,
                        prompt: combinedPrompt,
                        workingDirectory: projectPath,
                        requestedEffort: effortInfo.hasEmbedded ? nil : "medium",
                        outputFormat: .text
                    )
                    try CanonicalProviderInvocationBuilder.validateArgumentVector(args, providerID: provider)
                    let workDirURL = (activeExecutionContext?.repositoryPath ?? projectPath)
                    let resolvedWorkURL: URL? = (!workDirURL.isEmpty && workDirURL != "/") ? URL(fileURLWithPath: workDirURL) : nil
                    guard FileManager.default.isExecutableFile(atPath: execPath) else {
                        throw FleetError("Cloud CLI \(provider) is not executable at \(execPath)")
                    }
                    let timeout = timeoutConfig.standardCodingTaskSeconds
                    consumer = Task { @MainActor [weak self] () throws -> StreamResult in
                        var r = StreamResult()
                        var stderrLines: [String] = []
                        var exitCode: Int32 = 0
                        var lastPaint = Date.distantPast
                        for try await item in ProcessRunner.stream(execPath, args, timeout: timeout, workingDirectory: resolvedWorkURL,
                                                                   onProcessStarted: { pid in activity.setProcess(pid) }) {
                            activity.touch()
                            switch item {
                            case .stdout(let line):
                                r.content += line + "\n"
                                r.chunks += max(1, line.split(whereSeparator: \.isWhitespace).count)
                                if Date().timeIntervalSince(lastPaint) > 0.066, let self {
                                    lastPaint = Date()
                                    let n = r.chunks, text = r.content
                                    let q = RunningFunctionProgressQuantifier.quantifyTokenStream(
                                        agentID: id, role: role, tokensGenerated: n, tokenBudget: budget,
                                        elapsedSeconds: Date().timeIntervalSince(began)
                                    )
                                    self.update(id) {
                                        $0.tokens = n
                                        $0.output = text
                                        $0.node.progress = q.fractionComplete
                                        $0.node.detail = "\(q.formatted) · \(n) tok"
                                    }
                                }
                            case .stderr(let err):
                                stderrLines.append(err)
                            case .exit(let code):
                                exitCode = code
                            }
                        }
                        activity.setProcess(nil)
                        if r.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            let errDetail = stderrLines.suffix(4).joined(separator: " | ")
                            if exitCode != 0 {
                                throw FleetError("Cloud CLI \(provider) exited (\(exitCode)): \(errDetail.isEmpty ? "non-zero exit" : errDetail)")
                            }
                            throw FleetError("Cloud CLI \(provider) exited (0) with empty response\(errDetail.isEmpty ? "" : ": \(errDetail)")")
                        }
                        return r
                    }
                } else {
                    let client = self.client
                    let base = worker.base, model = worker.model, host = worker.host
                    consumer = Task { @MainActor [weak self] () throws -> StreamResult in
                        var r = StreamResult()
                        var lastPaint = Date.distantPast
                        for try await event in client.stream(base: base, model: model, messages: messages, maxTokens: budget) {
                            activity.touch()
                            self?.healthRegistry.recordStreamActivity(machineID: host, tokenReceived: true)
                            switch event {
                            case .content(let s): r.content += s; r.chunks += 1
                            case .reasoning(let x): r.reasoning += x; r.chunks += 1
                            case .usage(_, let completion): r.sawUsage = true; r.chunks = completion
                            }
                            // Repaint at most ~15×/s; token streams can be much faster.
                            if Date().timeIntervalSince(lastPaint) > 0.066 || r.sawUsage, let self {
                                lastPaint = Date()
                                let n = r.chunks, text = r.content
                                let elapsed = Date().timeIntervalSince(began)
                                self.update(id) {
                                    $0.tokens = n
                                    $0.output = text
                                    $0.node.progress = nil
                                    $0.node.detail = String(format: "Generating · %d tok · %.1fs", n, elapsed)
                                }
                            }
                        }
                        return r
                    }
                }

                let tickerTask = Task { @MainActor [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(250))
                        guard !Task.isCancelled, let self else { break }
                        let currentAgent = self.agent(id)
                        guard currentAgent?.node.status.isActive == true else { continue }
                        let tokens = currentAgent?.tokens ?? 0
                        let elapsed = Date().timeIntervalSince(began)
                        let stillOnline = self.isHostOnlineProvider?(currentWorker.host) ?? true
                        let snap = ExecutionWatchdogSnapshot.evaluate(
                            requestID: id,
                            elapsedSeconds: elapsed,
                            tokensGenerated: tokens,
                            lastActivityAgeSeconds: activity.age,
                            retryCount: attempt - 1,
                            endpointReachable: stillOnline,
                            policy: policy,
                            isBatchCLI: isBatchCLI,
                            processAlive: activity.processAlive
                        )
                        if snap.isStalled {
                            stallWatchdogFlag.markStalled(reason: "Watchdog: \(snap.truthfulStatusLabel) on \(currentWorker.label) (no output for \(Int(activity.age))s)")
                            self.update(id) { $0.node.detail = snap.truthfulStatusLabel }
                            consumer.cancel()
                            break
                        }
                        // Streaming nodes repaint themselves while tokens flow; only label the waits.
                        if tokens == 0 {
                            self.update(id) {
                                $0.node.progress = nil
                                $0.node.detail = snap.truthfulStatusLabel
                            }
                        }
                    }
                }
                defer { tickerTask.cancel() }

                let streamed: StreamResult
                do {
                    streamed = try await withTaskCancellationHandler {
                        try await consumer.value
                    } onCancel: {
                        consumer.cancel()
                    }
                } catch {
                    if let stallMsg = stallWatchdogFlag.stallReason { throw FleetError(stallMsg) }
                    throw error
                }
                if let stallMsg = stallWatchdogFlag.stallReason { throw FleetError(stallMsg) }
                let content = streamed.content, reasoningContent = streamed.reasoning
                let chunks = streamed.chunks
                let answer = ChatStreamParser.stripThinking(content)
                if answer.isEmpty {
                    // Reasoning is never promoted to a deliverable; fail over instead.
                    throw FleetError(reasoningContent.isEmpty
                        ? "Model returned no answer text"
                        : "Model spent its token budget on reasoning and returned no answer")
                }
                let secs = max(0.1, Date().timeIntervalSince(began))
                let n = chunks
                circuitBreakers.recordSuccess(machineID: worker.host, endpointID: worker.base.absoluteString, modelID: worker.model)
                _ = await migrationCoordinator.acceptOutput(
                    stageID: id,
                    leaseID: leaseID,
                    attemptNumber: attempt,
                    machineID: worker.host,
                    modelID: worker.model,
                    output: answer
                )
                update(id) {
                    $0.tokens = n
                    $0.output = answer
                    $0.node.status = .done
                    $0.node.progress = 1
                    $0.node.finishedAt = time
                    $0.node.detail = String(format: "✓ %.1fs · %.1fk tok · %.0f t/s", secs, Double(n) / 1000, Double(n) / secs)
                    $0.log.append(stamp(String(format: "finished, %d tokens in %.1fs", n, secs)))
                }
                return answer
            } catch {
                if Task.isCancelled { return nil }
                let message = (error as? FleetError)?.message ?? error.localizedDescription
                let diagnosis = FailureClassifier.classify(taskID: id, errorMessage: message)
                let isMachineOutage = !(isHostOnlineProvider?(worker.host) ?? true)
                circuitBreakers.recordFailure(
                    machineID: worker.host,
                    endpointID: worker.base.absoluteString,
                    modelID: worker.model,
                    isMachineWideOutage: isMachineOutage,
                    isEndpointWideFailure: message.lowercased().contains("connect") || message.lowercased().contains("timed out")
                )
                update(id) {
                    $0.node.status = attempt < maxAttempts ? .recovering : .failed
                    $0.node.detail = attempt < maxAttempts ? "recovering" : "failed"
                    $0.node.failureCategory = diagnosis.code.rawValue
                    $0.node.recoveryStrategy = diagnosis.recommendedIntervention.rawValue
                    $0.node.attemptHistory.append("Attempt \(attempt) (\(worker.label)): \(message)")
                    $0.failedAt = time
                    $0.log.append(stamp("failed [\(diagnosis.code.rawValue)]: \(message)"))
                }
                guard attempt < maxAttempts, let next = failover(from: worker, excluding: tried, in: workers, forAgentID: id) else { break }
                try? await Task.sleep(for: .seconds(1.0))
                worker = next
            }
        }
        update(id) { $0.node.finishedAt = time }
        return nil
    }

    /// Prefers same-provider alternatives first (e.g. sibling Antigravity/Gemini models) before cross-provider fallback,
    /// avoiding unexplained jumps to Claude.
    private func failover(from w: FleetWorker, excluding tried: [FleetWorker], in workers: [FleetWorker], forAgentID id: String) -> FleetWorker? {
        let untriedAll = workers.filter { !tried.contains($0) }
        let nonHeavy = untriedAll.filter { !GPTOSSVariantResolution.resolve($0.model).isHeavyweight120B }
        let untried = nonHeavy.isEmpty ? untriedAll : nonHeavy
        if let sameProvider = untried.first(where: { $0.cloudProviderID != nil && $0.cloudProviderID == w.cloudProviderID }) {
            return sameProvider
        }
        if id == "critic" || id == "synth" || id == "planner" {
            let sorted = untried.sorted { Self.criticScore($0) > Self.criticScore($1) }
            return sorted.first { $0.host != w.host } ?? sorted.first
        }
        return untried.first { $0.host != w.host } ?? untried.first
    }

    static func selectBestCritic(
        from workers: [FleetWorker],
        planner: FleetWorker,
        tier: CritiqueTier = .l2PrimaryReasoning,
        gptOSSPolicy: GPTOSSUsagePolicy = .arbitrationOnly
    ) -> FleetWorker {
        let nonPlanner = workers.filter { $0 != planner }
        let pool = nonPlanner.isEmpty ? workers : nonPlanner
        return pool.max {
            criticScore($0, tier: tier, plannerModel: planner.model, gptOSSPolicy: gptOSSPolicy) <
            criticScore($1, tier: tier, plannerModel: planner.model, gptOSSPolicy: gptOSSPolicy)
        } ?? planner
    }

    static func selectBestSynthesizer(from workers: [FleetWorker], planner: FleetWorker) -> FleetWorker {
        let pool = workers.isEmpty ? [planner] : workers
        return pool.max {
            criticScore($0, tier: .l2PrimaryReasoning, plannerModel: planner.model, gptOSSPolicy: .arbitrationOnly) <
            criticScore($1, tier: .l2PrimaryReasoning, plannerModel: planner.model, gptOSSPolicy: .arbitrationOnly)
        } ?? planner
    }

    static func criticScore(
        _ w: FleetWorker,
        tier: CritiqueTier = .l2PrimaryReasoning,
        plannerModel: String? = nil,
        gptOSSPolicy: GPTOSSUsagePolicy = .arbitrationOnly
    ) -> Int {
        var score = 0
        let h = w.host.lowercased()
        let m = w.model.lowercased()
        if w.isLoaded { score += 45 }

        // Hardware residency preference: Jetson for efficient Nemotron critique, Studio/DGX/RTX for independent reasoning
        if h.contains("jetson") { score += 48 }
        else if h.contains("studio") { score += 42 }
        else if h.contains("dgx") { score += 40 }
        else if h.contains("rtx") && !h.contains("legion") { score += 35 }
        else if h.contains("legion") { score += 24 }
        else if h.contains("claude") || h.contains("agy") || h.contains("codex") { score += 26 }
        else if h.contains("macbook") { score -= 25 }

        // Enforce GPTOSSUsagePolicy: gpt-oss-120b is reserved for L4 arbitration by default
        let gptRes = GPTOSSVariantResolution.resolve(w.model)
        if gptRes.isHeavyweight120B {
            switch gptOSSPolicy {
            case .disabled:
                score -= 200
            case .arbitrationOnly:
                score += (tier == .l4HeavyweightArbitration) ? 55 : -120
            case .criticalTasksOnly:
                score += (tier >= .l3IndependentCrossModel) ? 40 : -90
            case .unrestricted:
                score += 45
            }
        } else if m.contains("nemotron-3.5") || m.contains("nemotron-3-nano") || m.contains("qwen3-30b-a3b") {
            score += 50
        } else if m.contains("nemotron-nano-4b") || m.contains("qwen3-8b") || m.contains("qwen3-4b") || m.contains("gemma") || m.contains("lfm") {
            score += (tier == .l1Lightweight) ? 46 : 30
        } else if m.contains("gpt-oss-20b") || m.contains("35b") || m.contains("30b") || m.contains("sonnet") {
            score += 36
        } else if m.contains("qwen3-coder-next") || m.contains("opus") || m.contains("argon") || m.contains("neon") || m.contains("astra") {
            score += 38
        } else if m.contains("7b") || m.contains("8b") || m.contains("9b") || m.contains("4b") {
            score += (tier == .l1Lightweight) ? 28 : 12
        }

        // Reward model-family independence relative to planner/executor
        if let pm = plannerModel?.lowercased(), !pm.isEmpty {
            let sameFamily = (pm.contains("qwen") && m.contains("qwen"))
                || (pm.contains("nemotron") && m.contains("nemotron"))
                || (pm.contains("gpt-oss") && m.contains("gpt-oss"))
            score += sameFamily ? -15 : 15
        }
        return score
    }

    // MARK: State helpers

    private func addAgent(id: String, title: String, wave: Int, deps: [String], task: String, worker: FleetWorker?) {
        var node = FlowNode(id: id, title: title, subtitle: worker?.label ?? "fleet", wave: wave, deps: deps,
                            status: .queued, progress: 0, detail: "", appearedAt: time)
        node.requestedModel = worker?.model ?? ""
        node.actualModel = worker?.model ?? ""
        node.providerID = worker?.cloudProviderID ?? worker?.host ?? ""
        var a = Agent(node: node, task: task, duration: 0, tokenRate: 0)
        a.worker = worker
        agents.append(a)
    }

    private func update(_ id: String, _ body: (inout Agent) -> Void) {
        guard let i = agents.firstIndex(where: { $0.node.id == id }) else { return }
        body(&agents[i])
    }

    func skipOptionalNode(_ id: String) {
        update(id) {
            $0.node.status = .skipped
            $0.node.detail = "Skipped by operator"
            $0.log.append(stamp("skipped by operator"))
        }
    }

    private func log(_ id: String, _ text: String) { update(id) { $0.log.append(stamp(text)) } }
    private func stamp(_ s: String) -> String { String(format: "%5.1fs  ", time) + s }
}

/// What a stage's stream produced.
private struct StreamResult: Sendable {
    var content = ""
    var reasoning = ""
    var chunks = 0
    var sawUsage = false
}

/// Last time a stream produced anything, and whether its subprocess is still alive. Written
/// from the stream task and process callbacks, read by the watchdog.
private final class StreamActivityClock: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date()
    private var pid: Int32?

    func touch() { lock.withLock { last = Date() } }
    var age: TimeInterval { lock.withLock { Date().timeIntervalSince(last) } }
    func setProcess(_ pid: Int32?) { lock.withLock { self.pid = pid } }
    /// True unless we know the process id and the process is gone.
    var processAlive: Bool {
        guard let pid = lock.withLock({ pid }) else { return true }
        return kill(pid, 0) == 0
    }
}

private final class WatchdogStallSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var reason: String?

    var stallReason: String? {
        lock.lock()
        defer { lock.unlock() }
        return reason
    }

    func markStalled(reason: String) {
        lock.lock()
        defer { lock.unlock() }
        self.reason = reason
    }
}
