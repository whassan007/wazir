import Foundation

// MARK: - Section 13: Improvement Strategy Registry (12 Strategies)

public enum ImprovementStrategyKind: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case targetedRepair
    case fullRegeneration
    case candidateCompetition
    case modelEscalation
    case modelDeEscalation
    case knowledgeEnrichment
    case promptOptimization
    case workflowRestructuring
    case reviewerSubstitution
    case regressionRecovery
    case resourceReallocation
    case humanEscalation

    public var id: String { rawValue }

    public var actionDescription: String {
        switch self {
        case .targetedRepair: "Fix only failed components"
        case .fullRegeneration: "Rebuild fundamentally flawed outputs"
        case .candidateCompetition: "Generate competing alternatives"
        case .modelEscalation: "Route difficult work to a stronger model"
        case .modelDeEscalation: "Route routine work to smaller models"
        case .knowledgeEnrichment: "Retrieve missing relevant context"
        case .promptOptimization: "Improve task instructions"
        case .workflowRestructuring: "Change decomposition or dependencies"
        case .reviewerSubstitution: "Change evaluator when justified"
        case .regressionRecovery: "Restore the best verified state"
        case .resourceReallocation: "Redistribute hardware and model capacity"
        case .humanEscalation: "Request resolution of blocked decisions"
        }
    }
}

public struct FailureSignature: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var code: String
    public var affectedComponent: String
    public var summary: String

    public init(id: String? = nil, code: String, affectedComponent: String, summary: String) {
        self.code = code
        self.affectedComponent = affectedComponent
        self.summary = summary
        self.id = id ?? "\(code)|\(affectedComponent)"
    }
}

public actor ImprovementStrategySelector {
    private var attemptedBySignature: [String: [ImprovementStrategyKind]] = [:]

    public init() {}

    /// Selects a repair strategy using the diagnosed failure signature and previously attempted strategies,
    /// preventing repeated identical failures.
    public func selectStrategy(for signature: FailureSignature) -> ImprovementStrategyKind {
        let tried = attemptedBySignature[signature.id] ?? []
        let ranked: [ImprovementStrategyKind] = switch signature.code.lowercased() {
        case let c where c.contains("regression"):
            [.regressionRecovery, .targetedRepair, .humanEscalation]
        case let c where c.contains("missing_context") || c.contains("knowledge"):
            [.knowledgeEnrichment, .promptOptimization, .modelEscalation]
        case let c where c.contains("oom") || c.contains("capacity") || c.contains("memory"):
            [.resourceReallocation, .modelDeEscalation, .workflowRestructuring]
        case let c where c.contains("reviewer") || c.contains("disagreement"):
            [.reviewerSubstitution, .candidateCompetition, .humanEscalation]
        case let c where c.contains("fundamental") || c.contains("flawed"):
            [.fullRegeneration, .candidateCompetition, .modelEscalation]
        case let c where c.contains("complexity") || c.contains("decomposition"):
            [.workflowRestructuring, .modelEscalation, .humanEscalation]
        case let c where c.contains("routine") || c.contains("latency"):
            [.modelDeEscalation, .promptOptimization, .resourceReallocation]
        default:
            [.targetedRepair, .promptOptimization, .modelEscalation, .candidateCompetition, .humanEscalation]
        }

        let pick = ranked.first { !tried.contains($0) } ?? .humanEscalation
        attemptedBySignature[signature.id, default: []].append(pick)
        return pick
    }

    public func attemptedStrategies(for signatureID: String) -> [ImprovementStrategyKind] {
        attemptedBySignature[signatureID] ?? []
    }
}

// MARK: - Section 9: L1, L2 & L3 Continuous Improvement

public struct ImprovementIterationRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var iteration: Int
    public var inputArtifactVersion: String
    public var candidateArtifactVersion: String
    public var rubricID: String
    public var rubricVersion: String
    public var qualityScore: Double?
    public var individualMetricScores: [String: Double]
    public var failedRequirements: [String]
    public var regressionDetected: Bool
    public var executionDurationSeconds: Double
    public var tokenConsumption: Int
    public var computeCostUSD: Double
    public var modelAssignments: [String: String]
    public var improvementDelta: Double
    public var accepted: Bool
    public var strategyApplied: ImprovementStrategyKind?
    public var timestamp: Date
}

public struct ArtifactLineageRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var artifactID: String
    public var parentArtifactID: String?
    public var missionID: UUID
    public var iteration: Int
    public var validatedScore: Double?
    public var isBestValidated: Bool
    public var createdAt: Date
}

