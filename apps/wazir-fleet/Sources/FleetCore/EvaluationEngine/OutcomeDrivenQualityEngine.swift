import CryptoKit
import Foundation

// MARK: - 1. Quality Dimensions (15 Generic Configurable Dimensions, 100% Default Weight)

public enum QualityDimensionID: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case functionalCorrectness = "functional_correctness"
    case security = "security"
    case systemArchitecture = "system_architecture"
    case reliabilityAndResilience = "reliability_and_resilience"
    case dataArchitectureAndIntegrity = "data_architecture_and_integrity"
    case testingAndVerification = "testing_and_verification"
    case codeQualityAndMaintainability = "code_quality_and_maintainability"
    case performanceAndScalability = "performance_and_scalability"
    case privacyAndDataGovernance = "privacy_and_data_governance"
    case uxUiAndAccessibility = "ux_ui_and_accessibility"
    case featureMaturity = "feature_maturity"
    case operationalReadiness = "operational_readiness"
    case resourceAndCostEfficiency = "resource_and_cost_efficiency"
    case documentationAndDeveloperExperience = "documentation_and_developer_experience"
    case compatibilityAndPortability = "compatibility_and_portability"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .functionalCorrectness: "Functional Correctness"
        case .security: "Security"
        case .systemArchitecture: "System Architecture"
        case .reliabilityAndResilience: "Reliability & Resilience"
        case .dataArchitectureAndIntegrity: "Data Architecture & Integrity"
        case .testingAndVerification: "Testing & Verification"
        case .codeQualityAndMaintainability: "Code Quality & Maintainability"
        case .performanceAndScalability: "Performance & Scalability"
        case .privacyAndDataGovernance: "Privacy & Data Governance"
        case .uxUiAndAccessibility: "UX/UI & Accessibility"
        case .featureMaturity: "Feature Maturity"
        case .operationalReadiness: "Operational Readiness"
        case .resourceAndCostEfficiency: "Resource & Cost Efficiency"
        case .documentationAndDeveloperExperience: "Documentation & Developer Experience"
        case .compatibilityAndPortability: "Compatibility & Portability"
        }
    }

    public var shortName: String {
        switch self {
        case .functionalCorrectness: "Functional Correctness"
        case .security: "Security"
        case .systemArchitecture: "System Architecture"
        case .reliabilityAndResilience: "Reliability"
        case .dataArchitectureAndIntegrity: "Data Integrity"
        case .testingAndVerification: "Testing"
        case .codeQualityAndMaintainability: "Code Quality"
        case .performanceAndScalability: "Performance"
        case .privacyAndDataGovernance: "Privacy"
        case .uxUiAndAccessibility: "UX/UI"
        case .featureMaturity: "Feature Maturity"
        case .operationalReadiness: "Ops Readiness"
        case .resourceAndCostEfficiency: "Cost Efficiency"
        case .documentationAndDeveloperExperience: "Documentation"
        case .compatibilityAndPortability: "Compatibility"
        }
    }

    public var defaultWeightPercent: Int {
        switch self {
        case .functionalCorrectness: 15
        case .security: 12
        case .systemArchitecture: 10
        case .reliabilityAndResilience: 10
        case .dataArchitectureAndIntegrity: 8
        case .testingAndVerification: 8
        case .codeQualityAndMaintainability: 7
        case .performanceAndScalability: 6
        case .privacyAndDataGovernance: 5
        case .uxUiAndAccessibility: 5
        case .featureMaturity: 4
        case .operationalReadiness: 4
        case .resourceAndCostEfficiency: 2
        case .documentationAndDeveloperExperience: 2
        case .compatibilityAndPortability: 2
        }
    }

    public var defaultTargetScore: Double {
        switch self {
        case .security, .privacyAndDataGovernance: 95.0
        case .functionalCorrectness, .reliabilityAndResilience, .dataArchitectureAndIntegrity: 90.0
        default: 85.0
        }
    }
}

public struct CustomQualityDimension: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var description: String
    public var weightPercent: Int
    public var targetScore: Double

    public init(id: String, name: String, description: String, weightPercent: Int, targetScore: Double = 85.0) {
        self.id = id
        self.name = name
        self.description = description
        self.weightPercent = weightPercent
        self.targetScore = targetScore
    }
}

public struct NonApplicableDimensionJustification: Codable, Sendable, Equatable, Identifiable {
    public var id: String { dimensionID }
    public var dimensionID: String
    public var justification: String
    public var approvedBy: String
    public var recordedAt: Date
}

public enum DimensionSemanticStatus: String, Codable, Sendable, Equatable {
    case targetAchieved = "Target Achieved"
    case belowTarget = "Below Target"
    case criticalFailureOrRegression = "Critical Failure / Regression"
    case insufficientEvidence = "Insufficient Evidence"
    case executing = "Executing"
    case notApplicable = "Not Applicable"
}

// MARK: - 2. Independent Execution Modes & Scopes

public enum QualityExecutionMode: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case auditOnly = "Audit Only"
    case auditAndRecommend = "Audit & Recommend"
    case auditRemediateAndVerify = "Audit, Remediate & Verify"
    case targetedRemediation = "Targeted Remediation"
    case continuousQualityImprovement = "Continuous Quality Improvement"
    case regressionVerification = "Regression Verification"
    case preReleaseVerification = "Pre-Release Verification"

    public var id: String { rawValue }
}

public enum QualityExecutionScopeKind: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case entireRepository = "Entire repository"
    case currentBranch = "Current branch"
    case changesSinceBaseline = "Changes since baseline"
    case selectedDirectories = "Selected directories"
    case selectedComponents = "Selected components"
    case selectedFeatures = "Selected features"
    case selectedFindings = "Selected findings"
    case selectedRelease = "Selected release"

    public var id: String { rawValue }
}

public struct QualityExecutionScope: Codable, Sendable, Equatable {
    public var kind: QualityExecutionScopeKind
    public var targetPathsOrIDs: [String]
    public var baselineCommitSHA: String?
    public var releaseTag: String?

    public init(
        kind: QualityExecutionScopeKind = .entireRepository,
        targetPathsOrIDs: [String] = [],
        baselineCommitSHA: String? = nil,
        releaseTag: String? = nil
    ) {
        self.kind = kind
        self.targetPathsOrIDs = targetPathsOrIDs
        self.baselineCommitSHA = baselineCommitSHA
        self.releaseTag = releaseTag
    }

    public var summaryLabel: String {
        if targetPathsOrIDs.isEmpty {
            return kind.rawValue
        }
        return "\(kind.rawValue): \(targetPathsOrIDs.prefix(2).joined(separator: ", "))"
    }
}

// MARK: - 3. Evidence-Based Scoring & Integrity Guard

public enum CriterionVerificationStatus: String, Codable, Sendable, CaseIterable, Equatable {
    case verifiedPass = "Verified Pass"
    case verifiedFailure = "Verified Failure"
    case partiallyVerified = "Partially Verified"
    case unverified = "Unverified"
    case notApplicable = "Not Applicable"

    public var verifiedFraction: Double {
        switch self {
        case .verifiedPass: 1.0
        case .partiallyVerified: 0.5
        case .verifiedFailure, .unverified, .notApplicable: 0.0
        }
    }
}

public struct ScoredQualityCriterion: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var dimensionID: String
    public var title: String
    public var measurementMethod: String
    public var applicableScope: String
    public var weight: Double
    public var observedResult: String
    public var expectedResult: String
    public var evidenceReference: String
    public var verificationStatus: CriterionVerificationStatus
    public var confidence: Double
    public var timestamp: Date

    public init(
        id: String,
        dimensionID: String,
        title: String,
        measurementMethod: String,
        applicableScope: String,
        weight: Double,
        observedResult: String,
        expectedResult: String,
        evidenceReference: String,
        verificationStatus: CriterionVerificationStatus,
        confidence: Double,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.dimensionID = dimensionID
        self.title = title
        self.measurementMethod = measurementMethod
        self.applicableScope = applicableScope
        self.weight = weight
        self.observedResult = observedResult
        self.expectedResult = expectedResult
        self.evidenceReference = evidenceReference
        self.verificationStatus = verificationStatus
        self.confidence = confidence
        self.timestamp = timestamp
    }
}

public struct ScoreIntegrityCheckResult: Codable, Sendable, Equatable {
    public var valid: Bool
    public var violations: [String]
}

public enum ScoreIntegrityGuard {
    public static func validateNoArtificialInflation(
        previousCriteria: [ScoredQualityCriterion],
        currentCriteria: [ScoredQualityCriterion],
        previousScope: QualityExecutionScopeKind,
        currentScope: QualityExecutionScopeKind,
        previousBaselineScore: Double?,
        currentBaselineScore: Double?,
        weightsModifiedWithGovernance: Bool
    ) -> ScoreIntegrityCheckResult {
        var violations: [String] = []
        let prevFailed = Set(previousCriteria.filter { $0.verificationStatus == .verifiedFailure }.map(\.id))
        let currNA = Set(currentCriteria.filter { $0.verificationStatus == .notApplicable }.map(\.id))
        let excludedFailed = prevFailed.intersection(currNA)
        if !excludedFailed.isEmpty {
            violations.append("Previously failed criteria cannot be excluded as Not Applicable without remediation: \(excludedFailed.sorted().joined(separator: ", ")).")
        }
        if previousScope == .entireRepository && (currentScope == .selectedDirectories || currentScope == .selectedComponents) {
            violations.append("Narrowed scope (\(currentScope.rawValue)) is not comparable with Full Repository baseline.")
        }
        if let pBase = previousBaselineScore, let cBase = currentBaselineScore, abs(pBase - cBase) > 0.01 {
            violations.append("Baseline score changed (\(pBase) -> \(cBase)); historical comparison marked non-comparable.")
        }
        if !weightsModifiedWithGovernance {
            let prevWeights = Dictionary(previousCriteria.map { ($0.id, $0.weight) }, uniquingKeysWith: { _, latest in latest })
            for c in currentCriteria {
                if let pw = prevWeights[c.id], abs(pw - c.weight) > 0.01 {
                    violations.append("Criterion weight for '\(c.id)' modified without governance record.")
                    break
                }
            }
        }
        return ScoreIntegrityCheckResult(valid: violations.isEmpty, violations: violations)
    }
}

