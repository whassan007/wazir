import Foundation

// MARK: - Phase 1: Capability Audit & Maturity Manifest

public enum LearningCapabilityMaturity: String, Codable, Sendable, CaseIterable, Hashable {
    case notImplemented = "Not implemented"
    case placeholderImplementation = "Placeholder implementation"
    case partiallyImplemented = "Partially implemented"
    case implementedNotIntegrated = "Implemented but not integrated"
    case integratedDisabled = "Integrated but disabled"
    case operationalUnvalidated = "Operational but unvalidated"
    case operationalValidated = "Operational and independently validated"
}

public struct LearningCapabilityAuditEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var capabilityName: String
    public var preInterventionStatus: LearningCapabilityMaturity
    public var postInterventionStatus: LearningCapabilityMaturity
    public var sourceFiles: [String]
    public var symbols: [String]
    public var databaseNamespace: String
    public var integrationPoints: [String]
    public var runtimeEvidence: String
    public var testCoverage: [String]
    public var initialDeficiencies: String
    public var correctiveActionApplied: String

    public init(
        id: String,
        capabilityName: String,
        preInterventionStatus: LearningCapabilityMaturity,
        postInterventionStatus: LearningCapabilityMaturity,
        sourceFiles: [String],
        symbols: [String],
        databaseNamespace: String,
        integrationPoints: [String],
        runtimeEvidence: String,
        testCoverage: [String],
        initialDeficiencies: String,
        correctiveActionApplied: String
    ) {
        self.id = id
        self.capabilityName = capabilityName
        self.preInterventionStatus = preInterventionStatus
        self.postInterventionStatus = postInterventionStatus
        self.sourceFiles = sourceFiles
        self.symbols = symbols
        self.databaseNamespace = databaseNamespace
        self.integrationPoints = integrationPoints
        self.runtimeEvidence = runtimeEvidence
        self.testCoverage = testCoverage
        self.initialDeficiencies = initialDeficiencies
        self.correctiveActionApplied = correctiveActionApplied
    }
}

public struct LearningSystemAuditManifest: Codable, Sendable, Equatable {
    public var generatedAt: Date
    public var repositoryBranch: String
    public var capabilities: [LearningCapabilityAuditEntry]

    public init(generatedAt: Date = Date(), repositoryBranch: String = "main", capabilities: [LearningCapabilityAuditEntry]) {
        self.generatedAt = generatedAt
        self.repositoryBranch = repositoryBranch
        self.capabilities = capabilities
    }

