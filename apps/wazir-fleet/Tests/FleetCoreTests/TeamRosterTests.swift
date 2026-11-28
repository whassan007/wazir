import Foundation
import Testing
@testable import FleetCore

@Suite("Team Roster")
struct TeamRosterTests {
    @Test func reportCardWithNoRunsIsNil() {
        let machine = TeamMember(
            id: "mac-studio",
            displayName: "Mac Studio",
            kind: .localMachine,
            isAvailable: true,
            models: ["mlx:qwen3-coder"],
            costNote: "Included in local hardware"
        )
        let cloud = TeamMember(
            id: "anthropic",
            displayName: "Anthropic",
            kind: .cloudService,
            isAvailable: true,
            models: ["claude-opus", "claude-sonnet"],
            costNote: "Pay per token"
        )

        let unrelatedMission = Mission(
            title: "Other work",
            goal: "Unrelated run",
            projectPath: "/projects/demo",
            status: .accepted,
            runs: [
                Mission.RunRecord(
                    safetyMode: .askMe,
                    tokens: 500,
                    estimatedCostUSD: 0.25,
                    modelsUsed: ["gemini-pro"],
                    machinesUsed: ["workstation-b"]
                ),
            ]
        )

        #expect(TeamRosterBuilder.reportCard(for: machine, missions: []) == nil)
        #expect(TeamRosterBuilder.reportCard(for: machine, missions: [unrelatedMission]) == nil)
        #expect(TeamRosterBuilder.reportCard(for: cloud, missions: [unrelatedMission]) == nil)

        let built = TeamRosterBuilder.build(members: [machine, cloud], missions: [unrelatedMission])
        #expect(built.count == 2)
        #expect(built[0].reportCard == nil)
        #expect(built[1].reportCard == nil)
    }

    @Test func reportCardAcceptanceCountsOnlyFinalRunOfAcceptedMissionsAndComputesAverages() throws {
        let cloud = TeamMember(
            id: "anthropic",
            displayName: "Anthropic",
            kind: .cloudService,
            isAvailable: true,
            models: ["claude-opus", "claude-sonnet"],
            costNote: "Pay per token"
        )

        let t0 = Date(timeIntervalSince1970: 10_000)

        // Accepted mission with 2 runs: first run is a retry (not credited as accepted),
        // final run earns acceptance credit.
        let acceptedMission = Mission(
            title: "Accepted after retry",
            goal: "Ship feature",
            projectPath: "/projects/app",
            status: .accepted,
            runs: [
                Mission.RunRecord(
                    startedAt: t0,
                    finishedAt: t0.addingTimeInterval(60),
                    safetyMode: .askMe,
                    tokens: 1_000,
                    estimatedCostUSD: 0.20,
                    modelsUsed: ["claude-sonnet"]
                ),
                Mission.RunRecord(
                    startedAt: t0.addingTimeInterval(100),
                    finishedAt: t0.addingTimeInterval(220),
                    safetyMode: .askMe,
                    tokens: 2_000,
                    estimatedCostUSD: 0.60,
                    modelsUsed: ["claude-opus", "claude-sonnet"] // multiple matching models in one run count once
                ),
            ]
        )

        // Discarded mission: run enters denominator, not accepted numerator. Also unfinished (nil duration).
        let discardedMission = Mission(
            title: "Discarded spike",
            goal: "Try approach",
            projectPath: "/projects/app",
            status: .discarded,
            runs: [
                Mission.RunRecord(
                    startedAt: t0.addingTimeInterval(300),
                    finishedAt: nil,
                    safetyMode: .askMe,
                    tokens: 1_500,
                    estimatedCostUSD: 0.40,
                    modelsUsed: ["  CLAUDE-OPUS "]
                ),
            ]
        )

        // Ready-for-review mission: not yet accepted, enters denominator only.
        let unreviewedMission = Mission(
            title: "Awaiting review",
            goal: "Refactor module",
            projectPath: "/projects/app",
            status: .readyForReview,
            runs: [
                Mission.RunRecord(
                    startedAt: t0.addingTimeInterval(400),
                    finishedAt: t0.addingTimeInterval(580),
                    safetyMode: .autopilot,
                    tokens: 3_000,
                    estimatedCostUSD: 0.80,
                    modelsUsed: ["claude-sonnet"]
                ),
            ]
        )

        let card = try #require(
            TeamRosterBuilder.reportCard(
                for: cloud,
                missions: [acceptedMission, discardedMission, unreviewedMission]
            )
        )

