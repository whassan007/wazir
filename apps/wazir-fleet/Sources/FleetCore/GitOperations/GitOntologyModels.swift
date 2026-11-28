import Foundation

// MARK: - Unified Git Operational Ontology (Section 4)

public enum GitOntologyEntityKind: String, Codable, Sendable, CaseIterable, Hashable {
    case repository
    case remote
    case fork
    case branch
    case commit
    case tag
    case release
    case worktree
    case subtree
    case submodule
    case component
    case file
    case changeSet
    case patch
    case dependency
    case agent
    case model
    case machine
    case executionRun
    case conflict
    case integrationCandidate
    case reconciliationPlan
    case reconciliationStrategy
    case evaluationResult
    case approval
    case integrationAttempt
    case recoveryCheckpoint
}

public enum GitOntologyRelationshipKind: String, Codable, Sendable, CaseIterable, Hashable {
    case parentOf = "parent_of"
    case derivedFrom = "derived_from"
    case forkedFrom = "forked_from"
    case tracks = "tracks"
    case contains = "contains"
    case modifies = "modifies"
    case dependsOn = "depends_on"
    case conflictsWith = "conflicts_with"
    case duplicates = "duplicates"
    case supersedes = "supersedes"
    case generatedBy = "generated_by"
    case executedOn = "executed_on"
    case evaluatedBy = "evaluated_by"
    case approvedBy = "approved_by"
    case integratedInto = "integrated_into"
    case revertedBy = "reverted_by"
    case promotedTo = "promoted_to"
}

public enum FactAuthorityLevel: String, Codable, Sendable, Equatable, Hashable {
    case authoritativeGitFact = "git_authoritative"
    case observedRuntimeFact = "runtime_observed"
    case inferredSemanticHypothesis = "ai_inferred"
}

public enum RepositoryClassification: String, Codable, Sendable, Equatable, Hashable {
    case canonicalUpstream = "canonical_upstream"
    case fork = "fork"
    case downstream = "downstream"
    case independent = "independent"
    case submodule = "submodule"
    case gitSubtree = "git_subtree"
    case ordinaryDirectory = "ordinary_directory"
}

public enum RepositorySyncState: Codable, Sendable, Equatable, Hashable {
    case synchronized
    case ahead(Int)
    case behind(Int)
    case diverged(ahead: Int, behind: Int)
    case squashedSubtree(lastSyncSHA: String)
    case unverified

    public var label: String {
        switch self {
        case .synchronized: return "Synchronized"
        case .ahead(let n): return "Ahead \(n)"
        case .behind(let n): return "Behind \(n)"
        case .diverged(let a, let b): return "Diverged (+\(a)/-\(b))"
        case .squashedSubtree(let sha): return "Squashed Subtree @ \(String(sha.prefix(7)))"
        case .unverified: return "Unverified"
        }
    }
}

public enum CheckExecutionStatus: String, Codable, Sendable, Equatable, Hashable {
    case passed
    case failed
    case skipped
    case unavailable
    case inconclusive
}

// MARK: - 27 Versioned Domain Entities

public struct GitRemoteNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { "\(repoID):\(name)" }
    public var repoID: String
    public var name: String
    public var fetchURL: String
    public var pushURL: String
    public var isUpstream: Bool

    public init(repoID: String, name: String, fetchURL: String, pushURL: String? = nil, isUpstream: Bool = false) {
        self.repoID = repoID
        self.name = name
        self.fetchURL = fetchURL
        self.pushURL = pushURL ?? fetchURL
        self.isUpstream = isUpstream
    }
}

public struct GitForkNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var repoID: String
    public var upstreamRepoID: String
    public var remoteURL: String
    public var defaultBranch: String

    public init(id: String, repoID: String, upstreamRepoID: String, remoteURL: String, defaultBranch: String = "main") {
        self.id = id
        self.repoID = repoID
        self.upstreamRepoID = upstreamRepoID
        self.remoteURL = remoteURL
        self.defaultBranch = defaultBranch
    }
}

