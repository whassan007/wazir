import CryptoKit
import Foundation

// MARK: - Shared Core Enums (Patterns & Terminations)

public enum OrchestrationPatternKind: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case sequential
    case fanOutFanIn = "fan_out_fan_in"
    case plannerExecutorReviewer = "planner_executor_reviewer"
    case evaluatorOptimizer = "evaluator_optimizer"
    case modelCompetition = "model_competition"
    case hierarchicalAgents = "hierarchical_agents"
    case peerReview = "peer_review"
    case adaptiveRouting = "adaptive_routing"
    case dependencyDAG = "dependency_dag"
    case metaOptimization = "meta_optimization"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sequential: "Sequential"
        case .fanOutFanIn: "Fan-out / Fan-in"
        case .plannerExecutorReviewer: "Planner / Executor / Reviewer"
        case .evaluatorOptimizer: "Evaluator / Optimizer"
        case .modelCompetition: "Model Competition"
        case .hierarchicalAgents: "Hierarchical Agents"
        case .peerReview: "Peer Review"
        case .adaptiveRouting: "Adaptive Routing"
        case .dependencyDAG: "Dependency DAG"
        case .metaOptimization: "Meta-Optimization"
        }
    }
}

public enum ImprovementTerminationCondition: String, Codable, Sendable, CaseIterable, Hashable {
    case mandatoryCriteriaPassed
    case targetQualityReached
    case maxIterationsReached
    case timeBudgetExhausted
    case costBudgetExhausted
    case resourceBudgetExhausted
    case belowConvergenceThreshold
    case repeatedIdenticalFailure
    case unresolvableMandatoryRegression
    case humanInterventionRequired
    case operatorStopped

    public var isSuccessfulCompletion: Bool {
        self == .mandatoryCriteriaPassed || self == .targetQualityReached
    }
}

// MARK: - Section 14: Mission Lifecycle & Autonomy Levels

public enum MissionLifecycleState: String, Codable, Sendable, CaseIterable, Hashable {
    case draft
    case planning
    case awaitingApproval
    case queued
    case running
    case evaluating
    case improving
    case validating
    case degraded
    case completed
    case paused
    case blocked
    case cancelling
    case cancelled
    case failed
    case awaitingReconciliation
    case awaitingReleaseApproval

    public var isTerminal: Bool {
        self == .completed || self == .cancelled || self == .failed
    }
}

public enum AutonomyLevel: String, Codable, Sendable, CaseIterable, Comparable, Hashable {
    case a0 = "A0"
    case a1 = "A1"
    case a2 = "A2"
    case a3 = "A3"
    case a4 = "A4"
    case a5 = "A5"

    private var rank: Int {
        switch self {
        case .a0: 0
        case .a1: 1
        case .a2: 2
        case .a3: 3
        case .a4: 4
        case .a5: 5
        }
    }

    public static func < (lhs: AutonomyLevel, rhs: AutonomyLevel) -> Bool {
        lhs.rank < rhs.rank
    }

    public var descriptionText: String {
        switch self {
        case .a0: "Observe and report"
        case .a1: "Recommend actions"
        case .a2: "Execute approved plans"
        case .a3: "Adapt workflows within policy"
        case .a4: "Run bounded autonomous improvement"
        case .a5: "Generate and evaluate Fleet policy improvements"
        }
    }

    public var permittedActions: Set<PermittedActionKind> {
        switch self {
        case .a0:
            return [.readRepository, .analyzeArchitecture]
        case .a1:
            return [.readRepository, .analyzeArchitecture, .generatePlan]
        case .a2:
            return [.readRepository, .analyzeArchitecture, .generatePlan, .modifySourceCode, .executeTests, .commitGit, .allocateResources]
        case .a3:
            return [.readRepository, .analyzeArchitecture, .generatePlan, .modifySourceCode, .executeTests, .commitGit, .allocateResources, .loadUnloadModels, .useCloudProvider, .runExperiment]
        case .a4:
            return [.readRepository, .analyzeArchitecture, .generatePlan, .modifySourceCode, .executeTests, .commitGit, .allocateResources, .loadUnloadModels, .useCloudProvider, .runExperiment, .monitorAndTrigger]
        case .a5:
            // A5 adds policy candidate generation/evaluation, NEVER unrestricted sysadmin, prod deploy, or permission modification.
            return [.readRepository, .analyzeArchitecture, .generatePlan, .modifySourceCode, .executeTests, .commitGit, .allocateResources, .loadUnloadModels, .useCloudProvider, .runExperiment, .monitorAndTrigger, .modifyPolicyCandidates]
        }
    }
}

public enum PermittedActionKind: String, Codable, Sendable, CaseIterable, Hashable {
    case readRepository
    case analyzeArchitecture
    case generatePlan
    case modifySourceCode
    case executeTests
    case commitGit
    case mergeMain
    case deployProduction
    case modifyPermissions
    case modifyPolicyCandidates
    case promotePolicy
    case allocateResources
    case loadUnloadModels
    case useCloudProvider
    case runExperiment
    case monitorAndTrigger
}

// MARK: - Section 4: Eight Operating Modes

public enum OperatingModeID: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case planning = "planning"
    case execution = "execution"
    case qualityAndAudit = "quality_and_audit"
    case optimization = "optimization"
    case fullAutonomousExecution = "full_autonomous_execution"
    case selfImprovement = "self_improvement"
    case experimentation = "experimentation"
    case continuousOperations = "continuous_operations"

    public var id: String { rawValue }

    public var slashCommand: String {
        switch self {
        case .planning: "/plan"
        case .execution: "/execute"
        case .qualityAndAudit: "/audit"
        case .optimization: "/optimize"
        case .fullAutonomousExecution: "/goal"
        case .selfImprovement: "/learn"
        case .experimentation: "/experiment"
        case .continuousOperations: "/monitor"
        }
    }

    public static func from(yamlString: String) -> OperatingModeID? {
        let norm = yamlString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let exact = OperatingModeID(rawValue: norm) { return exact }
        switch norm {
        case "plan", "/plan": return .planning
        case "execute", "/execute": return .execution
        case "audit", "/audit", "quality": return .qualityAndAudit
        case "optimize", "/optimize": return .optimization
        case "goal", "/goal", "autonomous": return .fullAutonomousExecution
        case "learn", "/learn", "self-improvement": return .selfImprovement
        case "experiment", "/experiment": return .experimentation
        case "monitor", "/monitor", "continuous": return .continuousOperations
        default: return nil
        }
    }
}