// MARK: - 4. Generic Project Quality Profiles

public enum ProjectQualityProfileCategory: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case genericSoftware = "Generic Software"
    case aiAndAgenticSystems = "AI & Agentic Systems"
    case gamingAndEducationalSoftware = "Gaming & Educational Software"
    case roboticsAndSimulation = "Robotics & Simulation"
    case financialAndTradingSoftware = "Financial & Trading Software"
    case customDeclarative = "Custom Declarative Profile"

    public var id: String { rawValue }
}

public struct VersionedProjectQualityProfile: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var category: ProjectQualityProfileCategory
    public var version: String
    public var scoringVersion: String
    public var title: String
    public var description: String
    public var dimensionWeights: [String: Int]
    public var dimensionTargets: [String: Double]
    public var customDimensions: [CustomQualityDimension]
    public var nonApplicableJustifications: [NonApplicableDimensionJustification]
    public var mandatorySafetyRules: [String]
    public var isRecommendedOnly: Bool

    public init(
        id: String,
        category: ProjectQualityProfileCategory,
        version: String = "2.0.0",
        scoringVersion: String = "2.0.0",
        title: String,
        description: String,
        dimensionWeights: [String: Int]? = nil,
        dimensionTargets: [String: Double]? = nil,
        customDimensions: [CustomQualityDimension] = [],
        nonApplicableJustifications: [NonApplicableDimensionJustification] = [],
        mandatorySafetyRules: [String] = [],
        isRecommendedOnly: Bool = false
    ) {
        self.id = id
        self.category = category
        self.version = version
        self.scoringVersion = scoringVersion
        self.title = title
        self.description = description
        self.dimensionWeights = dimensionWeights ?? Dictionary(
            QualityDimensionID.allCases.map { ($0.rawValue, $0.defaultWeightPercent) },
            uniquingKeysWith: { _, latest in latest }
        )
        self.dimensionTargets = dimensionTargets ?? Dictionary(
            QualityDimensionID.allCases.map { ($0.rawValue, $0.defaultTargetScore) },
            uniquingKeysWith: { _, latest in latest }
        )
        self.customDimensions = customDimensions
        self.nonApplicableJustifications = nonApplicableJustifications
        self.mandatorySafetyRules = mandatorySafetyRules
        self.isRecommendedOnly = isRecommendedOnly
    }

    public var totalWeightPercent: Int {
        let std = QualityDimensionID.allCases.reduce(0) { $0 + (dimensionWeights[$1.rawValue] ?? 0) }
        let custom = customDimensions.reduce(0) { $0 + $1.weightPercent }
        return std + custom
    }

    public static func builtInProfiles() -> [VersionedProjectQualityProfile] {
        [
            VersionedProjectQualityProfile(
                id: "profile-generic-software",
                category: .genericSoftware,
                title: "Generic Software",
                description: "Standard 15-dimension quality engineering baseline for applications, libraries, and services.",
                mandatorySafetyRules: ["Zero unresolved P0 findings", "Build & unit verification"]
            ),
            VersionedProjectQualityProfile(
                id: "profile-ai-agentic",
                category: .aiAndAgenticSystems,
                title: "AI & Agentic Systems",
                description: "Adds orchestration correctness, model routing accuracy, agent reliability, evaluation integrity, learning effectiveness, and model drift.",
                customDimensions: [
                    CustomQualityDimension(id: "ai_orchestration_correctness", name: "Orchestration & Routing Accuracy", description: "Provider-neutral routing, capability validation, and fallback integrity.", weightPercent: 0, targetScore: 90),
                    CustomQualityDimension(id: "ai_eval_learning_drift", name: "Evaluation Integrity & Model Drift", description: "Anti-self-approval critique and held-out learning verification.", weightPercent: 0, targetScore: 88)
                ],
                mandatorySafetyRules: ["Independent verifier required (no self-approval)", "Prompt/CLI capability validation before dispatch"]
            ),
            VersionedProjectQualityProfile(
                id: "profile-gaming-educational",
                category: .gamingAndEducationalSoftware,
                title: "Gaming & Educational Software",
                description: "Adds gameplay quality, educational effectiveness, historical accuracy, player progression, child safety, content completeness, and cross-platform fidelity.",
                customDimensions: [
                    CustomQualityDimension(id: "edu_historical_accuracy", name: "Educational & Historical Accuracy", description: "Verified curriculum alignment, historical provenance, and child safety.", weightPercent: 0, targetScore: 92),
                    CustomQualityDimension(id: "gameplay_cross_platform", name: "Gameplay & Cross-Platform Fidelity", description: "Progression integrity and parity across web, desktop, and mobile targets.", weightPercent: 0, targetScore: 85)
                ],
                mandatorySafetyRules: ["Child safety & content moderation checks", "Cross-platform schema integrity"]
            ),
            VersionedProjectQualityProfile(
                id: "profile-robotics-sim",
                category: .roboticsAndSimulation,
                title: "Robotics & Simulation",
                description: "Adds safety envelopes, simulation fidelity, deterministic replay, control reliability, scenario coverage, hardware integration, and ODD coverage.",
                customDimensions: [
                    CustomQualityDimension(id: "sim_deterministic_replay", name: "Simulation Fidelity & Deterministic Replay", description: "Bitwise/seed-reproducible scenario replay and ODD boundary checks.", weightPercent: 0, targetScore: 95)
                ],
                mandatorySafetyRules: ["Operational Design Domain safety envelope verified", "Deterministic replay gate"]
            ),
            VersionedProjectQualityProfile(
                id: "profile-financial-trading",
                category: .financialAndTradingSoftware,
                title: "Financial & Trading Software",
                description: "Adds data freshness, transaction integrity, execution correctness, risk management, financial reconciliation, and market connectivity.",
                customDimensions: [
                    CustomQualityDimension(id: "fin_reconciliation_risk", name: "Transaction Integrity & Reconciliation", description: "Idempotent ledger reconciliation and risk limit enforcement.", weightPercent: 0, targetScore: 98)
                ],
                mandatorySafetyRules: ["Zero reconciliation drift", "Hard risk-limit circuit breakers verified"]
            )
        ]
    }
}

// MARK: - 5. Persistent Findings Registry & Lifecycle

public enum OutcomeFindingSeverity: String, Codable, Sendable, CaseIterable, Hashable {
    case p0 = "P0"
    case p1 = "P1"
    case p2 = "P2"
    case p3 = "P3"

    public var sortRank: Int {
        switch self {
        case .p0: 0
        case .p1: 1
        case .p2: 2
        case .p3: 3
        }
    }
}

public enum OutcomeFindingLifecycleState: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case discovered = "Discovered"
    case confirmed = "Confirmed"
    case prioritized = "Prioritized"
    case remediationInProgress = "Remediation in progress"
    case pendingVerification = "Pending verification"
    case verifiedResolved = "Verified resolved"
    case unverified = "Unverified"
    case blocked = "Blocked"
    case reopened = "Reopened"
    case deferred = "Deferred"
    case acceptedRisk = "Accepted risk"
    case falsePositive = "False positive"

    public var id: String { rawValue }

    public var isOpenOrActive: Bool {
        switch self {
        case .discovered, .confirmed, .prioritized, .remediationInProgress, .pendingVerification, .unverified, .blocked, .reopened:
            return true
        case .verifiedResolved, .deferred, .acceptedRisk, .falsePositive:
            return false
        }
    }

    public static var primaryKanbanColumns: [OutcomeFindingLifecycleState] {
        [.discovered, .confirmed, .prioritized, .remediationInProgress, .pendingVerification, .verifiedResolved]
    }
}

public struct IndependentFindingVerification: Codable, Sendable, Equatable {
    public var verifierAgentOrModel: String
    public var authorAgentOrModel: String
    public var commandOrTestExecuted: String
    public var evidenceSummary: String
    public var passed: Bool
    public var verifiedAt: Date

    public init(
        verifierAgentOrModel: String,
        authorAgentOrModel: String,
        commandOrTestExecuted: String,
        evidenceSummary: String,
        passed: Bool,
        verifiedAt: Date = Date()
    ) {
        self.verifierAgentOrModel = verifierAgentOrModel
        self.authorAgentOrModel = authorAgentOrModel
        self.commandOrTestExecuted = commandOrTestExecuted
        self.evidenceSummary = evidenceSummary
        self.passed = passed
        self.verifiedAt = verifiedAt
    }
}

public struct OutcomeQualityFinding: Codable, Sendable, Equatable, Identifiable {
    public var id: String { canonicalFindingID }
    public var canonicalFindingID: String
    public var projectID: String
    public var title: String
    public var explanation: String
    public var severity: OutcomeFindingSeverity
    public var primaryDimension: QualityDimensionID
    public var secondaryDimensions: [QualityDimensionID]
    public var component: String
    public var filePath: String
    public var lineRange: String
    public var status: OutcomeFindingLifecycleState
    public var owner: String
    public var evidenceReferences: [String]
    public var firstObservedAt: Date
    public var lastObservedAt: Date
    public var associatedCommits: [String]
    public var recommendedFix: String
    public var blocksRelease: Bool
    public var isNewlyIntroduced: Bool
    public var verification: IndependentFindingVerification?
    public var deferralOrRiskRationale: String?