public struct GitRepositoryNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var path: String
    public var classification: RepositoryClassification
    public var defaultBranch: String
    public var currentBranch: String
    public var headSHA: String
    public var rootCommitSHA: String?
    public var remotes: [GitRemoteNode]
    public var isProtected: Bool
    public var machineID: String
    public var syncState: RepositorySyncState
    public var dirtyFileCount: Int
    public var authority: FactAuthorityLevel

    public init(
        id: String,
        name: String,
        path: String,
        classification: RepositoryClassification = .independent,
        defaultBranch: String = "main",
        currentBranch: String = "main",
        headSHA: String = "",
        rootCommitSHA: String? = nil,
        remotes: [GitRemoteNode] = [],
        isProtected: Bool = false,
        machineID: String = "macbook",
        syncState: RepositorySyncState = .unverified,
        dirtyFileCount: Int = 0,
        authority: FactAuthorityLevel = .authoritativeGitFact
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.classification = classification
        self.defaultBranch = defaultBranch
        self.currentBranch = currentBranch
        self.headSHA = headSHA
        self.rootCommitSHA = rootCommitSHA
        self.remotes = remotes
        self.isProtected = isProtected
        self.machineID = machineID
        self.syncState = syncState
        self.dirtyFileCount = dirtyFileCount
        self.authority = authority
    }
}

public struct GitBranchNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { "\(repoID):\(fullRef)" }
    public var repoID: String
    public var name: String
    public var fullRef: String
    public var commitSHA: String
    public var upstreamRef: String?
    public var aheadCount: Int
    public var behindCount: Int
    public var isCurrent: Bool
    public var isProtected: Bool
    public var isStale: Bool
    public var lastCommitDate: Date?
    public var authorAgentID: String?
    public var modelID: String?
    public var machineID: String?

    public init(
        repoID: String,
        name: String,
        fullRef: String? = nil,
        commitSHA: String,
        upstreamRef: String? = nil,
        aheadCount: Int = 0,
        behindCount: Int = 0,
        isCurrent: Bool = false,
        isProtected: Bool = false,
        isStale: Bool = false,
        lastCommitDate: Date? = nil,
        authorAgentID: String? = nil,
        modelID: String? = nil,
        machineID: String? = nil
    ) {
        self.repoID = repoID
        self.name = name
        self.fullRef = fullRef ?? "refs/heads/\(name)"
        self.commitSHA = commitSHA
        self.upstreamRef = upstreamRef
        self.aheadCount = aheadCount
        self.behindCount = behindCount
        self.isCurrent = isCurrent
        self.isProtected = isProtected
        self.isStale = isStale
        self.lastCommitDate = lastCommitDate
        self.authorAgentID = authorAgentID
        self.modelID = modelID
        self.machineID = machineID
    }
}

public struct CommitExecutionProvenance: Codable, Sendable, Equatable, Hashable {
    public var machineID: String?
    public var modelID: String?
    public var modelVersion: String?
    public var agentID: String?
    public var agentRole: String?
    public var executionRunID: String?
    public var taskID: String?
    public var promptVersion: String?
    public var evaluationScore: Double?
    public var prNumber: Int?
    public var ciStatus: CheckExecutionStatus?
    public var approvalStatus: String?

    public init(
        machineID: String? = nil,
        modelID: String? = nil,
        modelVersion: String? = nil,
        agentID: String? = nil,
        agentRole: String? = nil,
        executionRunID: String? = nil,
        taskID: String? = nil,
        promptVersion: String? = nil,
        evaluationScore: Double? = nil,
        prNumber: Int? = nil,
        ciStatus: CheckExecutionStatus? = nil,
        approvalStatus: String? = nil
    ) {
        self.machineID = machineID
        self.modelID = modelID
        self.modelVersion = modelVersion
        self.agentID = agentID
        self.agentRole = agentRole
        self.executionRunID = executionRunID
        self.taskID = taskID
        self.promptVersion = promptVersion
        self.evaluationScore = evaluationScore
        self.prNumber = prNumber
        self.ciStatus = ciStatus
        self.approvalStatus = approvalStatus
    }
}

