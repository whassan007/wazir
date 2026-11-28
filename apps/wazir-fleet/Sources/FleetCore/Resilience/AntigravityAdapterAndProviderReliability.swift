import Foundation

// MARK: - Section 7: Standardized 22-Class Failure Ontology & Recovery Policies

public enum StandardFailureTaxonomy: String, Codable, Sendable, CaseIterable, Hashable {
    case authenticationFailure = "AUTHENTICATION_FAILURE"
    case modelUnavailable = "MODEL_UNAVAILABLE"
    case rateLimited = "RATE_LIMITED"
    case quotaExhausted = "QUOTA_EXHAUSTED"
    case providerUnavailable = "PROVIDER_UNAVAILABLE"
    case networkFailure = "NETWORK_FAILURE"
    case startupTimeout = "STARTUP_TIMEOUT"
    case inactivityTimeout = "INACTIVITY_TIMEOUT"
    case hardDeadlineExceeded = "HARD_DEADLINE_EXCEEDED"
    case processCrash = "PROCESS_CRASH"
    case responseParseFailure = "RESPONSE_PARSE_FAILURE"
    case contextLimit = "CONTEXT_LIMIT"
    case permissionDenied = "PERMISSION_DENIED"
    case workspaceUnavailable = "WORKSPACE_UNAVAILABLE"
    case invalidConfiguration = "INVALID_CONFIGURATION"
    case toolExecutionFailure = "TOOL_EXECUTION_FAILURE"
    case resourceExhaustion = "RESOURCE_EXHAUSTION"
    case qualityRejection = "QUALITY_REJECTION"
    case acceptanceCriteriaFailed = "ACCEPTANCE_CRITERIA_FAILED"
    case userCancelled = "USER_CANCELLED"
    case orchestratorCancelled = "ORCHESTRATOR_CANCELLED"
    case unknownFailure = "UNKNOWN_FAILURE"

    public var recoveryPolicy: StandardRecoveryPolicy {
        switch self {
        case .authenticationFailure, .quotaExhausted, .invalidConfiguration, .workspaceUnavailable, .permissionDenied:
            return StandardRecoveryPolicy(
                shouldRetryInPlace: false,
                maxRetries: 0,
                allowSessionResume: false,
                allowSameProviderModelSwitch: false,
                allowCrossProviderFallback: self == .quotaExhausted || self == .permissionDenied,
                requiresCauseCorrectionFirst: true,
                penalizeIntrinsicModelQuality: false,
                cooldownSeconds: self == .quotaExhausted ? 300 : 0
            )
        case .rateLimited:
            return StandardRecoveryPolicy(
                shouldRetryInPlace: true,
                maxRetries: 2,
                allowSessionResume: true,
                allowSameProviderModelSwitch: true,
                allowCrossProviderFallback: true,
                requiresCauseCorrectionFirst: false,
                penalizeIntrinsicModelQuality: false,
                cooldownSeconds: 20
            )
        case .modelUnavailable:
            return StandardRecoveryPolicy(
                shouldRetryInPlace: false,
                maxRetries: 0,
                allowSessionResume: false,
                allowSameProviderModelSwitch: true,
                allowCrossProviderFallback: true,
                requiresCauseCorrectionFirst: false,
                penalizeIntrinsicModelQuality: false,
                cooldownSeconds: 0
            )
        case .providerUnavailable, .networkFailure, .startupTimeout, .inactivityTimeout, .processCrash, .toolExecutionFailure:
            return StandardRecoveryPolicy(
                shouldRetryInPlace: true,
                maxRetries: 2,
                allowSessionResume: true,
                allowSameProviderModelSwitch: true,
                allowCrossProviderFallback: true,
                requiresCauseCorrectionFirst: false,
                penalizeIntrinsicModelQuality: false,
                cooldownSeconds: 15
            )
        case .hardDeadlineExceeded, .contextLimit, .resourceExhaustion:
            return StandardRecoveryPolicy(
                shouldRetryInPlace: false,
                maxRetries: 1,
                allowSessionResume: false,
                allowSameProviderModelSwitch: true,
                allowCrossProviderFallback: true,
                requiresCauseCorrectionFirst: false,
                penalizeIntrinsicModelQuality: false,
                cooldownSeconds: 10
            )
        case .responseParseFailure:
            return StandardRecoveryPolicy(
                shouldRetryInPlace: true,
                maxRetries: 1,
                allowSessionResume: true,
                allowSameProviderModelSwitch: false,
                allowCrossProviderFallback: true,
                requiresCauseCorrectionFirst: false,
                penalizeIntrinsicModelQuality: false,
                cooldownSeconds: 0
            )
        case .qualityRejection, .acceptanceCriteriaFailed:
            return StandardRecoveryPolicy(
                shouldRetryInPlace: true,
                maxRetries: 1,
                allowSessionResume: true,
                allowSameProviderModelSwitch: true,
                allowCrossProviderFallback: true,
                requiresCauseCorrectionFirst: false,
                penalizeIntrinsicModelQuality: true,
                cooldownSeconds: 0
            )
        case .userCancelled, .orchestratorCancelled:
            return StandardRecoveryPolicy(
                shouldRetryInPlace: false,
                maxRetries: 0,
                allowSessionResume: true,
                allowSameProviderModelSwitch: false,
                allowCrossProviderFallback: false,
                requiresCauseCorrectionFirst: false,
                penalizeIntrinsicModelQuality: false,
                cooldownSeconds: 0
            )
        case .unknownFailure:
            return StandardRecoveryPolicy(
                shouldRetryInPlace: true,
                maxRetries: 1,
                allowSessionResume: false,
                allowSameProviderModelSwitch: true,
                allowCrossProviderFallback: true,
                requiresCauseCorrectionFirst: false,
                penalizeIntrinsicModelQuality: false,
                cooldownSeconds: 5
            )
        }
    }
}

public struct StandardRecoveryPolicy: Codable, Sendable, Equatable {
    public var shouldRetryInPlace: Bool
    public var maxRetries: Int
    public var allowSessionResume: Bool
    public var allowSameProviderModelSwitch: Bool
    public var allowCrossProviderFallback: Bool
    public var requiresCauseCorrectionFirst: Bool
    public var penalizeIntrinsicModelQuality: Bool
    public var cooldownSeconds: Double
}

