import Foundation

// MARK: - Section 5 & 8: Machine-Readable Composable Workflow Graph Schema

public enum WorkflowNodeKind: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case physicalMachine
    case localModel
    case cloudProvider
    case workerPool
    case planningAgent
    case executionAgent
    case evaluator
    case supervisor
    case router
    case improvementLoop
    case humanApprovalGate
    case gitOperation
    case script
    case deterministicTool
    case knowledgeSource
    case artifactGenerator
    case conditionalDecision
    case subWorkflow

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .physicalMachine: "Physical Machine"
        case .localModel: "Local Model"
        case .cloudProvider: "Cloud Provider"
        case .workerPool: "Worker Pool"
        case .planningAgent: "Planning Agent"
        case .executionAgent: "Execution Agent"
        case .evaluator: "Evaluator"
        case .supervisor: "Supervisor"
        case .router: "Router"
        case .improvementLoop: "Improvement Loop"
        case .humanApprovalGate: "Human Approval Gate"
        case .gitOperation: "Git Operation"
        case .script: "Script"
        case .deterministicTool: "Deterministic Tool"
        case .knowledgeSource: "Knowledge Source"
        case .artifactGenerator: "Artifact Generator"
        case .conditionalDecision: "Conditional Decision"
        case .subWorkflow: "Nested Sub-Workflow"
        }
    }
}

public enum NodeAssignmentPolicy: String, Codable, Sendable, CaseIterable, Hashable {
    case pinned
    case preferred
    case automatic
}

public struct NodeRetryPolicy: Codable, Sendable, Equatable {
    public var maxRetries: Int
    public var backoffSeconds: Double

    public init(maxRetries: Int = 2, backoffSeconds: Double = 1.0) {
        self.maxRetries = maxRetries
        self.backoffSeconds = backoffSeconds
    }
}

public struct BoundedLoopConstruct: Codable, Sendable, Equatable {
    public var maxIterations: Int
    public var convergenceThreshold: Double
    public var bodyNodeIDs: [String]
    public var terminationConditions: [ImprovementTerminationCondition]

    public init(
        maxIterations: Int = 5,
        convergenceThreshold: Double = 0.01,
        bodyNodeIDs: [String] = [],
        terminationConditions: [ImprovementTerminationCondition] = [.targetQualityReached, .maxIterationsReached, .belowConvergenceThreshold]
    ) {
        self.maxIterations = max(1, maxIterations)
        self.convergenceThreshold = convergenceThreshold
        self.bodyNodeIDs = bodyNodeIDs
        self.terminationConditions = terminationConditions
    }
}

public struct WorkflowNodeSpec: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var kind: WorkflowNodeKind
    public var inputType: String
    public var outputType: String
    public var assignedMachineID: String?
    public var assignedModelID: String?
    public var actualMachineID: String?
    public var actualModelID: String?
    public var substitutionReason: String?
    public var assignmentPolicy: NodeAssignmentPolicy
    public var timeoutSeconds: Double
    public var retryPolicy: NodeRetryPolicy
    public var requiredMemoryMB: Int
    public var requiredCapabilities: Set<ModelCapability>
    public var artifactReferences: [String]
    public var isCollapsedGroup: Bool
    public var subWorkflowGraph: ComposableWorkflowGraph?
    public var boundedLoop: BoundedLoopConstruct?

    public init(
        id: String,
        title: String,
        kind: WorkflowNodeKind,
        inputType: String = "Context",
        outputType: String = "Artifact",
        assignedMachineID: String? = nil,
        assignedModelID: String? = nil,
        actualMachineID: String? = nil,
        actualModelID: String? = nil,
        substitutionReason: String? = nil,
        assignmentPolicy: NodeAssignmentPolicy = .automatic,
        timeoutSeconds: Double = 120,
        retryPolicy: NodeRetryPolicy = NodeRetryPolicy(),
        requiredMemoryMB: Int = 4096,
        requiredCapabilities: Set<ModelCapability> = [.generalChat],
        artifactReferences: [String] = [],
        isCollapsedGroup: Bool = false,
        subWorkflowGraph: ComposableWorkflowGraph? = nil,
        boundedLoop: BoundedLoopConstruct? = nil
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.inputType = inputType
        self.outputType = outputType
        self.assignedMachineID = assignedMachineID
        self.assignedModelID = assignedModelID
        self.actualMachineID = actualMachineID
        self.actualModelID = actualModelID
        self.substitutionReason = substitutionReason
        self.assignmentPolicy = assignmentPolicy
        self.timeoutSeconds = timeoutSeconds
        self.retryPolicy = retryPolicy
        self.requiredMemoryMB = requiredMemoryMB
        self.requiredCapabilities = requiredCapabilities
        self.artifactReferences = artifactReferences
        self.isCollapsedGroup = isCollapsedGroup
        self.subWorkflowGraph = subWorkflowGraph
        self.boundedLoop = boundedLoop
    }
}