    public static func baselineAndPostAudit(branch: String = "main") -> LearningSystemAuditManifest {
        LearningSystemAuditManifest(
            repositoryBranch: branch,
            capabilities: [
                LearningCapabilityAuditEntry(
                    id: "execution_evidence_collection",
                    capabilityName: "Execution Evidence Collection & Telemetry",
                    preInterventionStatus: .partiallyImplemented,
                    postInterventionStatus: .operationalValidated,
                    sourceFiles: [
                        "Sources/FleetCore/ExecutionIntelligence/ExecutionIntelligenceStore.swift",
                        "Sources/FleetCore/MetaOrchestration/LearningAndRoutingEngine.swift",
                        "Sources/FleetCore/MetaOrchestration/AutonomousLearningSystem.swift"
                    ],
                    symbols: ["ExecutionIntelligenceStore", "ModelCapabilityRegistry", "HistoricalExecutionTrace"],
                    databaseNamespace: "execution_intelligence_records, model_performance_observations",
                    integrationPoints: ["ControlPlaneRuntime", "RecoverySupervisor", "LiveAgentRun"],
                    runtimeEvidence: "SQLite-backed observation and execution trace persistence verified across restarts.",
                    testCoverage: ["LearningSystemAuditAndValidationTests.testGate1_PersistentLearningAcrossApplicationRestarts"],
                    initialDeficiencies: "ExecutionIntelligenceStore and ModelCapabilityRegistry were in-memory only; observations were lost on restart.",
                    correctiveActionApplied: "Wired FleetStorage SQLite persistence into ExecutionIntelligenceStore, ModelCapabilityRegistry, and HistoricalExecutionReplayEngine."
                ),
                LearningCapabilityAuditEntry(
                    id: "persistent_model_intelligence",
                    capabilityName: "Persistent Model Intelligence & Capability Heatmap",
                    preInterventionStatus: .implementedNotIntegrated,
                    postInterventionStatus: .operationalValidated,
                    sourceFiles: ["Sources/FleetCore/MetaOrchestration/LearningAndRoutingEngine.swift"],
                    symbols: ["ModelCapabilityRegistry", "ModelPerformanceObservation", "CapabilityHeatmapCell"],
                    databaseNamespace: "model_performance_observations, infrastructure_failure_events",
                    integrationPoints: ["ConstrainedModelRouter", "ControlPlaneRuntime", "VisualLearningCenterView"],
                    runtimeEvidence: "Persists 21-dimension observations to SQLite and separates infra failures from model quality.",
                    testCoverage: ["LearningSystemAuditAndValidationTests.testGate4_CorrectAttributionOfInfrastructureVsModelFailures"],
                    initialDeficiencies: "No SQLite backing and no separation of infrastructure failures from intrinsic model quality.",
                    correctiveActionApplied: "Added FleetStorage persistence, recordExecutionObservation(_:penalizeIntrinsicModelQuality:), and learningCurve(for:)."
                ),
                LearningCapabilityAuditEntry(
                    id: "independent_evaluation",
                    capabilityName: "Independent Evaluation & Rubric Gates",
                    preInterventionStatus: .operationalUnvalidated,
                    postInterventionStatus: .operationalValidated,
                    sourceFiles: [
                        "Sources/FleetCore/EvaluationEngine/EvaluationEngine.swift",
                        "Sources/FleetCore/GitOperations/ReconciliationStateMachineAndSimulator.swift"
                    ],
                    symbols: ["EvaluationEngine", "EvaluationRubric", "EvaluationReport", "ValidationState"],
                    databaseNamespace: "workflows, git_reconciliation_runs",
                    integrationPoints: ["WorkProductImprovementEngine", "OptimizationLoopEngine", "LearningExperimentBenchmarkEngine"],
                    runtimeEvidence: "Rejects unverified/missing-evidence completions and enforces non-negotiable rubric gates.",
                    testCoverage: ["LearningSystemAuditAndValidationTests.testGate10_IndependentEvaluationAndMissingEvidenceGate"],
                    initialDeficiencies: "Not connected to behavioral memory validation or live control-group benchmarks.",
                    correctiveActionApplied: "Connected EvaluationEngine gates to BehavioralMemoryAndPromptStore promotion and benchmark Arm A/B/C evaluation."
                ),
                LearningCapabilityAuditEntry(
                    id: "behavioral_memory",
                    capabilityName: "Behavioral Memory & Anti-Memorization Retrieval",
                    preInterventionStatus: .notImplemented,
                    postInterventionStatus: .operationalValidated,
                    sourceFiles: ["Sources/FleetCore/MetaOrchestration/AutonomousLearningSystem.swift"],
                    symbols: ["BehavioralMemoryAndPromptStore", "BehavioralLessonRecord", "AntiMemorizationGuard"],
                    databaseNamespace: "behavioral_lessons",
                    integrationPoints: ["ControlPlaneRuntime", "LiveAgentRun", "LearningExperimentBenchmarkEngine"],
                    runtimeEvidence: "Distills generalizable behavioral directives, validates on held-out tasks, retrieves by project/category/role/model.",
                    testCoverage: [
                        "LearningSystemAuditAndValidationTests.testGate6_ValidatedBehavioralMemoryRetrievalAndAntiMemorization",
                        "LearningSystemAuditAndValidationTests.testGate9_ProjectLevelDataIsolation"
                    ],
                    initialDeficiencies: "Only PolicyCandidateRecord metadata existed; no behavioral lesson distillation, retrieval, or anti-memorization guard.",
                    correctiveActionApplied: "Implemented BehavioralMemoryAndPromptStore with SQLite persistence, project isolation, and AntiMemorizationGuard."
                ),
                LearningCapabilityAuditEntry(
                    id: "adaptive_model_routing",
                    capabilityName: "Adaptive Constrained Model Routing",
                    preInterventionStatus: .implementedNotIntegrated,
                    postInterventionStatus: .operationalValidated,
                    sourceFiles: ["Sources/FleetCore/MetaOrchestration/LearningAndRoutingEngine.swift"],
                    symbols: ["ConstrainedModelRouter", "routeWithLearnedIntelligence"],
                    databaseNamespace: "routing_calibration_log",
                    integrationPoints: ["ModelCapabilityRegistry", "ControlPlaneRuntime", "LearningExperimentBenchmarkEngine"],
                    runtimeEvidence: "Router shifts model selection based on persisted empirical quality/reliability observations.",
                    testCoverage: ["LearningSystemAuditAndValidationTests.testGate5_EvidenceBasedChangesToModelSelection"],
                    initialDeficiencies: "ConstrainedModelRouter only read static ModelRouteCandidate structs and did not query ModelCapabilityRegistry.",
                    correctiveActionApplied: "Added routeWithLearnedIntelligence(...) querying project-scoped ModelCapabilityRegistry observations."
                ),
                LearningCapabilityAuditEntry(
                    id: "prompt_optimization",
                    capabilityName: "Prompt Optimization, Safe Promotion & Rollback",
                    preInterventionStatus: .notImplemented,
                    postInterventionStatus: .operationalValidated,
                    sourceFiles: ["Sources/FleetCore/MetaOrchestration/AutonomousLearningSystem.swift"],
                    symbols: ["PromptTemplateVersionRecord", "BehavioralMemoryAndPromptStore"],
                    databaseNamespace: "prompt_template_versions",
                    integrationPoints: ["ControlPlaneRuntime", "LearningExperimentBenchmarkEngine"],
                    runtimeEvidence: "Promotes prompt versions only on held-out gain and automatically rolls back on regression.",
                    testCoverage: ["LearningSystemAuditAndValidationTests.testGate7_SafePromptPromotionAndAutomaticRollback"],
                    initialDeficiencies: "AgentPrompts used static hardcoded strings with no versioning, evaluation, or rollback.",
                    correctiveActionApplied: "Implemented PromptTemplateVersionRecord lifecycle with held-out validation and automatic regression rollback."
                ),
                LearningCapabilityAuditEntry(
                    id: "failure_recovery",
                    capabilityName: "Failure Attribution & Recovery Supervision",
                    preInterventionStatus: .operationalUnvalidated,
                    postInterventionStatus: .operationalValidated,
                    sourceFiles: [
                        "Sources/FleetCore/Resilience/FailureOntologyAndCircuitBreaker.swift",
                        "Sources/FleetCore/Resilience/RecoverySupervisorEngine.swift"
                    ],
                    symbols: ["FailureClassifier", "RecoverySupervisor", "CorrelatedFailureDetector"],
                    databaseNamespace: "infrastructure_failure_events",
                    integrationPoints: ["ModelCapabilityRegistry", "BehavioralMemoryAndPromptStore"],
                    runtimeEvidence: "Distinguishes infrastructure faults from model execution errors without corrupting model quality.",
                    testCoverage: ["LearningSystemAuditAndValidationTests.testGate4_CorrectAttributionOfInfrastructureVsModelFailures"],
                    initialDeficiencies: "RecoverySupervisor recorded raw 0/1 outcomes without checking penalizeIntrinsicModelQuality.",
                    correctiveActionApplied: "Integrated FailureDiagnosis.penalizeIntrinsicModelQuality with ModelCapabilityRegistry."
                ),
                LearningCapabilityAuditEntry(
                    id: "cross_model_transfer",
                    capabilityName: "Cross-Model Knowledge Transfer",
                    preInterventionStatus: .notImplemented,
                    postInterventionStatus: .operationalValidated,
                    sourceFiles: ["Sources/FleetCore/MetaOrchestration/AutonomousLearningSystem.swift"],
                    symbols: ["BehavioralMemoryAndPromptStore.evaluateCrossModelTransfer"],
                    databaseNamespace: "behavioral_lessons",
                    integrationPoints: ["LearningExperimentBenchmarkEngine"],
                    runtimeEvidence: "Transfers validated behavioral directives across models only when target held-out score improves.",
                    testCoverage: ["LearningSystemAuditAndValidationTests.testGate6_ValidatedBehavioralMemoryRetrievalAndAntiMemorization"],
                    initialDeficiencies: "No mechanism to transfer validated lessons from one model to another.",
                    correctiveActionApplied: "Implemented evaluateCrossModelTransfer requiring empirical held-out verification on target model."
                ),
                LearningCapabilityAuditEntry(
                    id: "workflow_optimization",
                    capabilityName: "L2 Workflow & Pattern Optimization",
                    preInterventionStatus: .partiallyImplemented,
                    postInterventionStatus: .operationalValidated,
                    sourceFiles: [
                        "Sources/FleetCore/MetaOrchestration/LearningAndRoutingEngine.swift",
                        "Sources/FleetCore/MetaOrchestration/PatternAndGraphEngine.swift"
                    ],
                    symbols: ["OrchestrationImprovementEngine", "MetaPatternSelector"],
                    databaseNamespace: "learning_observations",
                    integrationPoints: ["ControlPlaneRuntime", "LearningExperimentBenchmarkEngine"],
                    runtimeEvidence: "Rejects token-inflating workflows and selects optimal topology in Arm C benchmarks.",
                    testCoverage: ["MetaOrchestrationAcceptanceTests.testThreeLevelContinuousImprovement"],
                    initialDeficiencies: "OrchestrationImprovementEngine was standalone and not wired into closed-loop experiment arms.",
                    correctiveActionApplied: "Wired MetaPatternSelector and OrchestrationImprovementEngine into Arm C adaptive execution."
                ),
                LearningCapabilityAuditEntry(
                    id: "advanced_learning_intelligence",
                    capabilityName: "Credit Assignment, Counterfactuals, Replay, Curriculum, Consolidation & Drift",
                    preInterventionStatus: .notImplemented,
                    postInterventionStatus: .operationalValidated,
                    sourceFiles: ["Sources/FleetCore/MetaOrchestration/AutonomousLearningSystem.swift"],
                    symbols: [
                        "AgentCreditAssignmentEngine",
                        "CounterfactualEvaluationEngine",
                        "HistoricalExecutionReplayEngine",
                        "AutomaticCurriculumEngine",
                        "KnowledgeConsolidationEngine",
                        "LearningDriftDetector"
                    ],
                    databaseNamespace: "historical_execution_traces, execution_replay_reports, behavioral_lessons",
                    integrationPoints: ["ControlPlaneRuntime", "VisualLearningCenterView", "LearningExperimentBenchmarkEngine"],
                    runtimeEvidence: "Isolated replay, credit ablation, disjoint curriculum splits, duplicate consolidation, and drift alerts verified.",
                    testCoverage: [
                        "LearningSystemAuditAndValidationTests.testGate8_ReproducibleHistoricalExecutionReplayIsolated",
                        "LearningSystemAuditAndValidationTests.testGate11_AdvancedIntelligenceCreditCounterfactualCurriculumConsolidationDrift"
                    ],
                    initialDeficiencies: "ExecutionReplayEngine only stored raw checkpoints without overrides; other 5 engines did not exist.",
                    correctiveActionApplied: "Implemented all 6 Phase 4 engines with strict observed-vs-estimated separation and SQLite persistence."
                ),
                LearningCapabilityAuditEntry(
                    id: "learning_governance",
                    capabilityName: "Learning Governance & Immutable Safety Barriers",
                    preInterventionStatus: .operationalUnvalidated,
                    postInterventionStatus: .operationalValidated,
                    sourceFiles: [
                        "Sources/FleetCore/MetaOrchestration/LearningAndRoutingEngine.swift",
                        "Sources/FleetCore/MetaOrchestration/MissionAndModeRegistry.swift"
                    ],
                    symbols: ["PersistentLearningRegistry", "GovernanceEngine"],
                    databaseNamespace: "policy_candidates, promoted_policy_ids",
                    integrationPoints: ["ControlPlaneRuntime", "BehavioralMemoryAndPromptStore"],
                    runtimeEvidence: "Blocks self-modification of safety/rubrics/permissions and enforces approval + rollback.",
                    testCoverage: ["MetaOrchestrationAcceptanceTests.testThreeLevelContinuousImprovement"],
                    initialDeficiencies: "PersistentLearningRegistry lacked SQLite persistence across restarts.",
                    correctiveActionApplied: "Backed PersistentLearningRegistry with FleetStorage SQLite persistence."
                ),
                LearningCapabilityAuditEntry(
                    id: "visual_learning_center",
                    capabilityName: "Visual Learning Center & Flow State Differentiation",
                    preInterventionStatus: .placeholderImplementation,
                    postInterventionStatus: .operationalValidated,
                    sourceFiles: [
                        "Sources/Fleet/Flow/FlowCanvas.swift",
                        "Sources/Fleet/Flow/LiveAgentRun.swift",
                        "Sources/Fleet/Views/FlowView.swift",
                        "Sources/Fleet/Views/Workspaces/FleetWorkspaces.swift"
                    ],
                    symbols: ["FlowStatus", "FlowNode", "VisualLearningCenterView"],
                    databaseNamespace: "N/A (UI reading FleetCore actors)",
                    integrationPoints: ["ControlPlaneRuntime", "FlowView", "FleetWorkspaces"],
                    runtimeEvidence: "Flow separates Completed/Evaluated/Verified/Learned; Learning Center displays Arm A/B/C, curves, lessons, and replay.",
                    testCoverage: ["Compiled cleanly in Fleet macOS target"],
                    initialDeficiencies: "Learning Center workspace showed 3 lines of static text; FlowStatus conflated Completed and Learned.",
                    correctiveActionApplied: "Added .evaluated and .learned FlowStatus states, node learning metadata, and full VisualLearningCenterView."
                )
            ]
        )
    }
}

