import Foundation

// MARK: - 1. Learning Scopes, Event Schema & Governance

public enum LearningMemoryScope: String, Codable, Sendable, CaseIterable, Hashable {
    case personal = "personal"
    case project = "project"
    case global = "global"
}

public enum FleetLearningEventType: String, Codable, Sendable, CaseIterable, Hashable {
    case appStarted = "app.started"
    case appCrashed = "app.crashed"
    case projectSwitched = "project.switched"
    case promptCreated = "prompt.created"
    case promptAccepted = "prompt.accepted"
    case promptRejected = "prompt.rejected"
    case promptEdited = "prompt.edited"
    case loopStarted = "loop.started"
    case loopCompleted = "loop.completed"
    case loopFailed = "loop.failed"
    case modelSelected = "model.selected"
    case modelFailed = "model.failed"
    case agentCompleted = "agent.completed"
    case agentTimedOut = "agent.timed_out"
    case machineUnavailable = "machine.unavailable"
    case auditCompleted = "audit.completed"
    case findingResolved = "finding.resolved"
    case testCompleted = "test.completed"
    case gitCommitCompleted = "git.commit.completed"
    case gitMergeFailed = "git.merge.failed"
    case deploymentCompleted = "deployment.completed"
    case userFeedback = "user.feedback"

    public var defaultScope: LearningMemoryScope {
        switch self {
        case .appStarted, .appCrashed, .projectSwitched, .modelSelected, .userFeedback:
            return .personal
        case .promptCreated, .promptAccepted, .promptRejected, .promptEdited,
             .loopStarted, .loopCompleted, .loopFailed, .modelFailed,
             .agentCompleted, .agentTimedOut, .machineUnavailable, .auditCompleted,
             .findingResolved, .testCompleted, .gitCommitCompleted, .gitMergeFailed,
             .deploymentCompleted:
            return .project
        }
    }
}

/// Versioned local application event schema (v1). Never uploaded verbatim to cloud telemetry.
public struct FleetLearningApplicationEvent: Codable, Sendable, Equatable, Identifiable {
    public var id: String { eventID }
    public var schemaVersion: Int
    public var eventID: String
    public var eventType: FleetLearningEventType
    public var timestampUTC: String
    public var scope: LearningMemoryScope
    public var userID: String
    public var projectID: String
    public var sessionID: String
    public var runID: String
    public var correlationID: String
    public var applicationVersion: String
    public var model: String?
    public var machine: String?
    public var durationMS: Int
    public var outcome: String
    public var metadata: [String: String]
    public var isHistorical: Bool

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case eventID = "event_id"
        case eventType = "event_type"
        case timestampUTC = "timestamp_utc"
        case scope
        case userID = "user_id"
        case projectID = "project_id"
        case sessionID = "session_id"
        case runID = "run_id"
        case correlationID = "correlation_id"
        case applicationVersion = "application_version"
        case model
        case machine
        case durationMS = "duration_ms"
        case outcome
        case metadata
        case isHistorical = "is_historical"
    }

    public init(
        schemaVersion: Int = 1,
        eventID: String = UUID().uuidString,
        eventType: FleetLearningEventType,
        timestampUTC: String = ExactTimestampFormatter.utcISO8601(),
        scope: LearningMemoryScope? = nil,
        userID: String,
        projectID: String,
        sessionID: String,
        runID: String = UUID().uuidString,
        correlationID: String = UUID().uuidString,
        applicationVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.5.0",
        model: String? = nil,
        machine: String? = nil,
        durationMS: Int = 0,
        outcome: String = "success",
        metadata: [String: String] = [:],
        isHistorical: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.eventID = eventID
        self.eventType = eventType
        self.timestampUTC = timestampUTC
        self.scope = scope ?? eventType.defaultScope
        self.userID = userID
        self.projectID = projectID
        self.sessionID = sessionID
        self.runID = runID
        self.correlationID = correlationID
        self.applicationVersion = applicationVersion
        self.model = model
        self.machine = machine
        self.durationMS = max(0, durationMS)
        self.outcome = outcome
        self.metadata = Self.redactLocalMetadata(metadata)
        self.isHistorical = isHistorical
    }

    private static func redactLocalMetadata(_ raw: [String: String]) -> [String: String] {
        let sensitiveKeys = ["token", "secret", "password", "api_key", "apikey", "credential", "authorization"]
        var out: [String: String] = [:]
        for (k, v) in raw {
            let lk = k.lowercased()
            if sensitiveKeys.contains(where: lk.contains)
                || v.contains("sk-")
                || v.contains("ghp_")
                || v.range(of: #"AKIA[0-9A-Z]{16}"#, options: .regularExpression) != nil {
                out[k] = "[REDACTED]"
            } else {
                out[k] = String(v.prefix(240))
            }
        }
        return out
    }
}

// MARK: - 2. Restrictive Cloud Telemetry Schema & Privacy Sanitizer

/// Strictly allowlisted cloud upload schema. Contains zero prompts, source code, repo names, paths, emails, or IPs.
public struct CloudTelemetryEventRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String { eventID }
    public var schemaVersion: Int
    public var eventID: String
    public var installationPseudonymID: String
    public var eventType: String
    public var timestampUTC: String
    public var applicationVersion: String
    public var osCategory: String
    public var hardwareClass: String
    public var modelCategory: String
    public var workflowCategory: String
    public var durationMS: Int
    public var outcome: String
    public var structuredErrorCode: String?
    public var qualityDeltaBucket: String?

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case eventID = "event_id"
        case installationPseudonymID = "installation_pseudonym_id"
        case eventType = "event_type"
        case timestampUTC = "timestamp_utc"
        case applicationVersion = "application_version"
        case osCategory = "os_category"
        case hardwareClass = "hardware_class"
        case modelCategory = "model_category"
        case workflowCategory = "workflow_category"
        case durationMS = "duration_ms"
        case outcome
        case structuredErrorCode = "structured_error_code"
        case qualityDeltaBucket = "quality_delta_bucket"
    }
}

public enum GlobalTelemetryPrivacySanitizer {
    private static let allowedOutcomes: Set<String> = ["success", "failure", "timeout", "abandoned", "rejected", "accepted", "cancelled", "recovered"]
    private static let allowedErrorCodes: Set<String> = [
        "ERR_TIMEOUT", "ERR_MEMORY_PRESSURE", "ERR_NETWORK_UNREACHABLE", "ERR_MODEL_UNAVAILABLE",
        "ERR_AUTH_EXPIRED", "ERR_GIT_CONFLICT", "ERR_TEST_FAILED", "ERR_VALIDATION_FAILED", "ERR_CRASH_DETECTED"
    ]

