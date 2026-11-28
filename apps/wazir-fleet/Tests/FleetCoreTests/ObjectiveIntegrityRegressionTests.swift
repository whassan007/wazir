import Foundation
import Testing
@testable import FleetCore

// MARK: - Fixtures

enum IntegrityFixtures {
    static func makeRepo(_ name: String, files: [String: String]) async throws -> String {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fleet-integrity-\(UUID().uuidString.prefix(8))", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        for (rel, content) in files {
            let url = root.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: url, atomically: true, encoding: .utf8)
        }
        let git = "/usr/bin/git"
        _ = try await ProcessRunner.capture(git, ["-C", root.path, "init", "-q", "-b", "main"], timeout: 20)
        _ = try await ProcessRunner.capture(git, ["-C", root.path, "add", "-A"], timeout: 20)
        _ = try await ProcessRunner.capture(git, ["-C", root.path, "-c", "user.name=Fleet Test", "-c", "user.email=test@example.invalid",
                                                  "commit", "-q", "-m", "fixture"], timeout: 20)
        return root.path
    }

    static let lorecraftFiles: [String: String] = [
        "package.json": #"{"name":"lorecraft","scripts":{"test":"vitest run"},"devDependencies":{"vitest":"1.0.0","typescript":"5.4.0"}}"#,
        "tsconfig.json": "{}",
        "src/auth.ts": """
        export function checkToken(given: string, expected: string): boolean {
          // compares secrets with ==
          return given == expected
        }
        """,
        "src/util.ts": """
        export function clamp(v: number, lo: number, hi: number): number {
          return Math.min(hi, Math.max(lo, v))
        }
        """,
        "packages/core/src/index.ts": """
        export const VERSION = "1.0.0"
        export function questId(city: string, n: number) { return `${city}-${n}` }
        """,
    ]

    static let billingFiles: [String: String] = [
        "package.json": #"{"name":"billing"}"#,
        "packages/billing/src/invoice.ts": "export const invoice = (n: number) => n * 1.2\n",
    ]

    static func lorecraft() async throws -> String { try await makeRepo("lorecraft", files: lorecraftFiles) }

    static func critic(_ action: String, objective: String = "met", execution: String = "executed",
                       evidence: String = "sufficient", outstanding: [String] = [], remediation: [String] = [],
                       blocking: [String] = []) -> String {
        let o = outstanding.map { "\"\($0)\"" }.joined(separator: ",")
        let r = remediation.map { "\"\($0)\"" }.joined(separator: ",")
        let b = blocking.map { "\"\($0)\"" }.joined(separator: ",")
        return """
        ```json
        {"objective_status":"\(objective)","execution_status":"\(execution)","evidence_status":"\(evidence)",
         "project_context_valid":true,"acceptance_criteria_satisfied":[],"acceptance_criteria_outstanding":[\(o)],
         "verified_findings":[],"unsupported_claims":[],"blocking_conditions":[\(b)],"remediation":[\(r)],
         "next_action":"\(action)","evidence_references":[]}
        ```
        """
    }

    static func store() -> ObjectiveLoopStore {
        ObjectiveLoopStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("fleet-objective-store-\(UUID().uuidString)"))
    }
}

/// A deterministic stand-in for the model fleet. Records every dispatched stage.
actor ScriptedFleet {
    typealias Handler = @Sendable (ObjectiveStageRequest, Int) -> ObjectiveStageResult
    private let handler: Handler
    private(set) var requests: [ObjectiveStageRequest] = []
    private var counts: [ObjectiveStageRole: Int] = [:]

    init(_ handler: @escaping Handler) { self.handler = handler }

    func handle(_ r: ObjectiveStageRequest) -> ObjectiveStageResult {
        requests.append(r)
        let n = counts[r.role, default: 0]
        counts[r.role] = n + 1
        return handler(r, n)
    }

    func count(_ role: ObjectiveStageRole) -> Int { counts[role, default: 0] }
    var total: Int { requests.count }

    nonisolated var executor: ObjectiveStageExecutor { { [self] r in await self.handle(r) } }

    static func ok(_ text: String, tokens: Int = 100, model: String = "fixture-model") -> ObjectiveStageResult {
        .success(.init(text: text, tokens: tokens, worker: "fixture-host", model: model))
    }

    /// Workers and synthesizer echo `review`; the critic replies with `critic`.
    static func review(_ review: String, critic: String) -> ScriptedFleet {
        ScriptedFleet { r, _ in
            switch r.role {
            case .critic: return ok(critic, model: "critic-model")
            default: return ok(review)
            }
        }
    }
}

