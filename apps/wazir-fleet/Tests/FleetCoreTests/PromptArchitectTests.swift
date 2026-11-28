import Foundation
import Testing
@testable import FleetCore

@Suite("Prompt Architect & Composer")
struct PromptArchitectTests {
    let engine = PromptArchitectEngine()

    @Test func buildMessagesIncludesProjectRepoContext() {
        let ctx = ProjectRepositoryContext(
            repoPath: "/Users/wael/Code/Fleet",
            gitBranch: "release/fleet-core-1.0.0-rc1",
            trackedFiles: ["Package.swift", "Sources/FleetCore/Config.swift"],
            dirtyHumanFiles: ["HANDOFF.md"],
            detectedBuildSystem: .swiftPackage
        )
        let msgs = engine.buildMessages(roughIdea: "Add caching layer", style: .featureImplementation, repoContext: ctx)
        #expect(msgs.count == 2)
        #expect(msgs[0].content.contains("Feature Implementation"))
        #expect(msgs[1].content.contains("/Users/wael/Code/Fleet"))
        #expect(msgs[1].content.contains("swiftPackage"))
        #expect(msgs[1].content.contains("HANDOFF.md"))
    }

    @Test func fallbackPromptSynthesizesStructuredGoal() {
        let out = engine.synthesizeStructuredFallbackPrompt(
            roughIdea: "Optimize scheduler",
            style: .optimizationLoop,
            repoContext: ProjectRepositoryContext(repoPath: "/Users/wael/Code/Fleet", gitBranch: "main")
        )
        #expect(out.contains("Optimize scheduler"))
        #expect(out.contains("Fleet"))
        #expect(out.contains("Optimization & Improvement Loop"))
    }

    @Test func codexIsRankedPrimaryPromptArchitectSource() {
        let local = PromptGeneratorSource.localModel(
            hostID: "macbook",
            hostName: "MacBook Pro",
            model: "qwen3-coder-next",
            runtime: .lmstudio,
            baseURL: URL(string: "http://127.0.0.1:1234")!,
            isLoaded: true
        )
        let agy = PromptGeneratorSource.cloudModel(
            providerID: "agy",
            providerName: "Gemini Antigravity",
            modelID: "gemini-4-argon-high",
            executablePath: "/Users/wael/.local/bin/agy"
        )
        let claude = PromptGeneratorSource.cloudModel(
            providerID: "claude",
            providerName: "Anthropic Claude",
            modelID: "claude-opus-5-5-high",
            executablePath: "/Users/wael/.local/bin/claude"
        )
        let codexSol = PromptGeneratorSource.cloudModel(
            providerID: "codex",
            providerName: "OpenAI Codex",
            modelID: "gpt-6.2-sol",
            executablePath: "/Users/wael/.local/bin/codex"
        )
        let codexAstra = PromptGeneratorSource.cloudModel(
            providerID: "codex",
            providerName: "OpenAI Codex",
            modelID: "gpt-6-astra",
            executablePath: "/Users/wael/.local/bin/codex"
        )

        let ranked = engine.rankSources([local, agy, claude, codexSol, codexAstra])
        #expect(ranked.first?.isCodex == true)
        #expect(ranked.first?.id == codexAstra.id)
        #expect(engine.selectPrimarySource(cloudSources: [agy, claude, codexSol, codexAstra], localSources: [local])?.id == codexAstra.id)
    }

    @Test func buildCodexArgumentsPassesModelAndReadOnlyEphemeralFlags() {
        let args = engine.buildCodexArguments(
            modelID: "gpt-6-astra",
            prompt: "Craft a clean engineering goal",
            repoPath: "/Users/wael/Code/Fleet"
        )
        #expect(args.contains("exec"))
        #expect(args.contains("--skip-git-repo-check"))
        #expect(args.contains("--ephemeral"))
        #expect(args.contains("-s"))
        #expect(args.contains("read-only"))
        #expect(args.contains("--color"))
        #expect(args.contains("never"))
        #expect(args.contains("-m"))
        #expect(args.contains("gpt-6-astra"))
        #expect(args.contains("-C"))
        #expect(args.contains("/Users/wael/Code/Fleet"))
        #expect(args.contains("-c"))
        #expect(args.contains("model_reasoning_effort=\"low\""))
        #expect(args.last == "Craft a clean engineering goal")
    }

