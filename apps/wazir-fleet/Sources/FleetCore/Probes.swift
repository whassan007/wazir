import Foundation
import Network

// MARK: - TCP reachability

public enum ReachabilityProbe {
    /// Races TCP connects to every (address, port) pair; first success wins. Never blocks
    /// longer than `timeout`, so sleeping hosts can't stall a refresh.
    public static func probe(addresses: [String], ports: [Int], timeout: TimeInterval) async -> Reachability {
        let pairs = addresses.flatMap { a in ports.map { (a, $0) } }
        guard !pairs.isEmpty else { return .offline(reason: "No address configured") }
        return await withTaskGroup(of: (String, Int, Double?).self) { group in
            for (a, p) in pairs {
                group.addTask { (a, p, await connect(host: a, port: p, timeout: timeout)) }
            }
            for await (addr, _, latency) in group {
                if let latency {
                    group.cancelAll()
                    return .online(latencyMS: latency, address: addr)
                }
            }
            return .offline(reason: "No response on ports \(Set(ports).sorted().map(String.init).joined(separator: ", "))")
        }
    }

    /// Returns connect latency in ms, or nil on failure/timeout.
    public static func connect(host: String, port: Int, timeout: TimeInterval) async -> Double? {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return nil }
        let params = NWParameters.tcp
        if let tcp = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
            tcp.connectionTimeout = Int(ceil(timeout))
        }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        let once = Once<Double?>()
        let start = DispatchTime.now()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Double?, Never>) in
                once.set(cont)
                conn.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
                        once.resume(ms); conn.cancel()
                    case .failed, .cancelled:
                        once.resume(nil); conn.cancel()
                    case .waiting:
                        // No route / refused: fail fast rather than waiting for the timeout.
                        once.resume(nil); conn.cancel()
                    default: break
                    }
                }
                conn.start(queue: .global(qos: .utility))
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    once.resume(nil); conn.cancel()
                }
            }
        } onCancel: {
            once.resume(nil); conn.cancel()
        }
    }
}

/// Resumes a continuation exactly once from any thread.
final class Once<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var cont: CheckedContinuation<T, Never>?
    private var pending: T?  // value delivered before the continuation was set
    private var hasPending = false
    private var done = false

    func set(_ c: CheckedContinuation<T, Never>) {
        lock.lock()
        if hasPending, !done { done = true; let v = pending!; lock.unlock(); c.resume(returning: v); return }
        if done { lock.unlock(); return }
        cont = c
        lock.unlock()
    }

    func resume(_ value: T) {
        lock.lock()
        guard !done, !hasPending else { lock.unlock(); return }
        if let c = cont {
            done = true; cont = nil; lock.unlock()
            c.resume(returning: value)
        } else {
            pending = value; hasPending = true; lock.unlock()
        }
    }
}

// MARK: - Tailscale

public struct TailscaleStatusSnapshot: Sendable, Equatable {
    public var version: String?
    public var backendState: TailscaleDaemonBackendState
    public var haveNodeKey: Bool
    public var authURL: String?
    public var magicDNSSuffix: String?
    public var tailnetName: String?
    public var healthWarnings: [String]
    public var peers: [TailscalePeer]

    public var isLocalNodeAuthenticated: Bool {
        backendState == .running && haveNodeKey && (authURL == nil || authURL?.isEmpty == true)
    }
}

public enum TailscaleStatus {
    static let candidates = [
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
        "/opt/homebrew/bin/tailscale",
        "/usr/local/bin/tailscale",
    ]

    /// Resolves symlinks so `/opt/homebrew/bin/tailscale` runs via the real `.app` bundle binary
    /// and avoids `Tailscale/BundleIdentifiers.swift:47: Fatal error`.
    public static func resolvedExecutablePath() -> String? {
        let fm = FileManager.default
        var seen = Set<String>()
        for candidate in candidates where fm.isExecutableFile(atPath: candidate) {
            let resolved = URL(fileURLWithPath: candidate).resolvingSymlinksInPath().path
            if fm.isExecutableFile(atPath: resolved), seen.insert(resolved).inserted {
                return resolved
            }
        }
        return nil
    }

    public static func fetch(timeout: TimeInterval = 5) async throws(FleetError) -> [TailscalePeer] {
        try await fetchSnapshot(timeout: timeout).peers
    }