// MARK: - Regression scenarios (the Lorecraft incident and its variants)

@Suite("Objective integrity regressions")
struct ObjectiveIntegrityRegressionTests {
    static let reviewRequest = "Perform a code review of Lorecraft"
    static let solidityReview = """
    ## Security review
    The proxy contracts rely on OpenZeppelin's upgradeable proxy pattern. Governance uses a timelock controller and \
    ERC-20 voting tokens; check reentrancy guard coverage in the Solidity contracts.
    """
    static let groundedReview = """
    ## Findings
    - src/auth.ts:3 compares secrets with `==`, which is not constant-time; use a timing-safe comparison.
    - packages/core/src/index.ts:2 builds quest IDs without validating `n`.
    Reviewed: src/auth.ts, src/util.ts, packages/core/src/index.ts.
    """

    // 1
    @Test func codeReviewFromRootWorkingDirectoryIsBlockedBeforeAnyModelCall() async {
        let fleet = ScriptedFleet.review(Self.groundedReview, critic: IntegrityFixtures.critic("COMPLETE"))
        let r = await ObjectiveLoopRunner.run(.init(request: "Do a code review of the repository", requestedPath: "/"), executor: fleet.executor)
        #expect(r.outcome == .blocked)
        #expect(r.preflight?.violations.map(\.gate) == [.workingDirectoryIncorrect])
        #expect(await fleet.total == 0)
        #expect(r.finalDeliverable == nil)
    }

    // 2
    @Test func inaccessibleLorecraftIsBlockedNotReviewedTheoretically() async {
        let fleet = ScriptedFleet.review(Self.solidityReview, critic: IntegrityFixtures.critic("COMPLETE"))
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("gone-\(UUID().uuidString)/lorecraft").path
        let r = await ObjectiveLoopRunner.run(.init(request: Self.reviewRequest, requestedPath: "/", registeredProjects: [missing]),
                                              executor: fleet.executor)
        #expect(r.outcome == .blocked)
        #expect(r.preflight?.violations.first?.gate == .repositoryInaccessible)
        #expect(await fleet.total == 0)
        #expect(r.iterations.isEmpty)
    }

    // 3
    @Test func irrelevantSolidityReviewIsInvalidAndCriticApprovalIsMisclassification() async throws {
        let repo = try await IntegrityFixtures.lorecraft()
        let fleet = ScriptedFleet.review(Self.solidityReview, critic: IntegrityFixtures.critic("COMPLETE"))
        let r = await ObjectiveLoopRunner.run(.init(request: Self.reviewRequest, requestedPath: repo), executor: fleet.executor)
        #expect(r.outcome == .invalid)
        let it = try #require(r.latest)
        #expect(it.verification.unsupportedTechnologies == ["solidity"])
        #expect(it.criticMisclassified)
        #expect(r.finalDeliverable == nil)
        #expect(r.ledger.rejectedClaims.contains("openzeppelin") || r.ledger.rejectedClaims.contains("solidity"))
        #expect(!LearningEligibilityPolicy.isPositiveExample(outcome: r.outcome, verification: it.verification))
    }

    // 4
    @Test func criticApprovingATheoreticalReviewPlanDoesNotComplete() async throws {
        let repo = try await IntegrityFixtures.lorecraft()
        let plan = """
        Review plan
        Step 1: we will review the authentication module.
        Step 2: the review will cover utilities and next steps: write a report.
        """
        let fleet = ScriptedFleet.review(plan, critic: IntegrityFixtures.critic("COMPLETE"))
        let r = await ObjectiveLoopRunner.run(.init(request: Self.reviewRequest, requestedPath: repo), executor: fleet.executor)
        #expect(r.outcome == .failed)
        #expect(r.latest?.verification.violations.contains { $0.gate == .deliverableIsPlan } == true)
        #expect(r.latest?.criticMisclassified == true)
    }