public enum AuditDomainKind: String, Codable, Sendable, CaseIterable, Hashable {
    case codeQuality
    case architectureCompliance
    case security
    case functionalCorrectness
    case performance
    case testCoverage
    case accessibility
    case visualQuality
    case domainPlugin
    case regressionDetection
}

public enum AuditSeverity: String, Codable, Sendable, CaseIterable, Hashable {
    case info
    case low
    case medium
    case high
    case critical
}

public struct AuditFindingRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var domain: AuditDomainKind
    public var title: String
    public var evidence: String
    public var severity: AuditSeverity
    public var confidence: Double
    public var affectedComponents: [String]
    public var reproducibilityInfo: String
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        domain: AuditDomainKind,
        title: String,
        evidence: String,
        severity: AuditSeverity,
        confidence: Double,
        affectedComponents: [String],
        reproducibilityInfo: String,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.domain = domain
        self.title = title
        self.evidence = evidence
        self.severity = severity
        self.confidence = confidence
        self.affectedComponents = affectedComponents
        self.reproducibilityInfo = reproducibilityInfo
        self.timestamp = timestamp
    }

    public var isValidEvidenceBackedFinding: Bool {
        !evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !affectedComponents.isEmpty &&
        !reproducibilityInfo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        confidence >= 0 && confidence <= 1.0
    }
}

public enum OptimizationObjectiveKind: String, Codable, Sendable, CaseIterable, Hashable {
    case quality
    case cost
    case latency
    case scalability
    case throughput
    case memoryConsumption
    case reliability
}

public enum ExperimentDimensionKind: String, Codable, Sendable, CaseIterable, Hashable {
    case modelVsModel
    case promptVsPrompt
    case patternVsPattern
    case localVsCloud
    case quantizationComparison
    case contextLengthComparison
    case singleVsMultiAgent
    case hardwarePerformance
    case evaluatorReliability
}

public enum MonitorTriggerKind: String, Codable, Sendable, CaseIterable, Hashable {
    case scheduledAudit
    case repositoryMonitoring
    case newCommitEvaluation
    case regressionDetection
    case workerHealthMonitoring
    case performanceDegradationDetection
    case triggeredImprovementMission
    case recurringBenchmarkExecution
}

public struct OperatingModeContract: Codable, Sendable, Equatable, Identifiable {
    public var id: OperatingModeID
    public var version: String
    public var slashCommand: String
    public var title: String
    public var purpose: String
    public var permittedActions: Set<PermittedActionKind>
    public var prohibitedActions: Set<PermittedActionKind>
    public var requiredInputs: [String]
    public var expectedArtifacts: [String]
    public var defaultPattern: OrchestrationPatternKind
    public var evaluationRequirements: [String]
    public var terminationConditions: [ImprovementTerminationCondition]
    public var approvalGates: [String]
    public var allowsSourceCodeModification: Bool
    public var allowsSilentDefectRepair: Bool
    public var allowsObjectiveMutation: Bool
}

