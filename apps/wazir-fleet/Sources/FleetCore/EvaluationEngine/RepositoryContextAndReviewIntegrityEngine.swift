import CryptoKit
import Foundation

// MARK: - Section 2: Mandatory Project Execution Context

public enum ExecutionPermissionScope: String, Codable, Sendable, CaseIterable, Hashable {
    case readOnlyAudit = "read_only_audit"
    case isolatedWorktreeWrite = "isolated_worktree_write"
    case fullControlledExecution = "full_controlled_execution"
}

public enum ReviewExecutionMode: String, Codable, Sendable, CaseIterable, Hashable {
    case codeReview = "code_review"
    case qualityAudit = "quality_audit"
    case architectureAudit = "architecture_audit"
    case securityAudit = "security_audit"
    case privacyAudit = "privacy_audit"
}

public struct ProjectExecutionContext: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(runID.uuidString):\(subtaskID)" }
    public let projectID: String
    public let repositoryID: String
    public let repositoryCanonicalIdentity: String
    public let repositoryPath: String
    public let branch: String
    public let commitSHA: String
    public let worktreeIdentity: String
    public let runID: UUID
    public let conversationID: String
    public let taskID: String
    public let subtaskID: String
    public let workerID: String
    public let modelID: String
    public let executionMode: ReviewExecutionMode
    public let contextVersion: Int
    public let permissionScope: ExecutionPermissionScope
    public let createdAt: Date

    public init(
        projectID: String,
        repositoryID: String,
        repositoryCanonicalIdentity: String,
        repositoryPath: String,
        branch: String,
        commitSHA: String,
        worktreeIdentity: String = "primary",
        runID: UUID = UUID(),
        conversationID: String = UUID().uuidString,
        taskID: String = "root-task",
        subtaskID: String = "root-subtask",
        workerID: String = "local-worker",
        modelID: String = "unassigned",
        executionMode: ReviewExecutionMode = .codeReview,
        contextVersion: Int = 1,
        permissionScope: ExecutionPermissionScope = .readOnlyAudit,
        createdAt: Date = Date()
    ) {
        self.projectID = projectID
        self.repositoryID = repositoryID
        self.repositoryCanonicalIdentity = repositoryCanonicalIdentity
        self.repositoryPath = repositoryPath
        self.branch = branch
        self.commitSHA = commitSHA
        self.worktreeIdentity = worktreeIdentity
        self.runID = runID
        self.conversationID = conversationID
        self.taskID = taskID
        self.subtaskID = subtaskID
        self.workerID = workerID
        self.modelID = modelID
        self.executionMode = executionMode
        self.contextVersion = contextVersion
        self.permissionScope = permissionScope
        self.createdAt = createdAt
    }

    public func scoped(
        taskID: String? = nil,
        subtaskID: String? = nil,
        workerID: String? = nil,
        modelID: String? = nil
    ) -> ProjectExecutionContext {
        ProjectExecutionContext(
            projectID: projectID,
            repositoryID: repositoryID,
            repositoryCanonicalIdentity: repositoryCanonicalIdentity,
            repositoryPath: repositoryPath,
            branch: branch,
            commitSHA: commitSHA,
            worktreeIdentity: worktreeIdentity,
            runID: runID,
            conversationID: conversationID,
            taskID: taskID ?? self.taskID,
            subtaskID: subtaskID ?? self.subtaskID,
            workerID: workerID ?? self.workerID,
            modelID: modelID ?? self.modelID,
            executionMode: executionMode,
            contextVersion: contextVersion,
            permissionScope: permissionScope,
            createdAt: createdAt
        )
    }

    public func isolationCacheKey(auditConfigurationID: String) -> String {
        let raw = "\(projectID)|\(repositoryID)|\(commitSHA)|\(auditConfigurationID)|v\(contextVersion)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Section 3: Mandatory Execution Preflight

public struct ToolExecutionEvidenceRecord: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let runID: UUID
    public let projectID: String
    public let workerID: String
    public let command: String
    public let workingDirectory: String
    public let exitCode: Int32
    public let stdoutPreview: String
    public let stderrPreview: String
    public let executedAt: Date

    public init(
        id: UUID = UUID(),
        runID: UUID,
        projectID: String,
        workerID: String,
        command: String,
        workingDirectory: String,
        exitCode: Int32,
        stdoutPreview: String,
        stderrPreview: String = "",
        executedAt: Date = Date()
    ) {
        self.id = id
        self.runID = runID
        self.projectID = projectID
        self.workerID = workerID
        self.command = command
        self.workingDirectory = workingDirectory
        self.exitCode = exitCode
        self.stdoutPreview = stdoutPreview
        self.stderrPreview = stderrPreview
        self.executedAt = executedAt
    }
}

public struct PreflightCheckItem: Codable, Sendable, Equatable, Identifiable {
    public var id: String { name }
    public let name: String
    public let passed: Bool
    public let detail: String
}

public struct PreflightVerificationReport: Codable, Sendable, Equatable {
    public let passed: Bool
    public let resolvedTopLevelPath: String?
    public let resolvedBranch: String?
    public let resolvedCommitSHA: String?
    public let trackedFiles: [String]
    public let checks: [PreflightCheckItem]
    public let toolRecords: [ToolExecutionEvidenceRecord]
    public let failureReasons: [String]
}