public struct WorkflowEdgeSpec: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(sourceNodeID)->\(targetNodeID):\(condition ?? "always"):\(isFailurePath ? "err" : "ok")" }
    public var sourceNodeID: String
    public var targetNodeID: String
    public var condition: String?
    public var isFailurePath: Bool

    public init(sourceNodeID: String, targetNodeID: String, condition: String? = nil, isFailurePath: Bool = false) {
        self.sourceNodeID = sourceNodeID
        self.targetNodeID = targetNodeID
        self.condition = condition
        self.isFailurePath = isFailurePath
    }
}

public struct ComposableWorkflowGraph: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var version: String
    public var pattern: OrchestrationPatternKind
    public var title: String
    public var nodes: [WorkflowNodeSpec]
    public var edges: [WorkflowEdgeSpec]

    public init(
        id: String = UUID().uuidString,
        version: String = "1.0.0",
        pattern: OrchestrationPatternKind,
        title: String,
        nodes: [WorkflowNodeSpec],
        edges: [WorkflowEdgeSpec]
    ) {
        self.id = id
        self.version = version
        self.pattern = pattern
        self.title = title
        self.nodes = nodes
        self.edges = edges
    }

    /// Validates that ordinary DAG edges contain no uncontrolled cycles,
    /// while explicit `BoundedLoopConstruct` nodes have valid bounds.
    public func validateGraph() -> [String] {
        var errors: [String] = []
        let nodeIDs = Set(nodes.map(\.id))
        if nodeIDs.count != nodes.count {
            errors.append("Duplicate node IDs detected in workflow '\(id)'.")
        }
        for e in edges {
            if !nodeIDs.contains(e.sourceNodeID) { errors.append("Edge references missing source '\(e.sourceNodeID)'.") }
            if !nodeIDs.contains(e.targetNodeID) { errors.append("Edge references missing target '\(e.targetNodeID)'.") }
        }

        // Cycle check on ordinary DAG edges (uncontrolled cycles are prohibited)
        var adj: [String: [String]] = [:]
        for e in edges where !e.isFailurePath {
            adj[e.sourceNodeID, default: []].append(e.targetNodeID)
        }
        var visiting = Set<String>()
        var visited = Set<String>()
        func hasCycle(_ nid: String) -> Bool {
            if visiting.contains(nid) { return true }
            if visited.contains(nid) { return false }
            visiting.insert(nid)
            for nxt in adj[nid] ?? [] {
                if hasCycle(nxt) { return true }
            }
            visiting.remove(nid)
            visited.insert(nid)
            return false
        }
        for n in nodes where hasCycle(n.id) {
            errors.append("Uncontrolled cycle detected involving node '\(n.id)'. Use BoundedLoopConstruct for iterative loops.")
            break
        }

        for n in nodes {
            if let loop = n.boundedLoop, loop.maxIterations < 1 {
                errors.append("BoundedLoopConstruct on '\(n.id)' must have maxIterations >= 1.")
            }
            if let sub = n.subWorkflowGraph {
                errors.append(contentsOf: sub.validateGraph())
            }
        }
        return errors
    }

    public func exportJSON() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(self)
    }

    public static func importJSON(_ data: Data) throws -> ComposableWorkflowGraph {
        try JSONDecoder().decode(ComposableWorkflowGraph.self, from: data)
    }
}

// MARK: - Pattern Execution Result & Registry

public struct PatternNodeTrace: Codable, Sendable, Equatable, Identifiable {
    public var id: String { nodeID }
    public var nodeID: String
    public var kind: WorkflowNodeKind
    public var status: String
    public var output: String
    public var durationSeconds: Double
    public var iterationCount: Int
}

