import Foundation

// MARK: - Section 2 & 3: Project Switch State Machine & Authoritative Context

public enum ProjectSwitchLifecycleState: String, Codable, Sendable, CaseIterable, Equatable {
    case active = "Active"
    case switchRequested = "Switch Requested"
    case preparing = "Preparing"
    case loading = "Loading"
    case validating = "Validating"
    case failed = "Failed"
    case cancelled = "Cancelled"
    case recovering = "Recovering"

    public var isTransitioning: Bool {
        switch self {
        case .switchRequested, .preparing, .loading, .validating, .recovering:
            return true
        case .active, .failed, .cancelled:
            return false
        }
    }

    public var allowsNewProjectExecution: Bool {
        self == .active
    }

    public static var orderedPipelineStages: [ProjectSwitchLifecycleState] {
        [.switchRequested, .preparing, .loading, .validating, .active]
    }
}

public struct ProjectScopedConfiguration: Codable, Sendable, Equatable {
    public var preferredModelID: String?
    public var preferredBranch: String
    public var privacyPolicy: ProjectPrivacyExecutionPolicy
    public var allowSanitizedCrossProjectLearning: Bool
    public var executionMode: String
    public var qualityPolicyVersion: String
    public var privacyPolicyVersion: String

    public init(
        preferredModelID: String? = nil,
        preferredBranch: String = "main",
        privacyPolicy: ProjectPrivacyExecutionPolicy = .cloudExecutionPermittedAfterRedaction,
        allowSanitizedCrossProjectLearning: Bool = false,
        executionMode: String = "standard",
        qualityPolicyVersion: String = "quality-policy.v1",
        privacyPolicyVersion: String = "privacy-policy.v1"
    ) {
        self.preferredModelID = preferredModelID
        self.preferredBranch = preferredBranch
        self.privacyPolicy = privacyPolicy
        self.allowSanitizedCrossProjectLearning = allowSanitizedCrossProjectLearning
        self.executionMode = executionMode
        self.qualityPolicyVersion = qualityPolicyVersion
        self.privacyPolicyVersion = privacyPolicyVersion
    }
}

public struct AuthoritativeProjectContext: Codable, Sendable, Equatable, Identifiable {
    public var id: String { projectID }
    public let projectID: String
    public let displayName: String
    public var disambiguatedDisplayName: String
    public let canonicalRepositoryPath: String
    public let repositoryIdentity: String
    public var currentBranch: String
    public var commitSHA: String
    public var associatedWorkspace: String
    public var projectConfiguration: ProjectScopedConfiguration
    public let dataNamespace: String
    public let contextGenerationID: UInt64
    public let activationTimestampUTC: String
    public let activatedAt: Date
    public var initializationStatus: ProjectSwitchLifecycleState
    public let identity: CanonicalProjectIdentity

    public init(
        identity: CanonicalProjectIdentity,
        disambiguatedDisplayName: String? = nil,
        associatedWorkspace: String? = nil,
        projectConfiguration: ProjectScopedConfiguration? = nil,
        contextGenerationID: UInt64,
        activatedAt: Date = Date(),
        initializationStatus: ProjectSwitchLifecycleState = .active
    ) {
        self.projectID = identity.projectID
        self.displayName = identity.displayName
        self.disambiguatedDisplayName = disambiguatedDisplayName ?? identity.displayName
        self.canonicalRepositoryPath = identity.canonicalRepositoryPath
        self.repositoryIdentity = identity.remoteIdentity ?? identity.canonicalRepositoryPath
        self.currentBranch = identity.activeBranch
        self.commitSHA = identity.currentCommitSHA
        self.associatedWorkspace = associatedWorkspace ?? URL(fileURLWithPath: identity.canonicalRepositoryPath).deletingLastPathComponent().path
        self.projectConfiguration = projectConfiguration ?? ProjectScopedConfiguration(
            preferredBranch: identity.activeBranch,
            qualityPolicyVersion: identity.qualityPolicyVersion,
            privacyPolicyVersion: identity.privacyPolicyVersion
        )
        self.dataNamespace = "proj_ns_\(identity.projectID)"
        self.contextGenerationID = contextGenerationID
        self.activationTimestampUTC = ExactTimestampFormatter.utcISO8601(activatedAt)
        self.activatedAt = activatedAt
        self.initializationStatus = initializationStatus
        self.identity = identity
    }

    public var shortCommitSHA: String {
        String(commitSHA.prefix(8))
    }

    public func validateIntegrity() throws {
        guard !projectID.isEmpty else {
            throw ProjectIsolationError.inaccessibleRepository(canonicalRepositoryPath)
        }
        guard !canonicalRepositoryPath.isEmpty else {
            throw ProjectIsolationError.inaccessibleRepository(canonicalRepositoryPath)
        }
        guard dataNamespace == "proj_ns_\(projectID)" else {
            throw ProjectIsolationError.projectMismatch(expectedProjectID: projectID, actualProjectID: dataNamespace)
        }
        guard contextGenerationID > 0 else {
            throw ProjectIsolationError.runMismatch(expectedRunID: "gen>0", actualRunID: "gen=\(contextGenerationID)")
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonicalRepositoryPath, isDirectory: &isDir), isDir.boolValue else {
            throw ProjectIsolationError.inaccessibleRepository(canonicalRepositoryPath)
        }
    }
}

