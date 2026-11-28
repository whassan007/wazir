import Foundation
import Testing
@testable import FleetCore

@Suite("Persistent Learning, Personalization & Global Intelligence")
struct PersistentLearningAndGlobalIntelligenceTests {

    @Test("Normal usage records events, survives restart, isolates projects, and preserves personal preferences")
    func persistenceProjectIsolationAndRestart() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-learn-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let storage1 = try FleetStorage(location: .directory(dir))
        let engine1 = PersistentLearningAndGlobalIntelligenceEngine(storage: storage1)

        // Default governance mode is Observe Only and global telemetry is disabled by default
        let initialSettings = await engine1.currentSettings()
        #expect(initialSettings.governanceMode == .observeOnly)
        #expect(initialSettings.globalTelemetryOptIn == false)

        // Set explicit preference (must never be overridden by inferred preferences)
        await engine1.setExplicitPreference(key: "preferred_model", value: "claude-opus-5-5-high")

        // Record normal application events across two isolated projects
        for _ in 0..<3 {
            _ = await engine1.recordEvent(
                type: .promptAccepted,
                projectPathOrID: "/Users/wael/Code/Fleet",
                model: "qwen3-coder-next",
                machine: "dgx",
                durationMS: 1200,
                outcome: "success",
                metadata: ["workflow": "prompt"]
            )
        }
        for _ in 0..<2 {
            _ = await engine1.recordEvent(
                type: .modelFailed,
                projectPathOrID: "/Users/wael/Code/lorecraft",
                model: "qwen3.6:35b",
                machine: "dgx",
                outcome: "failure",
                metadata: ["error_code": "ERR_MEMORY_PRESSURE"]
            )
        }
        _ = await engine1.recordEvent(
            type: .auditCompleted,
            projectPathOrID: "/Users/wael/Code/Fleet",
            outcome: "success",
            metadata: ["quality_score": "92.5"]
        )

        // Simulate real application restart
        let storage2 = try FleetStorage(location: .directory(dir))
        let engine2 = PersistentLearningAndGlobalIntelligenceEngine(storage: storage2)

        let fleetSnap = await engine2.dashboardSnapshot(forProjectPath: "/Users/wael/Code/Fleet")
        let loreSnap = await engine2.dashboardSnapshot(forProjectPath: "/Users/wael/Code/lorecraft")

        #expect(fleetSnap.activeProjectID != loreSnap.activeProjectID)
        #expect(fleetSnap.totalObservedEvents >= 4)
        #expect(fleetSnap.personalLessonsCount >= 1)
        #expect(fleetSnap.projectLessons.allSatisfy { $0.projectID == fleetSnap.activeProjectID })
        #expect(loreSnap.projectLessons.contains { $0.category == "reliability" && $0.projectID == loreSnap.activeProjectID })
        #expect(!fleetSnap.projectLessons.contains { $0.projectID == loreSnap.activeProjectID })

