import Foundation

// MARK: - Section 3: Nine Independent Policy Dimensions

public struct MissionPolicyDimensions: Codable, Sendable, Equatable {
    public var operatingMode: OperatingModeID
    public var autonomyLevel: AutonomyLevel
    public var orchestrationPattern: OrchestrationPatternKind
    public var resourceProfile: RoutingObjectiveProfile
    public var evaluationRubricID: String
    public var maxRepairRetries: Int
    public var learningGovernanceMode: LearningGovernanceMode
    public var isolatedWorktrees: Bool
    public var requireReleaseApproval: Bool

    public init(
        operatingMode: OperatingModeID = .selfImprovement,
        autonomyLevel: AutonomyLevel = .a4,
        orchestrationPattern: OrchestrationPatternKind = .plannerExecutorReviewer,
        resourceProfile: RoutingObjectiveProfile = .balanced,
        evaluationRubricID: String = "repository-quality-v1",
        maxRepairRetries: Int = 2,
        learningGovernanceMode: LearningGovernanceMode = .observeOnly,
        isolatedWorktrees: Bool = true,
        requireReleaseApproval: Bool = true
    ) {
        self.operatingMode = operatingMode
        self.autonomyLevel = autonomyLevel
        self.orchestrationPattern = orchestrationPattern
        self.resourceProfile = resourceProfile
        self.evaluationRubricID = evaluationRubricID
        self.maxRepairRetries = maxRepairRetries
        self.learningGovernanceMode = learningGovernanceMode
        self.isolatedWorktrees = isolatedWorktrees
        self.requireReleaseApproval = requireReleaseApproval
    }
}

// MARK: - Section 10 & 19: 14 Visual Node States & End-to-End Correlation Chain

public enum StudioVisualNodeState: String, Codable, Sendable, CaseIterable, Hashable {
    case draft
    case queued
    case waitingForDependency
    case waitingForResource
    case running
    case evaluating
    case improving
    case retrying
    case failed
    case degraded
    case quarantined
    case awaitingApproval
    case completed
    case cancelled
}

public struct ExecutionCorrelationChain: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var missionID: UUID
    public var workflowID: String
    public var taskID: String
    public var attemptID: UUID?
    public var modelInvocationID: UUID?
    public var evaluationID: UUID?
    public var artifactID: String?
    public var gitCommitSHA: String?
    public var policyObservationID: UUID?

    public init(
        id: UUID = UUID(),
        missionID: UUID,
        workflowID: String,
        taskID: String,
        attemptID: UUID? = nil,
        modelInvocationID: UUID? = nil,
        evaluationID: UUID? = nil,
        artifactID: String? = nil,
        gitCommitSHA: String? = nil,
        policyObservationID: UUID? = nil
    ) {
        self.id = id
        self.missionID = missionID
        self.workflowID = workflowID
        self.taskID = taskID
        self.attemptID = attemptID
        self.modelInvocationID = modelInvocationID
        self.evaluationID = evaluationID
        self.artifactID = artifactID
        self.gitCommitSHA = gitCommitSHA
        self.policyObservationID = policyObservationID
    }
}

// MARK: - Section 9: 14 Failure Categories & 10-Level Recovery Escalation Ladder

public enum StudioV2FailureCategory: String, Codable, Sendable, CaseIterable, Hashable {
    case model
    case runtime
    case hardware
    case network
    case provider
    case context
    case prompt
    case tool
    case evaluation
    case dependency
    case git
    case architecture
    case governance
    case unknown
}

public enum RecoveryEscalationLevel: Int, Codable, Sendable, CaseIterable, Comparable, Hashable {
    case level0RetryTransient = 0
    case level1RepairMalformedIO = 1
    case level2ReduceContextOrResources = 2
    case level3SubstituteModel = 3
    case level4SubstituteRuntime = 4
    case level5MigrateMachine = 5
    case level6SubstitutePattern = 6
    case level7ReDecomposeTask = 7
    case level8IndependentRootCauseDiagnosis = 8
    case level9EscalateToHumanReview = 9