    @Test func extractAcceptanceGatesParsesChecklistAndVerificationCommands() {
        let prompt = """
        # Feature Implementation: Improve Flow UI

        ## Acceptance Criteria
        - [ ] Satellites stop orbiting when a stage is done
        - [x] Unit tests pass via `swift test`
        - [ ] App bundle builds cleanly via `scripts/bundle.sh`
        """
        let gates = engine.extractAcceptanceGates(from: prompt)
        #expect(gates.count == 3)
        #expect(gates[0].title == "Satellites stop orbiting when a stage is done")
        #expect(gates[0].isAccepted == false)
        #expect(gates[1].isAccepted == true)
        #expect(gates[1].verificationCommand == "swift test")
        #expect(gates[2].verificationCommand == "scripts/bundle.sh")
    }

    @Test func extractAcceptanceGatesSynthesizesDefaultsWhenEmpty() {
        let ctx = ProjectRepositoryContext(repoPath: "/Users/wael/Code/Fleet", gitBranch: "main", detectedBuildSystem: .swiftPackage)
        let gates = engine.extractAcceptanceGates(from: "Simple prompt without checklist", repoContext: ctx)
        #expect(gates.count == 4)
        #expect(gates.contains { $0.verificationCommand == "swift test" })
    }

    @Test func estimateExecutionQuantifiesProgressAndWaves() {
        let active = engine.estimateExecution(
            for: "Build a new prompt studio",
            style: .engineeringGoal,
            activeProgress: 0.5,
            elapsedSeconds: 4.0,
            isCompleted: false
        )
        #expect(active.estimatedWaves == 3)
        #expect(active.estimatedSubtasks == 5)
        #expect(active.quantification.percentComplete == 50)
        #expect(active.estimatedDurationSeconds > 0)

        let done = engine.estimateExecution(
            for: "Build a new prompt studio",
            style: .conciseTask,
            activeProgress: 1.0,
            elapsedSeconds: 2.0,
            isCompleted: true
        )
        #expect(done.estimatedWaves == 2)
        #expect(done.estimatedSubtasks == 2)
        #expect(done.quantification.percentComplete == 100)
        #expect(done.quantification.remainingMinutes == 0)
    }

    @Test func fallbackPromptIncludesAcceptanceAndDurationBudget() {
        let out = engine.synthesizeStructuredFallbackPrompt(
            roughIdea: "Polish UX",
            style: .engineeringGoal,
            repoContext: ProjectRepositoryContext(repoPath: "/Users/wael/Code/Fleet", gitBranch: "main", detectedBuildSystem: .swiftPackage)
        )
        #expect(out.contains("## Implementation Waves"))
        #expect(out.contains("## Acceptance Criteria"))
        #expect(out.contains("## Verification & Duration Budget"))
        #expect(out.contains("swift test"))
    }