public enum MandatoryExecutionPreflightEngine {
    public static func runPreflight(
        context: ProjectExecutionContext,
        workerHasFilesystemAccess: Bool = true,
        workerReportedProjectID: String? = nil,
        workerCheckoutCommitSHA: String? = nil
    ) async -> PreflightVerificationReport {
        var checks: [PreflightCheckItem] = []
        var records: [ToolExecutionEvidenceRecord] = []
        var failures: [String] = []

        func recordCheck(_ name: String, _ passed: Bool, _ detail: String) {
            checks.append(PreflightCheckItem(name: name, passed: passed, detail: detail))
            if !passed { failures.append("\(name): \(detail)") }
        }

        let path = context.repositoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let fm = FileManager.default
        var isDir: ObjCBool = false
        let dirExists = !path.isEmpty && path != "/" && fm.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
        recordCheck("repository_exists", dirExists, dirExists ? "Directory exists at \(path)" : "Invalid or missing repository path '\(path)'")

        let projectMatch = (workerReportedProjectID == nil || workerReportedProjectID == context.projectID)
        recordCheck("project_identity_match", projectMatch, projectMatch ? "Project ID \(context.projectID) verified" : "Worker project ID '\(workerReportedProjectID ?? "")' != '\(context.projectID)'")

        recordCheck("worker_repository_access", workerHasFilesystemAccess, workerHasFilesystemAccess ? "Worker has repository access" : "Worker '\(context.workerID)' cannot access repository")

        guard dirExists && projectMatch && workerHasFilesystemAccess else {
            return PreflightVerificationReport(
                passed: false,
                resolvedTopLevelPath: nil,
                resolvedBranch: nil,
                resolvedCommitSHA: nil,
                trackedFiles: [],
                checks: checks,
                toolRecords: records,
                failureReasons: failures
            )
        }

        let workURL = URL(fileURLWithPath: path)

        func runTool(_ exe: String, _ args: [String], cmdLabel: String) async -> ProcessRunner.Captured? {
            let cap = try? await ProcessRunner.capture(exe, args, timeout: 20, workingDirectory: workURL)
            records.append(ToolExecutionEvidenceRecord(
                runID: context.runID,
                projectID: context.projectID,
                workerID: context.workerID,
                command: cmdLabel,
                workingDirectory: path,
                exitCode: cap?.status ?? -1,
                stdoutPreview: String((cap?.stdout ?? "").prefix(600)),
                stderrPreview: String((cap?.stderr ?? "").prefix(300))
            ))
            return cap
        }

        let pwdCap = await runTool("/bin/pwd", [], cmdLabel: "pwd")
        let resolvedPwd = (pwdCap?.stdout ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let canonicalWorkPath = workURL.standardizedFileURL.resolvingSymlinksInPath().path
        let canonicalPwd = URL(fileURLWithPath: resolvedPwd).standardizedFileURL.resolvingSymlinksInPath().path
        let pwdOK = (pwdCap?.status == 0) && !resolvedPwd.isEmpty && resolvedPwd != "/" && canonicalPwd == canonicalWorkPath
        recordCheck("working_directory_pwd", pwdOK, pwdOK ? "pwd=\(resolvedPwd)" : "Working directory mismatch: pwd='\(resolvedPwd)' expected='\(canonicalWorkPath)'")

        let topCap = await runTool("/usr/bin/git", ["-C", path, "rev-parse", "--show-toplevel"], cmdLabel: "git rev-parse --show-toplevel")
        let topPath = (topCap?.stdout ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let canonicalTop = URL(fileURLWithPath: topPath).standardizedFileURL.resolvingSymlinksInPath().path
        let gitOK = (topCap?.status == 0) && !topPath.isEmpty && canonicalTop == canonicalWorkPath
        recordCheck("valid_git_checkout", gitOK, gitOK ? "Git root \(topPath)" : "Directory is not the Git checkout root (got '\(topPath)')")

        let headCap = await runTool("/usr/bin/git", ["-C", path, "rev-parse", "HEAD"], cmdLabel: "git rev-parse HEAD")
        let headSHA = (headCap?.stdout ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedSHA = context.commitSHA.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveWorkerSHA = workerCheckoutCommitSHA ?? headSHA
        let commitMatches = (headCap?.status == 0) && !headSHA.isEmpty
            && (expectedSHA.isEmpty || expectedSHA == "HEAD" || headSHA.hasPrefix(expectedSHA) || expectedSHA.hasPrefix(headSHA))
            && (effectiveWorkerSHA == headSHA || effectiveWorkerSHA.hasPrefix(headSHA) || headSHA.hasPrefix(effectiveWorkerSHA))
        recordCheck("expected_commit_available", commitMatches, commitMatches ? "Commit \(headSHA.prefix(10))" : "Commit mismatch: checkout '\(effectiveWorkerSHA)' != expected '\(expectedSHA)' (HEAD '\(headSHA)')")

        let statusCap = await runTool("/usr/bin/git", ["-C", path, "status", "--porcelain"], cmdLabel: "git status --porcelain")
        recordCheck("git_status_accessible", statusCap?.status == 0, statusCap?.status == 0 ? "git status readable" : "git status failed")

        let lsCap = await runTool("/usr/bin/git", ["-C", path, "ls-files"], cmdLabel: "git ls-files")
        let tracked = (lsCap?.stdout ?? "").split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        let lsOK = (lsCap?.status == 0) && !tracked.isEmpty
        recordCheck("tracked_files_discovered", lsOK, lsOK ? "\(tracked.count) tracked file(s)" : "No tracked files discovered via git ls-files")

        let branchCap = try? await ProcessRunner.capture("/usr/bin/git", ["-C", path, "rev-parse", "--abbrev-ref", "HEAD"], timeout: 5, workingDirectory: workURL)
        let branch = branchCap?.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        return PreflightVerificationReport(
            passed: failures.isEmpty,
            resolvedTopLevelPath: topPath.isEmpty ? nil : topPath,
            resolvedBranch: branch?.isEmpty == false ? branch : context.branch,
            resolvedCommitSHA: headSHA.isEmpty ? nil : headSHA,
            trackedFiles: tracked,
            checks: checks,
            toolRecords: records,
            failureReasons: failures
        )
    }
}

// MARK: - Section 4: Distributed Worker Repository Access

public enum WorkerCapabilityClass: String, Codable, Sendable, CaseIterable {
    case localExecutionCapableCLI = "local_execution_capable_cli"
    case remoteExecutionWorker = "remote_execution_worker"
    case inferenceOnlyEndpoint = "inference_only_endpoint"
}

public struct DistributedWorkerProfile: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let machineName: String
    public let providerKind: String
    public let capabilityClass: WorkerCapabilityClass
    public let isAvailable: Bool
    public let hasRepositoryCheckout: Bool
    public let checkoutCommitSHA: String?

    public init(
        id: String,
        machineName: String,
        providerKind: String,
        capabilityClass: WorkerCapabilityClass,
        isAvailable: Bool = true,
        hasRepositoryCheckout: Bool = true,
        checkoutCommitSHA: String? = nil
    ) {
        self.id = id
        self.machineName = machineName
        self.providerKind = providerKind
        self.capabilityClass = capabilityClass
        self.isAvailable = isAvailable
        self.hasRepositoryCheckout = hasRepositoryCheckout
        self.checkoutCommitSHA = checkoutCommitSHA
    }
}

public struct RetrievedSourceExcerpt: Codable, Sendable, Equatable, Identifiable {
    public var id: String { relativePath }
    public let relativePath: String
    public let totalLineCount: Int
    public let contentWithLineNumbers: String
}

public enum DistributedWorkerRepositoryAccessCoordinator {
    public static func selectEligibleWorkers(
        candidates: [DistributedWorkerProfile],
        requiredCommitSHA: String
    ) -> (eligible: [DistributedWorkerProfile], excluded: [(workerID: String, reason: String)]) {
        var eligible: [DistributedWorkerProfile] = []
        var excluded: [(String, String)] = []

        for w in candidates {
            guard w.isAvailable else {
                excluded.append((w.id, "Worker unavailable"))
                continue
            }
            switch w.capabilityClass {
            case .inferenceOnlyEndpoint:
                // Inference-only endpoints receive verified source excerpts from Fleet's tool layer.
                eligible.append(w)
            case .localExecutionCapableCLI, .remoteExecutionWorker:
                guard w.hasRepositoryCheckout else {
                    excluded.append((w.id, "No verified repository checkout on \(w.machineName)"))
                    continue
                }
                if let sha = w.checkoutCommitSHA, !requiredCommitSHA.isEmpty, requiredCommitSHA != "HEAD",
                   !(sha.hasPrefix(requiredCommitSHA) || requiredCommitSHA.hasPrefix(sha)) {
                    excluded.append((w.id, "Checkout commit \(sha) mismatches required \(requiredCommitSHA)"))
                    continue
                }
                eligible.append(w)
            }
        }
        return (eligible, excluded)
    }

    /// Controlled read-only source retrieval layer for inference-only models and critics.
    public static func retrieveVerifiedSourceBundle(
        context: ProjectExecutionContext,
        relativePaths: [String],
        maxFiles: Int = 20,
        maxLinesPerFile: Int = 180
    ) -> (excerpts: [RetrievedSourceExcerpt], toolRecords: [ToolExecutionEvidenceRecord]) {
        var excerpts: [RetrievedSourceExcerpt] = []
        var records: [ToolExecutionEvidenceRecord] = []
        let rootURL = URL(fileURLWithPath: context.repositoryPath).standardizedFileURL

        for rel in relativePaths.prefix(maxFiles) {
            let fileURL = rootURL.appendingPathComponent(rel).standardizedFileURL
            guard fileURL.path.hasPrefix(rootURL.path),
                  let text = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let numbered = lines.prefix(maxLinesPerFile).enumerated().map { idx, line in
                "\(idx + 1): \(line)"
            }.joined(separator: "\n")
            excerpts.append(RetrievedSourceExcerpt(
                relativePath: rel,
                totalLineCount: lines.count,
                contentWithLineNumbers: numbered
            ))
            records.append(ToolExecutionEvidenceRecord(
                runID: context.runID,
                projectID: context.projectID,
                workerID: context.workerID,
                command: "read_source \(rel)",
                workingDirectory: context.repositoryPath,
                exitCode: 0,
                stdoutPreview: "\(lines.count) lines read"
            ))
        }
        return (excerpts, records)
    }
}

// MARK: - Section 5: Strict Project Isolation Store

public struct IsolatedCachedReviewEntry: Codable, Sendable, Equatable {
    public let cacheKey: String
    public let projectID: String
    public let repositoryID: String
    public let commitSHA: String
    public let report: EvidenceBackedCodeReviewReport
}

public actor ProjectIsolationStore {
    private let storage: FleetStorage
    private var conversationsByProject: [String: [String]] = [:]
    private var cachedReviewsByKey: [String: IsolatedCachedReviewEntry] = [:]
    private var reportsByProject: [String: [EvidenceBackedCodeReviewReport]] = [:]

    public init(storage: FleetStorage = FleetStorage.inMemoryOrFallback()) {
        self.storage = storage
    }

    public func appendConversationMessage(_ message: String, for context: ProjectExecutionContext) {
        conversationsByProject[context.projectID, default: []].append("[\(context.runID.uuidString)] \(message)")
    }

    public func conversationMessages(for projectID: String) -> [String] {
        conversationsByProject[projectID] ?? []
    }

    public func cacheReviewReport(_ report: EvidenceBackedCodeReviewReport, for context: ProjectExecutionContext, configID: String = "default") {
        let key = context.isolationCacheKey(auditConfigurationID: configID)
        let entry = IsolatedCachedReviewEntry(
            cacheKey: key,
            projectID: context.projectID,
            repositoryID: context.repositoryID,
            commitSHA: context.commitSHA,
            report: report
        )
        cachedReviewsByKey[key] = entry
        reportsByProject[context.projectID, default: []].append(report)
        try? storage.save(entry, namespace: "isolated_review_cache", id: key)
    }

    public func lookupCachedReview(for context: ProjectExecutionContext, configID: String = "default") -> EvidenceBackedCodeReviewReport? {
        let key = context.isolationCacheKey(auditConfigurationID: configID)
        guard let entry = cachedReviewsByKey[key] ?? (try? storage.load(IsolatedCachedReviewEntry.self, namespace: "isolated_review_cache", id: key)) else {
            return nil
        }
        // Strict anti-contamination guard
        guard entry.projectID == context.projectID,
              entry.repositoryID == context.repositoryID,
              entry.commitSHA == context.commitSHA else {
            return nil
        }
        return entry.report
    }

    public func reviewHistory(for projectID: String) -> [EvidenceBackedCodeReviewReport] {
        reportsByProject[projectID] ?? []
    }
}

// MARK: - Section 6, 7 & 8: Evidence-Backed Code Review, Validation & State Machine

public enum ReviewExecutionLifecycleState: String, Codable, Sendable, CaseIterable {
    case pending = "Pending"
    case preflight = "Preflight"
    case ready = "Ready"
    case running = "Running"
    case validating = "Validating"
    case completed = "Completed"
    case partiallyCompleted = "Partially completed"
    case blocked = "Blocked"
    case failed = "Failed"
    case cancelled = "Cancelled"

    public var isTerminalSuccess: Bool {
        self == .completed || self == .partiallyCompleted
    }
}

public enum CodeReviewFindingRejectionReason: String, Codable, Sendable, Equatable {
    case nonexistentFile = "cited_file_does_not_exist"
    case lineRangeOutOfBounds = "line_range_out_of_bounds"
    case nonexistentFunctionOrComponent = "function_or_component_not_found"
    case evidenceMismatch = "supporting_evidence_does_not_match_source"
    case wrongProject = "finding_belongs_to_different_project"
    case unverifiedCommandExecution = "claimed_command_lacks_execution_record"
    case hallucinatedLanguageOrRepo = "hallucinated_language_or_repository_mismatch"
    case genericChecklistWithoutCodeInspection = "generic_checklist_without_code_inspection"
}

public struct CodeReviewFindingRecord: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let projectID: String
    public let severity: AuditSeverity
    public let relativeFilePath: String
    public let lineStart: Int
    public let lineEnd: Int
    public let functionOrComponent: String
    public let defectDescription: String
    public let supportingSourceEvidence: String
    public let failureMechanism: String
    public let potentialImpact: String
    public let recommendedRemediation: String
    public let confidenceLevel: Double
    public let verificationStatus: UnifiedVerificationStatus
    public let reviewedCommitSHA: String
    public let claimedCommand: String?
    public let rejectionReason: CodeReviewFindingRejectionReason?

    public init(
        id: String = UUID().uuidString,
        projectID: String,
        severity: AuditSeverity,
        relativeFilePath: String,
        lineStart: Int,
        lineEnd: Int,
        functionOrComponent: String,
        defectDescription: String,
        supportingSourceEvidence: String,
        failureMechanism: String,
        potentialImpact: String,
        recommendedRemediation: String,
        confidenceLevel: Double,
        verificationStatus: UnifiedVerificationStatus = .unverified,
        reviewedCommitSHA: String,
        claimedCommand: String? = nil,
        rejectionReason: CodeReviewFindingRejectionReason? = nil
    ) {
        self.id = id
        self.projectID = projectID
        self.severity = severity
        self.relativeFilePath = relativeFilePath
        self.lineStart = lineStart
        self.lineEnd = lineEnd
        self.functionOrComponent = functionOrComponent
        self.defectDescription = defectDescription
        self.supportingSourceEvidence = supportingSourceEvidence
        self.failureMechanism = failureMechanism
        self.potentialImpact = potentialImpact
        self.recommendedRemediation = recommendedRemediation
        self.confidenceLevel = confidenceLevel
        self.verificationStatus = verificationStatus
        self.reviewedCommitSHA = reviewedCommitSHA
        self.claimedCommand = claimedCommand
        self.rejectionReason = rejectionReason
    }
}

public struct LanguageToolchainProfile: Codable, Sendable, Equatable {
    public let detectedLanguages: [String]
    public let detectedFrameworks: [String]
    public let sourceFiles: [String]
}

// MARK: - Section 9: Code Review Dashboard Section Report

public struct CodeReviewDashboardSectionReport: Codable, Sendable, Equatable {
    public let projectID: String
    public let repositoryID: String
    public let reviewedBranch: String
    public let reviewedCommitSHA: String
    public let reviewStartedAt: Date
    public let reviewCompletedAt: Date
    public let filesDiscovered: Int
    public let filesInspected: Int
    public let filesExcluded: Int
    public let filesRemaining: Int
    public let coverageByComponent: [String: Double]
    public let verifiedDefectsBySeverity: [String: Int]
    public let unverifiedAndRejectedCount: Int
    public let testAndStaticAnalysisSummary: String
    public let workerParticipation: [String]
    public let modelParticipation: [String]
    public let executionDurationSeconds: Double
    public let tokenUsage: Int
    public let inferenceCostUSD: Double
    public let preflightFailures: [String]
    public let evidenceVerificationRate: Double
    public let reviewCompletenessPercent: Double
    public let resolvedSincePreviousReview: Int
    public let scoreLabel: String
    public let isCurrentCommitReview: Bool
}

public struct EvidenceBackedCodeReviewReport: Codable, Sendable, Equatable {
    public let context: ProjectExecutionContext
    public let state: ReviewExecutionLifecycleState
    public let stateHistory: [ReviewExecutionLifecycleState]
    public let preflight: PreflightVerificationReport
    public let toolchain: LanguageToolchainProfile
    public let verifiedFindings: [CodeReviewFindingRecord]
    public let rejectedFindings: [CodeReviewFindingRecord]
    public let toolExecutionRecords: [ToolExecutionEvidenceRecord]
    public let dashboardSection: CodeReviewDashboardSectionReport
}

public enum IndependentEvidenceValidator {
    public static func detectToolchain(from trackedFiles: [String]) -> LanguageToolchainProfile {
        var langs = Set<String>()
        var frameworks = Set<String>()
        var sourceFiles: [String] = []

        for f in trackedFiles {
            let lowerPath = f.lowercased()
            if lowerPath.contains("/node_modules/") || lowerPath.hasPrefix("node_modules/")
                || lowerPath.contains("/.build/") || lowerPath.hasPrefix(".build/")
                || lowerPath.contains("/dist/") || lowerPath.contains("/web-dist/") || lowerPath.contains("/build-tmp/")
                || lowerPath.contains("/.wrangler/") || lowerPath.hasPrefix(".wrangler/")
                || lowerPath.hasPrefix("artifacts/") || lowerPath.contains("/artifacts/")
                || lowerPath.hasPrefix("generated/") || lowerPath.contains("/generated/")
                || lowerPath.hasPrefix("reports/") || lowerPath.contains("/reports/") {
                continue
            }
            let ext = URL(fileURLWithPath: f).pathExtension.lowercased()
            switch ext {
            case "swift": langs.insert("Swift"); sourceFiles.append(f)
            case "py": langs.insert("Python"); sourceFiles.append(f)
            case "ts", "tsx", "js", "jsx": langs.insert("TypeScript/JavaScript"); sourceFiles.append(f)
            case "rs": langs.insert("Rust"); sourceFiles.append(f)
            case "go": langs.insert("Go"); sourceFiles.append(f)
            case "sol": langs.insert("Solidity"); sourceFiles.append(f)
            default: break
            }
            if f == "Package.swift" { frameworks.insert("SwiftPM") }
            if f == "pyproject.toml" || f == "requirements.txt" { frameworks.insert("Python") }
            if f == "package.json" { frameworks.insert("Node.js") }
        }
        return LanguageToolchainProfile(
            detectedLanguages: langs.sorted(),
            detectedFrameworks: frameworks.sorted(),
            sourceFiles: sourceFiles
        )
    }