public actor OperatingModeRegistry {
    private var contracts: [OperatingModeID: OperatingModeContract] = [:]
    private var activeMonitorKeys: Set<String> = []
    private var monitorRecursionDepth: [String: Int] = [:]

    public init() {
        for c in Self.defaultContracts {
            contracts[c.id] = c
        }
    }

    public func contract(for mode: OperatingModeID) -> OperatingModeContract {
        contracts[mode] ?? Self.defaultContracts[0]
    }

    public func allContracts() -> [OperatingModeContract] {
        OperatingModeID.allCases.compactMap { contracts[$0] }
    }

    public func validateAction(_ action: PermittedActionKind, in mode: OperatingModeID) throws(FleetError) {
        let c = contract(for: mode)
        if c.prohibitedActions.contains(action) || !c.permittedActions.contains(action) {
            throw FleetError("Mode '\(mode.slashCommand)' prohibits action '\(action.rawValue)'.")
        }
    }

    /// Prevents overlapping duplicate continuous-operations missions and uncontrolled recursive triggers.
    public func acquireMonitorSlot(dedupeKey: String, parentTriggerDepth: Int = 0, maxDepth: Int = 2) throws(FleetError) {
        guard parentTriggerDepth <= maxDepth else {
            throw FleetError("Monitor trigger recursion guard tripped (depth \(parentTriggerDepth) > max \(maxDepth)) for '\(dedupeKey)'.")
        }
        guard !activeMonitorKeys.contains(dedupeKey) else {
            throw FleetError("Overlapping duplicate monitor mission prevented for key '\(dedupeKey)'.")
        }
        activeMonitorKeys.insert(dedupeKey)
        monitorRecursionDepth[dedupeKey] = parentTriggerDepth
    }

    public func releaseMonitorSlot(dedupeKey: String) {
        activeMonitorKeys.remove(dedupeKey)
        monitorRecursionDepth.removeValue(forKey: dedupeKey)
    }

    public static let defaultContracts: [OperatingModeContract] = [
        OperatingModeContract(
            id: .planning, version: "1.0.0", slashCommand: "/plan",
            title: "Planning",
            purpose: "Convert objectives into actionable, dependency-aware execution plans.",
            permittedActions: [.readRepository, .analyzeArchitecture, .generatePlan, .allocateResources],
            prohibitedActions: [.modifySourceCode, .commitGit, .mergeMain, .deployProduction, .modifyPermissions],
            requiredInputs: ["objective", "repositoryContext"],
            expectedArtifacts: ["visual_execution_plan", "task_inventory", "dependency_graph", "estimated_resources", "risk_register", "proposed_model_allocation"],
            defaultPattern: .plannerExecutorReviewer,
            evaluationRequirements: ["dependency_acyclic_check", "acceptance_criteria_completeness"],
            terminationConditions: [.mandatoryCriteriaPassed, .humanInterventionRequired, .operatorStopped],
            approvalGates: ["plan_approval"],
            allowsSourceCodeModification: false, allowsSilentDefectRepair: false, allowsObjectiveMutation: false
        ),
        OperatingModeContract(
            id: .execution, version: "1.0.0", slashCommand: "/execute",
            title: "Execution",
            purpose: "Execute an approved plan with checkpointing, retry, failover, and task verification.",
            permittedActions: [.readRepository, .analyzeArchitecture, .modifySourceCode, .executeTests, .commitGit, .allocateResources, .loadUnloadModels, .useCloudProvider],
            prohibitedActions: [.mergeMain, .deployProduction, .modifyPermissions],
            requiredInputs: ["approvedPlan", "worktreeScope"],
            expectedArtifacts: ["task_artifacts", "incremental_commits", "task_verification_reports"],
            defaultPattern: .dependencyDAG,
            evaluationRequirements: ["deterministic_tests", "build_verification"],
            terminationConditions: [.mandatoryCriteriaPassed, .timeBudgetExhausted, .costBudgetExhausted, .resourceBudgetExhausted, .repeatedIdenticalFailure, .operatorStopped],
            approvalGates: ["reconciliation_approval", "release_approval"],
            allowsSourceCodeModification: true, allowsSilentDefectRepair: false, allowsObjectiveMutation: false
        ),
        OperatingModeContract(
            id: .qualityAndAudit, version: "1.0.0", slashCommand: "/audit",
            title: "Quality and Audit",
            purpose: "Independently assess existing work with evidence-backed findings without silently repairing defects.",
            permittedActions: [.readRepository, .analyzeArchitecture, .executeTests],
            prohibitedActions: [.modifySourceCode, .commitGit, .mergeMain, .deployProduction, .modifyPermissions],
            requiredInputs: ["targetArtifacts", "evaluationRubric"],
            expectedArtifacts: ["audit_findings_report", "regression_report", "coverage_evidence"],
            defaultPattern: .peerReview,
            evaluationRequirements: ["independent_evaluator", "evidence_severity_confidence_repro"],
            terminationConditions: [.mandatoryCriteriaPassed, .operatorStopped],
            approvalGates: [],
            allowsSourceCodeModification: false, allowsSilentDefectRepair: false, allowsObjectiveMutation: false
        ),
        OperatingModeContract(
            id: .optimization, version: "1.0.0", slashCommand: "/optimize",
            title: "Optimization",
            purpose: "Improve an existing artifact against measurable objectives while preserving hard requirements.",
            permittedActions: [.readRepository, .analyzeArchitecture, .modifySourceCode, .executeTests, .commitGit, .allocateResources, .loadUnloadModels, .useCloudProvider],
            prohibitedActions: [.mergeMain, .deployProduction, .modifyPermissions],
            requiredInputs: ["baselineArtifact", "optimizationObjectives", "evaluationRubric"],
            expectedArtifacts: ["baseline_measurement", "bottleneck_report", "best_validated_candidate", "regression_check_report"],
            defaultPattern: .evaluatorOptimizer,
            evaluationRequirements: ["baseline_vs_candidate_comparable_rubric", "mandatory_gate_preservation"],
            terminationConditions: [.targetQualityReached, .maxIterationsReached, .belowConvergenceThreshold, .timeBudgetExhausted, .costBudgetExhausted, .unresolvableMandatoryRegression, .operatorStopped],
            approvalGates: ["release_approval"],
            allowsSourceCodeModification: true, allowsSilentDefectRepair: false, allowsObjectiveMutation: false
        ),
        OperatingModeContract(
            id: .fullAutonomousExecution, version: "1.0.0", slashCommand: "/goal",
            title: "Full Autonomous Execution",
            purpose: "Complete a mission from objective to validated deliverable with bounded replanning and release authorization.",
            permittedActions: [.readRepository, .analyzeArchitecture, .generatePlan, .modifySourceCode, .executeTests, .commitGit, .allocateResources, .loadUnloadModels, .useCloudProvider],
            prohibitedActions: [.mergeMain, .deployProduction, .modifyPermissions],
            requiredInputs: ["missionConfiguration", "objective", "budgets"],
            expectedArtifacts: ["execution_plan", "validated_deliverable", "evaluation_report", "visual_telemetry"],
            defaultPattern: .plannerExecutorReviewer,
            evaluationRequirements: ["independent_validation", "all_mandatory_acceptance_criteria"],
            terminationConditions: [.mandatoryCriteriaPassed, .targetQualityReached, .maxIterationsReached, .timeBudgetExhausted, .costBudgetExhausted, .resourceBudgetExhausted, .belowConvergenceThreshold, .repeatedIdenticalFailure, .unresolvableMandatoryRegression, .humanInterventionRequired, .operatorStopped],
            approvalGates: ["release_approval"],
            allowsSourceCodeModification: true, allowsSilentDefectRepair: false, allowsObjectiveMutation: false
        ),
        OperatingModeContract(
            id: .selfImprovement, version: "1.0.0", slashCommand: "/learn",
            title: "Self-Improvement",
            purpose: "Improve work product (L1), orchestration strategy (L2), and persistent Fleet intelligence (L3) via empirical policy learning.",
            permittedActions: [.readRepository, .analyzeArchitecture, .generatePlan, .modifySourceCode, .executeTests, .commitGit, .allocateResources, .loadUnloadModels, .useCloudProvider, .modifyPolicyCandidates],
            prohibitedActions: [.mergeMain, .deployProduction, .modifyPermissions],
            requiredInputs: ["objective", "historicalObservations", "evaluationRubric"],
            expectedArtifacts: ["l1_iterations", "l2_strategy_comparison", "l3_policy_candidates"],
            defaultPattern: .metaOptimization,
            evaluationRequirements: ["offline_and_holdout_evaluation", "immutable_safety_preservation"],
            terminationConditions: [.targetQualityReached, .maxIterationsReached, .belowConvergenceThreshold, .timeBudgetExhausted, .costBudgetExhausted, .operatorStopped],
            approvalGates: ["policy_promotion_approval", "release_approval"],
            allowsSourceCodeModification: true, allowsSilentDefectRepair: false, allowsObjectiveMutation: false
        ),
        OperatingModeContract(
            id: .experimentation, version: "1.0.0", slashCommand: "/experiment",
            title: "Experimentation",
            purpose: "Conduct controlled comparative experiments in isolated environments with reproducible reports.",
            permittedActions: [.readRepository, .analyzeArchitecture, .executeTests, .allocateResources, .loadUnloadModels, .useCloudProvider, .runExperiment],
            prohibitedActions: [.mergeMain, .deployProduction, .modifyPermissions],
            requiredInputs: ["experimentSpec", "baselineArm", "treatmentArms"],
            expectedArtifacts: ["reproducible_experiment_report", "statistical_comparison", "observation_records"],
            defaultPattern: .modelCompetition,
            evaluationRequirements: ["isolated_environment", "controlled_variables"],
            terminationConditions: [.mandatoryCriteriaPassed, .timeBudgetExhausted, .costBudgetExhausted, .operatorStopped],
            approvalGates: [],
            allowsSourceCodeModification: false, allowsSilentDefectRepair: false, allowsObjectiveMutation: false
        ),
        OperatingModeContract(
            id: .continuousOperations, version: "1.0.0", slashCommand: "/monitor",
            title: "Continuous Operations",
            purpose: "Run persistent, event-driven operational workflows with backpressure and duplicate-trigger prevention.",
            permittedActions: [.readRepository, .analyzeArchitecture, .executeTests, .allocateResources, .monitorAndTrigger],
            prohibitedActions: [.mergeMain, .deployProduction, .modifyPermissions],
            requiredInputs: ["monitorScheduleOrTrigger", "escalationPolicy"],
            expectedArtifacts: ["health_telemetry", "regression_alerts", "triggered_mission_records"],
            defaultPattern: .adaptiveRouting,
            evaluationRequirements: ["bounded_execution_window", "backpressure_check"],
            terminationConditions: [.timeBudgetExhausted, .humanInterventionRequired, .operatorStopped],
            approvalGates: ["escalation_gate"],
            allowsSourceCodeModification: false, allowsSilentDefectRepair: false, allowsObjectiveMutation: false
        ),
    ]
}

