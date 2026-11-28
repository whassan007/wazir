import CryptoKit
import Foundation

// MARK: - Section 6: Exact ISO-8601 Millisecond Timestamps & Provenance

public enum ExactTimestampFormatter {
    public static func utcISO8601(_ date: Date = Date()) -> String {
        let fmt = ISO8601DateFormatter()
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fmt.string(from: date)
    }

    public static func localDisplay(_ date: Date, timeZone: TimeZone = .current) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = timeZone
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS zzz"
        let abbr = fmt.string(from: date)
        let secs = timeZone.secondsFromGMT(for: date)
        let sign = secs >= 0 ? "+" : "-"
        let absSecs = abs(secs)
        let h = absSecs / 3600
        let m = (absSecs % 3600) / 60
        return String(format: "%@ (%@%02d:%02d)", abbr, sign, h, m)
    }

    public static func parseUTC(_ iso: String) -> Date? {
        let fmt = ISO8601DateFormatter()
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fmt.date(from: iso) { return d }
        fmt.formatOptions = [.withInternetDateTime]
        return fmt.date(from: iso)
    }

    /// Runtime metadata header kept strictly separate from `promptContent`
    /// so timestamp changes alone never alter `promptHash`.
    public static func formatMetadataHeader(
        sessionID: String,
        loopIndex: Int,
        revisionNumber: Int,
        attemptNumber: Int,
        timestampUTC: String
    ) -> String {
        "[session=\(sessionID) | loop=\(loopIndex) | revision=R\(revisionNumber) | attempt=#\(attemptNumber) | utc=\(timestampUTC)]"
    }
}

public struct PromptLifecycleTimestamps: Codable, Sendable, Equatable {
    public var promptCreatedAtUTC: String
    public var promptRevisedAtUTC: String?
    public var approvedAtUTC: String?
    public var executionStartedAtUTC: String?
    public var executionCompletedAtUTC: String?
    public var criticEvaluatedAtUTC: String?
    public var synthesisCompletedAtUTC: String?
    public var loopCompletedAtUTC: String?
    public var failureOrRetryAtUTC: String?
    public var commitCreatedAtUTC: String?
    public var monotonicStartNanos: UInt64?
    public var elapsedDurationSeconds: Double?

    public init(
        promptCreatedAtUTC: String = ExactTimestampFormatter.utcISO8601(),
        promptRevisedAtUTC: String? = nil,
        approvedAtUTC: String? = nil,
        executionStartedAtUTC: String? = nil,
        executionCompletedAtUTC: String? = nil,
        criticEvaluatedAtUTC: String? = nil,
        synthesisCompletedAtUTC: String? = nil,
        loopCompletedAtUTC: String? = nil,
        failureOrRetryAtUTC: String? = nil,
        commitCreatedAtUTC: String? = nil,
        monotonicStartNanos: UInt64? = nil,
        elapsedDurationSeconds: Double? = nil
    ) {
        self.promptCreatedAtUTC = promptCreatedAtUTC
        self.promptRevisedAtUTC = promptRevisedAtUTC
        self.approvedAtUTC = approvedAtUTC
        self.executionStartedAtUTC = executionStartedAtUTC
        self.executionCompletedAtUTC = executionCompletedAtUTC
        self.criticEvaluatedAtUTC = criticEvaluatedAtUTC
        self.synthesisCompletedAtUTC = synthesisCompletedAtUTC
        self.loopCompletedAtUTC = loopCompletedAtUTC
        self.failureOrRetryAtUTC = failureOrRetryAtUTC
        self.commitCreatedAtUTC = commitCreatedAtUTC
        self.monotonicStartNanos = monotonicStartNanos
        self.elapsedDurationSeconds = elapsedDurationSeconds
    }
}

// MARK: - Sections 3, 4, 5, 13: Prompt States, Immutable Versioning & Generic Workflows

public enum ObservatoryPresentationMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case hidden = "Hidden"
    case compact = "Compact"
    case expanded = "Expanded"
    case fullScreen = "Full Screen"

    public var id: String { rawValue }
}

public enum PromptRevisionVisualState: String, Codable, Sendable, CaseIterable, Identifiable {
    case draft = "Draft"
    case awaitingApproval = "Awaiting Approval"
    case approved = "Approved"
    case queued = "Queued"
    case executing = "Executing"
    case completed = "Completed"
    case failed = "Failed"
    case duplicate = "Duplicate"
    case rejected = "Rejected"
    case superseded = "Superseded"
    case cancelled = "Cancelled"
    case stagnated = "Stagnated"
    case regressed = "Regressed"

    public var id: String { rawValue }
}

public enum PromptEvolutionWorkflowType: String, Codable, Sendable, CaseIterable, Identifiable {
    case architectureImprovement = "Architecture Improvement"
    case dataArchitectureImprovement = "Data Architecture Improvement"
    case softwareQuality = "Software Quality"
    case security = "Security"
    case privacy = "Privacy"
    case performance = "Performance"
    case scalability = "Scalability"
    case codeImplementation = "Code Implementation"
    case documentation = "Documentation"
    case research = "Research"
    case customGoal = "Custom Goal"

    public var id: String { rawValue }
}

public enum PromptApprovalPolicy: String, Codable, Sendable, CaseIterable {
    case manual = "manual"
    case automaticExplicit = "automatic_explicit"
}

public enum PromptHashing {
    public static func sha256(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Normalizes insignificant formatting (trailing whitespace, repeated blank lines outside fenced code blocks)
    /// while preserving code blocks, indentation, and execution instructions. Never mutates the original content.
    public static func normalizeFormattingPreservingCode(_ text: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out: [String] = []
        var inCodeFence = false
        var lastWasBlank = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCodeFence.toggle()
                out.append(trimmed)
                lastWasBlank = false
                continue
            }
            if inCodeFence {
                // Preserve code and meaningful indentation inside code blocks verbatim
                out.append(line)
                lastWasBlank = false
                continue
            }
            if trimmed.isEmpty {
                // Skip insignificant blank lines outside fenced code blocks
                lastWasBlank = true
            } else {
                // Trim trailing spaces on prose lines while keeping leading indentation
                var copy = line
                while let last = copy.last, last == " " || last == "\t" {
                    copy.removeLast()
                }
                out.append(copy)
                lastWasBlank = false
            }
        }
        while out.last?.isEmpty == true {
            out.removeLast()
        }
        return out.joined(separator: "\n")
    }

    public static func normalizedSHA256(_ text: String) -> String {
        sha256(normalizeFormattingPreservingCode(text))
    }
}

public struct ImmutablePromptRevision: Codable, Sendable, Equatable, Identifiable {
    public static let currentSchemaVersion = "prompt-revision.v1"

    public var id: String { revisionID }
    public var projectID: String
    public var sessionID: String
    public var goalID: String
    public var loopIndex: Int
    public var revisionID: String
    public var revisionNumber: Int
    public var parentRevisionID: String?
    public var promptContent: String
    public var promptHash: String
    public var normalizedPromptHash: String
    public var createdAt: String
    public var createdByModel: String
    public var providerID: String
    public var workerID: String
    public var changeSummary: String
    public var evaluationID: String?
    public var correlationID: String
    public var schemaVersion: String

    // Visual card & provenance metadata
    public var title: String
    public var visualState: PromptRevisionVisualState
    public var timestamps: PromptLifecycleTimestamps
    public var latestAttemptNumber: Int
    public var requirementsAdded: Int
    public var requirementsRemoved: Int
    public var requirementsModified: Int
    public var trackAPromptQualityScore: Double?
    public var trackBAuditScore: Double?
    public var verifiedIssuesResolved: Int
    public var verifiedIssuesIntroduced: Int
    public var proposedByModel: String
    public var modifiedByModel: String?
    public var criticizedByModel: String?
    public var approvedByActor: String?

    enum CodingKeys: String, CodingKey {
        case projectID = "project_id"
        case sessionID = "session_id"
        case goalID = "goal_id"
        case loopIndex = "loop_index"
        case revisionID = "revision_id"
        case revisionNumber = "revision_number"
        case parentRevisionID = "parent_revision_id"
        case promptContent = "prompt_content"
        case promptHash = "prompt_hash"
        case normalizedPromptHash = "normalized_prompt_hash"
        case createdAt = "created_at"
        case createdByModel = "created_by_model"
        case providerID = "provider_id"
        case workerID = "worker_id"
        case changeSummary = "change_summary"
        case evaluationID = "evaluation_id"
        case correlationID = "correlation_id"
        case schemaVersion = "schema_version"
        case title
        case visualState = "visual_state"
        case timestamps
        case latestAttemptNumber = "latest_attempt_number"
        case requirementsAdded = "requirements_added"
        case requirementsRemoved = "requirements_removed"
        case requirementsModified = "requirements_modified"
        case trackAPromptQualityScore = "track_a_prompt_quality_score"
        case trackBAuditScore = "track_b_audit_score"
        case verifiedIssuesResolved = "verified_issues_resolved"
        case verifiedIssuesIntroduced = "verified_issues_introduced"
        case proposedByModel = "proposed_by_model"
        case modifiedByModel = "modified_by_model"
        case criticizedByModel = "criticized_by_model"
        case approvedByActor = "approved_by_actor"
    }

    public init(
        projectID: String,
        sessionID: String,
        goalID: String,
        loopIndex: Int,
        revisionID: String = UUID().uuidString,
        revisionNumber: Int,
        parentRevisionID: String? = nil,
        promptContent: String,
        createdAt: String = ExactTimestampFormatter.utcISO8601(),
        createdByModel: String,
        providerID: String,
        workerID: String,
        changeSummary: String,
        evaluationID: String? = nil,
        correlationID: String = UUID().uuidString,
        schemaVersion: String = ImmutablePromptRevision.currentSchemaVersion,
        title: String? = nil,
        visualState: PromptRevisionVisualState = .draft,
        timestamps: PromptLifecycleTimestamps? = nil,
        latestAttemptNumber: Int = 0,
        requirementsAdded: Int = 0,
        requirementsRemoved: Int = 0,
        requirementsModified: Int = 0,
        trackAPromptQualityScore: Double? = nil,
        trackBAuditScore: Double? = nil,
        verifiedIssuesResolved: Int = 0,
        verifiedIssuesIntroduced: Int = 0,
        proposedByModel: String? = nil,
        modifiedByModel: String? = nil,
        criticizedByModel: String? = nil,
        approvedByActor: String? = nil
    ) {
        self.projectID = projectID
        self.sessionID = sessionID
        self.goalID = goalID
        self.loopIndex = loopIndex
        self.revisionID = revisionID
        self.revisionNumber = revisionNumber
        self.parentRevisionID = parentRevisionID
        self.promptContent = promptContent
        self.promptHash = PromptHashing.sha256(promptContent)
        self.normalizedPromptHash = PromptHashing.normalizedSHA256(promptContent)
        self.createdAt = createdAt
        self.createdByModel = createdByModel
        self.providerID = providerID
        self.workerID = workerID
        self.changeSummary = changeSummary
        self.evaluationID = evaluationID
        self.correlationID = correlationID
        self.schemaVersion = schemaVersion
        let firstLine = promptContent
            .components(separatedBy: .newlines)
            .first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? "Prompt Revision R\(revisionNumber)"
        self.title = title ?? String(firstLine.prefix(72))
        self.visualState = visualState
        self.timestamps = timestamps ?? PromptLifecycleTimestamps(promptCreatedAtUTC: createdAt)
        self.latestAttemptNumber = latestAttemptNumber
        self.requirementsAdded = requirementsAdded
        self.requirementsRemoved = requirementsRemoved
        self.requirementsModified = requirementsModified
        self.trackAPromptQualityScore = trackAPromptQualityScore
        self.trackBAuditScore = trackBAuditScore
        self.verifiedIssuesResolved = verifiedIssuesResolved
        self.verifiedIssuesIntroduced = verifiedIssuesIntroduced
        self.proposedByModel = proposedByModel ?? createdByModel
        self.modifiedByModel = modifiedByModel
        self.criticizedByModel = criticizedByModel
        self.approvedByActor = approvedByActor
    }
}

