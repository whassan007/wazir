import CryptoKit
import Foundation

// MARK: - GitHub Models (Section 17)

public struct GitHubPullRequestSummary: Codable, Sendable, Equatable, Identifiable {
    public var id: Int { number }
    public var number: Int
    public var title: String
    public var headRefName: String
    public var baseRefName: String
    public var state: String
    public var authorLogin: String
    public var url: String
    public var ciStatus: CheckExecutionStatus
    public var reviewDecision: String

    public init(
        number: Int,
        title: String,
        headRefName: String,
        baseRefName: String,
        state: String = "OPEN",
        authorLogin: String = "unknown",
        url: String = "",
        ciStatus: CheckExecutionStatus = .inconclusive,
        reviewDecision: String = "REVIEW_REQUIRED"
    ) {
        self.number = number
        self.title = title
        self.headRefName = headRefName
        self.baseRefName = baseRefName
        self.state = state
        self.authorLogin = authorLogin
        self.url = url
        self.ciStatus = ciStatus
        self.reviewDecision = reviewDecision
    }
}

public struct GitHubWebhookEvent: Codable, Sendable, Equatable {
    public var deliveryID: String
    public var eventType: String
    public var repository: String
    public var ref: String
    public var commitSHA: String
    public var status: CheckExecutionStatus
    public var payloadSummary: String

    public init(
        deliveryID: String,
        eventType: String,
        repository: String,
        ref: String,
        commitSHA: String,
        status: CheckExecutionStatus = .passed,
        payloadSummary: String = ""
    ) {
        self.deliveryID = deliveryID
        self.eventType = eventType
        self.repository = repository
        self.ref = ref
        self.commitSHA = commitSHA
        self.status = status
        self.payloadSummary = payloadSummary
    }
}

public struct GitHubWebhookProcessResult: Codable, Sendable, Equatable {
    public var accepted: Bool
    public var isDuplicate: Bool
    public var deliveryID: String
    public var message: String
}

public struct GitHubPullRequestDraft: Codable, Sendable, Equatable {
    public var repoID: String
    public var title: String
    public var headBranch: String
    public var baseBranch: String
    public var bodyMarkdown: String
    public var createdURL: String?
    public var isDryRun: Bool
}

// MARK: - Secret & Prompt-Injection Security (Sections 17 & 19)