public struct PatternExecutionResult: Codable, Sendable, Equatable {
    public var workflowID: String
    public var pattern: OrchestrationPatternKind
    public var succeeded: Bool
    public var nodeTraces: [PatternNodeTrace]
    public var finalOutput: String
    public var artifactRefs: [String]
}

public actor PatternRegistry {
    private var templates: [OrchestrationPatternKind: ComposableWorkflowGraph] = [:]

    public init() {
        for p in OrchestrationPatternKind.allCases {
            templates[p] = Self.defaultGraph(for: p)
        }
    }

    public func template(for pattern: OrchestrationPatternKind) -> ComposableWorkflowGraph {
        templates[pattern] ?? Self.defaultGraph(for: pattern)
    }

    public func allTemplates() -> [ComposableWorkflowGraph] {
        OrchestrationPatternKind.allCases.compactMap { templates[$0] }
    }

    public func registerCustomTemplate(_ graph: ComposableWorkflowGraph) throws(FleetError) {
        let errs = graph.validateGraph()
        guard errs.isEmpty else {
            throw FleetError("Invalid workflow graph: \(errs.joined(separator: "; "))")
        }
        templates[graph.pattern] = graph
    }

    /// Executes any composable workflow graph (including nested sub-workflows and bounded loops).
    public func executeGraph(
        _ graph: ComposableWorkflowGraph,
        input: String,
        isCancelled: @escaping @Sendable () -> Bool = { false },
        nodeHandler: @escaping @Sendable (WorkflowNodeSpec, String) async throws -> String
    ) async throws -> PatternExecutionResult {
        let validationErrors = graph.validateGraph()
        guard validationErrors.isEmpty else {
            throw FleetError("Workflow validation failed: \(validationErrors.joined(separator: "; "))")
        }

        var traces: [PatternNodeTrace] = []
        var outputs: [String: String] = [:]
        var artifacts: [String] = []
        var remaining = Set(graph.nodes.map(\.id))
        let nodeByID = Dictionary(graph.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var incomingDeps: [String: Set<String>] = [:]
        var incomingFailureDeps: [String: Set<String>] = [:]
        for n in graph.nodes {
            incomingDeps[n.id] = []
            incomingFailureDeps[n.id] = []
        }
        for e in graph.edges {
            if e.isFailurePath {
                incomingFailureDeps[e.targetNodeID, default: []].insert(e.sourceNodeID)
            } else {
                incomingDeps[e.targetNodeID, default: []].insert(e.sourceNodeID)
            }
        }
        let failureOnlyNodes = Set(graph.nodes.map(\.id).filter {
            (incomingDeps[$0]?.isEmpty ?? true) && !(incomingFailureDeps[$0]?.isEmpty ?? true)
        })
        var failedNodeIDs = Set<String>()
        var activatedFailureNodes = Set<String>()

        while !remaining.isEmpty {
            if isCancelled() {
                throw FleetError("Workflow '\(graph.title)' cancelled.")
            }
            // Drop failure-only nodes whose failure triggers have all completed without failing
            let unactivatedFailureNodes = remaining.filter { nid in
                failureOnlyNodes.contains(nid) && !activatedFailureNodes.contains(nid)
            }
            for nid in unactivatedFailureNodes {
                let triggers = incomingFailureDeps[nid] ?? []
                if triggers.allSatisfy({ !remaining.contains($0) }) && triggers.isDisjoint(with: failedNodeIDs) {
                    remaining.remove(nid)
                    traces.append(PatternNodeTrace(
                        nodeID: nid,
                        kind: nodeByID[nid]?.kind ?? .executionAgent,
                        status: "skipped",
                        output: "Skipped recovery/fallback path (primary succeeded).",
                        durationSeconds: 0,
                        iterationCount: 0
                    ))
                }
            }
            if remaining.isEmpty { break }

            let readyIDs = remaining.filter { id in
                if failureOnlyNodes.contains(id) && !activatedFailureNodes.contains(id) {
                    return false
                }
                let deps = incomingDeps[id] ?? []
                return deps.allSatisfy { !remaining.contains($0) }
            }.sorted()

            guard !readyIDs.isEmpty else {
                throw FleetError("Deadlock or unsatisfied dependencies in workflow '\(graph.title)'.")
            }

            let batchResults: [(WorkflowNodeSpec, String, Double, Int, [String], Bool)] = try await withThrowingTaskGroup(
                of: (WorkflowNodeSpec, String, Double, Int, [String], Bool).self
            ) { group in
                for nid in readyIDs {
                    guard let node = nodeByID[nid] else { continue }
                    let deps = Array(incomingDeps[nid] ?? []).sorted()
                    let failDeps = Array(incomingFailureDeps[nid] ?? []).sorted()
                    let contextSources = deps + failDeps.filter { failedNodeIDs.contains($0) }
                    let nodeInput = contextSources.isEmpty ? input : contextSources.compactMap { outputs[$0] }.joined(separator: "\n\n")
                    let hasFailureFallback = graph.edges.contains { $0.sourceNodeID == nid && $0.isFailurePath }
                    group.addTask {
                        let started = Date()
                        var subArtifacts: [String] = node.artifactReferences
                        var iterations = 1
                        let out: String
                        var didFail = false
                        do {
                            if let sub = node.subWorkflowGraph {
                                let subRes = try await self.executeGraph(sub, input: nodeInput, isCancelled: isCancelled, nodeHandler: nodeHandler)
                                out = subRes.finalOutput
                                subArtifacts.append(contentsOf: subRes.artifactRefs)
                            } else if let loop = node.boundedLoop {
                                var current = nodeInput
                                for i in 1...loop.maxIterations {
                                    iterations = i
                                    current = try await nodeHandler(node, "\(current)\n[iteration \(i)/\(loop.maxIterations)]")
                                }
                                out = current
                            } else {
                                out = try await nodeHandler(node, nodeInput)
                            }
                            if hasFailureFallback && (out.contains("[FALLBACK_TRIGGERED]") || out.contains("NEEDS_CORRECTION")) {
                                didFail = true
                            }
                        } catch {
                            if hasFailureFallback {
                                out = "Failed: \(error.localizedDescription)"
                                didFail = true
                            } else {
                                throw error
                            }
                        }
                        let elapsed = Date().timeIntervalSince(started)
                        return (node, out, elapsed, iterations, subArtifacts, didFail)
                    }
                }
                var collected: [(WorkflowNodeSpec, String, Double, Int, [String], Bool)] = []
                for try await item in group { collected.append(item) }
                return collected
            }

            for (node, out, elapsed, iters, arts, didFail) in batchResults {
                outputs[node.id] = out
                artifacts.append(contentsOf: arts)
                if didFail {
                    failedNodeIDs.insert(node.id)
                    for edge in graph.edges where edge.sourceNodeID == node.id && edge.isFailurePath {
                        activatedFailureNodes.insert(edge.targetNodeID)
                    }
                }
                traces.append(PatternNodeTrace(
                    nodeID: node.id,
                    kind: node.kind,
                    status: didFail ? "failed" : "completed",
                    output: out,
                    durationSeconds: elapsed,
                    iterationCount: iters
                ))
                remaining.remove(node.id)
            }
        }

        let terminalNodes = graph.nodes.filter { n in !graph.edges.contains(where: { $0.sourceNodeID == n.id && !$0.isFailurePath }) }
        let finalOut = terminalNodes.compactMap { outputs[$0.id] }.joined(separator: "\n\n")
        return PatternExecutionResult(
            workflowID: graph.id,
            pattern: graph.pattern,
            succeeded: true,
            nodeTraces: traces,
            finalOutput: finalOut.isEmpty ? (traces.last?.output ?? "") : finalOut,
            artifactRefs: artifacts
        )
    }

    public static func defaultGraph(for pattern: OrchestrationPatternKind) -> ComposableWorkflowGraph {
        switch pattern {
        case .sequential:
            return ComposableWorkflowGraph(
                id: "pattern.sequential", pattern: .sequential, title: "Sequential Pipeline",
                nodes: [
                    WorkflowNodeSpec(id: "step-1", title: "Step 1", kind: .executionAgent),
                    WorkflowNodeSpec(id: "step-2", title: "Step 2", kind: .executionAgent),
                    WorkflowNodeSpec(id: "verify", title: "Verify", kind: .evaluator),
                ],
                edges: [
                    WorkflowEdgeSpec(sourceNodeID: "step-1", targetNodeID: "step-2"),
                    WorkflowEdgeSpec(sourceNodeID: "step-2", targetNodeID: "verify"),
                ]
            )
        case .fanOutFanIn:
            return ComposableWorkflowGraph(
                id: "pattern.fan_out_fan_in", pattern: .fanOutFanIn, title: "Fan-out / Fan-in",
                nodes: [
                    WorkflowNodeSpec(id: "dispatch", title: "Router", kind: .router),
                    WorkflowNodeSpec(id: "worker-a", title: "Worker A", kind: .executionAgent),
                    WorkflowNodeSpec(id: "worker-b", title: "Worker B", kind: .executionAgent),
                    WorkflowNodeSpec(id: "worker-c", title: "Worker C", kind: .executionAgent),
                    WorkflowNodeSpec(id: "consolidate", title: "Consolidate", kind: .artifactGenerator),
                ],
                edges: [
                    WorkflowEdgeSpec(sourceNodeID: "dispatch", targetNodeID: "worker-a"),
                    WorkflowEdgeSpec(sourceNodeID: "dispatch", targetNodeID: "worker-b"),
                    WorkflowEdgeSpec(sourceNodeID: "dispatch", targetNodeID: "worker-c"),
                    WorkflowEdgeSpec(sourceNodeID: "worker-a", targetNodeID: "consolidate"),
                    WorkflowEdgeSpec(sourceNodeID: "worker-b", targetNodeID: "consolidate"),
                    WorkflowEdgeSpec(sourceNodeID: "worker-c", targetNodeID: "consolidate"),
                ]
            )
        case .plannerExecutorReviewer:
            return ComposableWorkflowGraph(
                id: "pattern.planner_executor_reviewer", pattern: .plannerExecutorReviewer, title: "Planner → Executor → Reviewer",
                nodes: [
                    WorkflowNodeSpec(id: "planner", title: "Planner", kind: .planningAgent, requiredCapabilities: [.reasoning]),
                    WorkflowNodeSpec(id: "executor", title: "Executor", kind: .executionAgent, requiredCapabilities: [.coding]),
                    WorkflowNodeSpec(id: "reviewer", title: "Independent Reviewer", kind: .evaluator, requiredCapabilities: [.reasoning]),
                ],
                edges: [
                    WorkflowEdgeSpec(sourceNodeID: "planner", targetNodeID: "executor"),
                    WorkflowEdgeSpec(sourceNodeID: "executor", targetNodeID: "reviewer"),
                ]
            )
        case .evaluatorOptimizer:
            return ComposableWorkflowGraph(
                id: "pattern.evaluator_optimizer", pattern: .evaluatorOptimizer, title: "Evaluator / Optimizer",
                nodes: [
                    WorkflowNodeSpec(id: "baseline", title: "Baseline Measure", kind: .deterministicTool),
                    WorkflowNodeSpec(id: "opt-loop", title: "Bounded Improvement Loop", kind: .improvementLoop, boundedLoop: BoundedLoopConstruct(maxIterations: 5, convergenceThreshold: 0.01)),
                    WorkflowNodeSpec(id: "gate", title: "Regression Gate", kind: .evaluator),
                ],
                edges: [
                    WorkflowEdgeSpec(sourceNodeID: "baseline", targetNodeID: "opt-loop"),
                    WorkflowEdgeSpec(sourceNodeID: "opt-loop", targetNodeID: "gate"),
                ]
            )
        case .modelCompetition:
            return ComposableWorkflowGraph(
                id: "pattern.model_competition", pattern: .modelCompetition, title: "Model Competition",
                nodes: [
                    WorkflowNodeSpec(id: "cand-a", title: "Candidate A", kind: .localModel),
                    WorkflowNodeSpec(id: "cand-b", title: "Candidate B", kind: .localModel),
                    WorkflowNodeSpec(id: "cand-c", title: "Candidate C", kind: .cloudProvider),
                    WorkflowNodeSpec(id: "judge", title: "Independent Selector", kind: .evaluator),
                ],
                edges: [
                    WorkflowEdgeSpec(sourceNodeID: "cand-a", targetNodeID: "judge"),
                    WorkflowEdgeSpec(sourceNodeID: "cand-b", targetNodeID: "judge"),
                    WorkflowEdgeSpec(sourceNodeID: "cand-c", targetNodeID: "judge"),
                ]
            )
        case .hierarchicalAgents:
            return ComposableWorkflowGraph(
                id: "pattern.hierarchical_agents", pattern: .hierarchicalAgents, title: "Hierarchical Agents",
                nodes: [
                    WorkflowNodeSpec(id: "supervisor", title: "Supervisor", kind: .supervisor),
                    WorkflowNodeSpec(id: "mgr-1", title: "Domain Manager 1", kind: .workerPool),
                    WorkflowNodeSpec(id: "mgr-2", title: "Domain Manager 2", kind: .workerPool),
                    WorkflowNodeSpec(id: "integrate", title: "Integration Gate", kind: .evaluator),
                ],
                edges: [
                    WorkflowEdgeSpec(sourceNodeID: "supervisor", targetNodeID: "mgr-1"),
                    WorkflowEdgeSpec(sourceNodeID: "supervisor", targetNodeID: "mgr-2"),
                    WorkflowEdgeSpec(sourceNodeID: "mgr-1", targetNodeID: "integrate"),
                    WorkflowEdgeSpec(sourceNodeID: "mgr-2", targetNodeID: "integrate"),
                ]
            )
        case .peerReview:
            return ComposableWorkflowGraph(
                id: "pattern.peer_review", pattern: .peerReview, title: "Independent Peer Review",
                nodes: [
                    WorkflowNodeSpec(id: "artifact", title: "Target Artifact", kind: .knowledgeSource),
                    WorkflowNodeSpec(id: "rev-1", title: "Reviewer 1", kind: .evaluator),
                    WorkflowNodeSpec(id: "rev-2", title: "Reviewer 2", kind: .evaluator),
                    WorkflowNodeSpec(id: "adjudicate", title: "Adjudicator", kind: .supervisor),
                ],
                edges: [
                    WorkflowEdgeSpec(sourceNodeID: "artifact", targetNodeID: "rev-1"),
                    WorkflowEdgeSpec(sourceNodeID: "artifact", targetNodeID: "rev-2"),
                    WorkflowEdgeSpec(sourceNodeID: "rev-1", targetNodeID: "adjudicate"),
                    WorkflowEdgeSpec(sourceNodeID: "rev-2", targetNodeID: "adjudicate"),
                ]
            )
        case .adaptiveRouting:
            return ComposableWorkflowGraph(
                id: "pattern.adaptive_routing", pattern: .adaptiveRouting, title: "Adaptive Routing",
                nodes: [
                    WorkflowNodeSpec(id: "router", title: "Constrained Router", kind: .router),
                    WorkflowNodeSpec(id: "exec", title: "Selected Worker", kind: .executionAgent),
                    WorkflowNodeSpec(id: "telemetry", title: "Record Observation", kind: .deterministicTool),
                ],
                edges: [
                    WorkflowEdgeSpec(sourceNodeID: "router", targetNodeID: "exec"),
                    WorkflowEdgeSpec(sourceNodeID: "exec", targetNodeID: "telemetry"),
                ]
            )
        case .dependencyDAG:
            return ComposableWorkflowGraph(
                id: "pattern.dependency_dag", pattern: .dependencyDAG, title: "Dependency DAG",
                nodes: [
                    WorkflowNodeSpec(id: "schema", title: "Schema & Contracts", kind: .executionAgent),
                    WorkflowNodeSpec(id: "core", title: "Core Engine", kind: .executionAgent),
                    WorkflowNodeSpec(id: "ui", title: "UI Wiring", kind: .executionAgent),
                    WorkflowNodeSpec(id: "tests", title: "Integration Tests", kind: .deterministicTool),
                ],
                edges: [
                    WorkflowEdgeSpec(sourceNodeID: "schema", targetNodeID: "core"),
                    WorkflowEdgeSpec(sourceNodeID: "schema", targetNodeID: "ui"),
                    WorkflowEdgeSpec(sourceNodeID: "core", targetNodeID: "tests"),
                    WorkflowEdgeSpec(sourceNodeID: "ui", targetNodeID: "tests"),
                ]
            )
        case .metaOptimization:
            let competitionSub = defaultGraph(for: .modelCompetition)
            return ComposableWorkflowGraph(
                id: "pattern.meta_optimization", pattern: .metaOptimization, title: "Meta-Optimization",
                nodes: [
                    WorkflowNodeSpec(id: "plan", title: "Meta-Planner", kind: .planningAgent),
                    WorkflowNodeSpec(id: "exec-1", title: "Parallel Stream 1 (Competition)", kind: .subWorkflow, subWorkflowGraph: competitionSub),
                    WorkflowNodeSpec(id: "exec-2", title: "Parallel Stream 2 (Competition)", kind: .subWorkflow, subWorkflowGraph: competitionSub),
                    WorkflowNodeSpec(id: "review", title: "Independent Peer Review", kind: .evaluator),
                    WorkflowNodeSpec(id: "git-reconcile", title: "Git Reconciliation", kind: .gitOperation),
                    WorkflowNodeSpec(id: "learn", title: "Update Learning Registry", kind: .deterministicTool),
                ],
                edges: [
                    WorkflowEdgeSpec(sourceNodeID: "plan", targetNodeID: "exec-1"),
                    WorkflowEdgeSpec(sourceNodeID: "plan", targetNodeID: "exec-2"),
                    WorkflowEdgeSpec(sourceNodeID: "exec-1", targetNodeID: "review"),
                    WorkflowEdgeSpec(sourceNodeID: "exec-2", targetNodeID: "review"),
                    WorkflowEdgeSpec(sourceNodeID: "review", targetNodeID: "git-reconcile"),
                    WorkflowEdgeSpec(sourceNodeID: "git-reconcile", targetNodeID: "learn"),
                ]
            )
        }
    }
}

// MARK: - Section 6: Automatic Orchestration Pattern Selection

public enum PatternSelectionMode: Codable, Sendable, Equatable {
    case manual(OrchestrationPatternKind)
    case automatic
    case hybrid(preferred: OrchestrationPatternKind)
    case locked(OrchestrationPatternKind)
}

public struct WorkloadCharacteristics: Codable, Sendable, Equatable {
    public var taskComplexity: Double
    public var hasBuildDependencies: Bool
    public var independentTaskCount: Int
    public var domain: String
    public var isExistingArtifactImprovement: Bool
    public var isAmbiguousHighValue: Bool
    public var isMultiDomainProject: Bool
    public var isSafetyCritical: Bool
    public var isMixedComplexity: Bool
    public var isContinuousSelfImprovement: Bool
    public var requiresVerificationIndependence: Bool
    public var availableMemoryMB: Int
    public var timeBudgetMinutes: Int

    public init(
        taskComplexity: Double = 0.5,
        hasBuildDependencies: Bool = false,
        independentTaskCount: Int = 1,
        domain: String = "general",
        isExistingArtifactImprovement: Bool = false,
        isAmbiguousHighValue: Bool = false,
        isMultiDomainProject: Bool = false,
        isSafetyCritical: Bool = false,
        isMixedComplexity: Bool = false,
        isContinuousSelfImprovement: Bool = false,
        requiresVerificationIndependence: Bool = false,
        availableMemoryMB: Int = 32768,
        timeBudgetMinutes: Int = 60
    ) {
        self.taskComplexity = taskComplexity
        self.hasBuildDependencies = hasBuildDependencies
        self.independentTaskCount = independentTaskCount
        self.domain = domain
        self.isExistingArtifactImprovement = isExistingArtifactImprovement
        self.isAmbiguousHighValue = isAmbiguousHighValue
        self.isMultiDomainProject = isMultiDomainProject
        self.isSafetyCritical = isSafetyCritical
        self.isMixedComplexity = isMixedComplexity
        self.isContinuousSelfImprovement = isContinuousSelfImprovement
        self.requiresVerificationIndependence = requiresVerificationIndependence
        self.availableMemoryMB = availableMemoryMB
        self.timeBudgetMinutes = timeBudgetMinutes
    }
}

public struct PatternRoutingDecision: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var selectedPattern: OrchestrationPatternKind
    public var selectionMode: PatternSelectionMode
    public var rationale: String
    public var rejectedAlternatives: [String: String]
    public var workload: WorkloadCharacteristics
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        selectedPattern: OrchestrationPatternKind,
        selectionMode: PatternSelectionMode,
        rationale: String,
        rejectedAlternatives: [String: String],
        workload: WorkloadCharacteristics,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.selectedPattern = selectedPattern
        self.selectionMode = selectionMode
        self.rationale = rationale
        self.rejectedAlternatives = rejectedAlternatives
        self.workload = workload
        self.timestamp = timestamp
    }
}