    public static func < (lhs: RecoveryEscalationLevel, rhs: RecoveryEscalationLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var label: String {
        switch self {
        case .level0RetryTransient: "L0: Retry transient failure"
        case .level1RepairMalformedIO: "L1: Repair malformed I/O"
        case .level2ReduceContextOrResources: "L2: Reduce context/resources"
        case .level3SubstituteModel: "L3: Substitute model"
        case .level4SubstituteRuntime: "L4: Substitute inference runtime"
        case .level5MigrateMachine: "L5: Migrate to eligible machine"
        case .level6SubstitutePattern: "L6: Substitute orchestration pattern"
        case .level7ReDecomposeTask: "L7: Re-decompose task"
        case .level8IndependentRootCauseDiagnosis: "L8: Independent root-cause diagnosis"
        case .level9EscalateToHumanReview: "L9: Escalate to human review"
        }
    }
}

public struct DeadLetterTaskRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var missionID: UUID
    public var taskID: String
    public var category: StudioV2FailureCategory
    public var reason: String
    public var preservedArtifactIDs: [String]
    public var createdAt: Date
}

public struct EscalationDecision: Codable, Sendable, Equatable {
    public var taskID: String
    public var category: StudioV2FailureCategory
    public var level: RecoveryEscalationLevel
    public var branchPaused: Bool
    public var shouldRetry: Bool
    public var backoffSeconds: Double
    public var sentToDeadLetter: Bool
    public var rationale: String
}

public actor EscalationLadderCoordinator {
    private var failureHistoryByTask: [String: [(category: StudioV2FailureCategory, modelID: String, sharedContextKey: String)]] = [:]
    private var deadLetterQueue: [DeadLetterTaskRecord] = []

    public init() {}

    public func diagnoseAndEscalate(
        missionID: UUID,
        taskID: String,
        category: StudioV2FailureCategory,
        modelID: String,
        sharedContextKey: String,
        attemptNumber: Int,
        maxRetries: Int,
        hasUnverifiedExternalSideEffect: Bool,
        preservedSiblingArtifacts: [String] = []
    ) -> EscalationDecision {
        failureHistoryByTask[taskID, default: []].append((category, modelID, sharedContextKey))
        let history = failureHistoryByTask[taskID] ?? []
        let distinctModels = Set(history.map(\.modelID))

        // Do not automatically retry ambiguous external side effects unless outcome is verified.
        if hasUnverifiedExternalSideEffect {
            let dl = DeadLetterTaskRecord(
                id: UUID(), missionID: missionID, taskID: taskID, category: category,
                reason: "Blocked automatic retry of unverified external side effect.",
                preservedArtifactIDs: preservedSiblingArtifacts, createdAt: Date()
            )
            deadLetterQueue.append(dl)
            return EscalationDecision(
                taskID: taskID, category: category, level: .level9EscalateToHumanReview,
                branchPaused: true, shouldRetry: false, backoffSeconds: 0, sentToDeadLetter: true,
                rationale: "Unverified external side effect cannot be auto-retried; escalated to L9 human review."
            )
        }

        // Correlated multi-model failure detection: if >= 2 distinct models failed on the same task,
        // pause the branch and escalate to L6-L8 instead of invoking more models with identical instructions.
        if distinctModels.count >= 2 {
            let level: RecoveryEscalationLevel = (category == .architecture || category == .prompt)
                ? .level7ReDecomposeTask
                : (distinctModels.count >= 3 ? .level8IndependentRootCauseDiagnosis : .level6SubstitutePattern)
            return EscalationDecision(
                taskID: taskID, category: category, level: level,
                branchPaused: true, shouldRetry: false, backoffSeconds: 0, sentToDeadLetter: false,
                rationale: "Correlated failure across \(distinctModels.count) models on '\(sharedContextKey)'; paused branch and escalated to \(level.label)."
            )
        }

        if attemptNumber > maxRetries {
            let dl = DeadLetterTaskRecord(
                id: UUID(), missionID: missionID, taskID: taskID, category: category,
                reason: "Retry budget (\(maxRetries)) exhausted.",
                preservedArtifactIDs: preservedSiblingArtifacts, createdAt: Date()
            )
            deadLetterQueue.append(dl)
            return EscalationDecision(
                taskID: taskID, category: category, level: .level9EscalateToHumanReview,
                branchPaused: true, shouldRetry: false, backoffSeconds: 0, sentToDeadLetter: true,
                rationale: "Retry budget exhausted; routed to dead-letter queue while preserving \(preservedSiblingArtifacts.count) verified artifact(s)."
            )
        }

        let level: RecoveryEscalationLevel = switch category {
        case .network: .level0RetryTransient
        case .model: .level1RepairMalformedIO
        case .context: .level2ReduceContextOrResources
        case .provider: .level3SubstituteModel
        case .runtime: .level4SubstituteRuntime
        case .hardware: .level5MigrateMachine
        case .prompt: .level7ReDecomposeTask
        case .architecture: .level6SubstitutePattern
        case .evaluation, .tool, .dependency, .git, .unknown: .level8IndependentRootCauseDiagnosis
        case .governance: .level9EscalateToHumanReview
        }

        let jitter = Double((taskID.hashValue & 0x7) + 1) * 0.1
        let backoff = min(60.0, pow(2.0, Double(max(0, attemptNumber - 1))) + jitter)
        return EscalationDecision(
            taskID: taskID, category: category, level: level,
            branchPaused: level >= .level6SubstitutePattern,
            shouldRetry: level < .level9EscalateToHumanReview,
            backoffSeconds: backoff,
            sentToDeadLetter: false,
            rationale: "Diagnosed '\(category.rawValue)' -> \(level.label) (backoff \(String(format: "%.1fs", backoff)))."
        )
    }

    public func deadLetterTasks() -> [DeadLetterTaskRecord] { deadLetterQueue }
}

