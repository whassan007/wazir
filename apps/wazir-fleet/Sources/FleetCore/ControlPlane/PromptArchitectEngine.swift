import Foundation

public enum PromptTemplateStyle: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case engineeringGoal = "Full Engineering Goal (/goal)"
    case featureImplementation = "Feature Implementation"
    case bugFixAndAudit = "Bug Fix & Root-Cause Audit"
    case optimizationLoop = "Optimization & Improvement Loop"
    case conciseTask = "Concise Direct Task"
    case architectureAudit = "Comprehensive Architecture Audit (/goal)"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .engineeringGoal: "flag.checkered.2.crossed"
        case .featureImplementation: "hammer.fill"
        case .bugFixAndAudit: "ladybug.fill"
        case .optimizationLoop: "arrow.triangle.2.circlepath.circle.fill"
        case .conciseTask: "bolt.horizontal.fill"
        case .architectureAudit: "building.columns.fill"
        }
    }

    public var shortTitle: String {
        switch self {
        case .engineeringGoal: "Engineering Goal"
        case .featureImplementation: "Feature Build"
        case .bugFixAndAudit: "Bug Fix & Audit"
        case .optimizationLoop: "Optimization Loop"
        case .conciseTask: "Concise Task"
        case .architectureAudit: "Architecture Audit"
        }
    }

    public var subtitle: String {
        switch self {
        case .engineeringGoal: "Multi-wave /goal spec with strict gates & tests"
        case .featureImplementation: "Scoped architecture, implementation & test plan"
        case .bugFixAndAudit: "Root-cause isolation, fix & regression check"
        case .optimizationLoop: "Iterative benchmark, refine & exit criteria"
        case .conciseTask: "Focused single-pass execution prompt"
        case .architectureAudit: "28-section A01–A16 evidence audit & scorecard"
        }
    }

    public var expectedCraftSeconds: Double {
        switch self {
        case .engineeringGoal: 12.0
        case .featureImplementation: 10.0
        case .bugFixAndAudit: 9.0
        case .optimizationLoop: 10.0
        case .conciseTask: 6.0
        case .architectureAudit: 10.0
        }
    }
}

public enum PromptGenerationPhase: String, Codable, Sendable, CaseIterable {
    case idle = "Idle"
    case preparingContext = "Analyzing Repo Context"
    case connectingModel = "Connecting to Model"
    case streamingDraft = "Streaming Specification"
    case verifyingGates = "Extracting Acceptance Gates"
    case completed = "Ready for Acceptance"
    case accepted = "Accepted"

    public var stepIndex: Int {
        switch self {
        case .idle: 0
        case .preparingContext: 1
        case .connectingModel: 1
        case .streamingDraft: 2
        case .verifyingGates: 3
        case .completed, .accepted: 4
        }
    }
}

public enum PromptDiagnosticCode: String, Codable, Sendable, CaseIterable, Hashable {
    case acceptanceGateDuplicate = "ACCEPTANCE_GATE_DUPLICATE"
    case acceptanceGateConflict = "ACCEPTANCE_GATE_CONFLICT"
    case invalidModelResponse = "INVALID_MODEL_RESPONSE"
    case staleGenerationResponse = "STALE_GENERATION_RESPONSE"
    case invalidWorkflowState = "INVALID_WORKFLOW_STATE"
    case sessionRecoveryRequired = "SESSION_RECOVERY_REQUIRED"
}

public struct PromptDiagnosticEvent: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var timestamp: Date
    public var code: PromptDiagnosticCode
    public var projectID: String
    public var workflowID: String?
    public var generationID: UUID?
    public var component: String
    public var operation: String
    public var canonicalGateID: String?
    public var duplicateCount: Int
    public var providerProvenance: String?
    public var reconciliationDecision: String
    public var resultingStatus: String
    public var requiresUserIntervention: Bool
    public var userFacingMessage: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        code: PromptDiagnosticCode,
        projectID: String,
        workflowID: String? = nil,
        generationID: UUID? = nil,
        component: String,
        operation: String,
        canonicalGateID: String? = nil,
        duplicateCount: Int = 0,
        providerProvenance: String? = nil,
        reconciliationDecision: String,
        resultingStatus: String,
        requiresUserIntervention: Bool,
        userFacingMessage: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.code = code
        self.projectID = projectID
        self.workflowID = workflowID
        self.generationID = generationID
        self.component = component
        self.operation = operation
        self.canonicalGateID = canonicalGateID
        self.duplicateCount = duplicateCount
        self.providerProvenance = providerProvenance
        self.reconciliationDecision = reconciliationDecision
        self.resultingStatus = resultingStatus
        self.requiresUserIntervention = requiresUserIntervention
        self.userFacingMessage = userFacingMessage
    }
}

