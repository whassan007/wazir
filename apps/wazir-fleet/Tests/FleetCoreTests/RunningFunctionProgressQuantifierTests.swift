import Foundation
import Testing
@testable import FleetCore

@Suite("Running function progress & time delay quantification")
struct RunningFunctionProgressQuantifierTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func exactFormat75Percent3Min() {
        let q = TaskProgressQuantification(percentComplete: 75, remainingMinutes: 3)
        #expect(q.percentComplete == 75)
        #expect(q.remainingMinutes == 3)
        #expect(q.formatted == "75%- 3Min")
        #expect(q.description == "75%- 3Min")
        #expect(RunningFunctionProgressQuantifier.format(percentComplete: 75, remainingMinutes: 3) == "75%- 3Min")
    }

    @Test func rateBasedQuantificationProduces75Percent3Min() {
        // 540s elapsed (9 min) at 75% => 3 min (180s) remaining
        let q = RunningFunctionProgressQuantifier.quantify(
            functionName: "pullWeights",
            explicitProgress: 0.75,
            elapsedSeconds: 540
        )
        #expect(q.percentComplete == 75)
        #expect(q.remainingMinutes == 3)
        #expect(Int(q.remainingSeconds.rounded()) == 180)
        #expect(q.confidence == .measured)
        #expect(q.formatted == "75%- 3Min")
    }

    @Test func unitBasedQuantificationProduces75Percent3Min() {
        let q = RunningFunctionProgressQuantifier.quantifyUnits(
            functionName: "processChunks",
            completedUnits: 750,
            totalUnits: 1000,
            elapsedSeconds: 540,
            unitName: "chunks"
        )
        #expect(q.percentComplete == 75)
        #expect(q.remainingMinutes == 3)
        #expect(q.formatted == "75%- 3Min")
        #expect(q.throughputLabel != nil)
    }

    @Test func indeterminateElapsedTimeQuantificationAndOvertimeAsymptote() {
        let at75 = RunningFunctionProgressQuantifier.quantify(
            functionName: "indeterminateTask",
            explicitProgress: nil,
            elapsedSeconds: 540,
            expectedDurationSeconds: 720
        )
        #expect(at75.percentComplete == 75)
        #expect(at75.remainingMinutes == 3)
        #expect(at75.confidence == .estimated)
        #expect(at75.formatted == "75%- 3Min")

        // Overtime should asymptotically approach 99% without prematurely hitting 100%
        let overtime = RunningFunctionProgressQuantifier.quantify(
            functionName: "indeterminateTask",
            explicitProgress: nil,
            elapsedSeconds: 1200,
            expectedDurationSeconds: 720
        )
        #expect(overtime.percentComplete > 75)
        #expect(overtime.percentComplete <= 99)
        #expect(overtime.remainingMinutes >= 1)
    }

    @Test func roundTripParsing() {
        let p1 = TaskProgressQuantification.parse("75%- 3Min")
        #expect(p1?.percentComplete == 75)
        #expect(p1?.remainingMinutes == 3)
        #expect(p1?.formatted == "75%- 3Min")

        let p2 = TaskProgressQuantification.parse("75% - 3Min")
        #expect(p2?.formatted == "75%- 3Min")

        let p3 = TaskProgressQuantification.parse("40%- 12Min")
        #expect(p3?.percentComplete == 40)
        #expect(p3?.remainingMinutes == 12)

        let p4 = TaskProgressQuantification.parse("90%- 30Sec")
        #expect(p4?.percentComplete == 90)
        #expect(Int((p4?.remainingSeconds ?? 0).rounded()) == 30)

        let p5 = TaskProgressQuantification.parse("100%- 0Min")
        #expect(p5?.percentComplete == 100)
        #expect(p5?.remainingMinutes == 0)
        #expect(p5?.formatted == "100%- 0Min")
    }

    @Test func tokenStreamQuantification() {
        let q = RunningFunctionProgressQuantifier.quantifyTokenStream(
            agentID: "w0",
            role: .executor,
            tokensGenerated: 1152,
            tokenBudget: 1536,
            elapsedSeconds: 540
        )
        #expect(q.percentComplete == 75)
        #expect(q.remainingMinutes == 3)
        #expect(q.formatted == "75%- 3Min")

        let plannerQ = RunningFunctionProgressQuantifier.quantifyTokenStream(
            agentID: "planner",
            role: .planner,
            tokensGenerated: 2048,
            tokenBudget: 4096,
            elapsedSeconds: 60
        )
        #expect(plannerQ.percentComplete == 50)
        #expect(plannerQ.remainingMinutes == 1)
    }

    @Test func operationAndStepQuantification() throws {
        let steps = [
            PlanStep(id: 0, hostID: "dgx", hostName: "DGX", runtime: .ollama, model: "qwen3", verb: .add, title: "Pull 0", detail: "", action: .ollamaPull(model: "qwen3"), baseURL: nil),
            PlanStep(id: 1, hostID: "jetson", hostName: "Jetson", runtime: .ollama, model: "qwen3", verb: .add, title: "Pull 1", detail: "", action: .ollamaPull(model: "qwen3"), baseURL: nil),
        ]
        let plan = ExecutionPlan(
            id: UUID(),
            input: "add model qwen3 on dgx, jetson",
            command: ModelCommand(verb: .add, models: ["qwen3"], target: .hosts(["dgx", "jetson"])),
            dryRun: false,
            steps: steps,
            warnings: [],
            estimatedBytes: nil,
            registryLookups: []
        )
        var op = OperationRecord(plan: plan, dryRun: false, startedAt: t0)
        try FleetReducer.apply(.stepStarted(0), to: &op, at: t0)
        try FleetReducer.apply(.stepProgress(0, 0.75, "75%"), to: &op, at: t0.addingTimeInterval(540))

        let step0Q = op.stepProgressQuantification(for: 0, now: t0.addingTimeInterval(540))
        #expect(step0Q?.formatted == "75%- 3Min")

        let opQ = op.progressQuantification(now: t0.addingTimeInterval(540))
        #expect(opQ.percentComplete > 0 && opQ.percentComplete < 100)
        #expect(opQ.remainingMinutes >= 3)
        // Preserve existing overallProgress contract
        #expect(op.overallProgress == 0.375)
    }

    @Test func dagCriticalPathQuantification() {
        let nodes = [
            DAGNodeProgressInput(id: "planner", wave: 0, isTerminal: true, isActive: false, progress: 1.0, elapsedSeconds: 30, expectedDurationSeconds: 30),
            DAGNodeProgressInput(id: "w0", wave: 1, isTerminal: false, isActive: true, progress: 0.75, elapsedSeconds: 540, expectedDurationSeconds: 720),
            DAGNodeProgressInput(id: "w1", wave: 1, isTerminal: false, isActive: true, progress: 0.80, elapsedSeconds: 240, expectedDurationSeconds: 300),
            DAGNodeProgressInput(id: "synth", wave: 2, isTerminal: false, isActive: false, progress: 0.0, elapsedSeconds: 0, expectedDurationSeconds: 120),
        ]
        let q = RunningFunctionProgressQuantifier.quantifyDAG(nodes: nodes)
        // Wave 1 max remaining = 180s (w0), Wave 2 max remaining = 120s (synth) => 300s = 5Min
        #expect(q.remainingMinutes == 5)
        #expect(q.percentComplete == 64)
        #expect(q.formatted == "64%- 5Min")
    }

    @Test func asyncFunctionMonitorEmitsLiveQuantification() async {
        actor Collector {
            var items: [TaskProgressQuantification] = []
            func append(_ q: TaskProgressQuantification) { items.append(q) }
            func all() -> [TaskProgressQuantification] { items }
        }
        let collector = Collector()

        let output = await RunningFunctionProgressQuantifier.monitor(
            functionName: "sampleAsyncWork",
            expectedDurationSeconds: 2.0,
            pollIntervalSeconds: 0.03,
            onUpdate: { q in
                Task { await collector.append(q) }
            }
        ) { reportProgress in
            reportProgress(0.25)
            try? await Task.sleep(nanoseconds: 50_000_000)
            reportProgress(0.75)
            try? await Task.sleep(nanoseconds: 50_000_000)
            return "done"
        }

        try? await Task.sleep(nanoseconds: 30_000_000)
        let updates = await collector.all()
        #expect(output == "done")
        #expect(!updates.isEmpty)
        #expect(updates.last?.formatted == "100%- 0Min")
    }

    @Test func controlPlaneMonitorSlashCommand() async {
        let runtime = ControlPlaneRuntime()
        let resp = await runtime.handleSlashCommand("/monitor progress=0.75 elapsed=540")
        #expect(resp.status == "ok")
        #expect(resp.command == "/monitor")
        #expect(resp.data["quantified"] == "75%- 3Min")
        #expect(resp.data["percentComplete"] == "75")
        #expect(resp.data["remainingMinutes"] == "3")
        #expect(resp.summary.contains("75%- 3Min"))
    }
}
