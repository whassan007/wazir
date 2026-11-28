import FleetCore
import Foundation

extension FleetStore {
    /// Evaluates whether the active project is ready to deliver to a client using only real store state.
    /// Missing evidence produces `.notRun` checks and is never fabricated.
    var shipReadiness: ShipReadinessReport {
        ShipReadinessEvaluator().evaluate(shipReadinessInputs)
    }

    /// Maps live `FleetStore` state into pure `ShipReadinessEvaluator.Inputs`.
    var shipReadinessInputs: ShipReadinessEvaluator.Inputs {
        let assessed = assessedQualitySnapshot

        let uncommittedCount = resolvedUncommittedFileCount
        let gateChecks = resolvedQualityGateChecks(from: assessed)
        let failedGates = resolvedFailedMandatoryGates(from: assessed, existingChecks: gateChecks)
        let testsResult = resolvedTestsPassing(from: assessed)
        let blockerCount = resolvedOpenBlockingFindingsCount(from: assessed)
        let (launchStatus, launchEvidence) = resolvedLaunchHealth
        let verifiedCommit = resolvedLastVerifiedCommit(from: assessed)
        let currentHeadCommit = projectContext?.headCommit

        return ShipReadinessEvaluator.Inputs(
            uncommittedFileCount: uncommittedCount,
            qualityGateResults: gateChecks,
            failedMandatoryGates: failedGates,
            testsPassing: testsResult,
            openBlockingFindingsCount: blockerCount,
            launchHealthStatus: launchStatus,
            launchEvidence: launchEvidence,
            lastVerifiedCommit: verifiedCommit,
            headCommit: currentHeadCommit
        )
    }

    /// Collects real evidence lines from readiness checks, quality snapshot, pre-commit inspection, and launch status.
    var shipReadinessEvidence: [String] {
        let report = shipReadiness
        var lines: [String] = []
        var seen = Set<String>()

        func appendLine(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
            lines.append(trimmed)
        }

        for check in report.checks {
            if let evidence = check.evidence {
                for line in evidence.components(separatedBy: .newlines) {
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        appendLine("\(check.title): \(trimmed)")
                    }
                }
            }
        }

        if let snapshot = assessedQualitySnapshot {
            if !snapshot.gitBranch.isEmpty || !snapshot.gitCommitSHA.isEmpty {
                appendLine("Checked branch: \(snapshot.gitBranch) (\(snapshot.gitCommitSHA))")
            }
            if let bundle = snapshot.evidenceBundle {
                appendLine("Files inspected: \(bundle.filesInspected) of \(bundle.filesDiscovered) discovered (\(bundle.linesOfCodeInspected) lines)")
                if !bundle.testResultsSummary.isEmpty {
                    appendLine("Test summary: \(bundle.testResultsSummary)")
                }
                for cmd in bundle.commandsExecuted {
                    appendLine("Executed command: \(cmd)")
                }
                for err in bundle.errorsAndWarnings {
                    appendLine("Warning: \(err)")
                }
            } else {
                let execEvidence = snapshot.executiveAnswers.whatEvidenceSupportsScore
                if !execEvidence.isEmpty {
                    appendLine("Audit evidence: \(execEvidence)")
                }
            }
        }

        if let inspection = lastPreCommitInspection {
            appendLine("Pre-commit check: \(inspection.summary)")
            if !inspection.changedFiles.isEmpty {
                appendLine("Changed files (\(inspection.changedFiles.count)): \(inspection.changedFiles.prefix(10).joined(separator: ", "))")
            }
            if !inspection.potentialSecretsDetected.isEmpty {
                appendLine("Potential secrets flagged: \(inspection.potentialSecretsDetected.joined(separator: ", "))")
            }
        } else if projectContext != nil, !changedProjectFiles.isEmpty {
            appendLine("Modified files (\(changedProjectFiles.count)): \(changedProjectFiles.prefix(10).joined(separator: ", "))")
        }

        if let launch = activeLaunchStatus {
            appendLine("Launch (\(launch.profile.id)): \(launch.message)")
        }