public enum AcceptanceGateStatus: String, Codable, Sendable, CaseIterable, Hashable {
    case pending
    case passed
    case failed
    case conflicting
    case quarantined
    case unknown
}

public struct AcceptanceGateEvaluationRecord: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var providerID: String
    public var status: AcceptanceGateStatus
    public var evidence: String
    public var evaluatedAt: Date

    public init(
        id: UUID = UUID(),
        providerID: String,
        status: AcceptanceGateStatus,
        evidence: String = "",
        evaluatedAt: Date = Date()
    ) {
        self.id = id
        self.providerID = providerID
        self.status = status
        self.evidence = evidence
        self.evaluatedAt = evaluatedAt
    }
}

public struct PromptAcceptanceGate: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: String
    public var canonicalID: String
    public var title: String
    public var requirementDetail: String
    public var verificationCommand: String?
    public var isMandatory: Bool
    public var status: AcceptanceGateStatus
    public var isAccepted: Bool
    public var conflictingDefinitions: [String]
    public var evaluations: [AcceptanceGateEvaluationRecord]
    public var duplicateCount: Int
    public var provenance: String?

    public var blocksApproval: Bool {
        status == .failed
            || status == .conflicting
            || status == .quarantined
            || (isMandatory && (status == .unknown || !isAccepted))
            || !conflictingDefinitions.isEmpty
    }

    public init(
        id: String,
        title: String,
        verificationCommand: String? = nil,
        isAccepted: Bool = false,
        canonicalID: String? = nil,
        requirementDetail: String? = nil,
        isMandatory: Bool = true,
        status: AcceptanceGateStatus? = nil,
        conflictingDefinitions: [String] = [],
        evaluations: [AcceptanceGateEvaluationRecord] = [],
        duplicateCount: Int = 1,
        provenance: String? = nil
    ) {
        self.id = id
        let resolvedDetail = (requirementDetail?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? title
        self.requirementDetail = resolvedDetail
        self.title = title
        self.verificationCommand = verificationCommand
        self.isMandatory = isMandatory
        let resolvedStatus = status ?? (isAccepted ? .passed : .pending)
        self.status = resolvedStatus
        self.isAccepted = (resolvedStatus == .failed || resolvedStatus == .conflicting || resolvedStatus == .quarantined || resolvedStatus == .unknown) ? false : isAccepted
        self.canonicalID = canonicalID ?? PromptArchitectEngine.canonicalGateID(
            title: title,
            requirement: resolvedDetail,
            command: verificationCommand
        )
        self.conflictingDefinitions = conflictingDefinitions
        self.evaluations = evaluations
        self.duplicateCount = max(1, duplicateCount)
        self.provenance = provenance
    }
}

public struct AcceptanceGateReconciliationResult: Codable, Sendable, Equatable {
    public var gates: [PromptAcceptanceGate]
    public var quarantinedGates: [PromptAcceptanceGate]
    public var diagnostics: [PromptDiagnosticEvent]
    public var hasUnresolvedConflicts: Bool
    public var hasQuarantinedRecords: Bool
    public var allMandatoryGatesSatisfied: Bool
    public var bannerMessages: [String]

    public init(
        gates: [PromptAcceptanceGate],
        quarantinedGates: [PromptAcceptanceGate] = [],
        diagnostics: [PromptDiagnosticEvent] = []
    ) {
        self.gates = gates
        self.quarantinedGates = quarantinedGates
        self.diagnostics = diagnostics
        self.hasUnresolvedConflicts = gates.contains { $0.status == .conflicting || !$0.conflictingDefinitions.isEmpty }
        self.hasQuarantinedRecords = !quarantinedGates.isEmpty || gates.contains { $0.status == .quarantined }
        self.allMandatoryGatesSatisfied = !gates.contains { $0.blocksApproval } && !self.hasUnresolvedConflicts
        var seen: Set<String> = []
        var messages: [String] = []
        for d in diagnostics where !d.userFacingMessage.isEmpty {
            if seen.insert(d.userFacingMessage).inserted {
                messages.append(d.userFacingMessage)
            }
        }
        self.bannerMessages = messages
    }
}

public struct PromptExecutionEstimate: Codable, Sendable, Equatable {
    public var estimatedWaves: Int
    public var estimatedSubtasks: Int
    public var estimatedDurationSeconds: Double
    public var quantification: TaskProgressQuantification

