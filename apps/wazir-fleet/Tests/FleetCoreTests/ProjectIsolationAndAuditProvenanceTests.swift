import Foundation
import Testing
@testable import FleetCore

@Suite("P0 Project Isolation, Audit Integrity & Execution Provenance")
struct ProjectIsolationAndAuditProvenanceTests {

    private func makeTempRepo(name: String, files: [String: String]) throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("fleet-iso-\(UUID().uuidString.prefix(8))", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        for (rel, content) in files {
            let url = base.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: url)
        }
        return base
    }

    @Test("1-5. Independent Repos A (code defects), B (security secrets), and C (empty) remain strictly isolated")
    func test01To05_ThreeReposStrictlyIsolatedAndEmptyNotAssessed() async throws {
        let repoA = try makeTempRepo(name: "RepoA", files: [
            "Sources/App.swift": "func run() { let _ = try! JSONDecoder().decode(Int.self, from: Data()) }\n",
            "Tests/AppTests.swift": "func testOk() {}\n"
        ])
        let repoB = try makeTempRepo(name: "RepoB", files: [
            "Sources/Auth.swift": "let api_key = \"sk-live-1234567890abcdef\"\nlet url = \"http://api.example.com/login\"\n",
            "Tests/AuthTests.swift": "func testAuth() {}\n"
        ])
        let repoC = try makeTempRepo(name: "RepoC", files: [:])

        let storage = FleetStorage.inMemoryOrFallback()
        let engine = UnifiedQualityAssuranceEngine(storage: storage)

        let snapA = await engine.runUnifiedEvaluation(projectPath: repoA.path)
        let snapB = await engine.runUnifiedEvaluation(projectPath: repoB.path)
        let snapC = await engine.runUnifiedEvaluation(projectPath: repoC.path)

        #expect(snapA.projectID != snapB.projectID)
        #expect(snapA.findings.contains { $0.affectedFile.contains("App.swift") })
        #expect(!snapB.findings.contains { $0.affectedFile.contains("App.swift") })
        #expect(snapB.findings.contains { $0.affectedFile.contains("Auth.swift") && $0.domain == .security })
        #expect(!snapA.findings.contains { $0.affectedFile.contains("Auth.swift") })

        // Repo C (empty) must report Not Assessed and nil score, never inheriting A or B
        #expect(snapC.overallQualityScore == nil)
        #expect(snapC.scoreQualification == .notAssessed)
        #expect(snapC.findings.isEmpty)
    }

    @Test("6 & 15 & 16. Project switch, mismatched projectID, and late worker callbacks are rejected")
    func test06_15_16_ContextValidationRejectsMismatchedAndLateResults() throws {
        let repoA = try makeTempRepo(name: "RepoA", files: ["Sources/Main.swift": "let x = 1\n"])
        let idA = try CanonicalProjectResolver.resolve(path: repoA.path)
        let ctxA = ImmutableProjectExecutionContext(identity: idA, runID: "run-A-1")

        // Mismatched projectID rejected
        var threwProjMismatch = false
        do {
            try ctxA.validateResultAttribution(resultProjectID: "proj-other", resultRunID: "run-A-1")
        } catch let e as ProjectIsolationError {
            if case .projectMismatch = e { threwProjMismatch = true }
        }
        #expect(threwProjMismatch)

        // Late/mismatched runID rejected
        var threwRunMismatch = false
        do {
            try ctxA.validateResultAttribution(resultProjectID: idA.projectID, resultRunID: "run-stale")
        } catch let e as ProjectIsolationError {
            if case .runMismatch = e { threwRunMismatch = true }
        }
        #expect(threwRunMismatch)

        // Unrelated file path / traversal rejected
        var threwTraversal = false
        do {
            try ctxA.validateResultAttribution(resultProjectID: idA.projectID, resultRunID: "run-A-1", referencedFiles: ["../../etc/passwd"])
        } catch let e as ProjectIsolationError {
            if case .pathTraversalRejected = e { threwTraversal = true }
        }
        #expect(threwTraversal)
    }

    @Test("7, 8 & 9. Concurrent audits and restart persistence preserve per-project snapshots")
    func test07To09_ConcurrentAuditsAndRestartPersistence() async throws {
        let repoA = try makeTempRepo(name: "ConcurrentA", files: ["Sources/A.swift": "let a = 1\n"])
        let repoB = try makeTempRepo(name: "ConcurrentB", files: ["Sources/B.swift": "let b = 2\n"])
        let storage = FleetStorage.inMemoryOrFallback()
        let engine1 = UnifiedQualityAssuranceEngine(storage: storage)

        async let sA = engine1.runUnifiedEvaluation(projectPath: repoA.path)
        async let sB = engine1.runUnifiedEvaluation(projectPath: repoB.path)
        let (resA, resB) = await (sA, sB)
        #expect(resA.projectID != resB.projectID)

        // Simulate restart with fresh engine instance reading same storage
        let engine2 = UnifiedQualityAssuranceEngine(storage: storage)
        let reloadedA = await engine2.latestDashboardSnapshot(forProjectPath: repoA.path)
        let reloadedB = await engine2.latestDashboardSnapshot(forProjectPath: repoB.path)
        #expect(reloadedA?.projectID == resA.projectID)
        #expect(reloadedB?.projectID == resB.projectID)
    }

    @Test("10 & 24. Modifying source code invalidates cache; Run Fresh Audit vs View Previous Audit")
    func test10And24_CacheInvalidationAndFreshVsCached() async throws {
        let repo = try makeTempRepo(name: "CacheRepo", files: ["Sources/Svc.swift": "let ok = true\n"])
        let storage = FleetStorage.inMemoryOrFallback()
        let engine = UnifiedQualityAssuranceEngine(storage: storage)

        let fresh1 = await engine.runUnifiedEvaluation(projectPath: repo.path, forceFresh: true)
        #expect(fresh1.scoreQualification == .verified)

        let cached = await engine.runUnifiedEvaluation(projectPath: repo.path, forceFresh: false)
        #expect(cached.scoreQualification == .cached)
        #expect(cached.lifecycleState == .cachedResult)
        #expect(cached.cacheMetadata?.originalRunID == fresh1.runID)

        // Modify source code -> fingerprint changes -> cache misses & runs fresh
        try Data("let bad = try! Int(\"x\")!\n".utf8).write(to: repo.appendingPathComponent("Sources/Svc.swift"))
        let afterEdit = await engine.runUnifiedEvaluation(projectPath: repo.path, forceFresh: false)
        #expect(afterEdit.scoreQualification == .verified)
        #expect(afterEdit.workingTreeFingerprint != fresh1.workingTreeFingerprint)
    }

    @Test("11, 12, 13 & 14. Identical branch/display names get distinct IDs; inaccessible repo rejected")
    func test11To14_IdenticalNamesAndInaccessibleRepoRejected() throws {
        let r1 = try makeTempRepo(name: "app", files: ["Sources/One.swift": "let x = 1\n"])
        let r2 = try makeTempRepo(name: "app", files: ["Sources/Two.swift": "let y = 2\n"])
        let id1 = try CanonicalProjectResolver.resolve(path: r1.path)
        let id2 = try CanonicalProjectResolver.resolve(path: r2.path)
        #expect(id1.displayName == id2.displayName)
        #expect(id1.activeBranch == id2.activeBranch)
        #expect(id1.projectID != id2.projectID)

        var threwInaccessible = false
        do {
            _ = try CanonicalProjectResolver.resolve(path: "/nonexistent/fleet/path/\(UUID().uuidString)")
        } catch let e as ProjectIsolationError {
            if case .inaccessibleRepository = e { threwInaccessible = true }
        }
        #expect(threwInaccessible)
    }

    @Test("17 & 18. Cross-project artifact access and conversation reuse are blocked")
    func test17And18_CrossProjectArtifactsAndConversationsBlocked() async throws {
        let store = ProjectScopedArtifactStore()
        _ = try store.saveArtifact(["secret": "alpha"], projectID: "proj-alpha", filename: "audit.json")

        var blockedArtifact = false
        do {
            _ = try store.readArtifact([String: String].self, requestingProjectID: "proj-beta", targetProjectID: "proj-alpha", filename: "audit.json")
        } catch let e as ProjectIsolationError {
            if case .projectMismatch = e { blockedArtifact = true }
        }
        #expect(blockedArtifact)

        let convs = ProjectScopedConversationRegistry()
        try await convs.appendMessage(projectID: "proj-alpha", conversationID: "conv-1", message: "Alpha context")
        var blockedConv = false
        do {
            try await convs.appendMessage(projectID: "proj-beta", conversationID: "conv-1", message: "Beta leak")
        } catch let e as ProjectIsolationError {
            if case .crossProjectConversationReuse = e { blockedConv = true }
        }
        #expect(blockedConv)
    }

    @Test("19-23 & 25. History isolation, deletion isolation, and legacy migration quarantine")
    func test19To23And25_HistoryDeletionAndMigrationQuarantine() async throws {
        let repoA = try makeTempRepo(name: "HistA", files: ["Sources/A.swift": "let a = 1\n"])
        let repoB = try makeTempRepo(name: "HistB", files: ["Sources/B.swift": "let b = 2\n"])
        let storage = FleetStorage.inMemoryOrFallback()
        let engine = UnifiedQualityAssuranceEngine(storage: storage)

        let snapA = await engine.runUnifiedEvaluation(projectPath: repoA.path)
        let snapB = await engine.runUnifiedEvaluation(projectPath: repoB.path)
        #expect(snapA.history.count == 1)
        #expect(snapB.history.count == 1)

        await engine.deleteProjectData(forProjectID: snapA.projectID)
        #expect(await engine.latestDashboardSnapshot(forProjectPath: repoA.path) == nil)
        #expect(await engine.latestDashboardSnapshot(forProjectPath: repoB.path) != nil)

        // Legacy data migration & quarantine
        let migration = HistoricalAuditMigrationEngine.migrateAndQuarantine(records: [
            LegacyAuditRecordInput(recordID: "leg-1", projectPath: repoB.path, runID: "r1", commitSHA: "abc", score: 88),
            LegacyAuditRecordInput(recordID: "leg-2", projectPath: nil, runID: "r2", commitSHA: nil, score: 90),
            LegacyAuditRecordInput(recordID: "leg-3", projectPath: repoB.path, runID: "r3", commitSHA: "def", score: 150)
        ])
        #expect(migration.verifiedCount == 1)
        #expect(migration.quarantinedAmbiguousCount == 1)
        #expect(migration.quarantinedInvalidCount == 1)
        #expect(migration.quarantinedRecordIDs.contains("leg-2"))
        #expect(migration.quarantinedRecordIDs.contains("leg-3"))
    }
}