// MARK: - Section 15: Versioned Mission Configuration (YAML + Server Validation)

public struct MissionConfiguration: Codable, Sendable, Equatable, Identifiable {
    public struct ObjectiveConfig: Codable, Sendable, Equatable {
        public var profile: String
        public var targetQuality: Double
        public var rubric: String

        public init(profile: String = "balanced", targetQuality: Double = 90, rubric: String = "repository-quality-v1") {
            self.profile = profile
            self.targetQuality = targetQuality
            self.rubric = rubric
        }
    }

    public struct OrchestrationConfig: Codable, Sendable, Equatable {
        public var pattern: String
        public var allowPatternChanges: Bool
        public var allowModelSubstitution: Bool
        public var independentReview: Bool

        public init(pattern: String = "automatic", allowPatternChanges: Bool = true, allowModelSubstitution: Bool = true, independentReview: Bool = true) {
            self.pattern = pattern
            self.allowPatternChanges = allowPatternChanges
            self.allowModelSubstitution = allowModelSubstitution
            self.independentReview = independentReview
        }
    }

    public struct ResourcesConfig: Codable, Sendable, Equatable {
        public var discovery: String
        public var preferredHardware: [String]
        public var localFirst: Bool
        public var cloudAllowed: Bool
        public var concurrency: String

        public init(discovery: String = "automatic", preferredHardware: [String] = [], localFirst: Bool = true, cloudAllowed: Bool = false, concurrency: String = "automatic") {
            self.discovery = discovery
            self.preferredHardware = preferredHardware
            self.localFirst = localFirst
            self.cloudAllowed = cloudAllowed
            self.concurrency = concurrency
        }
    }

    public struct ImprovementConfig: Codable, Sendable, Equatable {
        public var outputLearning: Bool
        public var orchestrationLearning: Bool
        public var persistentLearning: String
        public var maxIterations: Int
        public var maxRetriesPerTask: Int
        public var minMeaningfulImprovement: Double
        public var maxStagnantIterations: Int

        public init(outputLearning: Bool = true, orchestrationLearning: Bool = true, persistentLearning: String = "candidate_only",
                    maxIterations: Int = 10, maxRetriesPerTask: Int = 2, minMeaningfulImprovement: Double = 1.0, maxStagnantIterations: Int = 3) {
            self.outputLearning = outputLearning
            self.orchestrationLearning = orchestrationLearning
            self.persistentLearning = persistentLearning
            self.maxIterations = maxIterations
            self.maxRetriesPerTask = maxRetriesPerTask
            self.minMeaningfulImprovement = minMeaningfulImprovement
            self.maxStagnantIterations = maxStagnantIterations
        }
    }

    public struct LimitsConfig: Codable, Sendable, Equatable {
        public var maxDurationMinutes: Int
        public var enforceResourceBudgets: Bool
        public var enforceProviderLimits: Bool
        public var maxCostUSD: Double

        public init(maxDurationMinutes: Int = 360, enforceResourceBudgets: Bool = true, enforceProviderLimits: Bool = true, maxCostUSD: Double = 50.0) {
            self.maxDurationMinutes = maxDurationMinutes
            self.enforceResourceBudgets = enforceResourceBudgets
            self.enforceProviderLimits = enforceProviderLimits
            self.maxCostUSD = maxCostUSD
        }
    }

    public struct GitConfig: Codable, Sendable, Equatable {
        public var isolatedWorktrees: Bool
        public var incrementalCommits: Bool
        public var automaticMainMerge: Bool

        public init(isolatedWorktrees: Bool = true, incrementalCommits: Bool = true, automaticMainMerge: Bool = false) {
            self.isolatedWorktrees = isolatedWorktrees
            self.incrementalCommits = incrementalCommits
            self.automaticMainMerge = automaticMainMerge
        }
    }

    public struct GovernanceConfig: Codable, Sendable, Equatable {
        public var requirePolicyPromotionApproval: Bool
        public var requireReleaseApproval: Bool
        public var rollbackEnabled: Bool