public struct L1ImprovementResult: Codable, Sendable, Equatable {
    public var bestArtifactVersion: String
    public var bestScore: Double
    public var iterations: [ImprovementIterationRecord]
    public var lineage: [ArtifactLineageRecord]
    public var terminationCondition: ImprovementTerminationCondition
}

public actor WorkProductImprovementEngine {
    private let evaluator = EvaluationEngine()
    private var lineageHistory: [ArtifactLineageRecord] = []

    public init() {}

    /// Enforces rubric comparability before comparing baseline vs candidate scores (Section 12).
    public func verifyRubricComparable(baseline: EvaluationRubric, candidate: EvaluationRubric) throws(FleetError) {
        guard baseline.id == candidate.id && baseline.version == candidate.version else {
            throw FleetError("Incomparable rubrics: baseline '\(baseline.id)@\(baseline.version)' != candidate '\(candidate.id)@\(candidate.version)'.")
        }
    }

    public func runL1Loop(
        missionID: UUID,
        rubric: EvaluationRubric,
        targetScore: Double,
        maxIterations: Int,
        minMeaningfulImprovement: Double = 0.01,
        maxStagnantIterations: Int = 3,
        baselineArtifactVersion: String,
        baselineEvidence: [EvaluationEvidence],
        proposeCandidate: (Int, String) async throws -> (
            artifactVersion: String,
            evidence: [EvaluationEvidence],
            durationSeconds: Double,
            tokens: Int,
            costUSD: Double,
            models: [String: String],
            strategy: ImprovementStrategyKind?
        )
    ) async throws -> L1ImprovementResult {
        let baseReport = evaluator.evaluate(rubric: rubric, executionOutcome: .completed, evidence: baselineEvidence)
        let baseScore = baseReport.weightedScore ?? 0.0
        var bestVersion = baselineArtifactVersion
        var bestScore = baseReport.validationState.isVerifiedPass ? baseScore : -1.0
        var records: [ImprovementIterationRecord] = []
        var lineage: [ArtifactLineageRecord] = [
            ArtifactLineageRecord(id: UUID(), artifactID: baselineArtifactVersion, parentArtifactID: nil, missionID: missionID, iteration: 0, validatedScore: baseReport.weightedScore, isBestValidated: baseReport.validationState.isVerifiedPass, createdAt: Date())
        ]
        var stagnantCount = 0
        var termination: ImprovementTerminationCondition = .maxIterationsReached

        for iter in 1...max(1, maxIterations) {
            let prop = try await proposeCandidate(iter, bestVersion)
            let rep = evaluator.evaluate(rubric: rubric, executionOutcome: .completed, evidence: prop.evidence)
            let newScore = rep.weightedScore ?? -1.0
            let failedReqs: [String] = {
                if case .validatedFail(let reasons) = rep.validationState { return reasons }
                if case .unverified(let r) = rep.validationState { return [r] }
                return []
            }()

            let regressed = !rep.validationState.isVerifiedPass || (bestScore >= 0 && newScore + rubric.regressionThreshold < bestScore)
            let delta = bestScore >= 0 ? (newScore - bestScore) : newScore
            let accepted = rep.validationState.isVerifiedPass && !regressed && delta >= 0 && newScore > bestScore

            var metricScores: [String: Double] = [:]
            for ev in prop.evidence {
                if let s = ev.score { metricScores[ev.criterionID] = s }
            }

            let rec = ImprovementIterationRecord(
                id: UUID(),
                iteration: iter,
                inputArtifactVersion: bestVersion,
                candidateArtifactVersion: prop.artifactVersion,
                rubricID: rubric.id,
                rubricVersion: rubric.version,
                qualityScore: rep.weightedScore,
                individualMetricScores: metricScores,
                failedRequirements: failedReqs,
                regressionDetected: regressed,
                executionDurationSeconds: prop.durationSeconds,
                tokenConsumption: prop.tokens,
                computeCostUSD: prop.costUSD,
                modelAssignments: prop.models,
                improvementDelta: delta,
                accepted: accepted,
                strategyApplied: prop.strategy,
                timestamp: Date()
            )
            records.append(rec)

            let lin = ArtifactLineageRecord(
                id: UUID(),
                artifactID: prop.artifactVersion,
                parentArtifactID: bestVersion,
                missionID: missionID,
                iteration: iter,
                validatedScore: rep.weightedScore,
                isBestValidated: accepted,
                createdAt: Date()
            )
            lineage.append(lin)

            if accepted {
                bestVersion = prop.artifactVersion
                bestScore = newScore
                stagnantCount = delta < minMeaningfulImprovement ? stagnantCount + 1 : 0
                if bestScore >= targetScore {
                    termination = .targetQualityReached
                    break
                }
            } else {
                stagnantCount += 1
            }

            if stagnantCount >= maxStagnantIterations {
                termination = .belowConvergenceThreshold
                break
            }
        }

        lineageHistory.append(contentsOf: lineage)
        return L1ImprovementResult(
            bestArtifactVersion: bestVersion,
            bestScore: max(0, bestScore),
            iterations: records,
            lineage: lineage,
            terminationCondition: termination
        )
    }

    public func allLineage() -> [ArtifactLineageRecord] { lineageHistory }
}

