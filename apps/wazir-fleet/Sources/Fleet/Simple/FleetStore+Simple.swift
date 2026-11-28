import FleetCore
import Foundation

/// Store API for the Simple interface. Simple views talk to the store only through this
/// surface (plus read-only existing state), so the Wired interface keeps working unchanged.
extension FleetStore {
    // MARK: Safety mode

    /// The single global safety mode, derived from the legacy switches.
    var safetyMode: SafetyMode {
        SafetyMode.derive(dryRunByDefault: config.dryRunByDefault,
                          autoRunByDefault: config.autoRunByDefault,
                          flowLiveMode: flowLiveMode)
    }

    var safetyModeIsInconsistent: Bool {
        SafetyMode.isInconsistent(dryRunByDefault: config.dryRunByDefault,
                                  autoRunByDefault: config.autoRunByDefault,
                                  flowLiveMode: flowLiveMode)
    }

    /// Sets plans, auto-run and Flow live mode together so they can never disagree.
    func setSafetyMode(_ mode: SafetyMode) {
        flowLiveMode = mode.flowLiveMode
        var next = config
        next.dryRunByDefault = mode.dryRunByDefault
        next.autoRunByDefault = mode.autoRunByDefault
        guard next.dryRunByDefault != config.dryRunByDefault || next.autoRunByDefault != config.autoRunByDefault else { return }
        do {
            try apply(config: next)
        } catch {
            commandMessage = CommandMessage(kind: .error, text: "Couldn't change safety mode: \((error as? FleetError)?.message ?? error.localizedDescription)")
        }
    }

    // MARK: Project

    var activeProjectName: String {
        let name = URL(fileURLWithPath: projectFolderPath).lastPathComponent
        return name.isEmpty ? "No project" : name
    }

    // MARK: Missions

    func reloadMissions() {
        missions = missionLedger.all
    }

    var missionsForActiveProject: [Mission] {
        missions.filter { $0.projectPath == projectFolderPath }
    }

    var missionsNeedingOperator: [Mission] {
        missions.filter { $0.status.needsOperator }
    }

    func mission(id: UUID?) -> Mission? {
        guard let id else { return nil }
        return missions.first { $0.id == id }
    }

    @discardableResult
    func createMission(goal: String, title: String? = nil, acceptanceCriteria: [String] = [], clientName: String? = nil) -> Mission {
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let mission = Mission(
            title: trimmedTitle.isEmpty ? Mission.suggestedTitle(for: goal) : trimmedTitle,
            goal: goal,
            acceptanceCriteria: acceptanceCriteria,
            projectPath: projectFolderPath,
            clientName: clientName,
            branch: selectedTargetBranch
        )
        let saved = missionLedger.upsert(mission)
        reloadMissions()
        selectedMissionID = saved.id
        return saved
    }

    func updateMission(_ mission: Mission) {
        missionLedger.upsert(mission)
        reloadMissions()
    }

    func setMissionStatus(_ id: UUID, _ status: Mission.Status, resultSummary: String? = nil) {
        guard var m = mission(id: id) else { return }
        m.status = status
        if let resultSummary { m.resultSummary = resultSummary }
        updateMission(m)
    }

    func deleteMission(_ id: UUID) {
        missionLedger.delete(id: id)
        if selectedMissionID == id { selectedMissionID = nil }
        reloadMissions()
    }

    /// Starts a mission by handing its goal to the existing Flow pipeline (which honours the
    /// current safety mode), and records a run.
    func startMission(_ id: UUID) {
        guard var m = mission(id: id) else { return }
        let run = Mission.RunRecord(safetyMode: safetyMode)
        m.runs.append(run)
        m.status = .running
        updateMission(m)
        activeMissionID = id
        activePromptText = m.goal
        triggerFlowRunOnAppear = true
        selectedMissionID = id
        simpleSelection = .missions
    }

    /// Called when the Flow run driving `activeMissionID` finishes.
    func finishActiveMissionRun(tokens: Int, models: [String], machines: [String], answer: String?, failure: String?) {
        guard let id = activeMissionID, var m = mission(id: id), var last = m.runs.popLast() else { return }
        last.finishedAt = Date()
        last.tokens = tokens
        last.modelsUsed = models
        last.machinesUsed = machines
        last.estimatedCostUSD = SpendEstimator.estimateCostUSD(tokens: tokens, models: models)
        last.outcomeSummary = answer.map { String($0.prefix(400)) }
        last.failureReason = failure
        m.runs.append(last)
        m.status = failure == nil ? .readyForReview : .needsDecision
        if let answer { m.resultSummary = answer }
        updateMission(m)
        activeMissionID = nil
        MissionNotifier.shared.notify(missionTitle: m.title, status: m.status)
    }
}