public struct GitCommitNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { sha }
    public var repoID: String
    public var sha: String
    public var shortSHA: String
    public var parentSHAs: [String]
    public var authorName: String
    public var authorEmail: String
    public var timestamp: Date
    public var subject: String
    public var body: String
    public var branchRefs: [String]
    public var tags: [String]
    public var isMergeCommit: Bool
    public var isRevert: Bool
    public var cherryPickedFromSHA: String?
    public var provenance: CommitExecutionProvenance?

    public init(
        repoID: String,
        sha: String,
        parentSHAs: [String] = [],
        authorName: String = "",
        authorEmail: String = "",
        timestamp: Date = Date(),
        subject: String,
        body: String = "",
        branchRefs: [String] = [],
        tags: [String] = [],
        isMergeCommit: Bool? = nil,
        isRevert: Bool = false,
        cherryPickedFromSHA: String? = nil,
        provenance: CommitExecutionProvenance? = nil
    ) {
        self.repoID = repoID
        self.sha = sha
        self.shortSHA = String(sha.prefix(7))
        self.parentSHAs = parentSHAs
        self.authorName = authorName
        self.authorEmail = authorEmail
        self.timestamp = timestamp
        self.subject = subject
        self.body = body
        self.branchRefs = branchRefs
        self.tags = tags
        self.isMergeCommit = isMergeCommit ?? (parentSHAs.count > 1)
        self.isRevert = isRevert
        self.cherryPickedFromSHA = cherryPickedFromSHA
        self.provenance = provenance
    }
}

public struct GitTagNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { "\(repoID):\(name)" }
    public var repoID: String
    public var name: String
    public var targetSHA: String
    public var isAnnotated: Bool
    public var taggerDate: Date?

    public init(repoID: String, name: String, targetSHA: String, isAnnotated: Bool = false, taggerDate: Date? = nil) {
        self.repoID = repoID
        self.name = name
        self.targetSHA = targetSHA
        self.isAnnotated = isAnnotated
        self.taggerDate = taggerDate
    }
}

public struct GitReleaseNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var repoID: String
    public var version: String
    public var tagName: String
    public var commitSHA: String
    public var integratedBranches: [String]
    public var includedCapabilities: [String]
    public var contributingModels: [String]
    public var validationPassed: Bool
    public var approvalIDs: [String]
    public var knownIssues: [String]
    public var previousStableReleaseID: String?
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        repoID: String,
        version: String,
        tagName: String,
        commitSHA: String,
        integratedBranches: [String] = [],
        includedCapabilities: [String] = [],
        contributingModels: [String] = [],
        validationPassed: Bool = true,
        approvalIDs: [String] = [],
        knownIssues: [String] = [],
        previousStableReleaseID: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.repoID = repoID
        self.version = version
        self.tagName = tagName
        self.commitSHA = commitSHA
        self.integratedBranches = integratedBranches
        self.includedCapabilities = includedCapabilities
        self.contributingModels = contributingModels
        self.validationPassed = validationPassed
        self.approvalIDs = approvalIDs
        self.knownIssues = knownIssues
        self.previousStableReleaseID = previousStableReleaseID
        self.createdAt = createdAt
    }
}

public struct GitWorktreeNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { path }
    public var repoID: String
    public var path: String
    public var branchName: String
    public var headSHA: String
    public var isMainWorktree: Bool
    public var isPrunable: Bool
    public var isDirty: Bool
    public var dirtyFiles: [String]
    public var isHumanActive: Bool
    public var lockedByAgentID: String?
    public var leaseExpiresAt: Date?
    public var machineID: String

    public init(
        repoID: String,
        path: String,
        branchName: String,
        headSHA: String,
        isMainWorktree: Bool = false,
        isPrunable: Bool = false,
        isDirty: Bool = false,
        dirtyFiles: [String] = [],
        isHumanActive: Bool = false,
        lockedByAgentID: String? = nil,
        leaseExpiresAt: Date? = nil,
        machineID: String = "macbook"
    ) {
        self.repoID = repoID
        self.path = path
        self.branchName = branchName
        self.headSHA = headSHA
        self.isMainWorktree = isMainWorktree
        self.isPrunable = isPrunable
        self.isDirty = isDirty
        self.dirtyFiles = dirtyFiles
        self.isHumanActive = isHumanActive
        self.lockedByAgentID = lockedByAgentID
        self.leaseExpiresAt = leaseExpiresAt
        self.machineID = machineID
    }
}

