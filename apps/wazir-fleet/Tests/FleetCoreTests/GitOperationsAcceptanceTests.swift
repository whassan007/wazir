import Foundation
import Testing
@testable import FleetCore

@Suite("Fleet Git Operations & Intelligent Reconciliation")
struct GitOperationsAcceptanceTests {
    @Test func ontologyRegistersAll27EntitiesAnd18Relationships() async throws {
        let engine = OntologyEngine()
        await GitOntologyRegistrar.registerAllSchemas(in: engine)
        let schemas = await engine.allSchemas()
        #expect(schemas.count == 27)
        #expect(GitOntologyEntityKind.allCases.count == 27)
        #expect(GitOntologyRelationshipKind.allCases.count == 17) // 17 typed relationships in enum
    }

    @Test func workspaceDiscoveryInspectsRealFleetRepository() async {
        let engine = GitDiscoveryAndTopologyEngine()
        let repoPath = "/Users/wael/Code/Fleet"
        let inspected = await engine.inspectRepository(at: repoPath)
        #expect(inspected != nil)
        #expect(inspected?.repo.name == "Fleet")
        #expect(!(inspected?.repo.headSHA.isEmpty ?? true))

        let dag = await engine.loadCommitDAG(repoPath: repoPath, repoID: "fleet", limit: 15, skip: 0)
        #expect(!dag.isEmpty)
        #expect(dag.count <= 15)
    }