// MARK: - L2: Orchestration Strategy Improvement

public struct OrchestrationStrategySpec: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var workerCount: Int
    public var taskGranularity: String
    public var pattern: OrchestrationPatternKind
    public var parallelism: Int
    public var maxRetries: Int

    public init(id: String, workerCount: Int, taskGranularity: String = "medium", pattern: OrchestrationPatternKind, parallelism: Int, maxRetries: Int = 2) {
        self.id = id
        self.workerCount = workerCount
        self.taskGranularity = taskGranularity
        self.pattern = pattern
        self.parallelism = parallelism
        self.maxRetries = maxRetries
    }
}

public struct StrategyBenchmarkMetrics: Codable, Sendable, Equatable {
    public var qualityScore: Double
    public var durationSeconds: Double
    public var tokenConsumption: Int
    public var agentCount: Int
    public var costUSD: Double

    public init(qualityScore: Double, durationSeconds: Double, tokenConsumption: Int, agentCount: Int, costUSD: Double) {
        self.qualityScore = qualityScore
        self.durationSeconds = durationSeconds
        self.tokenConsumption = tokenConsumption
        self.agentCount = agentCount
        self.costUSD = costUSD
    }
}

public struct L2StrategyComparisonResult: Codable, Sendable, Equatable {
    public var accepted: Bool
    public var rationale: String
    public var qualityDelta: Double
    public var latencyDeltaSeconds: Double
    public var tokenDelta: Int
}

public struct OrchestrationImprovementEngine: Sendable {
    public init() {}

    /// Evaluates candidate orchestration strategy against baseline under comparable workloads.
    /// Explicitly rejects token or agent-count inflation that does not yield measurable quality or latency gain.
    public func compare(
        baselineSpec: OrchestrationStrategySpec,
        baselineMetrics: StrategyBenchmarkMetrics,
        candidateSpec: OrchestrationStrategySpec,
        candidateMetrics: StrategyBenchmarkMetrics
    ) -> L2StrategyComparisonResult {
        let qDelta = candidateMetrics.qualityScore - baselineMetrics.qualityScore
        let lDelta = candidateMetrics.durationSeconds - baselineMetrics.durationSeconds
        let tDelta = candidateMetrics.tokenConsumption - baselineMetrics.tokenConsumption

        if candidateMetrics.qualityScore < baselineMetrics.qualityScore - 0.01 {
            return L2StrategyComparisonResult(accepted: false, rationale: "Rejected '\(candidateSpec.id)': quality regressed by \(String(format: "%.3f", -qDelta)).", qualityDelta: qDelta, latencyDeltaSeconds: lDelta, tokenDelta: tDelta)
        }
        let inflatedTokensOrAgents = (tDelta > 0 || candidateMetrics.agentCount > baselineMetrics.agentCount)
        let meaningfulGain = qDelta >= 0.02 || lDelta <= -2.0
        if inflatedTokensOrAgents && !meaningfulGain {
            return L2StrategyComparisonResult(accepted: false, rationale: "Rejected '\(candidateSpec.id)': increased token/agent consumption without meaningful quality or latency improvement.", qualityDelta: qDelta, latencyDeltaSeconds: lDelta, tokenDelta: tDelta)
        }
        return L2StrategyComparisonResult(accepted: true, rationale: "Accepted '\(candidateSpec.id)' over '\(baselineSpec.id)' (quality delta \(String(format: "+%.3f", qDelta))).", qualityDelta: qDelta, latencyDeltaSeconds: lDelta, tokenDelta: tDelta)
    }
}

// MARK: - L3: Persistent Learning Registry & 10-Stage Policy Promotion Lifecycle

public enum PolicyPromotionStage: String, Codable, Sendable, CaseIterable, Hashable {
    case observation
    case hypothesis
    case candidatePolicy
    case offlineEvaluation
    case holdoutEvaluation
    case shadowExecution
    case approval
    case promotion
    case monitoring
    case rollback
}

