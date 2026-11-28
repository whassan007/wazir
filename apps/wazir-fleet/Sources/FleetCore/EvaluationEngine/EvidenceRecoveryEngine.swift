import Foundation

// MARK: - P0 Orchestration Recovery: deterministic claim verification
//
// Deterministic software verifies facts; models reason. Everything in this file checks a
// worker's statements against the repository (tracked files, `git grep`, dependency
// manifests) and against corrections recorded by earlier runs. Nothing here calls a model.

/// Why a claim line was rejected (or downgraded) by deterministic verification.
public enum ClaimRejectionKind: String, Codable, Sendable, CaseIterable {
    /// A class, type or function that `git grep` cannot find in the tracked sources.
    case nonexistentSymbol
    /// A file or directory path that is not in the tracked file list.
    case nonexistentPath
    /// A statement contradicted by manifests or the file inventory (e.g. "uses Tailwind").
    case contradictedFact
    /// A recommendation to add a library, package or infrastructure without a demonstrated need.
    case unsupportedExpansion
}

/// The verdict for one line of model output.
public struct ClaimLineVerdict: Sendable, Equatable {
    public enum Outcome: String, Sendable, Equatable {
        case rejected
        case needsVerification
    }

    public let outcome: Outcome
    public let kind: ClaimRejectionKind
    /// Stable key used to recognise the same false claim across runs, e.g. `symbol:MinecraftAgent`.
    public let subjectKey: String
    public let reason: String
    public let requiredVerification: String?
}

/// Facts gathered once per run with real commands, then shared by every claim check.
public struct ClaimVerificationContext: Sendable, Equatable {
    /// Symbols that were looked up with `git grep`.
    public var checkedSymbols: Set<String>
    /// The subset of `checkedSymbols` that occur in tracked files.
    public var existingSymbols: Set<String>
    /// False when `git grep` itself failed; symbol claims are then left unjudged rather than rejected.
    public var symbolLookupAvailable: Bool
    /// Lower-cased dependency names declared in any manifest.
    public var declaredDependencies: Set<String>
    /// Lower-cased text of every manifest, for ecosystems we don't parse structurally.
    public var manifestCorpus: String
    /// Normalised path (lower-case letters and digits only) → real path, for "did you mean" hints.
    public var normalizedPathIndex: [String: String]
    /// Subjects that earlier runs already proved false in this project.
    public var priorRejections: [String: ClaimCorrectionEntry]

    public init(
        checkedSymbols: Set<String> = [],
        existingSymbols: Set<String> = [],
        symbolLookupAvailable: Bool = true,
        declaredDependencies: Set<String> = [],
        manifestCorpus: String = "",
        normalizedPathIndex: [String: String] = [:],
        priorRejections: [String: ClaimCorrectionEntry] = [:]
    ) {
        self.checkedSymbols = checkedSymbols
        self.existingSymbols = existingSymbols
        self.symbolLookupAvailable = symbolLookupAvailable
        self.declaredDependencies = declaredDependencies
        self.manifestCorpus = manifestCorpus
        self.normalizedPathIndex = normalizedPathIndex
        self.priorRejections = priorRejections
    }

    public func isDeclared(_ library: ArchitecturalRestraintGuard.Library) -> Bool {
        library.packageNames.contains { name in
            declaredDependencies.contains(name) || manifestCorpus.contains("\"\(name)\"") || manifestCorpus.contains("\(name) =")
                || manifestCorpus.contains("'\(name)'")
        }
    }
}

// MARK: Extraction

public enum ClaimSubjectExtractor {
    /// Type-like suffixes that the reported hallucinations share (MinecraftJavaPlatformAdapter, MinecraftAgent, …).
    static let typeSuffixes = [
        "Adapter", "Agent", "Generator", "Service", "Manager", "Controller", "Provider", "Factory",
        "Handler", "Repository", "Engine", "Client", "Store", "Module", "Component", "Platform",
        "Runner", "Gateway", "Validator", "Registry", "Builder", "Parser", "Router", "Bridge", "Plugin"
    ]