// MARK: - Section 16 & 17: Learning Governance, Policy Laboratory & Behavioral Memory

public enum LearningGovernanceMode: String, Codable, Sendable, CaseIterable, Hashable {
    case disabled
    case observeOnly = "observe_only"
    case recommend
    case experiment
    case shadow
    case approvedAdaptive = "approved_adaptive"
}

public struct ChampionChallengerExperiment: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var championPolicyID: String
    public var challengerPolicyID: String
    public var authorAgentID: String
    public var evaluatorAgentID: String
    public var applicableTaskCategories: [ModelTaskCategory]
    public var championScore: Double
    public var challengerScore: Double
    public var sampleSize: Int
    public var uncertainty: Double
    public var knownLimitations: String
    public var regressionPassed: Bool
    public var previousPolicyID: String
    public var rollbackProcedure: String
    public var approvedBy: String?
    public var promoted: Bool

    public init(
        id: UUID = UUID(),
        championPolicyID: String,
        challengerPolicyID: String,
        authorAgentID: String,
        evaluatorAgentID: String,
        applicableTaskCategories: [ModelTaskCategory],
        championScore: Double,
        challengerScore: Double,
        sampleSize: Int,
        uncertainty: Double,
        knownLimitations: String,
        regressionPassed: Bool,
        previousPolicyID: String,
        rollbackProcedure: String,
        approvedBy: String? = nil,
        promoted: Bool = false
    ) {
        self.id = id
        self.championPolicyID = championPolicyID
        self.challengerPolicyID = challengerPolicyID
        self.authorAgentID = authorAgentID
        self.evaluatorAgentID = evaluatorAgentID
        self.applicableTaskCategories = applicableTaskCategories
        self.championScore = championScore
        self.challengerScore = challengerScore
        self.sampleSize = sampleSize
        self.uncertainty = uncertainty
        self.knownLimitations = knownLimitations
        self.regressionPassed = regressionPassed
        self.previousPolicyID = previousPolicyID
        self.rollbackProcedure = rollbackProcedure
        self.approvedBy = approvedBy
        self.promoted = promoted
    }
}