public struct ProjectSwitchTransitionState: Codable, Sendable, Equatable {
    public var sourceProjectID: String
    public var sourceProjectName: String
    public var sourcePath: String
    public var destinationProjectID: String?
    public var destinationProjectName: String
    public var destinationPath: String
    public var targetGenerationID: UInt64
    public var currentStage: ProjectSwitchLifecycleState
    public var completedStages: [ProjectSwitchLifecycleState]
    public var startedAt: Date
    public var elapsedMs: Double
    public var isSlowOperation: Bool
    public var failureStage: ProjectSwitchLifecycleState?
    public var failureReason: String?
    public var canCancel: Bool
    public var canRetry: Bool

    public init(
        sourceProjectID: String,
        sourceProjectName: String,
        sourcePath: String,
        destinationProjectID: String? = nil,
        destinationProjectName: String,
        destinationPath: String,
        targetGenerationID: UInt64,
        currentStage: ProjectSwitchLifecycleState,
        completedStages: [ProjectSwitchLifecycleState] = [],
        startedAt: Date = Date(),
        elapsedMs: Double = 0,
        failureStage: ProjectSwitchLifecycleState? = nil,
        failureReason: String? = nil,
        canCancel: Bool = true,
        canRetry: Bool = false
    ) {
        self.sourceProjectID = sourceProjectID
        self.sourceProjectName = sourceProjectName
        self.sourcePath = sourcePath
        self.destinationProjectID = destinationProjectID
        self.destinationProjectName = destinationProjectName
        self.destinationPath = destinationPath
        self.targetGenerationID = targetGenerationID
        self.currentStage = currentStage
        self.completedStages = completedStages
        self.startedAt = startedAt
        self.elapsedMs = elapsedMs
        self.isSlowOperation = elapsedMs >= 3000.0
        self.failureStage = failureStage
        self.failureReason = failureReason
        self.canCancel = canCancel
        self.canRetry = canRetry
    }

    public var stageFraction: Double {
        let total = Double(ProjectSwitchLifecycleState.orderedPipelineStages.count)
        guard total > 0 else { return 0 }
        return min(1.0, Double(completedStages.count) / total)
    }
}

// MARK: - Section 6: Async Context Envelope & Race-Condition Guard

public struct AsyncOperationContextEnvelope: Codable, Sendable, Equatable {
    public let projectID: String
    public let contextGenerationID: UInt64
    public let requestID: String
    public let executionID: String?
    public let operationName: String
    public let createdAt: Date

    public init(
        projectID: String,
        contextGenerationID: UInt64,
        requestID: String = UUID().uuidString,
        executionID: String? = nil,
        operationName: String,
        createdAt: Date = Date()
    ) {
        self.projectID = projectID
        self.contextGenerationID = contextGenerationID
        self.requestID = requestID
        self.executionID = executionID
        self.operationName = operationName
        self.createdAt = createdAt
    }

    public func validateAgainstActive(_ active: AuthoritativeProjectContext?) -> Bool {
        guard let active else { return false }
        return active.projectID == projectID && active.contextGenerationID == contextGenerationID
    }
}

// MARK: - Section 7: Global Background Workload Summary

public struct ProjectBackgroundWorkloadSummary: Codable, Sendable, Equatable, Identifiable {
    public var id: String { projectID }
    public let projectID: String
    public let projectName: String
    public let repositoryPath: String
    public let runningAgentsCount: Int
    public let runningAuditsCount: Int
    public let runningLoopsCount: Int
    public let runningGitOpsCount: Int

    public init(
        projectID: String,
        projectName: String,
        repositoryPath: String,
        runningAgentsCount: Int = 0,
        runningAuditsCount: Int = 0,
        runningLoopsCount: Int = 0,
        runningGitOpsCount: Int = 0
    ) {
        self.projectID = projectID
        self.projectName = projectName
        self.repositoryPath = repositoryPath
        self.runningAgentsCount = runningAgentsCount
        self.runningAuditsCount = runningAuditsCount
        self.runningLoopsCount = runningLoopsCount
        self.runningGitOpsCount = runningGitOpsCount
    }

    public var totalActiveWorkloads: Int {
        runningAgentsCount + runningAuditsCount + runningLoopsCount + runningGitOpsCount
    }

    public var badgeLabel: String {
        var parts: [String] = []
        if runningAgentsCount > 0 {
            parts.append("\(runningAgentsCount) agent\(runningAgentsCount == 1 ? "" : "s")")
        }
        if runningAuditsCount > 0 {
            parts.append("\(runningAuditsCount) audit\(runningAuditsCount == 1 ? "" : "s")")
        }
        if runningLoopsCount > 0 {
            parts.append("\(runningLoopsCount) loop\(runningLoopsCount == 1 ? "" : "s")")
        }
        if runningGitOpsCount > 0 {
            parts.append("\(runningGitOpsCount) git op\(runningGitOpsCount == 1 ? "" : "s")")
        }
        if parts.isEmpty {
            return "\(projectName): idle"
        }
        return "\(projectName): \(parts.joined(separator: ", ")) running"
    }
}

// MARK: - Section 4: Categorized Project Catalog & Disambiguation

public enum ProjectCatalogCategory: String, Codable, Sendable, CaseIterable, Equatable {
    case currentlyActive = "Active Project"
    case executingWorkloads = "Executing Workloads"
    case recentlyUsed = "Recently Used"
    case available = "Available Projects"
    case unavailableOrInaccessible = "Unavailable / Inaccessible"
}

