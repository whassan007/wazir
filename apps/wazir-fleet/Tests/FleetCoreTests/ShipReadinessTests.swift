import Foundation
import Testing
@testable import FleetCore

@Suite("Ship Readiness")
struct ShipReadinessTests {
    private static let verifiedSHA = "0123456789abcdef0123456789abcdef01234567"
    private static let otherSHA = "fedcba9876543210fedcba9876543210fedcba98"

    @Test func allChecksPassYieldsReadyVerdict() {
        let evaluator = ShipReadinessEvaluator()
        let report = evaluator.evaluate(passingInputs())

        #expect(report.verdict == .ready)
        #expect(report.headline == "All required checks passed for the checked version.")
        #expect(report.checks.allSatisfy { $0.status == .pass })
        #expect(check(id: "changes", in: report)?.isMandatory == false)
        #expect(check(id: "changes", in: report)?.fixActionTitle == nil)
    }

    @Test func failedMandatoryCheckYieldsBlockedEvenWhenOtherChecksAreNotRunOrWarn() {
        let evaluator = ShipReadinessEvaluator()
        var inputs = passingInputs()
        inputs.uncommittedFileCount = 3 // warn (non-mandatory)
        inputs.testsPassing = false // mandatory fail
        inputs.launchHealthStatus = .notRun // mandatory notRun

        let report = evaluator.evaluate(inputs)

        #expect(report.verdict == .blocked)
        #expect(report.headline == "Resolve 1 blocking check(s) before delivering.")
        #expect(check(id: "tests", in: report)?.status == .fail)
    }

    @Test func passingGatesAndHighScoreCannotOverrideFailedMandatoryGate() {
        let evaluator = ShipReadinessEvaluator()
        var inputs = passingInputs()
        inputs.qualityGateResults = [
            ShipReadinessReport.Check(
                id: "gate-score",
                title: "Overall quality score 99/100",
                detail: "Aggregate quality score is 99%.",
                status: .pass,
                isMandatory: true
            ),
            ShipReadinessReport.Check(
                id: "gate-lint",
                title: "Static analysis",
                detail: "0 warnings.",
                status: .pass,
                isMandatory: true
            ),
        ]
        inputs.failedMandatoryGates = ["Security boundary verification failed"]

        let report = evaluator.evaluate(inputs)

        #expect(report.verdict == .blocked)
        #expect(report.headline == "Resolve 1 blocking check(s) before delivering.")
        let failureCheck = check(id: "mandatory-failures", in: report)
        #expect(failureCheck?.status == .fail)
        #expect(failureCheck?.isMandatory == true)
        #expect(failureCheck?.evidence == "Security boundary verification failed")
    }

    @Test func failedMandatoryGateInQualityGateResultsBlocksDelivery() {
        let evaluator = ShipReadinessEvaluator()
        var inputs = passingInputs()
        inputs.qualityGateResults = [
            ShipReadinessReport.Check(
                id: "gate-mandatory-pass",
                title: "Build check",
                detail: "Build succeeded.",
                status: .pass,
                isMandatory: true
            ),
            ShipReadinessReport.Check(
                id: "gate-mandatory-fail",
                title: "Regression gate",
                detail: "Critical path failed.",
                status: .fail,
                isMandatory: true
            ),
        ]

        let report = evaluator.evaluate(inputs)

        #expect(report.verdict == .blocked)
        #expect(report.headline == "Resolve 1 blocking check(s) before delivering.")
    }

    @Test func openBlockingFindingsBlockDelivery() {
        let evaluator = ShipReadinessEvaluator()
        var inputs = passingInputs()
        inputs.openBlockingFindingsCount = 2

        let report = evaluator.evaluate(inputs)

        #expect(report.verdict == .blocked)
        #expect(check(id: "findings", in: report)?.status == .fail)
        #expect(check(id: "findings", in: report)?.detail == "2 blocking finding(s) need attention.")
    }

    @Test func mandatoryNotRunWithoutFailuresYieldsUnknown() {
        let evaluator = ShipReadinessEvaluator()
        let report = evaluator.evaluate(ShipReadinessEvaluator.Inputs())

        #expect(report.verdict == .unknown)
        let missingMandatory = report.checks.filter { $0.isMandatory && $0.status == .notRun }
        #expect(missingMandatory.count == 6)
        #expect(report.headline == "6 required check(s) still need verified evidence.")
    }