public actor PolicyLaboratoryEngine {
    private var governanceMode: LearningGovernanceMode = .observeOnly
    private var activePolicyID: String = "policy.routing.default.v1"
    private var policyHistory: [String] = ["policy.routing.default.v1"]
    private var experiments: [ChampionChallengerExperiment] = []

    public init(initialMode: LearningGovernanceMode = .observeOnly) {
        self.governanceMode = initialMode
    }

    public func setGovernanceMode(_ mode: LearningGovernanceMode) {
        governanceMode = mode
    }

    public func currentGovernanceMode() -> LearningGovernanceMode { governanceMode }
    public func currentActivePolicyID() -> String { activePolicyID }

    public func evaluateAndPromote(
        _ exp: ChampionChallengerExperiment,
        minimumHoldoutSamples: Int = 5
    ) throws(FleetError) -> ChampionChallengerExperiment {
        guard governanceMode == .approvedAdaptive else {
            throw FleetError("Policy promotion blocked under '\(governanceMode.rawValue)' learning governance mode (requires 'approved_adaptive').")
        }
        guard exp.authorAgentID != exp.evaluatorAgentID else {
            throw FleetError("Circular self-validation rejected: authorAgentID '\(exp.authorAgentID)' cannot equal evaluatorAgentID.")
        }
        guard exp.sampleSize >= minimumHoldoutSamples else {
            throw FleetError("Overfitting protection: sampleSize \(exp.sampleSize) < required minimum \(minimumHoldoutSamples).")
        }
        guard exp.regressionPassed && exp.challengerScore > exp.championScore else {
            throw FleetError("Challenger '\(exp.challengerPolicyID)' did not beat champion '\(exp.championPolicyID)' with regressions clear.")
        }
        guard let approver = exp.approvedBy, !approver.isEmpty else {
            throw FleetError("Controlled promotion requires explicit human approver.")
        }
        var promotedExp = exp
        promotedExp.promoted = true
        activePolicyID = exp.challengerPolicyID
        policyHistory.append(activePolicyID)
        experiments.append(promotedExp)
        return promotedExp
    }

    public func rollbackToPreviousPolicy() throws(FleetError) -> String {
        guard policyHistory.count >= 2 else {
            throw FleetError("No previous policy available for rollback.")
        }
        policyHistory.removeLast()
        activePolicyID = policyHistory.last ?? "policy.routing.default.v1"
        return activePolicyID
    }

    public func allExperiments() -> [ChampionChallengerExperiment] { experiments }
}

public struct BehavioralMemoryLesson: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var projectID: String
    public var summary: String
    public var evidenceRef: String
    public var confidence: Double
    public var validationState: ValidationState
    public var allowCrossProjectTransfer: Bool
    public var expiresAt: Date

    public init(
        id: UUID = UUID(),
        projectID: String,
        summary: String,
        evidenceRef: String,
        confidence: Double,
        validationState: ValidationState,
        allowCrossProjectTransfer: Bool = false,
        expiresAt: Date = Date().addingTimeInterval(60 * 60 * 24 * 30)
    ) {
        self.id = id
        self.projectID = projectID
        self.summary = summary
        self.evidenceRef = evidenceRef
        self.confidence = confidence
        self.validationState = validationState
        self.allowCrossProjectTransfer = allowCrossProjectTransfer
        self.expiresAt = expiresAt
    }
}

public actor BehavioralMemoryStore {
    private var lessons: [BehavioralMemoryLesson] = []

    public init() {}

    public func store(_ lesson: BehavioralMemoryLesson) {
        lessons.append(lesson)
    }

    public func query(forProjectID targetProjectID: String, now: Date = Date()) -> [BehavioralMemoryLesson] {
        lessons.filter { lesson in
            guard lesson.expiresAt > now else { return false }
            guard lesson.validationState.isVerifiedPass else { return false }
            return lesson.projectID == targetProjectID || lesson.allowCrossProjectTransfer
        }
    }
}

// MARK: - Section 20: Concurrent Improvement Missions Coordinator

public struct ConcurrentMissionDescriptor: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var projectID: String
    public var objective: String
    public var fileOwnershipScope: Set<String>
    public var allocatedHardwareIDs: Set<String>
    public var parentExhaustedMissionID: UUID?

    public init(
        id: UUID = UUID(),
        projectID: String,
        objective: String,
        fileOwnershipScope: Set<String>,
        allocatedHardwareIDs: Set<String>,
        parentExhaustedMissionID: UUID? = nil
    ) {
        self.id = id
        self.projectID = projectID
        self.objective = objective
        self.fileOwnershipScope = fileOwnershipScope
        self.allocatedHardwareIDs = allocatedHardwareIDs
        self.parentExhaustedMissionID = parentExhaustedMissionID
    }
}

public struct ConcurrentAdmissionResult: Codable, Sendable, Equatable {
    public var admitted: Bool
    public var stagedBehindMissionID: UUID?
    public var reason: String
}