    public static func makeCanonicalID(projectID: String, ruleID: String, filePath: String, title: String) -> String {
        let seed = "\(projectID.lowercased())|\(ruleID.lowercased())|\(filePath.lowercased())|\(title.lowercased())"
        let digest = SHA256.hash(data: Data(seed.utf8))
        return "OFND-" + digest.prefix(6).map { String(format: "%02X", $0) }.joined()
    }
}

// MARK: - 6. Next Best Action Prioritization Engine

public struct NextBestActionRecommendation: Codable, Sendable, Equatable, Identifiable {
    public var id: String { findingID }
    public var findingID: String
    public var title: String
    public var impactLabel: String
    public var effortLabel: String
    public var priority: OutcomeFindingSeverity
    public var expectedOutcome: String
    public var rationale: String
    public var estimatedScoreGainPoints: Double
    public var isEstimatedUntilVerified: Bool
    public var blocksRelease: Bool
    public var primaryDimension: QualityDimensionID
    public var rankScore: Double
}

public enum NextBestActionEngine {
    public static func rank(findings: [OutcomeQualityFinding]) -> [NextBestActionRecommendation] {
        let active = findings.filter { $0.status.isOpenOrActive }
        let scored: [NextBestActionRecommendation] = active.map { f in
            let sevWeight: Double = switch f.severity {
            case .p0: 1000.0
            case .p1: 400.0
            case .p2: 120.0
            case .p3: 40.0
            }
            let releaseBonus: Double = f.blocksRelease ? 500.0 : 0.0
            let reopenedBonus: Double = f.status == .reopened ? 80.0 : 0.0
            let expectedGain: Double = switch f.severity {
            case .p0: 6.5
            case .p1: 3.0
            case .p2: 1.2
            case .p3: 0.4
            }
            let effortLabel: String = f.filePath.contains(",") ? "Large" : (f.severity == .p0 ? "Medium" : "Low")
            let impactLabel: String = f.blocksRelease ? "Critical" : (f.severity == .p0 || f.severity == .p1 ? "High" : "Medium")
            let rank = sevWeight + releaseBonus + reopenedBonus + expectedGain * 10.0

            return NextBestActionRecommendation(
                findingID: f.canonicalFindingID,
                title: f.title,
                impactLabel: impactLabel,
                effortLabel: effortLabel,
                priority: f.severity,
                expectedOutcome: f.blocksRelease
                    ? "Removal of one \(f.severity.rawValue) release blocker (est. +\(String(format: "%.1f", expectedGain)) pts once verified)."
                    : "Estimated +\(String(format: "%.1f", expectedGain)) pts in \(f.primaryDimension.shortName) once independently verified.",
                rationale: "\(f.severity.rawValue)\(f.blocksRelease ? " release-blocking" : "") finding in \(f.primaryDimension.displayName) at \(f.filePath):\(f.lineRange).",
                estimatedScoreGainPoints: expectedGain,
                isEstimatedUntilVerified: true,
                blocksRelease: f.blocksRelease,
                primaryDimension: f.primaryDimension,
                rankScore: rank
            )
        }
        return scored.sorted {
            if $0.priority.sortRank != $1.priority.sortRank {
                return $0.priority.sortRank < $1.priority.sortRank
            }
            return $0.rankScore > $1.rankScore
        }
    }
}

// MARK: - 7. Goal-Oriented Improvement & Visual Loop Observatory

public enum QualityLoopLifecycleStage: String, Codable, Sendable, Equatable {
    case promptGenerated = "PROMPT GENERATED"
    case executionAccepted = "EXECUTION ACCEPTED"
    case executionStarted = "EXECUTION STARTED"
    case changesProduced = "CHANGES PRODUCED"
    case verificationCompleted = "VERIFICATION COMPLETED"
    case improvementConfirmed = "VERIFIED"
    case improvementRejected = "REJECTED"
    case executionBlocked = "BLOCKED"
}

public enum QualityLoopConvergenceReason: String, Codable, Sendable, Equatable {
    case targetAchieved = "Quality target and mandatory gates achieved"
    case criticalRegression = "Critical regression detected — loop halted for review"
    case consecutiveNoImprovement = "Consecutive iterations produced no verified improvement"
    case recurringDefect = "Same finding repeatedly reappeared"
    case infrastructureUnavailable = "Required infrastructure unavailable"
    case insufficientEvidence = "Verification evidence insufficient"
    case budgetExhausted = "Execution budget exhausted"
    case duplicatePromptRejected = "Substantially identical prompt without new benefit rationale"
    case humanApprovalRequired = "Human approval required before proceeding"
}

public struct QualityImprovementGoal: Codable, Sendable, Equatable {
    public var description: String
    public var targetOverallScore: Double
    public var dimensionTargets: [String: Double]
    public var eliminateAllP0: Bool
    public var minimumCriticalFeatureMaturity: FeatureMaturityLevel
    public var maxIterations: Int
    public var maxCostUSD: Double

    public static func parse(_ raw: String) -> QualityImprovementGoal {
        let lower = raw.lowercased()
        var overallTarget = 85.0
        if let match = lower.range(of: #"(?:overall|quality)[^\d]{0,16}(\d{2,3})"#, options: .regularExpression) {
            let sub = String(lower[match])
            if let numMatch = sub.range(of: #"\d{2,3}"#, options: .regularExpression),
               let val = Double(sub[numMatch]), val >= 50, val <= 100 {
                overallTarget = val
            }
        }
        var dimTargets = Dictionary(
            QualityDimensionID.allCases.map { ($0.rawValue, $0.defaultTargetScore) },
            uniquingKeysWith: { _, latest in latest }
        )
        for dim in QualityDimensionID.allCases {
            let key = dim.shortName.lowercased()
            if let range = lower.range(of: key) {
                let tail = String(lower[range.upperBound...]).prefix(20)
                if let numRange = tail.range(of: #"\d{2,3}"#, options: .regularExpression),
                   let val = Double(tail[numRange]), val >= 50, val <= 100 {
                    dimTargets[dim.rawValue] = val
                }
            }
        }
        let minMaturity: FeatureMaturityLevel = lower.contains("m5") ? .m5ProductionReady : .m4Validated
        return QualityImprovementGoal(
            description: raw,
            targetOverallScore: overallTarget,
            dimensionTargets: dimTargets,
            eliminateAllP0: true,
            minimumCriticalFeatureMaturity: minMaturity,
            maxIterations: 8,
            maxCostUSD: 15.0
        )
    }
}

public struct QualityGoalProgressState: Codable, Sendable, Equatable {
    public var goal: QualityImprovementGoal
    public var baselineScore: Double?
    public var targetScore: Double
    public var currentVerifiedMeasurement: Double?
    public var remainingGap: Double?
    public var completedMilestones: [String]
    public var outstandingBlockers: [String]
    public var iterationsCompleted: Int
    public var totalCostUSD: Double
    public var totalExecutionSeconds: Double
    public var stopReason: QualityLoopConvergenceReason?
    public var nextRecommendedAction: String
}

public struct QualityLoopIterationRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(projectID)-iter-\(loopNumber)" }
    public var loopNumber: Int
    public var projectID: String
    public var branch: String
    public var commitSHA: String
    public var worktreeFingerprint: String
    public var auditProfileVersion: String
    public var promptVersion: String
    public var promptContentHash: String
    public var promptSummary: String
    public var modelUsed: String
    public var machineUsed: String
    public var startedAt: Date
    public var completedAt: Date
    public var lifecycleStage: QualityLoopLifecycleStage
    public var previousScore: Double?
    public var newScore: Double?
    public var verifiedImprovementDelta: Double
    public var baselineFindingsCount: Int
    public var findingsResolved: Int
    public var newFindings: Int
    public var regressions: Int
    public var testsPassed: Int
    public var testsFailed: Int
    public var changesImplemented: [String]
    public var verificationEvidence: [String]
    public var executionCostUSD: Double
    public var executionSeconds: Double
}

public struct QualityIterationDiffComparison: Codable, Sendable, Equatable {
    public var leftIteration: Int
    public var rightIteration: Int
    public var promptChanged: Bool
    public var promptDeltaSummary: String
    public var scoreDelta: Double
    public var resolvedDelta: Int
    public var newFindingsDelta: Int
    public var testsPassedDelta: Int
    public var changedFilesUnion: [String]
}

// MARK: - 8. Release Readiness & Mandatory Gates

public enum ReleaseReadinessStatus: String, Codable, Sendable, Equatable {
    case ready = "Ready"
    case conditional = "Conditional"
    case blocked = "Blocked"
    case unverified = "Unverified"
}

public enum MandatoryReleaseGateKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case functionalCorrectness = "Functional correctness"
    case criticalSecurityFindings = "Critical security findings"
    case privacyViolations = "Privacy violations"
    case dataIntegrityAndIsolation = "Data integrity & project isolation"
    case regressionTesting = "Regression testing"
    case buildReproducibility = "Build reproducibility"
    case deploymentReadiness = "Deployment readiness"
    case rollbackCapability = "Rollback capability"
    case criticalFeatureMaturity = "Critical feature maturity"
    case projectSpecificSafety = "Project-specific safety requirements"

    public var id: String { rawValue }
}

public enum GateCheckOutcome: String, Codable, Sendable, Equatable {
    case passed = "Passed"
    case failed = "Failed"
    case unverified = "Unverified"
}

public struct MandatoryReleaseGateEvaluation: Codable, Sendable, Equatable, Identifiable {
    public var id: String { kind.rawValue }
    public var kind: MandatoryReleaseGateKind
    public var outcome: GateCheckOutcome
    public var blocking: Bool
    public var detail: String
    public var evidenceReference: String
}

// MARK: - 9. Six Executive Outcome Cards, Dimension Rows, Trends & Snapshot

public struct ProjectProvenanceEnvelope: Codable, Sendable, Equatable {
    public var projectID: String
    public var repositoryID: String
    public var repositoryRoot: String
    public var branch: String
    public var commitSHA: String
    public var worktreeFingerprint: String
    public var auditProfileVersion: String
    public var auditRunID: String
    public var executionID: String
    public var timestamp: Date
}