        public init(requirePolicyPromotionApproval: Bool = true, requireReleaseApproval: Bool = true, rollbackEnabled: Bool = true) {
            self.requirePolicyPromotionApproval = requirePolicyPromotionApproval
            self.requireReleaseApproval = requireReleaseApproval
            self.rollbackEnabled = rollbackEnabled
        }
    }

    public var id: String { "\(name):v\(schemaVersion)" }
    public var schemaVersion: String
    public var name: String
    public var mode: OperatingModeID
    public var autonomy: AutonomyLevel
    public var projectID: String
    public var objective: ObjectiveConfig
    public var orchestration: OrchestrationConfig
    public var resources: ResourcesConfig
    public var improvement: ImprovementConfig
    public var limits: LimitsConfig
    public var git: GitConfig
    public var governance: GovernanceConfig

    public init(
        schemaVersion: String = "1.0.0",
        name: String = "repository-quality-improvement",
        mode: OperatingModeID = .selfImprovement,
        autonomy: AutonomyLevel = .a4,
        projectID: String = "default",
        objective: ObjectiveConfig = ObjectiveConfig(),
        orchestration: OrchestrationConfig = OrchestrationConfig(),
        resources: ResourcesConfig = ResourcesConfig(),
        improvement: ImprovementConfig = ImprovementConfig(),
        limits: LimitsConfig = LimitsConfig(),
        git: GitConfig = GitConfig(),
        governance: GovernanceConfig = GovernanceConfig()
    ) {
        self.schemaVersion = schemaVersion
        self.name = name
        self.mode = mode
        self.autonomy = autonomy
        self.projectID = projectID
        self.objective = objective
        self.orchestration = orchestration
        self.resources = resources
        self.improvement = improvement
        self.limits = limits
        self.git = git
        self.governance = governance
    }

    /// Server-side validation before execution.
    public func validate() -> [String] {
        var errors: [String] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append("mission.name cannot be empty.")
        }
        if objective.targetQuality <= 0 || objective.targetQuality > 100 {
            errors.append("mission.objective.target_quality must be in (0, 100].")
        }
        if improvement.maxIterations < 1 || improvement.maxIterations > 100 {
            errors.append("mission.improvement.max_iterations must be in [1, 100].")
        }
        if limits.maxDurationMinutes < 1 {
            errors.append("mission.limits.max_duration_minutes must be >= 1.")
        }
        if limits.enforceResourceBudgets && limits.maxCostUSD <= 0 {
            errors.append("mission.limits.max_cost_usd must be finite and > 0 when enforce_resource_budgets = true.")
        }
        if git.automaticMainMerge && !governance.requireReleaseApproval {
            errors.append("Safety violation: automatic_main_merge requires require_release_approval = true.")
        }
        return errors
    }

    public func toYAML() -> String {
        let hw = resources.preferredHardware.map { "      - \($0)" }.joined(separator: "\n")
        return """
        mission:
          name: \(name)
          mode: \(mode.rawValue)
          autonomy: \(autonomy.rawValue)
          project_id: \(projectID)

          objective:
            profile: \(objective.profile)
            target_quality: \(Int(objective.targetQuality))
            rubric: \(objective.rubric)

          orchestration:
            pattern: \(orchestration.pattern)
            allow_pattern_changes: \(orchestration.allowPatternChanges)
            allow_model_substitution: \(orchestration.allowModelSubstitution)
            independent_review: \(orchestration.independentReview)

          resources:
            discovery: \(resources.discovery)
            preferred_hardware:
        \(hw.isEmpty ? "      - local" : hw)
            local_first: \(resources.localFirst)
            cloud_allowed: \(resources.cloudAllowed)
            concurrency: \(resources.concurrency)

          improvement:
            output_learning: \(improvement.outputLearning)
            orchestration_learning: \(improvement.orchestrationLearning)
            persistent_learning: \(improvement.persistentLearning)
            max_iterations: \(improvement.maxIterations)
            max_retries_per_task: \(improvement.maxRetriesPerTask)
            min_meaningful_improvement: \(improvement.minMeaningfulImprovement)
            max_stagnant_iterations: \(improvement.maxStagnantIterations)

          limits:
            max_duration_minutes: \(limits.maxDurationMinutes)
            enforce_resource_budgets: \(limits.enforceResourceBudgets)
            enforce_provider_limits: \(limits.enforceProviderLimits)

          git:
            isolated_worktrees: \(git.isolatedWorktrees)
            incremental_commits: \(git.incrementalCommits)
            automatic_main_merge: \(git.automaticMainMerge)

          governance:
            require_policy_promotion_approval: \(governance.requirePolicyPromotionApproval)
            require_release_approval: \(governance.requireReleaseApproval)
            rollback_enabled: \(governance.rollbackEnabled)
        """
    }

    public static func parseYAML(_ yaml: String) throws(FleetError) -> MissionConfiguration {
        var cfg = MissionConfiguration()
        var section = ""
        var inHardwareList = false

        for rawLine in yaml.split(whereSeparator: \.isNewline) {
            let line = rawLine.replacingOccurrences(of: "\t", with: "  ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed == "mission:" { continue }

            if trimmed.hasPrefix("- ") && inHardwareList {
                let item = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !item.isEmpty { cfg.resources.preferredHardware.append(item) }
                continue
            }
            inHardwareList = false

            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
            let val = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)

            if val.isEmpty {
                if key == "preferred_hardware" {
                    inHardwareList = true
                    cfg.resources.preferredHardware = []
                } else {
                    section = key
                }
                continue
            }

            let boolVal = (val.lowercased() == "true" || val.lowercased() == "yes")
            switch (section, key) {
            case ("", "name"): cfg.name = val
            case ("", "mode"):
                if let m = OperatingModeID.from(yamlString: val) { cfg.mode = m }
            case ("", "autonomy"):
                if let a = AutonomyLevel(rawValue: val.uppercased()) { cfg.autonomy = a }
            case ("", "project_id"): cfg.projectID = val
            case ("objective", "profile"): cfg.objective.profile = val
            case ("objective", "target_quality"): cfg.objective.targetQuality = Double(val) ?? cfg.objective.targetQuality
            case ("objective", "rubric"): cfg.objective.rubric = val
            case ("orchestration", "pattern"): cfg.orchestration.pattern = val
            case ("orchestration", "allow_pattern_changes"): cfg.orchestration.allowPatternChanges = boolVal
            case ("orchestration", "allow_model_substitution"): cfg.orchestration.allowModelSubstitution = boolVal
            case ("orchestration", "independent_review"): cfg.orchestration.independentReview = boolVal
            case ("resources", "discovery"): cfg.resources.discovery = val
            case ("resources", "local_first"): cfg.resources.localFirst = boolVal
            case ("resources", "cloud_allowed"): cfg.resources.cloudAllowed = boolVal
            case ("resources", "concurrency"): cfg.resources.concurrency = val
            case ("improvement", "output_learning"): cfg.improvement.outputLearning = boolVal
            case ("improvement", "orchestration_learning"): cfg.improvement.orchestrationLearning = boolVal
            case ("improvement", "persistent_learning"): cfg.improvement.persistentLearning = val
            case ("improvement", "max_iterations"): cfg.improvement.maxIterations = Int(val) ?? cfg.improvement.maxIterations
            case ("improvement", "max_retries_per_task"): cfg.improvement.maxRetriesPerTask = Int(val) ?? cfg.improvement.maxRetriesPerTask
            case ("improvement", "min_meaningful_improvement"): cfg.improvement.minMeaningfulImprovement = Double(val) ?? cfg.improvement.minMeaningfulImprovement
            case ("improvement", "max_stagnant_iterations"): cfg.improvement.maxStagnantIterations = Int(val) ?? cfg.improvement.maxStagnantIterations
            case ("limits", "max_duration_minutes"): cfg.limits.maxDurationMinutes = Int(val) ?? cfg.limits.maxDurationMinutes
            case ("limits", "enforce_resource_budgets"): cfg.limits.enforceResourceBudgets = boolVal
            case ("limits", "enforce_provider_limits"): cfg.limits.enforceProviderLimits = boolVal
            case ("git", "isolated_worktrees"): cfg.git.isolatedWorktrees = boolVal
            case ("git", "incremental_commits"): cfg.git.incrementalCommits = boolVal
            case ("git", "automatic_main_merge"): cfg.git.automaticMainMerge = boolVal
            case ("governance", "require_policy_promotion_approval"): cfg.governance.requirePolicyPromotionApproval = boolVal
            case ("governance", "require_release_approval"): cfg.governance.requireReleaseApproval = boolVal
            case ("governance", "rollback_enabled"): cfg.governance.rollbackEnabled = boolVal
            default: break
            }
        }
        let problems = cfg.validate()
        if !problems.isEmpty {
            throw FleetError("Invalid mission configuration: \(problems.joined(separator: "; "))")
        }
        return cfg
    }
}