public struct StandardFailureClassification: Codable, Sendable, Equatable {
    public var taxonomy: StandardFailureTaxonomy
    public var confidence: Double
    public var evidence: String
    public var policy: StandardRecoveryPolicy
}

public enum StandardFailureClassifier {
    public static func classify(
        errorMessage: String,
        exitCode: Int32? = nil,
        isUserCancelled: Bool = false,
        isOrchestratorCancelled: Bool = false,
        timeoutKind: TimeoutClassKind? = nil
    ) -> StandardFailureClassification {
        if isUserCancelled {
            let t = StandardFailureTaxonomy.userCancelled
            return StandardFailureClassification(taxonomy: t, confidence: 1.0, evidence: "Cancelled by user", policy: t.recoveryPolicy)
        }
        if isOrchestratorCancelled {
            let t = StandardFailureTaxonomy.orchestratorCancelled
            return StandardFailureClassification(taxonomy: t, confidence: 1.0, evidence: "Cancelled by orchestrator", policy: t.recoveryPolicy)
        }
        if let timeoutKind {
            let t: StandardFailureTaxonomy = switch timeoutKind {
            case .processInit, .authAndConnection, .firstMeaningfulActivity: .startupTimeout
            case .inactivity, .toolExecution: .inactivityTimeout
            case .taskDuration, .workflowBudget: .hardDeadlineExceeded
            }
            return StandardFailureClassification(taxonomy: t, confidence: 0.96, evidence: "Timeout class: \(timeoutKind.rawValue) (\(errorMessage))", policy: t.recoveryPolicy)
        }

        let lower = errorMessage.lowercased()
        let match: (StandardFailureTaxonomy, Double) = {
            if lower.contains("permission denied") || lower.contains("operation not permitted") || lower.contains("approval required") || lower.contains("eacces") {
                return (.permissionDenied, 0.96)
            }
            if lower.contains("unauthorized") || lower.contains("401") || lower.contains("403") || lower.contains("expired credentials") || lower.contains("not authenticated") || lower.contains("re-authenticate") {
                return (.authenticationFailure, 0.95)
            }
            if lower.contains("quota") || lower.contains("insufficient_quota") || lower.contains("billing") || lower.contains("budget exhausted") {
                return (.quotaExhausted, 0.95)
            }
            if lower.contains("rate limit") || lower.contains("429") || lower.contains("too many requests") {
                return (.rateLimited, 0.95)
            }
            if lower.contains("model not found") || lower.contains("invalid model") || lower.contains("unknown model") || lower.contains("unsupported model") {
                return (.modelUnavailable, 0.94)
            }
            if lower.contains("workspace") && (lower.contains("missing") || lower.contains("unavailable") || lower.contains("not exist") || lower.contains("not found")) {
                return (.workspaceUnavailable, 0.95)
            }
            if lower.contains("invalid configuration") || lower.contains("missing executable") || lower.contains("unknown flag") {
                return (.invalidConfiguration, 0.92)
            }
            if lower.contains("context") || lower.contains("token limit") || lower.contains("too long") {
                return (.contextLimit, 0.90)
            }
            if lower.contains("malformed") || lower.contains("parse") || lower.contains("decode") || lower.contains("invalid json") {
                return (.responseParseFailure, 0.90)
            }
            if lower.contains("out of memory") || lower.contains("oom") || lower.contains("resource exhaustion") {
                return (.resourceExhaustion, 0.92)
            }
            if lower.contains("network") || lower.contains("dns") || lower.contains("connection refused") || lower.contains("econnreset") {
                return (.networkFailure, 0.92)
            }
            if lower.contains("provider unavailable") || lower.contains("503") || lower.contains("502") || lower.contains("service unavailable") {
                return (.providerUnavailable, 0.90)
            }
            if lower.contains("tool") && lower.contains("fail") {
                return (.toolExecutionFailure, 0.88)
            }
            if lower.contains("acceptance criteria") || lower.contains("no implementation evidence") {
                return (.acceptanceCriteriaFailed, 0.92)
            }
            if lower.contains("quality") && lower.contains("reject") {
                return (.qualityRejection, 0.90)
            }
            if let code = exitCode, code != 0 {
                return (.processCrash, 0.85)
            }
            return (.unknownFailure, 0.65)
        }()

        return StandardFailureClassification(
            taxonomy: match.0,
            confidence: match.1,
            evidence: errorMessage,
            policy: match.0.recoveryPolicy
        )
    }
}

// MARK: - Section 5: Separate Timeout Classes & Activity-Aware Deadline Monitor

public enum TimeoutClassKind: String, Codable, Sendable, CaseIterable, Hashable {
    case processInit = "process_init"
    case authAndConnection = "auth_and_connection"
    case firstMeaningfulActivity = "first_meaningful_activity"
    case inactivity = "inactivity"
    case toolExecution = "tool_execution"
    case taskDuration = "task_duration"
    case workflowBudget = "workflow_budget"
}

public struct ProviderTimeoutConfiguration: Codable, Sendable, Equatable {
    public var processInitSeconds: Double
    public var authAndConnectionSeconds: Double
    public var firstMeaningfulActivitySeconds: Double
    public var inactivitySeconds: Double
    public var toolExecutionSeconds: Double
    public var standardCodingTaskSeconds: Double
    public var complexImplementationTaskSeconds: Double
    public var workflowBudgetSeconds: Double
    public var maxTransientRetries: Int

    public init(
        processInitSeconds: Double = 15,
        authAndConnectionSeconds: Double = 20,
        firstMeaningfulActivitySeconds: Double = 120,
        inactivitySeconds: Double = 180,
        toolExecutionSeconds: Double = 300,
        standardCodingTaskSeconds: Double = 1200,
        complexImplementationTaskSeconds: Double = 2700,
        workflowBudgetSeconds: Double = 3600,
        maxTransientRetries: Int = 2
    ) {
        self.processInitSeconds = processInitSeconds
        self.authAndConnectionSeconds = authAndConnectionSeconds
        self.firstMeaningfulActivitySeconds = firstMeaningfulActivitySeconds
        self.inactivitySeconds = inactivitySeconds
        self.toolExecutionSeconds = toolExecutionSeconds
        self.standardCodingTaskSeconds = standardCodingTaskSeconds
        self.complexImplementationTaskSeconds = complexImplementationTaskSeconds
        self.workflowBudgetSeconds = workflowBudgetSeconds
        self.maxTransientRetries = maxTransientRetries
    }
}

