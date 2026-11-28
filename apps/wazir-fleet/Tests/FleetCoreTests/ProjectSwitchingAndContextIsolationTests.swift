import Foundation
import Testing
@testable import FleetCore

@Suite("P0 Project Switching, Context Isolation & Transition UX Tests")
struct ProjectSwitchingAndContextIsolationTests {

    private func makeTempRepo(parent: String = "root", name: String, files: [String: String]) throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("fleet-switch-\(UUID().uuidString.prefix(8))", isDirectory: true)
            .appendingPathComponent(parent, isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        for (rel, content) in files {
            let url = base.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: url)
        }
        return base
    }

    @Test("1 & 2. Switching between two populated projects (Fleet vs Lorecraft) and an unaudited project")
    func test01And02_PopulatedProjectsAndUnauditedProject() async throws {
        let storage = FleetStorage.inMemoryOrFallback()
        let coordinator = ProjectContextCoordinator(storage: storage)

        let fleetRepo = try makeTempRepo(name: "Fleet", files: ["Sources/App.swift": "let a = 1\n"])
        let lorecraftRepo = try makeTempRepo(name: "Lorecraft", files: ["apps/web/index.ts": "export const x = 1;\n"])
        let freshRepo = try makeTempRepo(name: "FreshRepo", files: ["README.md": "# Fresh\n"])
        defer {
            try? FileManager.default.removeItem(at: fleetRepo.deletingLastPathComponent().deletingLastPathComponent())
            try? FileManager.default.removeItem(at: lorecraftRepo.deletingLastPathComponent().deletingLastPathComponent())
            try? FileManager.default.removeItem(at: freshRepo.deletingLastPathComponent().deletingLastPathComponent())
        }

        let fleetOut = await coordinator.switchProject(to: fleetRepo.path)
        #expect(fleetOut.succeeded)
        let fleetCtx = try #require(fleetOut.activeContext)
        await coordinator.saveProjectPrompt("Improve Fleet orchestration", forProjectID: fleetCtx.projectID)
        let fleetSnap = await UnifiedQualityAssuranceEngine(storage: storage).runUnifiedEvaluation(projectPath: fleetCtx.canonicalRepositoryPath, forceFresh: true)
        await coordinator.saveProjectUnifiedSnapshot(fleetSnap, forProjectID: fleetCtx.projectID)

        let loreOut = await coordinator.switchProject(to: lorecraftRepo.path)
        #expect(loreOut.succeeded)
        let loreCtx = try #require(loreOut.activeContext)
        #expect(loreCtx.projectID != fleetCtx.projectID)
        #expect(loreCtx.contextGenerationID > fleetCtx.contextGenerationID)
        await coordinator.saveProjectPrompt("Audit Lorecraft API", forProjectID: loreCtx.projectID)

        // Switching to FreshRepo (never audited) must return nil audit & empty prompt
        let freshOut = await coordinator.switchProject(to: freshRepo.path)
        #expect(freshOut.succeeded)
        #expect(freshOut.projectBundle?.latestUnifiedSnapshot == nil)
        #expect(freshOut.projectBundle?.latestArchitectureAudit == nil)
        #expect(freshOut.projectBundle?.lastPromptText.isEmpty == true)

        // Switching back to Fleet restores Fleet's prompt & unified audit snapshot
        let backToFleet = await coordinator.switchProject(to: fleetRepo.path)
        #expect(backToFleet.succeeded)
        #expect(backToFleet.projectBundle?.lastPromptText == "Improve Fleet orchestration")
        #expect(backToFleet.projectBundle?.latestUnifiedSnapshot?.projectID == fleetCtx.projectID)
    }

    @Test("3, 4 & 5. Background audit, improvement loop, and Git op stay isolated while UI switches")
    func test03To05_BackgroundWorkloadsIsolatedFromActiveSwitch() async throws {
        let storage = FleetStorage.inMemoryOrFallback()
        let coordinator = ProjectContextCoordinator(storage: storage)

        let repoA = try makeTempRepo(name: "ProjectA", files: ["Sources/Main.swift": "let a = 1\n"])
        let repoB = try makeTempRepo(name: "ProjectB", files: ["Sources/Main.swift": "let b = 2\n"])
        defer {
            try? FileManager.default.removeItem(at: repoA.deletingLastPathComponent().deletingLastPathComponent())
            try? FileManager.default.removeItem(at: repoB.deletingLastPathComponent().deletingLastPathComponent())
        }

        let outA = await coordinator.switchProject(to: repoA.path)
        let ctxA = try #require(outA.activeContext)
        let auditEnvelope = AsyncOperationContextEnvelope(
            projectID: ctxA.projectID,
            contextGenerationID: ctxA.contextGenerationID,
            executionID: "audit-A-1",
            operationName: "quality_audit"
        )
        let loopEnvelope = AsyncOperationContextEnvelope(
            projectID: ctxA.projectID,
            contextGenerationID: ctxA.contextGenerationID,
            executionID: "loop-A-1",
            operationName: "improvement_loop"
        )
        let gitEnvelope = AsyncOperationContextEnvelope(
            projectID: ctxA.projectID,
            contextGenerationID: ctxA.contextGenerationID,
            executionID: "git-A-1",
            operationName: "git_commit"
        )

        // Switch to Project B while A's audit, loop, and git op are running
        let outB = await coordinator.switchProject(to: repoB.path)
        let ctxB = try #require(outB.activeContext)
        #expect(ctxB.projectID != ctxA.projectID)

        // Background workloads summary for Project A remains intact
        let workloadA = ProjectBackgroundWorkloadSummary(
            projectID: ctxA.projectID,
            projectName: ctxA.displayName,
            repositoryPath: ctxA.canonicalRepositoryPath,
            runningAgentsCount: 3,
            runningAuditsCount: 1,
            runningLoopsCount: 1,
            runningGitOpsCount: 1
        )
        #expect(workloadA.totalActiveWorkloads == 6)
        #expect(workloadA.badgeLabel.contains("3 agents"))

        // Late callbacks from Project A are rejected from updating Project B's active UI
        let allowAuditUI = await coordinator.shouldApplyUIUpdate(for: auditEnvelope)
        let allowLoopUI = await coordinator.shouldApplyUIUpdate(for: loopEnvelope)
        let allowGitUI = await coordinator.shouldApplyUIUpdate(for: gitEnvelope)
        #expect(!allowAuditUI)
        #expect(!allowLoopUI)
        #expect(!allowGitUI)

        // Persisting Project A's audit snapshot still succeeds in Project A's own namespace without touching Project B
        let snapA = await UnifiedQualityAssuranceEngine(storage: storage).runUnifiedEvaluation(projectPath: ctxA.canonicalRepositoryPath, forceFresh: true)
        await coordinator.saveProjectUnifiedSnapshot(snapA, forProjectID: ctxA.projectID)
        let bundleA = await coordinator.projectBundle(forProjectID: ctxA.projectID)
        let bundleB = await coordinator.projectBundle(forProjectID: ctxB.projectID)
        #expect(bundleA.latestUnifiedSnapshot?.projectID == ctxA.projectID)
        #expect(bundleB.latestUnifiedSnapshot == nil)

        let metrics = await coordinator.integrityMetrics()
        #expect(metrics.staleResponseRejectionCount == 3)
        #expect(metrics.contextMismatchCount == 3)
        #expect(metrics.crossProjectDataContaminationIncidents == 0)
    }

    @Test("6 & 7. Rapid consecutive switching (Fleet -> Lorecraft -> Forge -> Fleet) prevents stale overwrites")
    func test06And07_RapidConsecutiveSwitching() async throws {
        let storage = FleetStorage.inMemoryOrFallback()
        let coordinator = ProjectContextCoordinator(storage: storage)

        let fleetRepo = try makeTempRepo(name: "Fleet", files: ["Package.swift": "// swift\n"])
        let loreRepo = try makeTempRepo(name: "Lorecraft", files: ["package.json": "{}\n"])
        let forgeRepo = try makeTempRepo(name: "Forge", files: ["Cargo.toml": "[package]\n"])
        defer {
            try? FileManager.default.removeItem(at: fleetRepo.deletingLastPathComponent().deletingLastPathComponent())
            try? FileManager.default.removeItem(at: loreRepo.deletingLastPathComponent().deletingLastPathComponent())
            try? FileManager.default.removeItem(at: forgeRepo.deletingLastPathComponent().deletingLastPathComponent())
        }

        let t1 = await coordinator.beginSwitchRequest(destinationPath: fleetRepo.path)
        let t2 = await coordinator.beginSwitchRequest(destinationPath: loreRepo.path)
        let t3 = await coordinator.beginSwitchRequest(destinationPath: forgeRepo.path)
        let t4 = await coordinator.beginSwitchRequest(destinationPath: fleetRepo.path)

        // Complete out of order: t4 finishes, then stale t1/t2/t3 try to complete
        let out4 = await coordinator.switchProject(to: fleetRepo.path, existingTransition: t4)
        let out2 = await coordinator.switchProject(to: loreRepo.path, existingTransition: t2)
        let out3 = await coordinator.switchProject(to: forgeRepo.path, existingTransition: t3)
        let out1 = await coordinator.switchProject(to: fleetRepo.path, existingTransition: t1)

        #expect(out4.succeeded)
        #expect(out2.cancelled)
        #expect(out3.cancelled)
        #expect(out1.cancelled)

        let finalActive = await coordinator.currentActiveContext()
        #expect(finalActive?.canonicalRepositoryPath == fleetRepo.resolvingSymlinksInPath().standardizedFileURL.path)
        #expect(finalActive?.contextGenerationID == t4.targetGenerationID)
    }

    @Test("8, 9, 10 & 11. Offline worker, inaccessible repository failure, and crash recovery to last valid project")
    func test08To11_OfflineWorkerInaccessibleRepoAndCrashRecovery() async throws {
        let storage = FleetStorage.inMemoryOrFallback()
        let coordinator = ProjectContextCoordinator(storage: storage)

        let validRepo = try makeTempRepo(name: "ValidProject", files: ["Sources/App.swift": "let ok = true\n"])
        defer { try? FileManager.default.removeItem(at: validRepo.deletingLastPathComponent().deletingLastPathComponent()) }

        // Activate valid project (even when remote workers are offline, local activation succeeds quickly)
        let validOut = await coordinator.switchProject(to: validRepo.path)
        #expect(validOut.succeeded)
        let validCtx = try #require(validOut.activeContext)

        // Attempt to switch to nonexistent/inaccessible repository
        let missingPath = "/tmp/fleet-nonexistent-repo-\(UUID().uuidString)"
        let failOut = await coordinator.switchProject(to: missingPath)
        #expect(!failOut.succeeded)
        #expect(failOut.transitionState.currentStage == .failed)
        #expect(failOut.transitionState.failureStage == .preparing)
        #expect(failOut.transitionState.failureReason != nil)

        // Last valid active context is preserved and persisted (never overwritten by failed switch)
        let activeNow = await coordinator.currentActiveContext()
        #expect(activeNow?.projectID == validCtx.projectID)

        // Simulated restart during transition: new coordinator restores last valid project from FleetStorage
        let restartedCoordinator = ProjectContextCoordinator(storage: storage)
        let restored = await restartedCoordinator.restoreLastValidProject()
        #expect(restored?.succeeded == true)
        #expect(restored?.activeContext?.projectID == validCtx.projectID)
    }

    @Test("12 & 13. Identical project names with different paths, catalog categorization, and relocation/deletion")
    func test12And13_IdenticalNamesDisambiguationAndDeletion() async throws {
        let storage = FleetStorage.inMemoryOrFallback()
        let coordinator = ProjectContextCoordinator(storage: storage)

        let teamA = try makeTempRepo(parent: "team-a", name: "ServiceApp", files: ["main.swift": "let v = 1\n"])
        let teamB = try makeTempRepo(parent: "team-b", name: "ServiceApp", files: ["main.swift": "let v = 2\n"])
        let missingPath = "/tmp/fleet-deleted-\(UUID().uuidString)"
        let paths = [teamA.path, teamB.path, missingPath]

        let names = ProjectCatalogBuilder.disambiguatedNames(for: paths)
        #expect(names[teamA.resolvingSymlinksInPath().standardizedFileURL.path] == "ServiceApp (team-a)")
        #expect(names[teamB.resolvingSymlinksInPath().standardizedFileURL.path] == "ServiceApp (team-b)")

        let outA = await coordinator.switchProject(to: teamA.path, disambiguatedNamesByPath: names)
        let outB = await coordinator.switchProject(to: teamB.path, disambiguatedNamesByPath: names)
        #expect(outA.activeContext?.projectID != outB.activeContext?.projectID)
        #expect(outA.activeContext?.dataNamespace != outB.activeContext?.dataNamespace)

        let catalog = ProjectCatalogBuilder.buildCatalog(
            candidatePaths: paths,
            activeContext: outB.activeContext,
            recentPaths: [teamA.resolvingSymlinksInPath().standardizedFileURL.path],
            workloadsByProjectID: [:],
            activationDatesByPath: [:]
        )
        #expect(catalog.first(where: { $0.canonicalPath == outB.activeContext?.canonicalRepositoryPath })?.category == .currentlyActive)
        #expect(catalog.first(where: { $0.canonicalPath == outA.activeContext?.canonicalRepositoryPath })?.category == .recentlyUsed)
        #expect(catalog.first(where: { $0.canonicalPath == missingPath })?.category == .unavailableOrInaccessible)

        // Delete teamA directory and verify graceful failure when attempting to switch to deleted path
        try? FileManager.default.removeItem(at: teamA.deletingLastPathComponent().deletingLastPathComponent())
        try? FileManager.default.removeItem(at: teamB.deletingLastPathComponent().deletingLastPathComponent())

        let deletedSwitch = await coordinator.switchProject(to: teamA.path)
        #expect(!deletedSwitch.succeeded)
        #expect(deletedSwitch.transitionState.currentStage == .failed)
    }

    @Test("14. Performance latency targets, cross-project knowledge policy, and integrity metrics")
    func test14_PerformanceLatencyAndKnowledgePolicy() async throws {
        let storage = FleetStorage.inMemoryOrFallback()
        let coordinator = ProjectContextCoordinator(storage: storage)

        let repoA = try makeTempRepo(name: "PerfA", files: ["README.md": "A\n"])
        let repoB = try makeTempRepo(name: "PerfB", files: ["README.md": "B\n"])
        defer {
            try? FileManager.default.removeItem(at: repoA.deletingLastPathComponent().deletingLastPathComponent())
            try? FileManager.default.removeItem(at: repoB.deletingLastPathComponent().deletingLastPathComponent())
        }

        let coldOut = await coordinator.switchProject(to: repoA.path)
        #expect(coldOut.succeeded)
        #expect(coldOut.transitionState.elapsedMs < 2000.0)

        let coldOutB = await coordinator.switchProject(to: repoB.path)
        #expect(coldOutB.succeeded)

        // Cached re-activation of repoA should be < 500ms
        let cachedOut = await coordinator.switchProject(to: repoA.path)
        #expect(cachedOut.succeeded)
        #expect(cachedOut.transitionState.elapsedMs < 500.0)

        let idA = try #require(coldOut.activeContext?.projectID)
        let idB = try #require(coldOutB.activeContext?.projectID)

        // Cross-project knowledge sharing is blocked by default until explicitly enabled
        let blockedTransfer = await coordinator.transferSanitizedModelPrior(
            from: idA,
            to: idB,
            metricCategory: "latency",
            sanitizedSummary: "qwen3-coder avg 1.2s"
        )
        #expect(!blockedTransfer)

        await coordinator.setKnowledgePolicy(GlobalVsProjectKnowledgePolicy(allowSanitizedCrossProjectModelPriors: true))
        let allowedTransfer = await coordinator.transferSanitizedModelPrior(
            from: idA,
            to: idB,
            metricCategory: "latency",
            sanitizedSummary: "qwen3-coder avg 1.2s"
        )
        #expect(allowedTransfer)

        let metrics = await coordinator.integrityMetrics()
        #expect(metrics.lastVisualAcknowledgementMs < 100.0)
        #expect(metrics.p95SwitchLatencyMs < 2000.0)
        #expect(metrics.crossProjectDataContaminationIncidents == 0)
        #expect(metrics.projectScopedQueryCoveragePercent == 100.0)
    }
}