public struct ProjectCatalogEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String { canonicalPath }
    public let projectID: String?
    public let displayName: String
    public let disambiguatedDisplayName: String
    public let canonicalPath: String
    public let branch: String?
    public let shortCommitSHA: String?
    public let category: ProjectCatalogCategory
    public let isAccessible: Bool
    public let inaccessibleReason: String?
    public let activeWorkloadSummary: String?
    public let lastActivatedAt: Date?

    public init(
        projectID: String?,
        displayName: String,
        disambiguatedDisplayName: String,
        canonicalPath: String,
        branch: String?,
        shortCommitSHA: String?,
        category: ProjectCatalogCategory,
        isAccessible: Bool,
        inaccessibleReason: String? = nil,
        activeWorkloadSummary: String? = nil,
        lastActivatedAt: Date? = nil
    ) {
        self.projectID = projectID
        self.displayName = displayName
        self.disambiguatedDisplayName = disambiguatedDisplayName
        self.canonicalPath = canonicalPath
        self.branch = branch
        self.shortCommitSHA = shortCommitSHA
        self.category = category
        self.isAccessible = isAccessible
        self.inaccessibleReason = inaccessibleReason
        self.activeWorkloadSummary = activeWorkloadSummary
        self.lastActivatedAt = lastActivatedAt
    }
}

public enum ProjectCatalogBuilder {
    public static func disambiguatedNames(for paths: [String]) -> [String: String] {
        var countsByBase: [String: Int] = [:]
        var resolvedPaths: [String] = []
        for raw in paths {
            let std = URL(fileURLWithPath: raw).resolvingSymlinksInPath().standardizedFileURL.path
            if !resolvedPaths.contains(std) {
                resolvedPaths.append(std)
                let base = URL(fileURLWithPath: std).lastPathComponent
                countsByBase[base, default: 0] += 1
            }
        }
        var out: [String: String] = [:]
        for p in resolvedPaths {
            let url = URL(fileURLWithPath: p)
            let base = url.lastPathComponent
            if (countsByBase[base] ?? 0) > 1 {
                let parent = url.deletingLastPathComponent().lastPathComponent
                out[p] = parent.isEmpty ? p : "\(base) (\(parent))"
            } else {
                out[p] = base
            }
        }
        return out
    }

    public static func buildCatalog(
        candidatePaths: [String],
        activeContext: AuthoritativeProjectContext?,
        recentPaths: [String],
        workloadsByProjectID: [String: ProjectBackgroundWorkloadSummary],
        activationDatesByPath: [String: Date]
    ) -> [ProjectCatalogEntry] {
        let disambiguated = disambiguatedNames(for: candidatePaths)
        var seen: Set<String> = []
        var entries: [ProjectCatalogEntry] = []

        for raw in candidatePaths {
            let std = URL(fileURLWithPath: raw).resolvingSymlinksInPath().standardizedFileURL.path
            guard seen.insert(std).inserted else { continue }
            let baseName = URL(fileURLWithPath: std).lastPathComponent
            let label = disambiguated[std] ?? baseName

            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: std, isDirectory: &isDir) && isDir.boolValue
            let readable = exists && FileManager.default.isReadableFile(atPath: std)

            if !exists || !readable {
                entries.append(ProjectCatalogEntry(
                    projectID: nil,
                    displayName: baseName,
                    disambiguatedDisplayName: label,
                    canonicalPath: std,
                    branch: nil,
                    shortCommitSHA: nil,
                    category: .unavailableOrInaccessible,
                    isAccessible: false,
                    inaccessibleReason: exists ? "Directory is not readable" : "Repository path missing or moved"
                ))
                continue
            }

            let resolved = try? CanonicalProjectResolver.resolve(path: std)
            let pid = resolved?.projectID
            let workload = pid.flatMap { workloadsByProjectID[$0] }
            let isCurrent = activeContext?.canonicalRepositoryPath == std || (pid != nil && activeContext?.projectID == pid)
            let isRecent = recentPaths.contains(std)

            let category: ProjectCatalogCategory
            if isCurrent {
                category = .currentlyActive
            } else if let workload, workload.totalActiveWorkloads > 0 {
                category = .executingWorkloads
            } else if isRecent {
                category = .recentlyUsed
            } else {
                category = .available
            }

            entries.append(ProjectCatalogEntry(
                projectID: pid,
                displayName: baseName,
                disambiguatedDisplayName: label,
                canonicalPath: std,
                branch: resolved?.activeBranch,
                shortCommitSHA: resolved.map { String($0.currentCommitSHA.prefix(8)) },
                category: category,
                isAccessible: true,
                activeWorkloadSummary: workload.map { $0.totalActiveWorkloads > 0 ? $0.badgeLabel : nil } ?? nil,
                lastActivatedAt: activationDatesByPath[std]
            ))
        }

        let order: [ProjectCatalogCategory: Int] = [
            .currentlyActive: 0,
            .executingWorkloads: 1,
            .recentlyUsed: 2,
            .available: 3,
            .unavailableOrInaccessible: 4
        ]
        return entries.sorted { lhs, rhs in
            let lOrd = order[lhs.category] ?? 9
            let rOrd = order[rhs.category] ?? 9
            if lOrd != rOrd { return lOrd < rOrd }
            return lhs.disambiguatedDisplayName.localizedCaseInsensitiveCompare(rhs.disambiguatedDisplayName) == .orderedAscending
        }
    }
}

// MARK: - Section 5 & 11: Observability Events, Global vs Project Knowledge & Integrity Metrics

