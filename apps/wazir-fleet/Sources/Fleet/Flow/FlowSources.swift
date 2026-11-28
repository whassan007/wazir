import FleetCore
import Foundation
import Observation

enum FlowSource: Hashable {
    case operation(UUID)
    case demo
}

// MARK: - Fleet operations → flow graph

enum FleetFlow {
    /// The command is the pump; plan steps run in order, so each step feeds the next;
    /// a final block shows the operation's outcome.
    static func graph(for op: OperationRecord) -> FlowGraph {
        func t(_ d: Date?) -> Double? { d?.timeIntervalSinceReferenceDate }
        var nodes: [FlowNode] = []
        var prev: String?
        for (i, step) in op.plan.steps.enumerated() {
            let st = op.steps[step.id] ?? .pending
            let (status, progress, detail): (FlowStatus, Double?, String) = switch st {
            case .pending: (.queued, nil, "")
            case .running(let p, let d):
                {
                    let q = op.stepProgressQuantification(for: step.id)
                    let text = q.map { qVal in d.map { "\(qVal.formatted) · \($0)" } ?? qVal.formatted } ?? (d ?? "")
                    return (.running, q?.fractionComplete ?? p, text)
                }()
            case .succeeded: (.done, 1, "")
            case .failed: (.failed, nil, "")
            case .skipped: (.skipped, nil, "")
            }
            let id = "step-\(step.id)"
            nodes.append(FlowNode(id: id, title: step.hostName,
                                  subtitle: "\(step.verb.rawValue) \(step.model)",
                                  wave: i, deps: prev.map { [$0] } ?? [], status: status, progress: progress,
                                  detail: detail, appearedAt: nil,
                                  startedAt: t(op.stepStartedAt[step.id]), finishedAt: t(op.stepFinishedAt[step.id])))
            prev = id
        }
        let resultStatus: FlowStatus = switch op.phase {
        case .running: .queued
        case .succeeded: .done
        case .failed: .failed
        case .cancelled: .skipped
        }
        nodes.append(FlowNode(id: "result", title: op.dryRun ? "Dry run" : "Result",
                              subtitle: op.phase.label.lowercased(), wave: op.plan.steps.count,
                              deps: prev.map { [$0] } ?? [], status: resultStatus, progress: nil, detail: "",
                              appearedAt: nil, startedAt: t(op.finishedAt), finishedAt: t(op.finishedAt)))
        return FlowGraph(nodes: nodes, sourceLabel: "Command",
                         sourceActiveAt: op.startedAt.timeIntervalSinceReferenceDate,
                         isActive: op.phase == .running)
    }
}

// MARK: - Simulated multi-agent run

/// Small deterministic RNG so a given prompt always produces the same plan.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Simulated planner → parallel workers → synthesizer → critic run. Workers are assigned to
/// models that are actually on the fleet, so the demo shows which machine would do what.
/// Nothing is sent to any host.
@MainActor
@Observable
final class AgentSimulation {
    struct Agent {
        var node: FlowNode
        var task: String
        var duration: Double
        var tokenRate: Double
        var failsOnce = false
        var attempt = 1
        var tokens = 0
        var failedAt: Double?
        var log: [String] = []
        /// Live runs only: the answer streamed so far, and the model doing the work.
        var output = ""
        var worker: FleetWorker?
    }

    var prompt = ""
    var executionPattern: FlowExecutionPattern = .parallelFanOut
    var maxLoopIterations: Int = 3
    private(set) var currentLoopIteration: Int = 1
    private(set) var loopExitRequested: Bool = false
    private(set) var agents: [Agent] = []
    private(set) var time: Double = 0
    private(set) var isRunning = false
    var isPaused = false
    var speed: Double = 1

    private var timer: Timer?
    private var planExpanded = false
    private var rng = SplitMix64(state: 1)
    private var workers: [(model: String, host: String)] = []

    var canExitLoopEarly: Bool {
        isRunning && executionPattern == .loopAndExit && !loopExitRequested
    }

    func requestLoopExit() {
        loopExitRequested = true
        for i in agents.indices where agents[i].node.id == "synth" || agents[i].node.id == "critic" || agents[i].node.id == "result" {
            agents[i].node.status = .done
            agents[i].node.progress = 1
            agents[i].node.finishedAt = time
            agents[i].log.append(stamp("loop exited early by operator"))
        }
        stop()
    }