        #expect(card.runs == 4)
        #expect(card.accepted == 1)
        #expect(card.acceptanceRate == 0.25)
        // Costs: (0.20 + 0.60 + 0.40 + 0.80) / 4 = 0.50
        #expect(abs(card.avgCostUSD - 0.50) < 1e-9)
        // Finished durations only: (60 + 120 + 180) / 3 = 120
        let avgDuration = try #require(card.avgDurationSeconds)
        #expect(abs(avgDuration - 120.0) < 1e-9)
    }

    @Test func localMachinesRequireExplicitMachineMatchWhileCloudMatchesModelsAndAliases() throws {
        let localA = TeamMember(
            id: "node-alpha",
            displayName: "Studio Alpha",
            kind: .localMachine,
            isAvailable: true,
            models: ["ollama:qwen3-coder:30b"],
            costNote: "Local compute"
        )
        let localB = TeamMember(
            id: "node-beta",
            displayName: "Studio Beta",
            kind: .localMachine,
            isAvailable: true,
            models: ["ollama:qwen3-coder:30b"],
            costNote: "Local compute"
        )

        let t0 = Date(timeIntervalSince1970: 20_000)
        // Run uses the shared model on node-alpha only.
        let mission = Mission(
            title: "Local refactor",
            goal: "Run locally",
            projectPath: "/projects/app",
            status: .accepted,
            runs: [
                Mission.RunRecord(
                    startedAt: t0,
                    finishedAt: t0.addingTimeInterval(45),
                    safetyMode: .askMe,
                    tokens: 4_000,
                    estimatedCostUSD: 0,
                    modelsUsed: ["ollama:qwen3-coder:30b"],
                    machinesUsed: ["Studio Alpha"]
                ),
            ]
        )

        let built = TeamRosterBuilder.build(members: [localA, localB], missions: [mission])
        let alphaCard = try #require(built[0].reportCard)
        #expect(alphaCard.runs == 1)
        #expect(alphaCard.accepted == 1)
        #expect(alphaCard.acceptanceRate == 1.0)
        #expect(alphaCard.avgCostUSD == 0)
        #expect(alphaCard.avgDurationSeconds == 45)

        // Sharing a model name does not attribute the run to Studio Beta.
        #expect(built[1].reportCard == nil)

        // Machine alias matches when explicitly supplied.
        let betaWithAlias = TeamRosterBuilder.reportCard(
            for: localB,
            missions: [mission],
            machineAliases: ["studio alpha"]
        )
        #expect(betaWithAlias?.runs == 1)
    }

    @Test func unfinishedRunsYieldNilAverageDurationAndSanitizeInvalidValues() throws {
        let member = TeamMember(
            id: "openai",
            displayName: "OpenAI",
            kind: .cloudService,
            isAvailable: true,
            models: ["gpt-5-codex"],
            costNote: "Cloud API"
        )

        let t0 = Date(timeIntervalSince1970: 30_000)
        let mission = Mission(
            title: "In flight",
            goal: "Check duration handling",
            projectPath: "/projects/app",
            status: .running,
            runs: [
                Mission.RunRecord(
                    startedAt: t0,
                    finishedAt: nil,
                    safetyMode: .askMe,
                    tokens: 1_000,
                    estimatedCostUSD: -5.0,
                    modelsUsed: ["gpt-5-codex"]
                ),
            ]
        )

        let card = try #require(TeamRosterBuilder.reportCard(for: member, missions: [mission]))
        #expect(card.runs == 1)
        #expect(card.accepted == 0)
        #expect(card.acceptanceRate == 0)
        #expect(card.avgCostUSD == 0)
        #expect(card.avgDurationSeconds == nil)

        // Direct ReportCard initializer clamps invalid inputs without trapping.
        let sanitized = ReportCard(runs: 0, accepted: 5, avgCostUSD: .nan, avgDurationSeconds: -10)
        #expect(sanitized.runs == 0)
        #expect(sanitized.accepted == 0)
        #expect(sanitized.acceptanceRate == nil)
        #expect(sanitized.avgCostUSD == 0)
        #expect(sanitized.avgDurationSeconds == nil)
    }
}