    public init(
        estimatedWaves: Int,
        estimatedSubtasks: Int,
        estimatedDurationSeconds: Double,
        quantification: TaskProgressQuantification
    ) {
        self.estimatedWaves = estimatedWaves
        self.estimatedSubtasks = estimatedSubtasks
        self.estimatedDurationSeconds = estimatedDurationSeconds
        self.quantification = quantification
    }
}

public enum PromptGeneratorSource: Codable, Sendable, Equatable, Hashable, Identifiable {
    case localModel(hostID: String, hostName: String, model: String, runtime: RuntimeKind, baseURL: URL, isLoaded: Bool)
    case cloudModel(providerID: String, providerName: String, modelID: String, executablePath: String)

    public var id: String {
        switch self {
        case .localModel(let hostID, _, let model, let rt, _, _): "local-\(hostID)-\(rt.rawValue)-\(model)"
        case .cloudModel(let pid, _, let modelID, _): "cloud-\(pid)-\(modelID)"
        }
    }

    public var displayName: String {
        switch self {
        case .localModel(let hostID, _, let model, let rt, _, let loaded):
            "\(model) @ \(hostID) (\(rt.displayName))\(loaded ? " ●" : "")"
        case .cloudModel(_, let providerName, let modelID, _):
            "\(modelID) (\(providerName))"
        }
    }

    public var isCodex: Bool {
        if case .cloudModel(let pid, _, _, _) = self {
            return pid.lowercased() == "codex"
        }
        return false
    }

    public var priorityRank: Int {
        switch self {
        case .cloudModel(let pid, _, let modelID, _):
            let p = pid.lowercased()
            let m = modelID.lowercased()
            if p == "codex" {
                return m.contains("gpt-6-astra") ? 0 : 1
            }
            if p == "agy" { return 2 }
            if p == "claude" { return 3 }
            return 4
        case .localModel(_, _, _, _, _, let isLoaded):
            return isLoaded ? 5 : 6
        }
    }
}

public struct PromptArchitectEngine: Sendable {
    public init() {}