    @Test func advisoryOnlyQualityGatesCannotSatisfyMandatoryQualityCoverage() {
        let evaluator = ShipReadinessEvaluator()
        var inputs = passingInputs()
        inputs.qualityGateResults = [
            ShipReadinessReport.Check(
                id: "advisory-style",
                title: "Formatting check",
                detail: "Advisory style pass.",
                status: .pass,
                isMandatory: false
            ),
        ]

        let report = evaluator.evaluate(inputs)

        #expect(report.verdict == .unknown)
        #expect(check(id: "quality", in: report)?.status == .notRun)
        #expect(check(id: "quality", in: report)?.isMandatory == true)
    }

    @Test func uncommittedChangesWarningYieldsReadyWithRisksWhenMandatoryChecksPass() {
        let evaluator = ShipReadinessEvaluator()
        var inputs = passingInputs()
        inputs.uncommittedFileCount = 4

        let report = evaluator.evaluate(inputs)

        #expect(report.verdict == .readyWithRisks)
        #expect(report.headline == "Required checks passed. Review the remaining risks before delivering.")
        let changes = check(id: "changes", in: report)
        #expect(changes?.status == .warn)
        #expect(changes?.isMandatory == false)
        #expect(changes?.fixActionTitle == "Review changes")
    }

    @Test func launchWarningYieldsReadyWithRisksWhenNoMandatoryChecksFailOrAreMissing() {
        let evaluator = ShipReadinessEvaluator()
        var inputs = passingInputs()
        inputs.launchHealthStatus = .warn
        inputs.launchEvidence = "Startup took 4.2s"

        let report = evaluator.evaluate(inputs)

        #expect(report.verdict == .readyWithRisks)
        let launch = check(id: "launch", in: report)
        #expect(launch?.status == .warn)
        #expect(launch?.evidence == "Startup took 4.2s")
    }

    @Test func revisionCheckRequiresMatchingValidHexCommits() {
        let evaluator = ShipReadinessEvaluator()

        // Case-insensitive match with surrounding whitespace succeeds.
        var matchingInputs = passingInputs()
        matchingInputs.lastVerifiedCommit = "  \(Self.verifiedSHA.uppercased())\n"
        matchingInputs.headCommit = Self.verifiedSHA.lowercased()
        let matchingReport = evaluator.evaluate(matchingInputs)
        #expect(matchingReport.verdict == .ready)
        #expect(check(id: "revision", in: matchingReport)?.status == .pass)

        // Mismatched commits stay notRun -> unknown verdict.
        var mismatchedInputs = passingInputs()
        mismatchedInputs.lastVerifiedCommit = Self.verifiedSHA
        mismatchedInputs.headCommit = Self.otherSHA
        let mismatchedReport = evaluator.evaluate(mismatchedInputs)
        #expect(mismatchedReport.verdict == .unknown)
        #expect(check(id: "revision", in: mismatchedReport)?.status == .notRun)

        // Short or non-hex commit strings are rejected as unavailable.
        var invalidCommitInputs = passingInputs()
        invalidCommitInputs.lastVerifiedCommit = "abc1234"
        invalidCommitInputs.headCommit = "abc1234"
        let invalidCommitReport = evaluator.evaluate(invalidCommitInputs)
        #expect(invalidCommitReport.verdict == .unknown)
        #expect(check(id: "revision", in: invalidCommitReport)?.status == .notRun)
    }

    @Test func negativeCountsAreTreatedAsUnverifiedRatherThanPassing() {
        let evaluator = ShipReadinessEvaluator()
        var inputs = passingInputs()
        inputs.uncommittedFileCount = -1
        inputs.openBlockingFindingsCount = -2

        let report = evaluator.evaluate(inputs)

        #expect(report.verdict == .unknown)
        #expect(check(id: "changes", in: report)?.status == .notRun)
        #expect(check(id: "findings", in: report)?.status == .notRun)
    }

    private func passingInputs() -> ShipReadinessEvaluator.Inputs {
        ShipReadinessEvaluator.Inputs(
            uncommittedFileCount: 0,
            qualityGateResults: [
                ShipReadinessReport.Check(
                    id: "gate-core",
                    title: "Core verification gate",
                    detail: "All required quality checks passed.",
                    status: .pass,
                    isMandatory: true
                ),
            ],
            failedMandatoryGates: [],
            testsPassing: true,
            openBlockingFindingsCount: 0,
            launchHealthStatus: .pass,
            launchEvidence: "Exit 0",
            lastVerifiedCommit: Self.verifiedSHA,
            headCommit: Self.verifiedSHA
        )
    }

    private func check(id: String, in report: ShipReadinessReport) -> ShipReadinessReport.Check? {
        report.checks.first { $0.id == id }
    }
}