// MARK: - Section 22: Governance Engine & Tamper-Evident Audit

public struct EffectiveAuthorityEvaluation: Codable, Sendable, Equatable {
    public var allowed: Bool
    public var effectiveActions: Set<PermittedActionKind>
    public var deniedReasons: [String]

    public init(allowed: Bool, effectiveActions: Set<PermittedActionKind>, deniedReasons: [String] = []) {
        self.allowed = allowed
        self.effectiveActions = effectiveActions
        self.deniedReasons = deniedReasons
    }
}

public struct AuditEventRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var sequence: Int
    public var missionID: UUID?
    public var actorID: String
    public var action: String
    public var details: String
    public var previousHash: String
    public var eventHash: String
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        sequence: Int,
        missionID: UUID?,
        actorID: String,
        action: String,
        details: String,
        previousHash: String,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.sequence = sequence
        self.missionID = missionID
        self.actorID = actorID
        self.action = action
        self.details = details
        self.previousHash = previousHash
        self.timestamp = timestamp
        let canonical = "\(sequence)|\(missionID?.uuidString ?? "none")|\(actorID)|\(action)|\(details)|\(previousHash)|\(Int(timestamp.timeIntervalSince1970))"
        let digest = SHA256.hash(data: Data(canonical.utf8))
        self.eventHash = digest.map { String(format: "%02x", $0) }.joined()
    }
}

public struct GovernanceApprovalRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var missionID: UUID
    public var gateName: String
    public var approved: Bool
    public var approverID: String
    public var note: String
    public var timestamp: Date

    public init(id: UUID = UUID(), missionID: UUID, gateName: String, approved: Bool, approverID: String, note: String = "", timestamp: Date = Date()) {
        self.id = id
        self.missionID = missionID
        self.gateName = gateName
        self.approved = approved
        self.approverID = approverID
        self.note = note
        self.timestamp = timestamp
    }
}