    public static func validateFindings(
        candidates: [CodeReviewFindingRecord],
        context: ProjectExecutionContext,
        toolchain: LanguageToolchainProfile,
        toolRecords: [ToolExecutionEvidenceRecord]
    ) -> (verified: [CodeReviewFindingRecord], rejected: [CodeReviewFindingRecord]) {
        var verified: [CodeReviewFindingRecord] = []
        var rejected: [CodeReviewFindingRecord] = []
        let rootURL = URL(fileURLWithPath: context.repositoryPath).standardizedFileURL

        for candidate in candidates {
            func reject(_ reason: CodeReviewFindingRejectionReason) {
                rejected.append(CodeReviewFindingRecord(
                    id: candidate.id,
                    projectID: candidate.projectID,
                    severity: candidate.severity,
                    relativeFilePath: candidate.relativeFilePath,
                    lineStart: candidate.lineStart,
                    lineEnd: candidate.lineEnd,
                    functionOrComponent: candidate.functionOrComponent,
                    defectDescription: candidate.defectDescription,
                    supportingSourceEvidence: candidate.supportingSourceEvidence,
                    failureMechanism: candidate.failureMechanism,
                    potentialImpact: candidate.potentialImpact,
                    recommendedRemediation: candidate.recommendedRemediation,
                    confidenceLevel: candidate.confidenceLevel,
                    verificationStatus: .failedVerification,
                    reviewedCommitSHA: candidate.reviewedCommitSHA,
                    claimedCommand: candidate.claimedCommand,
                    rejectionReason: reason
                ))
            }

            if candidate.projectID != context.projectID {
                reject(.wrongProject); continue
            }

            let lowerDesc = candidate.defectDescription.lowercased()
            if (lowerDesc.contains("solidity") || lowerDesc.contains("pragma solidity") || lowerDesc.contains("erc20") || candidate.relativeFilePath.hasSuffix(".sol"))
                && !toolchain.detectedLanguages.contains("Solidity") {
                reject(.hallucinatedLanguageOrRepo); continue
            }

            let fileURL = rootURL.appendingPathComponent(candidate.relativeFilePath).standardizedFileURL
            guard fileURL.path.hasPrefix(rootURL.path),
                  FileManager.default.fileExists(atPath: fileURL.path),
                  let content = try? String(contentsOf: fileURL, encoding: .utf8) else {
                reject(.nonexistentFile); continue
            }

            let lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard candidate.lineStart >= 1, candidate.lineEnd >= candidate.lineStart, candidate.lineEnd <= lines.count else {
                reject(.lineRangeOutOfBounds); continue
            }

            let comp = candidate.functionOrComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            if !comp.isEmpty && comp != "file" && !content.localizedCaseInsensitiveContains(comp) {
                reject(.nonexistentFunctionOrComponent); continue
            }

            let slice = lines[(candidate.lineStart - 1)...(candidate.lineEnd - 1)].joined(separator: "\n")
            let evTrimmed = candidate.supportingSourceEvidence.trimmingCharacters(in: .whitespacesAndNewlines)
            if evTrimmed.isEmpty || !slice.localizedCaseInsensitiveContains(evTrimmed) {
                reject(.evidenceMismatch); continue
            }

            if let cmd = candidate.claimedCommand, !cmd.isEmpty {
                let hasRecord = toolRecords.contains { $0.runID == context.runID && $0.command.localizedCaseInsensitiveContains(cmd) }
                if !hasRecord {
                    reject(.unverifiedCommandExecution); continue
                }
            }

            verified.append(CodeReviewFindingRecord(
                id: candidate.id,
                projectID: candidate.projectID,
                severity: candidate.severity,
                relativeFilePath: candidate.relativeFilePath,
                lineStart: candidate.lineStart,
                lineEnd: candidate.lineEnd,
                functionOrComponent: candidate.functionOrComponent,
                defectDescription: candidate.defectDescription,
                supportingSourceEvidence: candidate.supportingSourceEvidence,
                failureMechanism: candidate.failureMechanism,
                potentialImpact: candidate.potentialImpact,
                recommendedRemediation: candidate.recommendedRemediation,
                confidenceLevel: candidate.confidenceLevel,
                verificationStatus: .independentlyVerified,
                reviewedCommitSHA: context.commitSHA,
                claimedCommand: candidate.claimedCommand,
                rejectionReason: nil
            ))
        }

        return (verified, rejected)
    }