    var graph: FlowGraph {
        let loops: [FlowFeedbackLoopEdge] = if executionPattern == .loopAndExit, agent("synth") != nil, agent("critic") != nil {
            [FlowFeedbackLoopEdge(fromID: "critic", toID: "synth", iteration: currentLoopIteration, maxIterations: maxLoopIterations, isActive: isRunning && !loopExitRequested)]
        } else {
            []
        }
        return FlowGraph(nodes: agents.map(\.node), sourceLabel: "Prompt",
                         sourceActiveAt: agents.isEmpty ? nil : 0, isActive: isRunning && !isPaused,
                         feedbackLoops: loops)
    }
    var totalTokens: Int { agents.reduce(0) { $0 + $1.tokens } }
    var retries: Int { agents.reduce(0) { $0 + $1.attempt - 1 } }
    func agent(_ id: String?) -> Agent? { agents.first { $0.node.id == id } }

    var progressQuantification: TaskProgressQuantification {
        let inputs = agents.map { a in
            DAGNodeProgressInput(
                id: a.node.id,
                wave: a.node.wave,
                isTerminal: a.node.status == .done || a.node.status == .verified || a.node.status == .skipped,
                isActive: a.node.status.isActive,
                progress: a.node.progress,
                elapsedSeconds: a.node.startedAt.map { max(0, time - $0) * 60.0 } ?? 0,
                expectedDurationSeconds: max(1.0, a.duration) * 60.0
            )
        }
        return RunningFunctionProgressQuantifier.quantifyDAG(nodes: inputs)
    }