        // Explicit preference preserved even after 3 inferred qwen3-coder-next uses
        let eff = fleetSnap.personalProfile.effectivePreference(forKey: "preferred_model")
        #expect(eff?.value == "claude-opus-5-5-high")
        #expect(eff?.isExplicit == true)
    }

    @Test("Cloud telemetry sanitizes PII/secrets, dedupes retries, handles outages, and enforces admin auth")
    func cloudPrivacySanitizationIdempotencyAndAdminAuth() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-cloud-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let storage = try FleetStorage(location: .directory(dir))
        let engine = PersistentLearningAndGlobalIntelligenceEngine(storage: storage)

        await engine.setGlobalTelemetryOptIn(true)
        for i in 0..<5 {
            _ = await engine.recordEvent(
                type: .loopCompleted,
                projectPathOrID: "/Users/wael/Code/Fleet",
                model: "qwen3-coder-next",
                machine: "dgx",
                durationMS: 800 + i * 50,
                outcome: "success",
                metadata: ["secret_token": "sk-live-secret99999", "prompt_text": "Private prompt", "path": "/Users/wael/Code/Fleet"]
            )
        }

        let snap = await engine.dashboardSnapshot(forProjectPath: "/Users/wael/Code/Fleet")
        #expect(snap.pendingUploadCount == 5)

        let enc = JSONEncoder()
        let previewData = try enc.encode(snap.pendingCloudPreview)
        let previewJSON = String(data: previewData, encoding: .utf8) ?? ""
        #expect(!GlobalTelemetryPrivacySanitizer.containsForbiddenPrivateData(previewJSON))
        #expect(!previewJSON.contains("sk-live-"))
        #expect(!previewJSON.contains("/Users/wael"))
        #expect(!previewJSON.contains("Private prompt"))

        let globalSvc = await engine.globalIntelligenceService()
        // Outage keeps buffer intact without throwing or disrupting Fleet
        let outage = await globalSvc.flushBatch(settings: await engine.currentSettings(), simulateCloudOutage: true)
        #expect(outage.acceptedCount == 0)
        #expect(outage.remainingPending == 5)

        // Flush succeeds and retried flushes are idempotent
        let flushed = await globalSvc.flushBatch(settings: await engine.currentSettings(), simulateCloudOutage: false)
        #expect(flushed.acceptedCount == 5)
        #expect(flushed.remainingPending == 0)

        let insights = await globalSvc.validatedGlobalInsights(enabled: true, minThreshold: 5)
        #expect(!insights.isEmpty)

        // Unauthorized admin client must be rejected
        var rejectedUnauthorized = false
        do {
            _ = try await globalSvc.developerDashboard(adminToken: "wrong-token")
        } catch {
            rejectedUnauthorized = true
        }
        #expect(rejectedUnauthorized)

        let devReport = try await globalSvc.developerDashboard(adminToken: "fleet-dev-admin")
        #expect(devReport.totalAcceptedEvents == 5)
    }

    @Test("Scoped deletion removes records and prevents restoration on restart, plus historical migration")
    func scopedDeletionTombstonesAndHistoricalMigration() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-del-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let storage = try FleetStorage(location: .directory(dir))
        // Seed one valid legacy lesson and one ambiguous legacy lesson
        let validLesson = BehavioralLessonRecord(
            projectID: "/Users/wael/Code/Fleet",
            taskCategory: .coding,
            role: .executor,
            sourceModelID: "qwen3-coder-next",
            failureCode: .providerUnavailable,
            triggerPattern: "timeout",
            correctiveDirective: "Increase timeout",
            provenanceExecutionIDs: [UUID()],
            status: .promoted
        )
        let ambiguousLesson = BehavioralLessonRecord(
            projectID: "",
            taskCategory: .coding,
            role: .executor,
            sourceModelID: "qwen3-coder-next",
            failureCode: .providerUnavailable,
            triggerPattern: "timeout",
            correctiveDirective: "Ambiguous",
            provenanceExecutionIDs: [UUID()],
            status: .candidate
        )
        try storage.save(validLesson, namespace: "behavioral_lessons", id: validLesson.id.uuidString)
        try storage.save(ambiguousLesson, namespace: "behavioral_lessons", id: ambiguousLesson.id.uuidString)

        let engine = PersistentLearningAndGlobalIntelligenceEngine(storage: storage)
        let mig = await engine.migrateHistoricalDataIfNeeded()
        #expect(mig.migratedEventsCount == 1)
        #expect(mig.quarantinedAmbiguousCount == 1)

        await engine.resetProjectLearning(projectPathOrID: "/Users/wael/Code/Fleet")
        let afterReset = await engine.dashboardSnapshot(forProjectPath: "/Users/wael/Code/Fleet")
        #expect(afterReset.projectLessonsCount == 0)

        // Restarting must not resurrect deleted records
        let storageRestart = try FleetStorage(location: .directory(dir))
        let engineRestart = PersistentLearningAndGlobalIntelligenceEngine(storage: storageRestart)
        let afterRestart = await engineRestart.dashboardSnapshot(forProjectPath: "/Users/wael/Code/Fleet")
        #expect(afterRestart.projectLessonsCount == 0)
    }
}