    public static func fetchSnapshot(timeout: TimeInterval = 5) async throws(FleetError) -> TailscaleStatusSnapshot {
        let fm = FileManager.default
        var lastError = FleetError("Tailscale CLI not found")
        var tried = Set<String>()
        for candidate in candidates where fm.isExecutableFile(atPath: candidate) {
            let resolved = URL(fileURLWithPath: candidate).resolvingSymlinksInPath().path
            guard tried.insert(resolved).inserted else { continue }
            do {
                let r = try await ProcessRunner.capture(resolved, ["status", "--json"], timeout: timeout)
                guard r.status == 0 || !r.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    lastError = FleetError("tailscale status failed: \(r.stderr.split(separator: "\n").first ?? "exit \(r.status)")")
                    continue
                }
                if !r.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return try parseSnapshot(Data(r.stdout.utf8))
                }
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    @discardableResult
    public static func bringUp(timeout: TimeInterval = 6) async -> Bool {
        guard let exe = resolvedExecutablePath() else { return false }
        guard let r = try? await ProcessRunner.capture(exe, ["up", "--timeout=4s"], timeout: timeout) else {
            return false
        }
        return r.status == 0
    }

    struct Status: Decodable {
        struct CurrentTailnet: Decodable {
            var Name: String?
            var MagicDNSSuffix: String?
        }
        struct Node: Decodable {
            var ID: String?
            var HostName: String?
            var DNSName: String?
            var TailscaleIPs: [String]?
            var Online: Bool?
            var LastSeen: String?
            var LastHandshake: String?
            var OS: String?
            var Expired: Bool?
            var KeyExpiry: String?
            var InNetworkMap: Bool?
            var Active: Bool?
            var Relay: String?
        }
        var Version: String?
        var BackendState: String?
        var HaveNodeKey: Bool?
        var AuthURL: String?
        var MagicDNSSuffix: String?
        var CurrentTailnet: CurrentTailnet?
        var Health: [String]?
        var `Self`: Node?
        var Peer: [String: Node]?
    }

    public static func parse(_ data: Data) throws(FleetError) -> [TailscalePeer] {
        try parseSnapshot(data).peers
    }

    public static func parseSnapshot(_ data: Data) throws(FleetError) -> TailscaleStatusSnapshot {
        let s: Status
        do { s = try JSONDecoder().decode(Status.self, from: data) } catch {
            throw FleetError("Unreadable tailscale status JSON")
        }
        func validDate(_ raw: String?) -> Date? {
            raw.flatMap(ISODate.parse).flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
        }
        func peer(_ n: Status.Node, isSelf: Bool) -> TailscalePeer {
            TailscalePeer(
                hostName: n.HostName ?? "?",
                dnsName: n.DNSName,
                ips: n.TailscaleIPs ?? [],
                online: isSelf ? true : (n.Online ?? false),
                lastSeen: validDate(n.LastSeen),
                os: n.OS,
                isSelf: isSelf,
                nodeID: n.ID,
                expired: n.Expired ?? false,
                keyExpiry: validDate(n.KeyExpiry),
                inNetworkMap: n.InNetworkMap ?? true,
                active: n.Active ?? false,
                relay: n.Relay,
                lastHandshake: validDate(n.LastHandshake)
            )
        }
        var out = (s.Peer ?? [:]).values.map { peer($0, isSelf: false) }
        if let me = s.Self { out.append(peer(me, isSelf: true)) }
        let sortedPeers = out.sorted { $0.hostName < $1.hostName }
        let backend = TailscaleDaemonBackendState(rawBackendString: s.BackendState)
        let authURL = (s.AuthURL?.isEmpty == false) ? s.AuthURL : nil
        return TailscaleStatusSnapshot(
            version: s.Version,
            backendState: backend,
            haveNodeKey: s.HaveNodeKey ?? (s.Self != nil),
            authURL: authURL,
            magicDNSSuffix: s.MagicDNSSuffix ?? s.CurrentTailnet?.MagicDNSSuffix,
            tailnetName: s.CurrentTailnet?.Name,
            healthWarnings: s.Health ?? [],
            peers: sortedPeers
        )
    }
}

public enum TailscaleWakeAuthenticationEngine {
    /// Matches a configured host against live Tailscale peers using IP, exact DNS/host name,
    /// alias/prefix matching (e.g. `gx10` -> `gx10-36bb`, `rtx` -> `rtx-ali-desktop`),
    /// and typo-tolerant short hostname matching (e.g. `jetson` <-> `jeston`).
    public static func matchPeer(
        peers: [TailscalePeer],
        tailscaleIP: String?,
        tailscaleName: String?,
        allNames: [String],
        isLocal: Bool
    ) -> TailscalePeer? {
        if isLocal, let selfPeer = peers.first(where: { $0.isSelf }) {
            return selfPeer
        }
        if let ip = tailscaleIP, !ip.isEmpty, let byIP = peers.first(where: { $0.ips.contains(ip) }) {
            return byIP
        }
        var searchTokens: [String] = []
        if let tsName = tailscaleName?.lowercased(), !tsName.isEmpty {
            searchTokens.append(tsName)
        }
        for name in allNames where !searchTokens.contains(name.lowercased()) {
            searchTokens.append(name.lowercased())
        }

        // 1. Exact hostName or DNS short name match
        for token in searchTokens {
            if let exact = peers.first(where: {
                let h = $0.hostName.lowercased()
                let d = $0.dnsShortName?.lowercased() ?? ""
                return h == token || d == token
            }) {
                return exact
            }
        }
        // 2. Prefix / hyphen-delimited token match (e.g. "gx10" -> "gx10-36bb", "rtx" -> "rtx-ali-desktop", "spark" -> "spark-1fd6.local")
        for token in searchTokens where token.count >= 3 {
            if let prefixed = peers.first(where: {
                let h = $0.hostName.lowercased()
                let d = $0.dnsShortName?.lowercased() ?? ""
                return h.hasPrefix(token + "-") || h.hasPrefix(token + ".") || d.hasPrefix(token + "-") || h.hasPrefix(token + ".") || d.contains("-" + token) || h.contains("-" + token)
            }) {
                return prefixed
            }
        }
        // 3. Single-transposition / small edit-distance match on primary names (e.g. "jetson" <-> "jeston")
        for token in searchTokens where token.count >= 5 {
            if let fuzzy = peers.first(where: {
                let d = $0.dnsShortName?.lowercased() ?? ""
                let h = $0.hostName.lowercased()
                return (!d.isEmpty && editDistance(d, token) <= 2) || editDistance(h, token) <= 2
            }) {
                return fuzzy
            }
        }
        return nil
    }