    /// `pool` is (model, host) pairs from the fleet's inventory; loaded models first.
    func start(pool: [(model: String, host: String)]) {
        timer?.invalidate()
        rng = SplitMix64(state: UInt64(truncatingIfNeeded: prompt.utf8.reduce(5381) { ($0 &* 33) &+ Int($1) }))
        workers = pool.isEmpty ? [("sonnet", "cloud"), ("haiku", "cloud")] : pool
        time = 0
        currentLoopIteration = 1
        loopExitRequested = false
        planExpanded = false
        agents = [makeAgent(id: "planner", title: "Planner", wave: 0, deps: [],
                            task: "Break the prompt into parallel subtasks", duration: 2.6, rate: 900,
                            worker: workers[0])]
        isRunning = true
        isPaused = false
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isPaused else { return }
                self.tick(1.0 / 60.0 * self.speed)
            }
        }
    }

    func stop() { timer?.invalidate(); timer = nil; isRunning = false }

    private func makeAgent(id: String, title: String, wave: Int, deps: [String], task: String,
                           duration: Double, rate: Double, worker: (model: String, host: String),
                           failsOnce: Bool = false) -> Agent {
        Agent(node: FlowNode(id: id, title: title, subtitle: "\(worker.model) @ \(worker.host)", wave: wave,
                             deps: deps, status: .queued, progress: 0, detail: "0%", appearedAt: time),
              task: task, duration: duration, tokenRate: rate, failsOnce: failsOnce)
    }

    private func tick(_ dt: Double) {
        time += dt
        for i in agents.indices {
            var a = agents[i]
            switch a.node.status {
            case .queued:
                if a.node.deps.allSatisfy({ d in agents.first { $0.node.id == d }?.node.status == .done }) {
                    a.node.status = .running
                    a.node.startedAt = a.node.startedAt ?? time
                    a.log.append(stamp("started on \(a.node.subtitle)"))
                }
            case .running, .retrying:
                let p = min(1, (a.node.progress ?? 0) + dt / a.duration)
                a.node.progress = p
                a.tokens += Int(a.tokenRate * dt * Double.random(in: 0.6...1.4, using: &rng))
                let q = RunningFunctionProgressQuantifier.quantify(
                    functionName: a.node.id,
                    explicitProgress: p,
                    elapsedSeconds: max(0.1, time - (a.node.startedAt ?? time)) * 60.0,
                    expectedDurationSeconds: max(1.0, a.duration) * 60.0
                )
                a.node.detail = q.formatted
                if a.failsOnce && a.attempt == 1 && p >= 0.55 {
                    a.node.status = .failed
                    a.failedAt = time
                    a.log.append(stamp("failed: tool call timed out"))
                } else if p >= 1 {
                    a.node.status = .done
                    a.node.finishedAt = time
                    a.node.detail = String(format: "%.1fk tok", Double(a.tokens) / 1000)
                    a.log.append(stamp("finished, \(a.tokens.formatted()) tokens"))
                }
            case .failed:
                if time - (a.failedAt ?? time) > 1.2 {
                    a.node.status = .retrying
                    a.attempt += 1
                    a.node.progress = 0
                    a.log.append(stamp("retrying (attempt \(a.attempt))"))
                }
            case .potential, .chosen, .done, .verified, .evaluated, .learned, .recovering, .replanning, .skipped, .blocked:
                break
            }
            agents[i] = a
        }
        if !planExpanded, agents.first?.node.status == .done { expandPlan() }
        if planExpanded, executionPattern == .loopAndExit, !loopExitRequested,
           currentLoopIteration < maxLoopIterations,
           let criticIdx = agents.firstIndex(where: { $0.node.id == "critic" }),
           agents[criticIdx].node.status == .done,
           let synthIdx = agents.firstIndex(where: { $0.node.id == "synth" }),
           let resultIdx = agents.firstIndex(where: { $0.node.id == "result" }) {
            currentLoopIteration += 1
            agents[synthIdx].node.status = .running
            agents[synthIdx].node.progress = 0
            agents[synthIdx].node.finishedAt = nil
            agents[synthIdx].node.detail = "Pass \(currentLoopIteration)/\(maxLoopIterations)"
            agents[synthIdx].log.append(stamp("loop pass \(currentLoopIteration)/\(maxLoopIterations)"))

            agents[criticIdx].node.status = .queued
            agents[criticIdx].node.progress = 0
            agents[criticIdx].node.finishedAt = nil
            agents[criticIdx].node.detail = "Pass \(currentLoopIteration)/\(maxLoopIterations)"

            agents[resultIdx].node.status = .queued
            agents[resultIdx].node.progress = 0
            agents[resultIdx].node.finishedAt = nil
        }
        if planExpanded, agents.allSatisfy({ $0.node.status == .done }) { stop() }
    }

    private func stamp(_ s: String) -> String { String(format: "%5.1fs  ", time) + s }

    private func expandPlan() {
        planExpanded = true
        let pool = ["Market sizing", "Competitor scan", "Regulation", "Tech trends",
                    "Customer sentiment", "Pricing models", "Supply chain", "Risk review"]
        let count = Int.random(in: 4...6, using: &rng)
        let failIndex = Int.random(in: 0..<count, using: &rng)
        var research: [String] = []
        for (i, topic) in pool.shuffled(using: &rng).prefix(count).enumerated() {
            let id = "r\(i)"
            research.append(id)
            let deps = (executionPattern == .sequentialChain && i > 0) ? ["r\(i - 1)"] : ["planner"]
            let wave = executionPattern == .sequentialChain ? (1 + i) : 1
            let title = executionPattern == .competingModels ? "Candidate \(i + 1)" : topic
            agents.append(makeAgent(id: id, title: title, wave: wave, deps: deps, task: "\(topic) for: \(prompt)",
                                    duration: Double.random(in: 3...8, using: &rng),
                                    rate: Double.random(in: 500...1400, using: &rng),
                                    worker: workers[(i + 1) % workers.count], failsOnce: i == failIndex))
        }
        let synthWave = executionPattern == .sequentialChain ? (1 + count) : 2
        agents.append(makeAgent(id: "synth", title: executionPattern == .competingModels ? "Comparator" : "Synthesizer",
                                wave: synthWave, deps: research,
                                task: "Merge research into a draft", duration: 5, rate: 1500, worker: workers[0]))
        agents.append(makeAgent(id: "critic", title: executionPattern == .competingModels ? "Adjudicator" : "Critic",
                                wave: synthWave + 1, deps: ["synth"],
                                task: "Check the draft for gaps and errors", duration: 3, rate: 800,
                                worker: workers[min(1, workers.count - 1)]))
        agents.append(makeAgent(id: "result", title: "Result", wave: synthWave + 2, deps: ["critic"],
                                task: "Final answer", duration: 0.8, rate: 0, worker: ("output", "fleet")))
        agents[0].log.append(stamp("plan created: \(count + 3) agents"))
    }
}