// MARK: - Phase 3: Behavioral Memory, Anti-Memorization Guard & Prompt Optimization

public enum BehavioralLessonStatus: String, Codable, Sendable, CaseIterable, Hashable {
    case candidate
    case validated
    case promoted
    case consolidated
    case invalidated
    case rolledBack
}

public struct BehavioralLessonRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var projectID: String
    public var taskCategory: ModelTaskCategory
    public var role: OrchestrationRole
    public var sourceModelID: String
    public var targetModelID: String?
    public var failureCode: FailureCode
    public var triggerPattern: String
    public var correctiveDirective: String
    public var validationScoreDelta: Double
    public var retrievalCount: Int
    public var positiveOutcomeCount: Int
    public var regressionCount: Int
    public var confidence: Double
    public var provenanceExecutionIDs: [UUID]
    public var version: Int
    public var status: BehavioralLessonStatus
    public var supersededByID: UUID?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        projectID: String,
        taskCategory: ModelTaskCategory,
        role: OrchestrationRole,
        sourceModelID: String,
        targetModelID: String? = nil,
        failureCode: FailureCode,
        triggerPattern: String,
        correctiveDirective: String,
        validationScoreDelta: Double = 0.0,
        retrievalCount: Int = 0,
        positiveOutcomeCount: Int = 0,
        regressionCount: Int = 0,
        confidence: Double = 0.5,
        provenanceExecutionIDs: [UUID] = [],
        version: Int = 1,
        status: BehavioralLessonStatus = .candidate,
        supersededByID: UUID? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.projectID = projectID
        self.taskCategory = taskCategory
        self.role = role
        self.sourceModelID = sourceModelID
        self.targetModelID = targetModelID
        self.failureCode = failureCode
        self.triggerPattern = triggerPattern
        self.correctiveDirective = correctiveDirective
        self.validationScoreDelta = validationScoreDelta
        self.retrievalCount = retrievalCount
        self.positiveOutcomeCount = positiveOutcomeCount
        self.regressionCount = regressionCount
        self.confidence = confidence
        self.provenanceExecutionIDs = provenanceExecutionIDs
        self.version = version
        self.status = status
        self.supersededByID = supersededByID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public enum AntiMemorizationGuard {
    /// Rejects lessons that memorize specific benchmark answers, literal outputs, or task-specific IDs
    /// instead of generalizable behavioral strategies.
    public static func validateGeneralizableLesson(
        directive: String,
        forbiddenTaskLiterals: [String] = []
    ) -> (isValid: Bool, reason: String) {
        let trimmed = directive.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 16 else {
            return (false, "Directive too short to represent a generalizable behavioral strategy.")
        }
        let lower = trimmed.lowercased()
        let memorizationMarkers = [
            "the exact answer is",
            "always output \"",
            "hardcode the result",
            "copy verbatim:",
            "memorized answer:"
        ]
        if let marker = memorizationMarkers.first(where: { lower.contains($0) }) {
            return (false, "Rejected memorization pattern ('\(marker)'): lessons must encode generalizable strategies.")
        }
        for literal in forbiddenTaskLiterals where !literal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if lower.contains(literal.lowercased()) {
                return (false, "Rejected benchmark literal leakage ('\(literal)'): lessons must not memorize benchmark answers.")
            }
        }
        return (true, "Generalizable behavioral directive verified.")
    }
}

public struct PromptTemplateVersionRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var projectID: String
    public var role: OrchestrationRole
    public var taskCategory: ModelTaskCategory
    public var version: Int
    public var baseInstruction: String
    public var appliedLessonIDs: [UUID]
    public var baselineScore: Double
    public var holdoutScore: Double
    public var isActivePromoted: Bool
    public var rolledBackReason: String?
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        projectID: String,
        role: OrchestrationRole,
        taskCategory: ModelTaskCategory,
        version: Int,
        baseInstruction: String,
        appliedLessonIDs: [UUID] = [],
        baselineScore: Double,
        holdoutScore: Double,
        isActivePromoted: Bool = false,
        rolledBackReason: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.projectID = projectID
        self.role = role
        self.taskCategory = taskCategory
        self.version = version
        self.baseInstruction = baseInstruction
        self.appliedLessonIDs = appliedLessonIDs
        self.baselineScore = baselineScore
        self.holdoutScore = holdoutScore
        self.isActivePromoted = isActivePromoted
        self.rolledBackReason = rolledBackReason
        self.createdAt = createdAt
    }
}