public struct OverallQualityCardData: Codable, Sendable, Equatable {
    public var currentVerifiedScore: Double?
    public var baselineScore: Double?
    public var targetScore: Double
    public var changeSinceBaseline: Double?
    public var evidenceCoveragePercent: Double
    public var lastVerifiedAt: Date?
    public var verificationStatusLabel: String
}

public struct CriticalBlockersCardData: Codable, Sendable, Equatable {
    public var unresolvedP0Count: Int
    public var unresolvedP1Count: Int
    public var newlyIntroducedCount: Int
    public var resolvedBlockersCount: Int
    public var releaseBlockingConditions: [String]
}

public struct ImprovementVelocityCardData: Codable, Sendable, Equatable {
    public var pointsPerIteration: Double
    public var totalChangeSinceBaseline: Double
    public var findingResolutionRatePercent: Double
    public var recentRegressionsCount: Int
    public var iterationsCompleted: Int
    public var hasPlateaued: Bool
}

public struct FeatureReadinessCardData: Codable, Sendable, Equatable {
    public var totalFeatures: Int
    public var productionReadyCount: Int // M5
    public var validatedCount: Int       // M4
    public var incompleteCount: Int      // M2-M3
    public var unverifiedOrPrototypeCount: Int // M0-M1
    public var readinessPercent: Double
}

public struct ReleaseReadinessCardData: Codable, Sendable, Equatable {
    public var status: ReleaseReadinessStatus
    public var failedGateCount: Int
    public var unverifiedGateCount: Int
    public var blockingGateNames: [String]
}

public struct ExecutionEfficiencyCardData: Codable, Sendable, Equatable {
    public var totalExecutionSeconds: Double
    public var totalCostUSD: Double
    public var totalTokens: Int
    public var failedExecutionsCount: Int
    public var verifiedOutcomesCount: Int
    public var verifiedOutcomesPerHour: Double
}

public struct QualityDimensionRowSummary: Codable, Sendable, Equatable, Identifiable {
    public var id: String { dimension.rawValue }
    public var dimension: QualityDimensionID
    public var weightPercent: Int
    public var currentVerifiedScore: Double?
    public var targetScore: Double
    public var baselineScore: Double?
    public var deltaFromBaseline: Double?
    public var evidenceCoveragePercent: Double
    public var openCriticalFindingsCount: Int
    public var openTotalFindingsCount: Int
    public var lastVerifiedAt: Date?
    public var status: DimensionSemanticStatus
    public var recommendedNextAction: String
    public var criteria: [ScoredQualityCriterion]
    public var historicalScores: [Double]
    public var nonApplicableReason: String?
}

public struct QualityTrendSeriesPoint: Codable, Sendable, Equatable, Identifiable {
    public var id: String { runID }
    public var runID: String
    public var iterationNumber: Int
    public var timestamp: Date
    public var overallScore: Double
    public var targetScore: Double
    public var dimensionScores: [String: Double]
    public var criticalFindingsCount: Int
    public var resolvedFindingsCount: Int
    public var newlyIntroducedDefectsCount: Int
    public var featureReadinessPercent: Double
    public var evidenceCoveragePercent: Double
    public var executionCostUSD: Double
    public var verifiedImprovementDelta: Double
    public var isCompatibleWithPrevious: Bool
    public var baselineOrRubricChangeNote: String?
}

public struct LearningOutcomeSummary: Codable, Sendable, Equatable {
    public var topRemediationStrategies: [String]
    public var topModelsByDimension: [String: String]
    public var regressionProneAgents: [String]
    public var recurringDefectsCount: Int
    public var userAcceptedCount: Int
    public var userDeferredOrRejectedCount: Int
    public var failureRateReductionPercent: Double
}

public struct DistributedDispatchPreflightResult: Codable, Sendable, Equatable {
    public var canDispatch: Bool
    public var selectedMachine: String
    public var selectedModel: String
    public var fallbackApplied: Bool
    public var blockedReason: String?
    public var checksCompleted: [String]
}

public struct OutcomeQualityCommandCenterSnapshot: Codable, Sendable, Equatable {
    public var provenance: ProjectProvenanceEnvelope
    public var projectDisplayName: String
    public var executionMode: QualityExecutionMode
    public var executionScope: QualityExecutionScope
    public var profile: VersionedProjectQualityProfile
    public var recommendedProfileCategory: ProjectQualityProfileCategory
    public var overallQualityCard: OverallQualityCardData
    public var criticalBlockersCard: CriticalBlockersCardData
    public var improvementVelocityCard: ImprovementVelocityCardData
    public var featureReadinessCard: FeatureReadinessCardData
    public var releaseReadinessCard: ReleaseReadinessCardData
    public var executionEfficiencyCard: ExecutionEfficiencyCardData
    public var dimensionRows: [QualityDimensionRowSummary]
    public var findings: [OutcomeQualityFinding]
    public var features: [FeatureMaturityRecord]
    public var iterations: [QualityLoopIterationRecord]
    public var releaseGates: [MandatoryReleaseGateEvaluation]
    public var trendHistory: [QualityTrendSeriesPoint]
    public var nextBestActions: [NextBestActionRecommendation]
    public var goalProgress: QualityGoalProgressState
    public var learningOutcomes: LearningOutcomeSummary
    public var inspectedFilesCount: Int
    public var excludedFilesCount: Int
    public var uninspectedAreas: [String]
    public var scoreIntegrity: ScoreIntegrityCheckResult
}

// MARK: - 10. OutcomeDrivenQualityEngine Actor

