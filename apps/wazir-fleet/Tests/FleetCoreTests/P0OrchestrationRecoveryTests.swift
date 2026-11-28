import Foundation
import Testing
@testable import FleetCore

/// Regression fixtures for the P0 orchestration recovery incidents (A–H). Each test reproduces
/// the reported failure shape and asserts the deterministic fix.
@Suite("P0 Orchestration Recovery: Incidents A–H")
struct P0OrchestrationRecoveryTests {

    // MARK: Fixtures

    /// A disposable repository shaped like the Lorecraft layout the incidents were reported on:
    /// `apps/minecraft` and `apps/minecraft-java` are separate apps, tests live at the root,
    /// `playwright.config.ts` is at the root, and `packages/contracts` exists.
    private func makeLoreLikeRepo() throws -> URL {
        try makeRepo([
            "package.json": #"{"name":"lore","dependencies":{"zod":"^3.23.0","express":"^4.19.0"},"devDependencies":{"vitest":"^2.0.0","@playwright/test":"^1.48.0"}}"#,
            "playwright.config.ts": "export default {};\n",
            "apps/minecraft/src/index.ts": "export const minecraft = true;\n",
            "apps/minecraft-java/src/main/java/LoreBridge.java": "public class LoreBridge {}\n",
            "apps/web/src/LoreEngine.ts": "export class LoreEngine { run() {} }\n",
            "packages/contracts/src/index.ts": "export type Quest = { id: string };\n",
            "tests/web/app.test.ts": "test('ok', () => {});\n"
        ])
    }