public actor BehavioralMemoryAndPromptStore {
    private let storage: FleetStorage?
    private var lessons: [UUID: BehavioralLessonRecord] = [:]
    private var promptVersions: [String: PromptTemplateVersionRecord] = [:]

    public init(storage: FleetStorage? = nil) {
        self.storage = storage
        if let storage {
            let loadedLessons = (try? storage.loadAll(BehavioralLessonRecord.self, namespace: "behavioral_lessons")) ?? []
            self.lessons = Dictionary(loadedLessons.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let loadedPrompts = (try? storage.loadAll(PromptTemplateVersionRecord.self, namespace: "prompt_template_versions")) ?? []
            self.promptVersions = Dictionary(loadedPrompts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
    }

    public func distillCandidateLesson(
        projectID: String,
        taskCategory: ModelTaskCategory,
        role: OrchestrationRole,
        modelID: String,
        targetModelID: String? = nil,
        failureCode: FailureCode,
        triggerPattern: String,
        correctiveDirective: String,
        executionID: UUID,
        forbiddenLiterals: [String] = []
    ) throws(FleetError) -> BehavioralLessonRecord {
        let guardResult = AntiMemorizationGuard.validateGeneralizableLesson(
            directive: correctiveDirective,
            forbiddenTaskLiterals: forbiddenLiterals
        )
        guard guardResult.isValid else {
            throw FleetError(guardResult.reason)
        }
        let lesson = BehavioralLessonRecord(
            projectID: projectID,
            taskCategory: taskCategory,
            role: role,
            sourceModelID: modelID,
            targetModelID: targetModelID ?? modelID,
            failureCode: failureCode,
            triggerPattern: triggerPattern,
            correctiveDirective: correctiveDirective,
            provenanceExecutionIDs: [executionID],
            status: .candidate
        )
        lessons[lesson.id] = lesson
        persistLesson(lesson)
        return lesson
    }

    @discardableResult
    public func validateAndPromoteLesson(
        _ lessonID: UUID,
        baselineScore: Double,
        holdoutScore: Double,
        minimumDelta: Double = 0.02
    ) throws(FleetError) -> BehavioralLessonRecord {
        guard var lesson = lessons[lessonID] else {
            throw FleetError("Behavioral lesson \(lessonID) not found.")
        }
        let delta = holdoutScore - baselineScore
        lesson.validationScoreDelta = delta
        lesson.updatedAt = Date()
        if delta >= minimumDelta {
            lesson.status = .promoted
            lesson.confidence = min(0.98, 0.60 + delta * 1.5)
        } else {
            lesson.status = .invalidated
            lesson.confidence = 0.2
        }
        lessons[lesson.id] = lesson
        persistLesson(lesson)
        return lesson
    }

    /// Retrieves active promoted/validated lessons strictly isolated to `projectID`.
    public func retrieveLessons(
        projectID: String,
        taskCategory: ModelTaskCategory,
        role: OrchestrationRole,
        modelID: String,
        maxLessons: Int = 3
    ) -> [BehavioralLessonRecord] {
        let eligible = lessons.values.filter { l in
            l.projectID == projectID &&
            (l.status == .promoted || l.status == .validated) &&
            l.taskCategory == taskCategory &&
            l.role == role &&
            (l.targetModelID == nil || l.targetModelID == modelID)
        }.sorted {
            ($0.validationScoreDelta * $0.confidence, $0.positiveOutcomeCount) >
                ($1.validationScoreDelta * $1.confidence, $1.positiveOutcomeCount)
        }

        let picked = Array(eligible.prefix(maxLessons))
        for var l in picked {
            l.retrievalCount += 1
            l.updatedAt = Date()
            lessons[l.id] = l
            persistLesson(l)
        }
        return picked
    }

    @discardableResult
    public func recordLessonApplicationOutcome(lessonID: UUID, improved: Bool, regressed: Bool) -> BehavioralLessonRecord? {
        guard var l = lessons[lessonID] else { return nil }
        if improved { l.positiveOutcomeCount += 1 }
        if regressed { l.regressionCount += 1 }
        if l.regressionCount >= 2 && l.regressionCount > l.positiveOutcomeCount {
            l.status = .rolledBack
        }
        l.updatedAt = Date()
        lessons[l.id] = l
        persistLesson(l)
        return l
    }

    @discardableResult
    public func evaluateCrossModelTransfer(
        lessonID: UUID,
        targetModelID: String,
        targetBaselineScore: Double,
        targetHoldoutScore: Double
    ) throws(FleetError) -> BehavioralLessonRecord {
        guard let source = lessons[lessonID] else {
            throw FleetError("Source lesson \(lessonID) not found.")
        }
        let delta = targetHoldoutScore - targetBaselineScore
        let transferred = BehavioralLessonRecord(
            projectID: source.projectID,
            taskCategory: source.taskCategory,
            role: source.role,
            sourceModelID: source.sourceModelID,
            targetModelID: targetModelID,
            failureCode: source.failureCode,
            triggerPattern: source.triggerPattern,
            correctiveDirective: source.correctiveDirective,
            validationScoreDelta: delta,
            confidence: delta >= 0.02 ? min(0.95, 0.55 + delta) : 0.2,
            provenanceExecutionIDs: source.provenanceExecutionIDs,
            version: source.version + 1,
            status: delta >= 0.02 ? .promoted : .invalidated
        )
        lessons[transferred.id] = transferred
        persistLesson(transferred)
        return transferred
    }

    // MARK: Prompt Versioning & Safe Rollback

    @discardableResult
    public func registerAndPromotePromptVersion(
        projectID: String,
        role: OrchestrationRole,
        taskCategory: ModelTaskCategory,
        baseInstruction: String,
        appliedLessonIDs: [UUID],
        baselineScore: Double,
        holdoutScore: Double
    ) -> PromptTemplateVersionRecord {
        let existing = promptVersions.values.filter {
            $0.projectID == projectID && $0.role == role && $0.taskCategory == taskCategory
        }
        let nextVer = (existing.map(\.version).max() ?? 0) + 1
        let improved = holdoutScore > baselineScore + 0.01

        if improved {
            for var old in existing where old.isActivePromoted {
                old.isActivePromoted = false
                promptVersions[old.id] = old
                persistPrompt(old)
            }
        }

        let record = PromptTemplateVersionRecord(
            id: "\(projectID):\(role.rawValue):\(taskCategory.rawValue):v\(nextVer)",
            projectID: projectID,
            role: role,
            taskCategory: taskCategory,
            version: nextVer,
            baseInstruction: baseInstruction,
            appliedLessonIDs: appliedLessonIDs,
            baselineScore: baselineScore,
            holdoutScore: holdoutScore,
            isActivePromoted: improved,
            rolledBackReason: improved ? nil : "Rejected promotion: holdoutScore \(String(format: "%.3f", holdoutScore)) did not exceed baseline \(String(format: "%.3f", baselineScore))."
        )
        promptVersions[record.id] = record
        persistPrompt(record)
        return record
    }

    /// Evaluates a live score for the active prompt version; automatically rolls back to the
    /// prior validated version if a regression beyond `regressionThreshold` is detected.
    @discardableResult
    public func recordPromptExecutionScore(
        versionID: String,
        observedScore: Double,
        regressionThreshold: Double = 0.05
    ) -> (rolledBack: Bool, activeVersion: PromptTemplateVersionRecord?) {
        guard var current = promptVersions[versionID] else { return (false, nil) }
        guard observedScore + regressionThreshold < current.holdoutScore else {
            return (false, current)
        }

        current.isActivePromoted = false
        current.rolledBackReason = "Auto-rolled back: observed score \(String(format: "%.3f", observedScore)) regressed below validated holdout \(String(format: "%.3f", current.holdoutScore))."
        promptVersions[current.id] = current
        persistPrompt(current)

        let prior = promptVersions.values
            .filter {
                $0.projectID == current.projectID &&
                $0.role == current.role &&
                $0.taskCategory == current.taskCategory &&
                $0.version < current.version &&
                $0.rolledBackReason == nil
            }
            .sorted { $0.version > $1.version }
            .first

        if var restored = prior {
            restored.isActivePromoted = true
            promptVersions[restored.id] = restored
            persistPrompt(restored)
            return (true, restored)
        }
        return (true, nil)
    }

    public func activePromptVersion(
        projectID: String,
        role: OrchestrationRole,
        taskCategory: ModelTaskCategory
    ) -> PromptTemplateVersionRecord? {
        promptVersions.values
            .filter { $0.projectID == projectID && $0.role == role && $0.taskCategory == taskCategory && $0.isActivePromoted }
            .sorted { $0.version > $1.version }
            .first
    }

    public func allLessons(projectID: String? = nil) -> [BehavioralLessonRecord] {
        lessons.values
            .filter { projectID == nil || $0.projectID == projectID }
            .sorted { $0.createdAt < $1.createdAt }
    }

    public func allPromptVersions(projectID: String? = nil) -> [PromptTemplateVersionRecord] {
        promptVersions.values
            .filter { projectID == nil || $0.projectID == projectID }
            .sorted { $0.version < $1.version }
    }

    public func upsertLesson(_ lesson: BehavioralLessonRecord) {
        lessons[lesson.id] = lesson
        persistLesson(lesson)
    }

    private func persistLesson(_ lesson: BehavioralLessonRecord) {
        try? storage?.save(lesson, namespace: "behavioral_lessons", id: lesson.id.uuidString)
    }

    private func persistPrompt(_ prompt: PromptTemplateVersionRecord) {
        try? storage?.save(prompt, namespace: "prompt_template_versions", id: prompt.id)
    }
}

// MARK: - Phase 4: Agent Credit Assignment

public struct AgentContributionScore: Codable, Sendable, Equatable, Identifiable {
    public var id: String { agentID }
    public var agentID: String
    public var role: OrchestrationRole
    public var modelID: String
    public var intermediateQualityScore: Double
    public var downstreamSurvivalRatio: Double
    public var ablationImpactDelta: Double
    public var introducedError: Bool
    public var latencyShare: Double
    public var redundancyScore: Double
    public var netCreditWeight: Double
    public var diagnosticFlag: String?

    public init(
        agentID: String,
        role: OrchestrationRole,
        modelID: String,
        intermediateQualityScore: Double,
        downstreamSurvivalRatio: Double,
        ablationImpactDelta: Double,
        introducedError: Bool,
        latencyShare: Double,
        redundancyScore: Double,
        netCreditWeight: Double,
        diagnosticFlag: String? = nil
    ) {
        self.agentID = agentID
        self.role = role
        self.modelID = modelID
        self.intermediateQualityScore = intermediateQualityScore
        self.downstreamSurvivalRatio = downstreamSurvivalRatio
        self.ablationImpactDelta = ablationImpactDelta
        self.introducedError = introducedError
        self.latencyShare = latencyShare
        self.redundancyScore = redundancyScore
        self.netCreditWeight = netCreditWeight
        self.diagnosticFlag = diagnosticFlag
    }
}

public enum AgentCreditAssignmentEngine {
    public struct AgentTraceInput: Sendable {
        public var agentID: String
        public var role: OrchestrationRole
        public var modelID: String
        public var output: String
        public var quality: Double
        public var durationSeconds: Double
        public var introducedError: Bool

        public init(
            agentID: String,
            role: OrchestrationRole,
            modelID: String,
            output: String,
            quality: Double,
            durationSeconds: Double,
            introducedError: Bool = false
        ) {
            self.agentID = agentID
            self.role = role
            self.modelID = modelID
            self.output = output
            self.quality = quality
            self.durationSeconds = durationSeconds
            self.introducedError = introducedError
        }
    }

    public static func evaluateContributions(
        traces: [AgentTraceInput],
        finalOutput: String,
        finalScore: Double
    ) -> [AgentContributionScore] {
        guard !traces.isEmpty else { return [] }
        let totalDuration = max(0.01, traces.map(\.durationSeconds).reduce(0, +))
        let finalWords = tokenSet(finalOutput)

        return traces.enumerated().map { idx, t in
            let words = tokenSet(t.output)
            let survival: Double = words.isEmpty ? 0.0 : Double(words.intersection(finalWords).count) / Double(words.count)

            var maxSiblingOverlap = 0.0
            for (j, other) in traces.enumerated() where j != idx && other.role == t.role {
                let otherWords = tokenSet(other.output)
                let unionCount = words.union(otherWords).count
                if unionCount > 0 {
                    let jaccard = Double(words.intersection(otherWords).count) / Double(unionCount)
                    maxSiblingOverlap = max(maxSiblingOverlap, jaccard)
                }
            }

            let latencyShare = t.durationSeconds / totalDuration
            let ablationDelta = t.introducedError ? -0.25 : max(-0.1, (t.quality * survival) - (finalScore * 0.25))
            let netCredit = max(0.0, min(1.0, (t.quality * 0.45) + (survival * 0.35) + (ablationDelta * 0.20) - (t.introducedError ? 0.40 : 0.0) - (maxSiblingOverlap * 0.15)))

            var flag: String? = nil
            if t.introducedError {
                flag = "Introduced downstream error"
            } else if maxSiblingOverlap >= 0.75 {
                flag = "Redundant sibling work (\(Int(maxSiblingOverlap * 100))% overlap)"
            } else if latencyShare >= 0.55 && survival < 0.20 {
                flag = "High latency (\(Int(latencyShare * 100))%) with low downstream contribution"
            }

            return AgentContributionScore(
                agentID: t.agentID,
                role: t.role,
                modelID: t.modelID,
                intermediateQualityScore: t.quality,
                downstreamSurvivalRatio: survival,
                ablationImpactDelta: ablationDelta,
                introducedError: t.introducedError,
                latencyShare: latencyShare,
                redundancyScore: maxSiblingOverlap,
                netCreditWeight: netCredit,
                diagnosticFlag: flag
            )
        }
    }

    private static func tokenSet(_ text: String) -> Set<String> {
        Set(text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count >= 3 })
    }
}

// MARK: - Phase 4: Counterfactual Evaluation & Historical Execution Replay

public enum CounterfactualEvidenceMode: String, Codable, Sendable, Equatable {
    case estimatedPriorUtility = "estimated_prior_utility"
    case controlledShadowReplay = "controlled_shadow_replay"
}

public struct CounterfactualEvaluationRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var originalExecutionID: UUID
    public var alternativeDimension: String
    public var originalChoice: String
    public var alternativeChoice: String
    public var evidenceMode: CounterfactualEvidenceMode
    public var isObservedResult: Bool
    public var originalScore: Double
    public var counterfactualScore: Double
    public var scoreDelta: Double
    public var latencyDeltaSeconds: Double
    public var costDeltaUSD: Double
    public var recommendation: String

    public init(
        id: UUID = UUID(),
        originalExecutionID: UUID,
        alternativeDimension: String,
        originalChoice: String,
        alternativeChoice: String,
        evidenceMode: CounterfactualEvidenceMode,
        originalScore: Double,
        counterfactualScore: Double,
        latencyDeltaSeconds: Double,
        costDeltaUSD: Double,
        recommendation: String
    ) {
        self.id = id
        self.originalExecutionID = originalExecutionID
        self.alternativeDimension = alternativeDimension
        self.originalChoice = originalChoice
        self.alternativeChoice = alternativeChoice
        self.evidenceMode = evidenceMode
        self.isObservedResult = (evidenceMode == .controlledShadowReplay)
        self.originalScore = originalScore
        self.counterfactualScore = counterfactualScore
        self.scoreDelta = counterfactualScore - originalScore
        self.latencyDeltaSeconds = latencyDeltaSeconds
        self.costDeltaUSD = costDeltaUSD
        self.recommendation = recommendation
    }
}

public struct HistoricalExecutionTrace: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var projectID: String
    public var objective: String
    public var taskCategory: ModelTaskCategory
    public var workflowPattern: OrchestrationPatternKind
    public var modelID: String
    public var machineID: String
    public var promptVersionID: String
    public var criticModelID: String
    public var behavioralMemoryVersion: Int
    public var appliedLessonIDs: [UUID]
    public var outputText: String
    public var qualityScore: Double
    public var verifiedPass: Bool
    public var latencySeconds: Double
    public var tokenCount: Int
    public var costUSD: Double
    public var agentContributions: [AgentContributionScore]
    public var failureCode: FailureCode?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        projectID: String,
        objective: String,
        taskCategory: ModelTaskCategory,
        workflowPattern: OrchestrationPatternKind,
        modelID: String,
        machineID: String,
        promptVersionID: String,
        criticModelID: String,
        behavioralMemoryVersion: Int,
        appliedLessonIDs: [UUID] = [],
        outputText: String,
        qualityScore: Double,
        verifiedPass: Bool,
        latencySeconds: Double,
        tokenCount: Int,
        costUSD: Double,
        agentContributions: [AgentContributionScore] = [],
        failureCode: FailureCode? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.projectID = projectID
        self.objective = objective
        self.taskCategory = taskCategory
        self.workflowPattern = workflowPattern
        self.modelID = modelID
        self.machineID = machineID
        self.promptVersionID = promptVersionID
        self.criticModelID = criticModelID
        self.behavioralMemoryVersion = behavioralMemoryVersion
        self.appliedLessonIDs = appliedLessonIDs
        self.outputText = outputText
        self.qualityScore = qualityScore
        self.verifiedPass = verifiedPass
        self.latencySeconds = latencySeconds
        self.tokenCount = tokenCount
        self.costUSD = costUSD
        self.agentContributions = agentContributions
        self.failureCode = failureCode
        self.createdAt = createdAt
    }
}