public struct PromptLoopRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(sessionID)-loop-\(loopIndex)" }
    public var sessionID: String
    public var projectID: String
    public var loopIndex: Int
    public var inputRevisionID: String
    public var outputRevisionID: String?
    public var producedNewUniqueRevision: Bool
    public var wasExactDuplicate: Bool
    public var wasFormattingOnlyChange: Bool
    public var timestamps: PromptLifecycleTimestamps
    public var planningSeconds: Double
    public var executingSeconds: Double
    public var evaluatingSeconds: Double
    public var tokensUsed: Int
    public var costUSD: Double?
    public var changeMagnitude: Double
    public var notes: String
}

public enum PromptAttemptStatus: String, Codable, Sendable {
    case queued = "Queued"
    case running = "Running"
    case succeeded = "Succeeded"
    case failed = "Failed"
    case cancelled = "Cancelled"
    case interrupted = "Interrupted"
}

public struct PromptExecutionAttemptRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String { attemptID }
    public var attemptID: String
    public var sessionID: String
    public var projectID: String
    public var revisionID: String
    public var revisionNumber: Int
    public var loopIndex: Int
    public var attemptNumber: Int
    public var modelID: String
    public var providerID: String
    public var workerID: String
    public var isFallbackAttempt: Bool
    public var fallbackReason: String?
    public var status: PromptAttemptStatus
    public var timestamps: PromptLifecycleTimestamps
    public var tokensUsed: Int
    public var costUSD: Double?
    public var errorMessage: String?
    public var sequenceNumber: Int
}

public enum PromptApprovalDecisionKind: String, Codable, Sendable {
    case approved = "Approved"
    case approvedAndExecuted = "Approved & Executed"
    case rejected = "Rejected"
    case invalidatedByEdit = "Invalidated By Prompt Edit"
}

public struct PromptApprovalRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String { approvalID }
    public var approvalID: String
    public var sessionID: String
    public var projectID: String
    public var revisionID: String
    public var promptHash: String
    public var stateVersion: Int
    public var idempotencyKey: String
    public var decision: PromptApprovalDecisionKind
    public var actor: String
    public var timestampUTC: String
    public var reason: String?
}

public struct PromptEvolutionCounters: Codable, Sendable, Equatable {
    public var improvementLoopsCompleted: Int
    public var uniquePromptRevisions: Int
    public var totalExecutionAttempts: Int
    public var successfulExecutions: Int
    public var failedExecutions: Int
    public var duplicateProposals: Int
    public var modelFallbackAttempts: Int
    public var humanApprovals: Int
    public var remainingLoopBudget: Int
}

// MARK: - Section 7: Three-Mode Visual Prompt Comparison Engine

public enum PromptComparisonTarget: Hashable, Sendable {
    case previousRevision
    case originalPrompt
    case mostRecentApproved
    case mostRecentSuccessful
    case manualRevision(String)
}

public enum PromptDiffLineKind: String, Codable, Sendable {
    case unchanged
    case added
    case deleted
    case modified
}

public struct PromptTextDiffLine: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(kind.rawValue)-\(leftLineNumber ?? -1)-\(rightLineNumber ?? -1)-\(leftText.prefix(12))-\(rightText.prefix(12))" }
    public var kind: PromptDiffLineKind
    public var leftLineNumber: Int?
    public var rightLineNumber: Int?
    public var leftText: String
    public var rightText: String
}

public struct PromptTextDiffResult: Codable, Sendable, Equatable {
    public var lines: [PromptTextDiffLine]
    public var addedCount: Int
    public var deletedCount: Int
    public var modifiedCount: Int
}

public enum PromptStructuralSectionKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case goals = "Goals"
    case requirements = "Requirements"
    case constraints = "Constraints"
    case subtasks = "Subtasks"
    case acceptanceCriteria = "Acceptance Criteria"
    case testRequirements = "Test Requirements"
    case architectureDecisions = "Architecture Decisions"
    case securityAndPrivacyRequirements = "Security & Privacy Requirements"
    case executionBudgets = "Execution Budgets"
    case deliverables = "Deliverables"

    public var id: String { rawValue }
}

public struct PromptStructuralSectionDelta: Codable, Sendable, Equatable, Identifiable {
    public var id: String { section.rawValue }
    public var section: PromptStructuralSectionKind
    public var addedItems: [String]
    public var removedItems: [String]
    public var modifiedItems: [String]
    public var hasChanges: Bool { !addedItems.isEmpty || !removedItems.isEmpty || !modifiedItems.isEmpty }
}

public struct PromptStructuralDiffResult: Codable, Sendable, Equatable {
    public var sectionDeltas: [PromptStructuralSectionDelta]
    public var requirementsAdded: Int
    public var requirementsRemoved: Int
    public var requirementsModified: Int
}

public enum PromptSemanticChangeClass: String, Codable, Sendable, CaseIterable {
    case exactDuplicate = "Exact Duplicate"
    case formattingOnlyChange = "Formatting-Only Change"
    case semanticEquivalent = "Semantic Equivalent"
    case incrementalImprovement = "Incremental Improvement"
    case significantImprovement = "Significant Improvement"
    case scopeExpansion = "Scope Expansion"
    case requirementRemoval = "Requirement Removal"
    case potentialRegression = "Potential Regression"
}

public struct PromptSemanticDiffResult: Codable, Sendable, Equatable {
    public var classification: PromptSemanticChangeClass
    public var evaluationMethod: String
    public var evaluatorModel: String
    public var confidence: Double
    public var summary: String
    public var changeMagnitude: Double
    public var lengthDeltaCharacters: Int
}

public struct PromptComparisonBundle: Codable, Sendable, Equatable {
    public var baseRevisionNumber: Int
    public var targetRevisionNumber: Int
    public var textDiff: PromptTextDiffResult
    public var structuralDiff: PromptStructuralDiffResult
    public var semanticDiff: PromptSemanticDiffResult
}

public enum PromptComparisonEngine {
    public static func compare(base: ImmutablePromptRevision, target: ImmutablePromptRevision) -> PromptComparisonBundle {
        let textDiff = computeTextDiff(oldText: base.promptContent, newText: target.promptContent)
        let structuralDiff = computeStructuralDiff(oldText: base.promptContent, newText: target.promptContent)
        let semanticDiff = computeSemanticDiff(base: base, target: target, textDiff: textDiff, structuralDiff: structuralDiff)
        return PromptComparisonBundle(
            baseRevisionNumber: base.revisionNumber,
            targetRevisionNumber: target.revisionNumber,
            textDiff: textDiff,
            structuralDiff: structuralDiff,
            semanticDiff: semanticDiff
        )
    }

    public static func computeTextDiff(oldText: String, newText: String) -> PromptTextDiffResult {
        let oldLines = oldText.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let newLines = newText.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")

        let diff = newLines.difference(from: oldLines)
        var removedIndices = Set<Int>()
        var insertedMap: [Int: String] = [:]

        for change in diff {
            switch change {
            case .remove(let offset, _, _):
                removedIndices.insert(offset)
            case .insert(let offset, let element, _):
                insertedMap[offset] = element
            }
        }

        var lines: [PromptTextDiffLine] = []
        var oi = 0
        var ni = 0
        var added = 0
        var deleted = 0
        var modified = 0

        while oi < oldLines.count || ni < newLines.count {
            let isRemoved = oi < oldLines.count && removedIndices.contains(oi)
            let isInserted = ni < newLines.count && insertedMap[ni] != nil

            if isRemoved && isInserted {
                lines.append(PromptTextDiffLine(
                    kind: .modified,
                    leftLineNumber: oi + 1,
                    rightLineNumber: ni + 1,
                    leftText: oldLines[oi],
                    rightText: newLines[ni]
                ))
                modified += 1
                oi += 1
                ni += 1
            } else if isRemoved {
                lines.append(PromptTextDiffLine(
                    kind: .deleted,
                    leftLineNumber: oi + 1,
                    rightLineNumber: nil,
                    leftText: oldLines[oi],
                    rightText: ""
                ))
                deleted += 1
                oi += 1
            } else if isInserted {
                lines.append(PromptTextDiffLine(
                    kind: .added,
                    leftLineNumber: nil,
                    rightLineNumber: ni + 1,
                    leftText: "",
                    rightText: newLines[ni]
                ))
                added += 1
                ni += 1
            } else if oi < oldLines.count && ni < newLines.count {
                lines.append(PromptTextDiffLine(
                    kind: .unchanged,
                    leftLineNumber: oi + 1,
                    rightLineNumber: ni + 1,
                    leftText: oldLines[oi],
                    rightText: newLines[ni]
                ))
                oi += 1
                ni += 1
            } else if oi < oldLines.count {
                lines.append(PromptTextDiffLine(kind: .deleted, leftLineNumber: oi + 1, rightLineNumber: nil, leftText: oldLines[oi], rightText: ""))
                deleted += 1
                oi += 1
            } else if ni < newLines.count {
                lines.append(PromptTextDiffLine(kind: .added, leftLineNumber: nil, rightLineNumber: ni + 1, leftText: "", rightText: newLines[ni]))
                added += 1
                ni += 1
            }
        }
        return PromptTextDiffResult(lines: lines, addedCount: added, deletedCount: deleted, modifiedCount: modified)
    }