public struct LearningObservationRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var category: String
    public var summary: String
    public var evidenceRef: String
    public var isPositive: Bool
    public var timestamp: Date

    public init(id: UUID = UUID(), category: String, summary: String, evidenceRef: String, isPositive: Bool, timestamp: Date = Date()) {
        self.id = id
        self.category = category
        self.summary = summary
        self.evidenceRef = evidenceRef
        self.isPositive = isPositive
        self.timestamp = timestamp
    }
}

public struct PolicyCandidateRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var version: String
    public var title: String
    public var targetDomain: String
    public var modifiesSafetyOrPermissionsOrRubrics: Bool
    public var stage: PolicyPromotionStage
    public var offlineScore: Double?
    public var holdoutScore: Double?
    public var shadowScore: Double?
    public var approvedBy: String?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        version: String = "1.0.0",
        title: String,
        targetDomain: String,
        modifiesSafetyOrPermissionsOrRubrics: Bool = false,
        stage: PolicyPromotionStage = .observation,
        offlineScore: Double? = nil,
        holdoutScore: Double? = nil,
        shadowScore: Double? = nil,
        approvedBy: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.version = version
        self.title = title
        self.targetDomain = targetDomain
        self.modifiesSafetyOrPermissionsOrRubrics = modifiesSafetyOrPermissionsOrRubrics
        self.stage = stage
        self.offlineScore = offlineScore
        self.holdoutScore = holdoutScore
        self.shadowScore = shadowScore
        self.approvedBy = approvedBy
        self.createdAt = createdAt
    }
}

public actor PersistentLearningRegistry {
    private let storage: FleetStorage?
    private var observations: [LearningObservationRecord] = []
    private var candidates: [UUID: PolicyCandidateRecord] = [:]
    private var promotedPolicyIDs: [UUID] = []

    public init(storage: FleetStorage? = nil) {
        self.storage = storage
        if let storage {
            self.observations = (try? storage.loadAll(LearningObservationRecord.self, namespace: "learning_observations")) ?? []
            let savedCands = (try? storage.loadAll(PolicyCandidateRecord.self, namespace: "policy_candidates")) ?? []
            self.candidates = Dictionary(savedCands.map { ($0.id, $0) }, uniquingKeysWith: { a, b in
                a.createdAt >= b.createdAt ? a : b
            })
            self.promotedPolicyIDs = (try? storage.load([UUID].self, namespace: "promoted_policy_ids", id: "active")) ?? []
        }
    }

    public func recordObservation(_ obs: LearningObservationRecord) {
        observations.append(obs)
        try? storage?.save(obs, namespace: "learning_observations", id: obs.id.uuidString)
    }

    public func submitCandidate(_ candidate: PolicyCandidateRecord) throws(FleetError) -> PolicyCandidateRecord {
        if candidate.modifiesSafetyOrPermissionsOrRubrics {
            throw FleetError("Immutable governance barrier: Fleet cannot propose policy candidates that rewrite safety constraints, permissions, evaluation rubrics, or hard resource limits.")
        }
        candidates[candidate.id] = candidate
        try? storage?.save(candidate, namespace: "policy_candidates", id: candidate.id.uuidString)
        return candidate
    }

    public func advanceCandidate(_ id: UUID, to nextStage: PolicyPromotionStage, score: Double? = nil, approverID: String? = nil) throws(FleetError) -> PolicyCandidateRecord {
        guard var c = candidates[id] else { throw FleetError("Policy candidate \(id) not found.") }
        if c.modifiesSafetyOrPermissionsOrRubrics {
            throw FleetError("Cannot advance policy candidate that modifies immutable constraints.")
        }
        switch nextStage {
        case .offlineEvaluation:
            c.offlineScore = score
        case .holdoutEvaluation:
            guard c.offlineScore != nil else { throw FleetError("Holdout evaluation requires completed offlineEvaluation.") }
            c.holdoutScore = score
        case .shadowExecution:
            guard c.holdoutScore != nil else { throw FleetError("Shadow execution requires completed holdoutEvaluation.") }
            c.shadowScore = score
        case .approval:
            guard let approverID, !approverID.isEmpty else { throw FleetError("Approval stage requires an explicit approverID.") }
            c.approvedBy = approverID
        case .promotion:
            guard c.approvedBy != nil else { throw FleetError("Cannot promote policy candidate without prior human approval.") }
            if !promotedPolicyIDs.contains(c.id) { promotedPolicyIDs.append(c.id) }
        case .rollback:
            promotedPolicyIDs.removeAll { $0 == c.id }
        default:
            break
        }
        c.stage = nextStage
        candidates[id] = c
        try? storage?.save(c, namespace: "policy_candidates", id: c.id.uuidString)
        try? storage?.save(promotedPolicyIDs, namespace: "promoted_policy_ids", id: "active")
        return c
    }

    public func allObservations() -> [LearningObservationRecord] { observations }
    public func allCandidates() -> [PolicyCandidateRecord] { candidates.values.sorted { $0.createdAt < $1.createdAt } }
    public func activePromotedPolicyIDs() -> [UUID] { promotedPolicyIDs }
}