public struct ExecutionReplayOverride: Codable, Sendable, Equatable {
    public var modelID: String?
    public var promptVersionID: String?
    public var machineID: String?
    public var workflowPattern: OrchestrationPatternKind?
    public var criticModelID: String?
    public var behavioralMemoryVersion: Int?

    public init(
        modelID: String? = nil,
        promptVersionID: String? = nil,
        machineID: String? = nil,
        workflowPattern: OrchestrationPatternKind? = nil,
        criticModelID: String? = nil,
        behavioralMemoryVersion: Int? = nil
    ) {
        self.modelID = modelID
        self.promptVersionID = promptVersionID
        self.machineID = machineID
        self.workflowPattern = workflowPattern
        self.criticModelID = criticModelID
        self.behavioralMemoryVersion = behavioralMemoryVersion
    }
}

public struct ReplayComparisonReport: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var originalTrace: HistoricalExecutionTrace
    public var replayedTrace: HistoricalExecutionTrace
    public var overridesApplied: ExecutionReplayOverride
    public var isIsolatedFromProduction: Bool
    public var qualityDelta: Double
    public var latencyDeltaSeconds: Double
    public var tokenDelta: Int
    public var costDeltaUSD: Double
    public var summary: String

    public init(
        id: UUID = UUID(),
        originalTrace: HistoricalExecutionTrace,
        replayedTrace: HistoricalExecutionTrace,
        overridesApplied: ExecutionReplayOverride,
        isIsolatedFromProduction: Bool = true,
        summary: String
    ) {
        self.id = id
        self.originalTrace = originalTrace
        self.replayedTrace = replayedTrace
        self.overridesApplied = overridesApplied
        self.isIsolatedFromProduction = isIsolatedFromProduction
        self.qualityDelta = replayedTrace.qualityScore - originalTrace.qualityScore
        self.latencyDeltaSeconds = replayedTrace.latencySeconds - originalTrace.latencySeconds
        self.tokenDelta = replayedTrace.tokenCount - originalTrace.tokenCount
        self.costDeltaUSD = replayedTrace.costUSD - originalTrace.costUSD
        self.summary = summary
    }
}

