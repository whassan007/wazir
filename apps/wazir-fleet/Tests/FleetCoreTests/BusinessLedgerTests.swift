import Foundation
import Testing
@testable import FleetCore

@Suite("Business Ledger, Client Report, and Spend Estimator")
struct BusinessLedgerTests {
    private let periodStart = Date(timeIntervalSince1970: 1_000)
    private let periodEnd = Date(timeIntervalSince1970: 2_000)

    private var period: DateInterval {
        DateInterval(start: periodStart, end: periodEnd)
    }

    @Test func halfOpenPeriodContainsStartAndExcludesEnd() {
        #expect(!BusinessLedger.contains(periodStart.addingTimeInterval(-1), in: period))
        #expect(BusinessLedger.contains(periodStart, in: period))
        #expect(BusinessLedger.contains(periodEnd.addingTimeInterval(-0.001), in: period))
        #expect(!BusinessLedger.contains(periodEnd, in: period))
    }

    @Test func summarizeFiltersByPeriodGroupsByClientIncludingNilAndEstimatesHoursSaved() throws {
        // 1. Accepted mission for Acme in period with one live run and one rehearsal run.
        let acmeAccepted = Mission(
            title: "Ship billing",
            goal: "Stripe integration",
            projectPath: "/work/acme/billing-app",
            clientName: "Acme Corp",
            status: .accepted,
            createdAt: periodStart,
            updatedAt: periodStart.addingTimeInterval(500),
            runs: [
                Mission.RunRecord(
                    startedAt: periodStart.addingTimeInterval(100),
                    finishedAt: periodStart.addingTimeInterval(220),
                    safetyMode: .rehearse,
                    tokens: 50_000,
                    estimatedCostUSD: 9.99 // rehearsal spend must be ignored (0)
                ),
                Mission.RunRecord(
                    startedAt: periodStart.addingTimeInterval(300),
                    finishedAt: periodStart.addingTimeInterval(480),
                    safetyMode: .askMe,
                    tokens: 40_000,
                    estimatedCostUSD: 1.25
                ),
                // Run outside period (at periodEnd boundary) is excluded from period spend/runs.
                Mission.RunRecord(
                    startedAt: periodEnd,
                    finishedAt: periodEnd.addingTimeInterval(60),
                    safetyMode: .askMe,
                    tokens: 10_000,
                    estimatedCostUSD: 5.00
                ),
            ]
        )

        // 2. Discarded mission for Acme in period.
        let acmeDiscarded = Mission(
            title: "Experimental layout",
            goal: "Try alternate grid",
            projectPath: "/work/acme/billing-app",
            clientName: "  Acme Corp \n",
            status: .discarded,
            createdAt: periodStart.addingTimeInterval(200),
            updatedAt: periodStart.addingTimeInterval(600),
            runs: [
                Mission.RunRecord(
                    startedAt: periodStart.addingTimeInterval(250),
                    finishedAt: periodStart.addingTimeInterval(310),
                    safetyMode: .autopilot,
                    tokens: 20_000,
                    estimatedCostUSD: 0.75
                ),
            ]
        )

        // 3. Accepted mission with nil clientName ("No client").
        let internalAccepted = Mission(
            title: "Internal tooling",
            goal: "Automate release script",
            projectPath: "/work/internal/billing-app", // same folder basename, distinct path
            clientName: nil,
            status: .accepted,
            createdAt: periodStart.addingTimeInterval(100),
            updatedAt: periodStart.addingTimeInterval(400),
            runs: [
                Mission.RunRecord(
                    startedAt: periodStart.addingTimeInterval(150),
                    finishedAt: periodStart.addingTimeInterval(210),
                    safetyMode: .askMe,
                    tokens: 15_000,
                    estimatedCostUSD: 0.50
                ),
            ]
        )

        // 4. Mission with whitespace-only clientName also groups into "No client", still running.
        let blankClientRunning = Mission(
            title: "Docs refresh",
            goal: "Update onboarding notes",
            projectPath: "/work/internal/docs",
            clientName: "   ",
            status: .running,
            createdAt: periodStart.addingTimeInterval(120),
            updatedAt: periodStart.addingTimeInterval(350),
            runs: []
        )

        // 5. Completely outside period: excluded entirely.
        let outsidePeriod = Mission(
            title: "Old delivery",
            goal: "Prior quarter",
            projectPath: "/work/acme/billing-app",
            clientName: "Acme Corp",
            status: .accepted,
            createdAt: periodStart.addingTimeInterval(-500),
            updatedAt: periodStart.addingTimeInterval(-100),
            runs: [
                Mission.RunRecord(
                    startedAt: periodStart.addingTimeInterval(-400),
                    finishedAt: periodStart.addingTimeInterval(-300),
                    safetyMode: .askMe,
                    tokens: 100_000,
                    estimatedCostUSD: 4.00
                ),
            ]
        )

        let summary = BusinessLedger.summarize(
            missions: [acmeAccepted, acmeDiscarded, internalAccepted, blankClientRunning, outsidePeriod],
            period: period,
            hoursSavedPerAcceptedMission: 2.0
        )

        #expect(summary.hoursSavedPerAcceptedMission == 2.0)
        #expect(summary.totals.missions == 4)
        #expect(summary.totals.runs == 4) // 2 in acmeAccepted + 1 in acmeDiscarded + 1 in internalAccepted
        #expect(abs(summary.totals.spendUSD - 2.50) < 1e-9) // 0 (rehearse) + 1.25 + 0.75 + 0.50
        #expect(summary.totals.accepted == 2)
        #expect(summary.totals.discarded == 1)
        #expect(abs((summary.totals.acceptanceRate ?? 0) - (2.0 / 3.0)) < 1e-9)
        #expect(summary.totals.runTime == 420) // 120 + 180 + 60 + 60
        #expect(summary.totals.estimatedHoursSaved == 4.0) // 2 accepted * 2.0 hours

        // Per-client breakdown: "Acme Corp" and "No client"
        #expect(summary.perClient.map(\.id) == ["Acme Corp", "No client"])
        let acmeRow = try #require(summary.perClient.first { $0.id == "Acme Corp" })
        #expect(acmeRow.totals.missions == 2)
        #expect(acmeRow.totals.accepted == 1)
        #expect(acmeRow.totals.discarded == 1)
        #expect(acmeRow.totals.acceptanceRate == 0.5)
        #expect(abs(acmeRow.totals.spendUSD - 2.00) < 1e-9)
        #expect(acmeRow.totals.estimatedHoursSaved == 2.0)

        let noClientRow = try #require(summary.perClient.first { $0.id == "No client" })
        #expect(noClientRow.totals.missions == 2)
        #expect(noClientRow.totals.accepted == 1)
        #expect(noClientRow.totals.discarded == 0)
        #expect(noClientRow.totals.acceptanceRate == 1.0)
        #expect(abs(noClientRow.totals.spendUSD - 0.50) < 1e-9)
        #expect(noClientRow.totals.estimatedHoursSaved == 2.0)

        // Projects with identical basename ("billing-app") remain separate in perProject.
        #expect(summary.perProject.count == 3)
        let billingProjects = summary.perProject.filter { $0.name == "billing-app" }
        #expect(billingProjects.map(\.id) == ["/work/acme/billing-app", "/work/internal/billing-app"])
    }

