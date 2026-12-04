import Foundation
import Security

public enum ControlPlaneRole: String, Sendable, Codable, Equatable {
    case operatorRole = "operator"
    case viewer = "viewer"
}

public enum CredentialSource: String, Sendable, Equatable {
    case explicit
    case environment
    case keychain
    case localFile
    case none
}

public struct ResolvedCredential: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public let token: String
    public let role: ControlPlaneRole
    public let source: CredentialSource
    public let boundControlPlaneIdentity: String

    public init(
        token: String,
        role: ControlPlaneRole,
        source: CredentialSource,
        boundControlPlaneIdentity: String
    ) {
        self.token = token
        self.role = role
        self.source = source
        self.boundControlPlaneIdentity = boundControlPlaneIdentity
    }

    public var description: String {
        "ResolvedCredential(role: \(role.rawValue), source: \(source.rawValue), identity: \(boundControlPlaneIdentity), token: <REDACTED>)"
    }

    public var debugDescription: String {
        description
    }
}

public protocol CredentialProvider: Sendable {
    func resolveCredential(for configuration: ControlPlaneConfiguration) async throws -> ResolvedCredential?
}

public struct StaticCredentialProvider: CredentialProvider {
    private let token: String?
    private let role: ControlPlaneRole
    private let boundIdentity: String

    public init(token: String?, role: ControlPlaneRole = .operatorRole, boundIdentity: String) {
        let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.token = (trimmed?.isEmpty == false) ? trimmed : nil
        self.role = role
        self.boundIdentity = boundIdentity
    }

    public func resolveCredential(for configuration: ControlPlaneConfiguration) async throws -> ResolvedCredential? {
        guard let token, configuration.controlPlaneIdentity == boundIdentity else {
            return nil
        }
        return ResolvedCredential(
            token: token,
            role: role,
            source: .explicit,
            boundControlPlaneIdentity: boundIdentity
        )
    }
}

public struct DefaultCredentialProvider: CredentialProvider {
    public static let operatorKeychainService = "ai.wazir.desktop.operator"
    public static let operatorKeychainAccount = "local"
    public static let viewerKeychainService = "ai.wazir.desktop.viewer"
    public static let remoteKeychainService = "ai.wazir.control-center.remote"

    private let environment: [String: String]
    private let wazirHomeURL: URL

    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        wazirHomeURL: URL? = nil
    ) {
        self.environment = environment
        if let wazirHomeURL {
            self.wazirHomeURL = wazirHomeURL
        } else if let envHome = environment["WAZIR_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !envHome.isEmpty {
            self.wazirHomeURL = URL(fileURLWithPath: envHome, isDirectory: true)
        } else {
            self.wazirHomeURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".wazir", isDirectory: true)
        }
    }

    public func resolveCredential(for configuration: ControlPlaneConfiguration) async throws -> ResolvedCredential? {
        if configuration.isLoopback {
            if let envOp = environment["WAZIR_API_TOKEN"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               envOp.count >= 16 {
                return ResolvedCredential(
                    token: envOp,
                    role: .operatorRole,
                    source: .environment,
                    boundControlPlaneIdentity: configuration.controlPlaneIdentity
                )
            }

            if let envViewer = environment["WAZIR_API_VIEWER_TOKEN"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               envViewer.count >= 16 {
                return ResolvedCredential(
                    token: envViewer,
                    role: .viewer,
                    source: .environment,
                    boundControlPlaneIdentity: configuration.controlPlaneIdentity
                )
            }

            if let diskOp = readTokenFile(named: "local-operator.token") {
                return ResolvedCredential(
                    token: diskOp,
                    role: .operatorRole,
                    source: .localFile,
                    boundControlPlaneIdentity: configuration.controlPlaneIdentity
                )
            }

            if let kcOp = readKeychainToken(service: Self.operatorKeychainService, account: Self.operatorKeychainAccount)
                ?? readKeychainToken(service: Self.operatorKeychainService, account: nil) {
                return ResolvedCredential(
                    token: kcOp,
                    role: .operatorRole,
                    source: .keychain,
                    boundControlPlaneIdentity: configuration.controlPlaneIdentity
                )
            }

            if let diskViewer = readTokenFile(named: "local-viewer.token") {
                return ResolvedCredential(
                    token: diskViewer,
                    role: .viewer,
                    source: .localFile,
                    boundControlPlaneIdentity: configuration.controlPlaneIdentity
                )
            }

            if let kcViewer = readKeychainToken(service: Self.viewerKeychainService, account: Self.operatorKeychainAccount)
                ?? readKeychainToken(service: Self.viewerKeychainService, account: nil) {
                return ResolvedCredential(
                    token: kcViewer,
                    role: .viewer,
                    source: .keychain,
                    boundControlPlaneIdentity: configuration.controlPlaneIdentity
                )
            }

            return nil
        }

        // Remote control planes NEVER receive local loopback tokens.
        if let remoteToken = readKeychainToken(service: Self.remoteKeychainService, account: configuration.controlPlaneIdentity) {
            return ResolvedCredential(
                token: remoteToken,
                role: .operatorRole,
                source: .keychain,
                boundControlPlaneIdentity: configuration.controlPlaneIdentity
            )
        }
        return nil
    }

    public static func saveRemoteCredential(token: String, identity: String) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            throw ControlPlaneClientError.invalidConfiguration("Remote token cannot be empty.")
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: remoteKeychainService,
            kSecAttrAccount as String: identity,
        ]
        SecItemDelete(query as CFDictionary)

        var addQuery = query
        addQuery[kSecValueData as String] = data
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw ControlPlaneClientError.invalidConfiguration("Failed to store remote credential in Keychain (OSStatus \(status)).")
        }
    }

    public static func deleteRemoteCredential(identity: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: remoteKeychainService,
            kSecAttrAccount as String: identity,
        ]
        SecItemDelete(query as CFDictionary)
    }

    private func readTokenFile(named fileName: String) -> String? {
        let fileURL = wazirHomeURL.appendingPathComponent(fileName, isDirectory: false)
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return nil
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= 16 ? trimmed : nil
    }

    private func readKeychainToken(service: String, account: String?) -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if let account {
            query[kSecAttrAccount as String] = account
        }

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let token = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              token.count >= 16 else {
            return nil
        }
        return token
    }
}
