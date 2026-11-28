import Foundation

/// A delivery decision based on individual checks, never an aggregate quality score.
public struct ShipReadinessReport: Sendable, Equatable {
    public enum Verdict: String, Sendable, Equatable {
        case ready, readyWithRisks, blocked, unknown
    }

    public struct Check: Sendable, Equatable, Identifiable {
        public enum Status: String, Sendable, Equatable {
            case pass, warn, fail, notRun
        }

        public var id: String
        public var title: String
        public var detail: String
        public var status: Status
        public var evidence: String?
        public var fixActionTitle: String?
        public var isMandatory: Bool

        public init(id: String, title: String, detail: String, status: Status,
                    evidence: String? = nil, fixActionTitle: String? = nil,
                    isMandatory: Bool = true) {
            self.id = id
            self.title = title
            self.detail = detail
            self.status = status
            self.evidence = evidence
            self.fixActionTitle = fixActionTitle
            self.isMandatory = isMandatory
        }
    }

    public var verdict: Verdict
    public var headline: String
    public var checks: [Check]

    public init(verdict: Verdict, headline: String, checks: [Check]) {
        self.verdict = verdict
        self.headline = headline
        self.checks = checks
    }
}

/// Pure value inputs make missing evidence explicit and evaluation reproducible.
public struct ShipReadinessEvaluator: Sendable {
    public struct Inputs: Sendable, Equatable {
        public var uncommittedFileCount: Int?
        public var qualityGateResults: [ShipReadinessReport.Check]
        public var failedMandatoryGates: [String]
        public var testsPassing: Bool?
        public var openBlockingFindingsCount: Int?
        public var launchHealthStatus: ShipReadinessReport.Check.Status
        public var launchEvidence: String?
        public var lastVerifiedCommit: String?
        public var headCommit: String?

        public init(uncommittedFileCount: Int? = nil,
                    qualityGateResults: [ShipReadinessReport.Check] = [],
                    failedMandatoryGates: [String] = [], testsPassing: Bool? = nil,
                    openBlockingFindingsCount: Int? = nil,
                    launchHealthStatus: ShipReadinessReport.Check.Status = .notRun,
                    launchEvidence: String? = nil,
                    lastVerifiedCommit: String? = nil, headCommit: String? = nil) {
            self.uncommittedFileCount = uncommittedFileCount
            self.qualityGateResults = qualityGateResults
            self.failedMandatoryGates = failedMandatoryGates
            self.testsPassing = testsPassing
            self.openBlockingFindingsCount = openBlockingFindingsCount
            self.launchHealthStatus = launchHealthStatus
            self.launchEvidence = launchEvidence
            self.lastVerifiedCommit = lastVerifiedCommit
            self.headCommit = headCommit
        }
    }

    public init() {}

    public func evaluate(_ inputs: Inputs) -> ShipReadinessReport {
        typealias Check = ShipReadinessReport.Check
        var checks: [Check] = []
        if let count = inputs.uncommittedFileCount, count >= 0 {
            checks.append(Check(id: "changes", title: "Project changes",
                                detail: count == 0 ? "All changes are committed." : "\(count) changed file(s) need review before committing.",
                                status: count == 0 ? .pass : .warn,
                                fixActionTitle: count > 0 ? "Review changes" : nil,
                                isMandatory: false))
        } else {
            checks.append(Check(id: "changes", title: "Project changes",
                                detail: "The working copy has not been checked.", status: .notRun))
        }

        // An empty or advisory-only gate list cannot establish mandatory quality coverage.
        if !inputs.qualityGateResults.contains(where: \.isMandatory) {
            checks.append(Check(id: "quality", title: "Required quality checks",
                                detail: "Required quality checks have not been verified.", status: .notRun))
        }
        checks.append(contentsOf: inputs.qualityGateResults)
        if !inputs.failedMandatoryGates.isEmpty {
            checks.append(Check(id: "mandatory-failures", title: "Required checks",
                                detail: "\(inputs.failedMandatoryGates.count) required check(s) failed.", status: .fail,
                                evidence: inputs.failedMandatoryGates.joined(separator: "\n")))
        }
        checks.append(Check(id: "tests", title: "Automated tests",
                            detail: inputs.testsPassing.map { $0 ? "The recorded test run passed." : "The recorded test run failed." }
                                ?? "No verified test execution result is available. Finding test files does not confirm they pass.",
                            status: inputs.testsPassing.map { $0 ? .pass : .fail } ?? .notRun))

        let blockerCount = inputs.openBlockingFindingsCount.flatMap { $0 >= 0 ? $0 : nil }
        checks.append(Check(id: "findings", title: "Blocking findings",
                            detail: blockerCount.map { $0 == 0 ? "No open blocking findings were reported." : "\($0) blocking finding(s) need attention." }
                                ?? "Blocking findings have not been assessed.",
                            status: blockerCount.map { $0 == 0 ? .pass : .fail } ?? .notRun))
        let launchDetail: String = switch inputs.launchHealthStatus {
        case .pass: "The recorded launch completed successfully."
        case .warn: "The recorded launch has risks to review."
        case .fail: "The recorded launch failed."
        case .notRun: "No launch result is available for this project."
        }
        checks.append(Check(id: "launch", title: "Project launch", detail: launchDetail,
                            status: inputs.launchHealthStatus, evidence: inputs.launchEvidence))

        let verified = validCommit(inputs.lastVerifiedCommit)
        let head = validCommit(inputs.headCommit)
        let matches = verified != nil && head != nil && verified == head
        checks.append(Check(id: "revision", title: "Checked version",
                            detail: matches ? "The quality check refers to the current commit. Uncommitted edits still need review."
                                : "The current commit has not been verified. Run a fresh check.",
                            status: matches ? .pass : .notRun,
                            evidence: "Last checked commit: \(verified ?? "unavailable")\nCurrent commit: \(head ?? "unavailable")"))

        let failures = checks.filter { $0.isMandatory && $0.status == .fail }.count
        let missing = checks.filter { $0.isMandatory && $0.status == .notRun }.count
        let verdict: ShipReadinessReport.Verdict
        let headline: String
        if failures > 0 {
            verdict = .blocked
            headline = "Resolve \(failures) blocking check(s) before delivering."
        } else if missing > 0 {
            verdict = .unknown
            headline = "\(missing) required check(s) still need verified evidence."
        } else if checks.contains(where: { $0.status != .pass }) {
            verdict = .readyWithRisks
            headline = "Required checks passed. Review the remaining risks before delivering."
        } else {
            verdict = .ready
            headline = "All required checks passed for the checked version."
        }
        return ShipReadinessReport(verdict: verdict, headline: headline, checks: checks)
    }

    private func validCommit(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              (40...64).contains(value.count),
              value.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "0123456789abcdefABCDEF").contains($0) }) else {
            return nil
        }
        return value.lowercased()
    }
}