        return lines
    }

    // MARK: - Private Input Resolution

    private var assessedQualitySnapshot: UnifiedQualityDashboardSnapshot? {
        guard let snapshot = unifiedQualitySnapshot else { return nil }
        guard snapshot.readinessState != .notAssessed,
              snapshot.scoreQualification != .notAssessed,
              snapshot.scoreQualification != .unverified,
              snapshot.lifecycleState != .failed else {
            return nil
        }
        return snapshot
    }

    private var resolvedUncommittedFileCount: Int? {
        if projectContext != nil {
            return changedProjectFiles.count
        }
        if let inspection = lastPreCommitInspection {
            return inspection.changedFiles.filter { $0 != "HANDOFF.md" }.count
        }
        return nil
    }

    private func resolvedQualityGateChecks(from snapshot: UnifiedQualityDashboardSnapshot?) -> [ShipReadinessReport.Check] {
        guard let snapshot else { return [] }
        let rawGates = snapshot.gitGateEvaluation.gates
        guard !rawGates.isEmpty else { return [] }

        // `ShipReadinessEvaluator` evaluates automated test execution separately under id "tests".
        // Avoid duplicating `gate-tests` when other mandatory quality gates are present.
        let hasOtherMandatoryGates = rawGates.contains { $0.id != "gate-tests" && $0.blocking }
        let gatesToMap = hasOtherMandatoryGates
            ? rawGates.filter { $0.id != "gate-tests" }
            : rawGates

        return gatesToMap.map { gate in
            let status: ShipReadinessReport.Check.Status = if gate.passed {
                .pass
            } else if gate.blocking {
                .fail
            } else {
                .warn
            }

            let matchedFindings = snapshot.findings.filter { gate.blockingFindingIDs.contains($0.id) }
            let evidence: String? = if !matchedFindings.isEmpty {
                matchedFindings
                    .map { "\($0.title) (\($0.affectedFile):\($0.lineRange))" }
                    .joined(separator: "\n")
            } else if !gate.blockingFindingIDs.isEmpty {
                gate.blockingFindingIDs.joined(separator: "\n")
            } else {
                nil
            }

            return ShipReadinessReport.Check(
                id: gate.id,
                title: gate.title,
                detail: gate.detail,
                status: status,
                evidence: evidence,
                fixActionTitle: gate.passed ? nil : "Start fix mission…",
                isMandatory: gate.blocking
            )
        }
    }

    private func resolvedFailedMandatoryGates(
        from snapshot: UnifiedQualityDashboardSnapshot?,
        existingChecks: [ShipReadinessReport.Check]
    ) -> [String] {
        let coveredFailures = Set(
            existingChecks
                .filter { $0.isMandatory && $0.status == .fail }
                .flatMap { ["\($0.title): \($0.detail)", $0.title, $0.detail] }
        )

        var failures: [String] = []
        if let snapshot {
            for reason in snapshot.blockingReasons {
                let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, !coveredFailures.contains(trimmed) {
                    failures.append(trimmed)
                }
            }
        }

        if let inspection = lastPreCommitInspection, !inspection.potentialSecretsDetected.isEmpty {
            let alreadyCoveredBySecretGate = existingChecks.contains {
                $0.id == "gate-secrets" && $0.isMandatory && $0.status == .fail
            }
            if !alreadyCoveredBySecretGate {
                let summary = inspection.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                let fallback = "Potential secret pattern detected in \(inspection.potentialSecretsDetected.joined(separator: ", "))."
                let text = summary.isEmpty ? fallback : summary
                if !failures.contains(text) {
                    failures.append(text)
                }
            }
        }

        return failures
    }

    private func resolvedTestsPassing(from snapshot: UnifiedQualityDashboardSnapshot?) -> Bool? {
        guard let snapshot else { return nil }

        if snapshot.gitGateEvaluation.gates.contains(where: { $0.id == "gate-tests" && !$0.passed }) {
            return false
        }

        guard let evidence = snapshot.evidenceBundle else { return nil }

        let testExitCodes = evidence.exitCodes.filter { key, _ in
            let lower = key.lowercased()
            return lower.contains("test")
                || lower.contains("pytest")
                || lower.contains("xctest")
                || lower.contains("jest")
                || lower.contains("vitest")
        }
        if !testExitCodes.isEmpty {
            return testExitCodes.values.allSatisfy { $0 == 0 }
        }

        let summary = evidence.testResultsSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = summary.lowercased()
        // Discovering test files does not confirm that tests were executed and passed.
        guard !lower.isEmpty, !lower.contains("discovered") else {
            return nil
        }

        let strippedZeroFailures = lower
            .replacingOccurrences(of: "0 failed", with: "")
            .replacingOccurrences(of: "0 failures", with: "")
            .replacingOccurrences(of: "0 errors", with: "")
        if strippedZeroFailures.contains("fail") || strippedZeroFailures.contains("error") {
            return false
        }
        if lower.contains("pass") || lower.contains("succeeded") {
            return true
        }
        return nil
    }

    private func resolvedOpenBlockingFindingsCount(from snapshot: UnifiedQualityDashboardSnapshot?) -> Int? {
        guard let snapshot else { return nil }
        let openFromFindings = snapshot.findings.filter { finding in
            (finding.status == .open || finding.status == .reopened || finding.status == .recurring)
                && (finding.severity == .critical || finding.blocksRelease)
        }.count
        return max(0, max(snapshot.criticalBlockersCount, openFromFindings))
    }

    private var resolvedLaunchHealth: (status: ShipReadinessReport.Check.Status, evidence: String?) {
        guard let launch = activeLaunchStatus else {
            return (.notRun, nil)
        }
        let status: ShipReadinessReport.Check.Status
        if launch.isRunning {
            let lower = launch.message.lowercased()
            status = (lower.contains("warn") || lower.contains("risk")) ? .warn : .pass
        } else {
            status = .fail
        }
        let message = launch.message.trimmingCharacters(in: .whitespacesAndNewlines)
        let evidence = message.isEmpty ? launch.profile.healthCheckSummary : message
        return (status, evidence.isEmpty ? nil : evidence)
    }

    private func resolvedLastVerifiedCommit(from snapshot: UnifiedQualityDashboardSnapshot?) -> String? {
        guard let snapshot else { return nil }
        let candidates: [String?] = [
            snapshot.codeReviewReport?.preflight.resolvedCommitSHA,
            snapshot.codeReviewReport?.dashboardSection.reviewedCommitSHA,
            snapshot.evidenceBundle?.commitSHA,
            snapshot.gitGateEvaluation.commitSHA,
            snapshot.gitCommitSHA
        ]
        if let fullHex = candidates.compactMap({ $0 }).first(where: Self.isFullHexCommitSHA) {
            return fullHex
        }
        return candidates
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    private static func isFullHexCommitSHA(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (40...64).contains(trimmed.count) else { return false }
        let hexSet = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
        return trimmed.unicodeScalars.allSatisfy { hexSet.contains($0) }
    }
}