public enum ComponentIntegrationMechanism: String, Codable, Sendable, Equatable, Hashable {
    case gitSubtree = "git_subtree"
    case gitSubmodule = "git_submodule"
    case upstreamSyncManifest = "upstream_sync_manifest"
    case packageDependency = "package_dependency"
    case ordinaryDirectory = "ordinary_directory"
}

public struct GitSubtreeNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { "\(repoID):\(prefixPath)" }
    public var repoID: String
    public var repoPath: String
    public var prefixPath: String
    public var componentOwner: String
    public var mechanism: ComponentIntegrationMechanism
    public var currentRevisionSHA: String
    public var upstreamRepoURL: String
    public var upstreamRef: String
    public var lastSynchronizedSHA: String?
    public var isSquashedHistory: Bool
    public var localModificationFiles: [String]
    public var divergenceStatus: RepositorySyncState
    public var pendingChangesCount: Int
    public var validationStatus: CheckExecutionStatus
    public var authority: FactAuthorityLevel

    public init(
        repoID: String,
        repoPath: String,
        prefixPath: String,
        componentOwner: String = "fleet-core",
        mechanism: ComponentIntegrationMechanism,
        currentRevisionSHA: String,
        upstreamRepoURL: String,
        upstreamRef: String = "main",
        lastSynchronizedSHA: String? = nil,
        isSquashedHistory: Bool = false,
        localModificationFiles: [String] = [],
        divergenceStatus: RepositorySyncState = .unverified,
        pendingChangesCount: Int = 0,
        validationStatus: CheckExecutionStatus = .inconclusive,
        authority: FactAuthorityLevel = .authoritativeGitFact
    ) {
        self.repoID = repoID
        self.repoPath = repoPath
        self.prefixPath = prefixPath
        self.componentOwner = componentOwner
        self.mechanism = mechanism
        self.currentRevisionSHA = currentRevisionSHA
        self.upstreamRepoURL = upstreamRepoURL
        self.upstreamRef = upstreamRef
        self.lastSynchronizedSHA = lastSynchronizedSHA
        self.isSquashedHistory = isSquashedHistory
        self.localModificationFiles = localModificationFiles
        self.divergenceStatus = divergenceStatus
        self.pendingChangesCount = pendingChangesCount
        self.validationStatus = validationStatus
        self.authority = authority
    }
}

public struct GitSubmoduleNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { "\(repoID):\(path)" }
    public var repoID: String
    public var name: String
    public var path: String
    public var url: String
    public var pinnedSHA: String
    public var initialized: Bool

    public init(repoID: String, name: String, path: String, url: String, pinnedSHA: String, initialized: Bool = true) {
        self.repoID = repoID
        self.name = name
        self.path = path
        self.url = url
        self.pinnedSHA = pinnedSHA
        self.initialized = initialized
    }
}

public struct GitComponentNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var repoID: String
    public var name: String
    public var rootPath: String
    public var owner: String
    public var dependencies: [String]

    public init(id: String, repoID: String, name: String, rootPath: String, owner: String = "core", dependencies: [String] = []) {
        self.id = id
        self.repoID = repoID
        self.name = name
        self.rootPath = rootPath
        self.owner = owner
        self.dependencies = dependencies
    }
}

public struct GitFileNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { "\(repoID):\(path)" }
    public var repoID: String
    public var path: String
    public var changeKind: String
    public var additions: Int
    public var deletions: Int

    public init(repoID: String, path: String, changeKind: String = "M", additions: Int = 0, deletions: Int = 0) {
        self.repoID = repoID
        self.path = path
        self.changeKind = changeKind
        self.additions = additions
        self.deletions = deletions
    }
}

public struct GitChangeSetNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var repoID: String
    public var baseSHA: String
    public var headSHA: String
    public var files: [GitFileNode]

    public init(id: String = UUID().uuidString, repoID: String, baseSHA: String, headSHA: String, files: [GitFileNode]) {
        self.id = id
        self.repoID = repoID
        self.baseSHA = baseSHA
        self.headSHA = headSHA
        self.files = files
    }
}