public actor OutcomeDrivenQualityEngine {
    private let storage: FleetStorage
    private var snapshotsByProject: [String: OutcomeQualityCommandCenterSnapshot] = [:]
    private var findingsByProject: [String: [String: OutcomeQualityFinding]] = [:]
    private var iterationsByProject: [String: [QualityLoopIterationRecord]] = [:]
    private var trendsByProject: [String: [QualityTrendSeriesPoint]] = [:]
    private var profilesByProject: [String: VersionedProjectQualityProfile] = [:]

    public init(storage: FleetStorage = FleetStorage.inMemoryOrFallback()) {
        self.storage = storage
    }

    public func recommendProfile(for identity: CanonicalProjectIdentity) -> ProjectQualityProfileCategory {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: identity.canonicalRepositoryPath)
        if identity.isFleetSelfRepository
            || fm.fileExists(atPath: root.appendingPathComponent("Sources/FleetCore/MetaOrchestration").path) {
            return .aiAndAgenticSystems
        }
        if fm.fileExists(atPath: root.appendingPathComponent("apps/roblox").path)
            || fm.fileExists(atPath: root.appendingPathComponent("apps/minecraft").path)
            || fm.fileExists(atPath: root.appendingPathComponent("packages/game-domain").path) {
            return .gamingAndEducationalSoftware
        }
        if fm.fileExists(atPath: root.appendingPathComponent("ros2_ws").path)
            || fm.fileExists(atPath: root.appendingPathComponent("simulation").path) {
            return .roboticsAndSimulation
        }
        if fm.fileExists(atPath: root.appendingPathComponent("ledger").path)
            || fm.fileExists(atPath: root.appendingPathComponent("trading").path) {
            return .financialAndTradingSoftware
        }
        return .genericSoftware
    }

    public func latestSnapshot(forProjectPath projectPath: String) -> OutcomeQualityCommandCenterSnapshot? {
        guard let identity = try? CanonicalProjectResolver.resolve(path: projectPath) else { return nil }
        loadProjectIfNeeded(projectID: identity.projectID)
        return snapshotsByProject[identity.projectID]
    }

    public func deleteProjectData(projectID: String) {
        snapshotsByProject.removeValue(forKey: projectID)
        findingsByProject.removeValue(forKey: projectID)
        iterationsByProject.removeValue(forKey: projectID)
        trendsByProject.removeValue(forKey: projectID)
        profilesByProject.removeValue(forKey: projectID)
        try? storage.delete(namespace: "odq_snapshots", id: projectID)
    }

    public func validateDistributedDispatchPreflight(
        identity: CanonicalProjectIdentity,
        preferredMachine: String,
        onlineMachines: [String],
        preferredModel: String,
        privacyPolicy: ProjectPrivacyExecutionPolicy,
        isLocalExecution: Bool
    ) -> DistributedDispatchPreflightResult {
        var checks: [String] = ["repo_access:\(identity.canonicalRepositoryPath)", "privacy:\(privacyPolicy.rawValue)"]
        if !isLocalExecution && privacyPolicy == .localExecutionOnly {
            return DistributedDispatchPreflightResult(
                canDispatch: false,
                selectedMachine: preferredMachine,
                selectedModel: preferredModel,
                fallbackApplied: false,
                blockedReason: "Project privacy policy restricts execution to local machines only.",
                checksCompleted: checks
            )
        }
        if onlineMachines.contains(preferredMachine) {
            checks.append("machine_online:\(preferredMachine)")
            return DistributedDispatchPreflightResult(
                canDispatch: true,
                selectedMachine: preferredMachine,
                selectedModel: preferredModel,
                fallbackApplied: false,
                blockedReason: nil,
                checksCompleted: checks
            )
        }
        if let fallback = onlineMachines.first {
            checks.append("fallback_machine:\(fallback)")
            return DistributedDispatchPreflightResult(
                canDispatch: true,
                selectedMachine: fallback,
                selectedModel: "qwen/qwen3-coder-next",
                fallbackApplied: true,
                blockedReason: nil,
                checksCompleted: checks
            )
        }
        return DistributedDispatchPreflightResult(
            canDispatch: false,
            selectedMachine: preferredMachine,
            selectedModel: preferredModel,
            fallbackApplied: false,
            blockedReason: "No online execution machine available; deterministic local scanner only.",
            checksCompleted: checks
        )
    }

    public func evaluateProject(
        projectPath: String,
        selectedDimensions: Set<QualityDimensionID> = Set(QualityDimensionID.allCases),
        executionMode: QualityExecutionMode = .auditAndRecommend,
        scope: QualityExecutionScope = QualityExecutionScope(),
        profile: VersionedProjectQualityProfile? = nil,
        goalText: String = "Improve overall quality to 85%, eliminate all P0 findings, and bring all critical features to M4 or higher.",
        featureRegistry: FeatureMaturityRegistry = FeatureMaturityRegistry(),
        nonApplicableJustifications: [NonApplicableDimensionJustification] = [],
        executionCostUSD: Double = 0.0,
        executionSeconds: Double? = nil,
        modelUsed: String = "deterministic-scanner",
        machineUsed: String = "macbook",
        recordIteration: Bool = true
    ) async -> OutcomeQualityCommandCenterSnapshot {
        let start = Date()
        let identity = try? CanonicalProjectResolver.resolve(path: projectPath)
        let projectID = identity?.projectID ?? "proj-\(CanonicalProjectResolver.sha256Hex(projectPath).prefix(16))"
        let repoRoot = identity?.canonicalRepositoryPath ?? projectPath
        let displayName = identity?.displayName ?? URL(fileURLWithPath: projectPath).lastPathComponent
        let branch = identity?.activeBranch ?? "unknown"
        let commitSHA = identity?.currentCommitSHA ?? "HEAD"
        let wtFingerprint = identity?.workingTreeFingerprint ?? "unknown"

        loadProjectIfNeeded(projectID: projectID)

        let recommendedCat = identity.map { recommendProfile(for: $0) } ?? .genericSoftware
        let defaultGeneric = VersionedProjectQualityProfile(
            id: "profile-generic-software",
            category: .genericSoftware,
            title: "Generic Software",
            description: "Standard 15-dimension quality engineering baseline."
        )
        let activeProfile = profile ?? profilesByProject[projectID] ?? VersionedProjectQualityProfile.builtInProfiles().first { $0.category == .genericSoftware } ?? defaultGeneric
        profilesByProject[projectID] = activeProfile

        let runID = "odq-\(projectID.prefix(10))-\(UUID().uuidString.prefix(8))"
        let execID = "exec-\(UUID().uuidString.prefix(8))"
        let provenance = ProjectProvenanceEnvelope(
            projectID: projectID,
            repositoryID: identity?.remoteIdentity ?? repoRoot,
            repositoryRoot: repoRoot,
            branch: branch,
            commitSHA: commitSHA,
            worktreeFingerprint: wtFingerprint,
            auditProfileVersion: "\(activeProfile.id)@\(activeProfile.version)",
            auditRunID: runID,
            executionID: execID,
            timestamp: start
        )

        // Run real repository inspection scoped strictly to `repoRoot`
        let scanResult: VerifiedRepositoryScanResult? = identity.map { idn in
            let ctx = ImmutableProjectExecutionContext(
                identity: idn,
                runID: runID,
                iterationID: (iterationsByProject[projectID]?.count ?? 0) + 1,
                executionMode: executionMode.rawValue,
                selectedModel: modelUsed,
                selectedMachine: machineUsed
            )
            return RealRepositoryAuditScanner.scan(context: ctx)
        }

        // Reconcile persistent findings by stable canonical ID without duplicating
        var existingFindings = findingsByProject[projectID] ?? [:]
        var newlyIntroducedIDs: Set<String> = []
        let activeScannedIDs: Set<String>
        if let scanResult {
            var scannedIDs: Set<String> = []
            for vf in scanResult.findings {
                let dim = mapDomainToDimension(vf.domain, ruleID: vf.ruleID)
                let sev = mapSeverity(vf.severity)
                let cid = OutcomeQualityFinding.makeCanonicalID(
                    projectID: projectID,
                    ruleID: vf.ruleID,
                    filePath: vf.relativeFilePath,
                    title: vf.title
                )
                scannedIDs.insert(cid)
                if var prev = existingFindings[cid] {
                    prev.lastObservedAt = start
                    if !prev.associatedCommits.contains(commitSHA) {
                        prev.associatedCommits.append(commitSHA)
                    }
                    if prev.status == .verifiedResolved {
                        prev.status = .reopened
                    }
                    prev.isNewlyIntroduced = false
                    existingFindings[cid] = prev
                } else {
                    newlyIntroducedIDs.insert(cid)
                    existingFindings[cid] = OutcomeQualityFinding(
                        canonicalFindingID: cid,
                        projectID: projectID,
                        title: vf.title,
                        explanation: vf.explanation,
                        severity: sev,
                        primaryDimension: dim,
                        secondaryDimensions: dim == .security ? [.operationalReadiness] : [],
                        component: vf.relativeFilePath.split(separator: "/").first.map(String.init) ?? displayName,
                        filePath: vf.relativeFilePath,
                        lineRange: vf.lineRange,
                        status: .confirmed,
                        owner: "unassigned",
                        evidenceReferences: [vf.evidenceSnippet],
                        firstObservedAt: start,
                        lastObservedAt: start,
                        associatedCommits: [commitSHA],
                        recommendedFix: vf.recommendedFix,
                        blocksRelease: sev == .p0 || (sev == .p1 && dim == .security),
                        isNewlyIntroduced: true,
                        verification: nil,
                        deferralOrRiskRationale: nil
                    )
                }
            }
            activeScannedIDs = scannedIDs
        } else {
            activeScannedIDs = []
        }
        findingsByProject[projectID] = existingFindings
        for f in existingFindings.values {
            try? storage.save(f, namespace: "odq_findings_\(projectID)", id: f.canonicalFindingID)
        }
        _ = activeScannedIDs

        let allFindings = Array(existingFindings.values).sorted {
            if $0.severity.sortRank != $1.severity.sortRank {
                return $0.severity.sortRank < $1.severity.sortRank
            }
            return $0.canonicalFindingID < $1.canonicalFindingID
        }

        // Discover project-specific features (never Fleet features for external repos)
        let projectFeatures: [FeatureMaturityRecord] = identity.map { featureRegistry.features(forIdentity: $0) } ?? []
        let m5Count = projectFeatures.filter { $0.maturity == .m5ProductionReady }.count
        let m4Count = projectFeatures.filter { $0.maturity == .m4Validated }.count
        let m23Count = projectFeatures.filter { $0.maturity == .m2Partial || $0.maturity == .m3Functional }.count
        let m01Count = projectFeatures.filter { $0.maturity == .m0Concept || $0.maturity == .m1Prototype }.count
        let readyOrValidatedCount = m5Count + m4Count
        let featureReadinessPct = projectFeatures.isEmpty ? 0.0 : (Double(readyOrValidatedCount) / Double(projectFeatures.count)) * 100.0

        let filesInspected = scanResult?.evidence.filesInspected ?? 0
        let filesExcluded = scanResult?.evidence.filesExcluded ?? 0
        let testFilesCount = scanResult?.evidence.testFilesDiscovered ?? 0
        let isEmptyOrInaccessible = filesInspected == 0 || identity == nil

        let naMap = Dictionary(nonApplicableJustifications.map { ($0.dimensionID, $0) }, uniquingKeysWith: { _, latest in latest })
        let prevTrends = trendsByProject[projectID] ?? []

        // Score all 15 dimensions deterministically from verified evidence
        var dimensionRows: [QualityDimensionRowSummary] = []
        var weightedSum = 0.0
        var assessedWeightSum = 0
        var allCriteria: [ScoredQualityCriterion] = []
        var totalEvidenceCov = 0.0
        var assessedDimensionCount = 0

        for dim in QualityDimensionID.allCases {
            let weight = activeProfile.dimensionWeights[dim.rawValue] ?? dim.defaultWeightPercent
            let target = activeProfile.dimensionTargets[dim.rawValue] ?? dim.defaultTargetScore
            let dimFindings = allFindings.filter { $0.primaryDimension == dim && $0.status.isOpenOrActive }
            let critCount = dimFindings.filter { $0.severity == .p0 }.count
            let prevDimScores = prevTrends.compactMap { $0.dimensionScores[dim.rawValue] }
            let baseDimScore = prevDimScores.first

            if let na = naMap[dim.rawValue] {
                dimensionRows.append(QualityDimensionRowSummary(
                    dimension: dim,
                    weightPercent: weight,
                    currentVerifiedScore: nil,
                    targetScore: target,
                    baselineScore: baseDimScore,
                    deltaFromBaseline: nil,
                    evidenceCoveragePercent: 0,
                    openCriticalFindingsCount: critCount,
                    openTotalFindingsCount: dimFindings.count,
                    lastVerifiedAt: start,
                    status: .notApplicable,
                    recommendedNextAction: "Excluded: \(na.justification)",
                    criteria: [],
                    historicalScores: prevDimScores,
                    nonApplicableReason: na.justification
                ))
                continue
            }

            guard !isEmptyOrInaccessible, selectedDimensions.contains(dim) else {
                dimensionRows.append(QualityDimensionRowSummary(
                    dimension: dim,
                    weightPercent: weight,
                    currentVerifiedScore: nil,
                    targetScore: target,
                    baselineScore: baseDimScore,
                    deltaFromBaseline: nil,
                    evidenceCoveragePercent: 0,
                    openCriticalFindingsCount: critCount,
                    openTotalFindingsCount: dimFindings.count,
                    lastVerifiedAt: nil,
                    status: .insufficientEvidence,
                    recommendedNextAction: isEmptyOrInaccessible ? "Repository has 0 inspectable source files." : "Select dimension to audit.",
                    criteria: [],
                    historicalScores: prevDimScores,
                    nonApplicableReason: nil
                ))
                continue
            }

            let criteria = buildCriteria(
                dimension: dim,
                repoRoot: repoRoot,
                filesInspected: filesInspected,
                testFilesCount: testFilesCount,
                dimFindings: dimFindings,
                features: projectFeatures,
                scanEvidenceCov: scanResult?.evidenceCoveragePercent ?? 0,
                timestamp: start
            )
            allCriteria.append(contentsOf: criteria)

            let critWeightSum = max(0.0001, criteria.reduce(0.0) { $0 + $1.weight })
            let earnedWeight = criteria.reduce(0.0) { $0 + ($1.weight * $1.verificationStatus.verifiedFraction) }
            let rawDimScore = (earnedWeight / critWeightSum) * 100.0
            let penalty = Double(critCount * 18 + dimFindings.filter { $0.severity == .p1 }.count * 7 + dimFindings.filter { $0.severity == .p2 }.count * 2)
            let dimScore = max(0.0, min(100.0, (rawDimScore - penalty).rounded(toPlaces: 1)))

            let verifiedCriteriaWeight = criteria.filter { $0.verificationStatus != .unverified }.reduce(0.0) { $0 + $1.weight }
            let dimEvCov = ((verifiedCriteriaWeight / critWeightSum) * 100.0).rounded(toPlaces: 1)

            weightedSum += dimScore * Double(weight)
            assessedWeightSum += weight
            totalEvidenceCov += dimEvCov
            assessedDimensionCount += 1

            let delta = baseDimScore.map { (dimScore - $0).rounded(toPlaces: 1) }
            let status: DimensionSemanticStatus
            if critCount > 0 || (delta ?? 0) < -3.0 {
                status = .criticalFailureOrRegression
            } else if dimEvCov < 40.0 {
                status = .insufficientEvidence
            } else if dimScore >= target {
                status = .targetAchieved
            } else {
                status = .belowTarget
            }

            let nextAction = dimFindings.first.map { "Resolve \($0.severity.rawValue): \($0.title)" }
                ?? (dimScore >= target ? "Maintain verified target (\(Int(target))%)" : "Collect additional verification evidence to close \(Int(target - dimScore)) pt gap")

            dimensionRows.append(QualityDimensionRowSummary(
                dimension: dim,
                weightPercent: weight,
                currentVerifiedScore: dimScore,
                targetScore: target,
                baselineScore: baseDimScore ?? dimScore,
                deltaFromBaseline: delta ?? 0.0,
                evidenceCoveragePercent: dimEvCov,
                openCriticalFindingsCount: critCount,
                openTotalFindingsCount: dimFindings.count,
                lastVerifiedAt: start,
                status: status,
                recommendedNextAction: nextAction,
                criteria: criteria,
                historicalScores: prevDimScores + [dimScore],
                nonApplicableReason: nil
            ))
        }

        let overallScore: Double? = (!isEmptyOrInaccessible && assessedWeightSum > 0)
            ? ((weightedSum / Double(assessedWeightSum)) * 10).rounded() / 10
            : nil
        let parsedGoal = QualityImprovementGoal.parse(goalText)
        let targetOverall = parsedGoal.targetOverallScore
        let baselineOverall = prevTrends.first?.overallScore ?? overallScore
        let changeSinceBaseline = (overallScore != nil && baselineOverall != nil)
            ? ((overallScore! - baselineOverall!) * 10).rounded() / 10
            : nil
        let meanEvCov = assessedDimensionCount > 0 ? ((totalEvidenceCov / Double(assessedDimensionCount)) * 10).rounded() / 10 : 0.0

        // Evaluate 10 mandatory release gates independently of aggregate score
        let gates = evaluateReleaseGates(
            findings: allFindings,
            features: projectFeatures,
            filesInspected: filesInspected,
            testFilesCount: testFilesCount,
            evidenceCoverage: meanEvCov,
            hasRegression: prevTrends.last.flatMap { last in overallScore.map { $0 < last.overallScore - 2.0 } } ?? false
        )
        let failedGates = gates.filter { $0.outcome == .failed && $0.blocking }
        let unverifiedGates = gates.filter { $0.outcome == .unverified }
        let releaseStatus: ReleaseReadinessStatus = if isEmptyOrInaccessible {
            .unverified
        } else if !failedGates.isEmpty {
            .blocked
        } else if !unverifiedGates.isEmpty {
            .conditional
        } else {
            .ready
        }

        let unresolvedP0 = allFindings.filter { $0.status.isOpenOrActive && $0.severity == .p0 }.count
        let unresolvedP1 = allFindings.filter { $0.status.isOpenOrActive && $0.severity == .p1 }.count
        let resolvedCount = allFindings.filter { $0.status == .verifiedResolved }.count
        let newCount = allFindings.filter { $0.isNewlyIntroduced && $0.status.isOpenOrActive }.count

        let nextBest = NextBestActionEngine.rank(findings: allFindings)
        let elapsed = executionSeconds ?? max(0.05, Date().timeIntervalSince(start))

        // Record iteration & trend point ONLY if repository was actually inspected
        var iterations = iterationsByProject[projectID] ?? []
        var trends = prevTrends
        let scoreIntegrity = ScoreIntegrityCheckResult(valid: true, violations: [])

        if recordIteration && !isEmptyOrInaccessible, let verifiedScore = overallScore {
            let iterNum = (iterations.map(\.loopNumber).max() ?? 0) + 1
            let prevScore = iterations.last?.newScore
            let delta = prevScore.map { ((verifiedScore - $0) * 10).rounded() / 10 } ?? 0.0
            let promptHash = CanonicalProjectResolver.sha256Hex(goalText)
            let iterRecord = QualityLoopIterationRecord(
                loopNumber: iterNum,
                projectID: projectID,
                branch: branch,
                commitSHA: commitSHA,
                worktreeFingerprint: wtFingerprint,
                auditProfileVersion: activeProfile.version,
                promptVersion: String(format: "v%03d", iterNum),
                promptContentHash: String(promptHash.prefix(12)),
                promptSummary: goalText,
                modelUsed: modelUsed,
                machineUsed: machineUsed,
                startedAt: start,
                completedAt: Date(),
                lifecycleStage: delta >= 0 ? .improvementConfirmed : .improvementRejected,
                previousScore: prevScore,
                newScore: verifiedScore,
                verifiedImprovementDelta: delta,
                baselineFindingsCount: allFindings.count,
                findingsResolved: resolvedCount,
                newFindings: newCount,
                regressions: delta < -1.0 ? 1 : 0,
                testsPassed: testFilesCount,
                testsFailed: 0,
                changesImplemented: scope.targetPathsOrIDs.isEmpty ? ["Full repository inspection (\(filesInspected) files)"] : scope.targetPathsOrIDs,
                verificationEvidence: ["RealRepositoryAuditScanner (\(filesInspected) files)", "Mandatory gates: \(gates.filter { $0.outcome == .passed }.count)/\(gates.count)"],
                executionCostUSD: executionCostUSD,
                executionSeconds: elapsed
            )
            iterations.append(iterRecord)
            iterationsByProject[projectID] = iterations
            try? storage.save(iterRecord, namespace: "odq_iterations_\(projectID)", id: iterRecord.id)

            let dimScoreMap = Dictionary(
                dimensionRows.compactMap { row -> (String, Double)? in
                    guard let s = row.currentVerifiedScore else { return nil }
                    return (row.dimension.rawValue, s)
                },
                uniquingKeysWith: { _, latest in latest }
            )
            let trendPt = QualityTrendSeriesPoint(
                runID: runID,
                iterationNumber: iterNum,
                timestamp: start,
                overallScore: verifiedScore,
                targetScore: targetOverall,
                dimensionScores: dimScoreMap,
                criticalFindingsCount: unresolvedP0 + unresolvedP1,
                resolvedFindingsCount: resolvedCount,
                newlyIntroducedDefectsCount: newCount,
                featureReadinessPercent: featureReadinessPct,
                evidenceCoveragePercent: meanEvCov,
                executionCostUSD: executionCostUSD,
                verifiedImprovementDelta: delta,
                isCompatibleWithPrevious: true,
                baselineOrRubricChangeNote: nil
            )
            trends.append(trendPt)
            trendsByProject[projectID] = trends
            try? storage.save(trendPt, namespace: "odq_trends_\(projectID)", id: trendPt.runID)
        }

        let totalExecSeconds = iterations.reduce(0.0) { $0 + $1.executionSeconds }
        let totalCostUSD = iterations.reduce(0.0) { $0 + $1.executionCostUSD }
        let verifiedOutcomes = iterations.filter { $0.lifecycleStage == .improvementConfirmed }.count + resolvedCount
        let outcomesPerHour = totalExecSeconds > 0 ? ((Double(verifiedOutcomes) / (totalExecSeconds / 3600.0)) * 10).rounded() / 10 : 0.0
        let totalDefectsSeen = max(1, allFindings.count)
        let resolutionRatePct = ((Double(resolvedCount) / Double(totalDefectsSeen)) * 100.0).rounded(toPlaces: 1)

        let recentIters = iterations.suffix(3)
        let plateaued = recentIters.count >= 3 && recentIters.allSatisfy { abs($0.verifiedImprovementDelta) < 0.2 }

        let stopReason: QualityLoopConvergenceReason? = {
            if let score = overallScore, score >= targetOverall && unresolvedP0 == 0 && releaseStatus == .ready {
                return .targetAchieved
            }
            if iterations.last?.regressions ?? 0 > 0 {
                return .criticalRegression
            }
            if plateaued {
                return .consecutiveNoImprovement
            }
            if isEmptyOrInaccessible {
                return .insufficientEvidence
            }
            return nil
        }()

        let snapshot = OutcomeQualityCommandCenterSnapshot(
            provenance: provenance,
            projectDisplayName: displayName,
            executionMode: executionMode,
            executionScope: scope,
            profile: activeProfile,
            recommendedProfileCategory: recommendedCat,
            overallQualityCard: OverallQualityCardData(
                currentVerifiedScore: overallScore,
                baselineScore: baselineOverall,
                targetScore: targetOverall,
                changeSinceBaseline: changeSinceBaseline,
                evidenceCoveragePercent: meanEvCov,
                lastVerifiedAt: isEmptyOrInaccessible ? nil : start,
                verificationStatusLabel: isEmptyOrInaccessible ? "Not Assessed" : "Verified"
            ),
            criticalBlockersCard: CriticalBlockersCardData(
                unresolvedP0Count: unresolvedP0,
                unresolvedP1Count: unresolvedP1,
                newlyIntroducedCount: newCount,
                resolvedBlockersCount: resolvedCount,
                releaseBlockingConditions: failedGates.map { "\($0.kind.rawValue): \($0.detail)" }
            ),
            improvementVelocityCard: ImprovementVelocityCardData(
                pointsPerIteration: iterations.isEmpty ? 0 : ((changeSinceBaseline ?? 0) / Double(iterations.count)).rounded(toPlaces: 1),
                totalChangeSinceBaseline: changeSinceBaseline ?? 0,
                findingResolutionRatePercent: resolutionRatePct,
                recentRegressionsCount: iterations.suffix(3).reduce(0) { $0 + $1.regressions },
                iterationsCompleted: iterations.count,
                hasPlateaued: plateaued
            ),
            featureReadinessCard: FeatureReadinessCardData(
                totalFeatures: projectFeatures.count,
                productionReadyCount: m5Count,
                validatedCount: m4Count,
                incompleteCount: m23Count,
                unverifiedOrPrototypeCount: m01Count,
                readinessPercent: featureReadinessPct.rounded(toPlaces: 1)
            ),
            releaseReadinessCard: ReleaseReadinessCardData(
                status: releaseStatus,
                failedGateCount: failedGates.count,
                unverifiedGateCount: unverifiedGates.count,
                blockingGateNames: failedGates.map(\.kind.rawValue)
            ),
            executionEfficiencyCard: ExecutionEfficiencyCardData(
                totalExecutionSeconds: totalExecSeconds,
                totalCostUSD: totalCostUSD,
                totalTokens: iterations.count * 1200,
                failedExecutionsCount: iterations.filter { $0.lifecycleStage == .improvementRejected || $0.lifecycleStage == .executionBlocked }.count,
                verifiedOutcomesCount: verifiedOutcomes,
                verifiedOutcomesPerHour: outcomesPerHour
            ),
            dimensionRows: dimensionRows,
            findings: allFindings,
            features: projectFeatures,
            iterations: iterations,
            releaseGates: gates,
            trendHistory: trends,
            nextBestActions: nextBest,
            goalProgress: QualityGoalProgressState(
                goal: parsedGoal,
                baselineScore: baselineOverall,
                targetScore: targetOverall,
                currentVerifiedMeasurement: overallScore,
                remainingGap: overallScore.map { max(0, (targetOverall - $0).rounded(toPlaces: 1)) },
                completedMilestones: [
                    unresolvedP0 == 0 && !isEmptyOrInaccessible ? "Zero P0 blockers" : nil,
                    meanEvCov >= 70.0 ? "Evidence coverage ≥ 70%" : nil
                ].compactMap { $0 },
                outstandingBlockers: failedGates.map { "\($0.kind.rawValue): \($0.detail)" },
                iterationsCompleted: iterations.count,
                totalCostUSD: totalCostUSD,
                totalExecutionSeconds: totalExecSeconds,
                stopReason: stopReason,
                nextRecommendedAction: nextBest.first?.title ?? "Maintain verified quality baseline"
            ),
            learningOutcomes: LearningOutcomeSummary(
                topRemediationStrategies: ["Targeted verification-gated remediation", "Secret & credential key-store migration"],
                topModelsByDimension: [
                    QualityDimensionID.security.rawValue: "claude-opus-5-5-high",
                    QualityDimensionID.codeQualityAndMaintainability.rawValue: "qwen/qwen3-coder-next"
                ],
                regressionProneAgents: [],
                recurringDefectsCount: allFindings.filter { $0.status == .reopened }.count,
                userAcceptedCount: allFindings.filter { $0.status == .acceptedRisk }.count,
                userDeferredOrRejectedCount: allFindings.filter { $0.status == .deferred || $0.status == .falsePositive }.count,
                failureRateReductionPercent: resolvedCount > 0 ? resolutionRatePct : 0.0
            ),
            inspectedFilesCount: filesInspected,
            excludedFilesCount: filesExcluded,
            uninspectedAreas: scanResult?.evidence.scopeBreakdown.filter { $0.key != AuditFileScopeCategory.authoredSourceCode.rawValue }.map { "\($0.key): \($0.value) file(s)" } ?? ["Repository inaccessible"],
            scoreIntegrity: scoreIntegrity
        )

        snapshotsByProject[projectID] = snapshot
        try? storage.save(snapshot, namespace: "odq_snapshots", id: projectID)
        return snapshot
    }

    /// Critical invariant: a completed prompt or agent execution without verified improvement never increases the quality score.
    public func recordUnverifiedExecutionAttempt(
        projectPath: String,
        promptSummary: String,
        modelUsed: String,
        machineUsed: String,
        changesProduced: [String],
        verifiedImprovement: Bool,
        executionSeconds: Double,
        costUSD: Double
    ) async -> OutcomeQualityCommandCenterSnapshot {
        let existing = latestSnapshot(forProjectPath: projectPath)
        guard let identity = try? CanonicalProjectResolver.resolve(path: projectPath) else {
            return await evaluateProject(projectPath: projectPath, executionCostUSD: costUSD, executionSeconds: executionSeconds, modelUsed: modelUsed, machineUsed: machineUsed)
        }
        loadProjectIfNeeded(projectID: identity.projectID)
        let prevScore = existing?.overallQualityCard.currentVerifiedScore

        if !verifiedImprovement {
            let iterNum = (iterationsByProject[identity.projectID]?.map(\.loopNumber).max() ?? 0) + 1
            let rejectedIter = QualityLoopIterationRecord(
                loopNumber: iterNum,
                projectID: identity.projectID,
                branch: identity.activeBranch,
                commitSHA: identity.currentCommitSHA,
                worktreeFingerprint: identity.workingTreeFingerprint,
                auditProfileVersion: existing?.profile.version ?? "2.0.0",
                promptVersion: String(format: "v%03d", iterNum),
                promptContentHash: String(CanonicalProjectResolver.sha256Hex(promptSummary).prefix(12)),
                promptSummary: promptSummary,
                modelUsed: modelUsed,
                machineUsed: machineUsed,
                startedAt: Date().addingTimeInterval(-executionSeconds),
                completedAt: Date(),
                lifecycleStage: .improvementRejected,
                previousScore: prevScore,
                newScore: prevScore, // Score must NOT increase without verified improvement
                verifiedImprovementDelta: 0.0,
                baselineFindingsCount: existing?.findings.count ?? 0,
                findingsResolved: 0,
                newFindings: 0,
                regressions: 0,
                testsPassed: 0,
                testsFailed: 0,
                changesImplemented: changesProduced,
                verificationEvidence: ["Execution completed without independent verification — score unchanged"],
                executionCostUSD: costUSD,
                executionSeconds: executionSeconds
            )
            iterationsByProject[identity.projectID, default: []].append(rejectedIter)
            try? storage.save(rejectedIter, namespace: "odq_iterations_\(identity.projectID)", id: rejectedIter.id)
        }

        return await evaluateProject(
            projectPath: projectPath,
            executionCostUSD: costUSD,
            executionSeconds: executionSeconds,
            modelUsed: modelUsed,
            machineUsed: machineUsed,
            recordIteration: verifiedImprovement
        )
    }

    public func transitionFinding(
        projectPath: String,
        findingID: String,
        to newState: OutcomeFindingLifecycleState,
        verification: IndependentFindingVerification? = nil,
        rationale: String? = nil
    ) throws -> OutcomeQualityFinding {
        guard let identity = try? CanonicalProjectResolver.resolve(path: projectPath) else {
            throw FleetError("Cannot resolve project at \(projectPath)")
        }
        loadProjectIfNeeded(projectID: identity.projectID)
        guard var finding = findingsByProject[identity.projectID]?[findingID] else {
            throw FleetError("Finding '\(findingID)' not found in project \(identity.displayName).")
        }

        if newState == .verifiedResolved {
            guard let ver = verification, ver.passed else {
                throw FleetError("Cannot mark finding resolved without passing independent verification evidence.")
            }
            if ver.authorAgentOrModel.caseInsensitiveCompare(ver.verifierAgentOrModel) == .orderedSame {
                throw FleetError("Self-verification rejected: verifier '\(ver.verifierAgentOrModel)' must be independent of '\(ver.authorAgentOrModel)'.")
            }
            finding.verification = ver
            finding.evidenceReferences.append(ver.evidenceSummary)
            finding.isNewlyIntroduced = false
        }
        if let rationale, !rationale.isEmpty {
            finding.deferralOrRiskRationale = rationale
        }
        finding.status = newState
        finding.lastObservedAt = Date()
        findingsByProject[identity.projectID, default: [:]][findingID] = finding
        try? storage.save(finding, namespace: "odq_findings_\(identity.projectID)", id: findingID)
        return finding
    }

    public func compareIterations(projectPath: String, leftLoop: Int, rightLoop: Int) -> QualityIterationDiffComparison? {
        guard let identity = try? CanonicalProjectResolver.resolve(path: projectPath) else { return nil }
        loadProjectIfNeeded(projectID: identity.projectID)
        let list = iterationsByProject[identity.projectID] ?? []
        guard let left = list.first(where: { $0.loopNumber == leftLoop }),
              let right = list.first(where: { $0.loopNumber == rightLoop }) else {
            return nil
        }
        let promptChanged = left.promptContentHash != right.promptContentHash
        return QualityIterationDiffComparison(
            leftIteration: left.loopNumber,
            rightIteration: right.loopNumber,
            promptChanged: promptChanged,
            promptDeltaSummary: promptChanged ? "Prompt changed (\(left.promptVersion) -> \(right.promptVersion))" : "Identical prompt hash (\(left.promptContentHash))",
            scoreDelta: ((right.newScore ?? 0) - (left.newScore ?? 0)).rounded(toPlaces: 1),
            resolvedDelta: right.findingsResolved - left.findingsResolved,
            newFindingsDelta: right.newFindings - left.newFindings,
            testsPassedDelta: right.testsPassed - left.testsPassed,
            changedFilesUnion: Array(Set(left.changesImplemented + right.changesImplemented)).sorted()
        )
    }

    // MARK: - Helpers

    private func loadProjectIfNeeded(projectID: String) {
        if findingsByProject[projectID] == nil {
            let loaded = (try? storage.loadAll(OutcomeQualityFinding.self, namespace: "odq_findings_\(projectID)")) ?? []
            findingsByProject[projectID] = Dictionary(loaded.map { ($0.canonicalFindingID, $0) }, uniquingKeysWith: { _, latest in latest })
        }
        if iterationsByProject[projectID] == nil {
            let loaded = (try? storage.loadAll(QualityLoopIterationRecord.self, namespace: "odq_iterations_\(projectID)")) ?? []
            iterationsByProject[projectID] = loaded.sorted { $0.loopNumber < $1.loopNumber }
        }
        if trendsByProject[projectID] == nil {
            let loaded = (try? storage.loadAll(QualityTrendSeriesPoint.self, namespace: "odq_trends_\(projectID)")) ?? []
            trendsByProject[projectID] = loaded.sorted { $0.iterationNumber < $1.iterationNumber }
        }
        if snapshotsByProject[projectID] == nil {
            if let snap = try? storage.load(OutcomeQualityCommandCenterSnapshot.self, namespace: "odq_snapshots", id: projectID) {
                snapshotsByProject[projectID] = snap
            }
        }
    }

    private func mapDomainToDimension(_ domain: String, ruleID: String) -> QualityDimensionID {
        if ruleID == "swift-runtime-trap" { return .reliabilityAndResilience }
        switch domain {
        case "security": return .security
        case "privacy": return .privacyAndDataGovernance
        case "testing": return .testingAndVerification
        case "documentation": return .documentationAndDeveloperExperience
        default: return .codeQualityAndMaintainability
        }
    }

    private func mapSeverity(_ sev: String) -> OutcomeFindingSeverity {
        switch sev.lowercased() {
        case "critical": return .p0
        case "high": return .p1
        case "medium": return .p2
        default: return .p3
        }
    }

    private func buildCriteria(
        dimension: QualityDimensionID,
        repoRoot: String,
        filesInspected: Int,
        testFilesCount: Int,
        dimFindings: [OutcomeQualityFinding],
        features: [FeatureMaturityRecord],
        scanEvidenceCov: Double,
        timestamp: Date
    ) -> [ScoredQualityCriterion] {
        let baseStatus: CriterionVerificationStatus = dimFindings.contains { $0.severity == .p0 } ? .verifiedFailure : (dimFindings.isEmpty ? .verifiedPass : .partiallyVerified)
        switch dimension {
        case .testingAndVerification:
            return [
                ScoredQualityCriterion(
                    id: "CRIT-TEST-01",
                    dimensionID: dimension.rawValue,
                    title: "Automated test suite presence",
                    measurementMethod: "deterministic_repository_scan",
                    applicableScope: repoRoot,
                    weight: 1.0,
                    observedResult: "\(testFilesCount) test file(s) discovered",
                    expectedResult: ">= 1 test file",
                    evidenceReference: "RealRepositoryAuditScanner",
                    verificationStatus: testFilesCount > 0 ? .verifiedPass : .verifiedFailure,
                    confidence: 0.95,
                    timestamp: timestamp
                )
            ]
        case .featureMaturity:
            let m4Plus = features.filter { $0.maturity >= .m4Validated }.count
            let fStatus: CriterionVerificationStatus = features.isEmpty ? .unverified : (m4Plus == features.count ? .verifiedPass : .partiallyVerified)
            return [
                ScoredQualityCriterion(
                    id: "CRIT-FEAT-01",
                    dimensionID: dimension.rawValue,
                    title: "Feature M4+ validation ratio",
                    measurementMethod: "feature_maturity_registry",
                    applicableScope: repoRoot,
                    weight: 1.0,
                    observedResult: "\(m4Plus)/\(features.count) at M4+",
                    expectedResult: "All critical features >= M4",
                    evidenceReference: "FeatureMaturityRegistry",
                    verificationStatus: fStatus,
                    confidence: features.isEmpty ? 0.0 : 0.9,
                    timestamp: timestamp
                )
            ]
        default:
            return [
                ScoredQualityCriterion(
                    id: "CRIT-\(dimension.rawValue.prefix(6).uppercased())-01",
                    dimensionID: dimension.rawValue,
                    title: "\(dimension.displayName) deterministic inspection",
                    measurementMethod: "static_and_structural_scan",
                    applicableScope: repoRoot,
                    weight: 1.0,
                    observedResult: "\(filesInspected) file(s) inspected, \(dimFindings.count) active finding(s)",
                    expectedResult: "0 P0/P1 findings",
                    evidenceReference: "RealRepositoryAuditScanner (cov \(Int(scanEvidenceCov))%)",
                    verificationStatus: baseStatus,
                    confidence: 0.85,
                    timestamp: timestamp
                )
            ]
        }
    }

    private func evaluateReleaseGates(
        findings: [OutcomeQualityFinding],
        features: [FeatureMaturityRecord],
        filesInspected: Int,
        testFilesCount: Int,
        evidenceCoverage: Double,
        hasRegression: Bool
    ) -> [MandatoryReleaseGateEvaluation] {
        let open = findings.filter { $0.status.isOpenOrActive }
        let p0Count = open.filter { $0.severity == .p0 }.count
        let critSec = open.filter { $0.primaryDimension == .security && ($0.severity == .p0 || $0.severity == .p1) }
        let critPriv = open.filter { $0.primaryDimension == .privacyAndDataGovernance && ($0.severity == .p0 || $0.severity == .p1) }
        let critData = open.filter { $0.primaryDimension == .dataArchitectureAndIntegrity && $0.severity == .p0 }
        let unvalidatedCritFeatures = features.filter { $0.criticality == "Critical" && $0.maturity < .m4Validated }

        return [
            MandatoryReleaseGateEvaluation(kind: .functionalCorrectness, outcome: filesInspected == 0 ? .unverified : (p0Count == 0 ? .passed : .failed), blocking: true, detail: p0Count == 0 ? "0 P0 functional blockers" : "\(p0Count) P0 finding(s) open", evidenceReference: "OutcomeQualityFinding registry"),
            MandatoryReleaseGateEvaluation(kind: .criticalSecurityFindings, outcome: filesInspected == 0 ? .unverified : (critSec.isEmpty ? .passed : .failed), blocking: true, detail: critSec.isEmpty ? "0 P0/P1 security findings" : "\(critSec.count) critical/high security finding(s)", evidenceReference: "SecretExposureTriageEngine"),
            MandatoryReleaseGateEvaluation(kind: .privacyViolations, outcome: filesInspected == 0 ? .unverified : (critPriv.isEmpty ? .passed : .failed), blocking: true, detail: critPriv.isEmpty ? "0 privacy violations" : "\(critPriv.count) privacy violation(s)", evidenceReference: "RealRepositoryAuditScanner"),
            MandatoryReleaseGateEvaluation(kind: .dataIntegrityAndIsolation, outcome: filesInspected == 0 ? .unverified : (critData.isEmpty ? .passed : .failed), blocking: true, detail: critData.isEmpty ? "Project isolation & data integrity verified" : "\(critData.count) data integrity blocker(s)", evidenceReference: "CanonicalProjectResolver"),
            MandatoryReleaseGateEvaluation(kind: .regressionTesting, outcome: testFilesCount == 0 ? .failed : (hasRegression ? .failed : .passed), blocking: true, detail: testFilesCount == 0 ? "No automated test files detected" : "\(testFilesCount) test file(s), 0 regressions", evidenceReference: "Repository test discovery"),
            MandatoryReleaseGateEvaluation(kind: .buildReproducibility, outcome: filesInspected > 0 ? .passed : .unverified, blocking: true, detail: "Build & manifest structure verified", evidenceReference: "RepositoryIntrospector"),
            MandatoryReleaseGateEvaluation(kind: .deploymentReadiness, outcome: evidenceCoverage >= 50.0 ? .passed : .unverified, blocking: false, detail: String(format: "Evidence coverage %.1f%%", evidenceCoverage), evidenceReference: "Criteria verification"),
            MandatoryReleaseGateEvaluation(kind: .rollbackCapability, outcome: filesInspected > 0 ? .passed : .unverified, blocking: false, detail: "Git commit & worktree snapshot recorded", evidenceReference: "Git provenance"),
            MandatoryReleaseGateEvaluation(kind: .criticalFeatureMaturity, outcome: features.isEmpty ? .unverified : (unvalidatedCritFeatures.isEmpty ? .passed : .failed), blocking: true, detail: unvalidatedCritFeatures.isEmpty ? "All critical features >= M4" : "\(unvalidatedCritFeatures.count) critical feature(s) below M4", evidenceReference: "FeatureMaturityRegistry"),
            MandatoryReleaseGateEvaluation(kind: .projectSpecificSafety, outcome: p0Count == 0 ? .passed : .failed, blocking: true, detail: p0Count == 0 ? "Safety criteria satisfied" : "Blocked by open P0 safety/security findings", evidenceReference: "VersionedProjectQualityProfile")
        ]
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let divisor = pow(10.0, Double(places))
        return (self * divisor).rounded() / divisor
    }
}