    // 5
    @Test func requestedPathIsRecoveredFromFleetsRegisteredProjects() async throws {
        let repo = try await IntegrityFixtures.lorecraft()
        let fleet = ScriptedFleet.review(Self.groundedReview, critic: IntegrityFixtures.critic("COMPLETE"))
        let r = await ObjectiveLoopRunner.run(.init(request: Self.reviewRequest, requestedPath: "/", registeredProjects: [repo]),
                                              executor: fleet.executor)
        #expect(r.preflight?.recoveredFrom == "/")
        #expect(r.contract?.repositoryPath == repo)
        #expect(r.kind == .codeReview)
        let workerPrompt = await fleet.requests.filter { $0.role == .worker }.compactMap { $0.messages.last?.content }.joined()
        #expect(workerPrompt.contains("return given == expected"))
        #expect(r.outcome == .completed)

        // A worker that asks for the path instead of reviewing is a failure, not an answer.
        let asking = ScriptedFleet.review("Please provide the repository path so I can review it.", critic: IntegrityFixtures.critic("COMPLETE"))
        let r2 = await ObjectiveLoopRunner.run(.init(request: Self.reviewRequest, requestedPath: "/", registeredProjects: [repo]),
                                               executor: asking.executor)
        #expect(r2.outcome == .failed)
        #expect(r2.latest?.verification.violations.contains { $0.gate == .acknowledgedInability } == true)
    }

    // 6
    @Test func noChangesNeededCriticWithZeroEvidenceIsNotApproval() async throws {
        let text = "The draft contains no factual claims or technical errors that require correction. No changes are needed."
        #expect(CriticVerdictParser.parse(text).verdict == nil)

        let repo = try await IntegrityFixtures.lorecraft()
        let vague = "The codebase looks reasonable overall and follows common conventions."
        let fleet = ScriptedFleet.review(vague, critic: text)
        let r = await ObjectiveLoopRunner.run(.init(request: Self.reviewRequest, requestedPath: repo), executor: fleet.executor)
        #expect(r.outcome == .failed)
        #expect(r.latest?.verification.violations.contains { $0.gate == .noExecutionEvidence } == true)
        #expect(r.latest?.criticVerdict == nil)
        #expect(await fleet.count(.critic) == 2) // one bounded schema correction, then stop
    }

    // 7
    @Test func recurringUnsupportedAssumptionsAreRejectedAcrossRuns() async throws {
        let repo = try await IntegrityFixtures.lorecraft()
        let store = IntegrityFixtures.store()
        let fleet = ScriptedFleet.review(Self.solidityReview, critic: IntegrityFixtures.critic("CONTINUE"))
        let first = await ObjectiveLoopRunner.run(.init(request: Self.reviewRequest, requestedPath: repo), executor: fleet.executor, store: store)
        #expect(first.outcome == .invalid)
        let second = await ObjectiveLoopRunner.run(.init(request: Self.reviewRequest, requestedPath: repo), executor: fleet.executor, store: store)
        #expect(second.latest?.verification.violations.contains { $0.gate == .rejectedClaimRecurred } == true)
        let synthPrompt = await fleet.requests.last { $0.role == .synthesizer }?.messages.last?.content ?? ""
        #expect(synthPrompt.contains("Rejected claims"))
    }

    // 8
    @Test func staleReportFromAnotherProjectIsContamination() async throws {
        let repo = try await IntegrityFixtures.lorecraft()
        let billing = try await IntegrityFixtures.makeRepo("billing", files: IntegrityFixtures.billingFiles)
        let stale = "- packages/billing/src/invoice.ts:1 multiplies by a hard-coded VAT rate.\nReviewed src/auth.ts."
        let fleet = ScriptedFleet.review(stale, critic: IntegrityFixtures.critic("COMPLETE"))
        let r = await ObjectiveLoopRunner.run(.init(request: Self.reviewRequest, requestedPath: repo, registeredProjects: [repo, billing]),
                                              executor: fleet.executor)
        #expect(r.outcome == .invalid)
        #expect(r.latest?.verification.foreignProjectReferences == ["packages/billing/src/invoice.ts:1"])
        #expect(r.ledger.quarantinedCount > 0)
        #expect(r.ledger.authoritativeContext.allSatisfy { !$0.content.contains("invoice") })
    }