// MARK: - Section 10: Multidimensional Model Performance Intelligence

public enum ModelTaskCategory: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case planning
    case architecture
    case coding
    case debugging
    case refactoring
    case testing
    case codeReview
    case securityReview
    case mathematicalReasoning
    case research
    case summarization
    case dataExtraction
    case structuredOutput
    case visualAnalysis
    case creativeGeneration
    case evaluation
    case toolUsage
    case criticism
    case synthesis

    public var id: String { rawValue }
}

public struct ModelPerformanceObservation: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var projectID: String
    public var modelID: String
    public var modelVersion: String
    public var provider: String
    public var hardware: String
    public var quantization: String
    public var taskCategory: ModelTaskCategory
    public var taskComplexity: String
    public var contextLength: Int
    public var promptVersion: String
    public var orchestrationPattern: OrchestrationPatternKind
    public var evaluationVersion: String
    public var quality: Double
    public var correctness: Double
    public var reliability: Double
    public var latencySeconds: Double
    public var throughputTokensPerSec: Double
    public var costUSD: Double
    public var memoryBytes: Int64
    public var retryFrequency: Double
    public var humanCorrectionRate: Double
    public var sampleSize: Int
    public var statisticalUncertainty: Double
    public var isMeasured: Bool
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        projectID: String = "default",
        modelID: String,
        modelVersion: String = "latest",
        provider: String,
        hardware: String,
        quantization: String = "unknown",
        taskCategory: ModelTaskCategory,
        taskComplexity: String = "medium",
        contextLength: Int = 8192,
        promptVersion: String = "v1",
        orchestrationPattern: OrchestrationPatternKind = .plannerExecutorReviewer,
        evaluationVersion: String = "1.0.0",
        quality: Double,
        correctness: Double,
        reliability: Double,
        latencySeconds: Double,
        throughputTokensPerSec: Double,
        costUSD: Double,
        memoryBytes: Int64 = 0,
        retryFrequency: Double = 0,
        humanCorrectionRate: Double = 0,
        sampleSize: Int = 1,
        statisticalUncertainty: Double = 0.1,
        isMeasured: Bool = true,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.projectID = projectID
        self.modelID = modelID
        self.modelVersion = modelVersion
        self.provider = provider
        self.hardware = hardware
        self.quantization = quantization
        self.taskCategory = taskCategory
        self.taskComplexity = taskComplexity
        self.contextLength = contextLength
        self.promptVersion = promptVersion
        self.orchestrationPattern = orchestrationPattern
        self.evaluationVersion = evaluationVersion
        self.quality = quality
        self.correctness = correctness
        self.reliability = reliability
        self.latencySeconds = latencySeconds
        self.throughputTokensPerSec = throughputTokensPerSec
        self.costUSD = costUSD
        self.memoryBytes = memoryBytes
        self.retryFrequency = retryFrequency
        self.humanCorrectionRate = humanCorrectionRate
        self.sampleSize = sampleSize
        self.statisticalUncertainty = statisticalUncertainty
        self.isMeasured = isMeasured
        self.timestamp = timestamp
    }
}

public enum CapabilityConfidenceState: String, Codable, Sendable, Equatable {
    case measured
    case estimated
    case unknownOrLowConfidence
}

public struct CapabilityHeatmapCell: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(modelID)|\(taskCategory.rawValue)|\(hardware)" }
    public var modelID: String
    public var taskCategory: ModelTaskCategory
    public var hardware: String
    public var meanQuality: Double?
    public var meanReliability: Double?
    public var sampleSize: Int
    public var confidenceState: CapabilityConfidenceState
}