    public static func sanitize(
        localEvent: FleetLearningApplicationEvent,
        installationPseudonymID: String
    ) -> CloudTelemetryEventRecord {
        let modelCat = categorizeModel(localEvent.model)
        let hwClass = categorizeHardware(localEvent.machine)
        let wfCat = categorizeWorkflow(localEvent.eventType, metadata: localEvent.metadata)
        let safeOutcome = allowedOutcomes.contains(localEvent.outcome.lowercased()) ? localEvent.outcome.lowercased() : "other"
        let errCode = localEvent.metadata["error_code"].flatMap { allowedErrorCodes.contains($0) ? $0 : "ERR_OTHER" }
        let deltaBucket = localEvent.metadata["quality_delta"].flatMap { Double($0) }.map { delta -> String in
            if delta >= 5.0 { return "+5_or_more" }
            if delta > 0.0 { return "0_to_+5" }
            if delta == 0.0 { return "0" }
            return "negative"
        }

        return CloudTelemetryEventRecord(
            schemaVersion: 1,
            eventID: localEvent.eventID,
            installationPseudonymID: installationPseudonymID,
            eventType: localEvent.eventType.rawValue,
            timestampUTC: localEvent.timestampUTC,
            applicationVersion: localEvent.applicationVersion,
            osCategory: "macOS",
            hardwareClass: hwClass,
            modelCategory: modelCat,
            workflowCategory: wfCat,
            durationMS: localEvent.durationMS,
            outcome: safeOutcome,
            structuredErrorCode: errCode,
            qualityDeltaBucket: deltaBucket
        )
    }

    /// Secret & PII scanner verifying that serialized cloud payloads contain zero private data.
    public static func containsForbiddenPrivateData(_ jsonString: String) -> Bool {
        let patterns = [
            #"/Users/"#, #"/home/"#, #"C:\\Users\\"#,
            #"sk-[A-Za-z0-9_-]{8,}"#, #"ghp_[A-Za-z0-9]{16,}"#, #"AKIA[0-9A-Z]{16}"#,
            #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
            #"\b192\.168\.\d+\.\d+\b"#, #"\b100\.\d+\.\d+\.\d+\b"#,
            #"prompt_text"#, #"source_code"#, #"repository_url"#, #"stack_trace"#
        ]
        for p in patterns {
            if jsonString.range(of: p, options: .regularExpression) != nil {
                return true
            }
        }
        return false
    }

    private static func categorizeModel(_ model: String?) -> String {
        guard let m = model?.lowercased(), !m.isEmpty else { return "none" }
        if m.contains("qwen") { return "qwen_family" }
        if m.contains("claude") { return "claude_family" }
        if m.contains("gemini") { return "gemini_family" }
        if m.contains("gpt") || m.contains("codex") { return "openai_family" }
        return "other_model"
    }

    private static func categorizeHardware(_ machine: String?) -> String {
        guard let m = machine?.lowercased(), !m.isEmpty else { return "unspecified" }
        if m.contains("dgx") || m.contains("gb10") || m.contains("gx10") { return "grace_blackwell_128gb" }
        if m.contains("jetson") { return "jetson_thor" }
        if m.contains("studio") || m.contains("mac") { return "apple_silicon" }
        if m.contains("rtx") || m.contains("legion") { return "nvidia_rtx" }
        return "other_node"
    }

    private static func categorizeWorkflow(_ eventType: FleetLearningEventType, metadata: [String: String]) -> String {
        if let wf = metadata["workflow"], ["audit", "review", "implementation", "git", "benchmark", "prompt"].contains(wf) {
            return wf
        }
        switch eventType {
        case .auditCompleted, .findingResolved: return "audit"
        case .promptCreated, .promptAccepted, .promptRejected, .promptEdited: return "prompt"
        case .gitCommitCompleted, .gitMergeFailed, .deploymentCompleted: return "git"
        case .loopStarted, .loopCompleted, .loopFailed: return "loop"
        default: return "general"
        }
    }
}

// MARK: - 3. Continuous Learning Lifecycle & 8-State Lessons

public enum LearnedLessonLifecycleStatus: String, Codable, Sendable, CaseIterable, Hashable {
    case observed = "Observed"
    case candidate = "Candidate"
    case validated = "Validated"
    case applied = "Applied"
    case effective = "Effective"
    case ineffective = "Ineffective"
    case invalidated = "Invalidated"
    case archived = "Archived"
}

public struct UnifiedLearnedLesson: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var scope: LearningMemoryScope
    public var projectID: String?
    public var title: String
    public var description: String
    public var category: String
    public var isExplicitPreference: Bool
    public var supportingEvidence: [String]
    public var supportingEventIDs: [String]
    public var evidenceCount: Int
    public var confidence: Double
    public var createdAt: Date
    public var lastValidatedAt: Date
    public var applicableConditions: [String]
    public var contradictoryEvidence: [String]
    public var measuredOutcomes: [String]
    public var positiveOutcomeCount: Int
    public var regressionCount: Int
    public var status: LearnedLessonLifecycleStatus
    public var revalidationPolicyDays: Int
    public var recommendedAction: String
}

// MARK: - 4. Personal & Project Memory Models

public struct PersonalUserIntelligenceProfile: Codable, Sendable, Equatable {
    public var schemaVersion: Int = 1
    public var userID: String
    public var createdAt: Date
    public var updatedAt: Date
    public var explicitPreferences: [String: String]
    public var inferredPreferences: [String: String]
    public var modelUsageCounts: [String: Int]
    public var machineUsageCounts: [String: Int]
    public var commandUsageCounts: [String: Int]
    public var patternUsageCounts: [String: Int]
    public var projectSelectionCounts: [String: Int]
    public var promptAcceptedCount: Int
    public var promptRejectedCount: Int
    public var promptEditedCount: Int
    public var totalFeedbackCount: Int

    public init(userID: String = UUID().uuidString, now: Date = Date()) {
        self.userID = userID
        self.createdAt = now
        self.updatedAt = now
        self.explicitPreferences = [:]
        self.inferredPreferences = [:]
        self.modelUsageCounts = [:]
        self.machineUsageCounts = [:]
        self.commandUsageCounts = [:]
        self.patternUsageCounts = [:]
        self.projectSelectionCounts = [:]
        self.promptAcceptedCount = 0
        self.promptRejectedCount = 0
        self.promptEditedCount = 0
        self.totalFeedbackCount = 0
    }

    /// Explicit user settings always take precedence over inferred preferences.
    public func effectivePreference(forKey key: String) -> (value: String, isExplicit: Bool)? {
        if let exp = explicitPreferences[key], !exp.isEmpty {
            return (exp, true)
        }
        if let inf = inferredPreferences[key], !inf.isEmpty {
            return (inf, false)
        }
        return nil
    }
}

public struct ProjectQualityPoint: Codable, Sendable, Equatable, Identifiable {
    public var id: String { runID }
    public var runID: String
    public var timestamp: Date
    public var branch: String
    public var commitSHA: String
    public var qualityScore: Double
}

public struct ProjectIntelligenceMemoryRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String { projectID }
    public var projectID: String
    public var repositoryIdentity: String
    public var latestBranch: String
    public var latestCommitSHA: String
    public var updatedAt: Date
    public var architectureDecisions: [String]
    public var qualityHistory: [ProjectQualityPoint]
    public var repeatedFailureCounts: [String: Int]
    public var successfulPatterns: [String: Int]
    public var failedApproaches: [String: Int]
    public var resolvedDefectsCount: Int
    public var modelSuccessCounts: [String: Int]
    public var modelFailureCounts: [String: Int]
    public var regressionCount: Int
    public var promptRevisionCount: Int
    public var releaseOutcomes: [String]

    public init(projectID: String, repositoryIdentity: String, branch: String = "main", commitSHA: String = "HEAD", now: Date = Date()) {
        self.projectID = projectID
        self.repositoryIdentity = repositoryIdentity
        self.latestBranch = branch
        self.latestCommitSHA = commitSHA
        self.updatedAt = now
        self.architectureDecisions = []
        self.qualityHistory = []
        self.repeatedFailureCounts = [:]
        self.successfulPatterns = [:]
        self.failedApproaches = [:]
        self.resolvedDefectsCount = 0
        self.modelSuccessCounts = [:]
        self.modelFailureCounts = [:]
        self.regressionCount = 0
        self.promptRevisionCount = 0
        self.releaseOutcomes = []
    }
}

// MARK: - 5. Governance Settings, Global Intelligence & Dashboard

public struct LearningGovernanceSettings: Codable, Sendable, Equatable {
    public var governanceMode: BehavioralGovernanceMode = .observeOnly
    public var localBehavioralLearningEnabled: Bool = true
    public var projectLearningEnabled: Bool = true
    public var globalTelemetryOptIn: Bool = false
    public var downloadValidatedGlobalIntelligence: Bool = true
    public var localRetentionDays: Int = 90
    public var installationPseudonymID: String = UUID().uuidString
    public var deletedLessonTombstones: Set<String> = []
    public var deletedProjectTombstones: Set<String> = []
    public var personalResetAt: Date? = nil
    public var cloudResetAt: Date? = nil
    public var lastConsolidationAt: Date? = nil
    public var lastCloudSyncAt: Date? = nil

    public init() {}
}

public struct GlobalIntelligenceInsight: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var category: String
    public var title: String
    public var recommendation: String
    public var provenance: String
    public var sampleSize: Int
    public var minAggregationThreshold: Int
    public var version: String
    public var applicability: String
    public var updatedAt: Date
    public var isLocallyVerifiedProjectFinding: Bool = false
}

public struct GlobalDeveloperDashboardReport: Codable, Sendable, Equatable {
    public var generatedAt: Date
    public var consentingInstallationsDAU: Int
    public var consentingInstallationsWAU: Int
    public var consentingInstallationsMAU: Int
    public var totalAcceptedEvents: Int
    public var featureAdoptionCounts: [String: Int]
    public var workflowCompletionRates: [String: Double]
    public var errorDistribution: [String: Int]
    public var modelReliabilityRates: [String: Double]
    public var hardwareFailureCounts: [String: Int]
    public var versionComparisonScores: [String: Double]
    public var prioritizedOpportunities: [String]
    public var samplingBiasNotice: String
}

public struct HistoricalMigrationSummary: Codable, Sendable, Equatable {
    public var migratedEventsCount: Int
    public var quarantinedAmbiguousCount: Int
    public var deduplicatedCount: Int
    public var migratedAt: Date
}

public struct LearningEffectivenessSummary: Codable, Sendable, Equatable {
    public var executionSuccessRate: Double?
    public var promptAcceptanceRate: Double?
    public var averageRetries: Double?
    public var meanTimeToSuccessSeconds: Double?
    public var recurringFailureReductionCount: Int
    public var qualityImprovementDelta: Double?
    public var totalTokensObserved: Int
    public var recommendationAcceptanceRate: Double?
    public var postLessonRegressionCount: Int
    public var baselineAvailable: Bool
}

public struct UnifiedLearningDashboardSnapshot: Codable, Sendable, Equatable {
    public var activeProjectID: String
    public var activeProjectDisplayName: String
    public var settings: LearningGovernanceSettings
    public var totalObservedEvents: Int
    public var eventsRecordedToday: Int
    public var personalLessonsCount: Int
    public var projectLessonsCount: Int
    public var validatedLessonsCount: Int
    public var appliedOptimizationsCount: Int
    public var invalidatedLessonsCount: Int
    public var lastEventTimestamp: Date?
    public var lastConsolidationTimestamp: Date?
    public var localDatabaseStatus: String
    public var globalSyncStatus: String
    public var pendingUploadCount: Int
    public var personalProfile: PersonalUserIntelligenceProfile
    public var projectMemory: ProjectIntelligenceMemoryRecord
    public var personalLessons: [UnifiedLearnedLesson]
    public var projectLessons: [UnifiedLearnedLesson]
    public var globalInsights: [GlobalIntelligenceInsight]
    public var timelineEvents: [FleetLearningApplicationEvent]
    public var effectiveness: LearningEffectivenessSummary
    public var migrationSummary: HistoricalMigrationSummary?
    public var quarantinedHistoricalRecordsCount: Int
    public var pendingCloudPreview: [CloudTelemetryEventRecord]
}

// MARK: - 6. Global Intelligence Service (Offline Queue, Idempotency & Admin Access)

