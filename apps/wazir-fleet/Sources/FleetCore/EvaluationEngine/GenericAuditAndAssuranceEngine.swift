import CryptoKit
import Foundation

// MARK: - Section 3: 12 Configurable, Versioned Audit Profiles

public enum AuditProfileKind: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case systemArchitecture = "system_architecture"
    case dataArchitecture = "data_architecture"
    case softwareQuality = "software_quality"
    case security = "security"
    case privacy = "privacy"
    case reliabilityAndFaultTolerance = "reliability_and_fault_tolerance"
    case performance = "performance"
    case scalability = "scalability"
    case uxUiAndAccessibility = "ux_ui_and_accessibility"
    case aiOrchestrationAndModelIntelligence = "ai_orchestration_and_model_intelligence"
    case devOpsAndReleaseEngineering = "dev_ops_and_release_engineering"
    case customUserDefined = "custom_user_defined"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .systemArchitecture: "System Architecture"
        case .dataArchitecture: "Data Architecture"
        case .softwareQuality: "Software Quality"
        case .security: "Security"
        case .privacy: "Privacy"
        case .reliabilityAndFaultTolerance: "Reliability & Fault Tolerance"
        case .performance: "Performance"
        case .scalability: "Scalability"
        case .uxUiAndAccessibility: "UX/UI & Accessibility"
        case .aiOrchestrationAndModelIntelligence: "AI Orchestration & Model Intelligence"
        case .devOpsAndReleaseEngineering: "DevOps & Release Engineering"
        case .customUserDefined: "Custom Audit"
        }
    }
}

public struct AuditControl: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var domainID: String
    public var title: String
    public var description: String
    public var rationale: String
    public var applicableTechnologies: [String]
    public var assessmentMethodology: String
    public var requiredEvidenceKinds: [AuditEvidenceKind]
    public var weight: Double
    public var severity: AuditSeverity
    public var isMandatoryGate: Bool
    public var recommendedRemediationStrategy: String
    public var verificationRequirements: String

    public init(
        id: String,
        domainID: String,
        title: String,
        description: String,
        rationale: String = "",
        applicableTechnologies: [String] = ["any"],
        assessmentMethodology: String = "deterministic_and_static_inspection",
        requiredEvidenceKinds: [AuditEvidenceKind] = [.unitOrIntegrationTest, .staticAnalysis],
        weight: Double,
        severity: AuditSeverity = .medium,
        isMandatoryGate: Bool = false,
        recommendedRemediationStrategy: String = "Targeted repair with independent verification",
        verificationRequirements: String = "Independent deterministic check"
    ) {
        self.id = id
        self.domainID = domainID
        self.title = title
        self.description = description
        self.rationale = rationale
        self.applicableTechnologies = applicableTechnologies
        self.assessmentMethodology = assessmentMethodology
        self.requiredEvidenceKinds = requiredEvidenceKinds
        self.weight = weight
        self.severity = severity
        self.isMandatoryGate = isMandatoryGate
        self.recommendedRemediationStrategy = recommendedRemediationStrategy
        self.verificationRequirements = verificationRequirements
    }
}

public struct AuditDomain: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var subdomains: [String]
    public var weight: Double
    public var controls: [AuditControl]

    public init(id: String, name: String, subdomains: [String] = [], weight: Double, controls: [AuditControl]) {
        self.id = id
        self.name = name
        self.subdomains = subdomains
        self.weight = weight
        self.controls = controls
    }
}

public struct AuditProfile: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var kind: AuditProfileKind
    public var version: String
    public var scoringVersion: String
    public var title: String
    public var domains: [AuditDomain]
    public var enabled: Bool

    public init(
        id: String,
        kind: AuditProfileKind,
        version: String = "1.0.0",
        scoringVersion: String = "1.0.0",
        title: String,
        domains: [AuditDomain],
        enabled: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.version = version
        self.scoringVersion = scoringVersion
        self.title = title
        self.domains = domains
        self.enabled = enabled
    }
}

// MARK: - Section 4, 5 & 6: Canonical Persistent Entities, 13-State Findings Lifecycle & Evidence

public enum AuditEvidenceKind: String, Codable, Sendable, CaseIterable, Hashable {
    case unitOrIntegrationTest
    case compilerOrBuild
    case staticAnalysis
    case dependencyVulnerabilityScan
    case gitDiffOrCommit
    case codeCoverage
    case databaseIntegrity
    case architectureDependencyAnalysis
    case performanceBenchmark
    case runtimeTelemetry
    case configurationValidation
    case dataFlowAnalysis
    case manualReview
    case modelObservation
    case generatedScriptOrDocOrPlan
}

public struct AuditEvidence: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var kind: AuditEvidenceKind
    public var command: String
    public var toolVersion: String
    public var executionEnvironment: String
    public var exitCode: Int
    public var resultSummary: String
    public var artifactHash: String
    public var isDeterministicVerified: Bool
    public var isModelGeneratedObservation: Bool
    public var containsSensitiveDataRedacted: Bool
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        kind: AuditEvidenceKind,
        command: String,
        toolVersion: String = "1.0",
        executionEnvironment: String = "local",
        exitCode: Int = 0,
        resultSummary: String,
        artifactHash: String? = nil,
        isDeterministicVerified: Bool = true,
        isModelGeneratedObservation: Bool = false,
        containsSensitiveDataRedacted: Bool = false,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.command = command
        self.toolVersion = toolVersion
        self.executionEnvironment = executionEnvironment
        self.exitCode = exitCode
        self.resultSummary = resultSummary
        if let artifactHash {
            self.artifactHash = artifactHash
        } else {
            let digest = SHA256.hash(data: Data("\(command)|\(exitCode)|\(resultSummary)".utf8))
            self.artifactHash = digest.map { String(format: "%02x", $0) }.joined()
        }
        self.isDeterministicVerified = isDeterministicVerified
        self.isModelGeneratedObservation = isModelGeneratedObservation
        self.containsSensitiveDataRedacted = containsSensitiveDataRedacted
        self.timestamp = timestamp
    }

    /// Section 6: Generated scripts, documentation, proposed plans, or unsupported model claims
    /// cannot award verified closure.
    public var qualifiesForVerifiedClosure: Bool {
        guard kind != .generatedScriptOrDocOrPlan, kind != .modelObservation else { return false }
        return isDeterministicVerified && !isModelGeneratedObservation && exitCode == 0
    }
}

public enum AuditFindingLifecycleState: String, Codable, Sendable, CaseIterable, Hashable {
    case detected
    case confirmed
    case planned
    case inProgress = "in_progress"
    case implemented
    case verificationPending = "verification_pending"
    case resolved
    case reopened
    case blocked
    case disputed
    case falsePositive = "false_positive"
    case deferred
    case riskAccepted = "risk_accepted"
}