public struct ActivityAwareDeadlineMonitor: Sendable {
    public let config: ProviderTimeoutConfiguration
    public let isComplexTask: Bool
    public let startedAt: Date
    public private(set) var firstMeaningfulActivityAt: Date?
    public private(set) var lastMeaningfulActivityAt: Date
    public private(set) var isToolExecuting: Bool = false
    public private(set) var toolStartedAt: Date?

    public init(config: ProviderTimeoutConfiguration = ProviderTimeoutConfiguration(), isComplexTask: Bool = false, startedAt: Date = Date()) {
        self.config = config
        self.isComplexTask = isComplexTask
        self.startedAt = startedAt
        self.lastMeaningfulActivityAt = startedAt
    }

    public mutating func recordActivity(at date: Date = Date(), isToolCall: Bool = false) {
        if firstMeaningfulActivityAt == nil {
            firstMeaningfulActivityAt = date
        }
        lastMeaningfulActivityAt = date
        if isToolCall {
            isToolExecuting = true
            toolStartedAt = date
        }
    }

    public mutating func recordToolFinished(at date: Date = Date()) {
        isToolExecuting = false
        toolStartedAt = nil
        lastMeaningfulActivityAt = date
    }

    public func checkExpired(at now: Date = Date()) -> TimeoutClassKind? {
        let totalLimit = isComplexTask ? config.complexImplementationTaskSeconds : config.standardCodingTaskSeconds
        if now.timeIntervalSince(startedAt) > totalLimit {
            return .taskDuration
        }
        if firstMeaningfulActivityAt == nil && now.timeIntervalSince(startedAt) > config.firstMeaningfulActivitySeconds {
            return .firstMeaningfulActivity
        }
        if isToolExecuting, let ts = toolStartedAt, now.timeIntervalSince(ts) > config.toolExecutionSeconds {
            return .toolExecution
        }
        if !isToolExecuting && now.timeIntervalSince(lastMeaningfulActivityAt) > config.inactivitySeconds {
            return .inactivity
        }
        return nil
    }
}

// MARK: - Section 2 & 3: Centralized Model Capability & Effort Resolution

public enum InvalidModelConfigurationError: Error, Sendable, Equatable, LocalizedError {
    case conflictingEffortFlag(providerID: String, modelID: String, embeddedEffort: String, requestedEffort: String)
    case unsupportedFlag(providerID: String, flag: String)

    public var errorDescription: String? {
        switch self {
        case .conflictingEffortFlag(let provider, let model, let emb, let req):
            return "Invalid model configuration for \(provider): model '\(model)' already embeds reasoning effort '\(emb)' and conflicts with independent effort '\(req)'."
        case .unsupportedFlag(let provider, let flag):
            return "Unsupported CLI flag '\(flag)' for provider '\(provider)'."
        }
    }
}

public enum CanonicalModelEffortResolver {
    private static let embeddedSuffixes = ["-minimal", "-low", "-medium", "-high", ":minimal", ":low", ":medium", ":high"]

    public static func hasEmbeddedReasoningEffort(_ modelID: String) -> (hasEmbedded: Bool, embeddedEffort: String?, baseModelID: String) {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        for suffix in embeddedSuffixes where lower.hasSuffix(suffix) {
            let eff = String(suffix.dropFirst())
            let base = String(trimmed.dropLast(suffix.count))
            return (true, eff, base)
        }
        return (false, nil, trimmed)
    }
}

public struct ProviderCLICapabilityProfile: Codable, Sendable, Equatable {
    public var providerID: String
    public var cliVersion: String
    public var supportedFlags: Set<String>
    public var supportsIndependentEffortFlag: Bool
    public var maxContextTokens: Int
    public var maxOutputTokens: Int
    public var approvedFallbackModels: [String]
}

public enum CentralizedProviderCapabilityValidator {
    public static let profiles: [String: ProviderCLICapabilityProfile] = [
        "agy": ProviderCLICapabilityProfile(
            providerID: "agy",
            cliVersion: "1.5.19",
            supportedFlags: ["--model", "--disable-slash-commands", "--effort", "--output-format", "--add-dir", "--conversation", "-p"],
            supportsIndependentEffortFlag: true,
            maxContextTokens: 1_000_000,
            maxOutputTokens: 65_536,
            approvedFallbackModels: ["gemini-4-neon-high", "gemini-4-hydrogen-high", "gemini-4-hydrogen-low"]
        ),
        "codex": ProviderCLICapabilityProfile(
            providerID: "codex",
            cliVersion: "0.1.0",
            supportedFlags: ["exec", "--skip-git-repo-check", "--ephemeral", "-s", "--color", "-c", "-C", "--model"],
            supportsIndependentEffortFlag: true,
            maxContextTokens: 256_000,
            maxOutputTokens: 32_768,
            approvedFallbackModels: ["gpt-6-astra"]
        ),
        "claude": ProviderCLICapabilityProfile(
            providerID: "claude",
            cliVersion: "1.0.0",
            supportedFlags: ["-p", "--model", "--output-format"],
            supportsIndependentEffortFlag: false,
            maxContextTokens: 200_000,
            maxOutputTokens: 32_768,
            approvedFallbackModels: ["claude-sonnet-5-5-high", "claude-opus-5-5-high"]
        ),
        "qwen_code_cli": ProviderCLICapabilityProfile(
            providerID: "qwen_code_cli",
            cliVersion: "1.0.0",
            supportedFlags: ["--bare", "--safe-mode", "--auth-type", "-m", "--system-prompt", "--approval-mode", "--max-session-turns", "--output-format", "--openai-base-url", "--openai-api-key", "--exclude-tools", "--allowed-tools", "--max-tool-calls"],
            supportsIndependentEffortFlag: false,
            maxContextTokens: 131_072,
            maxOutputTokens: 16_384,
            approvedFallbackModels: ["qwen3-30b-a3b", "qwen3-coder:30b"]
        )
    ]
}