public actor GlobalFleetIntelligenceService {
    private var pendingQueue: [CloudTelemetryEventRecord] = []
    private var acceptedCloudEventsByID: [String: CloudTelemetryEventRecord] = [:]
    private var revokedInstallationIDs: Set<String> = []
    private var retryAttempts: Int = 0
    private var lastSyncError: String? = nil

    public init() {}

    public func enqueueIfOptedIn(
        localEvent: FleetLearningApplicationEvent,
        settings: LearningGovernanceSettings
    ) -> Bool {
        guard settings.globalTelemetryOptIn, !localEvent.isHistorical else { return false }
        guard !settings.deletedLessonTombstones.contains(localEvent.eventID) else { return false }
        let sanitized = GlobalTelemetryPrivacySanitizer.sanitize(
            localEvent: localEvent,
            installationPseudonymID: settings.installationPseudonymID
        )
        if let data = try? JSONEncoder().encode(sanitized),
           let json = String(data: data, encoding: .utf8),
           GlobalTelemetryPrivacySanitizer.containsForbiddenPrivateData(json) {
            return false
        }
        guard !pendingQueue.contains(where: { $0.eventID == sanitized.eventID }),
              acceptedCloudEventsByID[sanitized.eventID] == nil else {
            return false
        }
        pendingQueue.append(sanitized)
        return true
    }

    public func pendingEvents() -> [CloudTelemetryEventRecord] {
        pendingQueue
    }

    public func clearPendingQueue() {
        pendingQueue.removeAll()
    }

    /// Idempotent batch ingestion (retried uploads never create duplicate cloud events).
    public func flushBatch(
        settings: LearningGovernanceSettings,
        simulateCloudOutage: Bool = false
    ) -> (acceptedCount: Int, remainingPending: Int, error: String?) {
        guard settings.globalTelemetryOptIn else {
            return (0, pendingQueue.count, nil)
        }
        if simulateCloudOutage {
            retryAttempts += 1
            lastSyncError = "Cloud endpoint unreachable (buffered locally; retry #\(retryAttempts))"
            return (0, pendingQueue.count, lastSyncError)
        }
        var accepted = 0
        for ev in pendingQueue {
            if acceptedCloudEventsByID[ev.eventID] == nil {
                acceptedCloudEventsByID[ev.eventID] = ev
                accepted += 1
            }
        }
        pendingQueue.removeAll()
        retryAttempts = 0
        lastSyncError = nil
        return (accepted, 0, nil)
    }

    public func deleteInstallationTelemetry(installationPseudonymID: String) -> Int {
        pendingQueue.removeAll { $0.installationPseudonymID == installationPseudonymID }
        let before = acceptedCloudEventsByID.count
        acceptedCloudEventsByID = acceptedCloudEventsByID.filter { $0.value.installationPseudonymID != installationPseudonymID }
        revokedInstallationIDs.insert(installationPseudonymID)
        return before - acceptedCloudEventsByID.count
    }

    public func validatedGlobalInsights(enabled: Bool, minThreshold: Int = 5) -> [GlobalIntelligenceInsight] {
        guard enabled else { return [] }
        let events = Array(acceptedCloudEventsByID.values)
        var out: [GlobalIntelligenceInsight] = []
        let byModel = Dictionary(grouping: events.filter { $0.modelCategory != "none" }, by: \.modelCategory)
        for (modelCat, list) in byModel.sorted(by: { $0.key < $1.key }) where list.count >= minThreshold {
            let successes = list.filter { $0.outcome == "success" }.count
            let rate = Double(successes) / Double(list.count) * 100.0
            out.append(GlobalIntelligenceInsight(
                id: "global-model-\(modelCat)",
                category: "Model Reliability",
                title: "\(modelCat) reliability across consenting installations",
                recommendation: String(format: "%.0f%% observed completion rate across %d runs.", rate, list.count),
                provenance: "Global Fleet Intelligence (k >= \(minThreshold) installations)",
                sampleSize: list.count,
                minAggregationThreshold: minThreshold,
                version: "v1",
                applicability: "Opt-in global aggregate (not a locally verified project finding)",
                updatedAt: Date()
            ))
        }
        return out
    }

    public func developerDashboard(adminToken: String?, expectedAdminToken: String = "fleet-dev-admin") throws(FleetError) -> GlobalDeveloperDashboardReport {
        guard let adminToken, !adminToken.isEmpty, adminToken == expectedAdminToken else {
            throw FleetError("Unauthorized: valid Cloudflare Access / admin token required.")
        }
        let events = Array(acceptedCloudEventsByID.values)
        let installs = Set(events.map(\.installationPseudonymID)).count
        var features: [String: Int] = [:]
        var errors: [String: Int] = [:]
        var hwFailures: [String: Int] = [:]
        var modelOutcomes: [String: (ok: Int, total: Int)] = [:]
        var wfOutcomes: [String: (ok: Int, total: Int)] = [:]
        var verScores: [String: (ok: Int, total: Int)] = [:]

        for ev in events {
            features[ev.eventType, default: 0] += 1
            if let ec = ev.structuredErrorCode { errors[ec, default: 0] += 1 }
            if ev.outcome == "failure" || ev.outcome == "timeout" {
                hwFailures[ev.hardwareClass, default: 0] += 1
            }
            if ev.modelCategory != "none" {
                var cur = modelOutcomes[ev.modelCategory] ?? (0, 0)
                cur.total += 1
                if ev.outcome == "success" { cur.ok += 1 }
                modelOutcomes[ev.modelCategory] = cur
            }
            var wcur = wfOutcomes[ev.workflowCategory] ?? (0, 0)
            wcur.total += 1
            if ev.outcome == "success" { wcur.ok += 1 }
            wfOutcomes[ev.workflowCategory] = wcur

            var vcur = verScores[ev.applicationVersion] ?? (0, 0)
            vcur.total += 1
            if ev.outcome == "success" { vcur.ok += 1 }
            verScores[ev.applicationVersion] = vcur
        }

        let modelRel = modelOutcomes.mapValues { Double($0.ok) / Double(max(1, $0.total)) * 100.0 }
        let wfRates = wfOutcomes.mapValues { Double($0.ok) / Double(max(1, $0.total)) * 100.0 }
        let verRates = verScores.mapValues { Double($0.ok) / Double(max(1, $0.total)) * 100.0 }

        var opps: [String] = []
        if let worstErr = errors.max(by: { $0.value < $1.value }) {
            opps.append("Address top global error '\(worstErr.key)' (\(worstErr.value) occurrences).")
        }
        if let worstHW = hwFailures.max(by: { $0.value < $1.value }) {
            opps.append("Investigate failures on hardware class '\(worstHW.key)' (\(worstHW.value) failures).")
        }

        return GlobalDeveloperDashboardReport(
            generatedAt: Date(),
            consentingInstallationsDAU: installs,
            consentingInstallationsWAU: installs,
            consentingInstallationsMAU: installs,
            totalAcceptedEvents: events.count,
            featureAdoptionCounts: features,
            workflowCompletionRates: wfRates,
            errorDistribution: errors,
            modelReliabilityRates: modelRel,
            hardwareFailureCounts: hwFailures,
            versionComparisonScores: verRates,
            prioritizedOpportunities: opps,
            samplingBiasNotice: events.count < 5
                ? "Insufficient sample size (<5 events) and opt-in sampling bias apply."
                : "Opt-in sampling bias applies; metrics represent consenting installations only."
        )
    }
}

// MARK: - 7. Main Persistent Learning & Global Intelligence Engine

