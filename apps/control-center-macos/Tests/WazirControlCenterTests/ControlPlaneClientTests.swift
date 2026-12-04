import Foundation
import Testing
@testable import WazirControlCenterCore

final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func makeMockSessionConfig() -> URLSessionConfiguration {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return config
}

private struct DelayedCredentialProvider: CredentialProvider {
    let delayNs: UInt64
    let token: String
    let identity: String

    func resolveCredential(for configuration: ControlPlaneConfiguration) async throws -> ResolvedCredential? {
        try await Task.sleep(nanoseconds: delayNs)
        guard configuration.controlPlaneIdentity == identity else { return nil }
        return ResolvedCredential(
            token: token,
            role: .operatorRole,
            source: .explicit,
            boundControlPlaneIdentity: identity
        )
    }
}

@Suite("ControlPlaneClient & Configuration", .serialized)
struct ControlPlaneClientTests {

    @Test func defaultConfigurationResolvesLocalhostNeverPublicAPI() throws {
        let defaults = UserDefaults(suiteName: "ControlPlaneClientTests-\(UUID().uuidString)")!
        let config = try ControlPlaneConfiguration.resolveDefault(environment: [:], userDefaults: defaults)
        #expect(config.serverBaseURL.absoluteString == "http://127.0.0.1:4800")
        #expect(config.controlCenterBaseURL.absoluteString == "http://127.0.0.1:4800/api/v1/control-center")
        #expect(config.isLoopback == true)
        #expect(!config.serverBaseURL.absoluteString.contains("api.wazir.ai"))
    }

    @Test func configurationNormalizesNamespaceAndEncodesMachineID() throws {
        let config = try ControlPlaneConfiguration(baseURLString: "http://127.0.0.1:4800/api/v1/control-center/")
        #expect(config.serverBaseURL.absoluteString == "http://127.0.0.1:4800")
        #expect(config.controlCenterBaseURL.absoluteString == "http://127.0.0.1:4800/api/v1/control-center")

        let url = try config.controlCenterURL(pathSegments: ["machines", "host-NVIDIA DGX Spark (Ollama)-100.113.62.112"])
        #expect(url.absoluteString == "http://127.0.0.1:4800/api/v1/control-center/machines/host-NVIDIA%20DGX%20Spark%20(Ollama)-100.113.62.112")
    }

    @Test func remoteConfigurationRequiresExplicitAuthorizationAndNeverUsesLocalTokens() async throws {
        #expect(throws: ControlPlaneClientError.self) {
            _ = try ControlPlaneConfiguration(baseURLString: "https://remote.example.com:4800", allowRemote: false)
        }

        let remoteConfig = try ControlPlaneConfiguration(baseURLString: "https://remote.example.com:4800", allowRemote: true)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try "local-secret-token-123456".write(to: tempDir.appendingPathComponent("local-operator.token"), atomically: true, encoding: .utf8)