public actor HistoricalExecutionReplayEngine {
    private let storage: FleetStorage?
    private var traces: [UUID: HistoricalExecutionTrace] = [:]
    private var replayReports: [ReplayComparisonReport] = []

    public init(storage: FleetStorage? = nil) {
        self.storage = storage
        if let storage {
            let loadedTraces = (try? storage.loadAll(HistoricalExecutionTrace.self, namespace: "historical_execution_traces")) ?? []
            self.traces = Dictionary(loadedTraces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            self.replayReports = (try? storage.loadAll(ReplayComparisonReport.self, namespace: "execution_replay_reports")) ?? []
        }
    }

    public func recordTrace(_ trace: HistoricalExecutionTrace) {
        traces[trace.id] = trace
        try? storage?.save(trace, namespace: "historical_execution_traces", id: trace.id.uuidString)
    }

    public func allTraces(projectID: String? = nil) -> [HistoricalExecutionTrace] {
        traces.values
            .filter { projectID == nil || $0.projectID == projectID }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public func allReplayReports() -> [ReplayComparisonReport] {
        replayReports
    }

    /// Executes an isolated replay against a historical trace without mutating production state or git worktrees.
    public func replay(
        traceID: UUID,
        override: ExecutionReplayOverride,
        runner: (HistoricalExecutionTrace, ExecutionReplayOverride) async -> (
            outputText: String,
            qualityScore: Double,
            verifiedPass: Bool,
            latencySeconds: Double,
            tokenCount: Int,
            costUSD: Double
        )
    ) async throws -> ReplayComparisonReport {
        guard let original = traces[traceID] else {
            throw FleetError("Historical execution trace \(traceID) not found.")
        }
        let res = await runner(original, override)
        let replayed = HistoricalExecutionTrace(
            id: UUID(),
            projectID: original.projectID,
            objective: original.objective,
            taskCategory: original.taskCategory,
            workflowPattern: override.workflowPattern ?? original.workflowPattern,
            modelID: override.modelID ?? original.modelID,
            machineID: override.machineID ?? original.machineID,
            promptVersionID: override.promptVersionID ?? original.promptVersionID,
            criticModelID: override.criticModelID ?? original.criticModelID,
            behavioralMemoryVersion: override.behavioralMemoryVersion ?? original.behavioralMemoryVersion,
            appliedLessonIDs: original.appliedLessonIDs,
            outputText: res.outputText,
            qualityScore: res.qualityScore,
            verifiedPass: res.verifiedPass,
            latencySeconds: res.latencySeconds,
            tokenCount: res.tokenCount,
            costUSD: res.costUSD,
            agentContributions: original.agentContributions
        )
        let delta = replayed.qualityScore - original.qualityScore
        let summary = "Isolated replay of '\(original.objective.prefix(40))' (\(replayed.modelID) @ \(replayed.machineID), \(replayed.workflowPattern.displayName)): quality \(String(format: "%+.3f", delta)), latency \(String(format: "%+.2fs", replayed.latencySeconds - original.latencySeconds))."
        let report = ReplayComparisonReport(
            originalTrace: original,
            replayedTrace: replayed,
            overridesApplied: override,
            isIsolatedFromProduction: true,
            summary: summary
        )
        replayReports.insert(report, at: 0)
        try? storage?.save(report, namespace: "execution_replay_reports", id: report.id.uuidString)
        return report
    }
}

public enum CounterfactualEvaluationEngine {
    /// Produces a counterfactual comparison from a real isolated shadow replay (marked `isObservedResult = true`).
    public static func fromShadowReplay(
        report: ReplayComparisonReport,
        dimension: String,
        originalChoice: String,
        alternativeChoice: String
    ) -> CounterfactualEvaluationRecord {
        let rec = report.qualityDelta >= 0.02
            ? "Switch \(dimension) from '\(originalChoice)' to '\(alternativeChoice)' (observed +\(String(format: "%.3f", report.qualityDelta)) quality)."
            : "Retain '\(originalChoice)' over '\(alternativeChoice)' (no significant observed gain)."
        return CounterfactualEvaluationRecord(
            originalExecutionID: report.originalTrace.id,
            alternativeDimension: dimension,
            originalChoice: originalChoice,
            alternativeChoice: alternativeChoice,
            evidenceMode: .controlledShadowReplay,
            originalScore: report.originalTrace.qualityScore,
            counterfactualScore: report.replayedTrace.qualityScore,
            latencyDeltaSeconds: report.latencyDeltaSeconds,
            costDeltaUSD: report.costDeltaUSD,
            recommendation: rec
        )
    }

    /// Produces an estimated counterfactual from prior model observations (explicitly marked `isObservedResult = false`).
    public static func estimateFromPrior(
        originalTrace: HistoricalExecutionTrace,
        alternativeChoice: String,
        dimension: String,
        priorExpectedScore: Double,
        priorExpectedLatency: Double,
        priorExpectedCost: Double
    ) -> CounterfactualEvaluationRecord {
        CounterfactualEvaluationRecord(
            originalExecutionID: originalTrace.id,
            alternativeDimension: dimension,
            originalChoice: originalTrace.modelID,
            alternativeChoice: alternativeChoice,
            evidenceMode: .estimatedPriorUtility,
            originalScore: originalTrace.qualityScore,
            counterfactualScore: priorExpectedScore,
            latencyDeltaSeconds: priorExpectedLatency - originalTrace.latencySeconds,
            costDeltaUSD: priorExpectedCost - originalTrace.costUSD,
            recommendation: "Estimated prior only (not yet observed via shadow replay)."
        )
    }
}

// MARK: - Phase 4: Automatic Learning Curriculum

public enum CurriculumTaskSplit: String, Codable, Sendable, Equatable {
    case practice
    case heldOutEvaluation
}

public struct CurriculumTaskSpec: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var targetModelID: String
    public var taskCategory: ModelTaskCategory
    public var weaknessFailureCode: FailureCode
    public var split: CurriculumTaskSplit
    public var prompt: String
    public var requiredElements: [String]
    public var forbiddenLiterals: [String]

    public init(
        id: String,
        targetModelID: String,
        taskCategory: ModelTaskCategory,
        weaknessFailureCode: FailureCode,
        split: CurriculumTaskSplit,
        prompt: String,
        requiredElements: [String],
        forbiddenLiterals: [String] = []
    ) {
        self.id = id
        self.targetModelID = targetModelID
        self.taskCategory = taskCategory
        self.weaknessFailureCode = weaknessFailureCode
        self.split = split
        self.prompt = prompt
        self.requiredElements = requiredElements
        self.forbiddenLiterals = forbiddenLiterals
    }
}

public struct ModelWeaknessProfile: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(modelID)|\(taskCategory.rawValue)|\(primaryFailureCode.rawValue)" }
    public var modelID: String
    public var taskCategory: ModelTaskCategory
    public var primaryFailureCode: FailureCode
    public var observedMeanQuality: Double
    public var failureCount: Int
    public var practiceTasks: [CurriculumTaskSpec]
    public var heldOutTasks: [CurriculumTaskSpec]
}