    private func makeRepo(_ files: [String: String]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fleet-p0-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (rel, content) in files {
            let url = dir.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: url, atomically: true, encoding: .utf8)
        }
        for args in [["init", "-q", "-b", "main"], ["config", "user.email", "test@fleet.local"],
                     ["config", "user.name", "Fleet Test"], ["add", "."], ["commit", "-q", "-m", "seed"]] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = args
            p.currentDirectoryURL = dir
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
        }
        return dir
    }

    private func context(for inv: IntegrityRepositoryInventory, texts: [String]) async -> ClaimVerificationContext {
        await RepositoryClaimVerifier.buildContext(inventory: inv, texts: texts)
    }

    // MARK: Incident A — Gemini invocation conflict

    @Test("A: embedded-effort Gemini model never receives a conflicting --effort, and a CLI config error is not emptyResponse")
    func incidentA_geminiEffortConflict() throws {
        let args = CanonicalProviderInvocationBuilder.buildCLIArguments(
            providerID: "agy", modelID: "gemini-4-argon-high", prompt: "plan", requestedEffort: "medium"
        )
        #expect(!args.contains("--effort"))
        #expect(args.contains("gemini-4-argon-high"))
        try CanonicalProviderInvocationBuilder.validateArgumentVector(args, providerID: "agy")

        let diagnosis = FailureClassifier.classify(
            taskID: "planner",
            errorMessage: "Cloud CLI agy exited (1): invalid model configuration: effort conflicts with model"
        )
        #expect(diagnosis.code != .emptyResponse)
    }

    // MARK: Incident B — repeated incorrect assumptions across runs

    @Test("B: rejected claims persist, are injected into later prompts, and repeats are counted")
    func incidentB_correctionsPersistAcrossRuns() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let rejection = (kind: ClaimRejectionKind.contradictedFact, subjectKey: "fact:No Tailwind dependency discovered in repository manifests",
                         reason: "No Tailwind dependency discovered in repository manifests", claim: "The web app styles with Tailwind CSS")

        let first = ClaimCorrectionLedger(fileURL: file)
        let r1 = await first.record(projectID: "lorecraft", commit: "9ba2f894", runID: "run-1", rejections: [rejection])
        #expect(r1.newSubjects.count == 1)
        #expect(r1.repeatedSubjects.isEmpty)
        // Replaying the same run must not inflate counters.
        let replay = await first.record(projectID: "lorecraft", commit: "9ba2f894", runID: "run-1", rejections: [rejection])
        #expect(replay.newSubjects.isEmpty && replay.repeatedSubjects.isEmpty)

        // A new ledger instance (app relaunch) reads the persisted correction.
        let second = ClaimCorrectionLedger(fileURL: file)
        let block = await second.promptBlock(projectID: "lorecraft")
        #expect(block?.contains("Tailwind") == true)
        #expect(await second.promptBlock(projectID: "fleet") == nil)

        let r2 = await second.record(projectID: "lorecraft", commit: "9ba2f894", runID: "run-2", rejections: [rejection])
        #expect(r2.repeatedSubjects == [rejection.subjectKey])
        #expect(await second.activeCorrections(projectID: "lorecraft").first?.runCount == 2)

        // Once the claim becomes true it stops being injected.
        await second.resolve(projectID: "lorecraft", subjectKeysNowTrue: [rejection.subjectKey], commit: "abcdef12")
        #expect(await second.activeCorrections(projectID: "lorecraft").isEmpty)
    }

    @Test("B: a gate run with prior corrections reports the repeated subjects")
    func incidentB_gateFlagsRepeats() async throws {
        let repo = try makeLoreLikeRepo()
        defer { try? FileManager.default.removeItem(at: repo) }
        let inv = try await IntegrityRepositoryDiscoveryService.discover(at: repo.path)
        let output = "- `MinecraftJavaPlatformAdapter` in apps/minecraft-java/src/main/java/LoreBridge.java handles events"
        let prior = ClaimCorrectionEntry(
            projectID: inv.projectID, subjectKey: "symbol:MinecraftJavaPlatformAdapter", kind: .nonexistentSymbol,
            reason: "not found", exampleClaim: output, firstRejectedCommit: "9ba2f894", lastRejectedCommit: "9ba2f894",
            firstSeen: Date(), lastSeen: Date(), runCount: 1, resolvedAtCommit: nil
        )
        let ctx = await RepositoryClaimVerifier.buildContext(inventory: inv, texts: [output], priorRejections: [prior])
        let gate = PerWorkerEvidenceGate.evaluateWorkerOutput(agentID: "w0", subtaskTitle: "Minecraft", rawOutput: output,
                                                              inventory: inv, durationSeconds: 12, context: ctx)
        #expect(gate.repeatedPriorRejections == ["symbol:MinecraftJavaPlatformAdapter"])
        #expect(gate.verifiedFindings.isEmpty)
    }

    // MARK: Incident C — unsupported source references

    @Test("C: nonexistent classes and the apps/minecraft/java path are rejected; real ones pass")
    func incidentC_symbolsAndPaths() async throws {
        let repo = try makeLoreLikeRepo()
        defer { try? FileManager.default.removeItem(at: repo) }
        let inv = try await IntegrityRepositoryDiscoveryService.discover(at: repo.path)
        let lines = [
            "The MinecraftJavaPlatformAdapter bridges Java edition events.",
            "RobloxPlatformAdapter and DesktopPlatformAdapter share a base class.",
            "Java sources live under apps/minecraft/java/ and are untested.",
            "`LoreEngine` in apps/web/src/LoreEngine.ts runs the quest loop.",
            "Create a new MinecraftAgent class to wrap the bridge."
        ]
        let ctx = await context(for: inv, texts: lines)
        #expect(ctx.symbolLookupAvailable)
        #expect(ctx.existingSymbols.contains("LoreEngine"))

        let v0 = ClaimLineVerifier.verify(line: lines[0], inventory: inv, context: ctx)
        #expect(v0?.kind == .nonexistentSymbol)
        #expect(v0?.subjectKey == "symbol:MinecraftJavaPlatformAdapter")
        #expect(ClaimLineVerifier.verify(line: lines[1], inventory: inv, context: ctx)?.kind == .nonexistentSymbol)

        let v2 = ClaimLineVerifier.verify(line: lines[2], inventory: inv, context: ctx)
        #expect(v2?.kind == .nonexistentPath)
        #expect(v2?.reason.contains("apps/minecraft-java") == true)

        #expect(ClaimLineVerifier.verify(line: lines[3], inventory: inv, context: ctx) == nil)
        // Proposing to create a symbol is a design suggestion, not a false existence claim.
        #expect(ClaimLineVerifier.verify(line: lines[4], inventory: inv, context: ctx) == nil)
        // Prose with slashes that isn't a repository path is ignored.
        #expect(ClaimLineVerifier.verify(line: "Handle input/output and/or errors.", inventory: inv, context: ctx) == nil)
    }

    @Test("C: the evidence gate rejects fabricated symbols instead of marking the line verified")
    func incidentC_gateRejectsFabricatedSymbols() async throws {
        let repo = try makeLoreLikeRepo()
        defer { try? FileManager.default.removeItem(at: repo) }
        let inv = try await IntegrityRepositoryDiscoveryService.discover(at: repo.path)
        let output = """
        - MinecraftGenerator in apps/minecraft/src/index.ts emits chunks.
        - apps/web/src/LoreEngine.ts exports LoreEngine, which owns the quest loop.
        """
        let ctx = await context(for: inv, texts: [output])
        let gate = PerWorkerEvidenceGate.evaluateWorkerOutput(agentID: "w1", subtaskTitle: "Platforms", rawOutput: output,
                                                              inventory: inv, durationSeconds: 15, context: ctx)
        #expect(gate.rejectedFindings.contains { $0.subjectKey == "symbol:MinecraftGenerator" })
        #expect(gate.verifiedFindings.count == 1)
        #expect(gate.verifiedFindings.first?.file == "apps/web/src/LoreEngine.ts")
    }

    // MARK: Incident D — architectural expansion

    @Test("D: undeclared libraries and new packages are rejected; existing capabilities are named")
    func incidentD_architecturalRestraint() async throws {
        let repo = try makeLoreLikeRepo()
        defer { try? FileManager.default.removeItem(at: repo) }
        let inv = try await IntegrityRepositoryDiscoveryService.discover(at: repo.path)
        let ctx = await context(for: inv, texts: [])

        let joi = ClaimLineVerifier.verify(line: "Add Joi to validate request bodies.", inventory: inv, context: ctx)
        #expect(joi?.kind == .unsupportedExpansion)
        #expect(joi?.outcome == .rejected)
        #expect(joi?.reason.contains("Zod") == true)

        for line in ["Introduce Winston for structured logging.", "Use Knex for database access.",
                     "Add Helmet and express-rate-limit to the API.", "Adopt Socket.IO for live updates.",
                     "Create a new shared package for platform contracts.", "Introduce WebSocket infrastructure for presence."] {
            #expect(ClaimLineVerifier.verify(line: line, inventory: inv, context: ctx)?.kind == .unsupportedExpansion, "\(line)")
        }
        // Declared dependencies are not expansion.
        #expect(ClaimLineVerifier.verify(line: "Use Zod schemas for the quest payloads.", inventory: inv, context: ctx) == nil)
        #expect(ClaimLineVerifier.verify(line: "The API uses Express routers.", inventory: inv, context: ctx) == nil)

        // A requirement grounded in a real file downgrades to "needs verification" instead of rejection.
        let grounded = ClaimLineVerifier.verify(
            line: "apps/web/src/LoreEngine.ts has no rate limiting, so add express-rate-limit because the endpoint is exploitable.",
            inventory: inv, context: ctx)
        #expect(grounded?.outcome == .needsVerification)
    }

    // MARK: Incident E — progress and counter consistency

    @Test("E: learned/evaluated stages count as done, counters are run-scoped, and mismatches are detected")
    func incidentE_counters() {
        let learned = RunCounterSnapshot.Node(isTerminalSuccess: true, isActive: false, isFailed: false)
        let running = RunCounterSnapshot.Node(isTerminalSuccess: false, isActive: true, isFailed: false)
        let failed = RunCounterSnapshot.Node(isTerminalSuccess: false, isActive: false, isFailed: true)
        let snap = RunCounterSnapshot(runID: "run-a", nodes: [learned, learned, running, failed])
        #expect(snap.done == 2)
        #expect(snap.running == 1)
        #expect(snap.failed == 1)
        #expect(snap.inconsistencies(percentComplete: 60).isEmpty)
        #expect(!snap.inconsistencies(percentComplete: 100).isEmpty)

        let allDone = RunCounterSnapshot(runID: "run-b", nodes: Array(repeating: learned, count: 8))
        #expect(!allDone.inconsistencies(percentComplete: 13).isEmpty)

        let q = RunningFunctionProgressQuantifier.quantifyDAG(nodes: (0..<8).map {
            DAGNodeProgressInput(id: "n\($0)", wave: $0, isTerminal: true, isActive: false, progress: 1,
                                 elapsedSeconds: 10, expectedDurationSeconds: 30)
        })
        #expect(q.percentComplete == 100)
        #expect(allDone.inconsistencies(percentComplete: q.percentComplete).isEmpty)
    }

    // MARK: Incident F — stalled critic

    @Test("F: a silent batch CLI is not a stall; a silent HTTP stream or a dead CLI process is")
    func incidentF_watchdog() {
        let cli = ExecutionWatchdogSnapshot.evaluate(requestID: "critic", elapsedSeconds: 90, tokensGenerated: 0,
                                                     lastActivityAgeSeconds: 90, retryCount: 0, endpointReachable: true,
                                                     isBatchCLI: true, processAlive: true)
        #expect(!cli.isStalled)
        #expect(cli.state == .awaitingCLIResult)
        #expect(!cli.truthfulStatusLabel.lowercased().contains("recover"))

        let http = ExecutionWatchdogSnapshot.evaluate(requestID: "critic", elapsedSeconds: 90, tokensGenerated: 0,
                                                      lastActivityAgeSeconds: 90, retryCount: 0, endpointReachable: true)
        #expect(http.isStalled)

        let dead = ExecutionWatchdogSnapshot.evaluate(requestID: "critic", elapsedSeconds: 5, tokensGenerated: 0,
                                                      lastActivityAgeSeconds: 5, retryCount: 0, endpointReachable: true,
                                                      isBatchCLI: true, processAlive: false)
        #expect(dead.isStalled)

        var policy = WatchdogRecoveryPolicy()
        policy.maxExecutionDurationSeconds = 1200
        let long = ExecutionWatchdogSnapshot.evaluate(requestID: "critic", elapsedSeconds: 1300, tokensGenerated: 0,
                                                      lastActivityAgeSeconds: 1300, retryCount: 0, endpointReachable: true,
                                                      policy: policy, isBatchCLI: true, processAlive: true)
        #expect(long.isStalled)
    }

    // MARK: Incident G — duplicated reports

    @Test("G: an echoed draft plus its corrected copy publishes once; agent-marked worker echoes are dropped")
    func incidentG_duplicateCollapse() {
        let report = """
        # Review of quest service
        The quest service validates payloads with Zod and persists progress in SQLite. Tests cover the happy path only.

        ### Quest review (agent: w0)
        - [VERIFIED] w0-VER-1 `apps/web/src/LoreEngine.ts`: owns the loop

        # Review of quest service
        The quest service validates payloads with Zod and persists progress in SQLite. Tests cover the happy path only, and error paths need coverage.

        ## Next steps
        Add failure-path tests for quest persistence.
        """
        let out = ReportDuplicateCollapser.collapse(report)
        #expect(out.text.components(separatedBy: "# Review of quest service").count == 2)
        #expect(out.text.contains("error paths need coverage"))
        #expect(!out.text.contains("(agent: w0)"))
        #expect(out.text.contains("## Next steps"))
        #expect(out.removedSections == 2)

        let distinct = "## A\nThe planner splits work.\n\n## B\nThe critic checks the draft for gaps."
        #expect(ReportDuplicateCollapser.collapse(distinct).removedSections == 0)
    }

    @Test("G: the final-report filter removes refuted lines and says why, leaving code untouched")
    func incidentG_finalReportFilter() async throws {
        let repo = try makeLoreLikeRepo()
        defer { try? FileManager.default.removeItem(at: repo) }
        let inv = try await IntegrityRepositoryDiscoveryService.discover(at: repo.path)
        let answer = """
        ## Findings
        - LoreEngine in apps/web/src/LoreEngine.ts owns the quest loop.
        - NativePlatformAdapter wires the desktop shell.
        ```
        class NativePlatformAdapter {}
        ```
        """
        let ctx = await context(for: inv, texts: [answer])
        let filtered = FinalReportEvidenceFilter.filter(answer, inventory: inv, context: ctx)
        #expect(filtered.removed.count == 1)
        #expect(filtered.text.contains("## Removed by evidence gate"))
        #expect(filtered.text.contains("class NativePlatformAdapter {}"))
        #expect(filtered.text.contains("LoreEngine in apps/web"))
    }

    // MARK: Incident H — learning telemetry

    @Test("H: learning scores come from measured evidence, baselines from history, and nothing is a constant")
    func incidentH_learningTelemetry() async throws {
        let repo = try makeLoreLikeRepo()
        defer { try? FileManager.default.removeItem(at: repo) }
        let inv = try await IntegrityRepositoryDiscoveryService.discover(at: repo.path)
        let strongText = """
        - apps/web/src/LoreEngine.ts exports LoreEngine without error handling.
        - packages/contracts/src/index.ts defines Quest with only an id.
        """
        let weakText = """
        - MinecraftAgent in apps/minecraft/src/index.ts controls mobs.
        - packages/contracts/src/index.ts defines Quest.
        - Introduce Winston for logging.
        """
        let ctx = await context(for: inv, texts: [strongText, weakText])
        let strong = PerWorkerEvidenceGate.evaluateWorkerOutput(agentID: "w0", subtaskTitle: "Core", rawOutput: strongText,
                                                                inventory: inv, durationSeconds: 20, context: ctx)
        let weak = PerWorkerEvidenceGate.evaluateWorkerOutput(agentID: "w1", subtaskTitle: "Platforms", rawOutput: weakText,
                                                              inventory: inv, durationSeconds: 20, context: ctx)
        let m0 = OutcomeBasedWorkerLearningEvaluator.evaluate(agentID: "w0", modelID: "qwen", gateResult: strong, durationSeconds: 20,
                                                              estimatedCostUSD: nil, downstreamCorrectionsCount: 0, criticDetectedDefectsCount: 0)
        let m1 = OutcomeBasedWorkerLearningEvaluator.evaluate(agentID: "w1", modelID: "llama", gateResult: weak, durationSeconds: 20,
                                                              estimatedCostUSD: nil, downstreamCorrectionsCount: weak.rejectedFindings.count,
                                                              criticDetectedDefectsCount: 0)
        // Different evidence must give different scores (the incident showed identical 0.85 / 86% / +0.26 everywhere).
        #expect(m0.computedQualityScore > m1.computedQualityScore)
        #expect(m0.baselineDelta == nil)
        #expect(m0.costEfficiency == nil)
        #expect(abs(m0.sampleConfidence - Double(m0.claimsAssessed) / Double(m0.claimsAssessed + 3)) < 1e-9)
        #expect(m0.sampleConfidence != m1.sampleConfidence)

        let withHistory = OutcomeBasedWorkerLearningEvaluator.evaluate(
            agentID: "w0", modelID: "qwen", gateResult: strong, durationSeconds: 20, estimatedCostUSD: nil,
            downstreamCorrectionsCount: 0, criticDetectedDefectsCount: 0, historicalQualities: [0.4, 0.6]
        )
        #expect(abs((withHistory.baselineDelta ?? .nan) - (withHistory.computedQualityScore - 0.5)) < 1e-9)
        #expect(withHistory.baselineSampleCount == 2)

        let ledger = ClaimCorrectionLedger(fileURL: nil)
        await ledger.recordOutcome(WorkerOutcomeSample(projectID: "p", modelID: "qwen", role: "worker", quality: 0.7, runID: "r1"))
        await ledger.recordOutcome(WorkerOutcomeSample(projectID: "p", modelID: "qwen", role: "worker", quality: 0.5, runID: "r2"))
        #expect(await ledger.qualityHistory(projectID: "p", modelID: "qwen", role: "worker", excludingRunID: "r2") == [0.7])
    }

    // MARK: Discovery robustness

    @Test("Discovery fails loudly outside a git repository instead of returning an empty inventory")
    func discoveryFailsLoudly() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-nogit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        await #expect(throws: RepositoryDiscoveryError.self) {
            _ = try await IntegrityRepositoryDiscoveryService.discover(at: dir.path)
        }
    }

    // MARK: Real Lorecraft regression (read-only)

    static let lorecraftPath = NSHomeDirectory() + "/Code/lorecraft"

    @Test("Lorecraft: the reported symbols and the apps/minecraft/java path are refuted against the real repository",
          .enabled(if: FileManager.default.fileExists(atPath: P0OrchestrationRecoveryTests.lorecraftPath + "/.git")))
    func lorecraftRegression() async throws {
        let inv = try await IntegrityRepositoryDiscoveryService.discover(at: Self.lorecraftPath)
        let symbols = ["MinecraftJavaPlatformAdapter", "MinecraftJavaAgent", "RobloxPlatformAdapter", "DesktopPlatformAdapter",
                       "NativePlatformAdapter", "MinecraftPlatformAdapter", "MinecraftGenerator", "MinecraftAgent"]
        let lines = symbols.map { "The \($0) handles platform events." } + [
            "Java code lives in apps/minecraft/java/.",
            "Styles use Tailwind CSS utility classes."
        ]
        let ctx = await RepositoryClaimVerifier.buildContext(inventory: inv, texts: lines)
        #expect(ctx.symbolLookupAvailable)
        #expect(ctx.checkedSymbols.isSuperset(of: symbols))
        // At the reported commit none of these symbols exist; at least the lookup must have refuted some.
        #expect(ctx.existingSymbols.intersection(symbols).count < symbols.count)
        for (symbol, line) in zip(symbols, lines) where !ctx.existingSymbols.contains(symbol) {
            #expect(ClaimLineVerifier.verify(line: line, inventory: inv, context: ctx)?.kind == .nonexistentSymbol, "\(symbol)")
        }
        if inv.containsPath("apps/minecraft-java") && !inv.containsPath("apps/minecraft/java") {
            let v = ClaimLineVerifier.verify(line: lines[8], inventory: inv, context: ctx)
            #expect(v?.kind == .nonexistentPath)
        }
        let gate = PerWorkerEvidenceGate.evaluateWorkerOutput(agentID: "w0", subtaskTitle: "Styles", rawOutput: lines[9],
                                                              inventory: inv, durationSeconds: 10, context: ctx)
        if !inv.frameworks.contains("Tailwind") {
            #expect(gate.rejectedFindings.count == 1)
        }
    }
}
