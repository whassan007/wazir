import Foundation
import Testing
@testable import FleetCore

@Suite("Comprehensive Quality, Reliability & Operational Maturity Audit")
struct ComprehensiveQualityAuditTests {

    @Test("11 pillar weights sum to 100 and unverified controls receive zero credit")
    func testPillarWeightsSumTo100AndUnverifiedControlsGetZeroCredit() {
        let totalWeight = AuditPillarID.allCases.reduce(0.0) { $0 + $1.weight }
        #expect(totalWeight == 100.0)

        let unverified = AuditControlEvaluation(
            id: "U1",
            title: "Endurance 24h",
            maturity: .verifiedFailureRecoverySustained,
            isIndependentlyVerified: false,
            isUnverified: true,
            evidenceRef: "none",
            notes: "Not run"
        )
        #expect(unverified.normalizedVerifiedCredit == 0.0)

        let verified = AuditControlEvaluation(
            id: "V1",
            title: "DAG validation",
            maturity: .verifiedFailureRecoverySustained,
            isIndependentlyVerified: true,
            isUnverified: false,
            evidenceRef: "PatternAndGraphEngine.swift",
            notes: "Verified"
        )
        #expect(verified.normalizedVerifiedCredit == 1.0)
    }

    @Test("Comprehensive audit generates all 12 artifacts, HTML dashboard, and evidence/")
    func testComprehensiveAuditGeneratesAll12ArtifactsAndHTMLDashboard() async throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("fleet-qaudit-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let engine = ComprehensiveQualityAuditEngine()
        let report = await engine.runComprehensiveAudit(
            projectPath: FileManager.default.currentDirectoryPath,
            outputBaseDirectory: tempBase
        )

        #expect(report.pillars.count == 11)
        #expect(report.denominator == 100.0)
        #expect(report.verifiedQualityScore > 0 && report.verifiedQualityScore <= 100.0)
        #expect(report.operationalScenarios.count == 12)
        #expect(report.faultInjectionChecks.count == 16)
        #expect(report.patternBenchmarks.count == 7)
        #expect(report.fleetVsWazir.count == 13)
        #expect(report.executiveSummaryAnswers.count == 12)

        // Endurance tiers 15m..24h must remain unverified
        let unverifiedEndurance = report.enduranceTiers.filter { $0.status == "unverified" }
        #expect(unverifiedEndurance.count == 4)

        let fm = FileManager.default
        let expectedFiles = [
            "index.html",
            "audit-summary.md",
            "quality-score.json",
            "findings.json",
            "capability-matrix.json",
            "benchmark-results.json",
            "failure-recovery-results.json",
            "hardware-capacity.json",
            "model-quality-matrix.json",
            "fleet-wazir-comparison.md",
            "remediation-backlog.md",
            "implementation-prompt.md",
            "evidence/baseline.json",
            "evidence/independent-verification.json",
            "evidence/scenarios.json"
        ]
        for file in expectedFiles {
            let path = URL(fileURLWithPath: report.reportDirectoryPath).appendingPathComponent(file).path
            #expect(fm.fileExists(atPath: path), "Missing audit artifact: \(file)")
        }
    }

    @Test("Independent verification enforces distinct teams and recalculates score")
    func testIndependentVerificationEnforcesDistinctTeamsAndChallenges() async {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("fleet-qaudit-indep-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let report = await ComprehensiveQualityAuditEngine().runComprehensiveAudit(
            projectPath: FileManager.default.currentDirectoryPath,
            outputBaseDirectory: tempBase
        )

        for p in report.pillars {
            #expect(p.assignedAuditTeam != p.independentVerifierTeam)
        }
        #expect(report.independentVerification.passedVerification)
        #expect(report.independentVerification.unverifiedControlsZeroCreditConfirmed)
        #expect(!report.independentVerification.challengedClaims.isEmpty)
        #expect(abs(report.independentVerification.independentScoreRecalculation - report.verifiedQualityScore) < 0.001)
    }

    @Test("ControlPlaneRuntime /audit command produces verified score and dashboard path")
    func testControlPlaneAuditSlashCommandProducesVerifiedScoreAndDecision() async {
        let runtime = ControlPlaneRuntime()
        let resp = await runtime.handleSlashCommand("/audit")
        #expect(resp.command == "/audit")
        #expect(resp.status == "ok")
        #expect(resp.data["verifiedScore"] != nil)
        #expect(resp.data["qualityBand"] != nil)
        #expect(resp.data["readinessDecision"] != nil)
        #expect(resp.data["htmlDashboardPath"] != nil)
        #expect(resp.summary.contains("/100"))
    }
}
