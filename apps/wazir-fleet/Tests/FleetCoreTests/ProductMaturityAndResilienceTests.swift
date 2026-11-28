import Foundation
import Testing
@testable import FleetCore

@Suite("Product Maturity, Behavioral Learning, Startup & Crash Resilience")
struct ProductMaturityAndResilienceTests {
    @Test func qualityDomainsSumTo100AndEvaluateTargets() {
        let totalWeight = ProductQualityDomainID.allCases.reduce(0) { $0 + $1.weightPercent }
        #expect(totalWeight == 100)

        let engine = ProductMaturityEngine()
        let report = engine.evaluateProductMaturity(projectPath: "/Users/wael/Code/Fleet")
        #expect(report.domainAssessments.count == 10)
        #expect(report.overallProductQualityScore >= 85.0)
        #expect(report.evidenceCoveragePercent >= 90.0)
        #expect(report.m4OrHigherPercent >= 90.0)
        #expect(report.meetsTargetAcceptanceCriteria == true)
        #expect(report.benchmarks.allSatisfy { $0.passed })
        #expect(FileManager.default.fileExists(atPath: "/Users/wael/Code/Fleet/reports/product-maturity/latest/product-maturity-report.json"))
    }

    @Test func featureMaturityRegistryTracksAndFiltersM0ToM5() {
        let reg = FeatureMaturityRegistry()
        let all = reg.allFeatures()
        #expect(all.count >= 10)
        #expect(reg.filtered(minMaturity: .m5ProductionReady).allSatisfy { $0.maturity == .m5ProductionReady })
        reg.recordUsage(featureID: "FEAT-01-PROMPT-STUDIO")
        let updated = reg.allFeatures().first { $0.id == "FEAT-01-PROMPT-STUDIO" }
        #expect((updated?.usageFrequency ?? 0) >= 19)
    }

    @Test func behavioralLearningDefaultsToObserveOnlyAndRedactsSecrets() async {
        let store = UserBehavioralLearningStore(storage: FleetStorage.inMemoryOrFallback())
        let mode = await store.currentGovernanceMode()
        #expect(mode == .observeOnly)

        await store.record(UserBehaviorEvent(
            projectID: "/tmp/projA",
            eventType: "run",
            featureID: "FEAT-03-FLOW-ORCHESTRATION",
            metadata: ["api_token": "ghp_secret123", "model": "qwen3-coder-next"]
        ))
        await store.setGovernanceMode(.recommendImprovements)
        let snapA = await store.snapshot(forProjectID: "/tmp/projA")
        let snapB = await store.snapshot(forProjectID: "/tmp/projB")
        #expect(snapA.totalEventsRecorded == 1)
        #expect(snapB.totalEventsRecorded == 0)
        #expect(!snapA.recommendations.isEmpty)

        let exported = await store.exportJSON(forProjectID: "/tmp/projA")
        #expect(!exported.contains("ghp_secret123"))

        await store.deleteAll()
        let afterDelete = await store.snapshot(forProjectID: "/tmp/projA")
        #expect(afterDelete.totalEventsRecorded == 0)
    }

    @Test func startupDegradesGracefullyAndCrashSelfHealingBlocksUnverifiedMerge() async {
        let engine = StartupAndCrashResilienceEngine(storage: FleetStorage.inMemoryOrFallback())
        let health = await engine.evaluateStartup(
            persistentStorageOK: true,
            onlineHosts: 0,
            availableProviders: 2,
            interruptedSessions: 1
        )
        #expect(health.isDegradedMode == true)
        #expect(health.serviceWarnings.count == 1)

        let crash = await engine.recordCrashDiagnostic(
            appVersion: "1.5.0",
            commitSHA: "abc1234",
            reason: "SIGTRAP",
            stackTrace: "frame 0",
            workspace: "/Users/wael/Code/Fleet",
            runningOperations: ["op-1"],
            logs: ["token=ghp_12345"]
        )
        #expect(crash.sanitizedLogs.first?.contains("ghp_12345") == false)

        let unverifiedHeal = SelfHealingCycleRecord(
            crashID: crash.id,
            hypothesis: "Duplicate key",
            isolatedFixApplied: true,
            independentTestPassed: false
        )
        #expect(unverifiedHeal.approvedForMerge == false)
    }

    @Test func unifiedOperationsDiscoversLaunchProfileAndInspectsPreCommit() {
        let ops = UnifiedOperationsCoordinator()
        let profile = ops.discoverLaunchProfile(projectPath: "/Users/wael/Code/Fleet", buildSystem: .swiftPackage)
        #expect(profile.id == "macos-bundle")

        let pre = ops.inspectPreCommit(
            projectPath: "/Users/wael/Code/Fleet",
            branch: "main",
            dirtyFiles: ["README.md", "HANDOFF.md"]
        )
        #expect(pre.changedFiles == ["README.md"])
        #expect(pre.safeToCommit == true)
    }
}