public struct FindingStateTransition: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var fromState: AuditFindingLifecycleState
    public var toState: AuditFindingLifecycleState
    public var actorID: String
    public var reason: String
    public var evidenceIDs: [UUID]
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        fromState: AuditFindingLifecycleState,
        toState: AuditFindingLifecycleState,
        actorID: String,
        reason: String,
        evidenceIDs: [UUID] = [],
        timestamp: Date = Date()
    ) {
        self.id = id
        self.fromState = fromState
        self.toState = toState
        self.actorID = actorID
        self.reason = reason
        self.evidenceIDs = evidenceIDs
        self.timestamp = timestamp
    }
}

public struct AuditFinding: Codable, Sendable, Equatable, Identifiable {
    public var id: String { canonicalFindingID }
    public var canonicalFindingID: String
    public var projectID: String
    public var title: String
    public var description: String
    public var severity: AuditSeverity
    public var confidence: Double
    public var state: AuditFindingLifecycleState
    public var associatedProfileIDs: Set<String>
    public var associatedDomainIDs: Set<String>
    public var controlID: String
    public var affectedFiles: [String]
    public var reproducibilityInfo: String
    public var evidenceIDs: [UUID]
    public var implementerAgentID: String?
    public var transitions: [FindingStateTransition]
    public var isProvisional: Bool
    public var firstDetectedAt: Date
    public var updatedAt: Date

    public init(
        canonicalFindingID: String,
        projectID: String,
        title: String,
        description: String,
        severity: AuditSeverity,
        confidence: Double,
        state: AuditFindingLifecycleState = .detected,
        associatedProfileIDs: Set<String>,
        associatedDomainIDs: Set<String>,
        controlID: String,
        affectedFiles: [String],
        reproducibilityInfo: String,
        evidenceIDs: [UUID] = [],
        implementerAgentID: String? = nil,
        transitions: [FindingStateTransition] = [],
        isProvisional: Bool = false,
        firstDetectedAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.canonicalFindingID = canonicalFindingID
        self.projectID = projectID
        self.title = title
        self.description = description
        self.severity = severity
        self.confidence = confidence
        self.state = state
        self.associatedProfileIDs = associatedProfileIDs
        self.associatedDomainIDs = associatedDomainIDs
        self.controlID = controlID
        self.affectedFiles = affectedFiles
        self.reproducibilityInfo = reproducibilityInfo
        self.evidenceIDs = evidenceIDs
        self.implementerAgentID = implementerAgentID
        self.transitions = transitions
        self.isProvisional = isProvisional
        self.firstDetectedAt = firstDetectedAt
        self.updatedAt = updatedAt
    }

    public static func makeCanonicalID(projectID: String, controlID: String, title: String, primaryFile: String) -> String {
        let raw = "\(projectID.lowercased())|\(controlID.lowercased())|\(title.lowercased())|\(primaryFile.lowercased())"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return "FND-" + digest.prefix(6).map { String(format: "%02X", $0) }.joined()
    }
}

public enum ControlAssessmentStatus: Codable, Sendable, Equatable {
    case passed
    case partial(fraction: Double)
    case failed
    case unknown
    case provisional(score: Double)

    public var isUnknown: Bool {
        if case .unknown = self { return true }
        return false
    }

    public var verifiedScoreFraction: Double {
        switch self {
        case .passed: 1.0
        case .partial(let f): min(1.0, max(0.0, f))
        case .failed, .unknown, .provisional: 0.0
        }
    }
}

public struct ControlAssessment: Codable, Sendable, Equatable, Identifiable {
    public var id: String { controlID }
    public var controlID: String
    public var domainID: String
    public var status: ControlAssessmentStatus
    public var weight: Double
    public var evidenceIDs: [UUID]
    public var rationale: String

    public init(controlID: String, domainID: String, status: ControlAssessmentStatus, weight: Double, evidenceIDs: [UUID] = [], rationale: String) {
        self.controlID = controlID
        self.domainID = domainID
        self.status = status
        self.weight = weight
        self.evidenceIDs = evidenceIDs
        self.rationale = rationale
    }
}

public struct AuditRun: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var projectID: String
    public var repositoryPath: String
    public var gitBranch: String
    public var commitSHA: String
    public var isDirtyWorkingTree: Bool
    public var profileID: String
    public var profileVersion: String
    public var scoringVersion: String
    public var environment: String
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        projectID: String,
        repositoryPath: String,
        gitBranch: String,
        commitSHA: String,
        isDirtyWorkingTree: Bool,
        profileID: String,
        profileVersion: String,
        scoringVersion: String,
        environment: String = "macOS",
        timestamp: Date = Date()
    ) {
        self.id = id
        self.projectID = projectID
        self.repositoryPath = repositoryPath
        self.gitBranch = gitBranch
        self.commitSHA = commitSHA
        self.isDirtyWorkingTree = isDirtyWorkingTree
        self.profileID = profileID
        self.profileVersion = profileVersion
        self.scoringVersion = scoringVersion
        self.environment = environment
        self.timestamp = timestamp
    }
}

public struct TransparentScoreBreakdown: Codable, Sendable, Equatable {
    public var overallVerifiedScore: Double
    public var provisionalBaselineScore: Double?
    public var targetScore: Double
    public var remainingGapToObjective: Double
    public var absoluteScoreChange: Double
    public var domainScores: [String: Double]
    public var controlScores: [String: Double]
    public var weightedEvidenceCoveragePercent: Double
    public var unknownControlCount: Int
    public var confidenceScore: Double
    public var confidenceRationale: String
    public var formulaExplanation: String
    public var confirmedFindingsCount: Int
    public var verifiedResolvedCount: Int
    public var newlyDiscoveredCount: Int
    public var reopenedRegressionsCount: Int
    public var deferredAndAcceptedRiskCount: Int
    public var mandatoryGatesPassed: Bool
    public var rubricComparableWithPrevious: Bool
    public var discontinuityReason: String?
}

public struct AuditSnapshot: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var run: AuditRun
    public var controlAssessments: [ControlAssessment]
    public var scoreBreakdown: TransparentScoreBreakdown
    public var findingIDs: [String]
    public var createdAt: Date
}

public struct RemediationTask: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var projectID: String
    public var findingID: String
    public var controlID: String
    public var objectiveID: UUID?
    public var title: String
    public var assignedModelID: String
    public var assignedMachineID: String
    public var fileOwnership: [String]
    public var status: String
    public var createdAt: Date
}