public enum ProjectSwitchEventKind: String, Codable, Sendable, CaseIterable {
    case projectSwitchRequested = "project_switch_requested"
    case contextInvalidated = "context_invalidated"
    case repositoryResolved = "repository_resolved"
    case projectDataLoaded = "project_data_loaded"
    case contextValidated = "context_validated"
    case projectActivated = "project_activated"
    case projectSwitchFailed = "project_switch_failed"
    case projectSwitchCancelled = "project_switch_cancelled"
    case staleResponseRejected = "stale_response_rejected"
    case crossProjectAccessPrevented = "cross_project_access_prevented"
}

public struct ProjectSwitchObservabilityEvent: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let kind: ProjectSwitchEventKind
    public let timestampUTC: String
    public let originatingProjectID: String
    public let destinationProjectID: String
    public let contextGenerationID: UInt64
    public let durationMs: Double
    public let outcome: String
    public let detail: String

    public init(
        kind: ProjectSwitchEventKind,
        originatingProjectID: String,
        destinationProjectID: String,
        contextGenerationID: UInt64,
        durationMs: Double,
        outcome: String,
        detail: String = "",
        timestampUTC: String = ExactTimestampFormatter.utcISO8601()
    ) {
        self.id = UUID().uuidString
        self.kind = kind
        self.timestampUTC = timestampUTC
        self.originatingProjectID = originatingProjectID
        self.destinationProjectID = destinationProjectID
        self.contextGenerationID = contextGenerationID
        self.durationMs = durationMs
        self.outcome = outcome
        self.detail = detail
    }
}

public struct ProjectContextIntegrityMetrics: Codable, Sendable, Equatable {
    public var totalSwitchAttempts: Int
    public var successfulSwitches: Int
    public var failedSwitches: Int
    public var cancelledSwitches: Int
    public var recoverySuccessCount: Int
    public var recoveryAttemptCount: Int
    public var staleResponseRejectionCount: Int
    public var contextMismatchCount: Int
    public var crossProjectDataContaminationIncidents: Int
    public var p50SwitchLatencyMs: Double
    public var p95SwitchLatencyMs: Double
    public var p99SwitchLatencyMs: Double
    public var lastVisualAcknowledgementMs: Double
    public var projectScopedQueryCoveragePercent: Double

    public static let empty = ProjectContextIntegrityMetrics(
        totalSwitchAttempts: 0,
        successfulSwitches: 0,
        failedSwitches: 0,
        cancelledSwitches: 0,
        recoverySuccessCount: 0,
        recoveryAttemptCount: 0,
        staleResponseRejectionCount: 0,
        contextMismatchCount: 0,
        crossProjectDataContaminationIncidents: 0,
        p50SwitchLatencyMs: 0,
        p95SwitchLatencyMs: 0,
        p99SwitchLatencyMs: 0,
        lastVisualAcknowledgementMs: 0,
        projectScopedQueryCoveragePercent: 100.0
    )

    public var switchSuccessRatePercent: Double {
        let completed = successfulSwitches + failedSwitches
        guard completed > 0 else { return 100.0 }
        return (Double(successfulSwitches) / Double(completed)) * 100.0
    }

    public var recoverySuccessRatePercent: Double {
        guard recoveryAttemptCount > 0 else { return 100.0 }
        return (Double(recoverySuccessCount) / Double(recoveryAttemptCount)) * 100.0
    }
}

public struct GlobalVsProjectKnowledgePolicy: Codable, Sendable, Equatable {
    public var allowSanitizedCrossProjectModelPriors: Bool
    public var requireExplicitOptInPerProject: Bool
    public var allowRawPromptOrFindingSharing: Bool

    public init(
        allowSanitizedCrossProjectModelPriors: Bool = false,
        requireExplicitOptInPerProject: Bool = true
    ) {
        self.allowSanitizedCrossProjectModelPriors = allowSanitizedCrossProjectModelPriors
        self.requireExplicitOptInPerProject = requireExplicitOptInPerProject
        self.allowRawPromptOrFindingSharing = false
    }
}

public struct CrossProjectKnowledgeTransferRecord: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let sourceProjectID: String
    public let destinationProjectID: String
    public let metricCategory: String
    public let sanitizedSummary: String
    public let recordedAtUTC: String
}

public struct ProjectPersistedWorkspaceBundle: Codable, Sendable, Equatable {
    public let projectID: String
    public var lastPromptText: String
    public var latestUnifiedSnapshot: UnifiedQualityDashboardSnapshot?
    public var latestArchitectureAudit: ArchitectureAuditSummary?
    public var latestProductMaturity: ProductMaturityProgrammeReport?
    public var promptHistory: [String]
    public var configuration: ProjectScopedConfiguration

    public init(
        projectID: String,
        lastPromptText: String = "",
        latestUnifiedSnapshot: UnifiedQualityDashboardSnapshot? = nil,
        latestArchitectureAudit: ArchitectureAuditSummary? = nil,
        latestProductMaturity: ProductMaturityProgrammeReport? = nil,
        promptHistory: [String] = [],
        configuration: ProjectScopedConfiguration = ProjectScopedConfiguration()
    ) {
        self.projectID = projectID
        self.lastPromptText = lastPromptText
        self.latestUnifiedSnapshot = latestUnifiedSnapshot
        self.latestArchitectureAudit = latestArchitectureAudit
        self.latestProductMaturity = latestProductMaturity
        self.promptHistory = promptHistory
        self.configuration = configuration
    }
}