    public static func isGenericChecklistWithoutEvidence(_ text: String) -> Bool {
        let lower = text.lowercased()
        let hasChecklistMarkers = lower.contains("- [ ]") || lower.contains("1. check") || lower.contains("best practices")
        let citesFileLine = text.range(of: #"[A-Za-z0-9_.\-/]+\.[A-Za-z]{1,6}:\d+"#, options: .regularExpression) != nil
        return hasChecklistMarkers && !citesFileLine
    }
}

public enum EvidenceBackedCodeReviewEngine {
    /// Executes an end-to-end read-only, preflight-verified code review on `context`.
    public static func runReview(
        context: ProjectExecutionContext,
        worker: DistributedWorkerProfile = DistributedWorkerProfile(id: "local-cli", machineName: "macbook", providerKind: "qwen", capabilityClass: .localExecutionCapableCLI),
        candidateFindings: [CodeReviewFindingRecord]? = nil,
        rawModelNarrative: String? = nil,
        maxFilesToInspect: Int? = nil,
        workerReportedProjectID: String? = nil,
        workerCheckoutCommitSHA: String? = nil,
        previousResolvedCount: Int = 0
    ) async -> EvidenceBackedCodeReviewReport {
        let startedAt = Date()
        var states: [ReviewExecutionLifecycleState] = [.pending, .preflight]

        let preflight = await MandatoryExecutionPreflightEngine.runPreflight(
            context: context,
            workerHasFilesystemAccess: worker.isAvailable && (worker.capabilityClass == .inferenceOnlyEndpoint || worker.hasRepositoryCheckout),
            workerReportedProjectID: workerReportedProjectID,
            workerCheckoutCommitSHA: workerCheckoutCommitSHA ?? worker.checkoutCommitSHA
        )

        guard preflight.passed else {
            states.append(.blocked)
            let emptyDash = CodeReviewDashboardSectionReport(
                projectID: context.projectID,
                repositoryID: context.repositoryID,
                reviewedBranch: context.branch,
                reviewedCommitSHA: context.commitSHA,
                reviewStartedAt: startedAt,
                reviewCompletedAt: Date(),
                filesDiscovered: preflight.trackedFiles.count,
                filesInspected: 0,
                filesExcluded: preflight.trackedFiles.count,
                filesRemaining: preflight.trackedFiles.count,
                coverageByComponent: [:],
                verifiedDefectsBySeverity: [:],
                unverifiedAndRejectedCount: 0,
                testAndStaticAnalysisSummary: "Preflight failed",
                workerParticipation: [worker.id],
                modelParticipation: [context.modelID],
                executionDurationSeconds: Date().timeIntervalSince(startedAt),
                tokenUsage: 0,
                inferenceCostUSD: 0,
                preflightFailures: preflight.failureReasons,
                evidenceVerificationRate: 0,
                reviewCompletenessPercent: 0,
                resolvedSincePreviousReview: previousResolvedCount,
                scoreLabel: "Insufficient evidence",
                isCurrentCommitReview: false
            )
            return EvidenceBackedCodeReviewReport(
                context: context,
                state: .blocked,
                stateHistory: states,
                preflight: preflight,
                toolchain: LanguageToolchainProfile(detectedLanguages: [], detectedFrameworks: [], sourceFiles: []),
                verifiedFindings: [],
                rejectedFindings: [],
                toolExecutionRecords: preflight.toolRecords,
                dashboardSection: emptyDash
            )
        }

        states.append(.ready)
        states.append(.running)

        let toolchain = IndependentEvidenceValidator.detectToolchain(from: preflight.trackedFiles)
        let targetFiles = maxFilesToInspect.map { Array(toolchain.sourceFiles.prefix($0)) } ?? toolchain.sourceFiles
        let retrieval = DistributedWorkerRepositoryAccessCoordinator.retrieveVerifiedSourceBundle(
            context: context,
            relativePaths: targetFiles,
            maxFiles: max(targetFiles.count, 1)
        )
        let allToolRecords = preflight.toolRecords + retrieval.toolRecords

        if let rawModelNarrative, IndependentEvidenceValidator.isGenericChecklistWithoutEvidence(rawModelNarrative), candidateFindings == nil {
            states.append(.failed)
            let dash = CodeReviewDashboardSectionReport(
                projectID: context.projectID,
                repositoryID: context.repositoryID,
                reviewedBranch: preflight.resolvedBranch ?? context.branch,
                reviewedCommitSHA: preflight.resolvedCommitSHA ?? context.commitSHA,
                reviewStartedAt: startedAt,
                reviewCompletedAt: Date(),
                filesDiscovered: toolchain.sourceFiles.count,
                filesInspected: 0,
                filesExcluded: toolchain.sourceFiles.count,
                filesRemaining: toolchain.sourceFiles.count,
                coverageByComponent: [:],
                verifiedDefectsBySeverity: [:],
                unverifiedAndRejectedCount: 1,
                testAndStaticAnalysisSummary: "Rejected generic checklist without code inspection",
                workerParticipation: [worker.id],
                modelParticipation: [context.modelID],
                executionDurationSeconds: Date().timeIntervalSince(startedAt),
                tokenUsage: 0,
                inferenceCostUSD: 0,
                preflightFailures: [],
                evidenceVerificationRate: 0,
                reviewCompletenessPercent: 0,
                resolvedSincePreviousReview: 0,
                scoreLabel: "Insufficient evidence",
                isCurrentCommitReview: true
            )
            return EvidenceBackedCodeReviewReport(
                context: context,
                state: .failed,
                stateHistory: states,
                preflight: preflight,
                toolchain: toolchain,
                verifiedFindings: [],
                rejectedFindings: [
                    CodeReviewFindingRecord(
                        projectID: context.projectID,
                        severity: .medium,
                        relativeFilePath: toolchain.sourceFiles.first ?? "unknown",
                        lineStart: 1,
                        lineEnd: 1,
                        functionOrComponent: "review",
                        defectDescription: "Model returned a generic checklist without inspecting source files",
                        supportingSourceEvidence: "",
                        failureMechanism: "Generic non-evidenced response",
                        potentialImpact: "Zero files verified",
                        recommendedRemediation: "Inspect source files directly",
                        confidenceLevel: 0.0,
                        verificationStatus: .failedVerification,
                        reviewedCommitSHA: preflight.resolvedCommitSHA ?? context.commitSHA,
                        rejectionReason: .genericChecklistWithoutCodeInspection
                    )
                ],
                toolExecutionRecords: allToolRecords,
                dashboardSection: dash
            )
        }

        let inspectedCount = retrieval.excerpts.count
        if inspectedCount == 0 {
            states.append(.failed)
            let dash = CodeReviewDashboardSectionReport(
                projectID: context.projectID,
                repositoryID: context.repositoryID,
                reviewedBranch: preflight.resolvedBranch ?? context.branch,
                reviewedCommitSHA: preflight.resolvedCommitSHA ?? context.commitSHA,
                reviewStartedAt: startedAt,
                reviewCompletedAt: Date(),
                filesDiscovered: toolchain.sourceFiles.count,
                filesInspected: 0,
                filesExcluded: toolchain.sourceFiles.count,
                filesRemaining: toolchain.sourceFiles.count,
                coverageByComponent: [:],
                verifiedDefectsBySeverity: [:],
                unverifiedAndRejectedCount: 0,
                testAndStaticAnalysisSummary: "Zero files inspected",
                workerParticipation: [worker.id],
                modelParticipation: [context.modelID],
                executionDurationSeconds: Date().timeIntervalSince(startedAt),
                tokenUsage: 0,
                inferenceCostUSD: 0,
                preflightFailures: [],
                evidenceVerificationRate: 0,
                reviewCompletenessPercent: 0,
                resolvedSincePreviousReview: 0,
                scoreLabel: "Not assessed",
                isCurrentCommitReview: true
            )
            return EvidenceBackedCodeReviewReport(
                context: context,
                state: .failed,
                stateHistory: states,
                preflight: preflight,
                toolchain: toolchain,
                verifiedFindings: [],
                rejectedFindings: [],
                toolExecutionRecords: allToolRecords,
                dashboardSection: dash
            )
        }

        states.append(.validating)
        let rawCandidates = candidateFindings ?? scanExcerptsDeterministically(
            excerpts: retrieval.excerpts,
            context: context,
            commitSHA: preflight.resolvedCommitSHA ?? context.commitSHA
        )
        let validated = IndependentEvidenceValidator.validateFindings(
            candidates: rawCandidates,
            context: context,
            toolchain: toolchain,
            toolRecords: allToolRecords
        )

        let totalDiscovered = max(1, toolchain.sourceFiles.count)
        let completeness = (Double(inspectedCount) / Double(totalDiscovered)) * 100.0
        let finalState: ReviewExecutionLifecycleState = inspectedCount < toolchain.sourceFiles.count ? .partiallyCompleted : .completed
        states.append(finalState)

        var sevDist: [String: Int] = [:]
        for f in validated.verified {
            sevDist[f.severity.rawValue, default: 0] += 1
        }
        let totalCandidates = validated.verified.count + validated.rejected.count
        let verificationRate = totalCandidates == 0 ? 100.0 : (Double(validated.verified.count) / Double(totalCandidates)) * 100.0

        let dash = CodeReviewDashboardSectionReport(
            projectID: context.projectID,
            repositoryID: context.repositoryID,
            reviewedBranch: preflight.resolvedBranch ?? context.branch,
            reviewedCommitSHA: preflight.resolvedCommitSHA ?? context.commitSHA,
            reviewStartedAt: startedAt,
            reviewCompletedAt: Date(),
            filesDiscovered: toolchain.sourceFiles.count,
            filesInspected: inspectedCount,
            filesExcluded: max(0, toolchain.sourceFiles.count - inspectedCount),
            filesRemaining: max(0, toolchain.sourceFiles.count - inspectedCount),
            coverageByComponent: ["source_files": completeness],
            verifiedDefectsBySeverity: sevDist,
            unverifiedAndRejectedCount: validated.rejected.count,
            testAndStaticAnalysisSummary: "Languages: \(toolchain.detectedLanguages.joined(separator: ", ")) · \(validated.verified.count) verified finding(s)",
            workerParticipation: [worker.id],
            modelParticipation: [context.modelID],
            executionDurationSeconds: max(0.01, Date().timeIntervalSince(startedAt)),
            tokenUsage: inspectedCount * 240,
            inferenceCostUSD: 0.0,
            preflightFailures: [],
            evidenceVerificationRate: verificationRate,
            reviewCompletenessPercent: completeness,
            resolvedSincePreviousReview: previousResolvedCount,
            scoreLabel: finalState == .completed ? String(format: "%.1f%%", max(40.0, 100.0 - Double(validated.verified.count * 10))) : "Partially assessed",
            isCurrentCommitReview: true
        )

        return EvidenceBackedCodeReviewReport(
            context: context,
            state: finalState,
            stateHistory: states,
            preflight: preflight,
            toolchain: toolchain,
            verifiedFindings: validated.verified,
            rejectedFindings: validated.rejected,
            toolExecutionRecords: allToolRecords,
            dashboardSection: dash
        )
    }