public actor PersistentLearningAndGlobalIntelligenceEngine {
    private let storage: FleetStorage
    private let learningDirectory: URL
    private let sessionID: String = UUID().uuidString
    private let globalService = GlobalFleetIntelligenceService()

    private var settings: LearningGovernanceSettings
    private var personalProfile: PersonalUserIntelligenceProfile
    private var events: [FleetLearningApplicationEvent] = []
    private var eventIDs: Set<String> = []
    private var lessons: [String: UnifiedLearnedLesson] = [:]
    private var projectMemories: [String: ProjectIntelligenceMemoryRecord] = [:]
    private var quarantinedHistoricalIDs: [String] = []
    private var migrationSummary: HistoricalMigrationSummary?

    private let maxStoredEvents = 5000

    public init(
        storage: FleetStorage = FleetStorage.inMemoryOrFallback(),
        learningDirectory: URL? = nil
    ) {
        self.storage = storage
        self.learningDirectory = learningDirectory ?? Self.defaultLearningDirectory(for: storage)
        try? FileManager.default.createDirectory(at: self.learningDirectory, withIntermediateDirectories: true)

        let settingsURL = self.learningDirectory.appendingPathComponent("settings.json")
        if let data = try? Data(contentsOf: settingsURL),
           let loaded = try? JSONDecoder().decode(LearningGovernanceSettings.self, from: data) {
            self.settings = loaded
        } else if let dbSettings = try? storage.load(LearningGovernanceSettings.self, namespace: "learning_v2_settings", id: "active") {
            self.settings = dbSettings
        } else {
            self.settings = LearningGovernanceSettings()
        }

        let profileURL = self.learningDirectory.appendingPathComponent("user-profile.json")
        if let data = try? Data(contentsOf: profileURL),
           let loaded = try? JSONDecoder().decode(PersonalUserIntelligenceProfile.self, from: data) {
            self.personalProfile = loaded
        } else if let dbProfile = try? storage.load(PersonalUserIntelligenceProfile.self, namespace: "learning_v2_profile", id: "active") {
            self.personalProfile = dbProfile
        } else {
            self.personalProfile = PersonalUserIntelligenceProfile()
        }

        let loadedEvents = (try? storage.loadAll(FleetLearningApplicationEvent.self, namespace: "learning_v2_events")) ?? []
        let lessonTombstones = self.settings.deletedLessonTombstones
        let projTombstones = self.settings.deletedProjectTombstones
        let activeEvents = loadedEvents.filter { !lessonTombstones.contains($0.eventID) }
            .sorted { $0.timestampUTC < $1.timestampUTC }
        self.events = activeEvents
        self.eventIDs = Set(activeEvents.map(\.eventID))

        let loadedLessons = (try? storage.loadAll(UnifiedLearnedLesson.self, namespace: "learning_v2_lessons")) ?? []
        for l in loadedLessons where !lessonTombstones.contains(l.id) {
            self.lessons[l.id] = l
        }

        let loadedProjects = (try? storage.loadAll(ProjectIntelligenceMemoryRecord.self, namespace: "learning_v2_projects")) ?? []
        for p in loadedProjects where !projTombstones.contains(p.projectID) {
            self.projectMemories[p.projectID] = p
        }
    }

    public static func defaultLearningDirectory(for storage: FleetStorage) -> URL {
        switch storage.location {
        case .directory(let dir):
            return dir.appendingPathComponent("learning", isDirectory: true)
        case .inMemory:
            return FileManager.default.temporaryDirectory.appendingPathComponent("fleet-learning-mem-\(UUID().uuidString.prefix(8))", isDirectory: true)
        }
    }

    public func currentSettings() -> LearningGovernanceSettings { settings }
    public func currentProfile() -> PersonalUserIntelligenceProfile { personalProfile }
    public func globalIntelligenceService() -> GlobalFleetIntelligenceService { globalService }

    public func canonicalProjectID(for projectPathOrID: String) -> String {
        if projectPathOrID.isEmpty { return "global" }
        if projectPathOrID.hasPrefix("proj-") { return projectPathOrID }
        if let resolved = try? CanonicalProjectResolver.resolve(path: projectPathOrID) {
            return resolved.projectID
        }
        return "proj-\(CanonicalProjectResolver.sha256Hex(projectPathOrID).prefix(12))"
    }

    // MARK: - Settings & Explicit Preferences

    public func updateGovernanceMode(_ mode: BehavioralGovernanceMode) {
        settings.governanceMode = mode
        persistSettingsAndProfile()
    }

    public func setLocalBehavioralLearningEnabled(_ enabled: Bool) {
        settings.localBehavioralLearningEnabled = enabled
        persistSettingsAndProfile()
    }

    public func setProjectLearningEnabled(_ enabled: Bool) {
        settings.projectLearningEnabled = enabled
        persistSettingsAndProfile()
    }

    public func setGlobalTelemetryOptIn(_ enabled: Bool) async {
        settings.globalTelemetryOptIn = enabled
        if !enabled {
            await globalService.clearPendingQueue()
        }
        persistSettingsAndProfile()
    }

    public func setDownloadGlobalIntelligence(_ enabled: Bool) {
        settings.downloadValidatedGlobalIntelligence = enabled
        persistSettingsAndProfile()
    }

    public func setLocalRetentionDays(_ days: Int) {
        settings.localRetentionDays = max(1, days)
        pruneExpiredEvents()
        persistSettingsAndProfile()
    }

    public func setExplicitPreference(key: String, value: String) {
        personalProfile.explicitPreferences[key] = value
        personalProfile.updatedAt = Date()
        persistSettingsAndProfile()
    }

    // MARK: - Event Collection & Continuous Lifecycle

    @discardableResult
    public func recordEvent(
        type: FleetLearningEventType,
        projectPathOrID: String,
        scope: LearningMemoryScope? = nil,
        runID: String = UUID().uuidString,
        correlationID: String = UUID().uuidString,
        model: String? = nil,
        machine: String? = nil,
        durationMS: Int = 0,
        outcome: String = "success",
        metadata: [String: String] = [:],
        isHistorical: Bool = false
    ) async -> FleetLearningApplicationEvent? {
        guard settings.governanceMode != .disabled else { return nil }
        let resolvedScope = scope ?? type.defaultScope
        if resolvedScope == .personal && !settings.localBehavioralLearningEnabled { return nil }
        if resolvedScope == .project && !settings.projectLearningEnabled { return nil }

        let projectID = canonicalProjectID(for: projectPathOrID)
        let event = FleetLearningApplicationEvent(
            eventType: type,
            scope: resolvedScope,
            userID: personalProfile.userID,
            projectID: projectID,
            sessionID: sessionID,
            runID: runID,
            correlationID: correlationID,
            model: model,
            machine: machine,
            durationMS: durationMS,
            outcome: outcome,
            metadata: metadata,
            isHistorical: isHistorical
        )
        guard !eventIDs.contains(event.eventID), !settings.deletedLessonTombstones.contains(event.eventID) else {
            return nil
        }

        eventIDs.insert(event.eventID)
        events.append(event)
        if events.count > maxStoredEvents {
            let excess = events.count - maxStoredEvents
            let removed = Array(events.prefix(excess))
            events.removeFirst(excess)
            for r in removed { eventIDs.remove(r.eventID) }
        }
        try? storage.save(event, namespace: "learning_v2_events", id: event.eventID)

        updatePersonalAndProjectState(from: event, rawPath: projectPathOrID)
        consolidateLessons(triggeredBy: event)

        if settings.globalTelemetryOptIn && !isHistorical {
            _ = await globalService.enqueueIfOptedIn(localEvent: event, settings: settings)
        }

        persistSettingsAndProfile()
        return event
    }

    private func updatePersonalAndProjectState(from event: FleetLearningApplicationEvent, rawPath: String) {
        let now = Date()
        if settings.localBehavioralLearningEnabled {
            personalProfile.updatedAt = now
            personalProfile.commandUsageCounts[event.eventType.rawValue, default: 0] += 1
            if let model = event.model, !model.isEmpty {
                personalProfile.modelUsageCounts[model, default: 0] += 1
                if personalProfile.explicitPreferences["preferred_model"] == nil,
                   let topModel = personalProfile.modelUsageCounts.max(by: { $0.value < $1.value })?.key {
                    personalProfile.inferredPreferences["preferred_model"] = topModel
                }
            }
            if let machine = event.machine, !machine.isEmpty {
                personalProfile.machineUsageCounts[machine, default: 0] += 1
                if personalProfile.explicitPreferences["preferred_machine"] == nil,
                   let topMachine = personalProfile.machineUsageCounts.max(by: { $0.value < $1.value })?.key {
                    personalProfile.inferredPreferences["preferred_machine"] = topMachine
                }
            }
            if let pattern = event.metadata["pattern"], !pattern.isEmpty {
                personalProfile.patternUsageCounts[pattern, default: 0] += 1
            }
            if event.eventType == .projectSwitched {
                personalProfile.projectSelectionCounts[event.projectID, default: 0] += 1
            }
            if event.eventType == .promptAccepted { personalProfile.promptAcceptedCount += 1 }
            if event.eventType == .promptRejected { personalProfile.promptRejectedCount += 1 }
            if event.eventType == .promptEdited { personalProfile.promptEditedCount += 1 }
            if event.eventType == .userFeedback { personalProfile.totalFeedbackCount += 1 }
        }

        if settings.projectLearningEnabled && event.projectID != "global" {
            var proj = projectMemories[event.projectID] ?? ProjectIntelligenceMemoryRecord(
                projectID: event.projectID,
                repositoryIdentity: rawPath,
                branch: event.metadata["branch"] ?? "main",
                commitSHA: event.metadata["commit_sha"] ?? "HEAD",
                now: now
            )
            proj.updatedAt = now
            if let br = event.metadata["branch"], !br.isEmpty { proj.latestBranch = br }
            if let sha = event.metadata["commit_sha"], !sha.isEmpty { proj.latestCommitSHA = sha }

            switch event.eventType {
            case .auditCompleted:
                if let scoreStr = event.metadata["quality_score"], let score = Double(scoreStr) {
                    if let prev = proj.qualityHistory.last?.qualityScore, score < prev - 1.0 {
                        proj.regressionCount += 1
                    }
                    proj.qualityHistory.append(ProjectQualityPoint(
                        runID: event.runID,
                        timestamp: now,
                        branch: proj.latestBranch,
                        commitSHA: proj.latestCommitSHA,
                        qualityScore: score
                    ))
                }
            case .findingResolved:
                proj.resolvedDefectsCount += 1
            case .promptEdited:
                proj.promptRevisionCount += 1
            case .modelFailed, .agentTimedOut, .loopFailed, .machineUnavailable, .gitMergeFailed:
                let key = event.metadata["error_code"] ?? event.eventType.rawValue
                proj.repeatedFailureCounts[key, default: 0] += 1
                if let m = event.model, !m.isEmpty {
                    proj.modelFailureCounts[m, default: 0] += 1
                }
                if let pat = event.metadata["pattern"] {
                    proj.failedApproaches[pat, default: 0] += 1
                }
            case .loopCompleted, .agentCompleted, .testCompleted, .gitCommitCompleted:
                if event.outcome == "success" {
                    if let m = event.model, !m.isEmpty {
                        proj.modelSuccessCounts[m, default: 0] += 1
                    }
                    if let pat = event.metadata["pattern"] {
                        proj.successfulPatterns[pat, default: 0] += 1
                    }
                }
            case .deploymentCompleted:
                proj.releaseOutcomes.append("\(event.outcome) (\(proj.latestBranch)@\(proj.latestCommitSHA.prefix(8)))")
            default:
                break
            }

            projectMemories[event.projectID] = proj
            try? storage.save(proj, namespace: "learning_v2_projects", id: proj.projectID)
        }
    }

    private func consolidateLessons(triggeredBy event: FleetLearningApplicationEvent) {
        let now = Date()
        settings.lastConsolidationAt = now

        // 1. Personal preference lesson: >= 2 uses of a model -> Candidate/Validated
        if let model = event.model, !model.isEmpty {
            let count = personalProfile.modelUsageCounts[model, default: 0]
            if count >= 2 {
                let lid = "personal-model-\(model)"
                if !settings.deletedLessonTombstones.contains(lid) {
                    var lesson = lessons[lid] ?? UnifiedLearnedLesson(
                        id: lid,
                        scope: .personal,
                        projectID: nil,
                        title: "Preferred model: \(model)",
                        description: "User repeatedly selects \(model) (\(count) observations).",
                        category: "model_preference",
                        isExplicitPreference: personalProfile.explicitPreferences["preferred_model"] == model,
                        supportingEvidence: [],
                        supportingEventIDs: [],
                        evidenceCount: 0,
                        confidence: 0.65,
                        createdAt: now,
                        lastValidatedAt: now,
                        applicableConditions: ["Personal model routing"],
                        contradictoryEvidence: [],
                        measuredOutcomes: [],
                        positiveOutcomeCount: 0,
                        regressionCount: 0,
                        status: .candidate,
                        revalidationPolicyDays: 30,
                        recommendedAction: "Default quick model selection to \(model)"
                    )
                    lesson.evidenceCount = count
                    lesson.lastValidatedAt = now
                    lesson.confidence = min(0.96, 0.55 + Double(count) * 0.08)
                    if !lesson.supportingEventIDs.contains(event.eventID) {
                        lesson.supportingEventIDs.append(event.eventID)
                        lesson.supportingEvidence.append("\(event.eventType.rawValue) with \(model) (\(event.outcome))")
                    }
                    if lesson.status == .observed || lesson.status == .candidate {
                        lesson.status = count >= 3 ? .validated : .candidate
                    }
                    if (settings.governanceMode == .applyLowRiskAutomatically || settings.governanceMode == .advancedSupervisedAdaptation) && lesson.status == .validated && personalProfile.explicitPreferences["preferred_model"] == nil {
                        lesson.status = .applied
                        personalProfile.inferredPreferences["preferred_model"] = model
                    }
                    lessons[lid] = lesson
                    try? storage.save(lesson, namespace: "learning_v2_lessons", id: lid)
                }
            }
        }

        // 2. Project reliability lesson: >= 2 failures/timeouts on same component/machine
        if event.projectID != "global" && (event.outcome == "failure" || event.outcome == "timeout" || event.eventType == .machineUnavailable) {
            let target = event.machine ?? event.model ?? event.eventType.rawValue
            let related = events.filter {
                $0.projectID == event.projectID &&
                ($0.outcome == "failure" || $0.outcome == "timeout" || $0.eventType == .machineUnavailable) &&
                (($0.machine ?? $0.model ?? $0.eventType.rawValue) == target)
            }
            if related.count >= 2 {
                let lid = "project-reliability-\(event.projectID)-\(target)"
                if !settings.deletedLessonTombstones.contains(lid) {
                    let lesson = UnifiedLearnedLesson(
                        id: lid,
                        scope: .project,
                        projectID: event.projectID,
                        title: "Repeated execution failure on \(target)",
                        description: "\(target) failed or timed out \(related.count) times in this project.",
                        category: "reliability",
                        isExplicitPreference: false,
                        supportingEvidence: related.suffix(5).map { "\($0.timestampUTC): \($0.eventType.rawValue) (\($0.outcome))" },
                        supportingEventIDs: related.map(\.eventID),
                        evidenceCount: related.count,
                        confidence: min(0.95, 0.60 + Double(related.count) * 0.07),
                        createdAt: lessons[lid]?.createdAt ?? now,
                        lastValidatedAt: now,
                        applicableConditions: ["Project \(event.projectID)", "Target \(target)"],
                        contradictoryEvidence: [],
                        measuredOutcomes: [],
                        positiveOutcomeCount: lessons[lid]?.positiveOutcomeCount ?? 0,
                        regressionCount: related.count,
                        status: related.count >= 3 ? .validated : .candidate,
                        revalidationPolicyDays: 14,
                        recommendedAction: "Route fallback away from \(target) or verify capacity before dispatch."
                    )
                    lessons[lid] = lesson
                    try? storage.save(lesson, namespace: "learning_v2_lessons", id: lid)
                }
            }
        }

        // 3. Project prompt correction lesson
        if event.projectID != "global" && (event.eventType == .promptRejected || event.eventType == .promptEdited) {
            let promptEdits = events.filter { $0.projectID == event.projectID && ($0.eventType == .promptRejected || $0.eventType == .promptEdited) }
            if promptEdits.count >= 2 {
                let lid = "project-prompt-refinement-\(event.projectID)"
                if !settings.deletedLessonTombstones.contains(lid) {
                    let lesson = UnifiedLearnedLesson(
                        id: lid,
                        scope: .project,
                        projectID: event.projectID,
                        title: "Prompt framing adjustments observed",
                        description: "User modified or rejected \(promptEdits.count) prompts in this project.",
                        category: "prompt_evolution",
                        isExplicitPreference: false,
                        supportingEvidence: promptEdits.suffix(4).map { "\($0.eventType.rawValue) at \($0.timestampUTC)" },
                        supportingEventIDs: promptEdits.map(\.eventID),
                        evidenceCount: promptEdits.count,
                        confidence: min(0.90, 0.55 + Double(promptEdits.count) * 0.08),
                        createdAt: lessons[lid]?.createdAt ?? now,
                        lastValidatedAt: now,
                        applicableConditions: ["Prompt Composer"],
                        contradictoryEvidence: [],
                        measuredOutcomes: [],
                        positiveOutcomeCount: 0,
                        regressionCount: 0,
                        status: .candidate,
                        revalidationPolicyDays: 30,
                        recommendedAction: "Include explicit repository constraints and acceptance criteria in generated prompts."
                    )
                    lessons[lid] = lesson
                    try? storage.save(lesson, namespace: "learning_v2_lessons", id: lid)
                }
            }
        }
    }

    // MARK: - Lesson Lifecycle Controls (Accept / Reject / Edit / Forget / Rollback)

    public func updateLessonStatus(lessonID: String, status: LearnedLessonLifecycleStatus) {
        guard var lesson = lessons[lessonID] else { return }
        lesson.status = status
        lesson.lastValidatedAt = Date()
        if status == .applied && lesson.scope == .personal && lesson.category == "model_preference" {
            if let model = lesson.title.split(separator: ":").last?.trimmingCharacters(in: .whitespaces),
               personalProfile.explicitPreferences["preferred_model"] == nil {
                personalProfile.inferredPreferences["preferred_model"] = model
            }
        }
        if status == .invalidated {
            personalProfile.inferredPreferences.removeValue(forKey: "preferred_model")
        }
        lessons[lessonID] = lesson
        try? storage.save(lesson, namespace: "learning_v2_lessons", id: lessonID)
        persistSettingsAndProfile()
    }

    public func deleteLesson(lessonID: String) {
        lessons.removeValue(forKey: lessonID)
        settings.deletedLessonTombstones.insert(lessonID)
        try? storage.delete(namespace: "learning_v2_lessons", id: lessonID)
        persistSettingsAndProfile()
    }

    // MARK: - Historical Migration (Section 13)

    @discardableResult
    public func migrateHistoricalDataIfNeeded() async -> HistoricalMigrationSummary {
        if let existing = migrationSummary { return existing }
        var migrated = 0
        var quarantined = 0
        var deduped = 0

        let legacyLessons = (try? storage.loadAll(BehavioralLessonRecord.self, namespace: "behavioral_lessons")) ?? []
        for l in legacyLessons {
            let evID = "hist-lesson-\(l.id.uuidString)"
            if eventIDs.contains(evID) {
                deduped += 1
                continue
            }
            guard !l.projectID.isEmpty, l.projectID != "unknown" else {
                quarantined += 1
                quarantinedHistoricalIDs.append(l.id.uuidString)
                continue
            }
            let pid = canonicalProjectID(for: l.projectID)
            let ev = FleetLearningApplicationEvent(
                eventID: evID,
                eventType: l.regressionCount > 0 ? .loopFailed : .loopCompleted,
                timestampUTC: ExactTimestampFormatter.utcISO8601(l.createdAt),
                scope: .project,
                userID: personalProfile.userID,
                projectID: pid,
                sessionID: "historical-migration",
                model: l.targetModelID ?? l.sourceModelID,
                outcome: l.regressionCount > 0 ? "failure" : "success",
                metadata: ["source": "behavioral_lessons"],
                isHistorical: true
            )
            if !settings.deletedLessonTombstones.contains(evID) {
                eventIDs.insert(evID)
                events.append(ev)
                try? storage.save(ev, namespace: "learning_v2_events", id: evID)
                migrated += 1
            }
        }

        let summary = HistoricalMigrationSummary(
            migratedEventsCount: migrated,
            quarantinedAmbiguousCount: quarantined,
            deduplicatedCount: deduped,
            migratedAt: Date()
        )
        migrationSummary = summary
        return summary
    }

    // MARK: - Reset & Export (Section 11)

    public func resetPersonalLearning() async {
        let removedEventIDs = events.filter { $0.scope == .personal }.map(\.eventID)
        for id in removedEventIDs {
            settings.deletedLessonTombstones.insert(id)
            try? storage.delete(namespace: "learning_v2_events", id: id)
        }
        events.removeAll { $0.scope == .personal }
        eventIDs.subtract(removedEventIDs)

        let personalLessonIDs = lessons.values.filter { $0.scope == .personal }.map(\.id)
        for lid in personalLessonIDs {
            settings.deletedLessonTombstones.insert(lid)
            lessons.removeValue(forKey: lid)
            try? storage.delete(namespace: "learning_v2_lessons", id: lid)
        }
        let stableUserID = personalProfile.userID
        personalProfile = PersonalUserIntelligenceProfile(userID: stableUserID)
        settings.personalResetAt = Date()
        persistSettingsAndProfile()
    }

    public func resetProjectLearning(projectPathOrID: String) async {
        let pid = canonicalProjectID(for: projectPathOrID)
        let removedEventIDs = events.filter { $0.projectID == pid && $0.scope == .project }.map(\.eventID)
        for id in removedEventIDs {
            settings.deletedLessonTombstones.insert(id)
            try? storage.delete(namespace: "learning_v2_events", id: id)
        }
        events.removeAll { $0.projectID == pid && $0.scope == .project }
        eventIDs.subtract(removedEventIDs)

        let projLessonIDs = lessons.values.filter { $0.projectID == pid && $0.scope == .project }.map(\.id)
        for lid in projLessonIDs {
            settings.deletedLessonTombstones.insert(lid)
            lessons.removeValue(forKey: lid)
            try? storage.delete(namespace: "learning_v2_lessons", id: lid)
        }
        projectMemories.removeValue(forKey: pid)
        settings.deletedProjectTombstones.insert(pid)
        try? storage.delete(namespace: "learning_v2_projects", id: pid)
        persistSettingsAndProfile()
    }

    public func resetAllLocalLearning() async {
        for ev in events {
            settings.deletedLessonTombstones.insert(ev.eventID)
            try? storage.delete(namespace: "learning_v2_events", id: ev.eventID)
        }
        for lid in lessons.keys {
            settings.deletedLessonTombstones.insert(lid)
            try? storage.delete(namespace: "learning_v2_lessons", id: lid)
        }
        for pid in projectMemories.keys {
            settings.deletedProjectTombstones.insert(pid)
            try? storage.delete(namespace: "learning_v2_projects", id: pid)
        }
        events.removeAll()
        eventIDs.removeAll()
        lessons.removeAll()
        projectMemories.removeAll()
        personalProfile = PersonalUserIntelligenceProfile(userID: personalProfile.userID)
        await globalService.clearPendingQueue()
        persistSettingsAndProfile()
    }

    public func deleteAttributableCloudTelemetry() async -> Int {
        settings.cloudResetAt = Date()
        persistSettingsAndProfile()
        return await globalService.deleteInstallationTelemetry(installationPseudonymID: settings.installationPseudonymID)
    }

    public func exportPersonalMemoryJSON() -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(personalProfile), let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    public func exportProjectMemoryJSON(projectPathOrID: String) -> String {
        let pid = canonicalProjectID(for: projectPathOrID)
        let record = projectMemories[pid] ?? ProjectIntelligenceMemoryRecord(projectID: pid, repositoryIdentity: projectPathOrID)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(record), let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    // MARK: - Dashboard Snapshot

    public func dashboardSnapshot(forProjectPath projectPath: String) async -> UnifiedLearningDashboardSnapshot {
        let pid = canonicalProjectID(for: projectPath)
        let displayName = URL(fileURLWithPath: projectPath).lastPathComponent
        let todayPrefix = String(ExactTimestampFormatter.utcISO8601().prefix(10))

        let projectEvents = events.filter { $0.projectID == pid || $0.scope == .personal }
        let todayCount = projectEvents.filter { $0.timestampUTC.hasPrefix(todayPrefix) }.count

        let personalLessons = lessons.values.filter { $0.scope == .personal }.sorted { $0.lastValidatedAt > $1.lastValidatedAt }
        let projectLessons = lessons.values.filter { $0.scope == .project && $0.projectID == pid }.sorted { $0.lastValidatedAt > $1.lastValidatedAt }
        let allScopedLessons = personalLessons + projectLessons

        let projMemory = projectMemories[pid] ?? ProjectIntelligenceMemoryRecord(projectID: pid, repositoryIdentity: projectPath)
        let pending = await globalService.pendingEvents()
        let globalInsights = await globalService.validatedGlobalInsights(enabled: settings.downloadValidatedGlobalIntelligence)

        let execEvents = projectEvents.filter { [.loopCompleted, .loopFailed, .agentCompleted, .agentTimedOut, .testCompleted].contains($0.eventType) }
        let execSuccessRate: Double? = execEvents.isEmpty ? nil : Double(execEvents.filter { $0.outcome == "success" }.count) / Double(execEvents.count) * 100.0
        let totalPromptDecisions = personalProfile.promptAcceptedCount + personalProfile.promptRejectedCount
        let promptAcceptRate: Double? = totalPromptDecisions == 0 ? nil : Double(personalProfile.promptAcceptedCount) / Double(totalPromptDecisions) * 100.0
        let durations = execEvents.map(\.durationMS).filter { $0 > 0 }
        let meanDuration: Double? = durations.isEmpty ? nil : Double(durations.reduce(0, +)) / Double(durations.count) / 1000.0
        let qualityDelta: Double? = projMemory.qualityHistory.count >= 2
            ? projMemory.qualityHistory.last!.qualityScore - projMemory.qualityHistory.first!.qualityScore
            : nil

        let eff = LearningEffectivenessSummary(
            executionSuccessRate: execSuccessRate,
            promptAcceptanceRate: promptAcceptRate,
            averageRetries: nil,
            meanTimeToSuccessSeconds: meanDuration,
            recurringFailureReductionCount: projMemory.resolvedDefectsCount,
            qualityImprovementDelta: qualityDelta,
            totalTokensObserved: 0,
            recommendationAcceptanceRate: nil,
            postLessonRegressionCount: projMemory.regressionCount,
            baselineAvailable: projMemory.qualityHistory.count >= 2 || !execEvents.isEmpty
        )

        let lastEvDate = projectEvents.last.flatMap { ExactTimestampFormatter.parseUTC($0.timestampUTC) }

        return UnifiedLearningDashboardSnapshot(
            activeProjectID: pid,
            activeProjectDisplayName: displayName,
            settings: settings,
            totalObservedEvents: projectEvents.count,
            eventsRecordedToday: todayCount,
            personalLessonsCount: personalLessons.count,
            projectLessonsCount: projectLessons.count,
            validatedLessonsCount: allScopedLessons.filter { $0.status == .validated || $0.status == .applied || $0.status == .effective }.count,
            appliedOptimizationsCount: allScopedLessons.filter { $0.status == .applied || $0.status == .effective }.count,
            invalidatedLessonsCount: allScopedLessons.filter { $0.status == .invalidated }.count,
            lastEventTimestamp: lastEvDate,
            lastConsolidationTimestamp: settings.lastConsolidationAt,
            localDatabaseStatus: "SQLite WAL + JSON active",
            globalSyncStatus: settings.globalTelemetryOptIn ? "Opted-in (\(pending.count) pending)" : "Disabled (opt-in required)",
            pendingUploadCount: pending.count,
            personalProfile: personalProfile,
            projectMemory: projMemory,
            personalLessons: personalLessons,
            projectLessons: projectLessons,
            globalInsights: globalInsights,
            timelineEvents: Array(projectEvents.suffix(30).reversed()),
            effectiveness: eff,
            migrationSummary: migrationSummary,
            quarantinedHistoricalRecordsCount: quarantinedHistoricalIDs.count,
            pendingCloudPreview: pending
        )
    }

    // MARK: - Helpers

    private func pruneExpiredEvents() {
        let cutoff = Date().addingTimeInterval(-Double(settings.localRetentionDays) * 86400.0)
        let expiredIDs = events.filter {
            guard let d = ExactTimestampFormatter.parseUTC($0.timestampUTC) else { return false }
            return d < cutoff
        }.map(\.eventID)
        for id in expiredIDs {
            try? storage.delete(namespace: "learning_v2_events", id: id)
        }
        events.removeAll { expiredIDs.contains($0.eventID) }
        eventIDs.subtract(expiredIDs)
    }

    private func persistSettingsAndProfile() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let sData = try? enc.encode(settings) {
            try? sData.write(to: learningDirectory.appendingPathComponent("settings.json"), options: .atomic)
        }
        if let pData = try? enc.encode(personalProfile) {
            try? pData.write(to: learningDirectory.appendingPathComponent("user-profile.json"), options: .atomic)
        }
        try? storage.save(settings, namespace: "learning_v2_settings", id: "active")
        try? storage.save(personalProfile, namespace: "learning_v2_profile", id: "active")
    }
}
