import Foundation

// MARK: - Model & Agent Capabilities

public enum ModelCapability: String, Codable, Sendable, CaseIterable, Hashable {
    case generalChat
    case coding
    case reasoning
    case toolCalling
    case structuredOutput
    case vision
    case embedding
}

public struct AdapterAvailability: Equatable, Sendable, Codable {
    public var adapterID: String
    public var isOnline: Bool
    public var isAuthenticated: Bool
    public var discoveredModels: [String]
    public var capabilities: Set<ModelCapability>
    public var errorReason: String?
    public var checkedAt: Date

    public init(adapterID: String, isOnline: Bool, isAuthenticated: Bool, discoveredModels: [String] = [],
                capabilities: Set<ModelCapability> = [], errorReason: String? = nil, checkedAt: Date = Date()) {
        self.adapterID = adapterID
        self.isOnline = isOnline
        self.isAuthenticated = isAuthenticated
        self.discoveredModels = discoveredModels
        self.capabilities = capabilities
        self.errorReason = errorReason
        self.checkedAt = checkedAt
    }
}

public struct ExecutionRequest: Sendable, Equatable, Codable {
    public var id: UUID
    public var model: String
    public var messages: [ChatMessage]
    public var maxTokens: Int
    public var temperature: Double
    public var requiredCapabilities: Set<ModelCapability>

    public init(id: UUID = UUID(), model: String, messages: [ChatMessage], maxTokens: Int = 2048,
                temperature: Double = 0.2, requiredCapabilities: Set<ModelCapability> = [.generalChat]) {
        self.id = id
        self.model = model
        self.messages = messages
        self.maxTokens = maxTokens
        self.temperature = temperature
        self.requiredCapabilities = requiredCapabilities
    }
}

public enum ExecutionChunk: Sendable, Equatable {
    case content(String)
    case reasoning(String)
    case usage(prompt: Int, completion: Int)
}

public struct AdapterLifecycleCapabilities: Codable, Sendable, Equatable {
    public var modelDiscovery: Bool
    public var modelLoading: Bool
    public var modelUnloading: Bool
    public var instanceCreation: Bool
    public var instanceTermination: Bool
    public var concurrencyAdjustment: Bool
    public var requestCancellation: Bool
    public var batching: Bool
    public var memoryTelemetry: Bool
    public var healthMonitoring: Bool

    public init(
        modelDiscovery: Bool = true, modelLoading: Bool = false, modelUnloading: Bool = false,
        instanceCreation: Bool = false, instanceTermination: Bool = false, concurrencyAdjustment: Bool = false,
        requestCancellation: Bool = true, batching: Bool = false, memoryTelemetry: Bool = false,
        healthMonitoring: Bool = true
    ) {
        self.modelDiscovery = modelDiscovery
        self.modelLoading = modelLoading
        self.modelUnloading = modelUnloading
        self.instanceCreation = instanceCreation
        self.instanceTermination = instanceTermination
        self.concurrencyAdjustment = concurrencyAdjustment
        self.requestCancellation = requestCancellation
        self.batching = batching
        self.memoryTelemetry = memoryTelemetry
        self.healthMonitoring = healthMonitoring
    }
}

public protocol InferenceAdapter: Sendable {
    var adapterID: String { get }
    var hostID: String { get }
    var runtimeKind: RuntimeKind? { get }
    var lifecycleCapabilities: AdapterLifecycleCapabilities { get }
    func discoverAvailability() async -> AdapterAvailability
    func stream(_ request: ExecutionRequest) -> AsyncThrowingStream<ExecutionChunk, Error>
}

// MARK: - OpenAI-Compatible / Local HTTP Adapter

public struct OpenAIHTTPAdapter: InferenceAdapter {
    public let adapterID: String
    public let hostID: String
    public let runtimeKind: RuntimeKind?
    public let baseURL: URL
    public let http: HTTPClient
    public let lifecycleCapabilities: AdapterLifecycleCapabilities
    private let chat = ChatClient()

    public init(adapterID: String, hostID: String, runtimeKind: RuntimeKind?, baseURL: URL, timeout: TimeInterval = 5,
                lifecycleCapabilities: AdapterLifecycleCapabilities = AdapterLifecycleCapabilities()) {
        self.adapterID = adapterID
        self.hostID = hostID
        self.runtimeKind = runtimeKind
        self.baseURL = baseURL
        self.http = HTTPClient(timeout: timeout)
        self.lifecycleCapabilities = lifecycleCapabilities
    }