    public static func computeStructuralDiff(oldText: String, newText: String) -> PromptStructuralDiffResult {
        let oldSections = extractSections(from: oldText)
        let newSections = extractSections(from: newText)

        var deltas: [PromptStructuralSectionDelta] = []
        var reqAdded = 0
        var reqRemoved = 0
        var reqModified = 0

        for kind in PromptStructuralSectionKind.allCases {
            let oldItems = oldSections[kind] ?? []
            let newItems = newSections[kind] ?? []
            let oldSet = Set(oldItems)
            let newSet = Set(newItems)
            let added = newItems.filter { !oldSet.contains($0) }
            let removed = oldItems.filter { !newSet.contains($0) }
            var modified: [String] = []
            if !added.isEmpty && !removed.isEmpty {
                let pairCount = min(added.count, removed.count)
                for idx in 0..<pairCount {
                    modified.append("\(removed[idx]) → \(added[idx])")
                }
            }
            let delta = PromptStructuralSectionDelta(
                section: kind,
                addedItems: added,
                removedItems: removed,
                modifiedItems: modified
            )
            deltas.append(delta)
            if kind == .requirements || kind == .acceptanceCriteria || kind == .subtasks {
                reqAdded += max(0, added.count - modified.count)
                reqRemoved += max(0, removed.count - modified.count)
                reqModified += modified.count
            }
        }

        return PromptStructuralDiffResult(
            sectionDeltas: deltas,
            requirementsAdded: reqAdded,
            requirementsRemoved: reqRemoved,
            requirementsModified: reqModified
        )
    }