    public static func evaluate(
        snapshot: TailscaleStatusSnapshot,
        config: FleetConfig,
        trigger: String,
        autoReconnectAttempted: Bool = false,
        now: Date = Date()
    ) -> TailscaleWakeAuthSnapshot {
        var records: [TailscaleDeviceAuthRecord] = []
        var unauthenticated: [String] = []
        var expiringSoon: [String] = []

        for host in config.hosts where host.reliesOnTailscaleForExecution {
            let matched = matchPeer(
                peers: snapshot.peers,
                tailscaleIP: host.tailscaleIP,
                tailscaleName: host.tailscaleName,
                allNames: host.allNames,
                isLocal: host.isLocal
            )
            let authState: TailscaleDeviceAuthState
            var advice: String?

            if snapshot.backendState == .needsLogin || snapshot.backendState == .needsMachineAuth || !snapshot.haveNodeKey {
                authState = .localDaemonUnauthenticated(authURL: snapshot.authURL)
                advice = snapshot.authURL.map { "Authenticate local Tailscale node at \($0)" } ?? "Run `tailscale up` to authenticate this Mac with Tailscale."
            } else if snapshot.backendState == .stopped || snapshot.backendState == .noState {
                authState = .localDaemonStopped
                advice = "Start Tailscale (`tailscale up`) on this Mac."
            } else if let peer = matched {
                if !peer.isAuthenticated(at: now) {
                    authState = .expiredKey(expiredAt: peer.keyExpiry)
                    advice = "Node key expired for \(peer.hostName); re-authenticate via `tailscale up` on \(host.name) or disable key expiry in Tailscale admin."
                } else if peer.isKeyExpiringSoon(withinDays: 7, at: now), let days = peer.daysUntilKeyExpiry(from: now) {
                    authState = .keyExpiringSoon(daysRemaining: days)
                    advice = "Tailscale key for \(peer.hostName) expires in \(days) day(s)."
                } else {
                    authState = .authenticated
                }
            } else {
                authState = .unmatchedInTailnet
                advice = "No matching Tailscale peer found in tailnet; verify \(host.name) is signed into Tailscale."
            }

            let isAuth = authState.isAuthenticatedForExecution
            if !isAuth { unauthenticated.append(host.id) }
            if case .keyExpiringSoon = authState { expiringSoon.append(host.id) }

            records.append(TailscaleDeviceAuthRecord(
                hostID: host.id,
                hostName: host.name,
                reliesOnTailscale: true,
                isTailscaleExclusive: host.isTailscaleExclusive,
                matchedPeer: matched,
                resolvedTailscaleIP: matched?.ipv4Address ?? host.tailscaleIP,
                authState: authState,
                isAuthenticatedForExecution: isAuth,
                remediationAdvice: advice
            ))
        }

        let authCount = records.filter(\.isAuthenticatedForExecution).count
        let summary: String
        if unauthenticated.isEmpty {
            summary = "Tailscale (\(trigger)): \(authCount)/\(records.count) execution device(s) authenticated"
        } else {
            summary = "Tailscale (\(trigger)): \(unauthenticated.count) device(s) require authentication (\(unauthenticated.joined(separator: ", ")))"
        }

        return TailscaleWakeAuthSnapshot(
            trigger: trigger,
            verifiedAt: now,
            backendState: snapshot.backendState,
            tailnetName: snapshot.tailnetName,
            localNodeAuthenticated: snapshot.isLocalNodeAuthenticated,
            authURL: snapshot.authURL,
            autoReconnectAttempted: autoReconnectAttempted,
            deviceRecords: records,
            allExecutionDevicesAuthenticated: unauthenticated.isEmpty && snapshot.isLocalNodeAuthenticated,
            unauthenticatedHostIDs: unauthenticated,
            expiringSoonHostIDs: expiringSoon,
            summary: summary
        )
    }

