import Foundation
import Testing
@testable import WazirControlCenterCore

@Suite("Critical Issues Exporter")
struct CriticalIssuesExporterTests {
    private func sampleIncidents() -> [RemediationIncidentDTO] {
        [
            RemediationIncidentDTO(
                incidentId: "inc-crit-1",
                category: "compile_or_type_error",
                title: "TS2741: Missing \"layer\", or width",
                severity: "critical",
                diagnosisConfidence: "confirmed",
                projectId: "lorecraft",
                targetMachineId: "dgx-spark",
                targetModelId: "qwen3-coder-next:latest",
                failureCount: 24,
                shareOfFailures: 0.42,
                historicalFailedTokens: 120000,
                estimatedTimeImpactMs: 36000,
                sampleErrors: ["error TS2741: Property 'layer' is missing\nLine 42"],
                latestRunIds: ["run-1", "run-2"],
                remediationId: nil,
                remediationState: "detected",
                measurementBadge: "measured_baseline"
            ),
            RemediationIncidentDTO(
                incidentId: "inc-high-1",
                category: "network_timeout",
                title: "Transient endpoint timeout",
                severity: "high",
                diagnosisConfidence: "suspected",
                projectId: "wazir",
                targetMachineId: "gx10",
                targetModelId: "qwen3-coder:30b",
                failureCount: 3,
                shareOfFailures: 0.05,
                historicalFailedTokens: 5000,
                estimatedTimeImpactMs: 4000,
                sampleErrors: ["ETIMEDOUT"],
                latestRunIds: ["run-3"],
                remediationId: nil,
                remediationState: "detected",
                measurementBadge: "measured_baseline"
            )
        ]
    }

    @Test("Filters only critical incidents")
    func filtersCriticalOnly() {
        let filtered = CriticalIssuesExporter.filterCritical(sampleIncidents())
        #expect(filtered.count == 1)
        #expect(filtered.first?.incidentId == "inc-crit-1")
    }

    @Test("Formats critical incidents as Text")
    func formatsText() {
        let output = CriticalIssuesExporter.format(
            incidents: sampleIncidents(),
            format: .text,
            exportedAt: "2026-12-04T09:10:00Z"
        )
        #expect(output.contains("Wazir Critical Issues (1)"))
        #expect(output.contains("inc-crit-1"))
        #expect(output.contains("lorecraft"))
        #expect(!output.contains("inc-high-1"))
    }

    @Test("Formats critical incidents as RFC 4180 CSV with commas, quotes, and newlines")
    func formatsCSV() {
        let output = CriticalIssuesExporter.format(
            incidents: sampleIncidents(),
            format: .csv,
            exportedAt: "2026-12-04T09:10:00Z"
        )
        #expect(output.hasPrefix("incident_id,severity,category,title,"))
        #expect(output.contains("\"TS2741: Missing \"\"layer\"\", or width\""))
        #expect(output.contains("\"error TS2741: Property 'layer' is missing\nLine 42\""))
        #expect(!output.contains("inc-high-1"))
    }

    @Test("Formats critical incidents as valid JSON")
    func formatsJSON() throws {
        let output = CriticalIssuesExporter.format(
            incidents: sampleIncidents(),
            format: .json,
            exportedAt: "2026-12-04T09:10:00Z"
        )
        let data = try #require(output.data(using: .utf8))
        let decoded = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(decoded["count"] as? Int == 1)
        #expect(decoded["severity"] as? String == "critical")
        let issues = try #require(decoded["issues"] as? [[String: Any]])
        #expect(issues.count == 1)
        #expect(issues.first?["incidentId"] as? String == "inc-crit-1")
    }

    @Test("Formats BriefingIncidentDTO in all three formats and handles empty input")
    func formatsBriefingIncidents() throws {
        let empty = CriticalIssuesExporter.format(incidents: [], format: .text, exportedAt: "2026-12-04T09:10:00Z")
        #expect(empty == "No critical issues found.")

        let briefing = [
            BriefingIncidentDTO(title: "High TS failures", severity: "critical", evidence: "243 failed runs", targetWorkspace: "optimization")
        ]
        let csv = CriticalIssuesExporter.format(briefingIncidents: briefing, format: .csv, exportedAt: "2026-12-04T09:10:00Z")
        #expect(csv.contains("title,severity,evidence,target_workspace"))
        #expect(csv.contains("High TS failures,critical,243 failed runs,optimization"))
    }

