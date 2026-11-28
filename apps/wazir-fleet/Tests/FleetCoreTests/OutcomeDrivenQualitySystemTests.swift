import Foundation
import Testing
@testable import FleetCore

@Suite("Outcome-Driven Quality Engineering System Tests")
struct OutcomeDrivenQualitySystemTests {

    private func makeTempRepo(name: String, files: [String: String]) throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("fleet-odq-\(UUID().uuidString.prefix(8))", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        for (rel, content) in files {
            let url = base.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: url)
        }
        return base
    }

    @Test("15 quality dimensions sum to 100%, 7 modes & 8 scopes are independent, and profiles are versioned")
    func testDimensionsModesScopesAndProfiles() {
        #expect(QualityDimensionID.allCases.count == 15)
        let total = QualityDimensionID.allCases.reduce(0) { $0 + $1.defaultWeightPercent }
        #expect(total == 100)
        #expect(QualityExecutionMode.allCases.count == 7)
        #expect(QualityExecutionScopeKind.allCases.count == 8)

        let profiles = VersionedProjectQualityProfile.builtInProfiles()
        #expect(profiles.count == 5)
        #expect(profiles.allSatisfy { $0.totalWeightPercent == 100 })
    }

    @Test("P0 Project Isolation: Fleet, Lorecraft, and disposable repo never leak features, findings, or scores")
    func testStrictProjectIsolationAcrossFleetLorecraftAndDisposable() async throws {
        let storage = FleetStorage.inMemoryOrFallback()
        let engine = OutcomeDrivenQualityEngine(storage: storage)
        let featureRegistry = FeatureMaturityRegistry()

        let disposable = try makeTempRepo(name: "ThirdRepo", files: [
            "Sources/Engine.swift": "func run() { let _ = try! JSONDecoder().decode(Int.self, from: Data()) }\n",
            "Tests/EngineTests.swift": "func testEngine() {}\n"
        ])
        let emptyRepo = try makeTempRepo(name: "EmptyRepo", files: [:])

        let fleetSnap = await engine.evaluateProject(projectPath: "/Users/wael/Code/Fleet", featureRegistry: featureRegistry)
        let thirdSnap = await engine.evaluateProject(projectPath: disposable.path, featureRegistry: featureRegistry)
        let emptySnap = await engine.evaluateProject(projectPath: emptyRepo.path, featureRegistry: featureRegistry)

        #expect(fleetSnap.provenance.projectID != thirdSnap.provenance.projectID)
        #expect(fleetSnap.recommendedProfileCategory == .aiAndAgenticSystems)
        #expect(fleetSnap.features.contains { $0.id == "FEAT-01-PROMPT-STUDIO" })

        // Third repo must never inherit Fleet's FEAT-01..10 entries
        #expect(!thirdSnap.features.contains { $0.id == "FEAT-01-PROMPT-STUDIO" })
        #expect(thirdSnap.features.contains { $0.implementationLocation.contains("Sources/Engine.swift") || $0.component == "Sources" })
        #expect(thirdSnap.findings.contains { $0.filePath.contains("Engine.swift") })
        #expect(!fleetSnap.findings.contains { $0.filePath.contains("ThirdRepo") })

        // Empty repo must report Not Assessed / Unverified
        #expect(emptySnap.overallQualityCard.currentVerifiedScore == nil)
        #expect(emptySnap.overallQualityCard.verificationStatusLabel == "Not Assessed")
        #expect(emptySnap.releaseReadinessCard.status == .unverified)
        #expect(emptySnap.features.isEmpty)

        // Verify Lorecraft if present on disk
        if FileManager.default.fileExists(atPath: "/Users/wael/Code/lorecraft") {
            let loreSnap = await engine.evaluateProject(projectPath: "/Users/wael/Code/lorecraft", featureRegistry: featureRegistry)
            #expect(loreSnap.provenance.projectID != fleetSnap.provenance.projectID)
            #expect(loreSnap.recommendedProfileCategory == .gamingAndEducationalSoftware)
            #expect(!loreSnap.features.contains { $0.id == "FEAT-01-PROMPT-STUDIO" })
            #expect(loreSnap.features.contains { $0.component == "apps" || $0.component == "packages" })
        }
    }

    @Test("Unverified execution without verified improvement never increases quality score; independent verification required")
    func testOutcomeInvariantAndIndependentVerification() async throws {
        let repo = try makeTempRepo(name: "OutcomeInvariantRepo", files: [
            "Sources/Auth.swift": "let api_key = \"sk-live-1234567890abcdef\"\n",
            "Tests/AuthTests.swift": "func testAuth() {}\n"
        ])
        let storage = FleetStorage.inMemoryOrFallback()
        let engine = OutcomeDrivenQualityEngine(storage: storage)

        let baseline = await engine.evaluateProject(projectPath: repo.path)
        let baseScore = try #require(baseline.overallQualityCard.currentVerifiedScore)

        // Completed execution without verified improvement must NOT increase score
        let afterUnverified = await engine.recordUnverifiedExecutionAttempt(
            projectPath: repo.path,
            promptSummary: "Try refactoring Auth.swift",
            modelUsed: "qwen/qwen3-coder-next",
            machineUsed: "dgx",
            changesProduced: ["Sources/Auth.swift"],
            verifiedImprovement: false,
            executionSeconds: 12.0,
            costUSD: 0.05
        )
        #expect((afterUnverified.overallQualityCard.currentVerifiedScore ?? 0) <= baseScore)
        #expect(afterUnverified.iterations.contains { $0.lifecycleStage == .improvementRejected })

        // Critical finding blocks release even if other dimensions score high
        #expect(baseline.releaseReadinessCard.status == .blocked)
        #expect(baseline.criticalBlockersCard.unresolvedP0Count >= 1)

        // Self-verification rejected when author == verifier
        let finding = try #require(baseline.findings.first)
        var selfVerifiedRejected = false
        do {
            _ = try await engine.transitionFinding(
                projectPath: repo.path,
                findingID: finding.canonicalFindingID,
                to: .verifiedResolved,
                verification: IndependentFindingVerification(
                    verifierAgentOrModel: "qwen",
                    authorAgentOrModel: "qwen",
                    commandOrTestExecuted: "scan",
                    evidenceSummary: "self claim",
                    passed: true,
                    verifiedAt: Date()
                )
            )
        } catch {
            selfVerifiedRejected = true
        }
        #expect(selfVerifiedRejected)

        // Independent verifier succeeds
        let resolved = try await engine.transitionFinding(
            projectPath: repo.path,
            findingID: finding.canonicalFindingID,
            to: .verifiedResolved,
            verification: IndependentFindingVerification(
                verifierAgentOrModel: "claude-opus-5-5-high",
                authorAgentOrModel: "qwen",
                commandOrTestExecuted: "gitleaks + Keychain test",
                evidenceSummary: "Moved secret to Keychain",
                passed: true,
                verifiedAt: Date()
            )
        )
        #expect(resolved.status == .verifiedResolved)
    }

    @Test("NextBestAction ranks P0 release blockers first, preflight handles offline machines, and history persists across restart")
    func testNextBestActionPreflightAndRestartPersistence() async throws {
        let repo = try makeTempRepo(name: "PersistRepo", files: [
            "Sources/Svc.swift": "let api_key = \"sk-live-9876543210fedcba\"\n",
            "Tests/SvcTests.swift": "func testSvc() {}\n"
        ])
        let storage = FleetStorage.inMemoryOrFallback()
        let engine1 = OutcomeDrivenQualityEngine(storage: storage)

        let snap1 = await engine1.evaluateProject(projectPath: repo.path)
        let topAction = try #require(snap1.nextBestActions.first)
        #expect(topAction.priority == .p0)
        #expect(topAction.blocksRelease == true)
        #expect(topAction.isEstimatedUntilVerified == true)

        // Unavailable machine triggers fallback without blocking indefinitely
        let idn = try CanonicalProjectResolver.resolve(path: repo.path)
        let dispatch = await engine1.validateDistributedDispatchPreflight(
            identity: idn,
            preferredMachine: "offline-dgx",
            onlineMachines: ["macbook"],
            preferredModel: "qwen/qwen3-coder-next",
            privacyPolicy: .localExecutionOnly,
            isLocalExecution: true
        )
        #expect(dispatch.canDispatch == true)
        #expect(dispatch.fallbackApplied == true)
        #expect(dispatch.selectedMachine == "macbook")

        // Restart persistence
        let engine2 = OutcomeDrivenQualityEngine(storage: storage)
        let reloaded = await engine2.latestSnapshot(forProjectPath: repo.path)
        #expect(reloaded?.provenance.projectID == snap1.provenance.projectID)
        #expect(reloaded?.trendHistory.count == snap1.trendHistory.count)
    }

    @Test("ScoreIntegrityGuard detects scope narrowing and excluded failed criteria")
    func testScoreIntegrityGuard() {
        let prev = [
            ScoredQualityCriterion(
                id: "C-1", dimensionID: "security", title: "Secret check",
                measurementMethod: "scan", applicableScope: "repo", weight: 1.0,
                observedResult: "1 fail", expectedResult: "0 fail", evidenceReference: "scan",
                verificationStatus: .verifiedFailure, confidence: 0.9
            )
        ]
        let curr = [
            ScoredQualityCriterion(
                id: "C-1", dimensionID: "security", title: "Secret check",
                measurementMethod: "scan", applicableScope: "repo", weight: 1.0,
                observedResult: "excluded", expectedResult: "0 fail", evidenceReference: "manual",
                verificationStatus: .notApplicable, confidence: 0.9
            )
        ]
        let check = ScoreIntegrityGuard.validateNoArtificialInflation(
            previousCriteria: prev,
            currentCriteria: curr,
            previousScope: .entireRepository,
            currentScope: .selectedDirectories,
            previousBaselineScore: 70,
            currentBaselineScore: 75,
            weightsModifiedWithGovernance: false
        )
        #expect(!check.valid)
        #expect(check.violations.count >= 3)
    }
}