public actor ConcurrentMissionCoordinator {
    private var activeMissions: [UUID: ConcurrentMissionDescriptor] = [:]
    private var exhaustedMissionIDs: Set<UUID> = []

    public init() {}

    public func markBudgetExhausted(_ missionID: UUID) {
        exhaustedMissionIDs.insert(missionID)
        activeMissions.removeValue(forKey: missionID)
    }

    public func admit(_ mission: ConcurrentMissionDescriptor) throws(FleetError) -> ConcurrentAdmissionResult {
        if let parentID = mission.parentExhaustedMissionID, exhaustedMissionIDs.contains(parentID) {
            throw FleetError("Budget bypass blocked: cannot spawn replacement mission for exhausted mission '\(parentID)'.")
        }
        // Check for overlapping file ownership across active concurrent missions
        for (existingID, existing) in activeMissions where existing.projectID == mission.projectID {
            let overlap = existing.fileOwnershipScope.intersection(mission.fileOwnershipScope)
            if !overlap.isEmpty {
                return ConcurrentAdmissionResult(
                    admitted: false,
                    stagedBehindMissionID: existingID,
                    reason: "Staged behind mission '\(existingID)' due to overlapping file ownership: \(overlap.sorted().joined(separator: ", "))."
                )
            }
        }
        activeMissions[mission.id] = mission
        return ConcurrentAdmissionResult(admitted: true, stagedBehindMissionID: nil, reason: "Admitted concurrently.")
    }

    public func release(_ missionID: UUID) {
        activeMissions.removeValue(forKey: missionID)
    }

    public func activeCount() -> Int { activeMissions.count }
}

// MARK: - Section 21: Multi-Objective Pareto Optimizer

public struct MultiObjectiveCandidateScore: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var quality: Double
    public var latencySeconds: Double
    public var throughputTokensPerSec: Double
    public var costUSD: Double
    public var memoryMB: Double
    public var reliability: Double
    public var mandatoryRequirementsPassed: Bool

    public init(
        id: String,
        quality: Double,
        latencySeconds: Double,
        throughputTokensPerSec: Double,
        costUSD: Double,
        memoryMB: Double,
        reliability: Double,
        mandatoryRequirementsPassed: Bool
    ) {
        self.id = id
        self.quality = quality
        self.latencySeconds = latencySeconds
        self.throughputTokensPerSec = throughputTokensPerSec
        self.costUSD = costUSD
        self.memoryMB = memoryMB
        self.reliability = reliability
        self.mandatoryRequirementsPassed = mandatoryRequirementsPassed
    }
}

public struct MultiObjectiveOptimizationMetrics: Codable, Sendable, Equatable {
    public var qualityDelta: Double
    public var costPerImprovement: Double
    public var timePerImprovementSeconds: Double
    public var improvementVelocity: Double
}

public struct MultiObjectiveParetoOptimizer: Sendable {
    public init() {}

    /// Filters out candidates that fail mandatory constraints, then computes the non-dominated Pareto frontier
    /// (maximizing quality & reliability, minimizing latency & cost).
    public func paretoFrontier(from candidates: [MultiObjectiveCandidateScore]) -> [MultiObjectiveCandidateScore] {
        let eligible = candidates.filter(\.mandatoryRequirementsPassed)
        return eligible.filter { cand in
            let dominated = eligible.contains { other in
                guard other.id != cand.id else { return false }
                let betterOrEqualAll =
                    other.quality >= cand.quality &&
                    other.reliability >= cand.reliability &&
                    other.latencySeconds <= cand.latencySeconds &&
                    other.costUSD <= cand.costUSD
                let strictlyBetterOne =
                    other.quality > cand.quality ||
                    other.reliability > cand.reliability ||
                    other.latencySeconds < cand.latencySeconds ||
                    other.costUSD < cand.costUSD
                return betterOrEqualAll && strictlyBetterOne
            }
            return !dominated
        }
    }

    public func computeVelocity(
        baselineQuality: Double,
        finalQuality: Double,
        totalCostUSD: Double,
        totalDurationSeconds: Double
    ) -> MultiObjectiveOptimizationMetrics {
        let delta = max(0.0001, finalQuality - baselineQuality)
        let steps = max(1.0, delta * 100.0)
        return MultiObjectiveOptimizationMetrics(
            qualityDelta: finalQuality - baselineQuality,
            costPerImprovement: totalCostUSD / steps,
            timePerImprovementSeconds: totalDurationSeconds / steps,
            improvementVelocity: (finalQuality - baselineQuality) / max(0.1, totalDurationSeconds)
        )
    }
}