public actor MetaPatternSelector {
    private var history: [PatternRoutingDecision] = []

    public init() {}

    public func selectPattern(
        mode: PatternSelectionMode,
        workload: WorkloadCharacteristics
    ) -> PatternRoutingDecision {
        let selected: OrchestrationPatternKind
        let rationale: String
        var rejected: [String: String] = [:]

        switch mode {
        case .locked(let p):
            selected = p
            rationale = "Pattern locked to '\(p.displayName)' by operator/policy."
        case .manual(let p):
            selected = p
            rationale = "Pattern manually selected as '\(p.displayName)'."
        case .hybrid(let preferred):
            let recommended = heuristicPick(workload: workload)
            if workload.isSafetyCritical && preferred != .peerReview {
                selected = .peerReview
                rationale = "Hybrid override: safety-critical workload requires Independent Peer Review instead of \(preferred.displayName)."
                rejected[preferred.rawValue] = "Overridden by safety-critical verification independence requirement."
            } else {
                selected = preferred
                rationale = "Hybrid mode honored preferred '\(preferred.displayName)' (automatic heuristic suggested '\(recommended.0.displayName)')."
            }
        case .automatic:
            let pick = heuristicPick(workload: workload)
            selected = pick.0
            rationale = pick.1
        }

        for candidate in OrchestrationPatternKind.allCases where candidate != selected && rejected[candidate.rawValue] == nil {
            rejected[candidate.rawValue] = rejectionReason(candidate: candidate, selected: selected)
        }

        let decision = PatternRoutingDecision(
            selectedPattern: selected,
            selectionMode: mode,
            rationale: rationale,
            rejectedAlternatives: rejected,
            workload: workload
        )
        history.append(decision)
        return decision
    }

    public func substitutePattern(
        currentMode: PatternSelectionMode,
        newPattern: OrchestrationPatternKind,
        allowPatternChanges: Bool,
        workload: WorkloadCharacteristics
    ) throws(FleetError) -> PatternRoutingDecision {
        if case .locked(let locked) = currentMode {
            throw FleetError("Pattern substitution rejected: workflow is locked to '\(locked.displayName)'.")
        }
        guard allowPatternChanges else {
            throw FleetError("Pattern substitution rejected by mission configuration (allow_pattern_changes = false).")
        }
        let decision = PatternRoutingDecision(
            selectedPattern: newPattern,
            selectionMode: currentMode,
            rationale: "Runtime pattern substitution to '\(newPattern.displayName)' within authorization boundaries.",
            rejectedAlternatives: [:],
            workload: workload
        )
        history.append(decision)
        return decision
    }

    public func decisionHistory() -> [PatternRoutingDecision] { history }

    private func heuristicPick(workload w: WorkloadCharacteristics) -> (OrchestrationPatternKind, String) {
        if w.isContinuousSelfImprovement {
            return (.metaOptimization, "Continuous self-improvement workload selected Meta-Optimization.")
        }
        if w.isSafetyCritical || w.requiresVerificationIndependence {
            return (.peerReview, "Safety-critical or independent-verification workload selected Independent Peer Review.")
        }
        if w.isMultiDomainProject {
            return (.hierarchicalAgents, "Large multi-domain project selected Hierarchical Agents.")
        }
        if w.isExistingArtifactImprovement {
            return (.evaluatorOptimizer, "Existing artifact improvement workload selected Evaluator / Optimizer.")
        }
        if w.isAmbiguousHighValue {
            return (.modelCompetition, "Ambiguous high-value problem selected Model Competition.")
        }
        if w.hasBuildDependencies {
            return (.dependencyDAG, "Complex build dependencies selected Dependency DAG.")
        }
        if w.independentTaskCount >= 4 {
            return (.fanOutFanIn, "Large independent task inventory (\(w.independentTaskCount) tasks) selected Fan-out / Fan-in.")
        }
        if w.isMixedComplexity {
            return (.adaptiveRouting, "Mixed-complexity workload selected Adaptive Routing.")
        }
        if w.taskComplexity >= 0.6 {
            return (.plannerExecutorReviewer, "Architectural implementation workload selected Planner / Executor / Reviewer.")
        }
        return (.sequential, "Simple deterministic workload selected Sequential.")
    }

    private func rejectionReason(candidate: OrchestrationPatternKind, selected: OrchestrationPatternKind) -> String {
        switch candidate {
        case .sequential: return "Lower parallelism/verification than \(selected.displayName) for this workload."
        case .modelCompetition: return "Higher compute cost than \(selected.displayName) without ambiguity justification."
        case .metaOptimization: return "Reserved for continuous multi-workflow self-improvement."
        default: return "Heuristic utility ranked below \(selected.displayName) for current workload characteristics."
        }
    }
}