public enum CanonicalProviderInvocationBuilder {
    public static func buildCLIArguments(
        providerID: String,
        modelID: String,
        prompt: String,
        workingDirectory: String = "",
        requestedEffort: String? = nil,
        outputFormat: AntigravityOutputFormat = .text,
        conversationID: String? = nil
    ) -> [String] {
        let p = providerID.lowercased()
        switch p {
        case "agy", "antigravity", "gemini":
            return AntigravityInvocationSpec(
                modelID: modelID,
                prompt: prompt,
                workingDirectory: workingDirectory,
                effort: requestedEffort ?? "medium",
                outputFormat: outputFormat,
                conversationID: conversationID
            ).buildArguments()
        case "claude":
            let lowerM = modelID.lowercased()
            let mappedModel = lowerM.contains("opus") ? "opus" : (lowerM.contains("sonnet") ? "sonnet" : modelID)
            return ["-p", prompt, "--model", mappedModel]
        case "codex":
            var args = ["exec", "--skip-git-repo-check", "--ephemeral", "-s", "read-only", "--color", "never"]
            let effortInfo = CanonicalModelEffortResolver.hasEmbeddedReasoningEffort(modelID)
            if !effortInfo.hasEmbedded {
                let eff = requestedEffort ?? "low"
                args.append(contentsOf: ["-c", "model_reasoning_effort=\"\(eff)\""])
            }
            if !workingDirectory.isEmpty && workingDirectory != "/" {
                args.append(contentsOf: ["-C", workingDirectory])
            }
            args.append(prompt)
            return args
        default:
            return ["--disable-slash-commands", "-p", prompt]
        }
    }

    /// Validates a final CLI argument vector before process launch so conflicting
    /// `--model <embedded-effort>` + `--effort` invocations are caught deterministically.
    public static func validateArgumentVector(_ args: [String], providerID: String) throws {
        var modelArg: String?
        var effortArg: String?
        for i in args.indices {
            if (args[i] == "--model" || args[i] == "-m"), i + 1 < args.count {
                modelArg = args[i + 1]
            }
            if args[i] == "--effort", i + 1 < args.count {
                effortArg = args[i + 1]
            }
        }
        if let modelArg, let effortArg {
            let info = CanonicalModelEffortResolver.hasEmbeddedReasoningEffort(modelArg)
            if info.hasEmbedded {
                throw InvalidModelConfigurationError.conflictingEffortFlag(
                    providerID: providerID,
                    modelID: modelArg,
                    embeddedEffort: info.embeddedEffort ?? "embedded",
                    requestedEffort: effortArg
                )
            }
        }
    }
}

// MARK: - Section 4: Repaired Antigravity (`agy`) Adapter & Stream Parser

public enum AntigravityOutputFormat: String, Codable, Sendable {
    case streamJSON = "stream-json"
    case json = "json"
    case text = "text"
}

public struct AntigravityInvocationSpec: Codable, Sendable, Equatable {
    public var executablePath: String
    public var modelID: String
    public var prompt: String
    public var workingDirectory: String
    public var effort: String
    public var outputFormat: AntigravityOutputFormat
    public var conversationID: String?
    public var cliVersion: String

    public init(
        executablePath: String = "/Users/wael/.local/bin/agy",
        modelID: String,
        prompt: String,
        workingDirectory: String,
        effort: String = "medium",
        outputFormat: AntigravityOutputFormat = .streamJSON,
        conversationID: String? = nil,
        cliVersion: String = "1.5.19"
    ) {
        self.executablePath = executablePath
        self.modelID = modelID
        self.prompt = prompt
        self.workingDirectory = workingDirectory
        self.effort = effort
        self.outputFormat = outputFormat
        self.conversationID = conversationID
        self.cliVersion = cliVersion
    }

    public func buildArguments() -> [String] {
        var args: [String] = []
        if !modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args.append(contentsOf: ["--model", modelID])
        }
        args.append("--disable-slash-commands")
        // Do NOT inject --effort when the model identifier already embeds reasoning effort (e.g. gemini-4-argon-high)
        let effortInfo = CanonicalModelEffortResolver.hasEmbeddedReasoningEffort(modelID)
        if !effortInfo.hasEmbedded && !effort.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args.append(contentsOf: ["--effort", effort])
        }
        args.append(contentsOf: ["--output-format", outputFormat.rawValue])
        if !workingDirectory.isEmpty && workingDirectory != "/" {
            args.append(contentsOf: ["--add-dir", workingDirectory])
        }
        if let conversationID, !conversationID.isEmpty {
            args.append(contentsOf: ["--conversation", conversationID])
        }
        args.append(contentsOf: ["-p", prompt])
        return args
    }
}

public struct AntigravityParsedStreamState: Sendable, Equatable {
    public var accumulatedText: String = ""
    public var conversationID: String?
    public var toolCallsObserved: Int = 0
    public var inputTokens: Int = 0
    public var outputTokens: Int = 0
    public var meaningfulEventCount: Int = 0
    public var permissionDeniedDetected: Bool = false
    public var permissionDeniedReason: String?
    public var parseErrors: [String] = []
    public var terminalResultReceived: Bool = false
}

public enum AntigravityStreamParser {
    private static let permissionMarkers = [
        "permission denied",
        "operation not permitted",
        "approval required",
        "cannot write to protected",
        "access denied"
    ]

    public static func consumeLine(_ line: String, into state: inout AntigravityParsedStreamState) -> (isMeaningfulActivity: Bool, isToolEvent: Bool) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (false, false) }

        if trimmed.hasPrefix("{") {
            guard let data = trimmed.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                state.parseErrors.append("Malformed JSON stream event: \(trimmed.prefix(120))")
                return (false, false)
            }

            if let cid = obj["conversation_id"] as? String ?? obj["conversationId"] as? String, !cid.isEmpty {
                state.conversationID = cid
            }

            let type = (obj["type"] as? String ?? "").lowercased()
            if type == "tool_call" || type == "tool_use" || type == "tool_result" {
                state.toolCallsObserved += 1
                state.meaningfulEventCount += 1
                return (true, true)
            }
            if type == "heartbeat" || type == "ping" || type == "thinking" {
                state.meaningfulEventCount += 1
                return (true, false)
            }

            if let usage = obj["usage"] as? [String: Any] {
                state.inputTokens = max(state.inputTokens, usage["input_tokens"] as? Int ?? 0)
                state.outputTokens = max(state.outputTokens, usage["output_tokens"] as? Int ?? 0)
            }

            let chunk = (obj["delta"] as? String)
                ?? (obj["text"] as? String)
                ?? (obj["content"] as? String)
                ?? (obj["result"] as? String)
                ?? ""
            if type == "result" || type == "done" || type == "message_stop" {
                state.terminalResultReceived = true
            }
            if !chunk.isEmpty {
                // Prevent Incident G: if terminal result event repeats already-streamed delta text, do not append duplicate copy
                if state.terminalResultReceived && !state.accumulatedText.isEmpty && (state.accumulatedText.contains(chunk) || chunk.hasPrefix(state.accumulatedText)) {
                    if chunk.count > state.accumulatedText.count && chunk.hasPrefix(state.accumulatedText) {
                        state.accumulatedText = chunk
                    }
                    state.meaningfulEventCount += 1
                    return (true, false)
                }
                state.accumulatedText += chunk
                state.meaningfulEventCount += 1
                checkPermissionDenial(in: chunk, state: &state)
                return (true, false)
            }
            // Empty intermediate JSON event (e.g., {"type":"message_start"}) is NOT a failure
            return (false, false)
        } else {
            state.accumulatedText += (state.accumulatedText.isEmpty ? "" : "\n") + trimmed
            state.meaningfulEventCount += 1
            checkPermissionDenial(in: trimmed, state: &state)
            return (true, false)
        }
    }

    private static func checkPermissionDenial(in text: String, state: inout AntigravityParsedStreamState) {
        let lower = text.lowercased()
        if permissionMarkers.contains(where: lower.contains) {
            state.permissionDeniedDetected = true
            state.permissionDeniedReason = text
        }
    }
}