    /// Product and technology names that look like CamelCase symbols but are not code in the repo.
    static let nonSymbolWords: Set<String> = [
        "TypeScript", "JavaScript", "GitHub", "GitLab", "SwiftUI", "WebSocket", "WebSockets", "PostgreSQL",
        "MySQL", "MongoDB", "GraphQL", "OpenAI", "NodeJS", "ReactDOM", "LocalStorage", "IndexedDB",
        "YouTube", "LinkedIn", "PowerShell", "VSCode", "DevTools", "TailwindCSS", "CloudFlare", "DynamoDB",
        "BigQuery", "FastAPI", "NextJS", "MacBook", "ChatGPT", "WebAssembly", "WebGL", "WebGPU", "OAuth",
        "JSONSchema", "RESTful", "DevOps", "AppKit", "UIKit", "CoreData", "SwiftData", "XCTest", "LuaU",
        "RobloxStudio", "PlayStation", "OpenAPI", "SQLite", "GitHubActions", "PlayWright", "ESLint", "README"
    ]

    /// Verbs that introduce something new. A line proposing to *create* a symbol or path is a
    /// design suggestion, not a false claim that it already exists.
    static let creationPattern = try? NSRegularExpression(
        pattern: #"\b(create|creating|add|adding|introduce|introducing|implement|implementing|define|defining|new|extract(?:ing)? (?:into|to)|rename(?:d)? to|scaffold|generate a|write a)\b"#,
        options: [.caseInsensitive]
    )