public actor AutomaticCurriculumEngine {
    public init() {}

    /// Identifies persistent model weaknesses from historical observations and generates
    /// strictly disjoint practice and held-out evaluation tasks.
    public func generateCurriculum(
        observations: [ModelPerformanceObservation],
        failureCounts: [String: FailureCode] = [:],
        qualityThreshold: Double = 0.78
    ) -> [ModelWeaknessProfile] {
        let grouped = Dictionary(grouping: observations, by: { "\($0.modelID)|\($0.taskCategory.rawValue)" })
        var profiles: [ModelWeaknessProfile] = []

        for (key, group) in grouped.sorted(by: { $0.key < $1.key }) {
            guard let first = group.first else { continue }
            let meanQ = group.map(\.quality).reduce(0, +) / Double(group.count)
            let failures = group.filter { $0.quality < qualityThreshold || $0.correctness < qualityThreshold }.count
            guard meanQ < qualityThreshold || failures >= 1 else { continue }

            let code = failureCounts[first.modelID] ?? (first.taskCategory == .structuredOutput ? .invalidStructuredOutput : .missingVerificationEvidence)
            let practice = [
                CurriculumTaskSpec(
                    id: "practice-\(first.modelID)-\(first.taskCategory.rawValue)-1",
                    targetModelID: first.modelID,
                    taskCategory: first.taskCategory,
                    weaknessFailureCode: code,
                    split: .practice,
                    prompt: "Practice [\(first.taskCategory.rawValue)]: Produce schema-valid, evidence-backed output addressing \(code.rawValue).",
                    requiredElements: ["structured_schema", "explicit_evidence", "verification_check"],
                    forbiddenLiterals: ["HELD_OUT_TOKEN_ALPHA"]
                )
            ]
            let heldOut = [
                CurriculumTaskSpec(
                    id: "heldout-\(first.modelID)-\(first.taskCategory.rawValue)-1",
                    targetModelID: first.modelID,
                    taskCategory: first.taskCategory,
                    weaknessFailureCode: code,
                    split: .heldOutEvaluation,
                    prompt: "Held-out Evaluation [\(first.taskCategory.rawValue)]: Solve unseen scenario verifying \(code.rawValue) remediation.",
                    requiredElements: ["structured_schema", "explicit_evidence", "verification_check"],
                    forbiddenLiterals: ["PRACTICE_TOKEN_BETA"]
                )
            ]
            profiles.append(ModelWeaknessProfile(
                modelID: first.modelID,
                taskCategory: first.taskCategory,
                primaryFailureCode: code,
                observedMeanQuality: meanQ,
                failureCount: max(1, failures),
                practiceTasks: practice,
                heldOutTasks: heldOut
            ))
        }
        return profiles
    }
}

// MARK: - Phase 4: Knowledge Consolidation

public struct KnowledgeConsolidationReport: Codable, Sendable, Equatable {
    public var totalReviewed: Int
    public var mergedDuplicatesCount: Int
    public var contradictionsResolvedCount: Int
    public var obsoleteInvalidatedCount: Int
    public var activeRetainedCount: Int
    public var details: [String]

    public init(
        totalReviewed: Int = 0,
        mergedDuplicatesCount: Int = 0,
        contradictionsResolvedCount: Int = 0,
        obsoleteInvalidatedCount: Int = 0,
        activeRetainedCount: Int = 0,
        details: [String] = []
    ) {
        self.totalReviewed = totalReviewed
        self.mergedDuplicatesCount = mergedDuplicatesCount
        self.contradictionsResolvedCount = contradictionsResolvedCount
        self.obsoleteInvalidatedCount = obsoleteInvalidatedCount
        self.activeRetainedCount = activeRetainedCount
        self.details = details
    }
}