    public static func verifyAndEnsureAuthenticatedOnWake(
        config: FleetConfig,
        trigger: String = "wake",
        attemptAutoReconnect: Bool = true,
        timeout: TimeInterval = 5
    ) async -> (snapshot: TailscaleWakeAuthSnapshot, peers: [TailscalePeer], error: FleetError?) {
        var autoAttempted = false
        do throws(FleetError) {
            var status = try await TailscaleStatus.fetchSnapshot(timeout: timeout)
            if attemptAutoReconnect && (status.backendState == .stopped || status.backendState == .noState) {
                autoAttempted = true
                _ = await TailscaleStatus.bringUp(timeout: 6)
                if let refreshed = try? await TailscaleStatus.fetchSnapshot(timeout: timeout) {
                    status = refreshed
                }
            }
            let wakeSnap = evaluate(snapshot: status, config: config, trigger: trigger, autoReconnectAttempted: autoAttempted)
            return (wakeSnap, status.peers, nil)
        } catch {
            let now = Date()
            let records = config.hosts.filter(\.reliesOnTailscaleForExecution).map { host in
                TailscaleDeviceAuthRecord(
                    hostID: host.id,
                    hostName: host.name,
                    reliesOnTailscale: true,
                    isTailscaleExclusive: host.isTailscaleExclusive,
                    matchedPeer: nil,
                    resolvedTailscaleIP: host.tailscaleIP,
                    authState: .cliUnavailable(reason: error.message),
                    isAuthenticatedForExecution: false,
                    remediationAdvice: "Open Tailscale.app and sign in (`\(error.message)`)."
                )
            }
            let wakeSnap = TailscaleWakeAuthSnapshot(
                trigger: trigger,
                verifiedAt: now,
                backendState: .unknown,
                tailnetName: nil,
                localNodeAuthenticated: false,
                authURL: nil,
                autoReconnectAttempted: autoAttempted,
                deviceRecords: records,
                allExecutionDevicesAuthenticated: false,
                unauthenticatedHostIDs: records.map(\.hostID),
                expiringSoonHostIDs: [],
                summary: "Tailscale (\(trigger)) unavailable: \(error.message)"
            )
            return (wakeSnap, [], error)
        }
    }

    private static func editDistance(_ a: String, _ b: String) -> Int {
        let s = Array(a), t = Array(b)
        if s.isEmpty { return t.count }
        if t.isEmpty { return s.count }
        var dp = Array(0...t.count)
        for i in 1...s.count {
            var prev = dp[0]
            dp[0] = i
            for j in 1...t.count {
                let cur = dp[j]
                if s[i - 1] == t[j - 1] {
                    dp[j] = prev
                } else {
                    dp[j] = min(prev, dp[j], dp[j - 1]) + 1
                }
                prev = cur
            }
        }
        return dp[t.count]
    }
}

// MARK: - Host metrics

public enum MetricsProbe {
    static let gpuQuery = "nvidia-smi --query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu --format=csv,noheader,nounits"

