import Foundation
import Testing
@testable import FleetCore

@Suite("Repository Context, Code Review Execution & Evidence Integrity Tests")
struct RepositoryContextAndReviewIntegrityTests {

    private func createTempGitRepo(name: String, files: [String: String]) throws -> (url: URL, commitSHA: String) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fleet-review-test-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        func gitSync(_ args: [String]) throws -> String {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            proc.arguments = args
            proc.currentDirectoryURL = dir
            let out = Pipe()
            proc.standardOutput = out
            proc.standardError = out
            try proc.run()
            proc.waitUntilExit()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        _ = try gitSync(["init", "-b", "main"])
        _ = try gitSync(["config", "user.email", "test@fleet.local"])
        _ = try gitSync(["config", "user.name", "Fleet Test"])

        for (rel, content) in files {
            let fileURL = dir.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: fileURL, atomically: true, encoding: .utf8)
        }

        _ = try gitSync(["add", "."])
        _ = try gitSync(["commit", "-m", "Initial seeded commit"])
        let sha = try gitSync(["rev-parse", "HEAD"])
        return (dir, sha)
    }

    @Test("1. Agent starts from '/' instead of selected repository -> preflight blocks dispatch")
    func testAgentStartsFromRootIsBlocked() async {
        let ctx = ProjectExecutionContext(
            projectID: "root-test",
            repositoryID: "/",
            repositoryCanonicalIdentity: "/",
            repositoryPath: "/",
            branch: "main",
            commitSHA: "HEAD"
        )
        let report = await EvidenceBackedCodeReviewEngine.runReview(context: ctx)
        #expect(report.state == .blocked)
        #expect(!report.preflight.passed)
        #expect(report.preflight.failureReasons.contains { $0.contains("repository_exists") })
    }

    @Test("2. Selected repository does not exist -> preflight blocks dispatch")
    func testMissingRepositoryIsBlocked() async {
        let missingPath = "/tmp/nonexistent-fleet-repo-\(UUID().uuidString)"
        let ctx = ProjectExecutionContext(
            projectID: "missing",
            repositoryID: missingPath,
            repositoryCanonicalIdentity: missingPath,
            repositoryPath: missingPath,
            branch: "main",
            commitSHA: "HEAD"
        )
        let preflight = await MandatoryExecutionPreflightEngine.runPreflight(context: ctx)
        #expect(!preflight.passed)
    }

    @Test("3. Remote worker cannot access repository -> excluded from assignment and preflight blocks")
    func testRemoteWorkerWithoutAccessExcluded() async {
        let remoteNoCheckout = DistributedWorkerProfile(
            id: "dgx-remote",
            machineName: "dgx",
            providerKind: "qwen",
            capabilityClass: .remoteExecutionWorker,
            isAvailable: true,
            hasRepositoryCheckout: false
        )
        let localOK = DistributedWorkerProfile(
            id: "macbook-local",
            machineName: "macbook",
            providerKind: "claude",
            capabilityClass: .localExecutionCapableCLI,
            isAvailable: true,
            hasRepositoryCheckout: true,
            checkoutCommitSHA: "abc1234"
        )
        let selection = DistributedWorkerRepositoryAccessCoordinator.selectEligibleWorkers(
            candidates: [remoteNoCheckout, localOK],
            requiredCommitSHA: "abc1234"
        )
        #expect(selection.eligible.map(\.id) == ["macbook-local"])
        #expect(selection.excluded.count == 1)
    }

    @Test("4 & 5. Worker receives wrong project ID or wrong commit -> preflight blocks")
    func testWrongProjectIDAndWrongCommitBlocked() async throws {
        let repo = try createTempGitRepo(name: "swift-repo", files: [
            "Package.swift": "// swift-tools-version: 6.0\n",
            "Sources/App.swift": "func hello() -> String { return \"ok\" }\n"
        ])
        defer { try? FileManager.default.removeItem(at: repo.url) }

        let ctx = ProjectExecutionContext(
            projectID: "expected-proj",
            repositoryID: repo.url.path,
            repositoryCanonicalIdentity: repo.url.path,
            repositoryPath: repo.url.path,
            branch: "main",
            commitSHA: repo.commitSHA
        )

        let wrongProj = await MandatoryExecutionPreflightEngine.runPreflight(
            context: ctx,
            workerReportedProjectID: "other-proj"
        )
        #expect(!wrongProj.passed)
        #expect(wrongProj.failureReasons.contains { $0.contains("project_identity_match") })

        let wrongCommit = await MandatoryExecutionPreflightEngine.runPreflight(
            context: ctx,
            workerCheckoutCommitSHA: "deadbeef00000000"
        )
        #expect(!wrongCommit.passed)
        #expect(wrongCommit.failureReasons.contains { $0.contains("expected_commit_available") })
    }

    @Test("6. Switching projects does not mutate pinned ProjectExecutionContext")
    func testPinnedContextImmutableAcrossProjectSwitch() {
        let ctxA = ProjectExecutionContext(
            projectID: "proj-a",
            repositoryID: "/tmp/repo-a",
            repositoryCanonicalIdentity: "/tmp/repo-a",
            repositoryPath: "/tmp/repo-a",
            branch: "main",
            commitSHA: "1111111"
        )
        let scoped = ctxA.scoped(subtaskID: "w0", workerID: "dgx", modelID: "qwen3-coder")
        #expect(scoped.projectID == "proj-a")
        #expect(scoped.repositoryPath == "/tmp/repo-a")
        #expect(scoped.commitSHA == "1111111")
    }

    @Test("7, 8, 10 & 11. Rejects Solidity fabrication, generic checklist, unverified command claim, and nonexistent file")
    func testRejectsFabricationsAndInvalidFindings() async throws {
        let repo = try createTempGitRepo(name: "swift-seeded", files: [
            "Package.swift": "// swift-tools-version: 6.0\n",
            "Sources/Service.swift": "func loadConfig() {\n    let x = try! JSONDecoder().decode([String].self, from: Data())\n}\n"
        ])
        defer { try? FileManager.default.removeItem(at: repo.url) }

        let ctx = ProjectExecutionContext(
            projectID: "swift-seeded",
            repositoryID: repo.url.path,
            repositoryCanonicalIdentity: repo.url.path,
            repositoryPath: repo.url.path,
            branch: "main",
            commitSHA: repo.commitSHA
        )

        // 8. Generic checklist without inspecting code
        let checklistReport = await EvidenceBackedCodeReviewEngine.runReview(
            context: ctx,
            rawModelNarrative: "- [ ] Check error handling\n- [ ] Follow best practices"
        )
        #expect(checklistReport.state == .failed)
        #expect(checklistReport.rejectedFindings.first?.rejectionReason == .genericChecklistWithoutCodeInspection)

        // 7, 10, 11. Fabricated Solidity, unverified test claim, nonexistent file vs valid finding
        let candidates = [
            CodeReviewFindingRecord(
                projectID: "swift-seeded",
                severity: .critical,
                relativeFilePath: "contracts/Token.sol",
                lineStart: 10,
                lineEnd: 12,
                functionOrComponent: "transfer",
                defectDescription: "Solidity pragma solidity reentrancy vulnerability in ERC20 contract",
                supportingSourceEvidence: "function transfer()",
                failureMechanism: "Reentrancy",
                potentialImpact: "Drain",
                recommendedRemediation: "Use ReentrancyGuard",
                confidenceLevel: 0.9,
                reviewedCommitSHA: repo.commitSHA
            ),
            CodeReviewFindingRecord(
                projectID: "swift-seeded",
                severity: .high,
                relativeFilePath: "Sources/DoesNotExist.swift",
                lineStart: 1,
                lineEnd: 2,
                functionOrComponent: "missingFn",
                defectDescription: "Nonexistent file reference",
                supportingSourceEvidence: "let a = 1",
                failureMechanism: "None",
                potentialImpact: "None",
                recommendedRemediation: "None",
                confidenceLevel: 0.8,
                reviewedCommitSHA: repo.commitSHA
            ),
            CodeReviewFindingRecord(
                projectID: "swift-seeded",
                severity: .high,
                relativeFilePath: "Sources/Service.swift",
                lineStart: 2,
                lineEnd: 2,
                functionOrComponent: "loadConfig",
                defectDescription: "Claimed swift test failed without execution record",
                supportingSourceEvidence: "try! JSONDecoder()",
                failureMechanism: "Trap",
                potentialImpact: "Crash",
                recommendedRemediation: "Use do/catch",
                confidenceLevel: 0.9,
                reviewedCommitSHA: repo.commitSHA,
                claimedCommand: "swift test --unexecuted"
            ),
            CodeReviewFindingRecord(
                projectID: "swift-seeded",
                severity: .high,
                relativeFilePath: "Sources/Service.swift",
                lineStart: 2,
                lineEnd: 2,
                functionOrComponent: "loadConfig",
                defectDescription: "Force-try (try!) runtime trap in loadConfig",
                supportingSourceEvidence: "try! JSONDecoder()",
                failureMechanism: "Unchecked JSONDecoder trap",
                potentialImpact: "App crash on invalid data",
                recommendedRemediation: "Use do/catch",
                confidenceLevel: 0.95,
                reviewedCommitSHA: repo.commitSHA
            )
        ]

        let review = await EvidenceBackedCodeReviewEngine.runReview(
            context: ctx,
            candidateFindings: candidates
        )
        #expect(review.state == .completed)
        #expect(review.verifiedFindings.count == 1)
        #expect(review.rejectedFindings.count == 3)
        #expect(review.rejectedFindings.contains { $0.rejectionReason == .hallucinatedLanguageOrRepo })
        #expect(review.rejectedFindings.contains { $0.rejectionReason == .nonexistentFile })
        #expect(review.rejectedFindings.contains { $0.rejectionReason == .unverifiedCommandExecution })
    }

    @Test("9, 15 & 16. Project isolation, restart persistence, and simultaneous audits without cross-project contamination")
    func testProjectIsolationAndRestartPersistence() async throws {
        let repoA = try createTempGitRepo(name: "projA", files: [
            "Package.swift": "// swift-tools-version: 6.0\n",
            "Sources/A.swift": "func alpha() { let _ = try! Data(contentsOf: URL(fileURLWithPath: \"/\")) }\n"
        ])
        let repoB = try createTempGitRepo(name: "projB", files: [
            "pyproject.toml": "[project]\nname = \"projB\"\n",
            "src/b.py": "def beta(expr):\n    return eval(expr)\n"
        ])
        defer {
            try? FileManager.default.removeItem(at: repoA.url)
            try? FileManager.default.removeItem(at: repoB.url)
        }

        let tmpStorageDir = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-iso-\(UUID().uuidString)", isDirectory: true)
        let storage1 = try FleetStorage(location: .directory(tmpStorageDir))
        let store1 = ProjectIsolationStore(storage: storage1)

        let ctxA = ProjectExecutionContext(
            projectID: "projA",
            repositoryID: repoA.url.path,
            repositoryCanonicalIdentity: repoA.url.path,
            repositoryPath: repoA.url.path,
            branch: "main",
            commitSHA: repoA.commitSHA
        )
        let ctxB = ProjectExecutionContext(
            projectID: "projB",
            repositoryID: repoB.url.path,
            repositoryCanonicalIdentity: repoB.url.path,
            repositoryPath: repoB.url.path,
            branch: "main",
            commitSHA: repoB.commitSHA
        )

        async let revA = EvidenceBackedCodeReviewEngine.runReview(context: ctxA)
        async let revB = EvidenceBackedCodeReviewEngine.runReview(context: ctxB)
        let (reportA, reportB) = await (revA, revB)

        // End-to-end verification of two distinct repositories (Swift & Python)
        #expect(reportA.state == .completed)
        #expect(reportB.state == .completed)
        #expect(reportA.toolchain.detectedLanguages.contains("Swift"))
        #expect(reportB.toolchain.detectedLanguages.contains("Python"))
        #expect(reportA.verifiedFindings.allSatisfy { $0.projectID == "projA" && $0.relativeFilePath == "Sources/A.swift" })
        #expect(reportB.verifiedFindings.allSatisfy { $0.projectID == "projB" && $0.relativeFilePath == "src/b.py" })

        await store1.cacheReviewReport(reportA, for: ctxA)
        await store1.cacheReviewReport(reportB, for: ctxB)

        // 9. Cache lookup for ctxB never returns ctxA
        let lookupB = await store1.lookupCachedReview(for: ctxB)
        #expect(lookupB?.context.projectID == "projB")

        // 15. Simulate Fleet restart with a new store backed by same SQLite directory
        let storage2 = try FleetStorage(location: .directory(tmpStorageDir))
        let store2 = ProjectIsolationStore(storage: storage2)
        let persistedA = await store2.lookupCachedReview(for: ctxA)
        #expect(persistedA?.context.commitSHA == repoA.commitSHA)
        #expect(persistedA?.verifiedFindings.count == reportA.verifiedFindings.count)
    }

    @Test("12, 13 & 14. Worker unavailable, clean zero-defect review, and partial scope review")
    func testZeroDefectCleanReviewAndPartialScopeAndUnavailableWorker() async throws {
        let cleanRepo = try createTempGitRepo(name: "clean-swift", files: [
            "Package.swift": "// swift-tools-version: 6.0\n",
            "Sources/One.swift": "func add(_ a: Int, _ b: Int) -> Int { a + b }\n",
            "Sources/Two.swift": "func mul(_ a: Int, _ b: Int) -> Int { a * b }\n"
        ])
        defer { try? FileManager.default.removeItem(at: cleanRepo.url) }

        let ctx = ProjectExecutionContext(
            projectID: "clean-swift",
            repositoryID: cleanRepo.url.path,
            repositoryCanonicalIdentity: cleanRepo.url.path,
            repositoryPath: cleanRepo.url.path,
            branch: "main",
            commitSHA: cleanRepo.commitSHA
        )

        // 12. Worker becomes unavailable
        let downWorker = DistributedWorkerProfile(
            id: "studio",
            machineName: "studio",
            providerKind: "qwen",
            capabilityClass: .remoteExecutionWorker,
            isAvailable: false
        )
        let blocked = await EvidenceBackedCodeReviewEngine.runReview(context: ctx, worker: downWorker)
        #expect(blocked.state == .blocked)

        // 13. Valid review finds zero defects (Package.swift + Sources/One.swift + Sources/Two.swift = 3 files)
        let cleanReview = await EvidenceBackedCodeReviewEngine.runReview(context: ctx)
        #expect(cleanReview.state == .completed)
        #expect(cleanReview.verifiedFindings.isEmpty)
        #expect(cleanReview.dashboardSection.filesInspected == 3)

        // 14. Partial scope review inspects 1 of 3 files
        let partialReview = await EvidenceBackedCodeReviewEngine.runReview(context: ctx, maxFilesToInspect: 1)
        #expect(partialReview.state == .partiallyCompleted)
        #expect(partialReview.dashboardSection.filesInspected == 1)
        #expect(partialReview.dashboardSection.filesRemaining == 2)
    }

    @Test("10. ModelAndWorkerIntegrityLearningLedger penalizes hallucinated repos and invalid findings")
    func testModelIntegrityLearningLedger() async {
        let ledger = ModelAndWorkerIntegrityLearningLedger()
        await ledger.recordOutcome(
            modelID: "hallucinator-model",
            workerID: "w1",
            successfulTools: 0,
            verifiedFindings: 0,
            rejectedFindings: 3,
            hallucinatedRepo: true,
            contextFailed: true,
            infraFailed: false,
            completed: false,
            retries: 2,
            latencySeconds: 5.0,
            tokens: 1200,
            reviewerAccepted: false
        )
        await ledger.recordOutcome(
            modelID: "qwen/qwen3-coder-next",
            workerID: "dgx",
            successfulTools: 5,
            verifiedFindings: 4,
            rejectedFindings: 0,
            hallucinatedRepo: false,
            contextFailed: false,
            infraFailed: false,
            completed: true,
            retries: 0,
            latencySeconds: 2.1,
            tokens: 900,
            reviewerAccepted: true
        )
        let best = await ledger.bestModel(among: [
            (modelID: "hallucinator-model", workerID: "w1"),
            (modelID: "qwen/qwen3-coder-next", workerID: "dgx")
        ])
        #expect(best?.modelID == "qwen/qwen3-coder-next")
    }
}
