import Foundation

public struct ControlPlaneConfiguration: Sendable, Equatable {
    public static let defaultLocalBaseURLString = "http://127.0.0.1:4800"
    public static let controlCenterPathPrefix = "/api/v1/control-center"
    public static let userDefaultsBaseURLKey = "wazir.controlPlane.baseURL"
    public static let userDefaultsAllowRemoteKey = "wazir.controlPlane.allowRemote"

    public let serverBaseURL: URL
    public let controlCenterBaseURL: URL
    public let isLoopback: Bool
    public let controlPlaneIdentity: String
    public let allowRemote: Bool
    public let allowInsecureRemoteHTTP: Bool
    public let requestTimeout: TimeInterval
    public let discoveryTimeout: TimeInterval
    public let inferenceTimeout: TimeInterval
    public let healthTimeout: TimeInterval

    public init(
        baseURL: URL,
        allowRemote: Bool = false,
        allowInsecureRemoteHTTP: Bool = false,
        requestTimeout: TimeInterval = 15,
        discoveryTimeout: TimeInterval = 120,
        inferenceTimeout: TimeInterval = 120,
        healthTimeout: TimeInterval = 5
    ) throws {
        guard let components = URLComponents(url: baseURL, resolvingAgainstBaseURL: true),
              let rawScheme = components.scheme?.lowercased(),
              rawScheme == "http" || rawScheme == "https",
              let rawHost = components.host?.lowercased(),
              !rawHost.isEmpty else {
            throw ControlPlaneClientError.invalidConfiguration(
                "Invalid control-plane URL '\(baseURL.absoluteString)'. Expected http(s)://host[:port]."
            )
        }

        let loopback = Self.isLoopbackHost(rawHost)
        if !loopback && !allowRemote {
            throw ControlPlaneClientError.remoteNotAuthorized(baseURL.absoluteString)
        }
        if !loopback && rawScheme != "https" && !allowInsecureRemoteHTTP {
            throw ControlPlaneClientError.invalidConfiguration(
                "Remote control planes must use HTTPS unless insecure HTTP is explicitly authorized."
            )
        }

        var normalizedServer = URLComponents()
        normalizedServer.scheme = rawScheme
        normalizedServer.host = rawHost
        normalizedServer.port = components.port

        var path = components.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        if path == Self.controlCenterPathPrefix {
            path = ""
        } else if path.hasSuffix(Self.controlCenterPathPrefix) {
            path.removeLast(Self.controlCenterPathPrefix.count)
        }
        normalizedServer.path = path

        guard let serverURL = normalizedServer.url else {
            throw ControlPlaneClientError.invalidConfiguration(
                "Could not normalize server base URL from '\(baseURL.absoluteString)'."
            )
        }

        var ccComponents = normalizedServer
        ccComponents.path = path + Self.controlCenterPathPrefix
        guard let ccURL = ccComponents.url else {
            throw ControlPlaneClientError.invalidConfiguration(
                "Could not construct Control Center API URL from '\(baseURL.absoluteString)'."
            )
        }

        let effectivePort = components.port ?? (rawScheme == "https" ? 443 : 80)
        self.serverBaseURL = serverURL
        self.controlCenterBaseURL = ccURL
        self.isLoopback = loopback
        self.controlPlaneIdentity = "\(rawScheme)://\(rawHost):\(effectivePort)"
        self.allowRemote = allowRemote
        self.allowInsecureRemoteHTTP = allowInsecureRemoteHTTP
        self.requestTimeout = max(1, requestTimeout)
        self.discoveryTimeout = max(5, discoveryTimeout)
        self.inferenceTimeout = max(10, inferenceTimeout)
        self.healthTimeout = max(1, healthTimeout)
    }

    public init(
        baseURLString: String,
        allowRemote: Bool = false,
        allowInsecureRemoteHTTP: Bool = false,
        requestTimeout: TimeInterval = 15,
        discoveryTimeout: TimeInterval = 60,
        inferenceTimeout: TimeInterval = 120,
        healthTimeout: TimeInterval = 5
    ) throws {
        let trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            throw ControlPlaneClientError.invalidConfiguration("Malformed URL '\(baseURLString)'.")
        }
        try self.init(
            baseURL: url,
            allowRemote: allowRemote,
            allowInsecureRemoteHTTP: allowInsecureRemoteHTTP,
            requestTimeout: requestTimeout,
            discoveryTimeout: discoveryTimeout,
            inferenceTimeout: inferenceTimeout,
            healthTimeout: healthTimeout
        )
    }

    public static func resolveDefault(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        userDefaults: UserDefaults = .standard
    ) throws -> ControlPlaneConfiguration {
        let envURL = environment["WAZIR_CONTROL_CENTER_URL"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiEnvURL = environment["WAZIR_API_URL"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedURL = userDefaults.string(forKey: userDefaultsBaseURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines)

        let rawURL = [envURL, apiEnvURL, savedURL]
            .compactMap { $0 }
            .first(where: { !$0.isEmpty }) ?? defaultLocalBaseURLString

        let envAllowRemote = environment["WAZIR_ALLOW_REMOTE_CONTROL_PLANE"] == "1"
        let savedAllowRemote = userDefaults.bool(forKey: userDefaultsAllowRemoteKey)
        let allowRemote = envAllowRemote || savedAllowRemote
        let allowInsecureRemoteHTTP = environment["WAZIR_ALLOW_INSECURE_REMOTE_HTTP"] == "1"

        return try ControlPlaneConfiguration(
            baseURLString: rawURL,
            allowRemote: allowRemote,
            allowInsecureRemoteHTTP: allowInsecureRemoteHTTP
        )
    }

    public static func isLoopbackHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        return lower == "127.0.0.1" || lower == "localhost" || lower == "::1" || lower == "[::1]"
    }

    public static func normalizedIdentity(for url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(),
              !host.isEmpty else {
            return nil
        }
        let port = components.port ?? (scheme == "https" ? 443 : 80)
        return "\(scheme)://\(host):\(port)"
    }

    public func serverURL(path: String, queryItems: [URLQueryItem] = []) throws -> URL {
        guard var components = URLComponents(url: serverBaseURL, resolvingAgainstBaseURL: true) else {
            throw ControlPlaneClientError.invalidConfiguration("Failed to decompose serverBaseURL.")
        }
        let cleanPath = path.hasPrefix("/") ? path : "/\(path)"
        components.path = (components.path == "/" ? "" : components.path) + cleanPath
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            throw ControlPlaneClientError.invalidConfiguration("Failed to build URL for path '\(path)'.")
        }
        return url
    }

    public func controlCenterURL(pathSegments: [String], queryItems: [URLQueryItem] = []) throws -> URL {
        var url = controlCenterBaseURL
        for segment in pathSegments where !segment.isEmpty {
            url.appendPathComponent(segment, isDirectory: false)
        }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            throw ControlPlaneClientError.invalidConfiguration("Failed to decompose controlCenterURL.")
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let finalURL = components.url else {
            throw ControlPlaneClientError.invalidConfiguration("Failed to build Control Center URL.")
        }
        return finalURL
    }
}