    public static func script(for os: HostOS) -> String {
        switch os {
        case .linux:
            return [
                #"echo "os=$(uname -sr)""#,
                #"echo "load=$(cut -d' ' -f1-3 /proc/loadavg)""#,
                #"echo "cpus=$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN)""#,
                #"awk '/^MemTotal:/{print "memTotalKB="$2} /^MemAvailable:/{print "memAvailKB="$2}' /proc/meminfo"#,
                #"echo "uptime=$(cut -d. -f1 /proc/uptime)""#,
                "\(gpuQuery) 2>/dev/null | sed 's/^/gpu=/'",
                "true",
            ].joined(separator: "; ")
        case .macos:
            return [
                #"echo "os=macOS $(sw_vers -productVersion)""#,
                #"echo "chip=$(sysctl -n machdep.cpu.brand_string)""#,
                #"echo "load=$(sysctl -n vm.loadavg | tr -d '{}' | awk '{print $1, $2, $3}')""#,
                #"echo "cpus=$(sysctl -n hw.ncpu)""#,
                #"echo "memTotalBytes=$(sysctl -n hw.memsize)""#,
                #"vm_stat | awk -v ps=$(sysctl -n hw.pagesize) '/Pages free/{f=$3} /Pages inactive/{i=$3} /Pages speculative/{s=$3} END{print "memAvailBytes=" (f+i+s)*ps}'"#,
                #"echo "boot=$(sysctl -n kern.boottime | sed -E 's/.*sec = ([0-9]+).*/\1/')""#,
                "true",
            ].joined(separator: "; ")
        case .windows:
            return gpuQuery
        }
    }

    /// Parses `key=value` lines; bare 5-field CSV lines (Windows) are treated as GPU rows.
    public static func parse(_ output: String, now: Date = Date()) -> HostMetrics {
        var m = HostMetrics()
        func num(_ s: Substring) -> Double? {
            let t = s.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("[") ? nil : Double(t)  // "[N/A]" on unified-memory GPUs
        }
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            var key = "", value = Substring(line)
            if let eq = line.firstIndex(of: "=") {
                key = String(line[..<eq]); value = line[line.index(after: eq)...]
            } else if line.split(separator: ",").count == 5 {
                key = "gpu"
            }
            switch key {
            case "os": m.osVersion = String(value)
            case "chip": m.chip = String(value)
            case "load":
                let parts = value.split(separator: " ").compactMap { num($0) }
                if parts.count >= 3 { (m.load1, m.load5, m.load15) = (parts[0], parts[1], parts[2]) }
            case "cpus": m.cpuCount = Int(value.trimmingCharacters(in: .whitespaces))
            case "memTotalKB": m.memTotalBytes = num(value).map { Int64($0 * 1024) }
            case "memAvailKB": m.memAvailableBytes = num(value).map { Int64($0 * 1024) }
            case "memTotalBytes": m.memTotalBytes = num(value).map { Int64($0) }
            case "memAvailBytes": m.memAvailableBytes = num(value).map { Int64($0) }
            case "uptime": m.uptimeSeconds = Int(value.trimmingCharacters(in: .whitespaces))
            case "boot":
                if let b = Double(value.trimmingCharacters(in: .whitespaces)) { m.uptimeSeconds = Int(now.timeIntervalSince1970 - b) }
            case "gpu":
                let f = value.split(separator: ",", omittingEmptySubsequences: false)
                guard f.count >= 5 else { continue }
                m.gpus.append(GPUMetrics(name: f[0].trimmingCharacters(in: .whitespaces), utilizationPercent: num(f[1]),
                                         memoryUsedMB: num(f[2]), memoryTotalMB: num(f[3]), temperatureC: num(f[4])))
            default: break
            }
        }
        return m
    }

    public static func collect(host: HostConfig, ssh: SSHRunner, timeout: TimeInterval) async throws(FleetError) -> HostMetrics {
        let script = script(for: host.os)
        let result: ProcessRunner.Captured
        if host.isLocal {
            result = try await ProcessRunner.capture("/bin/sh", ["-c", script], timeout: timeout)
        } else if let target = host.sshTarget {
            result = try await ssh.capture(target: target, command: script, posix: host.os.isPOSIX, timeout: timeout)
        } else {
            throw FleetError("No SSH target configured")
        }
        if result.status == 255 {
            throw FleetError("SSH failed: " + (result.stderr.split(separator: "\n").last.map(String.init) ?? "exit 255"))
        }
        let m = parse(result.stdout)
        if m == HostMetrics() { throw FleetError("No metrics returned (exit \(result.status))") }
        return m
    }
}