public actor ModelCapabilityRegistry {
    private let storage: FleetStorage?
    private var observations: [ModelPerformanceObservation] = []
    private var infrastructureIncidents: [ModelPerformanceObservation] = []
    private let minimumSampleSize: Int

    public init(minimumSampleSize: Int = 3, storage: FleetStorage? = nil) {
        self.minimumSampleSize = max(1, minimumSampleSize)
        self.storage = storage
        if let storage {
            self.observations = ((try? storage.loadAll(ModelPerformanceObservation.self, namespace: "model_performance_observations")) ?? [])
                .sorted { $0.timestamp < $1.timestamp }
            self.infrastructureIncidents = ((try? storage.loadAll(ModelPerformanceObservation.self, namespace: "infrastructure_failure_events")) ?? [])
                .sorted { $0.timestamp < $1.timestamp }
        }
    }

    public func record(_ obs: ModelPerformanceObservation) {
        observations.append(obs)
        try? storage?.save(obs, namespace: "model_performance_observations", id: obs.id.uuidString)
    }

    /// Records an execution observation while respecting failure attribution:
    /// infrastructure failures (e.g. offline host, OOM, expired auth) do NOT penalize intrinsic model quality.
    public func recordExecutionObservation(_ obs: ModelPerformanceObservation, penalizeIntrinsicModelQuality: Bool) {
        if penalizeIntrinsicModelQuality {
            record(obs)
        } else {
            infrastructureIncidents.append(obs)
            try? storage?.save(obs, namespace: "infrastructure_failure_events", id: obs.id.uuidString)
        }
    }

    public func learningCurve(for modelID: String, taskCategory: ModelTaskCategory? = nil, projectID: String? = nil) -> [Double] {
        observations
            .filter { obs in
                obs.modelID == modelID &&
                (taskCategory == nil || obs.taskCategory == taskCategory) &&
                (projectID == nil || obs.projectID == projectID)
            }
            .sorted { $0.timestamp < $1.timestamp }
            .map(\.quality)
    }

    public func allInfrastructureIncidents() -> [ModelPerformanceObservation] { infrastructureIncidents }

    public func heatmap(
        projectID: String? = nil,
        taskCategory: ModelTaskCategory? = nil,
        hardware: String? = nil,
        provider: String? = nil,
        since: Date? = nil
    ) -> [CapabilityHeatmapCell] {
        let filtered = observations.filter { obs in
            (projectID == nil || obs.projectID == projectID) &&
            (taskCategory == nil || obs.taskCategory == taskCategory) &&
            (hardware == nil || obs.hardware == hardware) &&
            (provider == nil || obs.provider == provider) &&
            (since == nil || obs.timestamp >= since!)
        }
        let grouped = Dictionary(grouping: filtered, by: { "\($0.modelID)|\($0.taskCategory.rawValue)|\($0.hardware)" })
        return grouped.values.compactMap { group -> CapabilityHeatmapCell? in
            guard let first = group.first else { return nil }
            let totalSamples = group.reduce(0) { $0 + $1.sampleSize }
            if totalSamples < minimumSampleSize {
                return CapabilityHeatmapCell(
                    modelID: first.modelID,
                    taskCategory: first.taskCategory,
                    hardware: first.hardware,
                    meanQuality: nil,
                    meanReliability: nil,
                    sampleSize: totalSamples,
                    confidenceState: .unknownOrLowConfidence
                )
            }
            let avgQ = group.reduce(0.0) { $0 + $1.quality * Double($1.sampleSize) } / Double(totalSamples)
            let avgR = group.reduce(0.0) { $0 + $1.reliability * Double($1.sampleSize) } / Double(totalSamples)
            let state: CapabilityConfidenceState = group.allSatisfy(\.isMeasured) ? .measured : .estimated
            return CapabilityHeatmapCell(
                modelID: first.modelID,
                taskCategory: first.taskCategory,
                hardware: first.hardware,
                meanQuality: avgQ,
                meanReliability: avgR,
                sampleSize: totalSamples,
                confidenceState: state
            )
        }.sorted { $0.id < $1.id }
    }

    public func allObservations() -> [ModelPerformanceObservation] { observations }
}

// MARK: - Section 11: Constrained Optimization Model Routing

public enum RoutingObjectiveProfile: String, Codable, Sendable, CaseIterable, Hashable {
    case maximumQuality
    case maximumThroughput
    case minimumCost
    case minimumLatency
    case localOnly
    case balanced
    case energyEfficient
    case highAssurance
}

public struct ModelRouteCandidate: Codable, Sendable, Equatable {
    public var modelID: String
    public var hostID: String
    public var provider: String
    public var isCloud: Bool
    public var isOnline: Bool
    public var isAuthorized: Bool
    public var isConfidentialityCompliant: Bool
    public var maxContextLength: Int
    public var requiredMemoryBytes: Int64
    public var availableMemoryBytes: Int64
    public var capabilities: Set<ModelCapability>
    public var expectedQuality: Double
    public var reliability: Double
    public var estimatedLatencySeconds: Double
    public var estimatedCostUSD: Double
    public var resourcePressure: Double
    public var sampleCount: Int
    public var uncertainty: Double