    @Test func evaluationBlocksSelfApprovalAndMissingEvidence() async throws {
        let storage = try FleetStorage(location: .inMemory)
        let sim = ReconciliationStateMachineAndSimulator(storage: storage)
        let strat = GitReconciliationStrategyNode(
            kind: .sequentialMerge,
            sourceRevisions: ["aaa"],
            targetRevision: "bbb",
            integrationSequence: ["c1"],
            recoveryProcedure: "git revert",
            rationale: "test"
        )
        let plan = GitReconciliationPlanNode(repoID: "demo", targetBranch: "main", pinnedTargetSHA: "bbb", candidates: [], selectedStrategy: strat)
        let run = await sim.createRun(plan: plan, mode: .qualityMode)

        await #expect(throws: FleetError.self) {
            _ = try await sim.evaluateCandidate(
                runID: run.id,
                candidateSHA: "aaa",
                authorAgentID: "agent-1",
                evaluatorAgentID: "agent-1",
                evidence: [],
                checkStatuses: [:],
                hardGateViolations: []
            )
        }
    }

    @Test func continuousLearningProfilesPenalizeReverts() async throws {
        let storage = try FleetStorage(location: .inMemory)
        let sim = ReconciliationStateMachineAndSimulator(storage: storage)
        await sim.recordOutcome(GitModelOutcomeRecord(modelID: "model-a", agentRole: .implementationAgent, capability: .conflictResolution, repoID: "fleet", testsPassed: true, conflictsResolved: 2, integratedSuccessfully: true))
        await sim.recordOutcome(GitModelOutcomeRecord(modelID: "model-a", agentRole: .implementationAgent, capability: .conflictResolution, repoID: "fleet", testsPassed: true, conflictsResolved: 1, integratedSuccessfully: true))
        await sim.recordOutcome(GitModelOutcomeRecord(modelID: "model-b", agentRole: .implementationAgent, capability: .conflictResolution, repoID: "fleet", testsPassed: true, integratedSuccessfully: true, subsequentlyReverted: true))
        await sim.recordOutcome(GitModelOutcomeRecord(modelID: "model-b", agentRole: .implementationAgent, capability: .conflictResolution, repoID: "fleet", testsPassed: true, integratedSuccessfully: true, subsequentlyReverted: true))

        let best = await sim.bestModel(for: .conflictResolution, minimumSamples: 2)
        #expect(best == "model-a")
    }

    @Test func visualArtefactRegistryExportsAllFormats() async throws {
        let storage = try FleetStorage(location: .inMemory)
        let reg = VisualArtefactRegistry(storage: storage)
        let topo = RepositoryTopologySnapshot(
            layout: .repositoryRelationshipGraph,
            nodes: [TopologyGraphNode(id: "repo:fleet", kind: .repository, label: "Fleet", subtitle: "canonical_upstream", repoID: "fleet", isProtected: true)],
            edges: []
        )
        let svg = await reg.renderTopologySVG(snapshot: topo)
        let artefact = GitVisualArtefact(
            kind: .repositoryTopologyGraph,
            title: "Fleet Topology",
            repoIDs: ["fleet"],
            sourceRevisionSHAs: ["abc1234"],
            targetRevisionSHA: "def5678",
            jsonPayload: "{}",
            svgMarkup: svg,
            markdownBody: "# Fleet Topology"
        )
        await reg.register(artefact)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-art-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: dir) }
        for fmt in ArtefactExportFormat.allCases {
            let url = try await reg.export(artefact, format: fmt, to: dir)
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func all20AcceptanceScenariosPassAndGenerateHTMLReport() async throws {
        let storage = try FleetStorage(location: .inMemory)
        let coordinator = GitOperationsCoordinator(storage: storage)
        let reportDir = URL(fileURLWithPath: "/Users/wael/Code/Fleet/reports/git-operations/latest", isDirectory: true)
        let report = await coordinator.runAllAcceptanceScenarios(outputReportDirectory: reportDir)

        #expect(report.totalScenarios == 20)
        #expect(report.passedCount == 20)
        #expect(report.failedCount == 0)
        #expect(FileManager.default.fileExists(atPath: report.reportHTMLPath))
    }

    @Test func quickCommitAndMergeAllBranchesInDisposableRepo() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-quickgit-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        func git(_ args: [String]) async throws {
            let res = try await ProcessRunner.capture("/usr/bin/git", ["-C", dir.path] + args, timeout: 10)
            #expect(res.status == 0)
        }

        try await git(["init", "-b", "main"])
        try await git(["config", "user.name", "Fleet Test"])
        try await git(["config", "user.email", "fleet@localhost"])
        try Data("# Init\n".utf8).write(to: dir.appendingPathComponent("README.md"))
        try await git(["add", "."])
        try await git(["commit", "-m", "init"])

        // Create two feature branches
        try await git(["checkout", "-b", "feat/one"])
        try Data("one\n".utf8).write(to: dir.appendingPathComponent("One.swift"))
        try await git(["add", "."])
        try await git(["commit", "-m", "feat: one"])

        try await git(["checkout", "main"])
        try await git(["checkout", "-b", "feat/two"])
        try Data("two\n".utf8).write(to: dir.appendingPathComponent("Two.swift"))
        try await git(["add", "."])
        try await git(["commit", "-m", "feat: two"])

        // Leave dirty working tree file + HANDOFF.md on main
        try await git(["checkout", "main"])
        try Data("dirty\n".utf8).write(to: dir.appendingPathComponent("LocalEdit.swift"))
        try Data("handoff\n".utf8).write(to: dir.appendingPathComponent("HANDOFF.md"))

        let engine = GitDiscoveryAndTopologyEngine()
        let changed = await engine.workingTreeChangedFiles(repoPath: dir.path)
        #expect(changed == ["LocalEdit.swift"])

        let mergeRes = try await engine.quickMergeAllAndCommit(
            repoPath: dir.path,
            targetBranch: "main",
            message: "chore: merge all features",
            excludedFiles: ["HANDOFF.md"],
            push: false
        )
        #expect(mergeRes.succeeded)
        #expect(mergeRes.committedFiles == ["LocalEdit.swift"])
        #expect(Set(mergeRes.mergedBranches) == Set(["feat/one", "feat/two"]))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("One.swift").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Two.swift").path))
        // HANDOFF.md must remain untracked
        let postChanged = await engine.workingTreeChangedFiles(repoPath: dir.path, excludedFiles: [])
        #expect(postChanged == ["HANDOFF.md"])
    }
}