        let provider = DefaultCredentialProvider(
            environment: ["WAZIR_API_TOKEN": "env-local-secret-token-123456"],
            wazirHomeURL: tempDir
        )
        let cred = try await provider.resolveCredential(for: remoteConfig)
        #expect(cred == nil)
    }

    @Test func credentialRedactionNeverPrintsToken() {
        let cred = ResolvedCredential(
            token: "super-secret-token-value",
            role: .operatorRole,
            source: .localFile,
            boundControlPlaneIdentity: "http://127.0.0.1:4800"
        )
        #expect(!cred.description.contains("super-secret-token-value"))
        #expect(cred.description.contains("<REDACTED>"))
    }

    @Test func concurrentRequestsWaitForCredentialReadinessWithoutRaceCondition() async throws {
        let config = try ControlPlaneConfiguration(baseURLString: "http://127.0.0.1:4800")
        let provider = DelayedCredentialProvider(
            delayNs: 50_000_000,
            token: "delayed-operator-token-12345",
            identity: config.controlPlaneIdentity
        )

        MockURLProtocol.handler = { req in
            let auth = req.value(forHTTPHeaderField: "Authorization")
            #expect(auth == "Bearer delayed-operator-token-12345")
            let path = req.url?.path ?? ""
            let json: String
            if path.hasSuffix("/overview") {
                json = #"{"machines":{"total":2,"online":2,"degraded":0,"offline":0},"models":{"total":4,"loaded":1,"executing":0},"endpoints":{"total":2,"healthy":2,"degraded":0},"runs":{"total":1,"active":0,"completed":1,"failed":0}}"#
            } else if path.hasSuffix("/fleet") {
                json = #"{"machines":[],"endpoints":[]}"#
            } else {
                json = #"{"models":[]}"#
            }
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(json.utf8))
        }

        let client = ControlPlaneClient(
            configuration: config,
            credentialProvider: provider,
            sessionConfiguration: makeMockSessionConfig()
        )

        async let ov = client.fetchOverview()
        async let fl = client.fetchFleet()
        async let md = client.fetchModels()
        let (overview, fleet, models) = try await (ov, fl, md)
        #expect(overview.machines.online == 2)
        #expect(fleet.machines.isEmpty)
        #expect(models.models.isEmpty)
    }

    @Test func errorMappingForUnauthorizedForbiddenTimeoutAndUnavailable() async throws {
        let client = try ControlPlaneClient(
            baseURL: URL(string: "http://127.0.0.1:4800")!,
            token: "test-token-1234567890",
            sessionConfiguration: makeMockSessionConfig()
        )

        MockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
            return (resp, Data(#"{"error":"bad token"}"#.utf8))
        }
        await #expect(throws: ControlPlaneClientError.unauthorized("bad token")) {
            _ = try await client.fetchOverview()
        }

        MockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!
            return (resp, Data(#"{"error":"operator scope required"}"#.utf8))
        }
        await #expect(throws: ControlPlaneClientError.forbidden("operator scope required")) {
            _ = try await client.discoverFleet()
        }

        MockURLProtocol.handler = { _ in throw URLError(.timedOut) }
        do {
            _ = try await client.fetchOverview()
            Issue.record("Expected timedOut error")
        } catch let err as ControlPlaneClientError {
            if case .timedOut = err { } else { Issue.record("Unexpected error: \(err)") }
        }

        MockURLProtocol.handler = { _ in throw URLError(.cannotConnectToHost) }
        do {
            _ = try await client.fetchOverview()
            Issue.record("Expected backendUnavailable error")
        } catch let err as ControlPlaneClientError {
            if case .backendUnavailable = err { } else { Issue.record("Unexpected error: \(err)") }
        }
    }

    @Test func decodesAllControlCenterDTOs() throws {
        let decoder = ControlPlaneJSON.makeDecoder()
        let fleetJSON = #"""
        {
          "machines": [{
            "id": "host-m5pro-127.0.0.1",
            "name": "m5pro",
            "platform": "darwin",
            "arch": "arm64",
            "status": "online",
            "address": "127.0.0.1",
            "source": "fleet-discovery",
            "last_seen_at": "2026-12-04T01:43:46.011Z",
            "metadata_json": "{}"
          }],
          "endpoints": [{
            "id": "ep-host-m5pro-127.0.0.1-11434",
            "machine_id": "host-m5pro-127.0.0.1",
            "runtime": "ollama",
            "url": "http://127.0.0.1:11434",
            "port": 11434,
            "protocol": "http",
            "auth_required": 0,
            "health_level": "inference_ok",
            "reachability_ok": 1,
            "service_ok": 1,
            "model_available": 1,
            "inference_ok": 1,
            "workload_ok": 0,
            "latency_ms": 10.5,
            "last_checked_at": "2026-12-04T01:43:46.011Z"
          }]
        }
        """#
        let fleet = try decoder.decode(FleetResponse.self, from: Data(fleetJSON.utf8))
        #expect(fleet.machines.count == 1)
        #expect(fleet.endpoints[0].reachabilityOk == true)
        #expect(fleet.endpoints[0].workloadOk == false)
        #expect(fleet.endpoints[0].latencyMs == 10.5)
    }

    @Test func blocksUntrustedRedirectAndNeverForwardsBearerToken() async throws {
        let client = try ControlPlaneClient(
            baseURL: URL(string: "http://127.0.0.1:4800")!,
            token: "secret-local-token-123456",
            sessionConfiguration: makeMockSessionConfig()
        )

        MockURLProtocol.handler = { req in
            if req.url?.host == "evil.example.com" {
                Issue.record("Bearer token request must never reach untrusted redirect target")
            }
            let resp = HTTPURLResponse(
                url: req.url!,
                statusCode: 302,
                httpVersion: nil,
                headerFields: ["Location": "https://evil.example.com/steal"]
            )!
            return (resp, Data())
        }

        await #expect(throws: ControlPlaneClientError.untrustedRedirect("https://evil.example.com/steal")) {
            _ = try await client.fetchOverview()
        }
    }
}