    @Test func summarizeWithNoDecidedMissionsHasNilAcceptanceRateAndDefaultHoursSaved() {
        let mission = Mission(
            title: "In review",
            goal: "Pending client sign-off",
            projectPath: "/work/demo",
            status: .readyForReview,
            createdAt: periodStart.addingTimeInterval(10),
            updatedAt: periodStart.addingTimeInterval(20)
        )

        let summary = BusinessLedger.summarize(missions: [mission], period: period)
        #expect(summary.hoursSavedPerAcceptedMission == 1.5)
        #expect(summary.totals.missions == 1)
        #expect(summary.totals.accepted == 0)
        #expect(summary.totals.discarded == 0)
        #expect(summary.totals.acceptanceRate == nil)
        #expect(summary.totals.estimatedHoursSaved == 0)
    }

    @Test func clientReportEscapesScriptTagsAmpersandsAndQuotesAcrossAllFields() {
        let hostileMission = Mission(
            title: "Fix <script>alert('title & xss')</script>",
            goal: "Handle R&D & <script>evil()</script> \"quoted\" inputs",
            acceptanceCriteria: [
                "Reject <script>alert(1)</script> & preserve 'single' and \"double\" quotes",
            ],
            projectPath: "/work/A&B_<script>",
            clientName: "Acme & <script>Co</script>",
            branch: "feat/<script>&branch",
            status: .accepted,
            createdAt: periodStart.addingTimeInterval(10),
            updatedAt: periodStart.addingTimeInterval(100),
            runs: [
                Mission.RunRecord(
                    startedAt: periodStart.addingTimeInterval(20),
                    finishedAt: periodStart.addingTimeInterval(80),
                    safetyMode: .askMe,
                    tokens: 1_200,
                    estimatedCostUSD: 0.45,
                    modelsUsed: ["model<script>&1"],
                    outcomeSummary: "Verified <img src=x onerror=alert(1)> & escaped",
                    failureReason: "Recovered from <script>boom</script> & retry"
                ),
            ],
            resultSummary: "Delivered <script>payload</script> & verified"
        )

        let html = ClientReport.html(
            client: "Acme & <script>Co</script>",
            missions: [hostileMission],
            period: period,
            generatedAt: periodEnd
        )

        #expect(!html.contains("<script>"))
        #expect(!html.contains("</script>"))
        #expect(!html.contains("<img src=x"))
        #expect(html.contains("Acme &amp; &lt;script&gt;Co&lt;/script&gt;"))
        #expect(html.contains("Fix &lt;script&gt;alert(&#39;title &amp; xss&#39;)&lt;/script&gt;"))
        #expect(html.contains("Handle R&amp;D &amp; &lt;script&gt;evil()&lt;/script&gt; &quot;quoted&quot; inputs"))
        #expect(html.contains("Delivered &lt;script&gt;payload&lt;/script&gt; &amp; verified"))
        #expect(html.contains("feat/&lt;script&gt;&amp;branch"))
        #expect(html.contains("model&lt;script&gt;&amp;1"))
        #expect(html.contains("Recovered from &lt;script&gt;boom&lt;/script&gt; &amp; retry"))
    }

