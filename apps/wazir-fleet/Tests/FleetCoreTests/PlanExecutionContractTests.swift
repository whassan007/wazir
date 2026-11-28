import Foundation
import Testing
@testable import FleetCore

@Suite("Plan → execution contract")
struct PlanExecutionContractTests {
    static let fencedPlan = """
    ```json
    {"subtasks":[{"title":"Core contracts","task":"Edit packages/core/src/index.ts"},
                 {"title":"Platform","task":"Update packages/platform-contracts"}]}
    ```
    """

    @Test func fencedPlannerJSONIsADecompositionNotAnAnswer() {
        #expect(PlannerResponseContract.classify(Self.fencedPlan) == .taskDecomposition)
        #expect(PlannerResponseContract.finalAnswerViolation(Self.fencedPlan) != nil)
    }

    @Test func bareAndArrayPlansAreDecompositions() {
        #expect(PlannerResponseContract.classify(#"{"tasks":[{"name":"A","description":"do a"}]}"#) == .taskDecomposition)
        #expect(PlannerResponseContract.classify(#"[{"title":"A","task":"do a"},{"title":"B","task":"do b"}]"#) == .taskDecomposition)
        let dag = #"{"nodes":[{"id":"n1","title":"Plan","role":"planner"}],"edges":[]}"#
        #expect(PlannerResponseContract.classify(dag) == .taskDecomposition)
    }

    @Test func thinkingWrappedPlanIsStillADecomposition() {
        let reply = "<think>let me split this</think>\n" + Self.fencedPlan
        #expect(PlannerResponseContract.classify(reply) == .taskDecomposition)
    }

    @Test func proseAnswersAndOrdinaryJSONAreAnswers() {
        #expect(PlannerResponseContract.classify("Heat pumps cost more upfront but less to run.") == .answer)
        #expect(PlannerResponseContract.classify(#"{"temperature": 21, "unit": "C"}"#) == .answer)
        let longAnswer = String(repeating: "The fix moves parsing into FleetCore and adds tests. ", count: 20)
            + #"Example: {"subtasks":[{"title":"x","task":"y"}]}"#
        #expect(PlannerResponseContract.classify(longAnswer) == .answer)
        #expect(PlannerResponseContract.classify("   ") == .empty)
    }

    @Test func fencedJSONStillParsesIntoSubtasks() {
        let s = AgentPrompts.parseSubtasks(Self.fencedPlan, limit: 5)
        #expect(s.map(\.title) == ["Core contracts", "Platform"])
    }

    @Test func phaseMachineRejectsPlanningStraightToCompleted() {
        var m = OrchestrationPhaseMachine()
        #expect(throws: FleetError.self) { try m.transition(to: .completed) }
        #expect(m.phase == .planning)
    }

    @Test func phaseMachineCompletesOnlyAfterExecutionAndVerification() throws {
        var m = OrchestrationPhaseMachine()
        for p: OrchestrationPhase in [.validating, .replanning, .validating, .scheduling, .executing, .verifying, .critiquing, .completed] {
            try m.transition(to: p)
        }
        #expect(m.reachedCompletionLegitimately)
        #expect(throws: FleetError.self) { try m.transition(to: .executing) }
    }

    @Test func groundingFlagsInventedDirectoriesOnly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-grounding-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Sources/FleetCore"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let snap = RepositoryContextSnapshot(rootPath: root.path, branch: "main", commit: "abc1234",
                                             topLevelEntries: ["Sources/"], nestedDirectories: ["Sources/FleetCore/"])
        let text = """
        Edit packages/core/index.ts and packages/platform-contracts/src/a.ts.
        Add Sources/FleetCore/NewThing.swift. See https://github.com/org/repo and input/output handling.
        """
        let unknown = snap.ungroundedPaths(in: text)
        #expect(unknown.contains("packages/core/index.ts"))
        #expect(unknown.contains("packages/platform-contracts/src/a.ts"))
        #expect(!unknown.contains { $0.hasPrefix("Sources/") })
        #expect(!unknown.contains { $0.contains("github") || $0 == "input/output" })
    }

    @Test func repositoryContextIsInjectedIntoPlannerAndWorkerPrompts() {
        let snap = RepositoryContextSnapshot(rootPath: "/tmp/Fleet", branch: "main", commit: "abc1234",
                                             topLevelEntries: ["Sources/", "Tests/", "Package.swift"],
                                             nestedDirectories: ["Sources/FleetCore/"])
        let planner = AgentPrompts.planner(goal: "Fix the parser", maxSubtasks: 3, repository: snap)
        #expect(planner[0].content.contains("Sources/FleetCore/"))
        #expect(planner[0].content.contains("main @ abc1234"))
        let worker = AgentPrompts.worker(goal: "Fix", subtask: .init(title: "A", task: "a"), repository: snap)
        #expect(worker[0].content.contains(AgentPrompts.executionRule))
        #expect(AgentPrompts.planner(goal: "x", maxSubtasks: 3, repository: nil) == AgentPrompts.planner(goal: "x", maxSubtasks: 3))
        let sub = AgentPrompts.Subtask(title: "A", task: "a")
        #expect(AgentPrompts.worker(goal: "x", subtask: sub, repository: nil) == AgentPrompts.worker(goal: "x", subtask: sub))
    }

    @Test func verifierRefusesRawPlanAsCompletion() {
        let r = ExecutionModeVerifier.verify(mode: .planning, workspacePath: FileManager.default.temporaryDirectory.path,
                                             modelTextResponse: Self.fencedPlan, modifiedFiles: [], buildAndTestPassed: false)
        #expect(r.failure != nil)
        if case .planningComplete = r.status { Issue.record("raw planner JSON was accepted as planning complete") }
    }

    @Test func gatewayRefusesStubExecutionWhenNodeExecutorIsNil() async {
        let gw = MetaOrchestrationGateway()
        let planned = gw.proposePlan(taskID: "no-stub", goal: "Refactor parser")
        await #expect(throws: FleetError.self) {
            _ = try await gw.executeApprovedPlan(proposal: planned.proposal, nodeExecutor: nil)
        }
    }
}