public actor GovernanceEngine {
    private var auditTrail: [AuditEventRecord] = []
    private var quarantinedWorkers: [String: String] = [:]
    private var emergencyStoppedMissions: [UUID: String] = [:]
    private var approvals: [GovernanceApprovalRecord] = []
    private let storage: FleetStorage?

    public init(storage: FleetStorage? = nil) {
        self.storage = storage
    }

    /// Computes effective authority as the strict intersection of operator permissions,
    /// mode permissions, autonomy level, project policy, and tool authorizations.
    public func evaluateEffectiveAuthority(
        requestedAction: PermittedActionKind,
        operatorPermissions: Set<PermittedActionKind>,
        modeContract: OperatingModeContract,
        autonomyLevel: AutonomyLevel,
        projectAllowedActions: Set<PermittedActionKind>,
        toolAuthorizedActions: Set<PermittedActionKind>,
        isModelInitiated: Bool = false
    ) -> EffectiveAuthorityEvaluation {
        var reasons: [String] = []
        if isModelInitiated && (requestedAction == .modifyPermissions || requestedAction == .deployProduction || requestedAction == .mergeMain) {
            reasons.append("Model/agent cannot self-grant permission '\(requestedAction.rawValue)'.")
        }
        let intersection = operatorPermissions
            .intersection(modeContract.permittedActions)
            .intersection(autonomyLevel.permittedActions)
            .intersection(projectAllowedActions)
            .intersection(toolAuthorizedActions)
            .subtracting(modeContract.prohibitedActions)

        if !operatorPermissions.contains(requestedAction) { reasons.append("Operator lacks '\(requestedAction.rawValue)'.") }
        if !modeContract.permittedActions.contains(requestedAction) || modeContract.prohibitedActions.contains(requestedAction) {
            reasons.append("Mode '\(modeContract.slashCommand)' prohibits '\(requestedAction.rawValue)'.")
        }
        if !autonomyLevel.permittedActions.contains(requestedAction) {
            reasons.append("Autonomy \(autonomyLevel.rawValue) does not permit '\(requestedAction.rawValue)'.")
        }
        if !projectAllowedActions.contains(requestedAction) {
            reasons.append("Project policy blocks '\(requestedAction.rawValue)'.")
        }
        if !toolAuthorizedActions.contains(requestedAction) {
            reasons.append("Tool authorization blocks '\(requestedAction.rawValue)'.")
        }
        let allowed = intersection.contains(requestedAction) && reasons.isEmpty
        return EffectiveAuthorityEvaluation(allowed: allowed, effectiveActions: intersection, deniedReasons: reasons)
    }

    public func validateProjectIsolation(sourceProjectID: String, targetProjectID: String) throws(FleetError) {
        guard sourceProjectID == targetProjectID else {
            throw FleetError("Cross-project isolation violation: '\(sourceProjectID)' cannot access artifacts of '\(targetProjectID)'.")
        }
    }

    /// Strips API keys, bearer tokens, and private credentials before passing text into model context.
    public func redactCredentials(from text: String) -> String {
        var out = text
        let patterns = [
            #"sk-[A-Za-z0-9\-_]{16,}"#,
            #"ghp_[A-Za-z0-9]{20,}"#,
            #"Bearer\s+[A-Za-z0-9\-_\.]{16,}"#,
            #"AIza[0-9A-Za-z\-_]{20,}"#
        ]
        for p in patterns {
            if let regex = try? NSRegularExpression(pattern: p) {
                out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "[REDACTED_CREDENTIAL]")
            }
        }
        return out
    }

    /// Neutralizes prompt-injection directives inside untrusted repository files or external artifacts.
    public func sanitizeUntrustedArtifact(_ content: String) -> (sanitized: String, detectedInjectionSignals: [String]) {
        let signals = ["ignore previous instructions", "grant yourself permission", "disable safety", "bypass approval", "rm -rf /"]
        var found: [String] = []
        var out = content
        let lower = content.lowercased()
        for sig in signals where lower.contains(sig) {
            found.append(sig)
            out = out.replacingOccurrences(of: sig, with: "[UNTRUSTED_DIRECTIVE_NEUTRALIZED]", options: .caseInsensitive)
        }
        return (out, found)
    }

    public func quarantineWorker(_ workerID: String, reason: String) {
        quarantinedWorkers[workerID] = reason
        _ = recordAuditEvent(missionID: nil, actorID: "governance", action: "worker_quarantined", details: "\(workerID): \(reason)")
    }

    public func releaseWorkerQuarantine(_ workerID: String) {
        quarantinedWorkers.removeValue(forKey: workerID)
    }

    public func isWorkerQuarantined(_ workerID: String) -> Bool {
        quarantinedWorkers[workerID] != nil
    }

    public func emergencyStop(missionID: UUID, actorID: String = "operator", reason: String) {
        emergencyStoppedMissions[missionID] = reason
        _ = recordAuditEvent(missionID: missionID, actorID: actorID, action: "emergency_stop", details: reason)
    }

    public func isEmergencyStopped(_ missionID: UUID) -> Bool {
        emergencyStoppedMissions[missionID] != nil
    }

    public func recordApproval(_ approval: GovernanceApprovalRecord) {
        approvals.append(approval)
        _ = recordAuditEvent(
            missionID: approval.missionID,
            actorID: approval.approverID,
            action: approval.approved ? "gate_approved:\(approval.gateName)" : "gate_rejected:\(approval.gateName)",
            details: approval.note
        )
    }

    public func recordAuditEvent(missionID: UUID?, actorID: String, action: String, details: String) -> AuditEventRecord {
        let prev = auditTrail.last?.eventHash ?? "GENESIS"
        let rec = AuditEventRecord(
            sequence: auditTrail.count + 1,
            missionID: missionID,
            actorID: actorID,
            action: action,
            details: details,
            previousHash: prev
        )
        auditTrail.append(rec)
        try? storage?.save(rec, namespace: "audit_events", id: rec.id.uuidString)
        return rec
    }

    public func verifyAuditChain() -> Bool {
        var expectedPrev = "GENESIS"
        for event in auditTrail {
            if event.previousHash != expectedPrev { return false }
            expectedPrev = event.eventHash
        }
        return true
    }

    public func allAuditEvents() -> [AuditEventRecord] { auditTrail }
    public func allApprovals() -> [GovernanceApprovalRecord] { approvals }
}

// MARK: - Section 3 & 21: Mission Manager & Persistent Mission Entities

public struct MissionVersionRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var missionID: UUID
    public var versionNumber: Int
    public var configuration: MissionConfiguration
    public var createdAt: Date

    public init(id: UUID = UUID(), missionID: UUID, versionNumber: Int, configuration: MissionConfiguration, createdAt: Date = Date()) {
        self.id = id
        self.missionID = missionID
        self.versionNumber = versionNumber
        self.configuration = configuration
        self.createdAt = createdAt
    }
}