public struct GitPatchNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var repoID: String
    public var sourceSHA: String
    public var targetPaths: [String]
    public var unifiedDiff: String
    public var isIsolatedReusableCandidate: Bool

    public init(id: String = UUID().uuidString, repoID: String, sourceSHA: String, targetPaths: [String], unifiedDiff: String, isIsolatedReusableCandidate: Bool = false) {
        self.id = id
        self.repoID = repoID
        self.sourceSHA = sourceSHA
        self.targetPaths = targetPaths
        self.unifiedDiff = unifiedDiff
        self.isIsolatedReusableCandidate = isIsolatedReusableCandidate
    }
}

public struct GitDependencyNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { "\(sourceID)->\(targetID)" }
    public var sourceID: String
    public var targetID: String
    public var kind: String
    public var versionConstraint: String?

    public init(sourceID: String, targetID: String, kind: String = "branch", versionConstraint: String? = nil) {
        self.sourceID = sourceID
        self.targetID = targetID
        self.kind = kind
        self.versionConstraint = versionConstraint
    }
}

public enum GitAgentRole: String, Codable, Sendable, CaseIterable, Hashable {
    case repositoryAnalyst = "Repository Analyst"
    case dependencyAnalyst = "Dependency Analyst"
    case conflictDetector = "Conflict Detector"
    case reconciliationPlanner = "Reconciliation Planner"
    case implementationAgent = "Implementation Agent"
    case repairAgent = "Repair Agent"
    case securityReviewer = "Security Reviewer"
    case testAgent = "Test Agent"
    case independentReviewer = "Independent Reviewer"
    case releaseManager = "Release Manager"
}

public struct GitAgentNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var role: GitAgentRole
    public var modelID: String
    public var machineID: String

    public init(id: String, role: GitAgentRole, modelID: String, machineID: String) {
        self.id = id
        self.role = role
        self.modelID = modelID
        self.machineID = machineID
    }
}

public struct GitModelNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var provider: String
    public var version: String
    public var machineID: String

    public init(id: String, provider: String, version: String = "latest", machineID: String) {
        self.id = id
        self.provider = provider
        self.version = version
        self.machineID = machineID
    }
}

public struct GitMachineNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var displayName: String
    public var isOnline: Bool

    public init(id: String, displayName: String, isOnline: Bool) {
        self.id = id
        self.displayName = displayName
        self.isOnline = isOnline
    }
}

public struct GitExecutionRunNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var planID: UUID
    public var mode: GitOrchestrationMode
    public var status: ReconciliationExecutionState
    public var startedAt: Date
    public var updatedAt: Date
    public var workerAgentIDs: [String]
    public var checkpointCount: Int

    public init(
        id: UUID = UUID(),
        planID: UUID,
        mode: GitOrchestrationMode,
        status: ReconciliationExecutionState,
        startedAt: Date = Date(),
        updatedAt: Date = Date(),
        workerAgentIDs: [String] = [],
        checkpointCount: Int = 0
    ) {
        self.id = id
        self.planID = planID
        self.mode = mode
        self.status = status
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.workerAgentIDs = workerAgentIDs
        self.checkpointCount = checkpointCount
    }
}

public enum ConflictLayer: String, Codable, Sendable, CaseIterable, Hashable {
    case gitTextual = "Level 1: Git"
    case structural = "Level 2: Structural"
    case semantic = "Level 3: Semantic"
}

public enum ConflictSeverity: String, Codable, Sendable, CaseIterable, Hashable {
    case info
    case warning
    case error
    case criticalGate
}

