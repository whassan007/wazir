import Foundation
import Testing
@testable import FleetCore

@Suite("Solo Foundation")
struct SoloFoundationTests {
    @Test(arguments: [
        (false, false, false, SafetyMode.rehearse, true),
        (false, false, true, SafetyMode.askMe, false),
        (false, true, false, SafetyMode.rehearse, true),
        (false, true, true, SafetyMode.autopilot, false),
        (true, false, false, SafetyMode.rehearse, false),
        (true, false, true, SafetyMode.rehearse, true),
        (true, true, false, SafetyMode.rehearse, false),
        (true, true, true, SafetyMode.rehearse, true),
    ])
    func safetyModeDerivationAndConsistency(
        dryRun: Bool, autoRun: Bool, flowLive: Bool,
        expectedMode: SafetyMode, expectedInconsistency: Bool
    ) {
        #expect(SafetyMode.derive(
            dryRunByDefault: dryRun, autoRunByDefault: autoRun, flowLiveMode: flowLive
        ) == expectedMode)
        // Auto-run is dormant when plans and Flow are both simulated.
        #expect(SafetyMode.isInconsistent(
            dryRunByDefault: dryRun, autoRunByDefault: autoRun, flowLiveMode: flowLive
        ) == expectedInconsistency)
    }

    @Test(arguments: [
        (SafetyMode.rehearse, true, false, false),
        (SafetyMode.askMe, false, false, true),
        (SafetyMode.autopilot, false, true, true),
    ])
    func safetyModeMappingRoundTrips(mode: SafetyMode, dryRun: Bool, autoRun: Bool, flowLive: Bool) {
        #expect(mode.dryRunByDefault == dryRun)
        #expect(mode.autoRunByDefault == autoRun)
        #expect(mode.flowLiveMode == flowLive)
        #expect(SafetyMode.derive(
            dryRunByDefault: mode.dryRunByDefault,
            autoRunByDefault: mode.autoRunByDefault,
            flowLiveMode: mode.flowLiveMode
        ) == mode)
        #expect(!SafetyMode.isInconsistent(
            dryRunByDefault: mode.dryRunByDefault,
            autoRunByDefault: mode.autoRunByDefault,
            flowLiveMode: mode.flowLiveMode
        ))
    }

    @Test(arguments: ["", " \t ", "\n\r\n", " \t\n  "])
    func emptyGoalsHaveFallbackTitles(goal: String) {
        #expect(Mission.suggestedTitle(for: goal) == "Untitled mission")
    }

    @Test func suggestedTitleUsesTrimmedFirstLine() {
        #expect(Mission.suggestedTitle(for: "  Fix login  \nAdd regression coverage") == "Fix login")
        #expect(Mission.suggestedTitle(for: "\n\nFix login\r\nAdd regression coverage") == "Fix login")
        #expect(Mission.suggestedTitle(for: "Ship release") == "Ship release")
    }

    @Test func suggestedTitleTruncatesLongGoalsAtWordOrCharacterBoundary() {
        #expect(Mission.suggestedTitle(for: "Build a better dashboard for clients", maxLength: 20)
            == "Build a better…")
        #expect(Mission.suggestedTitle(for: String(repeating: "x", count: 61))
            == String(repeating: "x", count: 60) + "…")
        #expect(Mission.suggestedTitle(for: String(repeating: "x", count: 60))
            == String(repeating: "x", count: 60))
        #expect(Mission.suggestedTitle(for: String(repeating: "👩🏽‍💻", count: 5), maxLength: 3)
            == String(repeating: "👩🏽‍💻", count: 3) + "…")
    }

    @Test func missionWithoutRunsHasZeroTotals() {
        let mission = makeMission(title: "Draft", updatedAt: 100)
        #expect(mission.totalTokens == 0)
        #expect(mission.totalCostUSD == 0)
        #expect(mission.totalRunTime == 0)
    }

    @Test func missionTotalsIncludeSpendFromUnfinishedRunsButOnlyCompletedDurations() {
        let start = Date(timeIntervalSince1970: 1_000)
        let first = Mission.RunRecord(
            startedAt: start, finishedAt: start.addingTimeInterval(60),
            safetyMode: .askMe, tokens: 100, estimatedCostUSD: 0.25
        )
        let second = Mission.RunRecord(
            startedAt: start.addingTimeInterval(100), finishedAt: start.addingTimeInterval(190),
            safetyMode: .autopilot, tokens: 250, estimatedCostUSD: 0.5,
            failureReason: "Validation failed"
        )
        let unfinished = Mission.RunRecord(
            startedAt: start.addingTimeInterval(200), safetyMode: .rehearse,
            tokens: 50, estimatedCostUSD: 0.125
        )
        var mission = makeMission(title: "Totals", updatedAt: 100)
        mission.runs = [first, second, unfinished]

        #expect(first.duration == 60)
        #expect(second.duration == 90)
        #expect(unfinished.duration == nil)
        #expect(mission.totalTokens == 400)
        #expect(mission.totalCostUSD == 0.875)
        #expect(mission.totalRunTime == 150)
    }

    @Test(arguments: [
        (Mission.Status.draft, false, true),
        (Mission.Status.running, false, true),
        (Mission.Status.needsApproval, true, true),
        (Mission.Status.needsDecision, true, true),
        (Mission.Status.readyForReview, true, true),
        (Mission.Status.accepted, false, false),
        (Mission.Status.discarded, false, false),
    ])
    func missionStatusFlags(status: Mission.Status, needsOperator: Bool, isOpen: Bool) {
        #expect(status.needsOperator == needsOperator)
        #expect(status.isOpen == isOpen)
    }

    @Test func inMemoryLedgerUpsertsAndDeletesByID() {
        let ledger = MissionLedger(inMemory: [])
        let original = makeMission(title: "Original", updatedAt: 100)
        #expect(ledger.all.isEmpty)
        #expect(ledger.mission(id: original.id) == nil)

        let beforeSave = Date()
        let saved = ledger.upsert(original)
        let afterSave = Date()
        #expect(saved.id == original.id)
        #expect(saved.createdAt == original.createdAt)
        #expect(saved.updatedAt >= beforeSave)
        #expect(saved.updatedAt <= afterSave)
        #expect(ledger.mission(id: original.id) == saved)

        let unrelated = ledger.upsert(makeMission(title: "Keep", updatedAt: 200))
        var revision = saved
        revision.title = "Revised"
        revision.status = .accepted
        let updated = ledger.upsert(revision)
        #expect(ledger.all.count == 2)
        #expect(ledger.mission(id: original.id) == updated)
        #expect(ledger.mission(id: original.id)?.title == "Revised")
        #expect(ledger.mission(id: original.id)?.status == .accepted)

        ledger.delete(id: original.id)
        ledger.delete(id: original.id)
        ledger.delete(id: UUID())
        #expect(ledger.mission(id: original.id) == nil)
        #expect(ledger.all == [unrelated])
    }

    @Test func inMemoryLedgerOrdersByUpdateTimeAndFiltersProjects() {
        let oldest = makeMission(title: "Oldest", updatedAt: 100)
        let newest = makeMission(title: "Newest", updatedAt: 300)
        var middle = makeMission(title: "Other project", updatedAt: 200)
        middle.projectPath = "/projects/other"
        let ledger = MissionLedger(inMemory: [oldest, newest, middle])

        #expect(ledger.all.map(\.id) == [newest.id, middle.id, oldest.id])
        #expect(ledger.missions(forProject: oldest.projectPath).map(\.id) == [newest.id, oldest.id])
        #expect(ledger.missions(forProject: middle.projectPath) == [middle])
        #expect(ledger.missions(forProject: "/projects/missing").isEmpty)

        let refreshed = ledger.upsert(oldest)
        #expect(ledger.all.map(\.id) == [oldest.id, newest.id, middle.id])
        #expect(ledger.all.first == refreshed)
    }

    @Test func diskLedgerPersistsMissionsUpdatesAndDeletionAcrossInstances() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = directory.appendingPathComponent("nested/ledger", isDirectory: true)
        let ledger = MissionLedger(directory: storage)
        #expect(ledger.all.isEmpty)

        var original = makeMission(title: "Persisted", updatedAt: 100)
        original.acceptanceCriteria = ["Tests pass", "Client approves"]
        original.clientName = "Example client"
        original.branch = "feature/example"
        original.status = .readyForReview
        original.resultSummary = "Ready for review"
        original.runs = [Mission.RunRecord(
            startedAt: Date(timeIntervalSince1970: 200),
            finishedAt: Date(timeIntervalSince1970: 260), safetyMode: .askMe,
            tokens: 42, estimatedCostUSD: 0.25, modelsUsed: ["example-model"],
            outcomeSummary: "Checks passed"
        )]
        let saved = ledger.upsert(original)
        let reloaded = MissionLedger(directory: storage)
        var restored = try #require(reloaded.mission(id: saved.id))
        // ISO-8601 persistence has whole-second precision; compare every other field exactly.
        #expect(abs(restored.updatedAt.timeIntervalSince(saved.updatedAt)) < 1)
        restored.updatedAt = saved.updatedAt
        #expect(restored == saved)
        #expect(reloaded.all.count == 1)

        restored.title = "Accepted delivery"
        restored.status = .accepted
        reloaded.upsert(restored)
        let afterUpdate = MissionLedger(directory: storage)
        #expect(afterUpdate.mission(id: saved.id)?.title == "Accepted delivery")
        #expect(afterUpdate.mission(id: saved.id)?.status == .accepted)
        #expect(afterUpdate.all.count == 1)
        afterUpdate.delete(id: saved.id)
        #expect(MissionLedger(directory: storage).all.isEmpty)
    }

    @Test(arguments: ["{malformed JSON", "{}", "[{}]"])
    func corruptLedgerIsMovedAsideAndCanBeReplaced(contents: String) throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("missions.json")
        let corruptData = Data(contents.utf8)
        try corruptData.write(to: fileURL)

        let ledger = MissionLedger(directory: directory)
        #expect(ledger.all.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let backups = files.filter {
            $0.lastPathComponent.hasPrefix("missions.corrupt-") && $0.pathExtension == "json"
        }
        #expect(backups.count == 1)
        let backup = try #require(backups.first)
        let backupData = try Data(contentsOf: backup)
        #expect(backupData == corruptData)
        #expect(MissionLedger(directory: directory).all.isEmpty)

        let saved = ledger.upsert(makeMission(title: "Recovered", updatedAt: 100))
        #expect(MissionLedger(directory: directory).all.map(\.id) == [saved.id])
        #expect(FileManager.default.fileExists(atPath: backup.path))
    }

    @Test func duplicateIDsOnDiskUseLastEntryWithoutTrapping() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = makeMission(title: "Earlier entry", updatedAt: 300)
        let unrelated = makeMission(title: "Unrelated", updatedAt: 200)
        var replacement = original
        replacement.title = "Last entry wins"
        replacement.status = .accepted
        // File order decides the winner, even if its timestamp is older.
        replacement.updatedAt = Date(timeIntervalSince1970: 100)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode([original, unrelated, replacement])
        try data.write(to: directory.appendingPathComponent("missions.json"))

        let ledger = MissionLedger(directory: directory)
        #expect(ledger.all == [unrelated, replacement])
        #expect(ledger.mission(id: original.id) == replacement)
        replacement.title = "Updated after recovery"
        let updated = ledger.upsert(replacement)
        #expect(ledger.all.count == 2)
        #expect(ledger.mission(id: original.id) == updated)
        #expect(MissionLedger(directory: directory).all.count == 2)
        ledger.delete(id: original.id)
        #expect(MissionLedger(directory: directory).all == [unrelated])
    }

    private func makeMission(title: String, updatedAt: TimeInterval) -> Mission {
        Mission(
            title: title, goal: "Deliver a working change", projectPath: "/projects/example",
            createdAt: Date(timeIntervalSince1970: 50), updatedAt: Date(timeIntervalSince1970: updatedAt)
        )
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("fleet-solo-foundation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