public protocol AntigravityProcessTransport: Sendable {
    func execute(spec: AntigravityInvocationSpec, timeoutSeconds: Double) async -> (exitCode: Int32, stdoutLines: [String], stderrLines: [String], timedOut: Bool)
}

public struct LiveProcessAntigravityTransport: AntigravityProcessTransport {
    public init() {}
    public func execute(spec: AntigravityInvocationSpec, timeoutSeconds: Double) async -> (exitCode: Int32, stdoutLines: [String], stderrLines: [String], timedOut: Bool) {
        var out: [String] = []
        var err: [String] = []
        var code: Int32 = -1
        do {
            for try await item in ProcessRunner.stream(spec.executablePath, spec.buildArguments(), timeout: timeoutSeconds) {
                switch item {
                case .stdout(let l): out.append(l)
                case .stderr(let l): err.append(l)
                case .exit(let c): code = c
                }
            }
            return (code, out, err, false)
        } catch {
            return (code, out, err + [error.localizedDescription], error.localizedDescription.lowercased().contains("timed out"))
        }
    }
}

public struct AntigravityExecutionOutcome: Codable, Sendable, Equatable {
    public var succeeded: Bool
    public var outputText: String
    public var conversationID: String?
    public var inputTokens: Int
    public var outputTokens: Int
    public var toolCallsObserved: Int
    public var firstResponseLatencySeconds: Double?
    public var totalDurationSeconds: Double
    public var failure: StandardFailureClassification?
    public var sanitizedArgs: [String]
}

public struct AntigravityCLIAdapter: Sendable {
    public let transport: any AntigravityProcessTransport
    public let timeoutConfig: ProviderTimeoutConfiguration

    public init(
        transport: any AntigravityProcessTransport = LiveProcessAntigravityTransport(),
        timeoutConfig: ProviderTimeoutConfiguration = ProviderTimeoutConfiguration()
    ) {
        self.transport = transport
        self.timeoutConfig = timeoutConfig
    }

    public func preflight(executablePath: String, workingDirectory: String) -> StandardFailureClassification? {
        if workingDirectory.isEmpty || !FileManager.default.fileExists(atPath: workingDirectory) {
            return StandardFailureClassifier.classify(errorMessage: "Workspace directory unavailable: \(workingDirectory)")
        }
        if !executablePath.hasPrefix("mock://") && !FileManager.default.isExecutableFile(atPath: executablePath) {
            return StandardFailureClassifier.classify(errorMessage: "Invalid configuration: missing executable at \(executablePath)")
        }
        return nil
    }

    public func run(spec: AntigravityInvocationSpec, isComplexTask: Bool = false) async -> AntigravityExecutionOutcome {
        let start = Date()
        if let preflightErr = preflight(executablePath: spec.executablePath, workingDirectory: spec.workingDirectory) {
            return AntigravityExecutionOutcome(
                succeeded: false,
                outputText: "",
                conversationID: spec.conversationID,
                inputTokens: 0,
                outputTokens: 0,
                toolCallsObserved: 0,
                firstResponseLatencySeconds: nil,
                totalDurationSeconds: 0,
                failure: preflightErr,
                sanitizedArgs: spec.buildArguments()
            )
        }

        let deadline = isComplexTask ? timeoutConfig.complexImplementationTaskSeconds : timeoutConfig.standardCodingTaskSeconds
        let res = await transport.execute(spec: spec, timeoutSeconds: deadline)
        let elapsed = Date().timeIntervalSince(start)

        var parsed = AntigravityParsedStreamState()
        for line in res.stdoutLines {
            _ = AntigravityStreamParser.consumeLine(line, into: &parsed)
        }

        if parsed.permissionDeniedDetected {
            let cls = StandardFailureClassifier.classify(
                errorMessage: parsed.permissionDeniedReason ?? "Permission denied during Antigravity execution",
                exitCode: res.exitCode
            )
            return AntigravityExecutionOutcome(
                succeeded: false,
                outputText: parsed.accumulatedText,
                conversationID: parsed.conversationID ?? spec.conversationID,
                inputTokens: parsed.inputTokens,
                outputTokens: parsed.outputTokens,
                toolCallsObserved: parsed.toolCallsObserved,
                firstResponseLatencySeconds: elapsed,
                totalDurationSeconds: elapsed,
                failure: cls,
                sanitizedArgs: spec.buildArguments()
            )
        }

        if res.timedOut {
            let cls = StandardFailureClassifier.classify(errorMessage: "Timed out after \(Int(deadline))s", timeoutKind: .taskDuration)
            return AntigravityExecutionOutcome(
                succeeded: false,
                outputText: parsed.accumulatedText,
                conversationID: parsed.conversationID ?? spec.conversationID,
                inputTokens: parsed.inputTokens,
                outputTokens: parsed.outputTokens,
                toolCallsObserved: parsed.toolCallsObserved,
                firstResponseLatencySeconds: nil,
                totalDurationSeconds: elapsed,
                failure: cls,
                sanitizedArgs: spec.buildArguments()
            )
        }

        if res.exitCode != 0 || parsed.accumulatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let combinedErr = (res.stderrLines + parsed.parseErrors).joined(separator: " | ")
            let msg = combinedErr.isEmpty ? "Process exited \(res.exitCode) with empty output" : combinedErr
            let cls = StandardFailureClassifier.classify(errorMessage: msg, exitCode: res.exitCode)
            return AntigravityExecutionOutcome(
                succeeded: false,
                outputText: parsed.accumulatedText,
                conversationID: parsed.conversationID ?? spec.conversationID,
                inputTokens: parsed.inputTokens,
                outputTokens: parsed.outputTokens,
                toolCallsObserved: parsed.toolCallsObserved,
                firstResponseLatencySeconds: nil,
                totalDurationSeconds: elapsed,
                failure: cls,
                sanitizedArgs: spec.buildArguments()
            )
        }