    public func rankSources(_ sources: [PromptGeneratorSource]) -> [PromptGeneratorSource] {
        sources.sorted { lhs, rhs in
            if lhs.priorityRank != rhs.priorityRank {
                return lhs.priorityRank < rhs.priorityRank
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    public func selectPrimarySource(
        cloudSources: [PromptGeneratorSource],
        localSources: [PromptGeneratorSource]
    ) -> PromptGeneratorSource? {
        rankSources(cloudSources + localSources).first
    }

    public func buildCodexArguments(modelID: String, prompt: String, repoPath: String? = nil) -> [String] {
        var args = [
            "exec",
            "--skip-git-repo-check",
            "--ephemeral",
            "-s", "read-only",
            "--color", "never",
            "-c", "model_reasoning_effort=\"low\"",
            "-m", modelID,
        ]
        if let repoPath, !repoPath.isEmpty, FileManager.default.fileExists(atPath: repoPath) {
            args.append(contentsOf: ["-C", repoPath])
        }
        args.append(prompt)
        return args
    }

    public func buildMessages(
        roughIdea: String,
        style: PromptTemplateStyle,
        repoContext: ProjectRepositoryContext?
    ) -> [ChatMessage] {
        var repoSection = ""
        if let ctx = repoContext {
            let sampleFiles = ctx.trackedFiles.prefix(25).joined(separator: ", ")
            repoSection = """
            Target Project Repository:
            - Path: \(ctx.repoPath)
            - Branch: \(ctx.gitBranch)
            - Build System: \(ctx.detectedBuildSystem.rawValue)
            - Tracked Files (\(ctx.trackedFiles.count) total): \(sampleFiles)
            - Protected Dirty Files: \(ctx.dirtyHumanFiles.isEmpty ? "none" : ctx.dirtyHumanFiles.joined(separator: ", "))
            """
        }

        let system = """
        You are an expert AI Prompt Architect. Transform the user's rough idea into a clear, actionable, \
        well-structured prompt in the '\(style.rawValue)' style. \
        Do NOT run shell commands, file searches, or external tools; all repository context you need is already supplied below. \
        Respond immediately with ONLY the final ready-to-run prompt text using these markdown sections: \
        ## Objective, ## Repository & Architectural Context, ## Implementation Waves, ## Acceptance Criteria (as `- [ ]` checklist items), and ## Verification & Duration Budget.
        """
        let user = """
        Rough Idea:
        \(roughIdea)

        \(repoSection)
        """
        return [.system(system), .user(user)]
    }

    public func generatePrompt(
        roughIdea: String,
        style: PromptTemplateStyle,
        source: PromptGeneratorSource,
        repoContext: ProjectRepositoryContext?
    ) -> AsyncThrowingStream<String, Error> {
        let messages = buildMessages(roughIdea: roughIdea, style: style, repoContext: repoContext)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    switch source {
                    case .localModel(_, _, let model, _, let baseURL, _):
                        var raw = ""
                        for try await ev in ChatClient().stream(base: baseURL, model: model, messages: messages, maxTokens: 2048, temperature: 0.3) {
                            if case .content(let chunk) = ev {
                                raw += chunk
                                let cleaned = ChatStreamParser.stripThinking(raw)
                                if !cleaned.isEmpty {
                                    continuation.yield(cleaned)
                                }
                            }
                        }
                        if ChatStreamParser.stripThinking(raw).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            continuation.yield(synthesizeStructuredFallbackPrompt(roughIdea: roughIdea, style: style, repoContext: repoContext))
                        }
                        continuation.finish()

                    case .cloudModel(let providerID, _, let modelID, let executablePath):
                        let combinedPrompt = messages.map(\.content).joined(separator: "\n\n")
                        let args: [String] = switch providerID {
                        case "claude", "agy":
                            CanonicalProviderInvocationBuilder.buildCLIArguments(
                                providerID: providerID,
                                modelID: modelID,
                                prompt: combinedPrompt,
                                workingDirectory: repoContext?.repoPath ?? "",
                                requestedEffort: "low",
                                outputFormat: .text
                            )
                        case "codex": buildCodexArguments(modelID: modelID, prompt: combinedPrompt, repoPath: repoContext?.repoPath)
                        default: ["-p", combinedPrompt]
                        }
                        let watchdog = FirstOutputWatchdog()
                        let workDirURL = repoContext.flatMap { (!$0.repoPath.isEmpty && $0.repoPath != "/") ? URL(fileURLWithPath: $0.repoPath) : nil }
                        if FileManager.default.isExecutableFile(atPath: executablePath) {
                            let streamTask = Task {
                                for try await item in ProcessRunner.stream(executablePath, args, timeout: 45, workingDirectory: workDirURL) {
                                    if Task.isCancelled { break }
                                    if case .stdout(let line) = item {
                                        let text = await watchdog.append(line)
                                        continuation.yield(text)
                                    }
                                }
                            }
                            let watchdogTask = Task {
                                try? await Task.sleep(for: .seconds(12))
                                if !Task.isCancelled, await !watchdog.hasReceived {
                                    streamTask.cancel()
                                }
                            }
                            _ = try? await streamTask.value
                            watchdogTask.cancel()
                        }
                        let out = await watchdog.output
                        if out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            continuation.yield(synthesizeStructuredFallbackPrompt(roughIdea: roughIdea, style: style, repoContext: repoContext))
                        }
                        continuation.finish()
                    }
                } catch {
                    continuation.yield(synthesizeStructuredFallbackPrompt(roughIdea: roughIdea, style: style, repoContext: repoContext))
                    continuation.finish()
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func synthesizeStructuredFallbackPrompt(
        roughIdea: String,
        style: PromptTemplateStyle,
        repoContext: ProjectRepositoryContext?
    ) -> String {
        if style == .architectureAudit {
            let targetPath = repoContext?.repoPath ?? FileManager.default.currentDirectoryPath
            return ArchitectureAuditEngine().generateAuditPrompt(projectPath: targetPath, repoContext: repoContext)
        }
        let repoName = repoContext.map { URL(fileURLWithPath: $0.repoPath).lastPathComponent } ?? "the active project"
        let branch = repoContext?.gitBranch ?? "main"
        let build = repoContext?.detectedBuildSystem.rawValue ?? "project"
        let testCmd = defaultVerificationCommand(for: repoContext?.detectedBuildSystem)
        let sampleFiles = repoContext?.trackedFiles.prefix(8).joined(separator: ", ") ?? "active workspace files"
        return """
        # \(style.rawValue): \(roughIdea)

        ## Objective
        \(roughIdea)

        ## Repository & Architectural Context
        - Project: \(repoName) (branch: `\(branch)`, build system: `\(build)`)
        - Key Files: \(sampleFiles)

        ## Implementation Waves
        1. **Wave 1 — Inspect & Design**: Audit affected components in `\(repoName)` and preserve existing human edits.
        2. **Wave 2 — Implement**: Apply clean, minimal, reversible changes fulfilling the objective.
        3. **Wave 3 — Verify & Polish**: Run automated tests, check UI/UX states, and confirm zero regressions.

        ## Acceptance Criteria
        - [ ] Core objective delivered cleanly in `\(repoName)` without breaking existing behavior.
        - [ ] Human-modified files and unrelated comments/docstrings remain intact.
        - [ ] UI states include clear progress, duration, and completion/acceptance indicators.
        - [ ] All automated checks pass via `\(testCmd)`.

        ## Verification & Duration Budget
        - Verification Command: `\(testCmd)`
        - Target Execution Budget: ~2–4 min across parallel Fleet workers.
        """
    }

    public static func canonicalGateID(title: String, requirement: String, command: String?) -> String {
        let normTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normReq = requirement.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normCmd = (command ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let signature = "\(normTitle)|\(normReq)|\(normCmd)"
        var hash: UInt64 = 14695981039346656037
        for byte in signature.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(format: "gate-%016llx", hash)
    }

    private static func isAutoPlaceholderID(_ id: String) -> Bool {
        let lower = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "missing" || lower == "auto" { return true }
        if lower.hasPrefix("gate-") {
            let suffix = lower.dropFirst(5)
            return !suffix.isEmpty && suffix.allSatisfy(\.isNumber)
        }
        return false
    }

    public func reconcileAcceptanceGates(
        incoming: [PromptAcceptanceGate],
        existing: [PromptAcceptanceGate] = [],
        projectID: String = "default",
        workflowID: String? = nil,
        generationID: UUID? = nil,
        providerProvenance: String? = nil
    ) -> AcceptanceGateReconciliationResult {
        var existingByCanonical: [String: PromptAcceptanceGate] = [:]
        for g in existing {
            existingByCanonical[g.canonicalID] = existingByCanonical[g.canonicalID] ?? g
        }

        var orderedKeys: [String] = []
        var byCanonical: [String: PromptAcceptanceGate] = [:]
        var quarantined: [PromptAcceptanceGate] = []
        var diagnostics: [PromptDiagnosticEvent] = []

        for rawGate in incoming {
            let trimmedID = rawGate.id.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedTitle = rawGate.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedID.isEmpty || trimmedTitle.isEmpty || rawGate.id.contains("\0") {
                var bad = rawGate
                bad.status = .quarantined
                bad.isAccepted = false
                quarantined.append(bad)
                diagnostics.append(PromptDiagnosticEvent(
                    code: .invalidModelResponse,
                    projectID: projectID,
                    workflowID: workflowID,
                    generationID: generationID,
                    component: "PromptArchitectEngine",
                    operation: "reconcileAcceptanceGates",
                    canonicalGateID: trimmedID.isEmpty ? nil : trimmedID,
                    duplicateCount: 1,
                    providerProvenance: rawGate.provenance ?? providerProvenance,
                    reconciliationDecision: "quarantined_invalid_gate",
                    resultingStatus: AcceptanceGateStatus.quarantined.rawValue,
                    requiresUserIntervention: true,
                    userFacingMessage: "Invalid model response isolated."
                ))
                continue
            }

            let isPlaceholder = Self.isAutoPlaceholderID(trimmedID)
            let derivedCanonical = Self.canonicalGateID(
                title: trimmedTitle,
                requirement: rawGate.requirementDetail,
                command: rawGate.verificationCommand
            )
            let effectiveKey = isPlaceholder ? derivedCanonical : trimmedID

            var normalized = rawGate
            normalized.id = effectiveKey
            normalized.canonicalID = effectiveKey
            normalized.title = trimmedTitle
            normalized.provenance = rawGate.provenance ?? providerProvenance

            if var current = byCanonical[effectiveKey] {
                let sameDefinition =
                    current.title.caseInsensitiveCompare(normalized.title) == .orderedSame
                    && current.requirementDetail.trimmingCharacters(in: .whitespacesAndNewlines)
                        == normalized.requirementDetail.trimmingCharacters(in: .whitespacesAndNewlines)
                    && (current.verificationCommand ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        == (normalized.verificationCommand ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

                current.duplicateCount += 1

                // Merge evaluation records without losing or duplicating identical provider responses.
                var evalKeys: Set<String> = Set(current.evaluations.map { "\($0.providerID)|\($0.status.rawValue)|\($0.evidence)" })
                for ev in normalized.evaluations {
                    let ek = "\(ev.providerID)|\(ev.status.rawValue)|\(ev.evidence)"
                    if evalKeys.insert(ek).inserted {
                        current.evaluations.append(ev)
                    }
                }

                if sameDefinition {
                    // Conservative mandatory status merge: failed > conflicting > unknown > pending > passed
                    let anyFailed = current.status == .failed || normalized.status == .failed
                        || current.evaluations.contains { $0.status == .failed }
                    let anyUnknown = current.status == .unknown || normalized.status == .unknown
                    if anyFailed {
                        current.status = .failed
                        current.isAccepted = false
                    } else if current.status == .conflicting || normalized.status == .conflicting {
                        current.status = .conflicting
                        current.isAccepted = false
                    } else if anyUnknown && (current.isMandatory || normalized.isMandatory) {
                        current.status = .unknown
                        current.isAccepted = false
                    } else if current.status == .passed || normalized.status == .passed {
                        current.status = .passed
                        current.isAccepted = current.isAccepted || normalized.isAccepted
                    }
                    byCanonical[effectiveKey] = current
                    diagnostics.append(PromptDiagnosticEvent(
                        code: .acceptanceGateDuplicate,
                        projectID: projectID,
                        workflowID: workflowID,
                        generationID: generationID,
                        component: "PromptArchitectEngine",
                        operation: "reconcileAcceptanceGates",
                        canonicalGateID: effectiveKey,
                        duplicateCount: current.duplicateCount,
                        providerProvenance: normalized.provenance,
                        reconciliationDecision: "consolidated_identical_duplicate",
                        resultingStatus: current.status.rawValue,
                        requiresUserIntervention: current.status == .failed,
                        userFacingMessage: "Duplicate acceptance criteria consolidated."
                    ))
                } else {
                    var defs = Set(current.conflictingDefinitions)
                    defs.insert("\(current.title) [\(current.requirementDetail)]" + (current.verificationCommand.map { " (`\($0)`)" } ?? ""))
                    defs.insert("\(normalized.title) [\(normalized.requirementDetail)]" + (normalized.verificationCommand.map { " (`\($0)`)" } ?? ""))
                    current.conflictingDefinitions = defs.sorted()
                    current.status = .conflicting
                    current.isAccepted = false
                    byCanonical[effectiveKey] = current
                    diagnostics.append(PromptDiagnosticEvent(
                        code: .acceptanceGateConflict,
                        projectID: projectID,
                        workflowID: workflowID,
                        generationID: generationID,
                        component: "PromptArchitectEngine",
                        operation: "reconcileAcceptanceGates",
                        canonicalGateID: effectiveKey,
                        duplicateCount: current.duplicateCount,
                        providerProvenance: normalized.provenance,
                        reconciliationDecision: "conflict_detected_approval_blocked",
                        resultingStatus: AcceptanceGateStatus.conflicting.rawValue,
                        requiresUserIntervention: true,
                        userFacingMessage: "Conflicting acceptance criteria require review."
                    ))
                }
            } else {
                if let prev = existingByCanonical[effectiveKey] {
                    let matchesDefinition =
                        prev.title.caseInsensitiveCompare(normalized.title) == .orderedSame
                        && prev.requirementDetail == normalized.requirementDetail
                        && prev.verificationCommand == normalized.verificationCommand
                    if matchesDefinition && prev.isAccepted && normalized.status != .failed && normalized.status != .unknown && normalized.status != .conflicting {
                        normalized.isAccepted = true
                        if normalized.status == .pending {
                            normalized.status = .passed
                        }
                    }
                }
                if normalized.isMandatory && normalized.status == .unknown {
                    normalized.isAccepted = false
                }
                orderedKeys.append(effectiveKey)
                byCanonical[effectiveKey] = normalized
            }
        }

        let resolved = orderedKeys.compactMap { byCanonical[$0] }
        return AcceptanceGateReconciliationResult(
            gates: resolved,
            quarantinedGates: quarantined,
            diagnostics: diagnostics
        )
    }

    public func extractAcceptanceGates(
        from promptText: String,
        repoContext: ProjectRepositoryContext? = nil
    ) -> [PromptAcceptanceGate] {
        let lines = promptText.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) }
        var inAcceptanceSection = false
        var parsed: [PromptAcceptanceGate] = []

        for line in lines {
            let lower = line.lowercased()
            if line.hasPrefix("#") {
                inAcceptanceSection = lower.contains("acceptance") || lower.contains("verification") || lower.contains("criteria") || lower.contains("gates")
                continue
            }
            guard inAcceptanceSection else { continue }
            var cleaned = line
            if cleaned.hasPrefix("- [ ] ") || cleaned.hasPrefix("- [x] ") || cleaned.hasPrefix("- [X] ") {
                cleaned = String(cleaned.dropFirst(6))
            } else if cleaned.hasPrefix("- ") || cleaned.hasPrefix("* ") {
                cleaned = String(cleaned.dropFirst(2))
            } else {
                continue
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespaces)
            guard !cleaned.isEmpty else { continue }

            let cmd = extractBacktickCommand(from: cleaned)
            let isChecked = line.hasPrefix("- [x] ") || line.hasPrefix("- [X] ")
            let canonical = Self.canonicalGateID(title: cleaned, requirement: cleaned, command: cmd)
            parsed.append(PromptAcceptanceGate(
                id: canonical,
                title: cleaned,
                verificationCommand: cmd,
                isAccepted: isChecked,
                canonicalID: canonical,
                requirementDetail: cleaned,
                isMandatory: true,
                status: isChecked ? .passed : .pending
            ))
        }

        if !parsed.isEmpty {
            let reconciled = reconcileAcceptanceGates(incoming: parsed)
            return Array(reconciled.gates.prefix(12))
        }

        let repoName = repoContext.map { URL(fileURLWithPath: $0.repoPath).lastPathComponent } ?? "workspace"
        let verifyCmd = defaultVerificationCommand(for: repoContext?.detectedBuildSystem)
        let defaults = [
            PromptAcceptanceGate(id: "gate-scope-\(repoName)", title: "Changes scoped cleanly to \(repoName)", verificationCommand: "git status --short"),
            PromptAcceptanceGate(id: "gate-tests-\(verifyCmd)", title: "Automated test suite passes", verificationCommand: verifyCmd),
            PromptAcceptanceGate(id: "gate-telemetry-ui", title: "Live duration, progress & completion states verified", verificationCommand: nil),
            PromptAcceptanceGate(id: "gate-operator-approval", title: "Operator acceptance confirmed before merge", verificationCommand: nil),
        ]
        return reconcileAcceptanceGates(incoming: defaults).gates
    }

    public func estimateExecution(
        for promptText: String,
        style: PromptTemplateStyle,
        activeProgress: Double = 0,
        elapsedSeconds: Double = 0,
        isCompleted: Bool = false
    ) -> PromptExecutionEstimate {
        let wordCount = promptText.split(whereSeparator: \.isWhitespace).count
        let subtasks: Int = switch style {
        case .conciseTask: 2
        case .bugFixAndAudit: 3
        case .featureImplementation: 4
        case .optimizationLoop: 4
        case .engineeringGoal: 5
        case .architectureAudit: 5
        }
        let waves: Int = style == .conciseTask ? 2 : 3
        let flowDuration = max(45.0, Double(subtasks) * 30.0 + Double(min(wordCount, 400)) * 0.15)
        let q = RunningFunctionProgressQuantifier.quantify(
            functionName: "prompt-architect",
            explicitProgress: isCompleted ? 1.0 : (activeProgress > 0 ? activeProgress : nil),
            elapsedSeconds: elapsedSeconds,
            expectedDurationSeconds: style.expectedCraftSeconds,
            isTerminal: isCompleted,
            isPending: !isCompleted && elapsedSeconds <= 0 && activeProgress <= 0
        )
        return PromptExecutionEstimate(
            estimatedWaves: waves,
            estimatedSubtasks: subtasks,
            estimatedDurationSeconds: flowDuration,
            quantification: q
        )
    }

    private func defaultVerificationCommand(for buildSystem: BuildSystemKind?) -> String {
        switch buildSystem {
        case .swiftPackage: "swift test"
        case .node: "npm test"
        case .python: "pytest"
        case .rust: "cargo test"
        case .make: "make test"
        default: "run project test suite"
        }
    }

    private func extractBacktickCommand(from text: String) -> String? {
        guard let first = text.firstIndex(of: "`"),
              let second = text[text.index(after: first)...].firstIndex(of: "`") else {
            return nil
        }
        let cmd = String(text[text.index(after: first)..<second]).trimmingCharacters(in: .whitespaces)
        return cmd.isEmpty ? nil : cmd
    }
}

private actor FirstOutputWatchdog {
    private(set) var hasReceived = false
    private(set) var output = ""
    func append(_ line: String) -> String {
        hasReceived = true
        output += line + "\n"
        return output
    }
}

public struct PromptComposerSessionSnapshot: Codable, Sendable, Equatable {
    public var projectPath: String
    public var generationID: UUID?
    public var roughIdea: String
    public var generatedPrompt: String
    public var acceptanceGates: [PromptAcceptanceGate]
    public var wasInterruptedDuringGeneration: Bool
    public var isAccepted: Bool
    public var updatedAt: Date

    public init(
        projectPath: String,
        generationID: UUID? = nil,
        roughIdea: String = "",
        generatedPrompt: String = "",
        acceptanceGates: [PromptAcceptanceGate] = [],
        wasInterruptedDuringGeneration: Bool = false,
        isAccepted: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.projectPath = projectPath
        self.generationID = generationID
        self.roughIdea = roughIdea
        self.generatedPrompt = generatedPrompt
        self.acceptanceGates = acceptanceGates
        self.wasInterruptedDuringGeneration = wasInterruptedDuringGeneration
        self.isAccepted = isAccepted
        self.updatedAt = updatedAt
    }
}

public final class PromptSessionRecoveryStore: @unchecked Sendable {
    private let storage: FleetStorage
    private let namespace = "prompt_composer_sessions"

    public init(storage: FleetStorage = FleetStorage.inMemoryOrFallback()) {
        self.storage = storage
    }

    public func save(_ snapshot: PromptComposerSessionSnapshot) {
        let key = Self.storageKey(for: snapshot.projectPath)
        try? storage.save(snapshot, namespace: namespace, id: key)
    }

    public func load(projectPath: String) -> (snapshot: PromptComposerSessionSnapshot?, diagnostic: PromptDiagnosticEvent?) {
        let key = Self.storageKey(for: projectPath)
        guard var snap = try? storage.load(PromptComposerSessionSnapshot.self, namespace: namespace, id: key) else {
            return (nil, nil)
        }
        if !snap.acceptanceGates.isEmpty {
            snap.acceptanceGates = PromptArchitectEngine().reconcileAcceptanceGates(
                incoming: snap.acceptanceGates,
                projectID: projectPath,
                generationID: snap.generationID
            ).gates
        }
        if snap.wasInterruptedDuringGeneration {
            snap.wasInterruptedDuringGeneration = false
            save(snap)
            let diag = PromptDiagnosticEvent(
                code: .sessionRecoveryRequired,
                projectID: projectPath,
                generationID: snap.generationID,
                component: "PromptSessionRecoveryStore",
                operation: "load",
                reconciliationDecision: "restored_interrupted_session",
                resultingStatus: "recovered",
                requiresUserIntervention: false,
                userFacingMessage: "Previous session recovered."
            )
            return (snap, diag)
        }
        return (snap, nil)
    }

    public func clear(projectPath: String) {
        try? storage.delete(namespace: namespace, id: Self.storageKey(for: projectPath))
    }

    private static func storageKey(for projectPath: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for b in projectPath.utf8 {
            hash ^= UInt64(b)
            hash &*= 1099511628211
        }
        return String(format: "session-%016llx", hash)
    }
}

public actor PromptGenerationCoordinator {
    public private(set) var activeGenerationID: UUID?
    public private(set) var activeProjectPath: String = ""
    private var cancelledIDs: Set<UUID> = []
    private var lastTextByGeneration: [UUID: String] = [:]

    public init() {}

    public func beginGeneration(projectPath: String) -> UUID {
        if let prev = activeGenerationID {
            cancelledIDs.insert(prev)
        }
        let id = UUID()
        activeGenerationID = id
        activeProjectPath = projectPath
        return id
    }

    public func cancelGeneration(_ id: UUID) {
        cancelledIDs.insert(id)
        if activeGenerationID == id {
            activeGenerationID = nil
        }
    }

    public func switchProject(to newPath: String) {
        if let prev = activeGenerationID {
            cancelledIDs.insert(prev)
            activeGenerationID = nil
        }
        activeProjectPath = newPath
    }

    public enum CallbackDecision: Sendable, Equatable {
        case accept(text: String)
        case ignoreDuplicate
        case rejectStale(PromptDiagnosticEvent)
    }

    public func validateCallback(
        generationID: UUID,
        projectPath: String,
        text: String
    ) -> CallbackDecision {
        guard !cancelledIDs.contains(generationID),
              activeGenerationID == generationID,
              activeProjectPath == projectPath else {
            return .rejectStale(PromptDiagnosticEvent(
                code: .staleGenerationResponse,
                projectID: projectPath,
                generationID: generationID,
                component: "PromptGenerationCoordinator",
                operation: "validateCallback",
                reconciliationDecision: "rejected_stale_or_cross_project_callback",
                resultingStatus: "ignored",
                requiresUserIntervention: false,
                userFacingMessage: ""
            ))
        }
        if lastTextByGeneration[generationID] == text {
            return .ignoreDuplicate
        }
        lastTextByGeneration[generationID] = text
        return .accept(text: text)
    }
}