    private static func extractSections(from text: String) -> [PromptStructuralSectionKind: [String]] {
        var map: [PromptStructuralSectionKind: [String]] = [:]
        var current: PromptStructuralSectionKind = .requirements
        for raw in text.components(separatedBy: .newlines) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            let lower = trimmed.lowercased()
            if lower.hasPrefix("#") || lower.hasSuffix(":") {
                if lower.contains("goal") || lower.contains("mission") { current = .goals; continue }
                if lower.contains("constraint") { current = .constraints; continue }
                if lower.contains("subtask") || lower.contains("step") { current = .subtasks; continue }
                if lower.contains("acceptance") { current = .acceptanceCriteria; continue }
                if lower.contains("test") { current = .testRequirements; continue }
                if lower.contains("architect") { current = .architectureDecisions; continue }
                if lower.contains("security") || lower.contains("privacy") { current = .securityAndPrivacyRequirements; continue }
                if lower.contains("budget") { current = .executionBudgets; continue }
                if lower.contains("deliverable") { current = .deliverables; continue }
                if lower.contains("requirement") { current = .requirements; continue }
            }
            let item = trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") ? String(trimmed.dropFirst(2)) : trimmed
            map[current, default: []].append(item)
        }
        return map
    }

    public static func computeSemanticDiff(
        base: ImmutablePromptRevision,
        target: ImmutablePromptRevision,
        textDiff: PromptTextDiffResult,
        structuralDiff: PromptStructuralDiffResult
    ) -> PromptSemanticDiffResult {
        let lenDelta = target.promptContent.count - base.promptContent.count
        if base.promptHash == target.promptHash {
            return PromptSemanticDiffResult(
                classification: .exactDuplicate,
                evaluationMethod: "deterministic_sha256",
                evaluatorModel: "deterministic-hasher",
                confidence: 1.0,
                summary: "Exact byte-for-byte duplicate prompt.",
                changeMagnitude: 0.0,
                lengthDeltaCharacters: 0
            )
        }
        if base.normalizedPromptHash == target.normalizedPromptHash {
            return PromptSemanticDiffResult(
                classification: .formattingOnlyChange,
                evaluationMethod: "deterministic_normalized_sha256",
                evaluatorModel: "deterministic-normalizer",
                confidence: 0.99,
                summary: "Only whitespace or blank-line formatting changed; executable semantics identical.",
                changeMagnitude: 0.02,
                lengthDeltaCharacters: lenDelta
            )
        }

        let oldTokens = Set(base.promptContent.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let newTokens = Set(target.promptContent.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let unionCount = max(1, oldTokens.union(newTokens).count)
        let jaccard = Double(oldTokens.intersection(newTokens).count) / Double(unionCount)
        let magnitude = max(0.0, min(1.0, 1.0 - jaccard))

        // Explicit guard: do not treat increased length alone as improvement
        if jaccard > 0.94 && structuralDiff.requirementsAdded == 0 && structuralDiff.requirementsRemoved == 0 {
            return PromptSemanticDiffResult(
                classification: .semanticEquivalent,
                evaluationMethod: "deterministic_token_jaccard",
                evaluatorModel: "deterministic-semantic-analyzer",
                confidence: 0.90,
                summary: "Rephrases existing instructions without material requirement changes.",
                changeMagnitude: magnitude,
                lengthDeltaCharacters: lenDelta
            )
        }

        if let baseB = base.trackBAuditScore, let targetB = target.trackBAuditScore, targetB < baseB - 2.0 {
            return PromptSemanticDiffResult(
                classification: .potentialRegression,
                evaluationMethod: "deterministic_outcome_regression",
                evaluatorModel: "deterministic-outcome-comparator",
                confidence: 0.92,
                summary: "Verified outcome score declined compared to parent revision.",
                changeMagnitude: magnitude,
                lengthDeltaCharacters: lenDelta
            )
        }

        if structuralDiff.requirementsRemoved > structuralDiff.requirementsAdded {
            return PromptSemanticDiffResult(
                classification: .requirementRemoval,
                evaluationMethod: "deterministic_structural_delta",
                evaluatorModel: "deterministic-structural-diff",
                confidence: 0.91,
                summary: "Removed \(structuralDiff.requirementsRemoved) requirement(s) compared to parent.",
                changeMagnitude: magnitude,
                lengthDeltaCharacters: lenDelta
            )
        }

        if structuralDiff.requirementsAdded >= 3 {
            return PromptSemanticDiffResult(
                classification: .scopeExpansion,
                evaluationMethod: "deterministic_structural_delta",
                evaluatorModel: "deterministic-structural-diff",
                confidence: 0.88,
                summary: "Expanded scope with \(structuralDiff.requirementsAdded) new requirement(s).",
                changeMagnitude: magnitude,
                lengthDeltaCharacters: lenDelta
            )
        }

        if structuralDiff.requirementsAdded > 0 || structuralDiff.requirementsModified > 0 {
            let isSignificant = (structuralDiff.requirementsAdded + structuralDiff.requirementsModified) >= 2 || magnitude >= 0.25
            return PromptSemanticDiffResult(
                classification: isSignificant ? .significantImprovement : .incrementalImprovement,
                evaluationMethod: "deterministic_structural_and_lexical",
                evaluatorModel: "deterministic-structural-diff",
                confidence: 0.87,
                summary: "Modified \(structuralDiff.requirementsModified) and added \(structuralDiff.requirementsAdded) structured item(s).",
                changeMagnitude: magnitude,
                lengthDeltaCharacters: lenDelta
            )
        }

        return PromptSemanticDiffResult(
            classification: magnitude >= 0.20 ? .incrementalImprovement : .semanticEquivalent,
            evaluationMethod: "deterministic_lexical_delta",
            evaluatorModel: "deterministic-lexical-analyzer",
            confidence: 0.82,
            summary: "Updated \(textDiff.addedCount + textDiff.modifiedCount) line(s).",
            changeMagnitude: magnitude,
            lengthDeltaCharacters: lenDelta
        )
    }
}

// MARK: - Sections 8 & 9: Two-Track Evaluation (Prompt Quality vs Verified Project Outcomes)

public struct PromptTrackAQualityEvaluation: Codable, Sendable, Equatable {
    public var evaluationID: String
    public var revisionID: String
    public var clarity: Double
    public var completeness: Double
    public var actionability: Double
    public var testability: Double
    public var internalConsistency: Double
    public var constraintPreservation: Double
    public var redundancyControl: Double
    public var scopeControl: Double
    public var evaluatedAtUTC: String

    public var overallScore: Double {
        ((clarity + completeness + actionability + testability + internalConsistency + constraintPreservation + redundancyControl + scopeControl) / 8.0) * 100.0
    }

    public static func evaluateDeterministically(revision: ImmutablePromptRevision) -> PromptTrackAQualityEvaluation {
        let lower = revision.promptContent.lowercased()
        let len = revision.promptContent.count
        let clarity = len > 40 ? 0.85 : 0.55
        let completeness = (lower.contains("goal") || lower.contains("mission") || len > 80) ? 0.86 : 0.62
        let actionability = (lower.contains("implement") || lower.contains("fix") || lower.contains("verify") || lower.contains("test")) ? 0.88 : 0.65
        let testability = (lower.contains("test") || lower.contains("acceptance") || lower.contains("verify")) ? 0.90 : 0.55
        let consistency = 0.86
        let constraintPres = (lower.contains("do not") || lower.contains("must") || lower.contains("constraint")) ? 0.88 : 0.72
        let redundancy = len > 12000 ? 0.65 : 0.88
        let scope = len > 16000 ? 0.68 : 0.86
        return PromptTrackAQualityEvaluation(
            evaluationID: UUID().uuidString,
            revisionID: revision.revisionID,
            clarity: clarity,
            completeness: completeness,
            actionability: actionability,
            testability: testability,
            internalConsistency: consistency,
            constraintPreservation: constraintPres,
            redundancyControl: redundancy,
            scopeControl: scope,
            evaluatedAtUTC: ExactTimestampFormatter.utcISO8601()
        )
    }
}

public enum TrackedIssueSeverity: String, Codable, Sendable, CaseIterable, Comparable {
    case low = "Low"
    case medium = "Medium"
    case high = "High"
    case critical = "Critical"

    private var rank: Int {
        switch self {
        case .low: return 0
        case .medium: return 1
        case .high: return 2
        case .critical: return 3
        }
    }

    public static func < (lhs: TrackedIssueSeverity, rhs: TrackedIssueSeverity) -> Bool {
        lhs.rank < rhs.rank
    }
}

public struct TrackedProjectIssue: Codable, Sendable, Equatable, Identifiable {
    public var id: String { issueID }
    public var issueID: String
    public var title: String
    public var severity: TrackedIssueSeverity
    public var firstSeenLoop: Int
    public var lastSeenLoop: Int
    public var hasModelClaimedFix: Bool
    public var independentlyVerifiedResolved: Bool
    public var verificationEvidence: String?
}

public struct ProjectTrackBOutcomeEvaluation: Codable, Sendable, Equatable {
    public var evaluationID: String
    public var revisionID: String
    public var loopIndex: Int
    public var rubricID: String
    public var rubricVersion: String
    public var verifiedQualityScore: Double?
    public var auditScore: Double?
    public var testsPassing: Int?
    public var testsFailing: Int?
    public var verifiedDefectsResolved: Int?
    public var newlyDiscoveredIssues: Int?
    public var remainingIssuesBySeverity: [String: Int]?
    public var architectureComplianceScore: Double?
    public var securityFindingsCount: Int?
    public var privacyFindingsCount: Int?
    public var regressionPassed: Bool?
    public var codeQualityScore: Double?
    public var performanceScore: Double?
    public var acceptanceCriteriaPassed: Bool?
    public var evidenceSummary: String
    public var evaluatedAtUTC: String

    public var hasComparableVerifiedEvidence: Bool {
        verifiedQualityScore != nil || auditScore != nil || testsPassing != nil || regressionPassed != nil
    }

    public var displayQualityLabel: String {
        if let q = verifiedQualityScore { return String(format: "%.1f/100", q) }
        return "Insufficient evidence"
    }

    public var displayAuditLabel: String {
        if let a = auditScore { return String(format: "%.1f/100", a) }
        return "Not measured"
    }
}

// MARK: - Section 12: Convergence & Stagnation Engine

public enum LoopStoppingReason: String, Codable, Sendable, CaseIterable {
    case goalAchieved = "Goal achieved"
    case qualityThresholdAchieved = "Quality threshold achieved"
    case loopBudgetExhausted = "Loop budget exhausted"
    case runtimeBudgetExhausted = "Runtime budget exhausted"
    case costBudgetExhausted = "Cost budget exhausted"
    case stagnationDetected = "Stagnation detected"
    case regressionDetected = "Regression detected"
    case humanInterventionRequired = "Human intervention required"
    case criticalFailure = "Critical failure"
    case insufficientEvaluationEvidence = "Insufficient evaluation evidence"
}

public struct StagnationPolicy: Codable, Sendable, Equatable {
    public var flagExactDuplicateImmediately: Bool
    public var warnAfterUnchangedLoops: Int
    public var pauseAfterNoVerifiedImprovementLoops: Int
    public var maxLoopBudget: Int
    public var maxRuntimeSeconds: Double
    public var maxCostUSD: Double
    public var targetQualityThreshold: Double

    public init(
        flagExactDuplicateImmediately: Bool = true,
        warnAfterUnchangedLoops: Int = 2,
        pauseAfterNoVerifiedImprovementLoops: Int = 3,
        maxLoopBudget: Int = 8,
        maxRuntimeSeconds: Double = 1800,
        maxCostUSD: Double = 10.0,
        targetQualityThreshold: Double = 92.0
    ) {
        self.flagExactDuplicateImmediately = flagExactDuplicateImmediately
        self.warnAfterUnchangedLoops = warnAfterUnchangedLoops
        self.pauseAfterNoVerifiedImprovementLoops = pauseAfterNoVerifiedImprovementLoops
        self.maxLoopBudget = maxLoopBudget
        self.maxRuntimeSeconds = maxRuntimeSeconds
        self.maxCostUSD = maxCostUSD
        self.targetQualityThreshold = targetQualityThreshold
    }
}

public struct ConvergenceAssessment: Codable, Sendable, Equatable {
    public var shouldPause: Bool
    public var shouldStop: Bool
    public var warningMessage: String?
    public var stoppingReason: LoopStoppingReason?
    public var consecutiveUnchangedLoops: Int
    public var consecutiveNoImprovementLoops: Int
    public var isExactDuplicateDetected: Bool
    public var isAlternatingPromptDetected: Bool
    public var isRegressionDetected: Bool
}

public enum PromptConvergenceAndStagnationEngine {
    public static func assess(
        revisions: [ImmutablePromptRevision],
        loops: [PromptLoopRecord],
        attempts: [PromptExecutionAttemptRecord],
        trackBHistory: [ProjectTrackBOutcomeEvaluation],
        policy: StagnationPolicy,
        totalSessionSeconds: Double,
        totalCostUSD: Double
    ) -> ConvergenceAssessment {
        if totalSessionSeconds >= policy.maxRuntimeSeconds {
            return ConvergenceAssessment(shouldPause: false, shouldStop: true, warningMessage: "Runtime budget exhausted.", stoppingReason: .runtimeBudgetExhausted, consecutiveUnchangedLoops: 0, consecutiveNoImprovementLoops: 0, isExactDuplicateDetected: false, isAlternatingPromptDetected: false, isRegressionDetected: false)
        }
        if totalCostUSD >= policy.maxCostUSD {
            return ConvergenceAssessment(shouldPause: false, shouldStop: true, warningMessage: "Cost budget exhausted.", stoppingReason: .costBudgetExhausted, consecutiveUnchangedLoops: 0, consecutiveNoImprovementLoops: 0, isExactDuplicateDetected: false, isAlternatingPromptDetected: false, isRegressionDetected: false)
        }
        if loops.count >= policy.maxLoopBudget {
            return ConvergenceAssessment(shouldPause: false, shouldStop: true, warningMessage: "Loop budget exhausted.", stoppingReason: .loopBudgetExhausted, consecutiveUnchangedLoops: 0, consecutiveNoImprovementLoops: 0, isExactDuplicateDetected: false, isAlternatingPromptDetected: false, isRegressionDetected: false)
        }

        // Check verified regression immediately
        if trackBHistory.count >= 2,
           let prev = trackBHistory[trackBHistory.count - 2].verifiedQualityScore,
           let curr = trackBHistory[trackBHistory.count - 1].verifiedQualityScore,
           curr < prev - 2.0 {
            return ConvergenceAssessment(
                shouldPause: true,
                shouldStop: false,
                warningMessage: String(format: "Verified quality regressed from %.1f to %.1f.", prev, curr),
                stoppingReason: .regressionDetected,
                consecutiveUnchangedLoops: 0,
                consecutiveNoImprovementLoops: 1,
                isExactDuplicateDetected: false,
                isAlternatingPromptDetected: false,
                isRegressionDetected: true
            )
        }

        // Check goal / quality threshold achieved with verified evidence
        if let latest = trackBHistory.last,
           let q = latest.verifiedQualityScore,
           q >= policy.targetQualityThreshold,
           latest.regressionPassed != false {
            return ConvergenceAssessment(
                shouldPause: false,
                shouldStop: true,
                warningMessage: String(format: "Verified quality threshold %.1f achieved.", q),
                stoppingReason: .qualityThresholdAchieved,
                consecutiveUnchangedLoops: 0,
                consecutiveNoImprovementLoops: 0,
                isExactDuplicateDetected: false,
                isAlternatingPromptDetected: false,
                isRegressionDetected: false
            )
        }

        // Count consecutive unchanged loops & exact duplicate
        var unchangedStreak = 0
        for loop in loops.reversed() {
            if !loop.producedNewUniqueRevision || loop.wasExactDuplicate || loop.wasFormattingOnlyChange {
                unchangedStreak += 1
            } else {
                break
            }
        }
        let latestExactDup = loops.last?.wasExactDuplicate ?? false

        // Detect A-B-A alternating prompt hashes
        var alternating = false
        if revisions.count >= 3 {
            let lastHash = revisions[revisions.count - 1].normalizedPromptHash
            let priorHash = revisions[revisions.count - 3].normalizedPromptHash
            if lastHash == priorHash && revisions[revisions.count - 2].normalizedPromptHash != lastHash {
                alternating = true
            }
        }

        // Count consecutive loops without verified improvement when comparable outcome evidence exists
        var noImprovementStreak = 0
        if trackBHistory.count >= 2 {
            for idx in stride(from: trackBHistory.count - 1, through: 1, by: -1) {
                let curr = trackBHistory[idx]
                let prev = trackBHistory[idx - 1]
                if curr.rubricID == prev.rubricID && curr.rubricVersion == prev.rubricVersion,
                   let cq = curr.verifiedQualityScore, let pq = prev.verifiedQualityScore,
                   cq <= pq {
                    noImprovementStreak += 1
                } else {
                    break
                }
            }
        }

        // Repeated model failures
        let recentFailedAttempts = attempts.suffix(3).filter { $0.status == .failed }.count
        if recentFailedAttempts >= 3 {
            return ConvergenceAssessment(
                shouldPause: true,
                shouldStop: false,
                warningMessage: "3 consecutive execution failures detected.",
                stoppingReason: .criticalFailure,
                consecutiveUnchangedLoops: unchangedStreak,
                consecutiveNoImprovementLoops: noImprovementStreak,
                isExactDuplicateDetected: latestExactDup,
                isAlternatingPromptDetected: alternating,
                isRegressionDetected: false
            )
        }

        if unchangedStreak >= policy.pauseAfterNoVerifiedImprovementLoops || noImprovementStreak >= policy.pauseAfterNoVerifiedImprovementLoops || alternating {
            let hasEvidence = trackBHistory.last?.hasComparableVerifiedEvidence ?? false
            return ConvergenceAssessment(
                shouldPause: true,
                shouldStop: false,
                warningMessage: alternating
                    ? "Alternating prompt loop detected (A → B → A)."
                    : "Stagnation detected across \(max(unchangedStreak, noImprovementStreak)) consecutive loop(s).",
                stoppingReason: hasEvidence || unchangedStreak >= policy.pauseAfterNoVerifiedImprovementLoops
                    ? .stagnationDetected
                    : .insufficientEvaluationEvidence,
                consecutiveUnchangedLoops: unchangedStreak,
                consecutiveNoImprovementLoops: noImprovementStreak,
                isExactDuplicateDetected: latestExactDup,
                isAlternatingPromptDetected: alternating,
                isRegressionDetected: false
            )
        }

        if (policy.flagExactDuplicateImmediately && latestExactDup) || unchangedStreak >= policy.warnAfterUnchangedLoops {
            return ConvergenceAssessment(
                shouldPause: false,
                shouldStop: false,
                warningMessage: latestExactDup
                    ? "Exact duplicate prompt proposed; no new unique revision created."
                    : "\(unchangedStreak) consecutive materially unchanged loops.",
                stoppingReason: nil,
                consecutiveUnchangedLoops: unchangedStreak,
                consecutiveNoImprovementLoops: noImprovementStreak,
                isExactDuplicateDetected: latestExactDup,
                isAlternatingPromptDetected: alternating,
                isRegressionDetected: false
            )
        }

        return ConvergenceAssessment(
            shouldPause: false,
            shouldStop: false,
            warningMessage: nil,
            stoppingReason: nil,
            consecutiveUnchangedLoops: unchangedStreak,
            consecutiveNoImprovementLoops: noImprovementStreak,
            isExactDuplicateDetected: latestExactDup,
            isAlternatingPromptDetected: alternating,
            isRegressionDetected: false
        )
    }
}

// MARK: - Sections 10, 11, 14, 15: Authoritative Synchronized State Machine & Persistence

public enum OrchestrationExecutionPhase: String, Codable, Sendable {
    case idle = "Idle"
    case awaitingApproval = "Awaiting Approval"
    case scheduled = "Scheduled"
    case running = "Running"
    case paused = "Paused"
    case stopped = "Stopped"
    case completed = "Completed"
}

public enum StateCommandError: Error, Sendable, Equatable, LocalizedError {
    case staleStateVersion(expected: Int, actual: Int)
    case staleRevisionSelection(expected: String, actual: String)
    case revisionNotFound(String)
    case sessionNotFound(String)
    case outOfOrderEvent(expectedMinSequence: Int, received: Int)
    case invalidStateTransition(String)
    case projectMismatch(expected: String, actual: String)

    public var errorDescription: String? {
        switch self {
        case .staleStateVersion(let e, let a): return "Stale state version (expected v\(e), actual v\(a))."
        case .staleRevisionSelection(let e, let a): return "Stale revision selection (expected \(e), active \(a))."
        case .revisionNotFound(let id): return "Revision \(id) not found."
        case .sessionNotFound(let id): return "Session \(id) not found."
        case .outOfOrderEvent(let e, let r): return "Out-of-order event sequence (expected > \(e), got \(r))."
        case .invalidStateTransition(let msg): return msg
        case .projectMismatch(let e, let a): return "Project isolation violation: expected \(e), got \(a)."
        }
    }
}

public struct PromptEvolutionSessionState: Codable, Sendable, Equatable, Identifiable {
    public var id: String { sessionID }
    public var projectID: String
    public var sessionID: String
    public var goalID: String
    public var branchName: String
    public var workflowType: PromptEvolutionWorkflowType
    public var approvalPolicy: PromptApprovalPolicy
    public var executionPhase: OrchestrationExecutionPhase
    public var stateVersion: Int
    public var lastAppliedSequenceNumber: Int
    public var currentLoopIndex: Int
    public var activeRevisionID: String
    public var inspectedRevisionID: String
    public var revisions: [ImmutablePromptRevision]
    public var loops: [PromptLoopRecord]
    public var attempts: [PromptExecutionAttemptRecord]
    public var approvals: [PromptApprovalRecord]
    public var trackAEvaluations: [PromptTrackAQualityEvaluation]
    public var trackBEvaluations: [ProjectTrackBOutcomeEvaluation]
    public var trackedIssues: [TrackedProjectIssue]
    public var stagnationPolicy: StagnationPolicy
    public var stoppingReason: LoopStoppingReason?
    public var stagnationOverrideReason: String?
    public var processedIdempotencyKeys: Set<String>
    public var transitionAuditLog: [String]
    public var createdAtUTC: String
    public var updatedAtUTC: String

    public var activeRevision: ImmutablePromptRevision? {
        revisions.first { $0.revisionID == activeRevisionID }
    }

    public var inspectedRevision: ImmutablePromptRevision? {
        revisions.first { $0.revisionID == inspectedRevisionID } ?? activeRevision
    }

    public var counters: PromptEvolutionCounters {
        let succeeded = attempts.filter { $0.status == .succeeded }.count
        let failed = attempts.filter { $0.status == .failed }.count
        let fallbacks = attempts.filter(\.isFallbackAttempt).count
        let dups = loops.filter(\.wasExactDuplicate).count
        let humanApprovals = approvals.filter { $0.decision == .approved || $0.decision == .approvedAndExecuted }.count
        return PromptEvolutionCounters(
            improvementLoopsCompleted: loops.count,
            uniquePromptRevisions: revisions.count,
            totalExecutionAttempts: attempts.count,
            successfulExecutions: succeeded,
            failedExecutions: failed,
            duplicateProposals: dups,
            modelFallbackAttempts: fallbacks,
            humanApprovals: humanApprovals,
            remainingLoopBudget: max(0, stagnationPolicy.maxLoopBudget - loops.count)
        )
    }

    public var convergenceAssessment: ConvergenceAssessment {
        let totalSecs = loops.reduce(0.0) { $0 + ($1.timestamps.elapsedDurationSeconds ?? ($1.planningSeconds + $1.executingSeconds + $1.evaluatingSeconds)) }
        let totalCost = attempts.compactMap(\.costUSD).reduce(0.0, +)
        return PromptConvergenceAndStagnationEngine.assess(
            revisions: revisions,
            loops: loops,
            attempts: attempts,
            trackBHistory: trackBEvaluations,
            policy: stagnationPolicy,
            totalSessionSeconds: totalSecs,
            totalCostUSD: totalCost
        )
    }
}

public actor AuthoritativePromptExecutionStateMachine {
    private let storage: FleetStorage
    private var sessionsByKey: [String: PromptEvolutionSessionState] = [:]

    public init(storage: FleetStorage = FleetStorage.inMemoryOrFallback()) {
        self.storage = storage
    }

    private func storageKey(projectID: String, sessionID: String) -> String {
        "\(PromptHashing.sha256(projectID).prefix(16))::\(sessionID)"
    }

    private func persist(_ session: PromptEvolutionSessionState) {
        let ns = "prompt_evolution_\(PromptHashing.sha256(session.projectID).prefix(16))"
        try? storage.save(session, namespace: ns, id: session.sessionID)
    }

    private func deletedTombstoneNamespace(for projectID: String) -> String {
        "prompt_evolution_deleted_\(PromptHashing.sha256(projectID).prefix(16))"
    }

    public func isSessionDeleted(projectID: String, sessionID: String) -> Bool {
        let ns = deletedTombstoneNamespace(for: projectID)
        let tombstones = (try? storage.loadAll(String.self, namespace: ns)) ?? []
        return tombstones.contains(sessionID)
    }

    /// Deletes a session, cancels active attempts, and persists a tombstone so delayed responses or restarts never resurrect it.
    public func deleteSession(projectID: String, sessionID: String) {
        let key = storageKey(projectID: projectID, sessionID: sessionID)
        sessionsByKey.removeValue(forKey: key)
        let ns = "prompt_evolution_\(PromptHashing.sha256(projectID).prefix(16))"
        try? storage.delete(namespace: ns, id: sessionID)
        try? storage.save(sessionID, namespace: deletedTombstoneNamespace(for: projectID), id: sessionID)
    }

    public func archiveSession(projectID: String, sessionID: String) throws -> PromptEvolutionSessionState {
        guard var s = session(projectID: projectID, sessionID: sessionID) else {
            throw StateCommandError.sessionNotFound(sessionID)
        }
        s.executionPhase = .stopped
        s.stoppingReason = .humanInterventionRequired
        s.updatedAtUTC = ExactTimestampFormatter.utcISO8601()
        s.transitionAuditLog.append("[\(s.updatedAtUTC)] Session archived by operator.")
        sessionsByKey[storageKey(projectID: projectID, sessionID: sessionID)] = s
        persist(s)
        deleteSession(projectID: projectID, sessionID: sessionID)
        return s
    }

    public func deleteRevision(projectID: String, sessionID: String, revisionID: String) throws -> PromptEvolutionSessionState {
        guard var s = session(projectID: projectID, sessionID: sessionID) else {
            throw StateCommandError.sessionNotFound(sessionID)
        }
        guard let rev = s.revisions.first(where: { $0.revisionID == revisionID }) else {
            throw StateCommandError.revisionNotFound(revisionID)
        }
        guard rev.visualState == .draft || rev.visualState == .awaitingApproval,
              !s.attempts.contains(where: { $0.revisionID == revisionID }) else {
            throw StateCommandError.invalidStateTransition("Executed or immutable revisions cannot be deleted; only unexecuted drafts can be removed.")
        }
        s.revisions.removeAll { $0.revisionID == revisionID }
        if s.activeRevisionID == revisionID {
            s.activeRevisionID = s.revisions.last?.revisionID ?? ""
        }
        if s.inspectedRevisionID == revisionID {
            s.inspectedRevisionID = s.activeRevisionID
        }
        s.stateVersion += 1
        s.updatedAtUTC = ExactTimestampFormatter.utcISO8601()
        sessionsByKey[storageKey(projectID: projectID, sessionID: sessionID)] = s
        persist(s)
        return s
    }

    public func loadSessions(forProject projectID: String) -> [PromptEvolutionSessionState] {
        let ns = "prompt_evolution_\(PromptHashing.sha256(projectID).prefix(16))"
        let loaded = (try? storage.loadAll(PromptEvolutionSessionState.self, namespace: ns)) ?? []
        let deletedIDs = Set((try? storage.loadAll(String.self, namespace: deletedTombstoneNamespace(for: projectID))) ?? [])
        var reconciled: [PromptEvolutionSessionState] = []
        for var s in loaded where s.projectID == projectID {
            if deletedIDs.contains(s.sessionID) { continue }
            // Filter out legacy phantom EV charging startup fixture if never executed
            if s.revisions.count == 1,
               s.revisions[0].promptContent == "Write a market analysis of EV charging in Europe",
               s.attempts.isEmpty {
                try? storage.delete(namespace: ns, id: s.sessionID)
                continue
            }
            // Section 14: Reconcile interrupted execution attempts without auto-restarting uncertain side effects
            var changed = false
            for idx in s.attempts.indices where s.attempts[idx].status == .running || s.attempts[idx].status == .queued {
                s.attempts[idx].status = .interrupted
                s.attempts[idx].errorMessage = "Interrupted by application termination; awaiting explicit operator resume/retry."
                changed = true
            }
            if s.executionPhase == .running || s.executionPhase == .scheduled {
                s.executionPhase = .paused
                s.transitionAuditLog.append("[\(ExactTimestampFormatter.utcISO8601())] Recovered interrupted session into Paused state.")
                changed = true
            }
            if changed {
                persist(s)
            }
            sessionsByKey[storageKey(projectID: projectID, sessionID: s.sessionID)] = s
            reconciled.append(s)
        }
        return reconciled.sorted { $0.updatedAtUTC > $1.updatedAtUTC }
    }

    public func session(projectID: String, sessionID: String) -> PromptEvolutionSessionState? {
        if isSessionDeleted(projectID: projectID, sessionID: sessionID) {
            return nil
        }
        let key = storageKey(projectID: projectID, sessionID: sessionID)
        if let s = sessionsByKey[key] { return s }
        _ = loadSessions(forProject: projectID)
        return sessionsByKey[key]
    }

    /// Creates a new orchestration session with immutable Revision Zero (the original submitted prompt).
    @discardableResult
    public func startSession(
        projectID: String,
        sessionID: String = UUID().uuidString,
        goalID: String = UUID().uuidString,
        branchName: String = "main",
        workflowType: PromptEvolutionWorkflowType = .codeImplementation,
        approvalPolicy: PromptApprovalPolicy = .manual,
        initialPrompt: String,
        createdByModel: String = "human",
        providerID: String = "user",
        workerID: String = "macbook",
        stagnationPolicy: StagnationPolicy = StagnationPolicy()
    ) -> PromptEvolutionSessionState {
        let nowUTC = ExactTimestampFormatter.utcISO8601()
        let rev0 = ImmutablePromptRevision(
            projectID: projectID,
            sessionID: sessionID,
            goalID: goalID,
            loopIndex: 0,
            revisionNumber: 0,
            parentRevisionID: nil,
            promptContent: initialPrompt,
            createdAt: nowUTC,
            createdByModel: createdByModel,
            providerID: providerID,
            workerID: workerID,
            changeSummary: "Original submitted prompt (Revision 0)",
            visualState: approvalPolicy == .automaticExplicit ? .approved : .awaitingApproval,
            proposedByModel: createdByModel
        )
        let trackA = PromptTrackAQualityEvaluation.evaluateDeterministically(revision: rev0)
        var rev0WithScore = rev0
        rev0WithScore.trackAPromptQualityScore = trackA.overallScore
        rev0WithScore.evaluationID = trackA.evaluationID

        let session = PromptEvolutionSessionState(
            projectID: projectID,
            sessionID: sessionID,
            goalID: goalID,
            branchName: branchName,
            workflowType: workflowType,
            approvalPolicy: approvalPolicy,
            executionPhase: approvalPolicy == .automaticExplicit ? .scheduled : .awaitingApproval,
            stateVersion: 1,
            lastAppliedSequenceNumber: 0,
            currentLoopIndex: 0,
            activeRevisionID: rev0WithScore.revisionID,
            inspectedRevisionID: rev0WithScore.revisionID,
            revisions: [rev0WithScore],
            loops: [],
            attempts: [],
            approvals: [],
            trackAEvaluations: [trackA],
            trackBEvaluations: [],
            trackedIssues: [],
            stagnationPolicy: stagnationPolicy,
            stoppingReason: nil,
            stagnationOverrideReason: nil,
            processedIdempotencyKeys: [],
            transitionAuditLog: ["[\(nowUTC)] Session started with Revision 0 (hash=\(rev0.promptHash.prefix(12)))."],
            createdAtUTC: nowUTC,
            updatedAtUTC: nowUTC
        )
        sessionsByKey[storageKey(projectID: projectID, sessionID: sessionID)] = session
        persist(session)
        return session
    }

    /// Selecting a historical card inspects it without mutating active execution prompt or triggering execution.
    public func inspectHistoricalRevision(projectID: String, sessionID: String, revisionID: String) throws -> PromptEvolutionSessionState {
        guard var s = session(projectID: projectID, sessionID: sessionID) else {
            throw StateCommandError.sessionNotFound(sessionID)
        }
        guard s.revisions.contains(where: { $0.revisionID == revisionID }) else {
            throw StateCommandError.revisionNotFound(revisionID)
        }
        s.inspectedRevisionID = revisionID
        sessionsByKey[storageKey(projectID: projectID, sessionID: sessionID)] = s
        persist(s)
        return s
    }

    /// Authorizes the selected eligible revision without necessarily scheduling execution.
    public func approvePrompt(
        projectID: String,
        sessionID: String,
        revisionID: String,
        expectedStateVersion: Int,
        idempotencyKey: String,
        actor: String = "operator"
    ) throws -> PromptEvolutionSessionState {
        try applyApproval(
            projectID: projectID,
            sessionID: sessionID,
            revisionID: revisionID,
            expectedStateVersion: expectedStateVersion,
            idempotencyKey: idempotencyKey,
            actor: actor,
            scheduleExecution: false
        )
    }

    /// Authorizes and schedules execution of that revision once (idempotent & version-checked).
    public func approveAndExecute(
        projectID: String,
        sessionID: String,
        revisionID: String,
        expectedStateVersion: Int,
        idempotencyKey: String,
        actor: String = "operator",
        modelID: String = "fleet",
        providerID: String = "fleet",
        workerID: String = "macbook"
    ) throws -> (session: PromptEvolutionSessionState, createdAttempt: PromptExecutionAttemptRecord?) {
        var s = try applyApproval(
            projectID: projectID,
            sessionID: sessionID,
            revisionID: revisionID,
            expectedStateVersion: expectedStateVersion,
            idempotencyKey: idempotencyKey,
            actor: actor,
            scheduleExecution: true
        )
        let execKey = "exec::\(idempotencyKey)"
        if s.processedIdempotencyKeys.contains(execKey) {
            return (s, nil)
        }
        s.processedIdempotencyKeys.insert(execKey)

        guard let revIdx = s.revisions.firstIndex(where: { $0.revisionID == revisionID }) else {
            throw StateCommandError.revisionNotFound(revisionID)
        }
        let nextAttemptNum = s.attempts.filter { $0.revisionID == revisionID }.count + 1
        let nowUTC = ExactTimestampFormatter.utcISO8601()
        s.lastAppliedSequenceNumber += 1
        let attempt = PromptExecutionAttemptRecord(
            attemptID: UUID().uuidString,
            sessionID: sessionID,
            projectID: projectID,
            revisionID: revisionID,
            revisionNumber: s.revisions[revIdx].revisionNumber,
            loopIndex: s.revisions[revIdx].loopIndex,
            attemptNumber: nextAttemptNum,
            modelID: modelID,
            providerID: providerID,
            workerID: workerID,
            isFallbackAttempt: false,
            fallbackReason: nil,
            status: .running,
            timestamps: PromptLifecycleTimestamps(
                promptCreatedAtUTC: s.revisions[revIdx].createdAt,
                approvedAtUTC: nowUTC,
                executionStartedAtUTC: nowUTC,
                monotonicStartNanos: DispatchTime.now().uptimeNanoseconds
            ),
            tokensUsed: 0,
            costUSD: nil,
            errorMessage: nil,
            sequenceNumber: s.lastAppliedSequenceNumber
        )
        s.attempts.append(attempt)
        s.revisions[revIdx].latestAttemptNumber = nextAttemptNum
        s.revisions[revIdx].visualState = .executing
        s.revisions[revIdx].timestamps.executionStartedAtUTC = nowUTC
        s.executionPhase = .running
        s.stateVersion += 1
        s.updatedAtUTC = nowUTC
        sessionsByKey[storageKey(projectID: projectID, sessionID: sessionID)] = s
        persist(s)
        return (s, attempt)
    }

    private func applyApproval(
        projectID: String,
        sessionID: String,
        revisionID: String,
        expectedStateVersion: Int,
        idempotencyKey: String,
        actor: String,
        scheduleExecution: Bool
    ) throws -> PromptEvolutionSessionState {
        guard var s = session(projectID: projectID, sessionID: sessionID) else {
            throw StateCommandError.sessionNotFound(sessionID)
        }
        guard s.projectID == projectID else {
            throw StateCommandError.projectMismatch(expected: projectID, actual: s.projectID)
        }
        if s.processedIdempotencyKeys.contains(idempotencyKey) {
            return s
        }
        guard s.stateVersion == expectedStateVersion else {
            throw StateCommandError.staleStateVersion(expected: expectedStateVersion, actual: s.stateVersion)
        }
        guard s.activeRevisionID == revisionID else {
            throw StateCommandError.staleRevisionSelection(expected: revisionID, actual: s.activeRevisionID)
        }
        guard let revIdx = s.revisions.firstIndex(where: { $0.revisionID == revisionID }) else {
            throw StateCommandError.revisionNotFound(revisionID)
        }

        let nowUTC = ExactTimestampFormatter.utcISO8601()
        s.processedIdempotencyKeys.insert(idempotencyKey)
        s.revisions[revIdx].visualState = scheduleExecution ? .queued : .approved
        s.revisions[revIdx].approvedByActor = actor
        s.revisions[revIdx].timestamps.approvedAtUTC = nowUTC
        s.executionPhase = scheduleExecution ? .scheduled : .awaitingApproval

        let approval = PromptApprovalRecord(
            approvalID: UUID().uuidString,
            sessionID: sessionID,
            projectID: projectID,
            revisionID: revisionID,
            promptHash: s.revisions[revIdx].promptHash,
            stateVersion: expectedStateVersion,
            idempotencyKey: idempotencyKey,
            decision: scheduleExecution ? .approvedAndExecuted : .approved,
            actor: actor,
            timestampUTC: nowUTC,
            reason: nil
        )
        s.approvals.append(approval)
        s.stateVersion += 1
        s.updatedAtUTC = nowUTC
        s.transitionAuditLog.append("[\(nowUTC)] \(approval.decision.rawValue) R\(s.revisions[revIdx].revisionNumber) by \(actor).")
        sessionsByKey[storageKey(projectID: projectID, sessionID: sessionID)] = s
        persist(s)
        return s
    }

    /// Records a model fallback execution attempt on the SAME immutable revision (does NOT create a false revision).
    public func recordFallbackAttempt(
        projectID: String,
        sessionID: String,
        revisionID: String,
        modelID: String,
        providerID: String,
        workerID: String,
        fallbackReason: String,
        sequenceNumber: Int
    ) throws -> (session: PromptEvolutionSessionState, attempt: PromptExecutionAttemptRecord) {
        guard var s = session(projectID: projectID, sessionID: sessionID) else {
            throw StateCommandError.sessionNotFound(sessionID)
        }
        guard sequenceNumber > s.lastAppliedSequenceNumber else {
            throw StateCommandError.outOfOrderEvent(expectedMinSequence: s.lastAppliedSequenceNumber, received: sequenceNumber)
        }
        guard let revIdx = s.revisions.firstIndex(where: { $0.revisionID == revisionID }) else {
            throw StateCommandError.revisionNotFound(revisionID)
        }
        let nowUTC = ExactTimestampFormatter.utcISO8601()
        let nextNum = s.attempts.filter { $0.revisionID == revisionID }.count + 1
        s.lastAppliedSequenceNumber = sequenceNumber
        let attempt = PromptExecutionAttemptRecord(
            attemptID: UUID().uuidString,
            sessionID: sessionID,
            projectID: projectID,
            revisionID: revisionID,
            revisionNumber: s.revisions[revIdx].revisionNumber,
            loopIndex: s.revisions[revIdx].loopIndex,
            attemptNumber: nextNum,
            modelID: modelID,
            providerID: providerID,
            workerID: workerID,
            isFallbackAttempt: true,
            fallbackReason: fallbackReason,
            status: .running,
            timestamps: PromptLifecycleTimestamps(
                promptCreatedAtUTC: s.revisions[revIdx].createdAt,
                executionStartedAtUTC: nowUTC,
                failureOrRetryAtUTC: nowUTC
            ),
            tokensUsed: 0,
            costUSD: nil,
            errorMessage: nil,
            sequenceNumber: sequenceNumber
        )
        s.attempts.append(attempt)
        s.revisions[revIdx].latestAttemptNumber = nextNum
        s.stateVersion += 1
        s.updatedAtUTC = nowUTC
        sessionsByKey[storageKey(projectID: projectID, sessionID: sessionID)] = s
        persist(s)
        return (s, attempt)
    }

    /// Completes or fails an attempt. Out-of-order events cannot overwrite newer state.
    public func completeAttempt(
        projectID: String,
        sessionID: String,
        attemptID: String,
        succeeded: Bool,
        tokensUsed: Int,
        costUSD: Double?,
        durationSeconds: Double,
        sequenceNumber: Int,
        errorMessage: String? = nil
    ) throws -> PromptEvolutionSessionState {
        guard var s = session(projectID: projectID, sessionID: sessionID) else {
            throw StateCommandError.sessionNotFound(sessionID)
        }
        guard sequenceNumber > s.lastAppliedSequenceNumber else {
            throw StateCommandError.outOfOrderEvent(expectedMinSequence: s.lastAppliedSequenceNumber, received: sequenceNumber)
        }
        guard let idx = s.attempts.firstIndex(where: { $0.attemptID == attemptID }) else {
            throw StateCommandError.invalidStateTransition("Attempt \(attemptID) not found.")
        }
        let nowUTC = ExactTimestampFormatter.utcISO8601()
        s.lastAppliedSequenceNumber = sequenceNumber
        s.attempts[idx].status = succeeded ? .succeeded : .failed
        s.attempts[idx].tokensUsed = tokensUsed
        s.attempts[idx].costUSD = costUSD
        s.attempts[idx].errorMessage = errorMessage
        s.attempts[idx].timestamps.executionCompletedAtUTC = nowUTC
        s.attempts[idx].timestamps.elapsedDurationSeconds = durationSeconds
        if !succeeded {
            s.attempts[idx].timestamps.failureOrRetryAtUTC = nowUTC
        }

        let revID = s.attempts[idx].revisionID
        if let revIdx = s.revisions.firstIndex(where: { $0.revisionID == revID }) {
            s.revisions[revIdx].visualState = succeeded ? .completed : .failed
            s.revisions[revIdx].timestamps.executionCompletedAtUTC = nowUTC
            s.revisions[revIdx].timestamps.elapsedDurationSeconds = durationSeconds
        }
        s.executionPhase = succeeded ? .completed : .paused
        s.stateVersion += 1
        s.updatedAtUTC = nowUTC
        sessionsByKey[storageKey(projectID: projectID, sessionID: sessionID)] = s
        persist(s)
        return s
    }

    /// Proposes a new improvement loop iteration. Identical prompts do NOT create a new unique revision;
    /// changed prompts require a new approval under `.manual` policy.
    public func proposeLoopIteration(
        projectID: String,
        sessionID: String,
        proposedPrompt: String,
        proposedByModel: String,
        providerID: String,
        workerID: String,
        criticizedByModel: String? = nil,
        changeSummary: String,
        planningSeconds: Double = 0,
        executingSeconds: Double = 0,
        evaluatingSeconds: Double = 0,
        tokensUsed: Int = 0,
        costUSD: Double? = nil,
        trackBOutcome: ProjectTrackBOutcomeEvaluation? = nil
    ) throws -> PromptEvolutionSessionState {
        guard var s = session(projectID: projectID, sessionID: sessionID) else {
            throw StateCommandError.sessionNotFound(sessionID)
        }
        let nowUTC = ExactTimestampFormatter.utcISO8601()
        let nextLoop = s.currentLoopIndex + 1
        s.currentLoopIndex = nextLoop

        let proposedHash = PromptHashing.sha256(proposedPrompt)
        let proposedNormHash = PromptHashing.normalizedSHA256(proposedPrompt)
        let parentRev = s.activeRevision ?? s.revisions.last!

        let isExactDuplicate = s.revisions.contains { $0.promptHash == proposedHash }
        let isFormattingOnly = !isExactDuplicate && (parentRev.normalizedPromptHash == proposedNormHash)

        if isExactDuplicate {
            // Do NOT create a false unique revision; record loop and flag duplicate
            let loop = PromptLoopRecord(
                sessionID: sessionID,
                projectID: projectID,
                loopIndex: nextLoop,
                inputRevisionID: parentRev.revisionID,
                outputRevisionID: nil,
                producedNewUniqueRevision: false,
                wasExactDuplicate: true,
                wasFormattingOnlyChange: false,
                timestamps: PromptLifecycleTimestamps(promptCreatedAtUTC: nowUTC, loopCompletedAtUTC: nowUTC, elapsedDurationSeconds: planningSeconds + executingSeconds + evaluatingSeconds),
                planningSeconds: planningSeconds,
                executingSeconds: executingSeconds,
                evaluatingSeconds: evaluatingSeconds,
                tokensUsed: tokensUsed,
                costUSD: costUSD,
                changeMagnitude: 0.0,
                notes: "Exact duplicate prompt proposed by \(proposedByModel); suppressed duplicate revision."
            )
            s.loops.append(loop)
        } else {
            let nextRevNum = (s.revisions.map(\.revisionNumber).max() ?? 0) + 1
            var newRev = ImmutablePromptRevision(
                projectID: projectID,
                sessionID: sessionID,
                goalID: s.goalID,
                loopIndex: nextLoop,
                revisionNumber: nextRevNum,
                parentRevisionID: parentRev.revisionID,
                promptContent: proposedPrompt,
                createdAt: nowUTC,
                createdByModel: proposedByModel,
                providerID: providerID,
                workerID: workerID,
                changeSummary: changeSummary,
                visualState: s.approvalPolicy == .automaticExplicit ? .approved : .awaitingApproval,
                proposedByModel: proposedByModel,
                modifiedByModel: proposedByModel,
                criticizedByModel: criticizedByModel
            )
            let diff = PromptComparisonEngine.compare(base: parentRev, target: newRev)
            newRev.requirementsAdded = diff.structuralDiff.requirementsAdded
            newRev.requirementsRemoved = diff.structuralDiff.requirementsRemoved
            newRev.requirementsModified = diff.structuralDiff.requirementsModified

            let trackA = PromptTrackAQualityEvaluation.evaluateDeterministically(revision: newRev)
            newRev.trackAPromptQualityScore = trackA.overallScore
            newRev.evaluationID = trackA.evaluationID
            s.trackAEvaluations.append(trackA)

            if var tb = trackBOutcome {
                tb.revisionID = newRev.revisionID
                tb.loopIndex = nextLoop
                newRev.trackBAuditScore = tb.auditScore ?? tb.verifiedQualityScore
                newRev.verifiedIssuesResolved = tb.verifiedDefectsResolved ?? 0
                newRev.verifiedIssuesIntroduced = tb.newlyDiscoveredIssues ?? 0
                s.trackBEvaluations.append(tb)
            }

            if let activeIdx = s.revisions.firstIndex(where: { $0.revisionID == s.activeRevisionID }),
               s.revisions[activeIdx].visualState == .approved || s.revisions[activeIdx].visualState == .awaitingApproval {
                s.revisions[activeIdx].visualState = .superseded
            }

            s.revisions.append(newRev)
            s.activeRevisionID = newRev.revisionID
            s.inspectedRevisionID = newRev.revisionID
            s.executionPhase = s.approvalPolicy == .automaticExplicit ? .scheduled : .awaitingApproval

            let loop = PromptLoopRecord(
                sessionID: sessionID,
                projectID: projectID,
                loopIndex: nextLoop,
                inputRevisionID: parentRev.revisionID,
                outputRevisionID: newRev.revisionID,
                producedNewUniqueRevision: true,
                wasExactDuplicate: false,
                wasFormattingOnlyChange: isFormattingOnly,
                timestamps: PromptLifecycleTimestamps(promptCreatedAtUTC: nowUTC, promptRevisedAtUTC: nowUTC, loopCompletedAtUTC: nowUTC, elapsedDurationSeconds: planningSeconds + executingSeconds + evaluatingSeconds),
                planningSeconds: planningSeconds,
                executingSeconds: executingSeconds,
                evaluatingSeconds: evaluatingSeconds,
                tokensUsed: tokensUsed,
                costUSD: costUSD,
                changeMagnitude: diff.semanticDiff.changeMagnitude,
                notes: isFormattingOnly ? "Formatting-only change detected." : diff.semanticDiff.summary
            )
            s.loops.append(loop)
        }

        let assessment = s.convergenceAssessment
        if assessment.shouldPause {
            s.executionPhase = .paused
            s.stoppingReason = assessment.stoppingReason
            if let idx = s.revisions.firstIndex(where: { $0.revisionID == s.activeRevisionID }) {
                s.revisions[idx].visualState = assessment.isRegressionDetected ? .regressed : .stagnated
            }
        } else if assessment.shouldStop {
            s.executionPhase = .stopped
            s.stoppingReason = assessment.stoppingReason
        }

        s.stateVersion += 1
        s.updatedAtUTC = nowUTC
        sessionsByKey[storageKey(projectID: projectID, sessionID: sessionID)] = s
        persist(s)
        return s
    }

    /// Editing the prompt creates a new immutable draft revision and invalidates prior approval under manual policy.
    public func editDraftPrompt(
        projectID: String,
        sessionID: String,
        newPromptContent: String,
        expectedStateVersion: Int
    ) throws -> PromptEvolutionSessionState {
        guard var s = session(projectID: projectID, sessionID: sessionID) else {
            throw StateCommandError.sessionNotFound(sessionID)
        }
        guard s.stateVersion == expectedStateVersion else {
            throw StateCommandError.staleStateVersion(expected: expectedStateVersion, actual: s.stateVersion)
        }
        let newHash = PromptHashing.sha256(newPromptContent)
        if let active = s.activeRevision, active.promptHash == newHash {
            return s
        }
        let nowUTC = ExactTimestampFormatter.utcISO8601()
        let parentRev = s.activeRevision ?? s.revisions.last!
        let nextRevNum = (s.revisions.map(\.revisionNumber).max() ?? 0) + 1
        let rev = ImmutablePromptRevision(
            projectID: projectID,
            sessionID: sessionID,
            goalID: s.goalID,
            loopIndex: s.currentLoopIndex,
            revisionNumber: nextRevNum,
            parentRevisionID: parentRev.revisionID,
            promptContent: newPromptContent,
            createdAt: nowUTC,
            createdByModel: "human",
            providerID: "user",
            workerID: "macbook",
            changeSummary: "Edited prompt text (requires new approval)",
            visualState: .awaitingApproval
        )
        s.approvals.append(PromptApprovalRecord(
            approvalID: UUID().uuidString,
            sessionID: sessionID,
            projectID: projectID,
            revisionID: parentRev.revisionID,
            promptHash: parentRev.promptHash,
            stateVersion: expectedStateVersion,
            idempotencyKey: "edit-invalidate-\(nextRevNum)-\(nowUTC)",
            decision: .invalidatedByEdit,
            actor: "operator",
            timestampUTC: nowUTC,
            reason: "Prompt edited; previous approval invalidated."
        ))
        s.revisions.append(rev)
        s.activeRevisionID = rev.revisionID
        s.inspectedRevisionID = rev.revisionID
        s.executionPhase = .awaitingApproval
        s.stateVersion += 1
        s.updatedAtUTC = nowUTC
        sessionsByKey[storageKey(projectID: projectID, sessionID: sessionID)] = s
        persist(s)
        return s
    }

    public func pause(projectID: String, sessionID: String, reason: String = "Paused by operator") throws -> PromptEvolutionSessionState {
        guard var s = session(projectID: projectID, sessionID: sessionID) else { throw StateCommandError.sessionNotFound(sessionID) }
        s.executionPhase = .paused
        s.stateVersion += 1
        s.updatedAtUTC = ExactTimestampFormatter.utcISO8601()
        s.transitionAuditLog.append("[\(s.updatedAtUTC)] \(reason)")
        sessionsByKey[storageKey(projectID: projectID, sessionID: sessionID)] = s
        persist(s)
        return s
    }

    public func resume(projectID: String, sessionID: String, overrideReason: String? = nil) throws -> PromptEvolutionSessionState {
        guard var s = session(projectID: projectID, sessionID: sessionID) else { throw StateCommandError.sessionNotFound(sessionID) }
        if let overrideReason {
            s.stagnationOverrideReason = overrideReason
        }
        s.stoppingReason = nil
        s.executionPhase = s.activeRevision?.approvedByActor != nil || s.approvalPolicy == .automaticExplicit ? .scheduled : .awaitingApproval
        s.stateVersion += 1
        s.updatedAtUTC = ExactTimestampFormatter.utcISO8601()
        s.transitionAuditLog.append("[\(s.updatedAtUTC)] Resumed session.")
        sessionsByKey[storageKey(projectID: projectID, sessionID: sessionID)] = s
        persist(s)
        return s
    }

    public func stop(projectID: String, sessionID: String, reason: LoopStoppingReason = .humanInterventionRequired) throws -> PromptEvolutionSessionState {
        guard var s = session(projectID: projectID, sessionID: sessionID) else { throw StateCommandError.sessionNotFound(sessionID) }
        s.executionPhase = .stopped
        s.stoppingReason = reason
        let nowUTC = ExactTimestampFormatter.utcISO8601()
        for idx in s.attempts.indices where s.attempts[idx].status == .running || s.attempts[idx].status == .queued {
            s.attempts[idx].status = .cancelled
            s.attempts[idx].timestamps.executionCompletedAtUTC = nowUTC
        }
        s.stateVersion += 1
        s.updatedAtUTC = nowUTC
        s.transitionAuditLog.append("[\(nowUTC)] Stopped: \(reason.rawValue)")
        sessionsByKey[storageKey(projectID: projectID, sessionID: sessionID)] = s
        persist(s)
        return s
    }

    public func rejectRevision(projectID: String, sessionID: String, revisionID: String, reason: String) throws -> PromptEvolutionSessionState {
        guard var s = session(projectID: projectID, sessionID: sessionID) else { throw StateCommandError.sessionNotFound(sessionID) }
        guard let idx = s.revisions.firstIndex(where: { $0.revisionID == revisionID }) else { throw StateCommandError.revisionNotFound(revisionID) }
        let nowUTC = ExactTimestampFormatter.utcISO8601()
        s.revisions[idx].visualState = .rejected
        s.approvals.append(PromptApprovalRecord(
            approvalID: UUID().uuidString,
            sessionID: sessionID,
            projectID: projectID,
            revisionID: revisionID,
            promptHash: s.revisions[idx].promptHash,
            stateVersion: s.stateVersion,
            idempotencyKey: "reject-\(revisionID)-\(nowUTC)",
            decision: .rejected,
            actor: "operator",
            timestampUTC: nowUTC,
            reason: reason
        ))
        s.stateVersion += 1
        s.updatedAtUTC = nowUTC
        sessionsByKey[storageKey(projectID: projectID, sessionID: sessionID)] = s
        persist(s)
        return s
    }

    public func restoreRevision(projectID: String, sessionID: String, sourceRevisionID: String) throws -> PromptEvolutionSessionState {
        guard let s = session(projectID: projectID, sessionID: sessionID),
              let src = s.revisions.first(where: { $0.revisionID == sourceRevisionID }) else {
            throw StateCommandError.revisionNotFound(sourceRevisionID)
        }
        return try proposeLoopIteration(
            projectID: projectID,
            sessionID: sessionID,
            proposedPrompt: src.promptContent,
            proposedByModel: "operator-restore",
            providerID: "user",
            workerID: "macbook",
            changeSummary: "Explicit restoration of Revision R\(src.revisionNumber)"
        )
    }

    /// Committing changes records an authorized Git timestamp without triggering an execution loop or altering approval state.
    public func recordAuthorizedCommit(projectID: String, sessionID: String, commitSHA: String) throws -> PromptEvolutionSessionState {
        guard var s = session(projectID: projectID, sessionID: sessionID) else { throw StateCommandError.sessionNotFound(sessionID) }
        let nowUTC = ExactTimestampFormatter.utcISO8601()
        if let idx = s.revisions.firstIndex(where: { $0.revisionID == s.activeRevisionID }) {
            s.revisions[idx].timestamps.commitCreatedAtUTC = nowUTC
        }
        s.stateVersion += 1
        s.updatedAtUTC = nowUTC
        s.transitionAuditLog.append("[\(nowUTC)] Authorized commit recorded (\(commitSHA)); no execution loop triggered.")
        sessionsByKey[storageKey(projectID: projectID, sessionID: sessionID)] = s
        persist(s)
        return s
    }

    public func updateTrackedIssues(
        projectID: String,
        sessionID: String,
        issues: [TrackedProjectIssue],
        trackBOutcome: ProjectTrackBOutcomeEvaluation
    ) throws -> PromptEvolutionSessionState {
        guard var s = session(projectID: projectID, sessionID: sessionID) else { throw StateCommandError.sessionNotFound(sessionID) }
        s.trackedIssues = issues
        s.trackBEvaluations.append(trackBOutcome)
        if let idx = s.revisions.firstIndex(where: { $0.revisionID == trackBOutcome.revisionID }) {
            s.revisions[idx].trackBAuditScore = trackBOutcome.auditScore ?? trackBOutcome.verifiedQualityScore
            s.revisions[idx].verifiedIssuesResolved = issues.filter(\.independentlyVerifiedResolved).count
        }
        s.stateVersion += 1
        s.updatedAtUTC = ExactTimestampFormatter.utcISO8601()
        sessionsByKey[storageKey(projectID: projectID, sessionID: sessionID)] = s
        persist(s)
        return s
    }
}

// MARK: - Section 15: End-of-Session Report Exporter (HTML + JSON)

public struct PromptEvolutionSessionReportSummary: Codable, Sendable, Equatable {
    public var originalGoal: String
    public var loopsOccurred: Int
    public var distinctPromptsGenerated: Int
    public var materiallyChangedSummary: String
    public var implementedSummary: String
    public var independentlyVerifiedSummary: String
    public var unresolvedItems: [String]
    public var stoppingReason: String
    public var totalTimeSeconds: Double
    public var totalCostUSD: Double?
    public var nextRecommendedAction: String
}

public enum PromptEvolutionReportExporter {
    public static func buildSummary(from session: PromptEvolutionSessionState, startingCommit: String = "HEAD", endingCommit: String = "HEAD") -> PromptEvolutionSessionReportSummary {
        let rev0 = session.revisions.first?.promptContent ?? ""
        let loops = session.loops.count
        let uniqueRevs = session.revisions.count
        let materialLoops = session.loops.filter { $0.producedNewUniqueRevision && !$0.wasExactDuplicate && !$0.wasFormattingOnlyChange }.count
        let unresolved = session.trackedIssues.filter { !$0.independentlyVerifiedResolved }.map { "[\($0.severity.rawValue)] \($0.title)" }
        let totalSecs = session.loops.reduce(0.0) { $0 + ($1.timestamps.elapsedDurationSeconds ?? ($1.planningSeconds + $1.executingSeconds + $1.evaluatingSeconds)) }
        let costVals = session.attempts.compactMap(\.costUSD)
        let totalCost: Double? = costVals.isEmpty ? nil : costVals.reduce(0.0, +)
        let latestTrackB = session.trackBEvaluations.last

        return PromptEvolutionSessionReportSummary(
            originalGoal: rev0,
            loopsOccurred: loops,
            distinctPromptsGenerated: uniqueRevs,
            materiallyChangedSummary: "\(materialLoops) of \(loops) loop(s) materially changed the prompt.",
            implementedSummary: "\(session.counters.successfulExecutions) successful execution attempt(s) across \(uniqueRevs) revision(s) (\(startingCommit) -> \(endingCommit)).",
            independentlyVerifiedSummary: latestTrackB.map { "Quality: \($0.displayQualityLabel), Audit: \($0.displayAuditLabel). \($0.evidenceSummary)" } ?? "Insufficient evaluation evidence.",
            unresolvedItems: unresolved,
            stoppingReason: session.stoppingReason?.rawValue ?? session.executionPhase.rawValue,
            totalTimeSeconds: totalSecs,
            totalCostUSD: totalCost,
            nextRecommendedAction: unresolved.isEmpty ? "Ready for authorized commit/release." : "Resolve \(unresolved.count) remaining verified issue(s)."
        )
    }

    public static func exportReports(
        session: PromptEvolutionSessionState,
        toDirectory dir: URL,
        startingCommit: String = "HEAD",
        endingCommit: String = "HEAD"
    ) throws -> (htmlURL: URL, jsonURL: URL) {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let summary = buildSummary(from: session, startingCommit: startingCommit, endingCommit: endingCommit)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let jsonData = try enc.encode(session)
        let jsonURL = dir.appendingPathComponent("session-report.json")
        try jsonData.write(to: jsonURL, options: .atomic)

        let html = """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8" />
        <title>Fleet Prompt Evolution Report — \(session.sessionID)</title>
        <style>
          body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; margin: 32px; background: #0d1117; color: #e6edf3; }
          h1, h2 { color: #58a6ff; }
          table { border-collapse: collapse; width: 100%; margin: 16px 0; }
          th, td { border: 1px solid #30363d; padding: 8px 10px; text-align: left; font-size: 13px; }
          th { background: #161b22; }
        </style>
        </head>
        <body>
        <h1>Fleet Prompt Evolution &amp; Loop Observatory Report</h1>
        <p><b>Project:</b> \(session.projectID) · <b>Branch:</b> \(session.branchName) · <b>Workflow:</b> \(session.workflowType.rawValue) · <b>Created:</b> \(session.createdAtUTC)</p>
        <h2>10-Point Session Summary</h2>
        <ul>
          <li><b>1. Original Goal:</b> \(summary.originalGoal.prefix(160))</li>
          <li><b>2. Loops Occurred:</b> \(summary.loopsOccurred)</li>
          <li><b>3. Distinct Prompts Generated:</b> \(summary.distinctPromptsGenerated)</li>
          <li><b>4. Material Changes:</b> \(summary.materiallyChangedSummary)</li>
          <li><b>5. Implemented:</b> \(summary.implementedSummary)</li>
          <li><b>6. Independently Verified:</b> \(summary.independentlyVerifiedSummary)</li>
          <li><b>7. Unresolved:</b> \(summary.unresolvedItems.isEmpty ? "None" : summary.unresolvedItems.joined(separator: "; "))</li>
          <li><b>8. Stopping Reason:</b> \(summary.stoppingReason)</li>
          <li><b>9. Time &amp; Cost:</b> \(String(format: "%.2fs", summary.totalTimeSeconds)) · \(summary.totalCostUSD.map { String(format: "$%.4f", $0) } ?? "Not measured")</li>
          <li><b>10. Next Action:</b> \(summary.nextRecommendedAction)</li>
        </ul>
        <h2>Immutable Prompt Revisions</h2>
        <table>
          <thead><tr><th>Rev</th><th>Loop</th><th>State</th><th>Hash</th><th>Created UTC</th><th>Model</th><th>Change Summary</th></tr></thead>
          <tbody>
          \(session.revisions.map { "<tr><td>R\($0.revisionNumber)</td><td>L\($0.loopIndex)</td><td>\($0.visualState.rawValue)</td><td><code>\($0.promptHash.prefix(12))</code></td><td>\($0.createdAt)</td><td>\($0.createdByModel) @ \($0.workerID)</td><td>\($0.changeSummary)</td></tr>" }.joined(separator: "\n"))
          </tbody>
        </table>
        </body>
        </html>
        """
        let htmlURL = dir.appendingPathComponent("index.html")
        try html.write(to: htmlURL, atomically: true, encoding: .utf8)
        return (htmlURL, jsonURL)
    }
}