        return AntigravityExecutionOutcome(
            succeeded: true,
            outputText: parsed.accumulatedText,
            conversationID: parsed.conversationID ?? spec.conversationID,
            inputTokens: parsed.inputTokens,
            outputTokens: max(parsed.outputTokens, parsed.accumulatedText.split(whereSeparator: \.isWhitespace).count),
            toolCallsObserved: parsed.toolCallsObserved,
            firstResponseLatencySeconds: elapsed,
            totalDurationSeconds: elapsed,
            failure: nil,
            sanitizedArgs: spec.buildArguments()
        )
    }
}

// MARK: - Section 6 & 12: Execution-Mode Semantics & Verification Gate

public enum ExecutionOperatingMode: String, Codable, Sendable, CaseIterable, Hashable {
    case planning = "Planning"
    case implementation = "Implementation"
    case independentQualityVerification = "Independent Quality Verification"
    case continuousImprovement = "Continuous Improvement"
    case fullLifecycleOrchestration = "Full Lifecycle Orchestration"
}

public enum RunExecutionVerificationStatus: Codable, Sendable, Equatable, Hashable {
    case planningComplete
    case executionComplete
    case executionBlocked(reason: String)
    case verificationPending
    case verifiedSuccess(evidence: [String])
    case awaitingHumanAcceptance

    public var displayLabel: String {
        switch self {
        case .planningComplete: "Planning Complete"
        case .executionComplete: "Execution Complete"
        case .executionBlocked(let r): "Execution Blocked: \(r)"
        case .verificationPending: "Verification Pending"
        case .verifiedSuccess(let ev): "Verified Success (\(ev.count) evidence)"
        case .awaitingHumanAcceptance: "Awaiting Human Acceptance"
        }
    }
}

public enum ExecutionModeVerifier {
    public static func verify(
        mode: ExecutionOperatingMode,
        workspacePath: String,
        modelTextResponse: String,
        modifiedFiles: [String],
        buildAndTestPassed: Bool,
        generatedArtifacts: [String] = [],
        commitSHA: String? = nil,
        criteriaAlreadySatisfiedEvidence: [String] = []
    ) -> (status: RunExecutionVerificationStatus, failure: StandardFailureClassification?) {
        if workspacePath.isEmpty || !FileManager.default.fileExists(atPath: workspacePath) {
            let f = StandardFailureClassifier.classify(errorMessage: "Workspace unavailable at '\(workspacePath)'")
            return (.executionBlocked(reason: f.evidence), f)
        }

        // A raw task decomposition is an intermediate artifact in every mode, never a deliverable.
        if PlannerResponseContract.classify(modelTextResponse) == .taskDecomposition {
            let reason = "Final output is unexecuted planner JSON (task decomposition)"
            return (.executionBlocked(reason: reason), StandardFailureClassifier.classify(errorMessage: reason))
        }

        if mode == .planning {
            let hasPlan = !modelTextResponse.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return hasPlan
                ? (.planningComplete, nil)
                : (.executionBlocked(reason: "Planner produced empty plan"), StandardFailureClassifier.classify(errorMessage: "Empty planner output"))
        }

        if mode == .implementation || mode == .fullLifecycleOrchestration {
            var evidence: [String] = []
            if !modifiedFiles.isEmpty { evidence.append("git_diff:\(modifiedFiles.count)_files") }
            if buildAndTestPassed { evidence.append("build_and_tests_passed") }
            if !generatedArtifacts.isEmpty { evidence.append("artifacts:\(generatedArtifacts.count)") }
            if let sha = commitSHA, !sha.isEmpty { evidence.append("commit:\(sha)") }
            if !criteriaAlreadySatisfiedEvidence.isEmpty { evidence.append(contentsOf: criteriaAlreadySatisfiedEvidence) }

            if evidence.isEmpty {
                let f = StandardFailureClassifier.classify(errorMessage: "No implementation evidence: model returned prose text without repository changes, build/test results, or verified artifacts")
                return (.verificationPending, f)
            }
            return (.verifiedSuccess(evidence: evidence), nil)
        }

        return (.executionComplete, nil)
    }
}

// MARK: - Section 8 & 9: Provider-Neutral Routing & Adaptive Recovery

public enum ProviderSelectionPolicy: Codable, Sendable, Equatable, Hashable {
    case strictlyPinned(providerID: String, modelID: String)
    case preferredProvider(providerID: String, modelID: String)
    case adaptiveSelection
    case localFirst
    case costOptimized
    case qualityOptimized
    case latencyOptimized
    case independentMultiProviderVerification(authorProviderID: String)
}

public struct ProviderEndpointCandidate: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(providerID):\(modelID)@\(hostID)" }
    public var providerID: String
    public var modelID: String
    public var hostID: String
    public var isCloud: Bool
    public var isOnline: Bool
    public var supportsTools: Bool
    public var verifiedCompletionRate: Double
    public var taskQualityScore: Double
    public var runtimeReliability: Double
    public var averageLatencySeconds: Double
    public var estimatedCostUSD: Double
    public var remainingQuotaFraction: Double
    public var activeConcurrency: Int
    public var maxConcurrency: Int

    public init(
        providerID: String, modelID: String, hostID: String, isCloud: Bool, isOnline: Bool = true,
        supportsTools: Bool = true, verifiedCompletionRate: Double = 0.85, taskQualityScore: Double = 0.85,
        runtimeReliability: Double = 0.90, averageLatencySeconds: Double = 10.0, estimatedCostUSD: Double = 0.05,
        remainingQuotaFraction: Double = 1.0, activeConcurrency: Int = 0, maxConcurrency: Int = 4
    ) {
        self.providerID = providerID
        self.modelID = modelID
        self.hostID = hostID
        self.isCloud = isCloud
        self.isOnline = isOnline
        self.supportsTools = supportsTools
        self.verifiedCompletionRate = verifiedCompletionRate
        self.taskQualityScore = taskQualityScore
        self.runtimeReliability = runtimeReliability
        self.averageLatencySeconds = averageLatencySeconds
        self.estimatedCostUSD = estimatedCostUSD
        self.remainingQuotaFraction = remainingQuotaFraction
        self.activeConcurrency = activeConcurrency
        self.maxConcurrency = maxConcurrency
    }
}

public struct ModelSubstitutionAuditRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var timestamp: Date
    public var requestedProviderID: String
    public var requestedModelID: String
    public var executedProviderID: String
    public var executedModelID: String
    public var policy: ProviderSelectionPolicy
    public var reason: String
    public var failureTaxonomy: StandardFailureTaxonomy?
    public var authorized: Bool
}

public struct ProviderRoutingDecision: Codable, Sendable, Equatable {
    public var selected: ProviderEndpointCandidate?
    public var scoresByCandidateID: [String: Double]
    public var excludedReasons: [String: String]
    public var substitutionAudit: ModelSubstitutionAuditRecord?
    public var rationale: String
}

public enum ProviderNeutralRouter {
    public static func select(
        from candidates: [ProviderEndpointCandidate],
        policy: ProviderSelectionPolicy,
        requiresTools: Bool = true,
        openCircuits: Set<String> = []
    ) -> ProviderRoutingDecision {
        var excluded: [String: String] = [:]
        var eligible: [(ProviderEndpointCandidate, Double)] = []

        for c in candidates {
            if !c.isOnline { excluded[c.id] = "Offline"; continue }
            if openCircuits.contains(c.providerID) { excluded[c.id] = "Circuit breaker open"; continue }
            if c.remainingQuotaFraction <= 0.01 { excluded[c.id] = "Quota exhausted"; continue }
            if c.activeConcurrency >= c.maxConcurrency { excluded[c.id] = "At concurrency limit"; continue }
            if requiresTools && !c.supportsTools { excluded[c.id] = "Lacks tool support"; continue }

            if case .strictlyPinned(let p, let m) = policy, (c.providerID != p || c.modelID != m) {
                excluded[c.id] = "Strictly pinned to \(p):\(m)"; continue
            }
            if case .independentMultiProviderVerification(let authorProvider) = policy, c.providerID == authorProvider {
                excluded[c.id] = "Independent verification excludes author provider \(authorProvider)"; continue
            }

            var score = (c.verifiedCompletionRate * 0.35) + (c.taskQualityScore * 0.30) + (c.runtimeReliability * 0.25)
            switch policy {
            case .preferredProvider(let p, let m):
                if c.providerID == p && c.modelID == m { score += 5.0 }
                else if c.providerID == p { score += 2.5 }
            case .localFirst:
                if !c.isCloud { score += 2.0 }
            case .costOptimized:
                score -= c.estimatedCostUSD * 2.0
            case .latencyOptimized:
                score -= min(1.0, c.averageLatencySeconds / 60.0)
            case .qualityOptimized:
                score += c.taskQualityScore * 0.5
            case .strictlyPinned, .adaptiveSelection, .independentMultiProviderVerification:
                break
            }
            eligible.append((c, score))
        }

        let scoreMap = Dictionary(eligible.map { ($0.0.id, $0.1) }, uniquingKeysWith: { max($0, $1) })
        let winner = eligible.max { $0.1 < $1.1 }?.0

        var audit: ModelSubstitutionAuditRecord? = nil
        if case .preferredProvider(let reqP, let reqM) = policy, let w = winner, (w.providerID != reqP || w.modelID != reqM) {
            audit = ModelSubstitutionAuditRecord(
                id: UUID(),
                timestamp: Date(),
                requestedProviderID: reqP,
                requestedModelID: reqM,
                executedProviderID: w.providerID,
                executedModelID: w.modelID,
                policy: policy,
                reason: excluded.values.first ?? "Preferred candidate unavailable; selected highest-ranked eligible alternative",
                failureTaxonomy: nil,
                authorized: true
            )
        }

        return ProviderRoutingDecision(
            selected: winner,
            scoresByCandidateID: scoreMap,
            excludedReasons: excluded,
            substitutionAudit: audit,
            rationale: winner.map { "Selected \($0.providerID):\($0.modelID)@($0.hostID)" } ?? "No eligible candidate"
        )
    }
}

// MARK: - Section 11 & 13: 7-Dimension Learning Ledger & Provider Reliability Dashboard

public struct SeparatedExecutionRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var timestamp: Date
    public var projectID: String
    public var taskClass: String
    public var requestedProviderID: String
    public var requestedModelID: String
    public var executedProviderID: String
    public var executedModelID: String
    public var hostID: String
    public var verifiedSuccess: Bool
    public var failureTaxonomy: StandardFailureTaxonomy?
    public var retryCount: Int
    public var recovered: Bool
    public var firstResponseLatencySeconds: Double
    public var costUSD: Double
    public var intrinsicModelScore: Double?
    public var providerReliabilityScore: Double
    public var adapterReliabilityScore: Double
    public var hostPerformanceScore: Double
    public var promptEffectivenessScore: Double?
    public var recoveryEffectivenessScore: Double?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        projectID: String = "Fleet",
        taskClass: String = "coding",
        requestedProviderID: String,
        requestedModelID: String,
        executedProviderID: String,
        executedModelID: String,
        hostID: String = "local",
        verifiedSuccess: Bool,
        failureTaxonomy: StandardFailureTaxonomy? = nil,
        retryCount: Int = 0,
        recovered: Bool = false,
        firstResponseLatencySeconds: Double = 1.0,
        costUSD: Double = 0.0,
        intrinsicModelScore: Double? = nil,
        providerReliabilityScore: Double = 1.0,
        adapterReliabilityScore: Double = 1.0,
        hostPerformanceScore: Double = 1.0,
        promptEffectivenessScore: Double? = nil,
        recoveryEffectivenessScore: Double? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.projectID = projectID
        self.taskClass = taskClass
        self.requestedProviderID = requestedProviderID
        self.requestedModelID = requestedModelID
        self.executedProviderID = executedProviderID
        self.executedModelID = executedModelID
        self.hostID = hostID
        self.verifiedSuccess = verifiedSuccess
        self.failureTaxonomy = failureTaxonomy
        self.retryCount = retryCount
        self.recovered = recovered
        self.firstResponseLatencySeconds = firstResponseLatencySeconds
        self.costUSD = costUSD
        // Critical rule: infrastructure/provider/adapter failures never penalize intrinsic model quality
        if let f = failureTaxonomy, !f.recoveryPolicy.penalizeIntrinsicModelQuality {
            self.intrinsicModelScore = nil
        } else {
            self.intrinsicModelScore = intrinsicModelScore
        }
        self.providerReliabilityScore = providerReliabilityScore
        self.adapterReliabilityScore = adapterReliabilityScore
        self.hostPerformanceScore = hostPerformanceScore
        self.promptEffectivenessScore = promptEffectivenessScore
        self.recoveryEffectivenessScore = recoveryEffectivenessScore
    }
}