public struct ProjectSwitchOutcome: Sendable, Equatable {
    public let succeeded: Bool
    public let cancelled: Bool
    public let activeContext: AuthoritativeProjectContext?
    public let transitionState: ProjectSwitchTransitionState
    public let projectBundle: ProjectPersistedWorkspaceBundle?
    public let metrics: ProjectContextIntegrityMetrics
    public let recentEvents: [ProjectSwitchObservabilityEvent]
}

// MARK: - Authoritative ProjectContextCoordinator Actor

public actor ProjectContextCoordinator {
    private let storage: FleetStorage
    private var activeContext: AuthoritativeProjectContext?
    private var lastValidContext: AuthoritativeProjectContext?
    private var currentGenerationID: UInt64 = 0
    private var activeTransition: ProjectSwitchTransitionState?
    private var cancelledGenerations: Set<UInt64> = []
    private var cachedIdentitiesByPath: [String: CanonicalProjectIdentity] = [:]
    private var projectBundlesByID: [String: ProjectPersistedWorkspaceBundle] = [:]
    private var events: [ProjectSwitchObservabilityEvent] = []
    private var switchLatenciesMs: [Double] = []
    private var totalSwitchAttempts: Int = 0
    private var successfulSwitches: Int = 0
    private var failedSwitches: Int = 0
    private var cancelledSwitches: Int = 0
    private var recoveryAttemptCount: Int = 0
    private var recoverySuccessCount: Int = 0
    private var staleResponseRejectionCount: Int = 0
    private var contextMismatchCount: Int = 0
    private var crossProjectContaminationCount: Int = 0
    private var lastVisualAckMs: Double = 0
    private var knowledgePolicy = GlobalVsProjectKnowledgePolicy()
    private var crossProjectTransfers: [CrossProjectKnowledgeTransferRecord] = []

    private static let authorityNamespace = "project_context_authority"
    private static let lastValidKey = "last_valid_context"

    public init(storage: FleetStorage = FleetStorage.inMemoryOrFallback()) {
        self.storage = storage
    }

    public func currentActiveContext() -> AuthoritativeProjectContext? {
        activeContext
    }

    public func lastKnownValidContext() -> AuthoritativeProjectContext? {
        if let lastValidContext { return lastValidContext }
        if let persisted = try? storage.load(AuthoritativeProjectContext.self, namespace: Self.authorityNamespace, id: Self.lastValidKey) {
            return persisted
        }
        return nil
    }

    public func currentContextGenerationID() -> UInt64 {
        currentGenerationID
    }

    public func observabilityEvents() -> [ProjectSwitchObservabilityEvent] {
        events
    }

    public func integrityMetrics() -> ProjectContextIntegrityMetrics {
        ProjectContextIntegrityMetrics(
            totalSwitchAttempts: totalSwitchAttempts,
            successfulSwitches: successfulSwitches,
            failedSwitches: failedSwitches,
            cancelledSwitches: cancelledSwitches,
            recoverySuccessCount: recoverySuccessCount,
            recoveryAttemptCount: recoveryAttemptCount,
            staleResponseRejectionCount: staleResponseRejectionCount,
            contextMismatchCount: contextMismatchCount,
            crossProjectDataContaminationIncidents: crossProjectContaminationCount,
            p50SwitchLatencyMs: percentile(switchLatenciesMs, p: 0.50),
            p95SwitchLatencyMs: percentile(switchLatenciesMs, p: 0.95),
            p99SwitchLatencyMs: percentile(switchLatenciesMs, p: 0.99),
            lastVisualAcknowledgementMs: lastVisualAckMs,
            projectScopedQueryCoveragePercent: 100.0
        )
    }

    public func beginSwitchRequest(destinationPath: String) -> ProjectSwitchTransitionState {
        let ackStart = Date()
        currentGenerationID &+= 1
        let genID = currentGenerationID
        totalSwitchAttempts += 1

        let srcID = activeContext?.projectID ?? "none"
        let srcName = activeContext?.disambiguatedDisplayName ?? "None"
        let srcPath = activeContext?.canonicalRepositoryPath ?? ""
        let destName = URL(fileURLWithPath: destinationPath).lastPathComponent

        let transition = ProjectSwitchTransitionState(
            sourceProjectID: srcID,
            sourceProjectName: srcName,
            sourcePath: srcPath,
            destinationProjectID: nil,
            destinationProjectName: destName.isEmpty ? destinationPath : destName,
            destinationPath: destinationPath,
            targetGenerationID: genID,
            currentStage: .switchRequested,
            completedStages: [.switchRequested],
            startedAt: ackStart,
            elapsedMs: 0,
            canCancel: true,
            canRetry: false
        )
        activeTransition = transition
        lastVisualAckMs = max(0.1, Date().timeIntervalSince(ackStart) * 1000.0)

        recordEvent(
            kind: .projectSwitchRequested,
            originatingProjectID: srcID,
            destinationProjectID: destinationPath,
            generationID: genID,
            durationMs: lastVisualAckMs,
            outcome: "requested",
            detail: "Switching from \(srcName) to \(transition.destinationProjectName)"
        )
        recordEvent(
            kind: .contextInvalidated,
            originatingProjectID: srcID,
            destinationProjectID: destinationPath,
            generationID: genID,
            durationMs: lastVisualAckMs,
            outcome: "invalidated",
            detail: "Cleared previous active view state"
        )
        return transition
    }

    public func cancelSwitch(generationID: UInt64? = nil) -> ProjectSwitchTransitionState? {
        let targetGen = generationID ?? currentGenerationID
        cancelledGenerations.insert(targetGen)
        if var t = activeTransition, t.targetGenerationID == targetGen {
            t.currentStage = .cancelled
            t.canCancel = false
            t.canRetry = true
            t.elapsedMs = Date().timeIntervalSince(t.startedAt) * 1000.0
            activeTransition = t
            cancelledSwitches += 1
            recordEvent(
                kind: .projectSwitchCancelled,
                originatingProjectID: t.sourceProjectID,
                destinationProjectID: t.destinationProjectID ?? t.destinationPath,
                generationID: targetGen,
                durationMs: t.elapsedMs,
                outcome: "cancelled",
                detail: "Cancelled transition to \(t.destinationProjectName)"
            )
            return t
        }
        return activeTransition
    }

    public func switchProject(
        to destinationPath: String,
        disambiguatedNamesByPath: [String: String] = [:],
        existingTransition: ProjectSwitchTransitionState? = nil
    ) async -> ProjectSwitchOutcome {
        var transition = existingTransition ?? beginSwitchRequest(destinationPath: destinationPath)
        let genID = transition.targetGenerationID
        let srcID = transition.sourceProjectID
        let start = transition.startedAt

        func isStaleOrCancelled() -> Bool {
            cancelledGenerations.contains(genID) || currentGenerationID != genID
        }

        if isStaleOrCancelled() {
            transition.currentStage = .cancelled
            transition.canCancel = false
            transition.elapsedMs = Date().timeIntervalSince(start) * 1000.0
            return ProjectSwitchOutcome(
                succeeded: false,
                cancelled: true,
                activeContext: activeContext,
                transitionState: transition,
                projectBundle: nil,
                metrics: integrityMetrics(),
                recentEvents: Array(events.suffix(25))
            )
        }

        // Stage: Preparing (resolve repository path & identity)
        transition.currentStage = .preparing
        let identity: CanonicalProjectIdentity
        do {
            let expanded = (destinationPath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
            let stdPath = URL(fileURLWithPath: expanded).resolvingSymlinksInPath().standardizedFileURL.path
            var isDir: ObjCBool = false
            if let cached = cachedIdentitiesByPath[stdPath],
               FileManager.default.fileExists(atPath: stdPath, isDirectory: &isDir),
               isDir.boolValue,
               FileManager.default.isReadableFile(atPath: stdPath) {
                identity = cached
            } else {
                identity = try CanonicalProjectResolver.resolve(path: destinationPath)
                cachedIdentitiesByPath[identity.canonicalRepositoryPath] = identity
            }
            transition.destinationProjectID = identity.projectID
            transition.completedStages.append(.preparing)
            recordEvent(
                kind: .repositoryResolved,
                originatingProjectID: srcID,
                destinationProjectID: identity.projectID,
                generationID: genID,
                durationMs: Date().timeIntervalSince(start) * 1000.0,
                outcome: "resolved",
                detail: "\(identity.canonicalRepositoryPath) (\(identity.activeBranch)@\(identity.currentCommitSHA.prefix(8)))"
            )
        } catch {
            let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return failSwitch(transition: &transition, failingStage: .preparing, reason: reason, start: start)
        }

        if isStaleOrCancelled() {
            transition.currentStage = .cancelled
            transition.canCancel = false
            transition.elapsedMs = Date().timeIntervalSince(start) * 1000.0
            return ProjectSwitchOutcome(
                succeeded: false,
                cancelled: true,
                activeContext: activeContext,
                transitionState: transition,
                projectBundle: nil,
                metrics: integrityMetrics(),
                recentEvents: Array(events.suffix(25))
            )
        }

        // Stage: Loading (load project-scoped bundle strictly from destination project's namespace)
        transition.currentStage = .loading
        let bundle = loadOrCreateProjectBundle(projectID: identity.projectID, defaultBranch: identity.activeBranch)
        transition.completedStages.append(.loading)
        recordEvent(
            kind: .projectDataLoaded,
            originatingProjectID: srcID,
            destinationProjectID: identity.projectID,
            generationID: genID,
            durationMs: Date().timeIntervalSince(start) * 1000.0,
            outcome: "loaded",
            detail: "Namespace proj_ns_\(identity.projectID), audit=\(bundle.latestUnifiedSnapshot != nil ? "present" : "none")"
        )

        if isStaleOrCancelled() {
            transition.currentStage = .cancelled
            transition.canCancel = false
            transition.elapsedMs = Date().timeIntervalSince(start) * 1000.0
            return ProjectSwitchOutcome(
                succeeded: false,
                cancelled: true,
                activeContext: activeContext,
                transitionState: transition,
                projectBundle: nil,
                metrics: integrityMetrics(),
                recentEvents: Array(events.suffix(25))
            )
        }

        // Stage: Validating
        transition.currentStage = .validating
        let disambiguated = disambiguatedNamesByPath[identity.canonicalRepositoryPath] ?? identity.displayName
        let nextContext = AuthoritativeProjectContext(
            identity: identity,
            disambiguatedDisplayName: disambiguated,
            associatedWorkspace: URL(fileURLWithPath: identity.canonicalRepositoryPath).deletingLastPathComponent().path,
            projectConfiguration: bundle.configuration,
            contextGenerationID: genID,
            activatedAt: Date(),
            initializationStatus: .active
        )
        do {
            try nextContext.validateIntegrity()
            guard !isStaleOrCancelled() else {
                transition.currentStage = .cancelled
                transition.canCancel = false
                transition.elapsedMs = Date().timeIntervalSince(start) * 1000.0
                return ProjectSwitchOutcome(
                    succeeded: false,
                    cancelled: true,
                    activeContext: activeContext,
                    transitionState: transition,
                    projectBundle: nil,
                    metrics: integrityMetrics(),
                    recentEvents: Array(events.suffix(25))
                )
            }
            transition.completedStages.append(.validating)
            recordEvent(
                kind: .contextValidated,
                originatingProjectID: srcID,
                destinationProjectID: identity.projectID,
                generationID: genID,
                durationMs: Date().timeIntervalSince(start) * 1000.0,
                outcome: "validated",
                detail: "Verified projectID, canonical path, namespace, and generation #\(genID)"
            )
        } catch {
            let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return failSwitch(transition: &transition, failingStage: .validating, reason: reason, start: start)
        }

        // Stage: Active (atomic activation + crash-safe persistence)
        activeContext = nextContext
        lastValidContext = nextContext
        try? storage.save(nextContext, namespace: Self.authorityNamespace, id: Self.lastValidKey)

        let totalMs = Date().timeIntervalSince(start) * 1000.0
        switchLatenciesMs.append(totalMs)
        successfulSwitches += 1

        transition.currentStage = .active
        transition.completedStages.append(.active)
        transition.elapsedMs = totalMs
        transition.isSlowOperation = totalMs >= 3000.0
        transition.canCancel = false
        transition.canRetry = false
        activeTransition = transition

        recordEvent(
            kind: .projectActivated,
            originatingProjectID: srcID,
            destinationProjectID: identity.projectID,
            generationID: genID,
            durationMs: totalMs,
            outcome: "active",
            detail: "Activated \(nextContext.disambiguatedDisplayName) in \(String(format: "%.1f", totalMs))ms"
        )

        return ProjectSwitchOutcome(
            succeeded: true,
            cancelled: false,
            activeContext: nextContext,
            transitionState: transition,
            projectBundle: bundle,
            metrics: integrityMetrics(),
            recentEvents: Array(events.suffix(25))
        )
    }

    public func restoreLastValidProject() async -> ProjectSwitchOutcome? {
        recoveryAttemptCount += 1
        guard let last = lastKnownValidContext() else {
            return nil
        }
        let outcome = await switchProject(to: last.canonicalRepositoryPath)
        if outcome.succeeded {
            recoverySuccessCount += 1
        }
        return outcome
    }

    // MARK: - Project-Scoped Persistence & Race-Condition Guards

    public func projectBundle(forProjectID projectID: String) -> ProjectPersistedWorkspaceBundle {
        loadOrCreateProjectBundle(projectID: projectID, defaultBranch: "main")
    }

    public func saveProjectUnifiedSnapshot(_ snapshot: UnifiedQualityDashboardSnapshot, forProjectID projectID: String) {
        guard snapshot.projectID == projectID else {
            crossProjectContaminationCount += 1
            recordEvent(
                kind: .crossProjectAccessPrevented,
                originatingProjectID: snapshot.projectID,
                destinationProjectID: projectID,
                generationID: currentGenerationID,
                durationMs: 0,
                outcome: "blocked",
                detail: "Refused saving snapshot belonging to \(snapshot.projectID) into \(projectID)"
            )
            return
        }
        var bundle = loadOrCreateProjectBundle(projectID: projectID, defaultBranch: snapshot.gitBranch)
        bundle.latestUnifiedSnapshot = snapshot
        saveProjectBundle(bundle)
    }

    public func saveProjectArchitectureAudit(_ summary: ArchitectureAuditSummary, forProjectID projectID: String) {
        var bundle = loadOrCreateProjectBundle(projectID: projectID, defaultBranch: "main")
        bundle.latestArchitectureAudit = summary
        saveProjectBundle(bundle)
    }

    public func saveProjectMaturityReport(_ report: ProductMaturityProgrammeReport, forProjectID projectID: String) {
        var bundle = loadOrCreateProjectBundle(projectID: projectID, defaultBranch: "main")
        bundle.latestProductMaturity = report
        saveProjectBundle(bundle)
    }

    public func saveProjectPrompt(_ prompt: String, forProjectID projectID: String) {
        var bundle = loadOrCreateProjectBundle(projectID: projectID, defaultBranch: "main")
        bundle.lastPromptText = prompt
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, bundle.promptHistory.first != trimmed {
            bundle.promptHistory.insert(trimmed, at: 0)
            if bundle.promptHistory.count > 25 {
                bundle.promptHistory = Array(bundle.promptHistory.prefix(25))
            }
        }
        saveProjectBundle(bundle)
    }

    public func deleteProjectData(forProjectID projectID: String) {
        projectBundlesByID.removeValue(forKey: projectID)
        cachedIdentitiesByPath = cachedIdentitiesByPath.filter { $0.value.projectID != projectID }
        try? storage.delete(namespace: "proj_ns_\(projectID)", id: "workspace_bundle")
        if lastValidContext?.projectID == projectID {
            lastValidContext = nil
            try? storage.delete(namespace: Self.authorityNamespace, id: Self.lastValidKey)
        }
    }

    public func shouldApplyUIUpdate(for envelope: AsyncOperationContextEnvelope) -> Bool {
        if envelope.validateAgainstActive(activeContext) {
            return true
        }
        staleResponseRejectionCount += 1
        if let active = activeContext, active.projectID != envelope.projectID {
            contextMismatchCount += 1
        }
        recordEvent(
            kind: .staleResponseRejected,
            originatingProjectID: envelope.projectID,
            destinationProjectID: activeContext?.projectID ?? "none",
            generationID: envelope.contextGenerationID,
            durationMs: 0,
            outcome: "rejected",
            detail: "Rejected late UI update for '\(envelope.operationName)' (envelope gen #\(envelope.contextGenerationID), active gen #\(activeContext?.contextGenerationID ?? 0))"
        )
        return false
    }

    public func recordStaleResponseRejected(envelope: AsyncOperationContextEnvelope) {
        _ = shouldApplyUIUpdate(for: envelope)
    }

    public func recordCrossProjectAccessPrevented(requestingProjectID: String, targetProjectID: String, reason: String) {
        contextMismatchCount += 1
        recordEvent(
            kind: .crossProjectAccessPrevented,
            originatingProjectID: requestingProjectID,
            destinationProjectID: targetProjectID,
            generationID: currentGenerationID,
            durationMs: 0,
            outcome: "blocked",
            detail: reason
        )
    }

    public func setKnowledgePolicy(_ policy: GlobalVsProjectKnowledgePolicy) {
        self.knowledgePolicy = policy
    }

    public func transferSanitizedModelPrior(
        from sourceProjectID: String,
        to destinationProjectID: String,
        metricCategory: String,
        sanitizedSummary: String
    ) -> Bool {
        guard knowledgePolicy.allowSanitizedCrossProjectModelPriors else {
            recordCrossProjectAccessPrevented(
                requestingProjectID: sourceProjectID,
                targetProjectID: destinationProjectID,
                reason: "Cross-project learning disabled by GlobalVsProjectKnowledgePolicy"
            )
            return false
        }
        let rec = CrossProjectKnowledgeTransferRecord(
            id: UUID().uuidString,
            sourceProjectID: sourceProjectID,
            destinationProjectID: destinationProjectID,
            metricCategory: metricCategory,
            sanitizedSummary: sanitizedSummary,
            recordedAtUTC: ExactTimestampFormatter.utcISO8601()
        )
        crossProjectTransfers.append(rec)
        return true
    }

    public func crossProjectTransferRecords() -> [CrossProjectKnowledgeTransferRecord] {
        crossProjectTransfers
    }

    // MARK: - Private Helpers

    private func failSwitch(
        transition: inout ProjectSwitchTransitionState,
        failingStage: ProjectSwitchLifecycleState,
        reason: String,
        start: Date
    ) -> ProjectSwitchOutcome {
        let elapsed = Date().timeIntervalSince(start) * 1000.0
        failedSwitches += 1
        transition.currentStage = .failed
        transition.failureStage = failingStage
        transition.failureReason = reason
        transition.elapsedMs = elapsed
        transition.canCancel = false
        transition.canRetry = true
        activeTransition = transition

        recordEvent(
            kind: .projectSwitchFailed,
            originatingProjectID: transition.sourceProjectID,
            destinationProjectID: transition.destinationProjectID ?? transition.destinationPath,
            generationID: transition.targetGenerationID,
            durationMs: elapsed,
            outcome: "failed",
            detail: "Stage \(failingStage.rawValue): \(reason)"
        )

        return ProjectSwitchOutcome(
            succeeded: false,
            cancelled: false,
            activeContext: activeContext,
            transitionState: transition,
            projectBundle: nil,
            metrics: integrityMetrics(),
            recentEvents: Array(events.suffix(25))
        )
    }

    private func loadOrCreateProjectBundle(projectID: String, defaultBranch: String) -> ProjectPersistedWorkspaceBundle {
        if let mem = projectBundlesByID[projectID] {
            return mem
        }
        if let saved = try? storage.load(ProjectPersistedWorkspaceBundle.self, namespace: "proj_ns_\(projectID)", id: "workspace_bundle") {
            projectBundlesByID[projectID] = saved
            return saved
        }
        let fresh = ProjectPersistedWorkspaceBundle(
            projectID: projectID,
            configuration: ProjectScopedConfiguration(preferredBranch: defaultBranch)
        )
        projectBundlesByID[projectID] = fresh
        return fresh
    }

    private func saveProjectBundle(_ bundle: ProjectPersistedWorkspaceBundle) {
        projectBundlesByID[bundle.projectID] = bundle
        try? storage.save(bundle, namespace: "proj_ns_\(bundle.projectID)", id: "workspace_bundle")
    }

    private func recordEvent(
        kind: ProjectSwitchEventKind,
        originatingProjectID: String,
        destinationProjectID: String,
        generationID: UInt64,
        durationMs: Double,
        outcome: String,
        detail: String
    ) {
        events.append(ProjectSwitchObservabilityEvent(
            kind: kind,
            originatingProjectID: originatingProjectID,
            destinationProjectID: destinationProjectID,
            contextGenerationID: generationID,
            durationMs: durationMs,
            outcome: outcome,
            detail: detail
        ))
        if events.count > 250 {
            events.removeFirst(events.count - 250)
        }
    }

    private func percentile(_ values: [Double], p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let idx = min(sorted.count - 1, max(0, Int(ceil(p * Double(sorted.count))) - 1))
        return sorted[idx]
    }
}