    @Test func duplicateGateTitlesReconcileWithoutCrashing() {
        let promptWithDupes = """
        ## Acceptance Criteria
        - [ ] Run automated tests via `swift test`
        - [ ] Run automated tests via `swift test`
        - [ ] Verify UI responsiveness
        ## Verification & Gates
        - [ ] Run automated tests via `swift test`
        """
        let extracted = engine.extractAcceptanceGates(from: promptWithDupes)
        #expect(extracted.count == 2)

        let incoming = [
            PromptAcceptanceGate(id: "gate-1", title: "Run automated tests", verificationCommand: "swift test"),
            PromptAcceptanceGate(id: "gate-2", title: "Run automated tests", verificationCommand: "swift test"),
        ]
        let existing = [
            PromptAcceptanceGate(id: extracted[0].canonicalID, title: "Run automated tests", verificationCommand: "swift test", isAccepted: true),
            PromptAcceptanceGate(id: "dup-extra", title: "Run automated tests", verificationCommand: "swift test", isAccepted: false),
        ]
        let res = engine.reconcileAcceptanceGates(incoming: incoming, existing: existing, projectID: "/Users/wael/Code/Fleet")
        #expect(res.gates.count == 1)
        #expect(res.gates[0].duplicateCount == 2)
        #expect(res.diagnostics.contains { $0.code == .acceptanceGateDuplicate })
        #expect(res.bannerMessages.contains("Duplicate acceptance criteria consolidated."))
    }

    @Test func conflictingDefinitionsWithSameCanonicalIDBlockApproval() {
        let g1 = PromptAcceptanceGate(id: "canon-tests", title: "Unit tests", verificationCommand: "swift test", isAccepted: true)
        let g2 = PromptAcceptanceGate(id: "canon-tests", title: "Unit tests", verificationCommand: "npm test", isAccepted: true)
        let res = engine.reconcileAcceptanceGates(incoming: [g1, g2], projectID: "/Users/wael/Code/Fleet")
        #expect(res.gates.count == 1)
        #expect(res.gates[0].status == .conflicting)
        #expect(res.gates[0].isAccepted == false)
        #expect(res.gates[0].conflictingDefinitions.count == 2)
        #expect(res.hasUnresolvedConflicts == true)
        #expect(res.allMandatoryGatesSatisfied == false)
        #expect(res.diagnostics.contains { $0.code == .acceptanceGateConflict && $0.requiresUserIntervention })
    }

    @Test func sameTitleWithDifferentRequirementsPreservesBoth() {
        let g1 = PromptAcceptanceGate(id: "gate-1", title: "Security Gate", verificationCommand: "swift test", requirementDetail: "Verify auth token validation")
        let g2 = PromptAcceptanceGate(id: "gate-2", title: "Security Gate", verificationCommand: "swift build", requirementDetail: "Verify sandbox isolation")
        let res = engine.reconcileAcceptanceGates(incoming: [g1, g2])
        #expect(res.gates.count == 2)
        #expect(res.hasUnresolvedConflicts == false)
    }

    @Test func emptyOrMalformedGateIDsAreQuarantinedSafely() {
        let emptyID = PromptAcceptanceGate(id: "   ", title: "Valid title")
        let emptyTitle = PromptAcceptanceGate(id: "gate-valid", title: "   ")
        let nullByteID = PromptAcceptanceGate(id: "bad\0id", title: "Null byte")
        let valid = PromptAcceptanceGate(id: "gate-1", title: "Clean gate", verificationCommand: "swift test")

        let res = engine.reconcileAcceptanceGates(incoming: [emptyID, emptyTitle, nullByteID, valid])
        #expect(res.gates.count == 1)
        #expect(res.quarantinedGates.count == 3)
        #expect(res.hasQuarantinedRecords == true)
        #expect(res.diagnostics.contains { $0.code == .invalidModelResponse })
    }

    @Test func failedMandatoryGateDuplicatedWithPassingResultNeverApproves() {
        let failed = PromptAcceptanceGate(
            id: "mandatory-build",
            title: "Release build",
            verificationCommand: "swift build -c release",
            isAccepted: false,
            isMandatory: true,
            status: .failed,
            evaluations: [AcceptanceGateEvaluationRecord(providerID: "claude", status: .failed, evidence: "exit 1")]
        )
        let passed = PromptAcceptanceGate(
            id: "mandatory-build",
            title: "Release build",
            verificationCommand: "swift build -c release",
            isAccepted: true,
            isMandatory: true,
            status: .passed,
            evaluations: [AcceptanceGateEvaluationRecord(providerID: "codex", status: .passed, evidence: "exit 0")]
        )
        let res1 = engine.reconcileAcceptanceGates(incoming: [failed, passed])
        let res2 = engine.reconcileAcceptanceGates(incoming: [passed, failed])
        #expect(res1.gates[0].status == .failed)
        #expect(res1.gates[0].isAccepted == false)
        #expect(res1.gates[0].blocksApproval == true)
        #expect(res1.gates[0].evaluations.count == 2)
        #expect(res2.gates[0].status == .failed)
        #expect(res2.gates[0].isAccepted == false)
    }

