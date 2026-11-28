import FleetCore
import SwiftUI

/// Attach once to FleetApp's main-window ContentView, before `.environment(store)`.
/// Observing the persistent root (rather than FlowView) keeps recording results when the
/// operator changes destinations or interfaces. The snapshot observes both nested
/// @Observable runners; no timer, animation frame, or visible Flow canvas is required.
@MainActor
private struct MissionRunObserver: ViewModifier {
    @Environment(FleetStore.self) private var store
    @State private var observedRunID: UUID?
    @State private var liveWorkflowID: UUID?
    @State private var observedSimulation = false

    private struct Snapshot: Equatable {
        var missionID: UUID?
        var runID: UUID?
        var isRehearsal: Bool
        var awaitingStart: Bool
        var workflowID: UUID?
        var liveStage: LiveAgentRun.Stage
        var simulationRunning: Bool
        var simulationComplete: Bool
        var prompt: String
    }

    private var snapshot: Snapshot {
        let run = store.mission(id: store.activeMissionID)?.runs.last
        return Snapshot(
            missionID: store.activeMissionID,
            runID: run?.finishedAt == nil ? run?.id : nil,
            isRehearsal: run?.safetyMode == .rehearse,
            awaitingStart: store.triggerFlowRunOnAppear,
            workflowID: store.flowLive.workflowID,
            liveStage: store.flowLive.stage,
            simulationRunning: store.flowDemo.isRunning,
            simulationComplete: store.flowDemo.agent("result")?.node.status == .done,
            prompt: store.flowDemo.prompt
        )
    }

    func body(content: Content) -> some View {
        content.onChange(of: snapshot, initial: true) { previous, current in
            observe(previous: previous, current: current)
        }
    }

    private func observe(previous: Snapshot, current: Snapshot) {
        let isInitialObservation = previous == current && observedRunID == nil
        if observedRunID != current.runID {
            observedRunID = current.runID
            liveWorkflowID = nil
            observedSimulation = false
        }
        guard let missionID = current.missionID, current.runID != nil,
              !current.awaitingStart,
              let mission = store.mission(id: missionID) else { return }

        if current.isRehearsal {
            // A stopped demo can still hold the preceding mission's result. Arm only
            // after seeing this mission's simulation running, never from that result.
            if current.simulationRunning, current.prompt == store.activePromptText,
               !previous.simulationRunning || previous.awaitingStart || isInitialObservation {
                observedSimulation = true
            }
            guard observedSimulation, !current.simulationRunning else { return }
            finish(
                agents: store.flowDemo.agents,
                tokens: store.flowDemo.totalTokens,
                answer: current.simulationComplete
                    ? "Rehearsal complete. No changes were made and no requests were sent to models."
                    : nil,
                failure: current.simulationComplete ? nil : "The rehearsal stopped before it finished."
            )
            return
        }

        // FlowView starts a new workflow synchronously after consuming its start flag.
        // Matching that identity prevents an old `.finished` state from completing a
        // new mission, including a rerun with the same goal. An initial mount may adopt
        // an in-progress run, but never an unobserved, already-finished workflow.
        if liveWorkflowID == nil, let workflowID = current.workflowID,
           workflowID != previous.workflowID || (isInitialObservation &&
               (current.liveStage == .planning || current.liveStage == .review || current.liveStage == .running)) {
            liveWorkflowID = workflowID
        }
        guard let liveWorkflowID, liveWorkflowID == current.workflowID else { return }

        if current.liveStage == .review {
            if mission.status != .needsApproval {
                store.setMissionStatus(missionID, .needsApproval)
                MissionNotifier.shared.notify(missionTitle: mission.title, status: .needsApproval)
            }
        } else if current.liveStage == .finished {
            let answer = store.flowLive.finalAnswer
            let hasAnswer = answer?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            finish(
                agents: store.flowLive.agents,
                tokens: store.flowLive.totalTokens,
                answer: answer,
                failure: store.flowLive.problem ?? (hasAnswer ? nil : "The run ended without a result. Review it before trying again.")
            )
        } else if mission.status == .needsApproval {
            store.setMissionStatus(missionID, .running)
        }
    }

    private func finish(agents: [AgentSimulation.Agent], tokens: Int, answer: String?, failure: String?) {
        // This synchronous MainActor call clears activeMissionID before any other
        // observation can finish the run again. The persisted finishedAt guard above
        // also excludes completed records if the modifier is recreated.
        let workers = agents.compactMap(\.worker)
        store.finishActiveMissionRun(
            tokens: tokens,
            models: Array(Set(workers.map(\.model).filter { !$0.isEmpty })).sorted(),
            machines: Array(Set(workers.map(\.host).filter { !$0.isEmpty })).sorted(),
            answer: answer,
            failure: failure
        )
    }
}

extension View {
    @MainActor
    func missionRunObserver() -> some View {
        modifier(MissionRunObserver())
    }
}