    static let backtickPattern = try? NSRegularExpression(pattern: #"`([A-Za-z_][A-Za-z0-9_]*)(?:\(\)|\.[A-Za-z_][A-Za-z0-9_]*)?`"#)
    static let suffixPattern: NSRegularExpression? = {
        let suffixes = typeSuffixes.joined(separator: "|")
        return try? NSRegularExpression(pattern: #"\b((?:[A-Z][a-z0-9]+)+(?:"# + suffixes + #"))\b"#)
    }()
    static let pathPattern = try? NSRegularExpression(pattern: #"(?<![A-Za-z0-9_.\-/:@])((?:\./)?[A-Za-z0-9_.\-\[\]]+(?:/[A-Za-z0-9_.\-\[\]]+)+/?)"#)
    static let urlPattern = try? NSRegularExpression(pattern: #"[a-z][a-z0-9+.\-]*://\S+"#, options: [.caseInsensitive])

    public static func isCreationProposal(_ line: String) -> Bool {
        guard let creationPattern else { return false }
        return creationPattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }

    /// CamelCase identifiers that a line presents as code: backticked identifiers with at least
    /// two capitalised humps, and unquoted names ending in a type suffix such as `Adapter`.
    public static func symbols(in line: String) -> [String] {
        var out: [String] = []
        let range = NSRange(line.startIndex..., in: line)
        func accept(_ s: String) {
            guard s.count >= 6, !nonSymbolWords.contains(s), !out.contains(s) else { return }
            let uppers = s.filter(\.isUppercase).count
            guard uppers >= 2, s.contains(where: \.isLowercase) else { return }
            out.append(s)
        }
        for m in backtickPattern?.matches(in: line, range: range) ?? [] {
            if let r = Range(m.range(at: 1), in: line) { accept(String(line[r])) }
        }
        for m in suffixPattern?.matches(in: line, range: range) ?? [] {
            if let r = Range(m.range(at: 1), in: line) { accept(String(line[r])) }
        }
        return out
    }

    /// Repository-relative paths (files or directories) cited in a line. URLs are ignored, and
    /// a path only counts when its first component is a real top-level entry of the repository,
    /// so prose such as "and/or" or "input/output" is not mistaken for a path.
    public static func repositoryPaths(in line: String, topLevelEntries: [String]) -> [String] {
        var text = line
        if let urlPattern {
            text = urlPattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        }
        let tops = Set(topLevelEntries)
        var out: [String] = []
        for m in pathPattern?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? [] {
            guard let r = Range(m.range(at: 1), in: text) else { continue }
            var path = String(text[r])
            if path.hasPrefix("./") { path.removeFirst(2) }
            while let last = path.last, ".,;:)".contains(last) { path.removeLast() }
            // Strip a trailing `:123` line reference.
            if let colon = path.firstIndex(of: ":") { path = String(path[..<colon]) }
            guard let first = path.split(separator: "/").first.map(String.init), tops.contains(first) else { continue }
            if !out.contains(path) { out.append(path) }
        }
        return out
    }

    public static func normalize(_ path: String) -> String {
        path.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

// MARK: Architectural restraint

/// Rejects recommendations to introduce libraries, packages or infrastructure that the
/// repository does not declare, unless the line shows a requirement grounded in a real file.
public enum ArchitecturalRestraintGuard {
    public struct Library: Sendable, Equatable {
        public let displayName: String
        public let packageNames: [String]
        public let category: String
        let pattern: String
    }

    public static let catalog: [Library] = [
        lib("Knex", ["knex"], "database query builder"),
        lib("Prisma", ["prisma", "@prisma/client"], "database query builder"),
        lib("Drizzle", ["drizzle-orm"], "database query builder", pattern: #"drizzle"#),
        lib("TypeORM", ["typeorm"], "database query builder"),
        lib("Sequelize", ["sequelize"], "database query builder"),
        lib("Kysely", ["kysely"], "database query builder"),
        lib("Winston", ["winston"], "logging"),
        lib("Pino", ["pino"], "logging"),
        lib("Bunyan", ["bunyan"], "logging"),
        lib("Joi", ["joi"], "schema validation"),
        lib("Zod", ["zod"], "schema validation"),
        lib("Yup", ["yup"], "schema validation"),
        lib("Ajv", ["ajv"], "schema validation"),
        lib("Valibot", ["valibot"], "schema validation"),
        lib("Helmet", ["helmet"], "HTTP security headers"),
        lib("Express Rate Limit", ["express-rate-limit"], "rate limiting", pattern: #"express[- ]rate[- ]limit"#),
        lib("rate-limiter-flexible", ["rate-limiter-flexible"], "rate limiting"),
        lib("Socket.IO", ["socket.io", "socket.io-client"], "realtime transport", pattern: #"socket\.?io"#),
        lib("Redis", ["redis", "ioredis"], "cache / queue infrastructure"),
        lib("BullMQ", ["bullmq"], "cache / queue infrastructure"),
        lib("Kafka", ["kafkajs"], "cache / queue infrastructure", pattern: #"kafka"#),
        lib("Express", ["express"], "HTTP server framework"),
        lib("Fastify", ["fastify"], "HTTP server framework"),
        lib("NestJS", ["@nestjs/core"], "HTTP server framework", pattern: #"nest\.?js"#),
        lib("Redux", ["redux", "@reduxjs/toolkit"], "client state management"),
        lib("MobX", ["mobx"], "client state management"),
        lib("Zustand", ["zustand"], "client state management"),
        lib("Axios", ["axios"], "HTTP client"),
        lib("Lodash", ["lodash"], "utility library"),
        lib("Moment", ["moment"], "date library", pattern: #"moment(?:\.js)?"#)
    ]

    private static func lib(_ name: String, _ packages: [String], _ category: String, pattern: String? = nil) -> Library {
        let p = pattern ?? NSRegularExpression.escapedPattern(for: name.lowercased())
        return Library(displayName: name, packageNames: packages, category: category, pattern: #"(?<![a-z0-9_\-])"# + p + #"(?![a-z0-9_\-])"#)
    }

    static let recommendationPattern = try? NSRegularExpression(
        pattern: #"\b(add|adding|introduce|introducing|adopt|adopting|install|installing|integrate|integrating|use|using|migrate to|switch to|replace|consider|leverage|incorporate|recommend|should)\b"#,
        options: [.caseInsensitive]
    )
    static let newPackagePattern = try? NSRegularExpression(
        pattern: #"\b(create|add|introduce|extract|new)\b[^.\n]{0,40}\b(shared|common|new)\b[^.\n]{0,25}\b(package|library|module|workspace)\b|\bnew\s+(?:shared\s+)?package\b"#,
        options: [.caseInsensitive]
    )
    static let infrastructurePattern = try? NSRegularExpression(
        pattern: #"\b(add|introduce|set up|setup|implement|build)\b[^.\n]{0,30}\b(websocket|message queue|event bus|microservice|service mesh|graphql (?:server|gateway|layer))"#,
        options: [.caseInsensitive]
    )
    static let requirementPattern = try? NSRegularExpression(
        pattern: #"\b(because|required|requires|needed|needs|vulnerab|exploit|missing|lacks|no existing|cannot|can't|fails)\b"#,
        options: [.caseInsensitive]
    )

    public static func evaluate(
        line: String,
        citesValidPath: Bool,
        inventory: IntegrityRepositoryInventory,
        context: ClaimVerificationContext
    ) -> ClaimLineVerdict? {
        let lower = line.lowercased()
        let range = NSRange(lower.startIndex..., in: lower)
        let recommends = recommendationPattern?.firstMatch(in: lower, range: range) != nil
        let demonstratesNeed = citesValidPath && requirementPattern?.firstMatch(in: lower, range: range) != nil

        for library in catalog {
            guard let re = try? NSRegularExpression(pattern: library.pattern, options: [.caseInsensitive]),
                  re.firstMatch(in: lower, range: range) != nil else { continue }
            if context.isDeclared(library) { continue }
            let existing = catalog.filter { $0.category == library.category && $0 != library && context.isDeclared($0) }
            let existingNote = existing.isEmpty ? "" : " Existing \(library.category): \(existing.map(\.displayName).joined(separator: ", "))."
            let subject = "dependency:\(library.packageNames[0])"
            if demonstratesNeed {
                return ClaimLineVerdict(
                    outcome: .needsVerification, kind: .unsupportedExpansion, subjectKey: subject,
                    reason: "Proposes \(library.displayName) (\(library.category)), which is not a declared dependency.\(existingNote)",
                    requiredVerification: "Show why existing capabilities cannot meet the requirement before adding \(library.displayName)."
                )
            }
            let reason = recommends
                ? "Recommends introducing \(library.displayName) (\(library.category)) without a demonstrated requirement; it is not a declared dependency.\(existingNote)"
                : "Mentions \(library.displayName) (\(library.category)), which no manifest declares.\(existingNote)"
            return ClaimLineVerdict(outcome: .rejected, kind: .unsupportedExpansion, subjectKey: subject, reason: reason, requiredVerification: nil)
        }

        if newPackagePattern?.firstMatch(in: lower, range: range) != nil || infrastructurePattern?.firstMatch(in: lower, range: range) != nil {
            let packages = inventory.directoryTree.filter { $0.hasPrefix("packages/") }.map { String($0.dropFirst("packages/".count)) }
            let note = packages.isEmpty ? "" : " Existing packages: \(packages.prefix(8).joined(separator: ", "))."
            let subject = "expansion:" + String(ClaimSubjectExtractor.normalize(line).prefix(48))
            if demonstratesNeed {
                return ClaimLineVerdict(
                    outcome: .needsVerification, kind: .unsupportedExpansion, subjectKey: subject,
                    reason: "Proposes new architecture.\(note)",
                    requiredVerification: "Show that no existing package or module already provides this capability."
                )
            }
            return ClaimLineVerdict(
                outcome: .rejected, kind: .unsupportedExpansion, subjectKey: subject,
                reason: "Proposes new packages or infrastructure without a demonstrated requirement.\(note)",
                requiredVerification: nil
            )
        }
        return nil
    }
}

// MARK: Line verification

public enum ClaimLineVerifier {
    /// Checks one line of model output. Returns nil when the line contains nothing that
    /// deterministic checks can refute.
    public static func verify(
        line: String,
        inventory: IntegrityRepositoryInventory,
        context: ClaimVerificationContext
    ) -> ClaimLineVerdict? {
        let proposesCreation = ClaimSubjectExtractor.isCreationProposal(line)

        // Paths: a cited path that is not tracked is false unless the line proposes creating it.
        let paths = ClaimSubjectExtractor.repositoryPaths(in: line, topLevelEntries: inventory.topLevelEntries)
        let validPathCited = paths.contains { inventory.containsPath($0) }
        if !proposesCreation {
            for path in paths where !inventory.containsPath(path) {
                let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                var reason = "Path '\(trimmed)' does not exist at commit \(inventory.commitSHA.prefix(8))."
                if let real = context.normalizedPathIndex[ClaimSubjectExtractor.normalize(trimmed)], real != trimmed {
                    reason += " Did you mean '\(real)'?"
                }
                return ClaimLineVerdict(outcome: .rejected, kind: .nonexistentPath, subjectKey: "path:\(trimmed)", reason: reason, requiredVerification: nil)
            }
        }

        // Symbols: only judged when the lookup actually ran.
        if !proposesCreation, context.symbolLookupAvailable {
            for symbol in ClaimSubjectExtractor.symbols(in: line)
            where context.checkedSymbols.contains(symbol) && !context.existingSymbols.contains(symbol) {
                return ClaimLineVerdict(
                    outcome: .rejected, kind: .nonexistentSymbol, subjectKey: "symbol:\(symbol)",
                    reason: "Symbol '\(symbol)' does not occur in any tracked file at commit \(inventory.commitSHA.prefix(8)).",
                    requiredVerification: nil
                )
            }
        }

        if let restraint = ArchitecturalRestraintGuard.evaluate(line: line, citesValidPath: validPathCited, inventory: inventory, context: context) {
            return restraint
        }
        return nil
    }
}

// MARK: Context construction (runs real commands)

public enum RepositoryClaimVerifier {
    /// Looks up every symbol mentioned in `texts` with one `git grep`, reads dependency
    /// manifests, and indexes real paths for suggestions.
    public static func buildContext(
        inventory: IntegrityRepositoryInventory,
        texts: [String],
        priorRejections: [ClaimCorrectionEntry] = [],
        maxSymbols: Int = 80
    ) async -> ClaimVerificationContext {
        var symbols: [String] = []
        for text in texts {
            for line in text.components(separatedBy: .newlines) {
                for s in ClaimSubjectExtractor.symbols(in: line) where !symbols.contains(s) {
                    symbols.append(s)
                }
            }
        }
        symbols = Array(symbols.prefix(maxSymbols))
        let lookup = await lookUpSymbols(symbols, repositoryRoot: inventory.repositoryRoot)
        let manifests = readManifests(inventory: inventory)
        var priors: [String: ClaimCorrectionEntry] = [:]
        for p in priorRejections where p.resolvedAtCommit == nil { priors[p.subjectKey] = p }
        return ClaimVerificationContext(
            checkedSymbols: Set(symbols),
            existingSymbols: lookup.found,
            symbolLookupAvailable: lookup.available,
            declaredDependencies: manifests.dependencies,
            manifestCorpus: manifests.corpus,
            normalizedPathIndex: pathIndex(inventory: inventory),
            priorRejections: priors
        )
    }

    /// Returns the symbols that occur as whole words in tracked files.
    public static func lookUpSymbols(_ symbols: [String], repositoryRoot: String) async -> (found: Set<String>, available: Bool) {
        guard !symbols.isEmpty else { return ([], true) }
        var args = ["-C", repositoryRoot, "grep", "-I", "-w", "-F", "-o", "-h", "--no-color"]
        for s in symbols { args += ["-e", s] }
        guard let out = try? await ProcessRunner.capture("/usr/bin/git", args, timeout: 30) else { return ([], false) }
        // git grep exits 1 when nothing matched; anything else non-zero is a real failure.
        guard out.status == 0 || out.status == 1 else { return ([], false) }
        let wanted = Set(symbols)
        var found: Set<String> = []
        for line in out.stdout.split(whereSeparator: \.isNewline) {
            let token = line.trimmingCharacters(in: .whitespaces)
            if wanted.contains(token) { found.insert(token) }
        }
        return (found, true)
    }

    static func readManifests(inventory: IntegrityRepositoryInventory) -> (dependencies: Set<String>, corpus: String) {
        let root = URL(fileURLWithPath: inventory.repositoryRoot)
        var deps: Set<String> = []
        var corpus = ""
        for manifest in inventory.dependencyManifests {
            guard let text = try? String(contentsOf: root.appendingPathComponent(manifest), encoding: .utf8) else { continue }
            corpus += text.lowercased() + "\n"
            guard manifest.hasSuffix("package.json"),
                  let obj = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { continue }
            for key in ["dependencies", "devDependencies", "peerDependencies", "optionalDependencies"] {
                if let section = obj[key] as? [String: Any] {
                    for name in section.keys { deps.insert(name.lowercased()) }
                }
            }
        }
        return (deps, corpus)
    }

    static func pathIndex(inventory: IntegrityRepositoryInventory) -> [String: String] {
        var index: [String: String] = [:]
        for file in inventory.trackedFiles {
            let comps = file.split(separator: "/")
            var prefix = ""
            for (i, c) in comps.enumerated() {
                prefix = i == 0 ? String(c) : prefix + "/" + c
                let key = ClaimSubjectExtractor.normalize(prefix)
                if index[key] == nil { index[key] = prefix }
                if i >= 3 { break }
            }
        }
        return index
    }
}

// MARK: - Cross-run correction memory

/// One claim that deterministic verification proved false, remembered per project so later
/// runs are told about it and repeats are counted.
public struct ClaimCorrectionEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(projectID)|\(subjectKey)" }
    public let projectID: String
    public let subjectKey: String
    public var kind: ClaimRejectionKind
    public var reason: String
    public var exampleClaim: String
    public let firstRejectedCommit: String
    public var lastRejectedCommit: String
    public let firstSeen: Date
    public var lastSeen: Date
    /// Distinct runs in which the claim was made and rejected.
    public var runCount: Int
    /// Set when a later commit makes the claim true (e.g. the symbol now exists).
    public var resolvedAtCommit: String?
}

/// Measured quality of one stage in one run, used as the baseline for later runs.
public struct WorkerOutcomeSample: Codable, Sendable, Equatable {
    public let projectID: String
    public let modelID: String
    public let role: String
    public let quality: Double
    public let runID: String
    public let recordedAt: Date

    public init(projectID: String, modelID: String, role: String, quality: Double, runID: String, recordedAt: Date = Date()) {
        self.projectID = projectID
        self.modelID = modelID
        self.role = role
        self.quality = quality
        self.runID = runID
        self.recordedAt = recordedAt
    }
}

public struct ClaimCorrectionRecordResult: Sendable, Equatable {
    public let newSubjects: [String]
    /// Subjects a previous run already rejected: evidence that a correction did not stick.
    public let repeatedSubjects: [String]
}

/// Persistent memory of rejected claims and measured worker quality. Production uses
/// `FleetStorage.defaultDirectory`; tests pass a temporary file or nil (in-memory).
public actor ClaimCorrectionLedger {
    private struct Snapshot: Codable {
        var corrections: [ClaimCorrectionEntry] = []
        var outcomes: [WorkerOutcomeSample] = []
        var recordedRuns: [String] = []
    }

    public static var defaultFileURL: URL {
        FleetStorage.defaultDirectory.appendingPathComponent("claim-corrections.json")
    }

    private let fileURL: URL?
    private var snapshot: Snapshot
    private let maxOutcomesPerKey = 50

    public init(fileURL: URL?) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder.ledger.decode(Snapshot.self, from: data) {
            snapshot = decoded
        } else {
            snapshot = Snapshot()
        }
    }

    public func activeCorrections(projectID: String) -> [ClaimCorrectionEntry] {
        snapshot.corrections
            .filter { $0.projectID == projectID && $0.resolvedAtCommit == nil }
            .sorted { $0.runCount == $1.runCount ? $0.lastSeen > $1.lastSeen : $0.runCount > $1.runCount }
    }

    /// Records the rejections from one run. Calling it twice for the same run is a no-op, so
    /// replays and retries cannot inflate the repeat counters.
    @discardableResult
    public func record(
        projectID: String,
        commit: String,
        runID: String,
        rejections: [(kind: ClaimRejectionKind, subjectKey: String, reason: String, claim: String)],
        now: Date = Date()
    ) -> ClaimCorrectionRecordResult {
        let runKey = "\(projectID)|\(runID)"
        guard !snapshot.recordedRuns.contains(runKey) else { return ClaimCorrectionRecordResult(newSubjects: [], repeatedSubjects: []) }
        snapshot.recordedRuns.append(runKey)
        if snapshot.recordedRuns.count > 500 { snapshot.recordedRuns.removeFirst(snapshot.recordedRuns.count - 500) }

        var new: [String] = [], repeated: [String] = []
        var seenThisRun: Set<String> = []
        for r in rejections where seenThisRun.insert(r.subjectKey).inserted {
            if let i = snapshot.corrections.firstIndex(where: { $0.projectID == projectID && $0.subjectKey == r.subjectKey }) {
                if snapshot.corrections[i].resolvedAtCommit == nil { repeated.append(r.subjectKey) } else { new.append(r.subjectKey) }
                snapshot.corrections[i].runCount += 1
                snapshot.corrections[i].lastSeen = now
                snapshot.corrections[i].lastRejectedCommit = commit
                snapshot.corrections[i].reason = r.reason
                snapshot.corrections[i].resolvedAtCommit = nil
            } else {
                new.append(r.subjectKey)
                snapshot.corrections.append(ClaimCorrectionEntry(
                    projectID: projectID, subjectKey: r.subjectKey, kind: r.kind, reason: r.reason,
                    exampleClaim: String(r.claim.prefix(200)), firstRejectedCommit: commit,
                    lastRejectedCommit: commit, firstSeen: now, lastSeen: now, runCount: 1, resolvedAtCommit: nil
                ))
            }
        }
        persist()
        return ClaimCorrectionRecordResult(newSubjects: new, repeatedSubjects: repeated)
    }

    /// Marks corrections resolved when the repository changed and the claim is now true.
    public func resolve(projectID: String, subjectKeysNowTrue: Set<String>, commit: String) {
        var changed = false
        for i in snapshot.corrections.indices
        where snapshot.corrections[i].projectID == projectID
            && snapshot.corrections[i].resolvedAtCommit == nil
            && subjectKeysNowTrue.contains(snapshot.corrections[i].subjectKey) {
            snapshot.corrections[i].resolvedAtCommit = commit
            changed = true
        }
        if changed { persist() }
    }

    /// The corrections to put in front of workers, most-repeated first.
    public func promptBlock(projectID: String, limit: Int = 20) -> String? {
        let active = activeCorrections(projectID: projectID).prefix(limit)
        guard !active.isEmpty else { return nil }
        let lines = active.map { e in
            "- \(e.subjectKey): \(e.reason) (rejected in \(e.runCount) run\(e.runCount == 1 ? "" : "s"), last at \(e.lastRejectedCommit.prefix(8)))"
        }
        return """
        Claims that earlier runs verified as FALSE in this repository. Do not repeat them unless you cite a file and line that proves otherwise:
        \(lines.joined(separator: "\n"))
        """
    }

    public func recordOutcome(_ sample: WorkerOutcomeSample) {
        snapshot.outcomes.append(sample)
        let key = { (s: WorkerOutcomeSample) in "\(s.projectID)|\(s.modelID)|\(s.role)" }
        let k = key(sample)
        let matching = snapshot.outcomes.indices.filter { key(snapshot.outcomes[$0]) == k }
        if matching.count > maxOutcomesPerKey {
            let drop = Set(matching.prefix(matching.count - maxOutcomesPerKey))
            snapshot.outcomes = snapshot.outcomes.enumerated().filter { !drop.contains($0.offset) }.map(\.element)
        }
        persist()
    }

    /// Earlier measured qualities for a model in a role, oldest first.
    public func qualityHistory(projectID: String, modelID: String, role: String, excludingRunID: String? = nil) -> [Double] {
        snapshot.outcomes
            .filter { $0.projectID == projectID && $0.modelID == modelID && $0.role == role && $0.runID != excludingRunID }
            .map(\.quality)
    }

    private func persist() {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder.ledger.encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Persistence is best effort; the in-memory ledger still serves this session.
        }
    }
}

private extension JSONEncoder {
    static var ledger: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}

private extension JSONDecoder {
    static var ledger: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

// MARK: - Deterministic repository facts for prompts

public enum RepositoryFactSheet {
    /// Facts read from the inventory, stated so workers don't have to guess them.
    public static func promptBlock(inventory: IntegrityRepositoryInventory) -> String {
        let apps = inventory.directoryTree.filter { $0.hasPrefix("apps/") }
        let packages = inventory.directoryTree.filter { $0.hasPrefix("packages/") }
        let testDirs = inventory.topLevelEntries.filter { ["tests", "test", "Tests", "spec", "e2e"].contains($0) }
        var lines = [
            "Verified repository facts (from git at \(inventory.commitSHA.prefix(8)); treat as ground truth):",
            "- Top-level entries: \(inventory.topLevelEntries.prefix(30).joined(separator: ", "))",
            "- Frameworks declared in manifests: \(inventory.frameworks.isEmpty ? "none detected" : inventory.frameworks.joined(separator: ", "))",
            "- Test systems: \(inventory.testSystems.isEmpty ? "none detected" : inventory.testSystems.joined(separator: ", "))"
        ]
        if !apps.isEmpty { lines.append("- Apps: \(apps.joined(separator: ", "))") }
        if !packages.isEmpty { lines.append("- Existing packages: \(packages.joined(separator: ", "))") }
        if !testDirs.isEmpty { lines.append("- Test directories: \(testDirs.joined(separator: ", "))") }
        if !inventory.rootCIWorkflows.isEmpty { lines.append("- CI workflows: \(inventory.rootCIWorkflows.joined(separator: ", "))") }
        lines.append("- Before recommending a new dependency, package or service, check these facts for an existing capability and name the file that shows the gap.")
        return lines.joined(separator: "\n")
    }
}

// MARK: - Final-report filtering and duplicate collapse

public struct RemovedReportLine: Sendable, Equatable {
    public let line: String
    public let kind: ClaimRejectionKind
    public let reason: String
}

public enum FinalReportEvidenceFilter {
    /// Removes lines that deterministic checks refute from the published answer and lists them
    /// at the end, so the reader can see what was dropped and why. Code blocks are left alone.
    public static func filter(
        _ text: String,
        inventory: IntegrityRepositoryInventory,
        context: ClaimVerificationContext
    ) -> (text: String, removed: [RemovedReportLine]) {
        var kept: [String] = []
        var removed: [RemovedReportLine] = []
        var inFence = false
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inFence.toggle(); kept.append(line); continue }
            if inFence || line.trimmingCharacters(in: .whitespaces).hasPrefix("#") { kept.append(line); continue }
            if let v = ClaimLineVerifier.verify(line: line, inventory: inventory, context: context), v.outcome == .rejected {
                removed.append(RemovedReportLine(line: line.trimmingCharacters(in: .whitespaces), kind: v.kind, reason: v.reason))
            } else {
                kept.append(line)
            }
        }
        guard !removed.isEmpty else { return (text, []) }
        var out = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        out += "\n\n## Removed by evidence gate\n"
        out += removed.map { "- \($0.reason) — \"\(String($0.line.prefix(140)))\"" }.joined(separator: "\n")
        return (out, removed)
    }
}

public enum ReportDuplicateCollapser {
    /// Internal per-worker gate headings such as `### API review (agent: w1)` must never be
    /// published; when they are, a model has echoed its input.
    static let agentMarker = try? NSRegularExpression(pattern: #"\(agent: [A-Za-z0-9_\-]+\)"#)

    /// Collapses repeated reports. A model asked to critique a draft often reprints the draft
    /// and then the corrected version, and synthesizers often restate each worker before
    /// merging. Sections (split at markdown headings and horizontal rules) that are near
    /// duplicates of another section are dropped, keeping the later, refined copy. Repeated
    /// paragraphs inside the remaining text are removed too.
    public static func collapse(_ text: String, threshold: Double = 0.8) -> (text: String, removedSections: Int) {
        var sections: [[String]] = [[]]
        for line in text.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            let isRule = t == "---" || t == "***" || t == "___"
            if (t.hasPrefix("#") || isRule) && !(sections.last?.isEmpty ?? true) { sections.append([]) }
            if !isRule { sections[sections.count - 1].append(line) }
        }
        let bodies = sections.map { $0.joined(separator: "\n") }
        let shingles = bodies.map(shingleSet)
        var drop = Set<Int>()
        for (i, body) in bodies.enumerated() {
            if let agentMarker, let first = sections[i].first,
               agentMarker.firstMatch(in: first, range: NSRange(first.startIndex..., in: first)) != nil {
                drop.insert(i)
                _ = body
            }
        }
        for i in bodies.indices where !drop.contains(i) {
            for j in bodies.indices where j > i && !drop.contains(j) {
                guard !shingles[i].isEmpty, !shingles[j].isEmpty else { continue }
                let inter = Double(shingles[i].intersection(shingles[j]).count)
                let smaller = Double(min(shingles[i].count, shingles[j].count))
                let union = Double(shingles[i].union(shingles[j]).count)
                if inter / union >= threshold || (smaller >= 12 && inter / smaller >= 0.9) {
                    // Keep the later copy unless the earlier one is clearly more complete.
                    if shingles[i].count > shingles[j].count * 2 { drop.insert(j) } else { drop.insert(i); break }
                }
            }
        }
        let keptBodies = bodies.indices.filter { !drop.contains($0) }.map { bodies[$0] }
        var seenParagraphs: Set<String> = []
        let paragraphs = keptBodies.joined(separator: "\n\n").components(separatedBy: "\n\n")
        var outParagraphs: [String] = []
        for p in paragraphs {
            let norm = p.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            if norm.isEmpty { continue }
            if norm.count >= 40 && !seenParagraphs.insert(norm).inserted { continue }
            outParagraphs.append(p.trimmingCharacters(in: .newlines))
        }
        return (outParagraphs.joined(separator: "\n\n"), drop.count)
    }

    static func shingleSet(_ text: String) -> Set<String> {
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard words.count >= 3 else { return Set(words) }
        var out: Set<String> = []
        for i in 0...(words.count - 3) { out.insert(words[i..<(i + 3)].joined(separator: " ")) }
        return out
    }
}

// MARK: - Run counters

/// Counters for one run, scoped to that run's stage nodes (standby machines excluded).
public struct RunCounterSnapshot: Sendable, Equatable {
    public struct Node: Sendable, Equatable {
        public let isTerminalSuccess: Bool
        public let isActive: Bool
        public let isFailed: Bool
        public init(isTerminalSuccess: Bool, isActive: Bool, isFailed: Bool) {
            self.isTerminalSuccess = isTerminalSuccess
            self.isActive = isActive
            self.isFailed = isFailed
        }
    }

    public let runID: String
    public let total: Int
    public let done: Int
    public let running: Int
    public let failed: Int

    public init(runID: String, nodes: [Node]) {
        self.runID = runID
        total = nodes.count
        done = nodes.filter(\.isTerminalSuccess).count
        running = nodes.filter(\.isActive).count
        failed = nodes.filter(\.isFailed).count
    }

    /// Problems with the combination of counters and progress; empty when they agree.
    public func inconsistencies(percentComplete: Int) -> [String] {
        var out: [String] = []
        if done + running + failed > total { out.append("done + running + failed exceeds total") }
        if percentComplete >= 100 && running > 0 { out.append("100% complete while \(running) stage(s) still running") }
        if total > 0 && done == total && percentComplete < 100 { out.append("all stages done but progress is \(percentComplete)%") }
        return out
    }
}