public struct VerificationResult: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var findingID: String
    public var implementerAgentID: String
    public var verifierAgentID: String
    public var passed: Bool
    public var evidence: [AuditEvidence]
    public var regressionDetected: Bool
    public var summary: String
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        findingID: String,
        implementerAgentID: String,
        verifierAgentID: String,
        passed: Bool,
        evidence: [AuditEvidence],
        regressionDetected: Bool = false,
        summary: String,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.findingID = findingID
        self.implementerAgentID = implementerAgentID
        self.verifierAgentID = verifierAgentID
        self.passed = passed
        self.evidence = evidence
        self.regressionDetected = regressionDetected
        self.summary = summary
        self.timestamp = timestamp
    }
}

public struct ImprovementObjective: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var projectID: String
    public var profileID: String
    public var title: String
    public var baselineScore: Double
    public var targetScore: Double
    public var maxIterations: Int
    public var maxCostUSD: Double
    public var requireZeroOpenP0: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        projectID: String,
        profileID: String,
        title: String,
        baselineScore: Double,
        targetScore: Double = 85.0,
        maxIterations: Int = 5,
        maxCostUSD: Double = 25.0,
        requireZeroOpenP0: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.projectID = projectID
        self.profileID = profileID
        self.title = title
        self.baselineScore = baselineScore
        self.targetScore = targetScore
        self.maxIterations = maxIterations
        self.maxCostUSD = maxCostUSD
        self.requireZeroOpenP0 = requireZeroOpenP0
        self.createdAt = createdAt
    }
}

public struct ImprovementCycle: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var objectiveID: UUID
    public var cycleNumber: Int
    public var previousScore: Double
    public var newScore: Double
    public var findingsAddressed: [String]
    public var findingsResolved: [String]
    public var regressionsIntroduced: [String]
    public var costUSD: Double
    public var tokensUsed: Int
    public var elapsedSeconds: Double
    public var stopReason: String?
    public var timestamp: Date
}

public struct AcceptanceGate: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var passed: Bool
    public var reason: String
}

public struct RiskAcceptance: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var findingID: String
    public var approverID: String
    public var justification: String
    public var expiresAt: Date
    public var timestamp: Date
}

public struct ScoreChange: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var projectID: String
    public var profileID: String
    public var fromSnapshotID: UUID?
    public var toSnapshotID: UUID
    public var previousScore: Double
    public var newScore: Double
    public var delta: Double
    public var comparable: Bool
    public var timestamp: Date
}

public struct AuditDecision: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var actorID: String
    public var action: String
    public var rationale: String
    public var timestamp: Date

    public init(id: UUID = UUID(), actorID: String, action: String, rationale: String, timestamp: Date = Date()) {
        self.id = id
        self.actorID = actorID
        self.action = action
        self.rationale = rationale
        self.timestamp = timestamp
    }
}

// MARK: - Section 9, 10, 11: Flow Audit Nodes, Modes & Objective-Centric Assessment

public enum FlowAuditNodeKind: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case defineObjective
    case baselineAudit
    case selectAuditProfile
    case discoverFindings
    case collectEvidence
    case prioritizeFindings
    case planRemediation
    case executeRemediation
    case independentVerification
    case regressionTesting
    case recalculateScore
    case evaluateAcceptanceGates
    case improvementLoop
    case humanApproval
    case finalAssuranceReport
    public var id: String { rawValue }
}

public enum AuditImprovementOperatingMode: String, Codable, Sendable, CaseIterable, Hashable {
    case auditOnly = "Audit Only"
    case guidedImprovement = "Guided Improvement"
    case boundedAutonomousImprovement = "Bounded Autonomous Improvement"
}

public enum ObjectiveContextualAction: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case reviewEvidence = "Review Evidence"
    case reviewGitDiff = "Review Git Diff"
    case continueImprovement = "Continue Improvement"
    case rerunVerification = "Re-run Verification"
    case rejectRemediation = "Reject Remediation"
    case acceptRisk = "Accept Risk"
    case pauseObjective = "Pause Objective"
    case requestIndependentReview = "Request Independent Review"
    case approveMerge = "Approve Merge"
    public var id: String { rawValue }
}

public struct ObjectiveCompletionAssessment: Codable, Sendable, Equatable {
    public var objectiveTitle: String
    public var previousVerifiedScore: Double
    public var newVerifiedScore: Double
    public var targetScore: Double
    public var remainingGap: Double
    public var findingsAddressed: [String]
    public var findingsIndependentlyResolved: [String]
    public var findingsStillOpen: [String]
    public var newlyIntroducedDefects: [String]
    public var verificationPassed: Bool
    public var filesChanged: [String]
    public var branchName: String
    public var commitSHA: String
    public var costUSD: Double
    public var tokensUsed: Int
    public var elapsedSeconds: Double
    public var recommendedNextRemediation: String
    public var stopReason: String?
    public var mergeApprovedSeparately: Bool
}

// MARK: - Generic Audit & Assurance Engine Actor