public struct ProviderReliabilityDashboardSnapshot: Codable, Sendable, Equatable {
    public var totalRuns: Int
    public var verifiedTaskSuccessRate: Double
    public var claudeDependencyRatio: Double
    public var unnecessaryFallbackRate: Double
    public var averageRetries: Double
    public var recoverySuccessRate: Double
    public var averageFirstResponseLatencySeconds: Double
    public var costPerVerifiedTaskUSD: Double
    public var requestedProviderCounts: [String: Int]
    public var executedProviderCounts: [String: Int]
    public var failureTaxonomyCounts: [String: Int]
    public var fallbackTransitions: [String: Int]
}

public actor SeparatedProviderLearningLedger {
    private var records: [SeparatedExecutionRecord] = []
    private var substitutions: [ModelSubstitutionAuditRecord] = []

    public init() {}

    public func record(_ entry: SeparatedExecutionRecord) {
        records.append(entry)
    }

    public func recordSubstitution(_ audit: ModelSubstitutionAuditRecord) {
        substitutions.append(audit)
    }

    public func meanIntrinsicModelScore(modelID: String) -> Double? {
        let scores = records.filter { $0.executedModelID == modelID }.compactMap(\.intrinsicModelScore)
        guard !scores.isEmpty else { return nil }
        return scores.reduce(0, +) / Double(scores.count)
    }

    public func dashboardSnapshot(projectID: String? = nil, providerID: String? = nil) -> ProviderReliabilityDashboardSnapshot {
        let filtered = records.filter { r in
            (projectID == nil || r.projectID == projectID) &&
            (providerID == nil || r.requestedProviderID == providerID || r.executedProviderID == providerID)
        }
        let n = max(1, filtered.count)
        let verifiedCount = filtered.filter(\.verifiedSuccess).count
        let claudeCount = filtered.filter { $0.executedProviderID == "claude" }.count
        let fallbackCount = filtered.filter { $0.requestedProviderID != $0.executedProviderID }.count
        let retried = filtered.filter { $0.retryCount > 0 }
        let recoveredCount = retried.filter(\.recovered).count
        let totalCost = filtered.reduce(0.0) { $0 + $1.costUSD }

        var reqCounts: [String: Int] = [:]
        var execCounts: [String: Int] = [:]
        var failCounts: [String: Int] = [:]
        var transCounts: [String: Int] = [:]

        for r in filtered {
            reqCounts[r.requestedProviderID, default: 0] += 1
            execCounts[r.executedProviderID, default: 0] += 1
            if let f = r.failureTaxonomy { failCounts[f.rawValue, default: 0] += 1 }
            if r.requestedProviderID != r.executedProviderID {
                transCounts["\(r.requestedProviderID)->\(r.executedProviderID)", default: 0] += 1
            }
        }

        return ProviderReliabilityDashboardSnapshot(
            totalRuns: filtered.count,
            verifiedTaskSuccessRate: filtered.isEmpty ? 0 : Double(verifiedCount) / Double(n),
            claudeDependencyRatio: filtered.isEmpty ? 0 : Double(claudeCount) / Double(n),
            unnecessaryFallbackRate: filtered.isEmpty ? 0 : Double(fallbackCount) / Double(n),
            averageRetries: filtered.isEmpty ? 0 : Double(filtered.reduce(0) { $0 + $1.retryCount }) / Double(n),
            recoverySuccessRate: retried.isEmpty ? 1.0 : Double(recoveredCount) / Double(retried.count),
            averageFirstResponseLatencySeconds: filtered.isEmpty ? 0 : filtered.reduce(0.0) { $0 + $1.firstResponseLatencySeconds } / Double(n),
            costPerVerifiedTaskUSD: verifiedCount > 0 ? totalCost / Double(verifiedCount) : 0,
            requestedProviderCounts: reqCounts,
            executedProviderCounts: execCounts,
            failureTaxonomyCounts: failCounts,
            fallbackTransitions: transCounts
        )
    }

    public func allSubstitutions() -> [ModelSubstitutionAuditRecord] { substitutions }
}

// MARK: - Section 14: Controlled Comparative Concurrency Experiment

public struct ConcurrencyStepResult: Codable, Sendable, Equatable {
    public var concurrency: Int
    public var succeededCount: Int
    public var failedCount: Int
    public var throughputTasksPerSecond: Double
    public var saturated: Bool
}

public enum ControlledComparativeExperimentRunner {
    public static func runProgressiveConcurrency(
        levels: [Int] = [1, 2, 4, 8],
        executeBatch: (Int) async -> (succeeded: Int, failed: Int, durationSeconds: Double)
    ) async -> [ConcurrencyStepResult] {
        var results: [ConcurrencyStepResult] = []
        var prevThroughput = 0.0
        for level in levels {
            let res = await executeBatch(level)
            let tp = Double(res.succeeded) / max(0.001, res.durationSeconds)
            let failureRate = Double(res.failed) / Double(max(1, res.succeeded + res.failed))
            let saturated = failureRate > 0.25 || (level > 1 && tp <= prevThroughput * 0.95)
            results.append(ConcurrencyStepResult(
                concurrency: level,
                succeededCount: res.succeeded,
                failedCount: res.failed,
                throughputTasksPerSecond: tp,
                saturated: saturated
            ))
            prevThroughput = tp
            if saturated { break }
        }
        return results
    }
}
