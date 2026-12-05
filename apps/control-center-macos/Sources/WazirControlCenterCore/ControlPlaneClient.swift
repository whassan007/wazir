import Foundation
import os

public enum ControlPlaneClientError: Error, LocalizedError, Sendable, Equatable {
    case invalidConfiguration(String)
    case remoteNotAuthorized(String)
    case untrustedRedirect(String)
    case missingCredential(identity: String)
    case unauthorized(String)
    case forbidden(String)
    case notFound(String)
    case backendUnavailable(String)
    case timedOut(String)
    case cancelled
    case httpError(statusCode: Int, message: String)
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let msg): return msg
        case .remoteNotAuthorized(let url): return "Remote control plane '\(url)' is not authorized."
        case .untrustedRedirect(let target): return "Blocked untrusted redirect to '\(target)'."
        case .missingCredential(let identity): return "No credential available for '\(identity)'."
        case .unauthorized(let msg): return "Unauthorized: \(msg)"
        case .forbidden(let msg): return "Forbidden (operator credential required): \(msg)"
        case .notFound(let msg): return "Not found: \(msg)"
        case .backendUnavailable(let msg): return "Backend unavailable: \(msg)"
        case .timedOut(let msg): return "Request timed out: \(msg)"
        case .cancelled: return "Request cancelled."
        case .httpError(let code, let msg): return "HTTP \(code): \(msg)"
        case .invalidResponse(let msg): return "Invalid API response: \(msg)"
        }
    }
}