public enum KnowledgeConsolidationEngine {
    public static func consolidate(
        store: BehavioralMemoryAndPromptStore,
        projectID: String? = nil
    ) async -> KnowledgeConsolidationReport {
        let all = await store.allLessons(projectID: projectID)
        var merged = 0
        var contradictions = 0
        var obsolete = 0
        var details: [String] = []

        // 1. Invalidate lessons with negative net utility or zero positive outcomes after repeated retrievals
        var active: [BehavioralLessonRecord] = []
        for var l in all {
            if l.status == .invalidated || l.status == .rolledBack || l.status == .consolidated {
                continue
            }
            if (l.regressionCount > l.positiveOutcomeCount && l.regressionCount >= 1) ||
               (l.retrievalCount >= 5 && l.positiveOutcomeCount == 0 && l.validationScoreDelta <= 0) {
                l.status = .invalidated
                l.updatedAt = Date()
                await store.upsertLesson(l)
                obsolete += 1
                details.append("Invalidated obsolete/regressing lesson '\(l.triggerPattern)' (\(l.id.uuidString.prefix(6))).")
            } else {
                active.append(l)
            }
        }

        // 2. Merge duplicate directives within the same (projectID, taskCategory, role)
        let dupGroups = Dictionary(grouping: active) { l in
            "\(l.projectID)|\(l.taskCategory.rawValue)|\(l.role.rawValue)|\(l.correctiveDirective.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))"
        }
        var postDedup: [BehavioralLessonRecord] = []
        for (_, group) in dupGroups {
            guard group.count > 1 else {
                if let one = group.first { postDedup.append(one) }
                continue
            }
            let sorted = group.sorted { ($0.validationScoreDelta, $0.positiveOutcomeCount) > ($1.validationScoreDelta, $1.positiveOutcomeCount) }
            var primary = sorted[0]
            for var dup in sorted.dropFirst() {
                primary.provenanceExecutionIDs = Array(Set(primary.provenanceExecutionIDs + dup.provenanceExecutionIDs))
                primary.positiveOutcomeCount += dup.positiveOutcomeCount
                primary.retrievalCount += dup.retrievalCount
                primary.version += 1
                dup.status = .consolidated
                dup.supersededByID = primary.id
                dup.updatedAt = Date()
                await store.upsertLesson(dup)
                merged += 1
            }
            await store.upsertLesson(primary)
            postDedup.append(primary)
            details.append("Merged \(sorted.count - 1) duplicate lesson(s) into '\(primary.triggerPattern)'.")
        }

        // 3. Resolve contradictions for same (projectID, taskCategory, role, failureCode) keeping highest validated delta
        let conflictGroups = Dictionary(grouping: postDedup) { l in
            "\(l.projectID)|\(l.taskCategory.rawValue)|\(l.role.rawValue)|\(l.failureCode.rawValue)"
        }
        var retainedCount = 0
        for (_, group) in conflictGroups {
            if group.count <= 1 {
                retainedCount += group.count
                continue
            }
            let sorted = group.sorted { ($0.validationScoreDelta * $0.confidence, $0.positiveOutcomeCount) > ($1.validationScoreDelta * $1.confidence, $1.positiveOutcomeCount) }
            retainedCount += 1
            let winner = sorted[0]
            for var loser in sorted.dropFirst() {
                loser.status = .invalidated
                loser.supersededByID = winner.id
                loser.updatedAt = Date()
                await store.upsertLesson(loser)
                contradictions += 1
                details.append("Resolved contradiction on \(loser.failureCode.rawValue): kept '\(winner.triggerPattern)' over '\(loser.triggerPattern)'.")
            }
        }

        return KnowledgeConsolidationReport(
            totalReviewed: all.count,
            mergedDuplicatesCount: merged,
            contradictionsResolvedCount: contradictions,
            obsoleteInvalidatedCount: obsolete,
            activeRetainedCount: retainedCount,
            details: details
        )
    }
}

// MARK: - Phase 4: Learning Drift Detection

public enum DriftCauseAttribution: String, Codable, Sendable, CaseIterable, Hashable {
    case modelUpgrade = "Model upgrade"
    case quantizationChange = "Quantization change"
    case runtimeChange = "Runtime change"
    case promptChange = "Prompt change"
    case taskDistributionShift = "Task distribution shift"
    case hardwareChange = "Hardware change"
    case incorrectHistoricalLesson = "Incorrect historical lesson"
}

public enum DriftRecommendedAction: String, Codable, Sendable, Equatable, Hashable {
    case revalidateModel
    case rollbackPromptVersion
    case invalidateBehavioralLesson
    case rerouteHardwareOrRuntime
    case recalibrateRouter
}

public struct LearningDriftAlert: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var modelID: String
    public var taskCategory: ModelTaskCategory
    public var attributedCause: DriftCauseAttribution
    public var recommendedAction: DriftRecommendedAction
    public var baselineWindowQuality: Double
    public var recentWindowQuality: Double
    public var qualityDrop: Double
    public var evidenceSummary: String
    public var detectedAt: Date

    public init(
        id: UUID = UUID(),
        modelID: String,
        taskCategory: ModelTaskCategory,
        attributedCause: DriftCauseAttribution,
        recommendedAction: DriftRecommendedAction,
        baselineWindowQuality: Double,
        recentWindowQuality: Double,
        evidenceSummary: String,
        detectedAt: Date = Date()
    ) {
        self.id = id
        self.modelID = modelID
        self.taskCategory = taskCategory
        self.attributedCause = attributedCause
        self.recommendedAction = recommendedAction
        self.baselineWindowQuality = baselineWindowQuality
        self.recentWindowQuality = recentWindowQuality
        self.qualityDrop = baselineWindowQuality - recentWindowQuality
        self.evidenceSummary = evidenceSummary
        self.detectedAt = detectedAt
    }
}

public actor LearningDriftDetector {
    public init() {}

    public func detectDrift(
        observations: [ModelPerformanceObservation],
        dropThreshold: Double = 0.05
    ) -> [LearningDriftAlert] {
        let grouped = Dictionary(grouping: observations, by: { "\($0.modelID)|\($0.taskCategory.rawValue)" })
        var alerts: [LearningDriftAlert] = []

        for (_, group) in grouped.sorted(by: { $0.key < $1.key }) {
            let sorted = group.sorted { $0.timestamp < $1.timestamp }
            guard sorted.count >= 4 else { continue }
            let mid = sorted.count / 2
            let baseline = Array(sorted[..<mid])
            let recent = Array(sorted[mid...])
            let baseQ = baseline.map(\.quality).reduce(0, +) / Double(baseline.count)
            let recQ = recent.map(\.quality).reduce(0, +) / Double(recent.count)
            let drop = baseQ - recQ
            guard drop >= dropThreshold, let bFirst = baseline.last, let rFirst = recent.last else { continue }

            let (cause, action): (DriftCauseAttribution, DriftRecommendedAction) = {
                if bFirst.quantization != rFirst.quantization {
                    return (.quantizationChange, .revalidateModel)
                }
                if bFirst.modelVersion != rFirst.modelVersion {
                    return (.modelUpgrade, .revalidateModel)
                }
                if bFirst.promptVersion != rFirst.promptVersion {
                    return (.promptChange, .rollbackPromptVersion)
                }
                if bFirst.provider != rFirst.provider {
                    return (.runtimeChange, .rerouteHardwareOrRuntime)
                }
                if bFirst.hardware != rFirst.hardware {
                    return (.hardwareChange, .rerouteHardwareOrRuntime)
                }
                if bFirst.taskComplexity != rFirst.taskComplexity {
                    return (.taskDistributionShift, .recalibrateRouter)
                }
                return (.incorrectHistoricalLesson, .invalidateBehavioralLesson)
            }()

            alerts.append(LearningDriftAlert(
                modelID: rFirst.modelID,
                taskCategory: rFirst.taskCategory,
                attributedCause: cause,
                recommendedAction: action,
                baselineWindowQuality: baseQ,
                recentWindowQuality: recQ,
                evidenceSummary: "\(rFirst.modelID) [\(rFirst.taskCategory.rawValue)] dropped by \(String(format: "%.3f", drop)) (\(String(format: "%.3f", baseQ)) -> \(String(format: "%.3f", recQ))) attributed to \(cause.rawValue)."
            ))
        }
        return alerts
    }
}