public struct GitConflictNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var layer: ConflictLayer
    public var severity: ConflictSeverity
    public var category: String
    public var filePath: String
    public var symbolName: String?
    public var sourceCandidateIDs: [String]
    public var summary: String
    public var evidence: String
    public var isConfirmedConflict: Bool
    public var authority: FactAuthorityLevel

    public init(
        id: String = UUID().uuidString,
        layer: ConflictLayer,
        severity: ConflictSeverity,
        category: String,
        filePath: String,
        symbolName: String? = nil,
        sourceCandidateIDs: [String],
        summary: String,
        evidence: String,
        isConfirmedConflict: Bool,
        authority: FactAuthorityLevel
    ) {
        self.id = id
        self.layer = layer
        self.severity = severity
        self.category = category
        self.filePath = filePath
        self.symbolName = symbolName
        self.sourceCandidateIDs = sourceCandidateIDs
        self.summary = summary
        self.evidence = evidence
        self.isConfirmedConflict = isConfirmedConflict
        self.authority = authority
    }
}

public struct GitIntegrationCandidateNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var repoID: String
    public var title: String
    public var immutableCommitSHA: String
    public var branchName: String
    public var worktreePath: String?
    public var authorAgentID: String
    public var modelID: String
    public var machineID: String
    public var changedFiles: [String]
    public var baseRevisionSHA: String
    public var ciStatus: CheckExecutionStatus
    public var estimatedImpact: String
    public var knownConflictIDs: [String]
    public var dependsOnCandidateIDs: [String]
    public var excludedFiles: [String]
    public var evaluationScore: Double?
    public var prNumber: Int?
    public var groupLabel: String?

    public init(
        id: String = UUID().uuidString,
        repoID: String,
        title: String,
        immutableCommitSHA: String,
        branchName: String,
        worktreePath: String? = nil,
        authorAgentID: String = "human",
        modelID: String = "unknown",
        machineID: String = "macbook",
        changedFiles: [String] = [],
        baseRevisionSHA: String = "",
        ciStatus: CheckExecutionStatus = .inconclusive,
        estimatedImpact: String = "Medium",
        knownConflictIDs: [String] = [],
        dependsOnCandidateIDs: [String] = [],
        excludedFiles: [String] = [],
        evaluationScore: Double? = nil,
        prNumber: Int? = nil,
        groupLabel: String? = nil
    ) {
        self.id = id
        self.repoID = repoID
        self.title = title
        self.immutableCommitSHA = immutableCommitSHA
        self.branchName = branchName
        self.worktreePath = worktreePath
        self.authorAgentID = authorAgentID
        self.modelID = modelID
        self.machineID = machineID
        self.changedFiles = changedFiles
        self.baseRevisionSHA = baseRevisionSHA
        self.ciStatus = ciStatus
        self.estimatedImpact = estimatedImpact
        self.knownConflictIDs = knownConflictIDs
        self.dependsOnCandidateIDs = dependsOnCandidateIDs
        self.excludedFiles = excludedFiles
        self.evaluationScore = evaluationScore
        self.prNumber = prNumber
        self.groupLabel = groupLabel
    }
}

public enum ReconciliationStrategyKind: String, Codable, Sendable, CaseIterable, Hashable {
    case fullMerge = "Full Merge"
    case sequentialMerge = "Sequential Merge"
    case selectiveMerge = "Selective Merge"
    case cherryPick = "Cherry-Pick"
    case squash = "Squash"
    case isolatedRebase = "Isolated Rebase"
    case componentExtraction = "Component Extraction"
    case patchTransplantation = "Patch Transplantation"
    case semanticReconciliation = "Semantic Reconciliation"
    case upstreamPromotion = "Upstream Promotion"
    case downstreamSynchronization = "Downstream Synchronization"
    case reject = "Reject"
    case deferStrategy = "Defer"
    case revert = "Revert"
}