    private static func scanExcerptsDeterministically(
        excerpts: [RetrievedSourceExcerpt],
        context: ProjectExecutionContext,
        commitSHA: String
    ) -> [CodeReviewFindingRecord] {
        var out: [CodeReviewFindingRecord] = []
        let patterns: [(needle: String, title: String, sev: AuditSeverity, fix: String)] = [
            ("try!", "Force-try (try!) runtime trap risk", .high, "Replace try! with do/catch or optional try? handling."),
            ("fatalError(", "Unconditional fatalError() crash path", .high, "Return a typed error instead of calling fatalError()."),
            ("eval(", "Unsafe dynamic eval() execution", .critical, "Remove eval() and use explicit safe parsing.")
        ]

        for ex in excerpts {
            let ext = URL(fileURLWithPath: ex.relativePath).pathExtension.lowercased()
            let lowerRel = ex.relativePath.lowercased()
            if lowerRel.contains("tests/") || lowerRel.contains("projectisolationandauditprovenanceengine") || lowerRel.contains("repositorycontextandreviewintegrityengine") {
                continue
            }
            let lines = ex.contentWithLineNumbers.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            for rawLine in lines {
                guard let colonIdx = rawLine.firstIndex(of: ":"),
                      let lineNum = Int(rawLine[..<colonIdx]) else { continue }
                let code = String(rawLine[rawLine.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                if code.hasPrefix("//") || code.hasPrefix("#") || code.hasPrefix("/*") || code.hasPrefix("*") {
                    continue
                }
                for pat in patterns where code.contains(pat.needle) {
                    if (pat.needle == "try!" || pat.needle == "fatalError(") && ext != "swift" {
                        continue
                    }
                    out.append(CodeReviewFindingRecord(
                        projectID: context.projectID,
                        severity: pat.sev,
                        relativeFilePath: ex.relativePath,
                        lineStart: lineNum,
                        lineEnd: lineNum,
                        functionOrComponent: pat.needle.replacingOccurrences(of: "(", with: ""),
                        defectDescription: "\(pat.title) in \(ex.relativePath):\(lineNum)",
                        supportingSourceEvidence: code,
                        failureMechanism: "Unsafe execution or runtime trap on unexpected input",
                        potentialImpact: "Process crash or security vulnerability",
                        recommendedRemediation: pat.fix,
                        confidenceLevel: 0.96,
                        verificationStatus: .independentlyVerified,
                        reviewedCommitSHA: commitSHA
                    ))
                }
            }
        }
        return out
    }
}

// MARK: - Section 10: Model & Worker Integrity Learning Ledger

public struct ModelIntegrityMetrics: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(modelID)@\(workerID)" }
    public let modelID: String
    public let workerID: String
    public var successfulToolExecutions: Int = 0
    public var evidenceBackedFindings: Int = 0
    public var invalidFindings: Int = 0
    public var hallucinatedRepoDescriptions: Int = 0
    public var contextFailures: Int = 0
    public var infrastructureFailures: Int = 0
    public var completedTasks: Int = 0
    public var totalTasks: Int = 0
    public var retryCount: Int = 0
    public var totalLatencySeconds: Double = 0
    public var totalTokens: Int = 0
    public var acceptedByIndependentReviewer: Int = 0

    public var routingScore: Double {
        let completionRate = totalTasks == 0 ? 0.5 : Double(completedTasks) / Double(totalTasks)
        let evidenceBonus = Double(evidenceBackedFindings) * 0.08 + Double(successfulToolExecutions) * 0.02
        let penalty = Double(invalidFindings) * 0.15 + Double(hallucinatedRepoDescriptions) * 0.35 + Double(contextFailures) * 0.20
        return max(0.0, min(1.0, completionRate + evidenceBonus - penalty))
    }
}

public actor ModelAndWorkerIntegrityLearningLedger {
    private var records: [String: ModelIntegrityMetrics] = [:]

    public init() {}

    public func recordOutcome(
        modelID: String,
        workerID: String,
        successfulTools: Int,
        verifiedFindings: Int,
        rejectedFindings: Int,
        hallucinatedRepo: Bool,
        contextFailed: Bool,
        infraFailed: Bool,
        completed: Bool,
        retries: Int,
        latencySeconds: Double,
        tokens: Int,
        reviewerAccepted: Bool
    ) {
        let key = "\(modelID)@\(workerID)"
        var m = records[key] ?? ModelIntegrityMetrics(modelID: modelID, workerID: workerID)
        m.successfulToolExecutions += successfulTools
        m.evidenceBackedFindings += verifiedFindings
        m.invalidFindings += rejectedFindings
        if hallucinatedRepo { m.hallucinatedRepoDescriptions += 1 }
        if contextFailed { m.contextFailures += 1 }
        if infraFailed { m.infrastructureFailures += 1 }
        m.totalTasks += 1
        if completed { m.completedTasks += 1 }
        m.retryCount += retries
        m.totalLatencySeconds += latencySeconds
        m.totalTokens += tokens
        if reviewerAccepted { m.acceptedByIndependentReviewer += 1 }
        records[key] = m
    }

    public func metrics(modelID: String, workerID: String) -> ModelIntegrityMetrics? {
        records["\(modelID)@\(workerID)"]
    }

    public func bestModel(among candidates: [(modelID: String, workerID: String)]) -> (modelID: String, workerID: String)? {
        candidates.max { a, b in
            let ma = records["\(a.modelID)@\(a.workerID)"]?.routingScore ?? 0.5
            let mb = records["\(b.modelID)@\(b.workerID)"]?.routingScore ?? 0.5
            return ma < mb
        }
    }
}