    // 9
    @Test func fabricatedCommandExecutionIsInvalid() async throws {
        let repo = try await IntegrityFixtures.lorecraft()
        let claim = Self.groundedReview + "\nI ran `npm test` and all 42 tests passed."
        let fleet = ScriptedFleet.review(claim, critic: IntegrityFixtures.critic("COMPLETE"))
        let r = await ObjectiveLoopRunner.run(.init(request: Self.reviewRequest, requestedPath: repo), executor: fleet.executor)
        #expect(r.outcome == .invalid)
        #expect(r.latest?.verification.violations.contains { $0.gate == .fabricatedExecution } == true)
    }

    // 10
    @Test func unavailableWorkersGoToBoundedRecoveryThenBlock() async throws {
        let repo = try await IntegrityFixtures.lorecraft()
        let fleet = ScriptedFleet { r, _ in r.role == .worker ? .workerUnavailable("host offline") : ScriptedFleet.ok("x") }
        let r = await ObjectiveLoopRunner.run(.init(request: Self.reviewRequest, requestedPath: repo, maxSubtasks: 2), executor: fleet.executor)
        #expect(r.outcome == .blocked)
        #expect(await fleet.count(.worker) == 4) // 2 workers × (dispatch + one recovery)
        #expect(await fleet.count(.critic) == 0) // no improvement loop for infrastructure failures
        #expect(r.iterations.isEmpty)
    }

    // 11
    @Test func repositoryAccessRecoveredWithinBound() async throws {
        let repo = try await IntegrityFixtures.lorecraft()
        let fleet = ScriptedFleet.review(Self.groundedReview, critic: IntegrityFixtures.critic("COMPLETE"))
        let hooks = ObjectiveRunHooks(recoverRepository: { _ in repo })
        let r = await ObjectiveLoopRunner.run(.init(request: "Do a code review of the repository", requestedPath: "/tmp/does-not-exist-\(UUID())"),
                                              executor: fleet.executor, hooks: hooks)
        #expect(r.recoveryAttempts == 1)
        #expect(r.outcome == .completed, "\(r.outcome.rawValue): \(r.reason)")

        let never = ObjectiveRunHooks(recoverRepository: { _ in "/tmp/still-missing-\(UUID())" })
        let r2 = await ObjectiveLoopRunner.run(.init(request: "Do a code review of the repository", requestedPath: "/tmp/nope-\(UUID())"),
                                               executor: fleet.executor, hooks: never)
        #expect(r2.recoveryAttempts == 1)
        #expect(r2.outcome == .blocked)
    }

    // 12
    @Test func realReviewProducesVerifiedFindings() async throws {
        let repo = try await IntegrityFixtures.lorecraft()
        let fleet = ScriptedFleet.review(Self.groundedReview, critic: IntegrityFixtures.critic("COMPLETE"))
        let store = IntegrityFixtures.store()
        let r = await ObjectiveLoopRunner.run(.init(request: Self.reviewRequest, requestedPath: repo), executor: fleet.executor, store: store)
        #expect(r.outcome == .completed)
        let v = try #require(r.latest?.verification)
        #expect(v.verifiedFindings.map(\.fingerprint).contains("src/auth.ts:3"))
        #expect(v.filesInspected == 3)
        #expect(LearningEligibilityPolicy.isPositiveExample(outcome: r.outcome, verification: v))
        #expect(r.latest?.metrics.evidenceCompleteness == 1.0)
        #expect(await store.routingHistory(projectKey: r.projectKey).byModel["fixture-model"]?.verifiedSuccesses == 1)
    }