public struct GitReconciliationStrategyNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var kind: ReconciliationStrategyKind
    public var sourceRevisions: [String]
    public var targetRevision: String
    public var integrationSequence: [String]
    public var expectedChanges: [String]
    public var excludedChanges: [String]
    public var knownRisks: [String]
    public var dependencies: [String]
    public var requiredValidation: [String]
    public var approvalRequirements: [String]
    public var recoveryProcedure: String
    public var rationale: String
    public var isRecommended: Bool
    public var riskScore: Double

    public init(
        id: String = UUID().uuidString,
        kind: ReconciliationStrategyKind,
        sourceRevisions: [String],
        targetRevision: String,
        integrationSequence: [String],
        expectedChanges: [String] = [],
        excludedChanges: [String] = [],
        knownRisks: [String] = [],
        dependencies: [String] = [],
        requiredValidation: [String] = [],
        approvalRequirements: [String] = [],
        recoveryProcedure: String,
        rationale: String,
        isRecommended: Bool = false,
        riskScore: Double = 0.2
    ) {
        self.id = id
        self.kind = kind
        self.sourceRevisions = sourceRevisions
        self.targetRevision = targetRevision
        self.integrationSequence = integrationSequence
        self.expectedChanges = expectedChanges
        self.excludedChanges = excludedChanges
        self.knownRisks = knownRisks
        self.dependencies = dependencies
        self.requiredValidation = requiredValidation
        self.approvalRequirements = approvalRequirements
        self.recoveryProcedure = recoveryProcedure
        self.rationale = rationale
        self.isRecommended = isRecommended
        self.riskScore = riskScore
    }
}

public struct GitReconciliationPlanNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var version: Int
    public var repoID: String
    public var targetBranch: String
    public var pinnedTargetSHA: String
    public var candidates: [GitIntegrationCandidateNode]
    public var selectedStrategy: GitReconciliationStrategyNode
    public var alternativeStrategies: [GitReconciliationStrategyNode]
    public var checkpoints: [String]
    public var createdAt: Date
    public var isStale: Bool

    public init(
        id: UUID = UUID(),
        version: Int = 1,
        repoID: String,
        targetBranch: String,
        pinnedTargetSHA: String,
        candidates: [GitIntegrationCandidateNode],
        selectedStrategy: GitReconciliationStrategyNode,
        alternativeStrategies: [GitReconciliationStrategyNode] = [],
        checkpoints: [String] = [],
        createdAt: Date = Date(),
        isStale: Bool = false
    ) {
        self.id = id
        self.version = version
        self.repoID = repoID
        self.targetBranch = targetBranch
        self.pinnedTargetSHA = pinnedTargetSHA
        self.candidates = candidates
        self.selectedStrategy = selectedStrategy
        self.alternativeStrategies = alternativeStrategies
        self.checkpoints = checkpoints
        self.createdAt = createdAt
        self.isStale = isStale
    }
}

public struct GitEvaluationResultNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var candidateSHA: String
    public var report: EvaluationReport
    public var checkStatuses: [String: CheckExecutionStatus]
    public var hardGatesPassed: Bool
    public var blockingReasons: [String]
    public var evaluatorAgentID: String
    public var authorAgentID: String

    public init(
        id: UUID = UUID(),
        candidateSHA: String,
        report: EvaluationReport,
        checkStatuses: [String: CheckExecutionStatus] = [:],
        hardGatesPassed: Bool,
        blockingReasons: [String] = [],
        evaluatorAgentID: String,
        authorAgentID: String
    ) {
        self.id = id
        self.candidateSHA = candidateSHA
        self.report = report
        self.checkStatuses = checkStatuses
        self.hardGatesPassed = hardGatesPassed
        self.blockingReasons = blockingReasons
        self.evaluatorAgentID = evaluatorAgentID
        self.authorAgentID = authorAgentID
    }
}

public struct GitApprovalNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var planID: UUID
    public var approverID: String
    public var approved: Bool
    public var rationale: String
    public var timestamp: Date

    public init(id: UUID = UUID(), planID: UUID, approverID: String, approved: Bool, rationale: String, timestamp: Date = Date()) {
        self.id = id
        self.planID = planID
        self.approverID = approverID
        self.approved = approved
        self.rationale = rationale
        self.timestamp = timestamp
    }
}