    @Test(arguments: [
        "local:qwen3-coder",
        "local/llama-3",
        "ollama:qwen3-coder:30b",
        "ollama/deepseek-r1",
        "mlx:qwen3-30b-a3b",
        "mlx/mistral",
        "llamacpp:codellama",
        "llamacpp/phi-4",
        "self-hosted:vllm-coder",
        "  OLLAMA:Qwen3-Coder:30B  ",
    ])
    func spendEstimatorTreatsExplicitLocalModelsAsZeroCost(model: String) {
        #expect(SpendEstimator.blendedRatePerMillion(model: model) == 0)
        #expect(SpendEstimator.estimateCostUSD(tokens: 500_000, models: [model]) == 0)
    }

    @Test func spendEstimatorUsesConservativeRateForUnknownCloudModelsAndSplitsMultiModelTokens() {
        // Unknown or bare model names without a local prefix default to the conservative ceiling.
        #expect(SpendEstimator.blendedRatePerMillion(model: "unknown-frontier-v9")
            == SpendEstimator.unknownCloudRatePerMillion)
        #expect(SpendEstimator.blendedRatePerMillion(model: "qwen3-coder:30b")
            == SpendEstimator.unknownCloudRatePerMillion)
        #expect(SpendEstimator.blendedRatePerMillion(model: "")
            == SpendEstimator.unknownCloudRatePerMillion)

        // Missing models list also uses the conservative unknown cloud rate.
        let oneMillionUnknown = SpendEstimator.estimateCostUSD(tokens: 1_000_000, models: [])
        #expect(abs(oneMillionUnknown - 30.0) < 1e-9)

        // Known cloud families use 75% input + 25% output blended rates:
        // Sonnet: 3 * 0.75 + 15 * 0.25 = 6.0 / 1M tokens
        #expect(abs(SpendEstimator.blendedRatePerMillion(model: "claude-sonnet-4") - 6.0) < 1e-9)
        // Opus: 15 * 0.75 + 75 * 0.25 = 30.0 / 1M tokens
        #expect(abs(SpendEstimator.blendedRatePerMillion(model: "claude-opus-4") - 30.0) < 1e-9)
        // Haiku: 1 * 0.75 + 5 * 0.25 = 2.0 / 1M tokens
        #expect(abs(SpendEstimator.blendedRatePerMillion(model: "claude-haiku") - 2.0) < 1e-9)
        // GPT / Codex / o3 / o4: 4 * 0.75 + 20 * 0.25 = 8.0 / 1M tokens
        #expect(abs(SpendEstimator.blendedRatePerMillion(model: "gpt-5-codex") - 8.0) < 1e-9)
        #expect(abs(SpendEstimator.blendedRatePerMillion(model: "o3-mini") - 8.0) < 1e-9)
        // Gemini: 2 * 0.75 + 14 * 0.25 = 5.0 / 1M tokens
        #expect(abs(SpendEstimator.blendedRatePerMillion(model: "gemini-2.5-pro") - 5.0) < 1e-9)

        // Multi-model run splits tokens equally: 1M tokens across 1 local ($0) + 1 Sonnet ($6/M) = $3.00
        let mixedCost = SpendEstimator.estimateCostUSD(
            tokens: 1_000_000,
            models: ["ollama:qwen3-coder:30b", "claude-sonnet-4"]
        )
        #expect(abs(mixedCost - 3.0) < 1e-9)

        // Zero or negative tokens always cost $0.
        #expect(SpendEstimator.estimateCostUSD(tokens: 0, models: ["claude-opus-4"]) == 0)
        #expect(SpendEstimator.estimateCostUSD(tokens: -1_000, models: ["claude-opus-4"]) == 0)
    }
}