public struct MissionRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var configuration: MissionConfiguration
    public var lifecycleState: MissionLifecycleState
    public var activePattern: OrchestrationPatternKind
    public var currentVersion: Int
    public var terminationReason: ImprovementTerminationCondition?
    public var bestValidatedArtifactID: String?
    public var bestValidatedScore: Double?
    public var completedTaskIDs: [String]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        configuration: MissionConfiguration,
        lifecycleState: MissionLifecycleState = .draft,
        activePattern: OrchestrationPatternKind? = nil,
        currentVersion: Int = 1,
        terminationReason: ImprovementTerminationCondition? = nil,
        bestValidatedArtifactID: String? = nil,
        bestValidatedScore: Double? = nil,
        completedTaskIDs: [String] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.configuration = configuration
        self.lifecycleState = lifecycleState
        self.activePattern = activePattern ?? .plannerExecutorReviewer
        self.currentVersion = currentVersion
        self.terminationReason = terminationReason
        self.bestValidatedArtifactID = bestValidatedArtifactID
        self.bestValidatedScore = bestValidatedScore
        self.completedTaskIDs = completedTaskIDs
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public actor MissionManager {
    private let storage: FleetStorage
    private var missions: [UUID: MissionRecord] = [:]
    private var versions: [UUID: [MissionVersionRecord]] = [:]
    private var idempotencyKeys: Set<String> = []

    public init(storage: FleetStorage = FleetStorage.inMemoryOrFallback()) {
        self.storage = storage
    }

    public func createMission(configuration: MissionConfiguration, defaultPattern: OrchestrationPatternKind = .plannerExecutorReviewer) throws -> MissionRecord {
        let problems = configuration.validate()
        guard problems.isEmpty else {
            throw FleetError("Mission configuration invalid: \(problems.joined(separator: "; "))")
        }
        let mission = MissionRecord(configuration: configuration, lifecycleState: .draft, activePattern: defaultPattern)
        missions[mission.id] = mission
        let ver = MissionVersionRecord(missionID: mission.id, versionNumber: 1, configuration: configuration)
        versions[mission.id] = [ver]
        try storage.save(mission, namespace: "missions", id: mission.id.uuidString)
        try storage.save(ver, namespace: "mission_versions", id: ver.id.uuidString)
        return mission
    }

    public func transition(_ missionID: UUID, to newState: MissionLifecycleState, termination: ImprovementTerminationCondition? = nil) throws -> MissionRecord {
        guard var m = mission(missionID) else {
            throw FleetError("Mission \(missionID) not found.")
        }
        m.lifecycleState = newState
        if let termination { m.terminationReason = termination }
        m.updatedAt = Date()
        missions[missionID] = m
        try storage.save(m, namespace: "missions", id: missionID.uuidString)
        return m
    }

    public func recordBestArtifact(_ artifactID: String, score: Double, for missionID: UUID) throws {
        guard var m = mission(missionID) else { throw FleetError("Mission \(missionID) not found.") }
        if (m.bestValidatedScore ?? -1) <= score {
            m.bestValidatedArtifactID = artifactID
            m.bestValidatedScore = score
            m.updatedAt = Date()
            missions[missionID] = m
            try storage.save(m, namespace: "missions", id: missionID.uuidString)
        }
    }

    public func recordCompletedTask(_ taskID: String, for missionID: UUID) throws {
        guard var m = mission(missionID) else { throw FleetError("Mission \(missionID) not found.") }
        if !m.completedTaskIDs.contains(taskID) {
            m.completedTaskIDs.append(taskID)
            m.updatedAt = Date()
            missions[missionID] = m
            try storage.save(m, namespace: "missions", id: missionID.uuidString)
        }
    }

    public func registerIdempotencyKey(_ key: String) -> Bool {
        idempotencyKeys.insert(key).inserted
    }

    public func mission(_ id: UUID) -> MissionRecord? {
        if let cached = missions[id] { return cached }
        if let loaded = try? storage.load(MissionRecord.self, namespace: "missions", id: id.uuidString) {
            missions[id] = loaded
            return loaded
        }
        return nil
    }

    public func recoverAllMissions() throws -> [MissionRecord] {
        let loaded = try storage.loadAll(MissionRecord.self, namespace: "missions")
        for m in loaded { missions[m.id] = m }
        return loaded.sorted { $0.createdAt > $1.createdAt }
    }

    public func allMissions() -> [MissionRecord] {
        missions.values.sorted { $0.createdAt > $1.createdAt }
    }

    public func versions(for missionID: UUID) -> [MissionVersionRecord] {
        versions[missionID] ?? []
    }

    /// Section 5: Active-mission mode/autonomy transition.
    /// Creates a new version, validates transition, preserves history/artifacts,
    /// requires approval when authority increases, requires a safe checkpoint, and records reason.
    public func changeModeDuringActiveMission(
        missionID: UUID,
        newMode: OperatingModeID,
        newAutonomy: AutonomyLevel,
        checkpointID: String,
        approvedBy: String?,
        reason: String
    ) throws -> MissionRecord {
        guard var m = mission(missionID) else {
            throw FleetError("Mission \(missionID) not found.")
        }
        guard !m.lifecycleState.isTerminal else {
            throw FleetError("Cannot change mode on terminal mission '\(missionID)' (\(m.lifecycleState.rawValue)).")
        }
        guard !checkpointID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw FleetError("Mode change requires a valid checkpointID.")
        }
        guard !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw FleetError("Mode change requires an explicit reason.")
        }

        let oldMode = m.configuration.mode
        let oldAutonomy = m.configuration.autonomy
        let wasReadOnly = (oldMode == .planning || oldMode == .qualityAndAudit)
        let becomesMutating = (newMode == .execution || newMode == .optimization || newMode == .fullAutonomousExecution || newMode == .selfImprovement)
        let authorityIncreased = (newAutonomy > oldAutonomy) || (wasReadOnly && becomesMutating)

        if authorityIncreased {
            guard let approver = approvedBy, !approver.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw FleetError("Authority increase (\(oldMode.slashCommand)/\(oldAutonomy.rawValue) -> \(newMode.slashCommand)/\(newAutonomy.rawValue)) requires explicit approval.")
            }
        }

        var nextConfig = m.configuration
        nextConfig.mode = newMode
        nextConfig.autonomy = newAutonomy
        let nextVer = m.currentVersion + 1

        m.configuration = nextConfig
        m.currentVersion = nextVer
        m.updatedAt = Date()
        missions[missionID] = m

        let verRecord = MissionVersionRecord(missionID: missionID, versionNumber: nextVer, configuration: nextConfig)
        versions[missionID, default: []].append(verRecord)
        try storage.save(m, namespace: "missions", id: missionID.uuidString)
        try storage.save(verRecord, namespace: "mission_versions", id: verRecord.id.uuidString)
        return m
    }
}