public struct GitIntegrationAttemptNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var planID: UUID
    public var targetRevisionSHA: String
    public var sourceRevisionSHAs: [String]
    public var isolatedWorktreePath: String
    public var candidateCommitSHA: String?
    public var candidateDiff: String
    public var conflictsDetected: [GitConflictNode]
    public var repairsApplied: [String]
    public var validationStatuses: [String: CheckExecutionStatus]
    public var succeeded: Bool
    public var retainedWorktree: Bool
    public var startedAt: Date
    public var finishedAt: Date

    public init(
        id: UUID = UUID(),
        planID: UUID,
        targetRevisionSHA: String,
        sourceRevisionSHAs: [String],
        isolatedWorktreePath: String,
        candidateCommitSHA: String? = nil,
        candidateDiff: String = "",
        conflictsDetected: [GitConflictNode] = [],
        repairsApplied: [String] = [],
        validationStatuses: [String: CheckExecutionStatus] = [:],
        succeeded: Bool,
        retainedWorktree: Bool = false,
        startedAt: Date = Date(),
        finishedAt: Date = Date()
    ) {
        self.id = id
        self.planID = planID
        self.targetRevisionSHA = targetRevisionSHA
        self.sourceRevisionSHAs = sourceRevisionSHAs
        self.isolatedWorktreePath = isolatedWorktreePath
        self.candidateCommitSHA = candidateCommitSHA
        self.candidateDiff = candidateDiff
        self.conflictsDetected = conflictsDetected
        self.repairsApplied = repairsApplied
        self.validationStatuses = validationStatuses
        self.succeeded = succeeded
        self.retainedWorktree = retainedWorktree
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }
}

public struct GitRecoveryCheckpointNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var repoID: String
    public var branchName: String
    public var preIntegrationSHA: String
    public var postIntegrationSHA: String?
    public var revertCommitSHA: String?
    public var includesDatabaseMigrations: Bool
    public var externalSideEffectsNote: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        repoID: String,
        branchName: String,
        preIntegrationSHA: String,
        postIntegrationSHA: String? = nil,
        revertCommitSHA: String? = nil,
        includesDatabaseMigrations: Bool = false,
        externalSideEffectsNote: String = "Git revert restores source code only; deployment and database migrations require separate rollback procedures.",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.repoID = repoID
        self.branchName = branchName
        self.preIntegrationSHA = preIntegrationSHA
        self.postIntegrationSHA = postIntegrationSHA
        self.revertCommitSHA = revertCommitSHA
        self.includesDatabaseMigrations = includesDatabaseMigrations
        self.externalSideEffectsNote = externalSideEffectsNote
        self.createdAt = createdAt
    }
}

// MARK: - Orchestration Modes & Execution State Machine Enum

public enum GitOrchestrationMode: String, Codable, Sendable, CaseIterable, Hashable {
    case planningMode = "Planning"
    case executionMode = "Execution"
    case qualityMode = "Quality"
    case fullReconciliationMode = "Full Reconciliation"
    case continuousSelfImprovementMode = "Continuous Self-Improvement"
}

public enum ReconciliationExecutionState: String, Codable, Sendable, CaseIterable, Hashable {
    case discovered = "DISCOVERED"
    case analyzing = "ANALYZING"
    case planned = "PLANNED"
    case simulating = "SIMULATING"
    case conflictDetected = "CONFLICT_DETECTED"
    case repairing = "REPAIRING"
    case validating = "VALIDATING"
    case readyForReview = "READY_FOR_REVIEW"
    case approved = "APPROVED"
    case integrating = "INTEGRATING"
    case integrated = "INTEGRATED"
    case monitoring = "MONITORING"
    case rejected = "REJECTED"
    case failed = "FAILED"
    case cancelled = "CANCELLED"
    case blocked = "BLOCKED"
    case superseded = "SUPERSEDED"
    case stale = "STALE"
    case reverted = "REVERTED"

    public var isTerminal: Bool {
        switch self {
        case .rejected, .failed, .cancelled, .blocked, .superseded, .stale, .reverted:
            return true
        default:
            return false
        }
    }
}

// MARK: - Ontology Schema Registration

public enum GitOntologyRegistrar {
    public static func registerAllSchemas(in engine: OntologyEngine) async {
        for kind in GitOntologyEntityKind.allCases {
            await engine.registerSchema(EntityTypeSchema(
                id: "git.\(kind.rawValue)",
                version: "1.0.0",
                requiredProperties: ["authority"],
                optionalProperties: ["repoID", "sha", "branch", "machineID", "modelID"]
            ))
        }
    }
}