    public init(
        modelID: String, hostID: String, provider: String, isCloud: Bool, isOnline: Bool,
        isAuthorized: Bool = true, isConfidentialityCompliant: Bool = true, maxContextLength: Int = 32768,
        requiredMemoryBytes: Int64, availableMemoryBytes: Int64, capabilities: Set<ModelCapability>,
        expectedQuality: Double, reliability: Double, estimatedLatencySeconds: Double,
        estimatedCostUSD: Double, resourcePressure: Double, sampleCount: Int, uncertainty: Double
    ) {
        self.modelID = modelID
        self.hostID = hostID
        self.provider = provider
        self.isCloud = isCloud
        self.isOnline = isOnline
        self.isAuthorized = isAuthorized
        self.isConfidentialityCompliant = isConfidentialityCompliant
        self.maxContextLength = maxContextLength
        self.requiredMemoryBytes = requiredMemoryBytes
        self.availableMemoryBytes = availableMemoryBytes
        self.capabilities = capabilities
        self.expectedQuality = expectedQuality
        self.reliability = reliability
        self.estimatedLatencySeconds = estimatedLatencySeconds
        self.estimatedCostUSD = estimatedCostUSD
        self.resourcePressure = resourcePressure
        self.sampleCount = sampleCount
        self.uncertainty = uncertainty
    }
}

public struct ConstrainedRoutingOutcome: Codable, Sendable, Equatable {
    public var selected: ModelRouteCandidate?
    public var utilityScore: Double?
    public var rejectedReasons: [String: String]
    public var isExplorationPick: Bool
    public var rationale: String
}

public struct PredictionVsOutcomeRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var modelID: String
    public var hostID: String
    public var predictedQuality: Double
    public var actualQuality: Double
    public var predictedLatencySeconds: Double
    public var actualLatencySeconds: Double
    public var timestamp: Date
}