    @Test func unknownMandatoryGateBlocksApprovalUntilEvaluated() {
        let unknown = PromptAcceptanceGate(id: "mandatory-audit", title: "Audit", isAccepted: true, isMandatory: true, status: .unknown)
        let res = engine.reconcileAcceptanceGates(incoming: [unknown])
        #expect(res.gates[0].isAccepted == false)
        #expect(res.gates[0].blocksApproval == true)
        #expect(res.allMandatoryGatesSatisfied == false)
    }

    @Test func coordinatorRejectsStaleCancelledDuplicateAndCrossProjectCallbacks() async {
        let coord = PromptGenerationCoordinator()
        let gen1 = await coord.beginGeneration(projectPath: "/tmp/ProjectA")
        let gen2 = await coord.beginGeneration(projectPath: "/tmp/ProjectA")

        let staleDecision = await coord.validateCallback(generationID: gen1, projectPath: "/tmp/ProjectA", text: "stale")
        if case .rejectStale(let diag) = staleDecision {
            #expect(diag.code == .staleGenerationResponse)
        } else {
            Issue.record("Expected stale rejection for superseded generation")
        }

        let first = await coord.validateCallback(generationID: gen2, projectPath: "/tmp/ProjectA", text: "hello")
        #expect(first == .accept(text: "hello"))

        let dup = await coord.validateCallback(generationID: gen2, projectPath: "/tmp/ProjectA", text: "hello")
        #expect(dup == .ignoreDuplicate)

        await coord.switchProject(to: "/tmp/ProjectB")
        let crossProject = await coord.validateCallback(generationID: gen2, projectPath: "/tmp/ProjectA", text: "after switch")
        if case .rejectStale(let diag) = crossProject {
            #expect(diag.code == .staleGenerationResponse)
        } else {
            Issue.record("Expected stale rejection after project switch")
        }
    }

    @Test func sessionRecoveryRestoresInterruptedSessionSafely() {
        let storage = FleetStorage.inMemoryOrFallback()
        let store = PromptSessionRecoveryStore(storage: storage)
        let path = "/Users/wael/Code/Fleet"
        let gate = PromptAcceptanceGate(id: "g1", title: "Tests pass", verificationCommand: "swift test")
        let snap = PromptComposerSessionSnapshot(
            projectPath: path,
            generationID: UUID(),
            roughIdea: "Fix crash",
            generatedPrompt: "## Objective\nFix crash",
            acceptanceGates: [gate],
            wasInterruptedDuringGeneration: true,
            isAccepted: false
        )
        store.save(snap)

        let loaded = store.load(projectPath: path)
        #expect(loaded.snapshot?.roughIdea == "Fix crash")
        #expect(loaded.snapshot?.generatedPrompt == "## Objective\nFix crash")
        #expect(loaded.snapshot?.wasInterruptedDuringGeneration == false)
        #expect(loaded.diagnostic?.code == .sessionRecoveryRequired)
    }

    @Test func failureClassifierDoesNotPenalizeModelsForInternalOrGateConflicts() {
        let conflict = FailureClassifier.classify(taskID: "t1", errorMessage: "ACCEPTANCE_GATE_CONFLICT on gate-1")
        #expect(conflict.penalizeIntrinsicModelQuality == false)

        let dupKey = FailureClassifier.classify(taskID: "t2", errorMessage: "Fatal duplicate key in dictionary")
        #expect(dupKey.penalizeIntrinsicModelQuality == false)
    }