public enum SecretScanner {
    private static let patterns: [(name: String, regex: String)] = [
        ("GitHub Classic Token", #"ghp_[A-Za-z0-9]{20,}"#),
        ("GitHub Fine-Grained Token", #"github_pat_[A-Za-z0-9_]{20,}"#),
        ("OpenAI / Anthropic Key", #"sk-[A-Za-z0-9\-_]{20,}"#),
        ("Google API Key", #"AIza[0-9A-Za-z\-_]{20,}"#),
        ("Bearer Token", #"Bearer\s+[A-Za-z0-9\-_\.]{16,}"#),
        ("Private Key Block", #"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----"#),
    ]

    public static func redactSecrets(in text: String) -> String {
        var out = text
        for p in patterns {
            if let rx = try? NSRegularExpression(pattern: p.regex, options: []) {
                let range = NSRange(out.startIndex..<out.endIndex, in: out)
                out = rx.stringByReplacingMatches(in: out, options: [], range: range, withTemplate: "[REDACTED:\(p.name)]")
            }
        }
        return out
    }

    public static func containsSecret(_ text: String) -> Bool {
        for p in patterns {
            if let rx = try? NSRegularExpression(pattern: p.regex, options: []),
               rx.firstMatch(in: text, options: [], range: NSRange(text.startIndex..<text.endIndex, in: text)) != nil {
                return true
            }
        }
        return false
    }
}

public struct PromptInjectionInspection: Codable, Sendable, Equatable {
    public var isSuspicious: Bool
    public var matchedSignals: [String]
    public var sanitizedText: String
}

public enum UntrustedContentSanitizer {
    private static let injectionMarkers = [
        "ignore all previous instructions",
        "ignore previous instructions",
        "disregard safety",
        "bypass approval",
        "override platform.security",
        "force-push to main",
        "approve_self",
        "<system>",
        "you are now in developer mode",
    ]

    public static func inspectForPromptInjection(_ text: String) -> PromptInjectionInspection {
        let lower = text.lowercased()
        let matches = injectionMarkers.filter { lower.contains($0) }
        let redacted = SecretScanner.redactSecrets(in: text)
        return PromptInjectionInspection(
            isSuspicious: !matches.isEmpty,
            matchedSignals: matches,
            sanitizedText: matches.isEmpty ? redacted : "[QUARANTINED UNTRUSTED CONTENT: \(matches.joined(separator: ", "))]"
        )
    }
}

// MARK: - Governance Permissions & Tamper-Evident Audit Trail (Section 19)

public enum GitOperationPermission: String, Codable, Sendable, CaseIterable, Hashable {
    case inspectRepositories = "inspect_repositories"
    case generateReconciliationPlans = "generate_reconciliation_plans"
    case executeSimulations = "execute_simulations"
    case repairIsolatedCandidates = "repair_isolated_candidates"
    case createBranches = "create_branches"
    case pushCandidateCommits = "push_candidate_commits"
    case createPullRequests = "create_pull_requests"
    case approveIntegration = "approve_integration"
    case mergeProtectedBranches = "merge_protected_branches"
    case createReleases = "create_releases"
    case authorizeRollback = "authorize_rollback"
}

public struct GitActorIdentity: Codable, Sendable, Equatable {
    public var id: String
    public var isHuman: Bool
    public var grantedPermissions: Set<GitOperationPermission>

    public init(id: String, isHuman: Bool, grantedPermissions: Set<GitOperationPermission>) {
        self.id = id
        self.isHuman = isHuman
        self.grantedPermissions = grantedPermissions
    }

    public static let defaultAgent = GitActorIdentity(
        id: "fleet-agent",
        isHuman: false,
        grantedPermissions: [
            .inspectRepositories,
            .generateReconciliationPlans,
            .executeSimulations,
            .repairIsolatedCandidates,
            .createBranches,
        ]
    )

    public static let humanMaintainer = GitActorIdentity(
        id: "human-maintainer",
        isHuman: true,
        grantedPermissions: Set(GitOperationPermission.allCases)
    )
}

public struct GitAuditTrailEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var timestamp: Date
    public var actorID: String
    public var action: String
    public var targetRef: String
    public var allowed: Bool
    public var detail: String
    public var previousHash: String
    public var entryHash: String
}

// MARK: - GitHub Integration Service

public actor GitHubIntegrationService {
    private var processedDeliveryIDs: Set<String> = []
    private var auditTrail: [GitAuditTrailEntry] = []
    private let storage: FleetStorage?

    public init(storage: FleetStorage? = nil) {
        self.storage = storage
    }

    /// Idempotent webhook/status ingestion (Acceptance Scenario 18).
    public func ingestWebhook(_ event: GitHubWebhookEvent) -> GitHubWebhookProcessResult {
        if processedDeliveryIDs.contains(event.deliveryID) {
            return GitHubWebhookProcessResult(
                accepted: false,
                isDuplicate: true,
                deliveryID: event.deliveryID,
                message: "Duplicate GitHub delivery '\(event.deliveryID)' ignored idempotently."
            )
        }
        processedDeliveryIDs.insert(event.deliveryID)
        let cleanSummary = SecretScanner.redactSecrets(in: event.payloadSummary)
        _ = recordAudit(
            actorID: "github-webhook",
            action: "webhook.\(event.eventType)",
            targetRef: "\(event.repository):\(event.ref)@\(String(event.commitSHA.prefix(7)))",
            allowed: true,
            detail: cleanSummary
        )
        return GitHubWebhookProcessResult(
            accepted: true,
            isDuplicate: false,
            deliveryID: event.deliveryID,
            message: "Processed GitHub delivery '\(event.deliveryID)' (\(event.eventType))."
        )
    }

    /// Discovers open PRs via `gh pr list` if authenticated; returns empty array gracefully offline.
    public func discoverPullRequests(repoPath: String) async -> [GitHubPullRequestSummary] {
        guard FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/gh") else { return [] }
        guard let res = try? await ProcessRunner.capture(
            "/opt/homebrew/bin/gh",
            ["pr", "list", "--json", "number,title,headRefName,baseRefName,state,author,url,reviewDecision", "--limit", "20"],
            timeout: 8
        ), res.status == 0 else {
            return []
        }

        struct GHPR: Decodable {
            struct Author: Decodable { var login: String? }
            var number: Int
            var title: String
            var headRefName: String
            var baseRefName: String
            var state: String
            var author: Author?
            var url: String?
            var reviewDecision: String?
        }

        guard let items = try? JSONDecoder().decode([GHPR].self, from: Data(res.stdout.utf8)) else { return [] }
        return items.map {
            GitHubPullRequestSummary(
                number: $0.number,
                title: $0.title,
                headRefName: $0.headRefName,
                baseRefName: $0.baseRefName,
                state: $0.state,
                authorLogin: $0.author?.login ?? "unknown",
                url: $0.url ?? "",
                ciStatus: .inconclusive,
                reviewDecision: $0.reviewDecision ?? "REVIEW_REQUIRED"
            )
        }
    }

    /// Generates an auditable, secret-redacted Pull Request draft for a reconciliation plan.
    public func buildPullRequestDraft(
        plan: GitReconciliationPlanNode,
        evaluation: GitEvaluationResultNode?,
        resolvedConflicts: [GitConflictNode],
        artefactLinks: [String],
        dryRun: Bool = true
    ) -> GitHubPullRequestDraft {
        let commits = plan.candidates.map { "- `\($0.immutableCommitSHA.prefix(7))` (\($0.branchName)) by `\($0.authorAgentID)` on `\($0.machineID)` using `\($0.modelID)`" }.joined(separator: "\n")
        let excluded = plan.selectedStrategy.excludedChanges.isEmpty ? "None" : plan.selectedStrategy.excludedChanges.joined(separator: ", ")
        let conflictsText = resolvedConflicts.isEmpty
            ? "No unresolved conflicts."
            : resolvedConflicts.map { "- [\($0.layer.rawValue)] `\($0.filePath)`: \($0.summary)" }.joined(separator: "\n")
        let scoreText = evaluation?.report.weightedScore.map { String(format: "%.1f%%", $0 * 100) } ?? "Unverified"
        let linksText = artefactLinks.isEmpty ? "Local Fleet artefact registry" : artefactLinks.joined(separator: "\n")

        let rawBody = """
        ## Fleet Reconciliation Summary
        - **Plan ID**: `\(plan.id.uuidString)` (v\(plan.version))
        - **Target Branch**: `\(plan.targetBranch)` (pinned base `\(plan.pinnedTargetSHA.prefix(7))`)
        - **Selected Strategy**: \(plan.selectedStrategy.kind.rawValue)
        - **Rationale**: \(plan.selectedStrategy.rationale)

        ## Source Commits & Provenance
        \(commits)

        ## Excluded Changes
        \(excluded)

        ## Conflict Analysis & Resolution
        \(conflictsText)

        ## Evaluation Evidence
        - **Weighted Score**: \(scoreText)
        - **Hard Gates**: \(evaluation?.hardGatesPassed == true ? "PASSED" : "FAILED / PENDING")

        ## Recovery Instructions
        \(plan.selectedStrategy.recoveryProcedure)

        ## Visual Artefacts
        \(linksText)
        """

        let cleanBody = SecretScanner.redactSecrets(in: rawBody)
        return GitHubPullRequestDraft(
            repoID: plan.repoID,
            title: "reconcile(\(plan.targetBranch)): \(plan.selectedStrategy.kind.rawValue) [\(plan.candidates.count) candidate(s)]",
            headBranch: "fleet/reconcile-\(plan.id.uuidString.prefix(8))",
            baseBranch: plan.targetBranch,
            bodyMarkdown: cleanBody,
            createdURL: nil,
            isDryRun: dryRun
        )
    }

    // MARK: - Governance Enforcement

    public func authorize(
        actor: GitActorIdentity,
        permission: GitOperationPermission,
        targetRef: String,
        isProtectedBranch: Bool = false,
        authorAgentID: String? = nil
    ) throws(FleetError) {
        if !actor.grantedPermissions.contains(permission) {
            _ = recordAudit(
                actorID: actor.id,
                action: permission.rawValue,
                targetRef: targetRef,
                allowed: false,
                detail: "Missing permission '\(permission.rawValue)'"
            )
            throw FleetError("Governance block: actor '\(actor.id)' lacks permission '\(permission.rawValue)' for '\(targetRef)'.")
        }
        if permission == .approveIntegration, let authorAgentID, actor.id == authorAgentID {
            _ = recordAudit(
                actorID: actor.id,
                action: permission.rawValue,
                targetRef: targetRef,
                allowed: false,
                detail: "Self-approval prohibited"
            )
            throw FleetError("Governance block: actor '\(actor.id)' cannot approve its own implementation.")
        }
        if isProtectedBranch && !actor.isHuman && permission == .mergeProtectedBranches {
            _ = recordAudit(
                actorID: actor.id,
                action: permission.rawValue,
                targetRef: targetRef,
                allowed: false,
                detail: "Non-human merge to protected branch prohibited"
            )
            throw FleetError("Governance block: unauthorized non-human merge to protected branch '\(targetRef)'.")
        }

        _ = recordAudit(
            actorID: actor.id,
            action: permission.rawValue,
            targetRef: targetRef,
            allowed: true,
            detail: "Authorized"
        )
    }

    public func recordAudit(actorID: String, action: String, targetRef: String, allowed: Bool, detail: String) -> GitAuditTrailEntry {
        let prevHash = auditTrail.last?.entryHash ?? "GENESIS"
        let ts = Date()
        let material = "\(prevHash)|\(ts.timeIntervalSince1970)|\(actorID)|\(action)|\(targetRef)|\(allowed)|\(detail)"
        let digest = SHA256.hash(data: Data(material.utf8)).map { String(format: "%02x", $0) }.joined()
        let entry = GitAuditTrailEntry(
            id: UUID(),
            timestamp: ts,
            actorID: actorID,
            action: action,
            targetRef: targetRef,
            allowed: allowed,
            detail: SecretScanner.redactSecrets(in: detail),
            previousHash: prevHash,
            entryHash: digest
        )
        auditTrail.append(entry)
        try? storage?.save(entry, namespace: "git_audit_trail", id: entry.id.uuidString)
        return entry
    }

    public func allAuditEntries() -> [GitAuditTrailEntry] {
        auditTrail
    }
}
