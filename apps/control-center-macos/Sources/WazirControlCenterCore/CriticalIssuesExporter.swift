import Foundation

public enum CriticalIssuesExportFormat: String, CaseIterable, Sendable, Identifiable {
    case text
    case csv
    case json

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .text: return "Text"
        case .csv: return "CSV"
        case .json: return "JSON"
        }
    }
}

public enum CriticalIssuesExporter {
    public static func filterCritical(_ incidents: [RemediationIncidentDTO]) -> [RemediationIncidentDTO] {
        incidents.filter { $0.severity.lowercased() == "critical" }
    }

    public static func filterCritical(_ incidents: [BriefingIncidentDTO]) -> [BriefingIncidentDTO] {
        let explicit = incidents.filter { $0.severity.lowercased() == "critical" }
        return explicit.isEmpty ? incidents : explicit
    }

    public static func escapeCSVField(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        return value
    }

    public static func format(
        incidents: [RemediationIncidentDTO],
        format: CriticalIssuesExportFormat,
        exportedAt: String = ISO8601DateFormatter().string(from: Date())
    ) -> String {
        let critical = filterCritical(incidents)
        switch format {
        case .text:
            if critical.isEmpty {
                return "No critical issues found."
            }
            var lines: [String] = [
                "Wazir Critical Issues (\(critical.count))",
                "Exported: \(exportedAt)",
                ""
            ]
            for (index, inc) in critical.enumerated() {
                let sharePct = String(format: "%.1f%%", inc.shareOfFailures * 100.0)
                lines.append("[\(index + 1)] \(inc.title)")
                lines.append("  Incident ID: \(inc.incidentId)")
                lines.append("  Severity: \(inc.severity) | Category: \(inc.category) | State: \(inc.remediationState)")
                lines.append("  Project: \(inc.projectId) | Machine: \(inc.targetMachineId) | Model: \(inc.targetModelId)")
                lines.append("  Failures: \(inc.failureCount) (\(sharePct)) | Failed Tokens: \(inc.historicalFailedTokens) | Confidence: \(inc.diagnosisConfidence)")
                if !inc.sampleErrors.isEmpty {
                    lines.append("  Sample Errors: \(inc.sampleErrors.joined(separator: " | "))")
                }
                if !inc.latestRunIds.isEmpty {
                    lines.append("  Latest Runs: \(inc.latestRunIds.joined(separator: ", "))")
                }
                lines.append("")
            }
            return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

        case .csv:
            let header = "incident_id,severity,category,title,project_id,target_machine_id,target_model_id,failure_count,share_of_failures,historical_failed_tokens,estimated_time_impact_ms,remediation_state,diagnosis_confidence,sample_errors,latest_run_ids"
            var rows: [String] = [header]
            for inc in critical {
                let fields: [String] = [
                    inc.incidentId,
                    inc.severity,
                    inc.category,
                    inc.title,
                    inc.projectId,
                    inc.targetMachineId,
                    inc.targetModelId,
                    String(inc.failureCount),
                    String(format: "%.4f", inc.shareOfFailures),
                    String(inc.historicalFailedTokens),
                    String(format: "%.0f", inc.estimatedTimeImpactMs),
                    inc.remediationState,
                    inc.diagnosisConfidence,
                    inc.sampleErrors.joined(separator: " | "),
                    inc.latestRunIds.joined(separator: ";")
                ]
                rows.append(fields.map(escapeCSVField).joined(separator: ","))
            }
            return rows.joined(separator: "\n")

        case .json:
            struct ExportEnvelope: Encodable {
                let exportedAt: String
                let format: String
                let severity: String
                let count: Int
                let issues: [RemediationIncidentDTO]
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let payload = ExportEnvelope(
                exportedAt: exportedAt,
                format: "json",
                severity: "critical",
                count: critical.count,
                issues: critical
            )
            if let data = try? encoder.encode(payload), let str = String(data: data, encoding: .utf8) {
                return str
            }
            return "{\"exportedAt\":\"\(exportedAt)\",\"format\":\"json\",\"severity\":\"critical\",\"count\":0,\"issues\":[]}"
        }
    }

    public static func format(
        briefingIncidents: [BriefingIncidentDTO],
        format: CriticalIssuesExportFormat,
        exportedAt: String = ISO8601DateFormatter().string(from: Date())
    ) -> String {
        let critical = filterCritical(briefingIncidents)
        switch format {
        case .text:
            if critical.isEmpty {
                return "No critical issues found."
            }
            var lines: [String] = [
                "Wazir Critical Issues (\(critical.count))",
                "Exported: \(exportedAt)",
                ""
            ]
            for (index, inc) in critical.enumerated() {
                lines.append("[\(index + 1)] \(inc.title)")
                lines.append("  Severity: \(inc.severity) | Workspace: \(inc.targetWorkspace)")
                lines.append("  Evidence: \(inc.evidence)")
                lines.append("")
            }
            return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

        case .csv:
            let header = "title,severity,evidence,target_workspace"
            var rows: [String] = [header]
            for inc in critical {
                let fields = [inc.title, inc.severity, inc.evidence, inc.targetWorkspace]
                rows.append(fields.map(escapeCSVField).joined(separator: ","))
            }
            return rows.joined(separator: "\n")

        case .json:
            struct BriefingEnvelope: Encodable {
                let exportedAt: String
                let format: String
                let severity: String
                let count: Int
                let issues: [BriefingIncidentDTO]
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let payload = BriefingEnvelope(
                exportedAt: exportedAt,
                format: "json",
                severity: "critical",
                count: critical.count,
                issues: critical
            )
            if let data = try? encoder.encode(payload), let str = String(data: data, encoding: .utf8) {
                return str
            }
            return "{\"exportedAt\":\"\(exportedAt)\",\"format\":\"json\",\"severity\":\"critical\",\"count\":0,\"issues\":[]}"
        }
    }

    public static func formatAllIssuesAndRecommendationsText(
        incidents: [RemediationIncidentDTO],
        goalOptimization: GoalOptimizationResponse?,
        recommendations: [OptimizationRecommendationDTO] = [],
        activePlan: RemediationPlanDTO? = nil,
        exportedAt: String = ISO8601DateFormatter().string(from: Date())
    ) -> String {
        let diag = goalOptimization?.failureDiagnostics
        let rootCauses = diag?.rootCauses ?? []
        let hotspots = diag?.hotspots ?? []
        let candidates = goalOptimization?.candidates ?? []

        if incidents.isEmpty && rootCauses.isEmpty && hotspots.isEmpty && candidates.isEmpty && recommendations.isEmpty && activePlan == nil {
            return "No optimization issues or recommendations found."
        }

        var lines: [String] = [
            "Wazir Optimization Lab — All Issues & Recommendations",
            "Exported: \(exportedAt)"
        ]
        if let opt = goalOptimization {
            let gates = opt.mandatoryGates.isEmpty ? "none" : opt.mandatoryGates.joined(separator: ", ")
            lines.append("Goal: \(opt.goal) | Mandatory Gates: \(gates)")
        }
        if let diag {
            let failPct = String(format: "%.1f%%", diag.overallFailureRate * 100.0)
            lines.append("Failure Summary: \(diag.totalFailed)/\(diag.totalRuns) failed (\(failPct)) | Total Wasted Tokens: \(diag.totalWastedTokens)")
        }
        lines.append("")

        if !incidents.isEmpty {
            lines.append("=== REMEDIATION INCIDENTS (\(incidents.count)) ===")
            for (idx, inc) in incidents.enumerated() {
                let sharePct = String(format: "%.1f%%", inc.shareOfFailures * 100.0)
                lines.append("[\(idx + 1)] \(inc.title)")
                lines.append("  ID: \(inc.incidentId) | Severity: \(inc.severity) | Category: \(inc.category) | State: \(inc.remediationState)")
                lines.append("  Project: \(inc.projectId) | Machine: \(inc.targetMachineId) | Model: \(inc.targetModelId)")
                lines.append("  Failures: \(inc.failureCount) (\(sharePct)) | Failed Tokens: \(inc.historicalFailedTokens) | Confidence: \(inc.diagnosisConfidence)")
                if !inc.sampleErrors.isEmpty {
                    lines.append("  Sample Errors: \(inc.sampleErrors.joined(separator: " | "))")
                }
                if !inc.latestRunIds.isEmpty {
                    lines.append("  Latest Runs: \(inc.latestRunIds.joined(separator: ", "))")
                }
            }
            lines.append("")
        }

        if !rootCauses.isEmpty {
            lines.append("=== ROOT-CAUSE FAILURE DIAGNOSTICS (\(rootCauses.count)) ===")
            for (idx, rc) in rootCauses.enumerated() {
                let sharePct = String(format: "%.1f%%", rc.shareOfFailures * 100.0)
                lines.append("[\(idx + 1)] \(rc.title) [\(rc.severity.uppercased())]")
                lines.append("  Failures: \(rc.failureCount) (\(sharePct)) | Wasted Tokens: \(rc.wastedTokens)")
                if !rc.topModels.isEmpty || !rc.topMachines.isEmpty || !rc.topTasks.isEmpty {
                    lines.append("  Models: \(rc.topModels.joined(separator: ", ")) | Machines: \(rc.topMachines.joined(separator: ", ")) | Tasks: \(rc.topTasks.joined(separator: ", "))")
                }
                lines.append("  Why It Happens: \(rc.whyItHappens)")
                if !rc.recommendedFixes.isEmpty {
                    lines.append("  Recommended Fixes:")
                    for (fIdx, fix) in rc.recommendedFixes.enumerated() {
                        lines.append("    \(fIdx + 1). \(fix)")
                    }
                }
                if let snippet = rc.fixSnippet, !snippet.isEmpty {
                    lines.append("  Command / Fix Snippet: \(snippet)")
                }
                lines.append("  Expected Impact: \(rc.expectedImpact)")
                if !rc.sampleErrors.isEmpty {
                    lines.append("  Sample Errors: \(rc.sampleErrors.joined(separator: " | "))")
                }
            }
            lines.append("")
        }

        if !hotspots.isEmpty {
            lines.append("=== HIGH-FAILURE MODEL x TASK HOTSPOTS (\(hotspots.count)) ===")
            for (idx, hs) in hotspots.enumerated() {
                let failPct = String(format: "%.1f%%", hs.failureRate * 100.0)
                lines.append("[\(idx + 1)] \(hs.shortModel) (\(hs.model)) · \(hs.taskType)")
                lines.append("  Failed: \(hs.failed)/\(hs.attempts) (\(failPct)) | Wasted Tokens: \(hs.wastedTokens) | Dominant Cause: \(hs.dominantCause)")
                if let alt = hs.betterAlternative, !alt.isEmpty {
                    lines.append("  Better Alternative: \(alt)")
                }
                lines.append("  Suggested Action: \(hs.suggestedAction)")
            }
            lines.append("")
        }

        let totalRecs = candidates.count + recommendations.count
        if totalRecs > 0 {
            lines.append("=== OPTIMIZATION RECOMMENDATIONS & CANDIDATES (\(totalRecs)) ===")
            for (idx, c) in candidates.enumerated() {
                let confPct = String(format: "%.0f%%", c.confidence * 100.0)
                lines.append("[\(idx + 1)] \(c.title) [\(c.lifecycleState)]")
                lines.append("  Category: \(c.category) | Severity: \(c.severity ?? "n/a") | Evidence: \(c.evidenceStatus) (\(c.sampleSize) samples, confidence \(confPct))")
                lines.append("  Baseline: \(c.baselineMetric)")
                lines.append("  Recommended Action: \(c.candidateAction)")
                if !c.risks.isEmpty {
                    lines.append("  Risks: \(c.risks.joined(separator: "; "))")
                }
                lines.append("  Rollback: \(c.rollbackProcedure)")
                if let snippet = c.fixSnippet, !snippet.isEmpty {
                    lines.append("  Command / Fix Snippet: \(snippet)")
                }
            }
            for (offset, rec) in recommendations.enumerated() {
                lines.append("[\(candidates.count + offset + 1)] \(rec.title) [\(rec.category)]")
                lines.append("  Estimated Improvement: \(rec.estimatedImprovement) | Evidence: \(rec.evidenceCount) | Confidence: \(String(format: "%.0f%%", rec.confidence * 100.0))")
                lines.append("  Rollback: \(rec.rollbackProcedure)")
            }
            lines.append("")
        }

        if let plan = activePlan {
            lines.append("=== ACTIVE REMEDIATION PLAN ===")
            lines.append("Title: \(plan.title) | State: \(plan.state) | Type: \(plan.repairType)")
            lines.append("Explanation: \(plan.humanExplanation)")
            if let op = plan.executableOperations.first {
                let cmd = op.commandPreviewPosix ?? ([op.executable].compactMap { $0 } + (op.arguments ?? [])).joined(separator: " ")
                if !cmd.isEmpty {
                    lines.append("Executable Command: \(cmd)")
                }
            }
            if let patch = plan.configPatch, !patch.isEmpty {
                lines.append("Config Patch: \(patch)")
            }
            if let task = plan.codingTask, !task.isEmpty {
                lines.append("Coding Task: \(task)")
            }
            if let verif = plan.verificationPlan, !verif.isEmpty {
                lines.append("Verification Plan: \(verif)")
            }
            if let rollback = plan.rollbackPlan, !rollback.isEmpty {
                lines.append("Rollback Plan: \(rollback)")
            }
            lines.append("")
        }

        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