    @Test func largeGateCollectionAnd100CycleStressAndPermutationDeterminism() {
        // 500-gate stress test
        let largeInput = (0..<500).map { i in
            PromptAcceptanceGate(
                id: "gate-\(i % 250)",
                title: "Gate \(i % 250)",
                verificationCommand: "swift test --filter G\(i % 250)"
            )
        }
        let largeResult = engine.reconcileAcceptanceGates(incoming: largeInput)
        #expect(largeResult.gates.count == 250)

        // Randomized permutation & idempotency property check across 50 permutations
        let baseSet = [
            PromptAcceptanceGate(id: "g-a", title: "Build", verificationCommand: "swift build", isAccepted: true, status: .passed),
            PromptAcceptanceGate(id: "g-a", title: "Build", verificationCommand: "swift build", isAccepted: false, status: .failed),
            PromptAcceptanceGate(id: "g-b", title: "Lint", verificationCommand: "git diff --check", isAccepted: true, status: .passed),
            PromptAcceptanceGate(id: "g-c", title: "Conflict A", verificationCommand: "cmd1"),
            PromptAcceptanceGate(id: "g-c", title: "Conflict B", verificationCommand: "cmd2"),
        ]
        for _ in 0..<50 {
            let shuffled = baseSet.shuffled()
            let r1 = engine.reconcileAcceptanceGates(incoming: shuffled)
            let r2 = engine.reconcileAcceptanceGates(incoming: r1.gates)
            #expect(r1.gates.count == 3)
            #expect(r1.gates.first { $0.canonicalID == "g-a" }?.status == .failed)
            #expect(r1.gates.first { $0.canonicalID == "g-c" }?.status == .conflicting)
            #expect(r2.gates.map(\.status) == r1.gates.map(\.status))
        }

        // 100 mock-backed prompt generation & reconciliation cycles
        for cycle in 0..<100 {
            let prompt = engine.synthesizeStructuredFallbackPrompt(
                roughIdea: "Cycle \(cycle) validation",
                style: PromptTemplateStyle.allCases[cycle % PromptTemplateStyle.allCases.count],
                repoContext: ProjectRepositoryContext(repoPath: "/Users/wael/Code/Fleet", gitBranch: "main", detectedBuildSystem: .swiftPackage)
            )
            let gates = engine.extractAcceptanceGates(from: prompt)
            let reconciled = engine.reconcileAcceptanceGates(incoming: gates + gates, existing: gates)
            #expect(!reconciled.gates.isEmpty)
            #expect(reconciled.gates.count == gates.count)
        }
    }

    @Test func architectureAuditPromptIncludesAll28SectionsAndA01ToA16() {
        let auditEngine = ArchitectureAuditEngine()
        let ctx = ProjectRepositoryContext(
            repoPath: "/Users/wael/Code/Fleet",
            gitBranch: "main",
            trackedFiles: ["Package.swift", "Sources/Fleet/FleetStore.swift"],
            detectedBuildSystem: .swiftPackage
        )
        let prompt = auditEngine.generateAuditPrompt(projectPath: "/Users/wael/Code/Fleet", repoContext: ctx)
        #expect(prompt.contains("# /goal Fleet: Comprehensive Architecture Audit"))
        #expect(prompt.contains("## 1. Mission"))
        #expect(prompt.contains("## 3. Distributed Audit Organization"))
        #expect(prompt.contains("A01"))
        #expect(prompt.contains("A16"))
        #expect(prompt.contains("## 22. Architecture Scoring Framework"))
        #expect(prompt.contains("## 26. Required Deliverables"))
        #expect(prompt.contains("## 28. Final Executive Output"))

        let fallback = engine.synthesizeStructuredFallbackPrompt(
            roughIdea: "Audit",
            style: .architectureAudit,
            repoContext: ctx
        )
        #expect(fallback.contains("## 28. Final Executive Output"))
    }