private final class StrictRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    private let allowedIdentity: String
    private let blockedTarget = OSAllocatedUnfairLock<String?>(initialState: nil)

    init(allowedIdentity: String) {
        self.allowedIdentity = allowedIdentity
    }

    func takeBlockedTarget() -> String? {
        blockedTarget.withLock { state in
            let current = state
            state = nil
            return current
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let targetURL = request.url,
              let targetIdentity = ControlPlaneConfiguration.normalizedIdentity(for: targetURL),
              targetIdentity == allowedIdentity else {
            let blocked = request.url?.absoluteString ?? "unknown"
            blockedTarget.withLock { $0 = blocked }
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

public actor ControlPlaneClient {
    public nonisolated let configuration: ControlPlaneConfiguration
    public nonisolated var baseURL: URL { configuration.serverBaseURL }
    public nonisolated var controlCenterURL: URL { configuration.controlCenterBaseURL }

    private let credentialProvider: any CredentialProvider
    private let session: URLSession
    private let sseSession: URLSession
    private let redirectDelegate: StrictRedirectDelegate
    private let decoder: JSONDecoder
    internal let encoder: JSONEncoder

    private var cachedCredential: ResolvedCredential?
    private var credentialLoaded = false

    public init(
        configuration: ControlPlaneConfiguration,
        credentialProvider: any CredentialProvider = DefaultCredentialProvider(),
        sessionConfiguration: URLSessionConfiguration? = nil
    ) {
        self.configuration = configuration
        self.credentialProvider = credentialProvider
        self.redirectDelegate = StrictRedirectDelegate(allowedIdentity: configuration.controlPlaneIdentity)

        let baseConfig = (sessionConfiguration?.copy() as? URLSessionConfiguration) ?? URLSessionConfiguration.ephemeral
        baseConfig.timeoutIntervalForRequest = configuration.requestTimeout
        baseConfig.timeoutIntervalForResource = max(configuration.discoveryTimeout, configuration.inferenceTimeout)
        baseConfig.httpShouldSetCookies = false
        self.session = URLSession(configuration: baseConfig, delegate: redirectDelegate, delegateQueue: nil)

        let sseConfig = (sessionConfiguration?.copy() as? URLSessionConfiguration) ?? URLSessionConfiguration.ephemeral
        sseConfig.timeoutIntervalForRequest = 300
        sseConfig.timeoutIntervalForResource = 3600
        sseConfig.httpShouldSetCookies = false
        self.sseSession = URLSession(configuration: sseConfig, delegate: redirectDelegate, delegateQueue: nil)

        self.decoder = ControlPlaneJSON.makeDecoder()
        self.encoder = ControlPlaneJSON.makeEncoder()
    }

    public init(
        baseURL: URL,
        token: String? = nil,
        role: ControlPlaneRole = .operatorRole,
        allowRemote: Bool = false,
        allowInsecureRemoteHTTP: Bool = false,
        requestTimeout: TimeInterval = 15,
        sessionConfiguration: URLSessionConfiguration? = nil
    ) throws {
        let config = try ControlPlaneConfiguration(
            baseURL: baseURL,
            allowRemote: allowRemote,
            allowInsecureRemoteHTTP: allowInsecureRemoteHTTP,
            requestTimeout: requestTimeout
        )
        let provider: any CredentialProvider
        if let token {
            provider = StaticCredentialProvider(
                token: token,
                role: role,
                boundIdentity: config.controlPlaneIdentity
            )
        } else {
            provider = DefaultCredentialProvider()
        }
        self.init(
            configuration: config,
            credentialProvider: provider,
            sessionConfiguration: sessionConfiguration
        )
    }

    public static func localDefault() throws -> ControlPlaneClient {
        let config = try ControlPlaneConfiguration.resolveDefault()
        return ControlPlaneClient(configuration: config)
    }

    // MARK: - Race-free Credential Resolution

    public func ensureCredentialReady(forceReload: Bool = false) async throws -> ResolvedCredential {
        if credentialLoaded && !forceReload, let cachedCredential {
            guard cachedCredential.boundControlPlaneIdentity == configuration.controlPlaneIdentity else {
                throw ControlPlaneClientError.remoteNotAuthorized(configuration.controlPlaneIdentity)
            }
            return cachedCredential
        }

        let resolved = try await credentialProvider.resolveCredential(for: configuration)
        credentialLoaded = true
        guard let resolved else {
            cachedCredential = nil
            throw ControlPlaneClientError.missingCredential(identity: configuration.controlPlaneIdentity)
        }
        guard resolved.boundControlPlaneIdentity == configuration.controlPlaneIdentity else {
            cachedCredential = nil
            throw ControlPlaneClientError.remoteNotAuthorized(configuration.controlPlaneIdentity)
        }
        cachedCredential = resolved
        return resolved
    }

    public func currentCredentialSummary() -> (role: ControlPlaneRole, source: CredentialSource)? {
        guard let cachedCredential else { return nil }
        return (cachedCredential.role, cachedCredential.source)
    }

    // MARK: - Public Health & Readiness

    public func fetchHealth() async throws -> HealthDTO {
        let url = try configuration.serverURL(path: "/health")
        return try await performRequest(url: url, method: "GET", body: nil as Data?, requiresAuth: false, timeout: configuration.healthTimeout)
    }

    public func fetchReadiness() async throws -> ReadinessDTO {
        let url = try configuration.serverURL(path: "/ready")
        return try await performRequest(url: url, method: "GET", body: nil as Data?, requiresAuth: false, timeout: configuration.healthTimeout)
    }

    // MARK: - Control Center API

    public func fetchOverview() async throws -> OverviewDTO {
        let url = try configuration.controlCenterURL(pathSegments: ["overview"])
        return try await performRequest(url: url, method: "GET", body: nil as Data?, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchFleet() async throws -> FleetResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["fleet"])
        return try await performRequest(url: url, method: "GET", body: nil as Data?, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func discoverFleet(probeInference: Bool = false, timeoutMs: Int? = nil) async throws -> FleetDiscoveryResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["fleet", "discover"])
        let payload = FleetDiscoverRequest(probeInference: probeInference, timeoutMs: timeoutMs)
        let body = try encoder.encode(payload)
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.discoveryTimeout)
    }

    public func fetchMachine(id: String) async throws -> MachineDTO {
        let url = try configuration.controlCenterURL(pathSegments: ["machines", id])
        return try await performRequest(url: url, method: "GET", body: nil as Data?, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchModels() async throws -> ModelsResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["models"])
        return try await performRequest(url: url, method: "GET", body: nil as Data?, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchEndpoints() async throws -> EndpointsResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["endpoints"])
        return try await performRequest(url: url, method: "GET", body: nil as Data?, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func testEndpoint(id: String, probeInference: Bool = false, timeoutMs: Int? = nil) async throws -> EndpointTestResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["endpoints", id, "test"])
        let body = try encoder.encode(EndpointTestRequest(probeInference: probeInference, timeoutMs: timeoutMs))
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.discoveryTimeout)
    }

    public func fetchRuns(limit: Int = 100) async throws -> RunsResponse {
        let url = try configuration.controlCenterURL(
            pathSegments: ["runs"],
            queryItems: [URLQueryItem(name: "limit", value: "\(limit)")]
        )
        return try await performRequest(url: url, method: "GET", body: nil as Data?, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchRunDetail(id: String) async throws -> RunDetailResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["runs", id])
        return try await performRequest(url: url, method: "GET", body: nil as Data?, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func executeRun(_ request: ExecuteRunRequest) async throws -> RunDetailResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["runs"])
        let body = try encoder.encode(request)
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.inferenceTimeout)
    }

    public func pauseRun(id: String) async throws -> RunActionResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["runs", id, "pause"])
        return try await performRequest(url: url, method: "POST", body: nil as Data?, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func resumeRun(id: String) async throws -> RunActionResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["runs", id, "resume"])
        return try await performRequest(url: url, method: "POST", body: nil as Data?, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func cancelRun(id: String) async throws -> RunActionResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["runs", id, "cancel"])
        return try await performRequest(url: url, method: "POST", body: nil as Data?, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchTopology(lens: String = "physical", runId: String? = nil) async throws -> TopologyGraphDTO {
        var query = [URLQueryItem(name: "lens", value: lens)]
        if let runId, !runId.isEmpty {
            query.append(URLQueryItem(name: "runId", value: runId))
        }
        let url = try configuration.controlCenterURL(pathSegments: ["topology"], queryItems: query)
        return try await performRequest(url: url, method: "GET", body: nil as Data?, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchAdapters() async throws -> AdaptersResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["adapters"])
        return try await performRequest(url: url, method: "GET", body: nil as Data?, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchPatterns() async throws -> PatternsResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["patterns"])
        return try await performRequest(url: url, method: "GET", body: nil as Data?, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchConfigs(configId: String = "default") async throws -> ConfigsResponse {
        let url = try configuration.controlCenterURL(
            pathSegments: ["configs"],
            queryItems: [URLQueryItem(name: "configId", value: configId)]
        )
        return try await performRequest(url: url, method: "GET", body: nil as Data?, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchAnalyticsHistory(range: String = "all") async throws -> AnalyticsHistoryResponse {
        let url = try configuration.controlCenterURL(
            pathSegments: ["analytics", "history"],
            queryItems: [URLQueryItem(name: "range", value: range)]
        )
        return try await performRequest(url: url, method: "GET", body: nil as Data?, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func fetchOptimizationRecommendations() async throws -> OptimizationRecommendationsResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["optimization", "recommendations"])
        return try await performRequest(url: url, method: "GET", body: nil as Data?, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func streamEvents(afterSeq: Int = 0) async throws -> AsyncThrowingStream<ControlCenterSSEEvent, Error> {
        let cred = try await ensureCredentialReady()
        let url = try configuration.controlCenterURL(
            pathSegments: ["events"],
            queryItems: [URLQueryItem(name: "after", value: "\(afterSeq)")]
        )
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if ControlPlaneConfiguration.normalizedIdentity(for: url) == configuration.controlPlaneIdentity {
            request.setValue("Bearer \(cred.token)", forHTTPHeaderField: "Authorization")
        }

        let req = request
        let sseSession = self.sseSession
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await sseSession.bytes(for: req)
                    guard let http = response as? HTTPURLResponse else {
                        continuation.finish(throwing: ControlPlaneClientError.invalidResponse("Non-HTTP SSE response."))
                        return
                    }
                    if http.statusCode == 401 {
                        continuation.finish(throwing: ControlPlaneClientError.unauthorized("Invalid or missing bearer token."))
                        return
                    }
                    if http.statusCode == 403 {
                        continuation.finish(throwing: ControlPlaneClientError.forbidden("Insufficient scope for SSE events."))
                        return
                    }
                    guard (200...299).contains(http.statusCode) else {
                        continuation.finish(throwing: ControlPlaneClientError.httpError(statusCode: http.statusCode, message: "SSE connection failed"))
                        return
                    }

                    var eventId: String?
                    var eventName = "message"
                    var dataLines: [String] = []

                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        if line.isEmpty {
                            if !dataLines.isEmpty {
                                continuation.yield(ControlCenterSSEEvent(
                                    id: eventId,
                                    event: eventName,
                                    data: dataLines.joined(separator: "\n")
                                ))
                                eventId = nil
                                eventName = "message"
                                dataLines.removeAll(keepingCapacity: true)
                            }
                            continue
                        }
                        if line.hasPrefix(":") {
                            continue
                        }
                        if line.hasPrefix("id:") {
                            eventId = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                        } else if line.hasPrefix("event:") {
                            eventName = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                        } else if line.hasPrefix("data:") {
                            dataLines.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.mapTransportError(error))
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    // MARK: - Internal Request Pipeline

    internal func performRequest<T: Decodable>(
        url: URL,
        method: String,
        body: Data?,
        requiresAuth: Bool,
        timeout: TimeInterval,
        allowAuthRetry: Bool = true
    ) async throws -> T {
        var cred: ResolvedCredential?
        if requiresAuth {
            cred = try await ensureCredentialReady()
        }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("wazir-control-center-macos", forHTTPHeaderField: "X-Wazir-Client-Name")
        let clientVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        request.setValue(clientVersion, forHTTPHeaderField: "X-Wazir-Client-Version")
        request.setValue("1.1.0", forHTTPHeaderField: "X-Wazir-Api-Schema")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let cred, ControlPlaneConfiguration.normalizedIdentity(for: url) == configuration.controlPlaneIdentity {
            request.setValue("Bearer \(cred.token)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Self.mapTransportError(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw ControlPlaneClientError.invalidResponse("Expected HTTPURLResponse.")
        }

        if (300...399).contains(http.statusCode) {
            if let blocked = redirectDelegate.takeBlockedTarget() {
                throw ControlPlaneClientError.untrustedRedirect(blocked)
            }
            if let location = http.value(forHTTPHeaderField: "Location"),
               let targetURL = URL(string: location, relativeTo: url),
               ControlPlaneConfiguration.normalizedIdentity(for: targetURL) != configuration.controlPlaneIdentity {
                throw ControlPlaneClientError.untrustedRedirect(targetURL.absoluteString)
            }
        }

        if http.statusCode == 401 {
            if requiresAuth && allowAuthRetry && configuration.isLoopback {
                let previousToken = cred?.token
                let reloaded = try? await ensureCredentialReady(forceReload: true)
                if let reloaded, reloaded.token != previousToken {
                    return try await performRequest(
                        url: url,
                        method: method,
                        body: body,
                        requiresAuth: requiresAuth,
                        timeout: timeout,
                        allowAuthRetry: false
                    )
                }
            }
            throw ControlPlaneClientError.unauthorized(Self.extractErrorMessage(from: data) ?? "Authentication required.")
        }

        if http.statusCode == 403 {
            throw ControlPlaneClientError.forbidden(Self.extractErrorMessage(from: data) ?? "Operator token required.")
        }

        if http.statusCode == 404 {
            throw ControlPlaneClientError.notFound(Self.extractErrorMessage(from: data) ?? url.path)
        }

        guard (200...299).contains(http.statusCode) else {
            throw ControlPlaneClientError.httpError(
                statusCode: http.statusCode,
                message: Self.extractErrorMessage(from: data) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            )
        }

        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw ControlPlaneClientError.invalidResponse("JSON decode failed for \(T.self): \(error.localizedDescription)")
        }
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        guard !data.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let msg = obj["error"] as? String,
              !msg.isEmpty else {
            return nil
        }
        return msg
    }

    private static func mapTransportError(_ error: Error) -> ControlPlaneClientError {
        if let clientError = error as? ControlPlaneClientError {
            return clientError
        }
        if error is CancellationError {
            return .cancelled
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled:
                return .cancelled
            case .timedOut:
                return .timedOut(urlError.localizedDescription)
            case .httpTooManyRedirects, .redirectToNonExistentLocation:
                return .untrustedRedirect(urlError.failingURL?.absoluteString ?? "unknown")
            case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet, .dnsLookupFailed:
                return .backendUnavailable(urlError.localizedDescription)
            default:
                return .backendUnavailable(urlError.localizedDescription)
            }
        }
        return .backendUnavailable(error.localizedDescription)
    }
}