public actor ConstrainedModelRouter {
    private let storage: FleetStorage?
    private var calibrationLog: [PredictionVsOutcomeRecord] = []

    public init(storage: FleetStorage? = nil) {
        self.storage = storage
        if let storage {
            self.calibrationLog = ((try? storage.loadAll(PredictionVsOutcomeRecord.self, namespace: "routing_calibration_log")) ?? [])
                .sorted { $0.timestamp < $1.timestamp }
        }
    }

    public func route(
        candidates: [ModelRouteCandidate],
        profile: RoutingObjectiveProfile,
        requiredCapabilities: Set<ModelCapability>,
        requiredContextTokens: Int,
        maxCostUSD: Double,
        allowCloud: Bool,
        explorationBudgetFraction: Double = 0.0
    ) -> ConstrainedRoutingOutcome {
        var feasible: [ModelRouteCandidate] = []
        var rejected: [String: String] = [:]

        for c in candidates {
            let key = "\(c.modelID)@\(c.hostID)"
            if !c.isOnline { rejected[key] = "Provider/host offline"; continue }
            if !c.isAuthorized { rejected[key] = "Permission denied"; continue }
            if !c.isConfidentialityCompliant { rejected[key] = "Data confidentiality rule violated"; continue }
            if (profile == .localOnly || !allowCloud) && c.isCloud { rejected[key] = "Cloud execution not authorized"; continue }
            if !c.isCloud && c.requiredMemoryBytes > c.availableMemoryBytes {
                rejected[key] = "Insufficient hardware capacity (\(c.availableMemoryBytes) < \(c.requiredMemoryBytes) bytes)"; continue
            }
            if c.maxContextLength < requiredContextTokens {
                rejected[key] = "Context capacity \(c.maxContextLength) < required \(requiredContextTokens)"; continue
            }
            if c.estimatedCostUSD > maxCostUSD {
                rejected[key] = "Estimated cost $\(c.estimatedCostUSD) exceeds budget $\(maxCostUSD)"; continue
            }
            if !requiredCapabilities.isSubset(of: c.capabilities) {
                rejected[key] = "Missing required capabilities"; continue
            }
            feasible.append(c)
        }

        guard !feasible.isEmpty else {
            return ConstrainedRoutingOutcome(selected: nil, utilityScore: nil, rejectedReasons: rejected, isExplorationPick: false, rationale: "No candidate satisfied hard constraints.")
        }

        let maxLat = max(0.1, feasible.map(\.estimatedLatencySeconds).max() ?? 1.0)
        let maxCost = max(0.01, feasible.map(\.estimatedCostUSD).max() ?? 1.0)

        var scored: [(ModelRouteCandidate, Double, Bool)] = []
        for c in feasible {
            let deadlineSuitability = 1.0 - min(1.0, c.estimatedLatencySeconds / maxLat)
            let normCost = min(1.0, c.estimatedCostUSD / maxCost)
            let explorationBonus = (explorationBudgetFraction > 0 && c.sampleCount < 3) ? explorationBudgetFraction * 0.25 : 0.0

            let (wQ, wR, wD, wC, wP, wU): (Double, Double, Double, Double, Double, Double) = switch profile {
            case .maximumQuality: (1.5, 0.8, 0.2, 0.1, 0.1, 0.2)
            case .maximumThroughput, .minimumLatency: (0.6, 0.8, 1.5, 0.2, 0.5, 0.2)
            case .minimumCost, .energyEfficient: (0.7, 0.7, 0.3, 1.6, 0.8, 0.2)
            case .highAssurance: (1.2, 1.5, 0.3, 0.2, 0.2, 1.0)
            case .localOnly, .balanced: (1.0, 1.0, 0.6, 0.5, 0.4, 0.3)
            }

            let utility = (wQ * c.expectedQuality) + (wR * c.reliability) + (wD * deadlineSuitability)
                - (wC * normCost) - (wP * c.resourcePressure) - (wU * c.uncertainty) + explorationBonus
            scored.append((c, utility, explorationBonus > 0))
        }

        let winner = scored.max { $0.1 < $1.1 }!
        return ConstrainedRoutingOutcome(
            selected: winner.0,
            utilityScore: winner.1,
            rejectedReasons: rejected,
            isExplorationPick: winner.2,
            rationale: "Selected \(winner.0.modelID) @ \(winner.0.hostID) under '\(profile.rawValue)' profile (utility \(String(format: "%.3f", winner.1)))."
        )
    }

    public func recordOutcome(_ record: PredictionVsOutcomeRecord) {
        calibrationLog.append(record)
        try? storage?.save(record, namespace: "routing_calibration_log", id: record.id.uuidString)
    }

    public func calibrationHistory() -> [PredictionVsOutcomeRecord] { calibrationLog }

    /// Enriches route candidates with empirically measured observations from `ModelCapabilityRegistry`
    /// scoped to `projectID` and `taskCategory` before running constrained utility optimization.
    public func routeWithLearnedIntelligence(
        candidates: [ModelRouteCandidate],
        capabilityRegistry: ModelCapabilityRegistry,
        projectID: String,
        taskCategory: ModelTaskCategory,
        profile: RoutingObjectiveProfile,
        requiredCapabilities: Set<ModelCapability>,
        requiredContextTokens: Int,
        maxCostUSD: Double,
        allowCloud: Bool,
        explorationBudgetFraction: Double = 0.0
    ) async -> ConstrainedRoutingOutcome {
        let allObs = await capabilityRegistry.allObservations()
        let projectObs = allObs.filter { $0.projectID == projectID && $0.taskCategory == taskCategory }
        let enriched: [ModelRouteCandidate] = candidates.map { c in
            let matching = projectObs.filter { $0.modelID == c.modelID && $0.hardware == c.hostID }
            let fallbackMatching = matching.isEmpty ? projectObs.filter { $0.modelID == c.modelID } : matching
            guard !fallbackMatching.isEmpty else { return c }
            let n = fallbackMatching.count
            let meanQ = fallbackMatching.map(\.quality).reduce(0, +) / Double(n)
            let meanR = fallbackMatching.map(\.reliability).reduce(0, +) / Double(n)
            let meanLat = fallbackMatching.map(\.latencySeconds).reduce(0, +) / Double(n)
            let uncertainty = max(0.02, 0.35 / sqrt(Double(n)))
            var updated = c
            updated.expectedQuality = meanQ
            updated.reliability = meanR
            updated.estimatedLatencySeconds = meanLat
            updated.sampleCount = n
            updated.uncertainty = uncertainty
            return updated
        }
        return route(
            candidates: enriched,
            profile: profile,
            requiredCapabilities: requiredCapabilities,
            requiredContextTokens: requiredContextTokens,
            maxCostUSD: maxCostUSD,
            allowCloud: allowCloud,
            explorationBudgetFraction: explorationBudgetFraction
        )
    }
}