    @Test func architectureAuditRunWritesAll34DeliverablesToDisk() {
        let auditEngine = ArchitectureAuditEngine()
        let ctx = ProjectRepositoryContext(
            repoPath: "/Users/wael/Code/Fleet",
            gitBranch: "main",
            trackedFiles: ["Package.swift"],
            detectedBuildSystem: .swiftPackage
        )
        let summary = auditEngine.runAudit(
            projectPath: "/Users/wael/Code/Fleet",
            repoContext: ctx,
            auditID: "audit-test-latest"
        )
        #expect(summary.domainScores.count == 14)
        #expect(summary.domainScores.reduce(0) { $0 + $1.weightPercent } == 100)
        #expect(summary.overallWeightedScore > 0)
        #expect(summary.findings.contains { $0.severity == "P0" })

        let expectedFiles = [
            "index.html", "executive-summary.md", "architecture-audit.md",
            "architecture-scorecard.json", "evidence-coverage.json",
            "findings.json", "findings.csv", "component-inventory.json",
            "capability-inventory.json", "dependency-graph.mmd",
            "current-architecture.mmd", "target-architecture.mmd",
            "deployment-architecture.mmd", "data-architecture.mmd",
            "state-ownership-matrix.csv", "execution-lifecycle.mmd",
            "failure-recovery-architecture.mmd", "learning-architecture.mmd",
            "security-threat-model.md", "fleet-wazir-reconciliation.md",
            "external-benchmarking.md", "architecture-subtraction-plan.md",
            "architectural-decision-records.md", "technical-debt-register.csv",
            "scalability-analysis.md", "test-evidence.json",
            "implementation-roadmap.md", "independent-review.md",
            "implementation-prompts/phase-0-stabilization.md",
            "implementation-prompts/phase-1-foundation.md",
            "implementation-prompts/phase-2-execution.md",
            "implementation-prompts/phase-3-learning.md",
            "implementation-prompts/phase-4-consolidation.md",
            "implementation-prompts/phase-5-scalability.md",
        ]
        #expect(expectedFiles.count == 34)
        let fm = FileManager.default
        for rel in expectedFiles {
            let p1 = URL(fileURLWithPath: summary.auditDirectoryPath).appendingPathComponent(rel).path
            let p2 = URL(fileURLWithPath: summary.latestDirectoryPath).appendingPathComponent(rel).path
            #expect(fm.fileExists(atPath: p1), "Missing audit deliverable: \(p1)")
            #expect(fm.fileExists(atPath: p2), "Missing latest deliverable: \(p2)")
        }
    }

    @Test("PromptSessionRecoveryStore.load deduplicates persisted acceptance gates without trapping")
    func recoveryStoreLoadDeduplicatesPersistedGates() {
        let store = PromptSessionRecoveryStore(storage: FleetStorage.inMemoryOrFallback())
        let projectPath = "/tmp/fleet-recovery-dedup-\(UUID().uuidString)"
        let dupA = PromptAcceptanceGate(id: "gate-dup", title: "Run tests", verificationCommand: "swift test")
        let dupB = PromptAcceptanceGate(id: "gate-dup", title: "Run tests", verificationCommand: "swift test")
        let snapshot = PromptComposerSessionSnapshot(
            projectPath: projectPath,
            generationID: UUID(),
            roughIdea: "Test recovery",
            generatedPrompt: "## Acceptance Criteria\n- [ ] Run tests (`swift test`)",
            acceptanceGates: [dupA, dupB],
            wasInterruptedDuringGeneration: false,
            isAccepted: false
        )
        store.save(snapshot)

        let loaded = store.load(projectPath: projectPath)
        #expect(loaded.snapshot != nil)
        #expect(loaded.snapshot?.acceptanceGates.count == 1)
        #expect(loaded.snapshot?.acceptanceGates.first?.duplicateCount == 2)
    }
}