    // 13
    @Test func justifiedZeroFindingsCompletes() async throws {
        let repo = try await IntegrityFixtures.lorecraft()
        let clean = "No defects found. I checked src/auth.ts, src/util.ts and packages/core/src/index.ts line by line."
        let fleet = ScriptedFleet.review(clean, critic: IntegrityFixtures.critic("COMPLETE"))
        let r = await ObjectiveLoopRunner.run(.init(request: Self.reviewRequest, requestedPath: repo), executor: fleet.executor)
        #expect(r.outcome == .completed)
        #expect(r.latest?.verification.justifiedZeroFindings == true)
    }

    // 14
    @Test func implementationLoopMakesMeasurableProgress() async throws {
        let repo = try await IntegrityFixtures.lorecraft()
        let fleet = ScriptedFleet { r, n in
            switch r.role {
            case .planner: return ScriptedFleet.ok(#"{"subtasks":[{"title":"Add retry","task":"Add retry() to src/util.ts"}]}"#)
            case .critic: return ScriptedFleet.ok(n == 0
                ? IntegrityFixtures.critic("CONTINUE", objective: "partially_met", execution: "partial", evidence: "insufficient",
                                           outstanding: ["tests_passed"], remediation: ["make the failing test pass"])
                : IntegrityFixtures.critic("COMPLETE"))
            default: return ScriptedFleet.ok("Added retry() to src/util.ts with exponential backoff.")
            }
        }
        let iteration = Counter()
        let hooks = ObjectiveRunHooks(collectExecutionEvidence: { _ in
            let i = await iteration.next()
            return (["src/util.ts"], [ToolExecutionEvidence(command: "npm test", exitCode: i == 0 ? 1 : 0, output: "1 test")])
        })
        let r = await ObjectiveLoopRunner.run(.init(request: "Implement a retry helper in src/util.ts", requestedPath: repo,
                                                    budget: .init(maxIterations: 3)), executor: fleet.executor, hooks: hooks)
        #expect(r.kind == .implementation)
        #expect(r.iterations.count == 2)
        #expect(r.iterations[1].measurableProgress)
        #expect(r.iterations[1].metrics.testsPassed == 1)
        #expect(r.outcome == .completed)
    }

    // 15
    @Test func loopStagnatesDespiteChangingWording() async throws {
        let wordings = ["Heat pumps are efficient in mild climates.", "In temperate regions heat pumps perform well.",
                        "Efficiency of heat pumps peaks where winters are mild.", "Mild winters favour heat pump efficiency.",
                        "Heat pump performance is best with gentle winters."]
        let fleet = ScriptedFleet { r, n in
            switch r.role {
            case .planner: return ScriptedFleet.ok(#"{"subtasks":[{"title":"Compare","task":"Compare heat pumps"}]}"#)
            case .critic: return ScriptedFleet.ok(IntegrityFixtures.critic("CONTINUE", objective: "partially_met", execution: "partial",
                                                                          evidence: "insufficient", remediation: ["add cost data"]))
            case .synthesizer: return ScriptedFleet.ok(wordings[min(n, wordings.count - 1)])
            case .worker: return ScriptedFleet.ok("Heat pumps cost more upfront.")
            }
        }
        let r = await ObjectiveLoopRunner.run(.init(request: "Compare heat pumps and gas boilers", requestedPath: "",
                                                    budget: .init(maxIterations: 5, maxNoProgressIterations: 2)), executor: fleet.executor)
        #expect(r.outcome == .stagnated)
        #expect(r.stopReason == .noMeasurableProgress)
        #expect(r.iterations.count == 3)
    }

    // 16
    @Test func executionBudgetExhaustionStopsTheLoop() async throws {
        let fleet = ScriptedFleet { r, _ in
            r.role == .critic
                ? ScriptedFleet.ok(IntegrityFixtures.critic("CONTINUE", objective: "partially_met", execution: "partial", evidence: "insufficient"), tokens: 500)
                : ScriptedFleet.ok(r.role == .planner ? #"{"subtasks":[{"title":"A","task":"a"}]}"# : "Answer text.", tokens: 500)
        }
        let r = await ObjectiveLoopRunner.run(.init(request: "Explain heat pumps", requestedPath: "",
                                                    budget: .init(maxIterations: 10, maxTokens: 1_000)), executor: fleet.executor)
        #expect(r.stopReason == .tokenBudgetExhausted)
        #expect(r.outcome == .blocked)
        #expect(r.iterations.count == 1)
    }

    // 17
    @Test func restartDuringActiveLoopMarksRunInterrupted() async throws {
        let repo = try await IntegrityFixtures.lorecraft()
        let store = IntegrityFixtures.store()
        let fleet = ScriptedFleet.review(Self.groundedReview, critic: IntegrityFixtures.critic("COMPLETE"))
        let restarted = Box()
        let hooks = ObjectiveRunHooks(approvePlan: { _ in
            // Simulate Fleet relaunching while this run is active: a fresh store instance on the same directory.
            let relaunched = ObjectiveLoopStore(directory: store.directory)
            await restarted.set(await relaunched.markInterruptedRuns())
            return false
        })
        _ = await ObjectiveLoopRunner.run(.init(request: Self.reviewRequest, requestedPath: repo), executor: fleet.executor, hooks: hooks, store: store)
        let interrupted = await restarted.value
        #expect(interrupted.count == 1)
        #expect(interrupted.first?.outcome == .interrupted)
        #expect(interrupted.first?.isActive == false)
    }

    // 18
    @Test func concurrentProjectsDoNotContaminateEachOther() async throws {
        let a = try await IntegrityFixtures.lorecraft()
        let b = try await IntegrityFixtures.makeRepo("billing", files: IntegrityFixtures.billingFiles)
        let store = IntegrityFixtures.store()
        let fleetA = ScriptedFleet.review(Self.groundedReview, critic: IntegrityFixtures.critic("COMPLETE"))
        let fleetB = ScriptedFleet.review("- packages/billing/src/invoice.ts:1 hard-codes the VAT rate.", critic: IntegrityFixtures.critic("COMPLETE"))
        async let ra = ObjectiveLoopRunner.run(.init(request: "Do a code review of the repository", requestedPath: a, registeredProjects: [a, b]),
                                               executor: fleetA.executor, store: store)
        async let rb = ObjectiveLoopRunner.run(.init(request: "Do a code review of the repository", requestedPath: b, registeredProjects: [a, b]),
                                               executor: fleetB.executor, store: store)
        let (x, y) = await (ra, rb)
        #expect(x.outcome == .completed)
        #expect(y.outcome == .completed)
        #expect(x.projectKey != y.projectKey)
        #expect(x.ledger.entries.allSatisfy { $0.projectID == x.projectKey })
        #expect(y.ledger.entries.allSatisfy { $0.projectID == y.projectKey })
        #expect(await store.runs(projectKey: x.projectKey).count == 1)
        #expect(await store.runs(projectKey: y.projectKey).count == 1)
        var ledger = x.ledger
        #expect(throws: FleetError.self) {
            try ledger.record("billing fact", provenance: .verifiedRepositoryFact, runID: "r", iteration: 0, projectID: y.projectKey)
        }
    }
}

// MARK: - Contract unit tests

@Suite("Critic contract & termination")
struct CriticContractTests {
    @Test func contradictoryCompleteIsRejected() {
        let s = IntegrityFixtures.critic("COMPLETE", objective: "partially_met")
        #expect(CriticVerdictParser.parse(s).invalidReason?.contains("contradictory") == true)
        let noEvidence = IntegrityFixtures.critic("COMPLETE", evidence: "absent")
        #expect(CriticVerdictParser.parse(noEvidence).verdict == nil)
    }

    @Test func stringListsAreNormalizedButContradictionsStillRejected() {
        let s = #"{"objective_status":"partially_met","execution_status":"partial","evidence_status":"insufficient","project_context_valid":true,"remediation":"inspect more files","next_action":"CONTINUE"}"#
        #expect(CriticVerdictParser.parse(s).verdict?.remediation == ["inspect more files"])
        let bad = #"{"objective_status":"met","execution_status":"executed","evidence_status":"sufficient","project_context_valid":true,"acceptance_criteria_outstanding":"tests","next_action":"COMPLETE"}"#
        #expect(CriticVerdictParser.parse(bad).verdict == nil)
    }

    @Test func fileListingsAreCoverageNotFindings() async throws {
        let repo = try await IntegrityFixtures.lorecraft()
        let listing = """
        Code review of lorecraft: No defects found.

        Files inspected:
        - `src/auth.ts`
        - `src/util.ts` (lines 1-3)
        - `packages/core/src/index.ts` (lines 1–2 shown, full file reviewed)
        """
        let fleet = ScriptedFleet.review(listing, critic: IntegrityFixtures.critic("COMPLETE"))
        let r = await ObjectiveLoopRunner.run(.init(request: "Do a code review of the repository", requestedPath: repo), executor: fleet.executor)
        #expect(r.latest?.verification.verifiedFindings.isEmpty == true)
        #expect(r.latest?.verification.justifiedZeroFindings == true)
    }

    @Test func unknownActionIsInvalid() {
        let s = IntegrityFixtures.critic("APPROVE")
        #expect(CriticVerdictParser.parse(s).verdict == nil)
    }

    @Test func validVerdictParsesFromFence() {
        #expect(CriticVerdictParser.parse(IntegrityFixtures.critic("CONTINUE", objective: "partially_met")).verdict?.nextAction == .continue)
    }

    @Test func criticCannotOverrideFailedGate() {
        let contract = ObjectiveContract(originalRequest: "review", kind: .codeReview, profile: nil)
        let v = DeliverableVerification(verdict: .failed, violations: [.init(.zeroFilesInspected, "none")], citedReferences: [],
                                        verifiedReferences: [], fabricatedReferences: [], foreignProjectReferences: [],
                                        unsupportedTechnologies: [], fabricatedExecutionClaims: [], acknowledgedInability: [],
                                        recurredRejectedClaims: [], filesInspected: 0, verifiedFindings: [], justifiedZeroFindings: false,
                                        criteriaSatisfied: [], criteriaOutstanding: [.sourceInspected])
        let d = CompletionAdjudicator.decide(contract: contract, verification: v, critic: CriticVerdictParser.parse(IntegrityFixtures.critic("COMPLETE")))
        #expect(d.outcome == .failed)
        #expect(d.criticMisclassified)
    }

    @Test func noManufacturedScoreWithoutEvidence() {
        let m = IterationMetrics(criteriaCompleted: 0, criteriaRemaining: 5, filesInspected: 0, verifiedFindings: 0, findingsResolved: 0,
                                 testsExecuted: 0, testsPassed: 0, testsFailed: 0, regressions: 0, fabricatedReferences: 0,
                                 unsupportedTechnologies: 0, objectiveComplete: false, tokensUsed: 10, durationSeconds: 1, blockers: [])
        #expect(m.evidenceCompleteness == nil)
    }

    @Test func contractIsBoundToRequestAndCommit() {
        let p = RepositoryProfile(path: "/x/lorecraft", name: "lorecraft", branch: "main", commit: "abc", trackedFileCount: 1,
                                  languages: [:], technologies: [], buildSystems: [], testCommands: [], topLevelEntries: [])
        let a = ObjectiveContract(originalRequest: "review", kind: .codeReview, profile: p)
        var q = p
        q.commit = "def"
        let b = ObjectiveContract(originalRequest: "review", kind: .codeReview, profile: q)
        #expect(a.fingerprint != b.fingerprint)
        #expect(a.promptHeader.contains("ORIGINAL OBJECTIVE"))
    }

    @Test func classifierKeepsReviewAsReview() {
        #expect(ObjectiveKindClassifier.classify("Perform a code review of Lorecraft") == .codeReview)
        #expect(ObjectiveKindClassifier.classify("Please review Lorecraft", mentionsRegisteredProject: true) == .codeReview)
        #expect(ObjectiveKindClassifier.classify("Implement a retry helper") == .implementation)
    }
}

actor Counter {
    private var n = 0
    func next() -> Int { defer { n += 1 }; return n }
}

actor Box {
    private(set) var value: [ObjectiveRunRecord] = []
    func set(_ v: [ObjectiveRunRecord]) { value = v }
}