    public func discoverAvailability() async -> AdapterAvailability {
        do {
            let kind = runtimeKind ?? .openaiCompatible
            let snap = try await RuntimeClients.inventory(kind: kind, base: baseURL, http: http)
            return AdapterAvailability(
                adapterID: adapterID,
                isOnline: true,
                isAuthenticated: true,
                discoveredModels: snap.models.map(\.name),
                capabilities: [.generalChat, .coding, .structuredOutput]
            )
        } catch {
            return AdapterAvailability(
                adapterID: adapterID,
                isOnline: false,
                isAuthenticated: false,
                errorReason: error.localizedDescription
            )
        }
    }

    public func stream(_ request: ExecutionRequest) -> AsyncThrowingStream<ExecutionChunk, Error> {
        let stream = chat.stream(base: baseURL, model: request.model, messages: request.messages,
                                 maxTokens: request.maxTokens, temperature: request.temperature)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await ev in stream {
                        switch ev {
                        case .content(let s): continuation.yield(.content(s))
                        case .reasoning(let s): continuation.yield(.reasoning(s))
                        case .usage(let p, let c): continuation.yield(.usage(prompt: p, completion: c))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

// MARK: - Canonical Workspace Boundary Validation

public enum WorkspaceBoundaryValidator {
    /// Validates that `requestedPath` (absolute or relative to `allowedRoot`) resolves canonically
    /// inside `allowedRoot`, rejecting `..` traversal, symlink escapes (including dangling symlinks),
    /// null bytes, and sibling prefix spoofing (e.g. `/rootEvil` vs `/root`).
    public static func validate(
        requestedPath: String,
        allowedRoot: String
    ) -> (isValid: Bool, canonicalPath: String?, reason: String) {
        let trimmedReq = requestedPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRoot = allowedRoot.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedReq.isEmpty, !trimmedRoot.isEmpty else {
            return (false, nil, "Workspace path or allowed root is empty.")
        }
        guard !trimmedReq.contains("\0"), !trimmedRoot.contains("\0") else {
            return (false, nil, "Workspace path contains null byte.")
        }

        let rawComponents = trimmedReq.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if rawComponents.contains("..") {
            return (false, nil, "Parent traversal ('..') is forbidden in workspace path '\(trimmedReq)'.")
        }

        let rootURL = URL(fileURLWithPath: trimmedRoot).standardizedFileURL.resolvingSymlinksInPath()
        let canonicalRoot = rootURL.path

        let baseURL: URL
        let relativeComponents: [String]
        if trimmedReq.hasPrefix("/") {
            baseURL = URL(fileURLWithPath: "/")
            relativeComponents = trimmedReq.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        } else {
            baseURL = rootURL
            relativeComponents = trimmedReq.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        }

        let fm = FileManager.default
        var current = baseURL
        var hasEnteredRoot = isInside(candidatePath: current.path, canonicalRoot: canonicalRoot)
        for comp in relativeComponents {
            if comp == "." { continue }
            current = current.appendingPathComponent(comp)
            // Check explicit symlink destination even if the target does not exist (dangling symlink escape).
            if let linkDest = try? fm.destinationOfSymbolicLink(atPath: current.path) {
                let resolvedDest: URL
                if linkDest.hasPrefix("/") {
                    resolvedDest = URL(fileURLWithPath: linkDest).standardizedFileURL.resolvingSymlinksInPath()
                } else {
                    resolvedDest = current.deletingLastPathComponent().appendingPathComponent(linkDest).standardizedFileURL.resolvingSymlinksInPath()
                }
                if hasEnteredRoot && !isInside(candidatePath: resolvedDest.path, canonicalRoot: canonicalRoot) {
                    return (false, nil, "Symlink '\(current.path)' -> '\(resolvedDest.path)' escapes allowed workspace root '\(canonicalRoot)'.")
                }
                current = resolvedDest
            } else if fm.fileExists(atPath: current.path) {
                let resolved = current.resolvingSymlinksInPath()
                if hasEnteredRoot && !isInside(candidatePath: resolved.path, canonicalRoot: canonicalRoot) {
                    return (false, nil, "Resolved path '\(resolved.path)' escapes allowed workspace root '\(canonicalRoot)'.")
                }
                current = resolved
            }
            if isInside(candidatePath: current.path, canonicalRoot: canonicalRoot) {
                hasEnteredRoot = true
            }
        }

        let finalPath = current.standardizedFileURL.resolvingSymlinksInPath().path
        guard hasEnteredRoot && isInside(candidatePath: finalPath, canonicalRoot: canonicalRoot) else {
            return (false, nil, "Workspace path '\(finalPath)' escapes allowed root '\(canonicalRoot)'.")
        }
        return (true, finalPath, "Workspace inside canonical root '\(canonicalRoot)'.")
    }

    private static func isInside(candidatePath: String, canonicalRoot: String) -> Bool {
        if candidatePath == canonicalRoot { return true }
        let prefix = canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/"
        return candidatePath.hasPrefix(prefix)
    }
}

// MARK: - Execution Permissions & Process Correlation

public enum ExecutionPermissionMode: String, Codable, Sendable, CaseIterable {
    case readOnlyPlanning = "plan"
    case writeEnabledImplementation = "auto-edit"
}

public struct CLIProcessCorrelation: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var adapterID: String
    public var executablePath: String
    public var arguments: [String]
    public var workingDirectory: String?
    public var permissionMode: ExecutionPermissionMode
    public var processIdentifier: Int32?
    public var sessionID: String?
    public var modelID: String
    public var startedAt: Date
    public var completedAt: Date?
    public var durationMs: Double
    public var exitCode: Int32?
    public var inputTokens: Int
    public var outputTokens: Int
    public var totalTokens: Int
    public var tokensMeasured: Bool
    public var retryCount: Int
    public var timedOut: Bool
    public var cancelled: Bool
    public var errorMessage: String?

    public init(
        id: UUID = UUID(),
        adapterID: String,
        executablePath: String,
        arguments: [String],
        workingDirectory: String? = nil,
        permissionMode: ExecutionPermissionMode = .readOnlyPlanning,
        processIdentifier: Int32? = nil,
        sessionID: String? = nil,
        modelID: String,
        startedAt: Date = Date(),
        completedAt: Date? = nil,
        durationMs: Double = 0,
        exitCode: Int32? = nil,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        totalTokens: Int = 0,
        tokensMeasured: Bool = false,
        retryCount: Int = 0,
        timedOut: Bool = false,
        cancelled: Bool = false,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.adapterID = adapterID
        self.executablePath = executablePath
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.permissionMode = permissionMode
        self.processIdentifier = processIdentifier
        self.sessionID = sessionID
        self.modelID = modelID
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.durationMs = durationMs
        self.exitCode = exitCode
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
        self.tokensMeasured = tokensMeasured
        self.retryCount = retryCount
        self.timedOut = timedOut
        self.cancelled = cancelled
        self.errorMessage = errorMessage
    }
}

// MARK: - Qwen Code CLI Stream-JSON Parser

public struct QwenCLIStreamState: Sendable, Equatable {
    public var sessionID: String?
    public var model: String?
    public var permissionMode: String?
    public var contentText: String = ""
    public var reasoningText: String = ""
    public var inputTokens: Int = 0
    public var outputTokens: Int = 0
    public var totalTokens: Int = 0
    public var tokensMeasured: Bool = false
    public var isError: Bool = false
    public var errorMessage: String?
}

public enum QwenCLIStreamParser {
    public static func consumeLine(_ line: String, into state: inout QwenCLIStreamState) -> [ExecutionChunk] {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.hasPrefix("{") || trimmed.hasPrefix("[") else {
            return []
        }
        guard let data = trimmed.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }

        if let arr = json as? [[String: Any]] {
            var chunks: [ExecutionChunk] = []
            for item in arr {
                chunks.append(contentsOf: consumeObject(item, into: &state))
            }
            return chunks
        }
        if let obj = json as? [String: Any] {
            return consumeObject(obj, into: &state)
        }
        return []
    }

    private static func consumeObject(_ obj: [String: Any], into state: inout QwenCLIStreamState) -> [ExecutionChunk] {
        var chunks: [ExecutionChunk] = []
        if let sid = obj["session_id"] as? String, !sid.isEmpty {
            state.sessionID = sid
        }
        let type = (obj["type"] as? String ?? "").lowercased()
        let subtype = (obj["subtype"] as? String ?? "").lowercased()

        if type == "system" && subtype == "init" {
            if let m = obj["model"] as? String { state.model = m }
            if let pm = obj["permission_mode"] as? String { state.permissionMode = pm }
            return chunks
        }

        if type == "assistant", let message = obj["message"] as? [String: Any] {
            if let m = message["model"] as? String { state.model = m }
            if let parts = message["content"] as? [[String: Any]] {
                for part in parts {
                    let pType = (part["type"] as? String ?? "").lowercased()
                    if pType == "thinking", let t = part["thinking"] as? String, !t.isEmpty {
                        state.reasoningText += t
                        chunks.append(.reasoning(t))
                    } else if pType == "text", let t = part["text"] as? String, !t.isEmpty {
                        state.contentText += t
                        chunks.append(.content(t))
                    }
                }
            }
            if let usage = message["usage"] as? [String: Any] {
                let inp = usage["input_tokens"] as? Int ?? 0
                let out = usage["output_tokens"] as? Int ?? 0
                let tot = usage["total_tokens"] as? Int ?? (inp + out)
                if inp > 0 || out > 0 {
                    state.inputTokens = max(state.inputTokens, inp)
                    state.outputTokens = max(state.outputTokens, out)
                    state.totalTokens = max(state.totalTokens, tot)
                    state.tokensMeasured = true
                    chunks.append(.usage(prompt: state.inputTokens, completion: state.outputTokens))
                }
            }
            return chunks
        }

        if type == "result" {
            if let errFlag = obj["is_error"] as? Bool, errFlag {
                state.isError = true
                if let errObj = obj["error"] as? [String: Any], let msg = errObj["message"] as? String {
                    state.errorMessage = msg
                }
            }
            if let resText = obj["result"] as? String, !resText.isEmpty, state.contentText.isEmpty {
                state.contentText = resText
                chunks.append(.content(resText))
            }
            if let usage = obj["usage"] as? [String: Any] {
                let inp = usage["input_tokens"] as? Int ?? 0
                let out = usage["output_tokens"] as? Int ?? 0
                let tot = usage["total_tokens"] as? Int ?? (inp + out)
                if inp > 0 || out > 0 {
                    state.inputTokens = max(state.inputTokens, inp)
                    state.outputTokens = max(state.outputTokens, out)
                    state.totalTokens = max(state.totalTokens, tot)
                    state.tokensMeasured = true
                    chunks.append(.usage(prompt: state.inputTokens, completion: state.outputTokens))
                }
            }
        }
        return chunks
    }
}

// MARK: - External Coding Agent CLI Adapter (Qwen Code, Codex, Claude Code, Gemini AGY)

public struct CLIAgentAdapter: InferenceAdapter {
    public let adapterID: String
    public let hostID: String
    public let runtimeKind: RuntimeKind? = nil
    public let lifecycleCapabilities = AdapterLifecycleCapabilities(modelDiscovery: true, modelLoading: false, modelUnloading: false)
    public let executablePath: String
    public let defaultModel: String
    public let argumentsBuilder: @Sendable (ExecutionRequest) -> [String]
    public let environment: [String: String]?
    public let workingDirectory: String?
    public let permissionMode: ExecutionPermissionMode
    public let timeoutSeconds: TimeInterval
    public let authVerifier: (@Sendable () async -> (isAuthenticated: Bool, isOnline: Bool, models: [String], errorReason: String?))?

    public init(
        adapterID: String,
        hostID: String = "macbook_pro",
        executablePath: String,
        defaultModel: String,
        environment: [String: String]? = nil,
        workingDirectory: String? = nil,
        permissionMode: ExecutionPermissionMode = .readOnlyPlanning,
        timeoutSeconds: TimeInterval = 300,
        authVerifier: (@Sendable () async -> (isAuthenticated: Bool, isOnline: Bool, models: [String], errorReason: String?))? = nil,
        argumentsBuilder: @escaping @Sendable (ExecutionRequest) -> [String]
    ) {
        self.adapterID = adapterID
        self.hostID = hostID
        self.executablePath = executablePath
        self.defaultModel = defaultModel
        self.environment = environment
        self.workingDirectory = workingDirectory
        self.permissionMode = permissionMode
        self.timeoutSeconds = timeoutSeconds
        self.authVerifier = authVerifier
        self.argumentsBuilder = argumentsBuilder
    }

    public static func qwenCodeCLI(
        adapterID: String = "qwen_code_cli",
        executablePath: String = "/Users/wael/.local/bin/qwen",
        hostID: String = "macbook",
        model: String = "qwen3.5-4b",
        openAIBaseURL: String? = "http://127.0.0.1:1234/v1",
        openAIAPIKey: String? = "lms",
        permissionMode: ExecutionPermissionMode = .readOnlyPlanning,
        workingDirectory: String? = nil,
        maxToolCalls: Int = 0,
        maxSessionTurns: Int = 1,
        timeoutSeconds: TimeInterval = 60,
        systemPrompt: String = "You are Fleet Meta-Orchestrator. Reply with valid JSON only matching the requested schema.",
        authVerifier: (@Sendable () async -> (isAuthenticated: Bool, isOnline: Bool, models: [String], errorReason: String?))? = nil
    ) -> CLIAgentAdapter {
        CLIAgentAdapter(
            adapterID: adapterID,
            hostID: hostID,
            executablePath: executablePath,
            defaultModel: model,
            environment: nil,
            workingDirectory: workingDirectory,
            permissionMode: permissionMode,
            timeoutSeconds: timeoutSeconds,
            authVerifier: authVerifier
        ) { request in
            let prompt = request.messages.map { "[\($0.role.uppercased())]\n\($0.content)" }.joined(separator: "\n\n")
            let effectiveModel = request.model.isEmpty ? model : request.model
            var args: [String] = [
                "--bare",
                "--safe-mode",
                "--auth-type", "openai",
                "-m", effectiveModel,
                "--system-prompt", systemPrompt,
                "--approval-mode", permissionMode.rawValue,
                "--max-session-turns", "\(max(1, maxSessionTurns))",
                "--output-format", "stream-json"
            ]
            if let base = openAIBaseURL, !base.isEmpty {
                args.append(contentsOf: ["--openai-base-url", base])
            }
            if let key = openAIAPIKey, !key.isEmpty {
                args.append(contentsOf: ["--openai-api-key", key])
            }
            if permissionMode == .readOnlyPlanning {
                args.append(contentsOf: [
                    "--exclude-tools", "read_file,edit,notebook_edit,run_shell_command,get_goal,update_goal",
                    "--max-tool-calls", "0"
                ])
            } else {
                args.append(contentsOf: [
                    "--allowed-tools", "read_file,edit",
                    "--exclude-tools", "run_shell_command,notebook_edit",
                    "--max-tool-calls", "\(max(1, maxToolCalls))"
                ])
            }
            args.append(prompt)
            return args
        }
    }

    public func discoverAvailability() async -> AdapterAvailability {
        let exists = FileManager.default.isExecutableFile(atPath: executablePath)
        guard exists else {
            return AdapterAvailability(
                adapterID: adapterID,
                isOnline: false,
                isAuthenticated: false,
                discoveredModels: [],
                capabilities: [],
                errorReason: "Executable not found at \(executablePath)"
            )
        }

        if let authVerifier {
            let res = await authVerifier()
            return AdapterAvailability(
                adapterID: adapterID,
                isOnline: res.isOnline,
                isAuthenticated: res.isAuthenticated,
                discoveredModels: res.models,
                capabilities: res.isOnline ? [.generalChat, .coding, .reasoning, .structuredOutput] : [],
                errorReason: res.errorReason
            )
        }

        // Inspect credentials/config on disk — executable existence NEVER implies authentication.
        let lower = adapterID.lowercased()
        let home = NSHomeDirectory()
        if lower.contains("qwen") {
            let settingsPath = "\(home)/.qwen/settings.json"
            if let data = try? Data(contentsOf: URL(fileURLWithPath: settingsPath)),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let authType = obj["authType"] as? String, !authType.isEmpty {
                return AdapterAvailability(
                    adapterID: adapterID,
                    isOnline: true,
                    isAuthenticated: true,
                    discoveredModels: [defaultModel],
                    capabilities: [.generalChat, .coding, .reasoning, .structuredOutput]
                )
            }
            return AdapterAvailability(
                adapterID: adapterID,
                isOnline: false,
                isAuthenticated: false,
                discoveredModels: [],
                capabilities: [],
                errorReason: "Qwen authentication not configured in ~/.qwen/settings.json"
            )
        } else if lower.contains("claude") {
            let credPath = "\(home)/.claude/.credentials.json"
            let ok = FileManager.default.fileExists(atPath: credPath)
            return AdapterAvailability(
                adapterID: adapterID,
                isOnline: ok,
                isAuthenticated: ok,
                discoveredModels: ok ? [defaultModel] : [],
                capabilities: ok ? [.generalChat, .coding, .reasoning, .toolCalling] : [],
                errorReason: ok ? nil : "Claude credentials missing at ~/.claude/.credentials.json"
            )
        } else if lower.contains("codex") {
            let authPath = "\(home)/.codex/auth.json"
            let ok = FileManager.default.fileExists(atPath: authPath)
            return AdapterAvailability(
                adapterID: adapterID,
                isOnline: ok,
                isAuthenticated: ok,
                discoveredModels: ok ? [defaultModel] : [],
                capabilities: ok ? [.generalChat, .coding, .reasoning, .toolCalling] : [],
                errorReason: ok ? nil : "Codex auth missing at ~/.codex/auth.json"
            )
        }

        return AdapterAvailability(
            adapterID: adapterID,
            isOnline: false,
            isAuthenticated: false,
            discoveredModels: [],
            capabilities: [],
            errorReason: "Authentication verification required for \(adapterID)"
        )
    }

    public func stream(_ request: ExecutionRequest) -> AsyncThrowingStream<ExecutionChunk, Error> {
        let args = argumentsBuilder(request)
        let workDirURL = workingDirectory.map { URL(fileURLWithPath: $0) }
        let timeout = timeoutSeconds
        let env = environment
        let isQwen = adapterID.lowercased().contains("qwen")
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var stderrLines: [String] = []
                    var qwenState = QwenCLIStreamState()
                    for try await item in ProcessRunner.stream(executablePath, args, timeout: timeout, environment: env, workingDirectory: workDirURL) {
                        switch item {
                        case .stdout(let line):
                            if isQwen, line.trimmingCharacters(in: .whitespaces).hasPrefix("{") || line.trimmingCharacters(in: .whitespaces).hasPrefix("[") {
                                let parsed = QwenCLIStreamParser.consumeLine(line, into: &qwenState)
                                if parsed.isEmpty && qwenState.isError {
                                    throw FleetError(qwenState.errorMessage ?? "Qwen CLI execution error")
                                }
                                for chunk in parsed { continuation.yield(chunk) }
                            } else {
                                continuation.yield(.content(line + "\n"))
                            }
                        case .stderr(let err):
                            stderrLines.append(err)
                        case .exit(let code):
                            if qwenState.isError {
                                throw FleetError(qwenState.errorMessage ?? "Qwen CLI reported error")
                            }
                            if code != 0 {
                                let detail = stderrLines.suffix(6).joined(separator: " | ")
                                throw FleetError("\(adapterID) exited with code \(code)\(detail.isEmpty ? "" : ": \(detail)")")
                            }
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Executes a correlated CLI request with working-directory boundary enforcement,
    /// bounded retries, timeout enforcement, process ID tracking, and token accounting.
    public func executeCorrelated(
        _ request: ExecutionRequest,
        permissionMode: ExecutionPermissionMode? = nil,
        workingDirectory: String? = nil,
        allowedWorkspaceRoot: String? = nil,
        timeoutSeconds: TimeInterval? = nil,
        maxRetries: Int = 1
    ) async throws -> (outputText: String, reasoningText: String, correlation: CLIProcessCorrelation) {
        let effectiveDir = workingDirectory ?? self.workingDirectory
        if let effectiveDir, let root = allowedWorkspaceRoot {
            let check = WorkspaceBoundaryValidator.validate(requestedPath: effectiveDir, allowedRoot: root)
            guard check.isValid else {
                throw FleetError("Workspace boundary violation: \(check.reason)")
            }
        }
        let workURL = effectiveDir.map { URL(fileURLWithPath: $0) }
        let args = argumentsBuilder(request)
        let effectiveTimeout = timeoutSeconds ?? self.timeoutSeconds
        let effectivePerm = permissionMode ?? self.permissionMode
        let isQwen = adapterID.lowercased().contains("qwen")
        let attemptsAllowed = max(1, maxRetries + 1)

        var lastErr: Error?
        for attempt in 1...attemptsAllowed {
            if Task.isCancelled {
                throw FleetError("CLI execution cancelled before attempt \(attempt)")
            }
            let started = Date()
            let pidBox = PIDBox()
            var qwenState = QwenCLIStreamState()
            var rawOut: [String] = []
            var stderrLines: [String] = []
            var exitCode: Int32 = -1
            var timedOut = false
            var cancelled = false

            do {
                for try await item in ProcessRunner.stream(
                    executablePath,
                    args,
                    timeout: effectiveTimeout,
                    environment: environment,
                    workingDirectory: workURL,
                    onProcessStarted: { pidBox.set(pid: $0) }
                ) {
                    switch item {
                    case .stdout(let line):
                        if isQwen, line.trimmingCharacters(in: .whitespaces).hasPrefix("{") || line.trimmingCharacters(in: .whitespaces).hasPrefix("[") {
                            _ = QwenCLIStreamParser.consumeLine(line, into: &qwenState)
                        } else {
                            rawOut.append(line)
                        }
                    case .stderr(let err):
                        stderrLines.append(err)
                    case .exit(let code):
                        exitCode = code
                    }
                }
                let completed = Date()
                let durationMs = completed.timeIntervalSince(started) * 1000.0
                let outText = qwenState.contentText.isEmpty ? rawOut.joined(separator: "\n") : qwenState.contentText
                if qwenState.isError || exitCode != 0 {
                    let msg = qwenState.errorMessage ?? stderrLines.suffix(4).joined(separator: " | ")
                    throw FleetError("\(adapterID) failed (exit \(exitCode)): \(msg)")
                }
                let correlation = CLIProcessCorrelation(
                    id: request.id,
                    adapterID: adapterID,
                    executablePath: executablePath,
                    arguments: args,
                    workingDirectory: effectiveDir,
                    permissionMode: effectivePerm,
                    processIdentifier: pidBox.get(),
                    sessionID: qwenState.sessionID,
                    modelID: qwenState.model ?? (request.model.isEmpty ? defaultModel : request.model),
                    startedAt: started,
                    completedAt: completed,
                    durationMs: durationMs,
                    exitCode: exitCode,
                    inputTokens: qwenState.inputTokens,
                    outputTokens: qwenState.outputTokens,
                    totalTokens: qwenState.totalTokens,
                    tokensMeasured: qwenState.tokensMeasured,
                    retryCount: attempt - 1,
                    timedOut: false,
                    cancelled: false,
                    errorMessage: nil
                )
                return (outText, qwenState.reasoningText, correlation)
            } catch {
                lastErr = error
                let msg = error.localizedDescription.lowercased()
                if msg.contains("timed out") { timedOut = true }
                if msg.contains("cancelled") || Task.isCancelled { cancelled = true }
                if cancelled || attempt == attemptsAllowed {
                    let completed = Date()
                    _ = CLIProcessCorrelation(
                        id: request.id,
                        adapterID: adapterID,
                        executablePath: executablePath,
                        arguments: args,
                        workingDirectory: effectiveDir,
                        permissionMode: effectivePerm,
                        processIdentifier: pidBox.get(),
                        sessionID: qwenState.sessionID,
                        modelID: qwenState.model ?? (request.model.isEmpty ? defaultModel : request.model),
                        startedAt: started,
                        completedAt: completed,
                        durationMs: completed.timeIntervalSince(started) * 1000.0,
                        exitCode: exitCode,
                        inputTokens: qwenState.inputTokens,
                        outputTokens: qwenState.outputTokens,
                        totalTokens: qwenState.totalTokens,
                        tokensMeasured: qwenState.tokensMeasured,
                        retryCount: attempt - 1,
                        timedOut: timedOut,
                        cancelled: cancelled,
                        errorMessage: error.localizedDescription
                    )
                    throw error
                }
            }
        }
        throw lastErr ?? FleetError("\(adapterID) execution failed")
    }
}

private final class PIDBox: @unchecked Sendable {
    private let lock = NSLock()
    private var pid: Int32?
    func set(pid: Int32) { lock.withLock { self.pid = pid } }
    func get() -> Int32? { lock.withLock { pid } }
}