    @Test("Formats all issues and recommendations across severities as one-shot text")
    func formatsAllIssuesAndRecommendationsText() {
        let empty = CriticalIssuesExporter.formatAllIssuesAndRecommendationsText(
            incidents: [],
            goalOptimization: nil,
            exportedAt: "2026-12-04T16:25:00Z"
        )
        #expect(empty == "No optimization issues or recommendations found.")

        let rootCause = FailureRootCauseDTO(
            id: "rc-ts",
            category: "compile_or_type_error",
            title: "TypeScript Compilation Errors",
            severity: "critical",
            failureCount: 243,
            shareOfFailures: 0.28,
            wastedTokens: 1050000,
            topModels: ["qwen3-coder:30b"],
            topTasks: ["coding"],
            topMachines: ["dgx-spark"],
            sampleErrors: ["TS2741: Property 'layer' is missing"],
            whyItHappens: "Missing target file interfaces in context",
            recommendedFixes: ["Run project-aware tsc preflight", "Inject target file interfaces"],
            fixSnippet: "npm run typecheck",
            expectedImpact: "Catches missing types before dispatch"
        )
        let hotspot = FailureHotspotDTO(
            id: "hs-1",
            model: "qwen3-coder:30b",
            shortModel: "Qwen3-Coder 30B",
            taskType: "coding",
            attempts: 100,
            failed: 45,
            failureRate: 0.45,
            wastedTokens: 500000,
            dominantCause: "compile_or_type_error",
            betterAlternative: "qwen3-coder-next:latest",
            suggestedAction: "Run bounded routing comparison"
        )
        let candidate = GoalOptimizationCandidateDTO(
            id: "cand-1",
            title: "Enable project-aware TS preflight",
            category: "toolchain",
            severity: "critical",
            sampleSize: 243,
            evidenceStatus: "measured",
            baselineMetric: "28% failure share",
            candidateAction: "Run scoped tsc --noEmit before coding dispatch",
            confidence: 0.9,
            risks: ["Minor preflight latency"],
            rollbackProcedure: "Disable preflight flag in config",
            fixSnippet: "wa doctor --json",
            canAutoFix: true,
            workflow: nil,
            lifecycleState: "proposed"
        )
        let opt = GoalOptimizationResponse(
            goal: "reliability",
            mandatoryGates: ["typecheck", "tests"],
            candidates: [candidate],
            paretoPoints: [],
            failureDiagnostics: FailureDiagnosticsDTO(
                totalRuns: 1000,
                totalFailed: 243,
                overallFailureRate: 0.243,
                totalTokens: 5000000,
                totalWastedTokens: 1050000,
                wastedTokenShare: 0.21,
                rootCauses: [rootCause],
                hotspots: [hotspot]
            )
        )

        let text = CriticalIssuesExporter.formatAllIssuesAndRecommendationsText(
            incidents: sampleIncidents(),
            goalOptimization: opt,
            exportedAt: "2026-12-04T16:25:00Z"
        )
        #expect(text.contains("Wazir Optimization Lab — All Issues & Recommendations"))
        #expect(text.contains("=== REMEDIATION INCIDENTS (2) ==="))
        #expect(text.contains("inc-crit-1"))
        #expect(text.contains("inc-high-1"))
        #expect(text.contains("=== ROOT-CAUSE FAILURE DIAGNOSTICS (1) ==="))
        #expect(text.contains("Run project-aware tsc preflight"))
        #expect(text.contains("=== HIGH-FAILURE MODEL x TASK HOTSPOTS (1) ==="))
        #expect(text.contains("Run bounded routing comparison"))
        #expect(text.contains("=== OPTIMIZATION RECOMMENDATIONS & CANDIDATES (1) ==="))
        #expect(text.contains("Run scoped tsc --noEmit before coding dispatch"))
    }
}