public actor GenericAuditAssuranceEngine {
    private let storage: FleetStorage
    private var profiles: [String: AuditProfile] = [:]
    private var findings: [String: AuditFinding] = [:]
    private var evidenceStore: [UUID: AuditEvidence] = [:]
    private var snapshots: [AuditSnapshot] = []
    private var objectives: [UUID: ImprovementObjective] = [:]
    private var cycles: [ImprovementCycle] = []
    private var scoreChanges: [ScoreChange] = []
    private var riskAcceptances: [RiskAcceptance] = []
    private var auditDecisions: [AuditDecision] = []

    public init(storage: FleetStorage = FleetStorage.inMemoryOrFallback()) {
        self.storage = storage
        for p in Self.defaultProfiles {
            profiles[p.id] = p
        }
        if let loadedProfiles = try? storage.loadAll(AuditProfile.self, namespace: "audit_profiles") {
            for p in loadedProfiles { profiles[p.id] = p }
        }
        if let loadedFindings = try? storage.loadAll(AuditFinding.self, namespace: "audit_findings") {
            for f in loadedFindings { findings[f.canonicalFindingID] = f }
        }
        if let loadedEvidence = try? storage.loadAll(AuditEvidence.self, namespace: "audit_evidence") {
            for e in loadedEvidence { evidenceStore[e.id] = e }
        }
        if let loadedSnapshots = try? storage.loadAll(AuditSnapshot.self, namespace: "audit_snapshots") {
            snapshots = loadedSnapshots.sorted { $0.createdAt < $1.createdAt }
        }
        if let loadedObjectives = try? storage.loadAll(ImprovementObjective.self, namespace: "audit_objectives") {
            for o in loadedObjectives { objectives[o.id] = o }
        }
        if let loadedCycles = try? storage.loadAll(ImprovementCycle.self, namespace: "audit_cycles") {
            cycles = loadedCycles.sorted { $0.timestamp < $1.timestamp }
        }
        if let loadedDecisions = try? storage.loadAll(AuditDecision.self, namespace: "audit_decisions") {
            auditDecisions = loadedDecisions.sorted { $0.timestamp < $1.timestamp }
        }
    }

    private func loadPersistedState() {
        if let loadedProfiles = try? storage.loadAll(AuditProfile.self, namespace: "audit_profiles") {
            for p in loadedProfiles { profiles[p.id] = p }
        }
        if let loadedFindings = try? storage.loadAll(AuditFinding.self, namespace: "audit_findings") {
            for f in loadedFindings { findings[f.canonicalFindingID] = f }
        }
        if let loadedEvidence = try? storage.loadAll(AuditEvidence.self, namespace: "audit_evidence") {
            for e in loadedEvidence { evidenceStore[e.id] = e }
        }
        if let loadedSnapshots = try? storage.loadAll(AuditSnapshot.self, namespace: "audit_snapshots") {
            snapshots = loadedSnapshots.sorted { $0.createdAt < $1.createdAt }
        }
        if let loadedObjectives = try? storage.loadAll(ImprovementObjective.self, namespace: "audit_objectives") {
            for o in loadedObjectives { objectives[o.id] = o }
        }
        if let loadedCycles = try? storage.loadAll(ImprovementCycle.self, namespace: "audit_cycles") {
            cycles = loadedCycles.sorted { $0.timestamp < $1.timestamp }
        }
        if let loadedDecisions = try? storage.loadAll(AuditDecision.self, namespace: "audit_decisions") {
            auditDecisions = loadedDecisions.sorted { $0.timestamp < $1.timestamp }
        }
    }

    // MARK: - Redaction (Section 12)

    public static func redactSensitiveEvidence(_ input: String) -> String {
        var out = input
        let patterns: [(String, String)] = [
            (#"sk-[A-Za-z0-9\-_]{16,}"#, "[REDACTED_API_KEY]"),
            (#"ghp_[A-Za-z0-9]{20,}"#, "[REDACTED_GITHUB_TOKEN]"),
            (#"Bearer\s+[A-Za-z0-9\-_\.]{16,}"#, "Bearer [REDACTED_TOKEN]"),
            (#"AIza[0-9A-Za-z\-_]{20,}"#, "[REDACTED_GOOGLE_KEY]"),
            (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "[REDACTED_EMAIL]"),
            (#"/Users/[A-Za-z0-9._-]+/"#, "/Users/[REDACTED_USER]/")
        ]
        for (pattern, replacement) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: replacement)
            }
        }
        return out
    }

    // MARK: - Profile Governance & Mutation Control (Section 7)

    public func registerOrUpdateProfile(_ profile: AuditProfile, governanceDecision: AuditDecision?) throws(FleetError) {
        if let existing = profiles[profile.id] {
            let existingWeights = existing.domains.flatMap(\.controls).map { ($0.id, $0.weight) }
            let newWeights = profile.domains.flatMap(\.controls).map { ($0.id, $0.weight) }
            let controlsRemoved = Set(existing.domains.flatMap(\.controls).map(\.id))
                .subtracting(Set(profile.domains.flatMap(\.controls).map(\.id)))
            let weightsChanged = existingWeights.count != newWeights.count || zip(existingWeights, newWeights).contains { $0.0 != $1.0 || abs($0.1 - $1.1) > 1e-6 }
            if (weightsChanged || !controlsRemoved.isEmpty) && governanceDecision == nil {
                throw FleetError("Governance violation: modifying control weights or removing controls requires a recorded AuditDecision.")
            }
        }
        if let governanceDecision {
            auditDecisions.append(governanceDecision)
            try? storage.save(governanceDecision, namespace: "audit_decisions", id: governanceDecision.id.uuidString)
        }
        profiles[profile.id] = profile
        try? storage.save(profile, namespace: "audit_profiles", id: profile.id)
    }

    public func allProfiles() -> [AuditProfile] {
        profiles.values.sorted { $0.id < $1.id }
    }

    public func profile(_ id: String) -> AuditProfile? { profiles[id] }

    // MARK: - Repository Scanning & Audit Execution (Language-Agnostic)

    public func executeAudit(
        projectID: String,
        repositoryPath: String,
        profileID: String,
        assessments: [ControlAssessment]? = nil,
        discoveredFindings: [AuditFinding] = [],
        evidence: [AuditEvidence] = [],
        targetScore: Double = 85.0,
        provisionalBaselineScore: Double? = nil
    ) async throws(FleetError) -> AuditSnapshot {
        guard let profile = profiles[profileID] else {
            throw FleetError("Audit profile '\(profileID)' not found.")
        }

        let gitMeta = await readGitMetadata(repoPath: repositoryPath)
        let run = AuditRun(
            projectID: projectID,
            repositoryPath: repositoryPath,
            gitBranch: gitMeta.branch,
            commitSHA: gitMeta.commitSHA,
            isDirtyWorkingTree: gitMeta.isDirty,
            profileID: profile.id,
            profileVersion: profile.version,
            scoringVersion: profile.scoringVersion
        )

        for ev in evidence {
            var sanitized = ev
            sanitized.resultSummary = Self.redactSensitiveEvidence(ev.resultSummary)
            sanitized.command = Self.redactSensitiveEvidence(ev.command)
            sanitized.containsSensitiveDataRedacted = (sanitized.resultSummary != ev.resultSummary || sanitized.command != ev.command)
            evidenceStore[sanitized.id] = sanitized
            try? storage.save(sanitized, namespace: "audit_evidence", id: sanitized.id.uuidString)
        }

        // Reconcile findings persistently without duplicating across runs or profiles
        var runFindingIDs: [String] = []
        var newlyDiscovered = 0
        var reopenedRegressions = 0

        for incoming in discoveredFindings {
            runFindingIDs.append(incoming.canonicalFindingID)
            if var existing = findings[incoming.canonicalFindingID] {
                existing.associatedProfileIDs.formUnion(incoming.associatedProfileIDs)
                existing.associatedDomainIDs.formUnion(incoming.associatedDomainIDs)
                existing.evidenceIDs.append(contentsOf: incoming.evidenceIDs)
                if existing.state == .resolved {
                    existing.state = .reopened
                    existing.transitions.append(FindingStateTransition(
                        fromState: .resolved,
                        toState: .reopened,
                        actorID: "audit-engine",
                        reason: "Regression detected in audit run \(run.id.uuidString.prefix(8))",
                        evidenceIDs: incoming.evidenceIDs
                    ))
                    reopenedRegressions += 1
                }
                existing.updatedAt = Date()
                findings[existing.canonicalFindingID] = existing
                try? storage.save(existing, namespace: "audit_findings", id: existing.canonicalFindingID)
            } else {
                var fresh = incoming
                fresh.description = Self.redactSensitiveEvidence(incoming.description)
                if fresh.transitions.isEmpty {
                    fresh.transitions = [FindingStateTransition(fromState: .detected, toState: fresh.state, actorID: "audit-engine", reason: "Initial detection", evidenceIDs: fresh.evidenceIDs)]
                }
                findings[fresh.canonicalFindingID] = fresh
                try? storage.save(fresh, namespace: "audit_findings", id: fresh.canonicalFindingID)
                newlyDiscovered += 1
            }
        }

        // Build control assessments (defaulting unassessed controls strictly to .unknown)
        let providedMap = Dictionary(
            (assessments ?? []).map { ($0.controlID, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        let allControls = profile.domains.flatMap(\.controls)
        let finalAssessments: [ControlAssessment] = allControls.map { ctrl in
            if let provided = providedMap[ctrl.id] {
                return provided
            }
            return ControlAssessment(
                controlID: ctrl.id,
                domainID: ctrl.domainID,
                status: .unknown,
                weight: ctrl.weight,
                rationale: "No deterministic or verified evidence provided; kept as unknown."
            )
        }

        let previous = snapshots.last { $0.run.projectID == projectID && $0.run.profileID == profileID }
        let breakdown = computeScoreBreakdown(
            projectID: projectID,
            profile: profile,
            assessments: finalAssessments,
            targetScore: targetScore,
            provisionalBaselineScore: provisionalBaselineScore,
            previousSnapshot: previous,
            newlyDiscoveredCount: newlyDiscovered,
            reopenedRegressionsCount: reopenedRegressions
        )

        let snapshot = AuditSnapshot(
            id: UUID(),
            run: run,
            controlAssessments: finalAssessments,
            scoreBreakdown: breakdown,
            findingIDs: runFindingIDs,
            createdAt: Date()
        )
        snapshots.append(snapshot)
        try? storage.save(snapshot, namespace: "audit_snapshots", id: snapshot.id.uuidString)

        let sc = ScoreChange(
            id: UUID(),
            projectID: projectID,
            profileID: profileID,
            fromSnapshotID: previous?.id,
            toSnapshotID: snapshot.id,
            previousScore: previous?.scoreBreakdown.overallVerifiedScore ?? (provisionalBaselineScore ?? 0),
            newScore: breakdown.overallVerifiedScore,
            delta: breakdown.absoluteScoreChange,
            comparable: breakdown.rubricComparableWithPrevious,
            timestamp: Date()
        )
        scoreChanges.append(sc)
        return snapshot
    }

    // MARK: - Findings Lifecycle & Strict Verification Gate (Sections 5 & 6)

    public func transitionFinding(
        canonicalID: String,
        to newState: AuditFindingLifecycleState,
        actorID: String,
        reason: String,
        verification: VerificationResult? = nil,
        governanceDecision: AuditDecision? = nil
    ) throws(FleetError) -> AuditFinding {
        guard var finding = findings[canonicalID] else {
            throw FleetError("Finding '\(canonicalID)' not found.")
        }

        if newState == .resolved {
            guard let ver = verification else {
                throw FleetError("Resolution rejected: independent VerificationResult is required.")
            }
            guard ver.verifierAgentID != ver.implementerAgentID else {
                throw FleetError("Resolution rejected: implementer '\(ver.implementerAgentID)' cannot be the sole verifier.")
            }
            guard ver.passed && !ver.regressionDetected else {
                finding.state = finding.state == .resolved ? .reopened : .blocked
                finding.transitions.append(FindingStateTransition(
                    fromState: finding.state, toState: .blocked, actorID: actorID,
                    reason: "Verification failed or detected regression: \(ver.summary)"
                ))
                findings[canonicalID] = finding
                try? storage.save(finding, namespace: "audit_findings", id: canonicalID)
                throw FleetError("Verification failed: finding remains unresolved.")
            }
            let validEvidence = ver.evidence.filter(\.qualifiesForVerifiedClosure)
            guard !validEvidence.isEmpty else {
                throw FleetError("Resolution rejected: scripts, docs, plans, or unsupported model claims cannot close findings.")
            }
            for ev in validEvidence {
                evidenceStore[ev.id] = ev
                finding.evidenceIDs.append(ev.id)
                try? storage.save(ev, namespace: "audit_evidence", id: ev.id.uuidString)
            }
        }

        if newState == .riskAccepted {
            guard governanceDecision != nil else {
                throw FleetError("Risk acceptance requires a recorded AuditDecision.")
            }
            riskAcceptances.append(RiskAcceptance(id: UUID(), findingID: canonicalID, approverID: actorID, justification: reason, expiresAt: Date().addingTimeInterval(60 * 60 * 24 * 30), timestamp: Date()))
        }

        let prevState = finding.state
        finding.state = newState
        finding.updatedAt = Date()
        finding.transitions.append(FindingStateTransition(
            fromState: prevState, toState: newState, actorID: actorID, reason: reason,
            evidenceIDs: verification?.evidence.map(\.id) ?? []
        ))
        findings[canonicalID] = finding
        try? storage.save(finding, namespace: "audit_findings", id: canonicalID)
        return finding
    }

    public func lowerFindingSeverity(canonicalID: String, to newSeverity: AuditSeverity, decision: AuditDecision?) throws(FleetError) -> AuditFinding {
        guard let decision else {
            throw FleetError("Governance violation: lowering finding severity requires a recorded AuditDecision.")
        }
        guard var finding = findings[canonicalID] else {
            throw FleetError("Finding '\(canonicalID)' not found.")
        }
        auditDecisions.append(decision)
        try? storage.save(decision, namespace: "audit_decisions", id: decision.id.uuidString)
        finding.severity = newSeverity
        finding.updatedAt = Date()
        findings[canonicalID] = finding
        try? storage.save(finding, namespace: "audit_findings", id: canonicalID)
        return finding
    }

    // MARK: - Transparent Scoring Engine (Section 7)

    private func computeScoreBreakdown(
        projectID: String,
        profile: AuditProfile,
        assessments: [ControlAssessment],
        targetScore: Double,
        provisionalBaselineScore: Double?,
        previousSnapshot: AuditSnapshot?,
        newlyDiscoveredCount: Int,
        reopenedRegressionsCount: Int
    ) -> TransparentScoreBreakdown {
        let totalWeight = max(0.0001, assessments.reduce(0.0) { $0 + $1.weight })
        let earnedWeight = assessments.reduce(0.0) { $0 + ($1.weight * $1.status.verifiedScoreFraction) }
        let overallVerified = (earnedWeight / totalWeight) * 100.0

        let assessedWeight = assessments.filter { !$0.status.isUnknown }.reduce(0.0) { $0 + $1.weight }
        let evidenceCoverage = (assessedWeight / totalWeight) * 100.0
        let unknownCount = assessments.filter { $0.status.isUnknown }.count

        var domainScores: [String: Double] = [:]
        for domain in profile.domains {
            let dAssess = assessments.filter { $0.domainID == domain.id }
            let dW = max(0.0001, dAssess.reduce(0.0) { $0 + $1.weight })
            let dE = dAssess.reduce(0.0) { $0 + ($1.weight * $1.status.verifiedScoreFraction) }
            domainScores[domain.id] = (dE / dW) * 100.0
        }

        var controlScores: [String: Double] = [:]
        for a in assessments {
            controlScores[a.controlID] = a.status.verifiedScoreFraction * 100.0
        }

        let projectFindings = findings.values.filter { $0.projectID == projectID && $0.associatedProfileIDs.contains(profile.id) }
        let confirmedCount = projectFindings.filter { $0.state == .confirmed || $0.state == .detected || $0.state == .reopened }.count
        let resolvedCount = projectFindings.filter { $0.state == .resolved }.count
        let deferredRiskCount = projectFindings.filter { $0.state == .deferred || $0.state == .riskAccepted }.count
        let hasCriticalOpen = projectFindings.contains {
            ($0.severity == .critical || $0.severity == .high) &&
            ($0.state != .resolved && $0.state != .falsePositive)
        }

        let mandatoryControls = Set(profile.domains.flatMap(\.controls).filter(\.isMandatoryGate).map(\.id))
        let mandatoryPassed = assessments
            .filter { mandatoryControls.contains($0.controlID) }
            .allSatisfy { if case .passed = $0.status { true } else { false } } && !hasCriticalOpen

        var comparable = true
        var discontinuity: String? = nil
        if let prev = previousSnapshot {
            if prev.run.profileVersion != profile.version || prev.run.scoringVersion != profile.scoringVersion {
                comparable = false
                discontinuity = "Rubric/scoring version changed (\(prev.run.profileVersion)/\(prev.run.scoringVersion) -> \(profile.version)/\(profile.scoringVersion))."
            }
        }

        let prevScore = previousSnapshot?.scoreBreakdown.overallVerifiedScore ?? (provisionalBaselineScore ?? 0.0)
        let confidence = min(1.0, evidenceCoverage / 100.0)

        return TransparentScoreBreakdown(
            overallVerifiedScore: (overallVerified * 10).rounded() / 10,
            provisionalBaselineScore: provisionalBaselineScore,
            targetScore: targetScore,
            remainingGapToObjective: max(0, ((targetScore - overallVerified) * 10).rounded() / 10),
            absoluteScoreChange: ((overallVerified - prevScore) * 10).rounded() / 10,
            domainScores: domainScores,
            controlScores: controlScores,
            weightedEvidenceCoveragePercent: (evidenceCoverage * 10).rounded() / 10,
            unknownControlCount: unknownCount,
            confidenceScore: confidence,
            confidenceRationale: "Confidence equals weighted verified evidence coverage (\(String(format: "%.1f%%", evidenceCoverage))); \(unknownCount) unknown control(s) excluded from passing credit.",
            formulaExplanation: "Score = 100 * sum(control.weight * control.verifiedFraction) / sum(control.weight). Unknown controls contribute 0.0.",
            confirmedFindingsCount: confirmedCount,
            verifiedResolvedCount: resolvedCount,
            newlyDiscoveredCount: newlyDiscoveredCount,
            reopenedRegressionsCount: reopenedRegressionsCount,
            deferredAndAcceptedRiskCount: deferredRiskCount,
            mandatoryGatesPassed: mandatoryPassed,
            rubricComparableWithPrevious: comparable,
            discontinuityReason: discontinuity
        )
    }

    // MARK: - Section 10: Bounded Autonomous Improvement Loop

    public func runBoundedImprovementLoop(
        objective: ImprovementObjective,
        repositoryPath: String,
        stepHandler: (Int, AuditSnapshot) async throws -> (assessments: [ControlAssessment], evidence: [AuditEvidence], costUSD: Double, tokens: Int)
    ) async throws -> [ImprovementCycle] {
        objectives[objective.id] = objective
        try? storage.save(objective, namespace: "audit_objectives", id: objective.id.uuidString)

        var currentSnap = try await executeAudit(
            projectID: objective.projectID,
            repositoryPath: repositoryPath,
            profileID: objective.profileID,
            targetScore: objective.targetScore,
            provisionalBaselineScore: objective.baselineScore
        )

        var executedCycles: [ImprovementCycle] = []
        var totalCost = 0.0
        var stagnantCount = 0

        for iter in 1...max(1, objective.maxIterations) {
            if totalCost >= objective.maxCostUSD {
                break
            }
            let started = Date()
            let step = try await stepHandler(iter, currentSnap)
            totalCost += step.costUSD

            let nextSnap = try await executeAudit(
                projectID: objective.projectID,
                repositoryPath: repositoryPath,
                profileID: objective.profileID,
                assessments: step.assessments,
                evidence: step.evidence,
                targetScore: objective.targetScore,
                provisionalBaselineScore: objective.baselineScore
            )

            let prevScore = currentSnap.scoreBreakdown.overallVerifiedScore
            let newScore = nextSnap.scoreBreakdown.overallVerifiedScore
            if newScore <= prevScore { stagnantCount += 1 } else { stagnantCount = 0 }

            var stopReason: String? = nil
            if newScore >= objective.targetScore && nextSnap.scoreBreakdown.mandatoryGatesPassed {
                stopReason = "Target score and mandatory acceptance gates satisfied"
            } else if totalCost >= objective.maxCostUSD {
                stopReason = "Cost budget exhausted ($\(String(format: "%.2f", totalCost)) >= $\(String(format: "%.2f", objective.maxCostUSD)))"
            } else if stagnantCount >= 2 {
                stopReason = "Progress stalled across consecutive cycles"
            }

            let cycle = ImprovementCycle(
                id: UUID(),
                objectiveID: objective.id,
                cycleNumber: iter,
                previousScore: prevScore,
                newScore: newScore,
                findingsAddressed: nextSnap.findingIDs,
                findingsResolved: [],
                regressionsIntroduced: [],
                costUSD: step.costUSD,
                tokensUsed: step.tokens,
                elapsedSeconds: Date().timeIntervalSince(started),
                stopReason: stopReason,
                timestamp: Date()
            )
            executedCycles.append(cycle)
            cycles.append(cycle)
            try? storage.save(cycle, namespace: "audit_cycles", id: cycle.id.uuidString)
            currentSnap = nextSnap
            if stopReason != nil { break }
        }
        return executedCycles
    }

    // MARK: - Section 14: Portable Exports (reports/audits/) & Backup/Restore

    public func exportPortableArtifacts(to projectPath: String, publicSanitized: Bool = true) throws -> URL {
        let base = URL(fileURLWithPath: projectPath).appendingPathComponent("reports/audits", isDirectory: true)
        let subdirs = ["profiles", "findings", "baselines", "runs", "evidence", "improvement-history", "latest"]
        for d in subdirs {
            try FileManager.default.createDirectory(at: base.appendingPathComponent(d, isDirectory: true), withIntermediateDirectories: true)
        }

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]

        let allF = allFindings().map { f -> AuditFinding in
            guard publicSanitized else { return f }
            var copy = f
            copy.description = Self.redactSensitiveEvidence(f.description)
            copy.reproducibilityInfo = Self.redactSensitiveEvidence(f.reproducibilityInfo)
            return copy
        }
        try enc.encode(allF).write(to: base.appendingPathComponent("findings/findings.json"), options: .atomic)
        try enc.encode(allProfiles()).write(to: base.appendingPathComponent("profiles/profiles.json"), options: .atomic)
        try enc.encode(snapshots).write(to: base.appendingPathComponent("runs/snapshots.json"), options: .atomic)
        try enc.encode(cycles).write(to: base.appendingPathComponent("improvement-history/cycles.json"), options: .atomic)

        let csvRows = ["id,severity,state,title,control_id"] + allF.map {
            "\($0.canonicalFindingID),\($0.severity.rawValue),\($0.state.rawValue),\"\($0.title.replacingOccurrences(of: "\"", with: "'"))\",\($0.controlID)"
        }
        try Data(csvRows.joined(separator: "\n").utf8).write(to: base.appendingPathComponent("latest/findings.csv"), options: .atomic)

        let md = """
        # Fleet Audit & Assurance Report
        - Profiles: \(profiles.count)
        - Snapshots: \(snapshots.count)
        - Canonical Findings: \(allF.count)
        - Improvement Cycles: \(cycles.count)
        """
        try Data(md.utf8).write(to: base.appendingPathComponent("latest/summary.md"), options: .atomic)

        let html = """
        <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Fleet Audit & Assurance</title></head>
        <body><h1>Fleet Audit &amp; Assurance</h1><p>Snapshots: \(snapshots.count) · Findings: \(allF.count)</p></body></html>
        """
        try Data(html.utf8).write(to: base.appendingPathComponent("latest/index.html"), options: .atomic)
        return base
    }

    public func exportDatabaseBackupJSON() throws -> Data {
        struct Backup: Codable {
            var profiles: [AuditProfile]
            var findings: [AuditFinding]
            var snapshots: [AuditSnapshot]
            var cycles: [ImprovementCycle]
        }
        return try JSONEncoder().encode(Backup(profiles: allProfiles(), findings: allFindings(), snapshots: snapshots, cycles: cycles))
    }

    public func restoreFromBackupJSON(_ data: Data) throws {
        struct Backup: Codable {
            var profiles: [AuditProfile]
            var findings: [AuditFinding]
            var snapshots: [AuditSnapshot]
            var cycles: [ImprovementCycle]
        }
        let decoded = try JSONDecoder().decode(Backup.self, from: data)
        for p in decoded.profiles { profiles[p.id] = p; try? storage.save(p, namespace: "audit_profiles", id: p.id) }
        for f in decoded.findings { findings[f.canonicalFindingID] = f; try? storage.save(f, namespace: "audit_findings", id: f.canonicalFindingID) }
        snapshots = decoded.snapshots
        for s in snapshots { try? storage.save(s, namespace: "audit_snapshots", id: s.id.uuidString) }
        cycles = decoded.cycles
    }

    // MARK: - Section 15: Initial Fleet Self-Audit Pilot

    public func runFleetSelfAuditPilot(projectPath: String) async throws -> [AuditSnapshot] {
        // Import November 28, 2026 architecture audit as provisional baselines (57/100 arch, 58/100 data)
        let importedP0 = AuditFinding(
            canonicalFindingID: AuditFinding.makeCanonicalID(projectID: "fleet", controlID: "DATA-01", title: "ControlPlaneRuntime defaults to in-memory SQLite storage in production FleetStore", primaryFile: "Sources/Fleet/FleetStore.swift"),
            projectID: "fleet",
            title: "ControlPlaneRuntime defaults to in-memory SQLite storage in production FleetStore",
            description: "Imported provisional finding from Nov 28, 2026 architecture audit (ARCH-P0-001).",
            severity: .critical,
            confidence: 0.9,
            state: .confirmed,
            associatedProfileIDs: ["system_architecture", "data_architecture"],
            associatedDomainIDs: ["arch.modularity", "data.persistence"],
            controlID: "DATA-01",
            affectedFiles: ["Sources/Fleet/FleetStore.swift", "Sources/FleetCore/CommandRuntime/ControlPlaneRuntime.swift"],
            reproducibilityInfo: "Inspect FleetStore.swift ControlPlaneRuntime initialization",
            isProvisional: true
        )

        let pilotProfiles: [(String, Double?)] = [
            ("system_architecture", 57.0),
            ("data_architecture", 58.0),
            ("software_quality", nil),
            ("security", nil),
            ("privacy", nil),
        ]

        var results: [AuditSnapshot] = []
        for (pid, provScore) in pilotProfiles {
            let snap = try await executeAudit(
                projectID: "fleet",
                repositoryPath: projectPath,
                profileID: pid,
                discoveredFindings: pid == "system_architecture" || pid == "data_architecture" ? [importedP0] : [],
                targetScore: 85.0,
                provisionalBaselineScore: provScore
            )
            results.append(snap)
        }
        _ = try? exportPortableArtifacts(to: projectPath, publicSanitized: true)
        return results
    }

    // MARK: - Queries & Helpers

    public func allFindings() -> [AuditFinding] { findings.values.sorted { $0.canonicalFindingID < $1.canonicalFindingID } }
    public func allSnapshots() -> [AuditSnapshot] { snapshots }
    public func allCycles() -> [ImprovementCycle] { cycles }
    public func findings(forProjectID projectID: String) -> [AuditFinding] {
        findings.values.filter { $0.projectID == projectID }.sorted { $0.canonicalFindingID < $1.canonicalFindingID }
    }
    public func snapshots(forProjectID projectID: String) -> [AuditSnapshot] {
        snapshots.filter { $0.run.projectID == projectID }
    }
    public func cycles(forProjectID projectID: String) -> [ImprovementCycle] {
        let projectObjIDs = Set(objectives.values.filter { $0.projectID == projectID }.map(\.id))
        return cycles.filter { projectObjIDs.contains($0.objectiveID) }
    }
    public func allDecisions() -> [AuditDecision] { auditDecisions }
    public func allRiskAcceptances() -> [RiskAcceptance] { riskAcceptances }

    private func readGitMetadata(repoPath: String) async -> (branch: String, commitSHA: String, isDirty: Bool) {
        let br = (try? await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "rev-parse", "--abbrev-ref", "HEAD"], timeout: 5))?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown"
        let sha = (try? await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "rev-parse", "--short", "HEAD"], timeout: 5))?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown"
        let st = (try? await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "status", "--porcelain"], timeout: 5))?.stdout ?? ""
        return (br, sha, !st.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    // MARK: - Default Profiles (All 12 Categories)

    public static let defaultProfiles: [AuditProfile] = [
        AuditProfile(
            id: "system_architecture", kind: .systemArchitecture, title: "System Architecture",
            domains: [AuditDomain(id: "arch.modularity", name: "Modularity & Boundaries", weight: 1.0, controls: [
                AuditControl(id: "ARCH-01", domainID: "arch.modularity", title: "Core/UI Separation", description: "Domain logic resides in core library rather than UI views.", weight: 0.5, severity: .high, isMandatoryGate: true),
                AuditControl(id: "ARCH-02", domainID: "arch.modularity", title: "Single Authoritative Execution State", description: "UI and CLI share one authoritative orchestration state.", weight: 0.5, severity: .high)
            ])]
        ),
        AuditProfile(
            id: "data_architecture", kind: .dataArchitecture, title: "Data Architecture",
            domains: [AuditDomain(id: "data.persistence", name: "Persistence & Integrity", weight: 1.0, controls: [
                AuditControl(id: "DATA-01", domainID: "data.persistence", title: "Durable Production Storage", description: "Production entrypoints use durable storage rather than ephemeral in-memory defaults.", weight: 0.6, severity: .critical, isMandatoryGate: true),
                AuditControl(id: "DATA-02", domainID: "data.persistence", title: "Schema Migration & Backup Safety", description: "Versioned migrations and backup/restore round-trips succeed.", weight: 0.4, severity: .high)
            ])]
        ),
        AuditProfile(
            id: "software_quality", kind: .softwareQuality, title: "Software Quality",
            domains: [AuditDomain(id: "qual.tests", name: "Test & Build Verification", weight: 1.0, controls: [
                AuditControl(id: "QUAL-01", domainID: "qual.tests", title: "Automated Test Suite Pass", description: "Unit and integration tests pass deterministically.", weight: 1.0, severity: .high, isMandatoryGate: true)
            ])]
        ),
        AuditProfile(
            id: "security", kind: .security, title: "Security",
            domains: [AuditDomain(id: "sec.controls", name: "Secrets, Auth & Injection", weight: 1.0, controls: [
                AuditControl(id: "SEC-01", domainID: "sec.controls", title: "Secrets & Credential Redaction", description: "Credentials are excluded from model context and public exports.", weight: 0.5, severity: .critical, isMandatoryGate: true),
                AuditControl(id: "SEC-02", domainID: "sec.controls", title: "Input Validation & Access Boundaries", description: "Path traversal, injection, and privilege escalation are blocked.", weight: 0.5, severity: .high, isMandatoryGate: true)
            ])]
        ),
        AuditProfile(
            id: "privacy", kind: .privacy, title: "Privacy",
            domains: [AuditDomain(id: "priv.controls", name: "Data Minimization & Isolation", weight: 1.0, controls: [
                AuditControl(id: "PRIV-01", domainID: "priv.controls", title: "Prompt & Context Leakage Prevention", description: "PII and private project data are redacted before external model dispatch.", weight: 0.5, severity: .critical, isMandatoryGate: true),
                AuditControl(id: "PRIV-02", domainID: "priv.controls", title: "Project & Tenant Isolation", description: "Cross-project memory and artifact leakage is prevented.", weight: 0.5, severity: .high, isMandatoryGate: true)
            ])]
        ),
        AuditProfile(
            id: "reliability_and_fault_tolerance", kind: .reliabilityAndFaultTolerance, title: "Reliability & Fault Tolerance",
            domains: [AuditDomain(id: "rel.recovery", name: "Fault Recovery", weight: 1.0, controls: [
                AuditControl(id: "REL-01", domainID: "rel.recovery", title: "Circuit Breakers & Checkpointing", description: "Transient and correlated faults recover without losing verified work.", weight: 1.0, severity: .high)
            ])]
        ),
        AuditProfile(
            id: "performance", kind: .performance, title: "Performance",
            domains: [AuditDomain(id: "perf.latency", name: "Latency & Throughput", weight: 1.0, controls: [
                AuditControl(id: "PERF-01", domainID: "perf.latency", title: "Bounded Execution Latency", description: "Critical paths meet latency budgets.", weight: 1.0, severity: .medium)
            ])]
        ),
        AuditProfile(
            id: "scalability", kind: .scalability, title: "Scalability",
            domains: [AuditDomain(id: "scale.conc", name: "Concurrency & Load", weight: 1.0, controls: [
                AuditControl(id: "SCALE-01", domainID: "scale.conc", title: "Capacity-Aware Concurrency", description: "Scheduler scales within hardware memory and queue bounds.", weight: 1.0, severity: .medium)
            ])]
        ),
        AuditProfile(
            id: "ux_ui_and_accessibility", kind: .uxUiAndAccessibility, title: "UX/UI & Accessibility",
            domains: [AuditDomain(id: "ux.a11y", name: "Accessibility & Clarity", weight: 1.0, controls: [
                AuditControl(id: "UX-01", domainID: "ux.a11y", title: "Non-Color Severity Indicators", description: "Severity and status use text/icons in addition to semantic color.", weight: 1.0, severity: .medium)
            ])]
        ),
        AuditProfile(
            id: "ai_orchestration_and_model_intelligence", kind: .aiOrchestrationAndModelIntelligence, title: "AI Orchestration & Model Intelligence",
            domains: [AuditDomain(id: "ai.eval", name: "Independent Verification", weight: 1.0, controls: [
                AuditControl(id: "AI-01", domainID: "ai.eval", title: "Independent Evaluator Separation", description: "Implementation agents cannot solely approve their own work.", weight: 1.0, severity: .high, isMandatoryGate: true)
            ])]
        ),
        AuditProfile(
            id: "dev_ops_and_release_engineering", kind: .devOpsAndReleaseEngineering, title: "DevOps & Release Engineering",
            domains: [AuditDomain(id: "devops.rel", name: "Release & Git Hygiene", weight: 1.0, controls: [
                AuditControl(id: "DEVOPS-01", domainID: "devops.rel", title: "Isolated Worktrees & Protected Main", description: "Main branch merges require explicit authorization and passing tests.", weight: 1.0, severity: .high, isMandatoryGate: true)
            ])]
        ),
        AuditProfile(
            id: "custom_user_defined", kind: .customUserDefined, title: "Custom Audit",
            domains: [AuditDomain(id: "custom.base", name: "Custom Domain", weight: 1.0, controls: [
                AuditControl(id: "CUST-01", domainID: "custom.base", title: "Custom Baseline Check", description: "User-defined engineering control.", weight: 1.0, severity: .medium)
            ])]
        ),
    ]
}
