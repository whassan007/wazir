import AppKit
import FleetCore
import SwiftUI

/// Missions destination ("What is my team working on?").
/// Two-pane layout without a nested `NavigationSplitView`:
/// - Left: searchable list of `store.missionsForActiveProject` grouped by status
///   (Needs you / Running / Drafts / Done), bound to `store.selectedMissionID`.
/// - Right: `MissionDetailView(missionID: store.selectedMissionID)`.
@MainActor
struct MissionsView: View {
    @Environment(FleetStore.self) private var store
    @State private var searchText: String = ""
    @State private var missionPendingDelete: Mission?

    private enum MissionGroup: String, CaseIterable, Identifiable {
        case needsYou = "Needs you"
        case running = "Running"
        case drafts = "Drafts"
        case done = "Done"

        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .needsYou: "bell.badge.fill"
            case .running: "circle.dotted.circle"
            case .drafts: "doc.text"
            case .done: "checkmark.circle"
            }
        }

        func contains(_ status: Mission.Status) -> Bool {
            switch self {
            case .needsYou:
                status.needsOperator
            case .running:
                status == .running
            case .drafts:
                status == .draft
            case .done:
                status == .accepted || status == .discarded
            }
        }
    }

    private var projectMissions: [Mission] {
        store.missionsForActiveProject
    }

    private var filteredMissions: [Mission] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return projectMissions }
        return projectMissions.filter { mission in
            mission.title.localizedCaseInsensitiveContains(query)
                || mission.goal.localizedCaseInsensitiveContains(query)
                || (mission.clientName?.localizedCaseInsensitiveContains(query) == true)
                || mission.status.title.localizedCaseInsensitiveContains(query)
                || (mission.resultSummary?.localizedCaseInsensitiveContains(query) == true)
        }
    }

    private func missions(in group: MissionGroup) -> [Mission] {
        filteredMissions.filter { group.contains($0.status) }
    }

    var body: some View {
        @Bindable var store = store
        Group {
            if projectMissions.isEmpty && store.mission(id: store.selectedMissionID) == nil {
                emptyProjectState
            } else {
                HSplitView {
                    missionListPane(selection: $store.selectedMissionID)
                        .frame(minWidth: 270, idealWidth: 310, maxWidth: 390, maxHeight: .infinity)

                    MissionDetailView(missionID: store.selectedMissionID)
                        .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .searchable(text: $searchText, prompt: "Search missions")
        .confirmationDialog(
            "Delete mission?",
            isPresented: Binding(
                get: { missionPendingDelete != nil },
                set: { if !$0 { missionPendingDelete = nil } }
            ),
            presenting: missionPendingDelete
        ) { mission in
            Button("Delete \"\(mission.title)\"", role: .destructive) {
                store.deleteMission(mission.id)
                missionPendingDelete = nil
            }
            Button("Cancel", role: .cancel) {
                missionPendingDelete = nil
            }
        } message: { mission in
            let runCount = mission.runs.count
            Text("This removes \"\(mission.title)\" and its \(runCount) recorded \(runCount == 1 ? "run" : "runs"). This cannot be undone.")
        }
        .onAppear {
            ensureValidSelection()
        }
        .onChange(of: store.projectFolderPath) { _, _ in
            ensureValidSelection()
        }
        .onChange(of: store.missions) { _, _ in
            ensureValidSelection()
        }
    }

    private func ensureValidSelection() {
        if let selected = store.selectedMissionID, store.mission(id: selected) != nil {
            return
        }
        store.selectedMissionID = projectMissions.first?.id
    }

    // MARK: - Empty State

    private var emptyProjectState: some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.l) {
            SimplePageHeader(
                title: "Missions",
                subtitle: "Give your team a goal, review the plan, and track every run in one place."
            ) {
                Button {
                    store.showNewMissionSheet = true
                } label: {
                    Label("New Mission", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel("New Mission")
            }

            Spacer()

            ContentUnavailableView {
                Label("No missions yet", systemImage: "target")
            } description: {
                Text("Start a mission for \(store.activeProjectName) to break down a goal, run it with your team, and review the result.")
                    .font(FleetTheme.Typography.content)
            } actions: {
                Button {
                    store.showNewMissionSheet = true
                } label: {
                    Label("New Mission", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel("New Mission")
            }
            .frame(maxWidth: .infinity)

            Spacer()
        }
        .padding(FleetTheme.Spacing.page)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Left List Pane

    private func missionListPane(selection: Binding<UUID?>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: FleetTheme.Spacing.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Missions")
                        .font(FleetTheme.Typography.sectionTitle)
                    Text("\(projectMissions.count) in \(store.activeProjectName)")
                        .font(FleetTheme.Typography.meta)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    store.showNewMissionSheet = true
                } label: {
                    Label("New Mission", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("New Mission")
            }
            .padding(.horizontal, FleetTheme.Spacing.m)
            .padding(.vertical, FleetTheme.Spacing.s)

            Divider()

            if projectMissions.isEmpty {
                ContentUnavailableView {
                    Label("No missions yet", systemImage: "target")
                } description: {
                    Text("No missions exist for \(store.activeProjectName) yet.")
                        .font(FleetTheme.Typography.content)
                } actions: {
                    Button("New Mission") {
                        store.showNewMissionSheet = true
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredMissions.isEmpty {
                ContentUnavailableView.search(text: searchText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: selection) {
                    ForEach(MissionGroup.allCases) { group in
                        let items = missions(in: group)
                        if !items.isEmpty {
                            Section {
                                ForEach(items) { mission in
                                    missionRow(for: mission)
                                        .tag(Optional(mission.id))
                                        .contextMenu {
                                            missionContextMenu(for: mission)
                                        }
                                }
                            } header: {
                                HStack(spacing: FleetTheme.Spacing.xs) {
                                    Label(group.rawValue, systemImage: group.systemImage)
                                        .font(FleetTheme.Typography.meta.weight(.semibold))
                                    Spacer()
                                    Text("\(items.count)")
                                        .font(FleetTheme.Typography.meta)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .background(.background)
    }

    private func missionRow(for mission: Mission) -> some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: FleetTheme.Spacing.s) {
                Text(mission.title)
                    .font(FleetTheme.Typography.cardTitle)
                    .lineLimit(1)
                Spacer(minLength: FleetTheme.Spacing.xs)
                StatusBadge(mission.status.title, status: mission.status.missionThemeStatus)
            }

            Text(mission.goal)
                .font(FleetTheme.Typography.content)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            HStack(spacing: FleetTheme.Spacing.xs) {
                if let client = mission.clientName?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !client.isEmpty {
                    Text(client)
                        .font(FleetTheme.Typography.meta.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("·")
                        .font(FleetTheme.Typography.meta)
                        .foregroundStyle(.tertiary)
                }
                Text(mission.updatedAt.formatted(.relative(presentation: .named)))
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)

                if mission.totalCostUSD > 0 {
                    Text("·")
                        .font(FleetTheme.Typography.meta)
                        .foregroundStyle(.tertiary)
                    Text(FleetFormat.usd(mission.totalCostUSD))
                        .font(FleetTheme.Typography.meta)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, FleetTheme.Spacing.xs)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(mission.title), \(mission.status.title)")
    }

    @ViewBuilder
    private func missionContextMenu(for mission: Mission) -> some View {
        Button {
            store.startMission(mission.id)
        } label: {
            Label("Start", systemImage: "play.fill")
        }
        .disabled(mission.status == .running)

        Button {
            store.createMission(
                goal: mission.goal,
                title: mission.title,
                acceptanceCriteria: mission.acceptanceCriteria,
                clientName: mission.clientName
            )
        } label: {
            Label("Duplicate", systemImage: "plus.square.on.square")
        }

        Divider()

        Button(role: .destructive) {
            missionPendingDelete = mission
        } label: {
            Label("Delete…", systemImage: "trash")
        }
    }
}

// MARK: - Mission Detail View

/// Right-hand detail pane for a selected mission: editable title and acceptance criteria,
/// status-driven primary action, embedded live Flow run, result summary, runs history table,
/// totals row, and a collapsed technical details disclosure.
@MainActor
struct MissionDetailView: View {
    var missionID: UUID?

    @Environment(FleetStore.self) private var store
    @State private var newCriterionText: String = ""
    @State private var showTechnicalDetails: Bool = false
    @State private var didCopyResult: Bool = false

    init(missionID: UUID?) {
        self.missionID = missionID
    }

    init(missionID: UUID) {
        self.missionID = missionID
    }

    private var mission: Mission? {
        store.mission(id: missionID)
    }

    var body: some View {
        if let mission {
            ScrollView {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.l) {
                    headerCard(for: mission)
                    goalAndCriteriaSection(for: mission)

                    if store.activeMissionID == mission.id {
                        liveRunSection(for: mission)
                    }

                    resultSection(for: mission)
                    runsHistorySection(for: mission)
                    technicalDetailsSection(for: mission)
                }
                .padding(FleetTheme.Spacing.page)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            emptySelectionView
        }
    }

    // MARK: - Empty Selection

    private var emptySelectionView: some View {
        ContentUnavailableView {
            Label(
                store.missionsForActiveProject.isEmpty ? "No missions yet" : "Select a mission",
                systemImage: "target"
            )
        } description: {
            Text(
                store.missionsForActiveProject.isEmpty
                    ? "Create your first mission to set a goal, review the plan, and run it with your team."
                    : "Choose a mission from the list on the left or create a new one."
            )
            .font(FleetTheme.Typography.content)
        } actions: {
            Button {
                store.showNewMissionSheet = true
            } label: {
                Label("New Mission", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel("New Mission")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Header Card (Title, Client, Status, Created Date, Primary Actions)

    private func headerCard(for mission: Mission) -> some View {
        FleetCard {
            VStack(alignment: .leading, spacing: FleetTheme.Spacing.m) {
                HStack(alignment: .center, spacing: FleetTheme.Spacing.s) {
                    StatusBadge(mission.status.title, status: mission.status.missionThemeStatus)

                    HStack(spacing: FleetTheme.Spacing.xs) {
                        Image(systemName: "person.crop.square")
                            .font(FleetTheme.Typography.meta)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        TextField("Add client name…", text: clientNameBinding(for: mission))
                            .textFieldStyle(.plain)
                            .font(FleetTheme.Typography.content.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 110, maxWidth: 220)
                            .accessibilityLabel("Client name")
                    }

                    Text("·")
                        .font(FleetTheme.Typography.meta)
                        .foregroundStyle(.tertiary)

                    Label(
                        "Created \(mission.createdAt.formatted(date: .abbreviated, time: .shortened))",
                        systemImage: "calendar"
                    )
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)

                    Spacer(minLength: FleetTheme.Spacing.m)

                    primaryActions(for: mission)
                }

                TextField("Mission title", text: titleBinding(for: mission))
                    .textFieldStyle(.plain)
                    .font(FleetTheme.Typography.sectionTitle)
                    .accessibilityLabel("Mission title")

                if mission.status == .needsDecision,
                   let failure = mission.runs.last?.failureReason?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !failure.isEmpty {
                    HStack(alignment: .top, spacing: FleetTheme.Spacing.s) {
                        Image(systemName: FleetTheme.Status.failure.systemImage)
                            .foregroundStyle(FleetTheme.Status.failure.color)
                            .accessibilityHidden(true)
                        Text(failure)
                            .font(FleetTheme.Typography.content)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                    }
                    .padding(FleetTheme.Spacing.s)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        FleetTheme.Status.failure.color.opacity(0.1),
                        in: RoundedRectangle(cornerRadius: FleetTheme.Radius.control)
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func primaryActions(for mission: Mission) -> some View {
        switch mission.status {
        case .draft, .needsDecision:
            Button {
                store.startMission(mission.id)
            } label: {
                Label("Start", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel("Start mission \(mission.title)")

        case .readyForReview:
            HStack(spacing: FleetTheme.Spacing.s) {
                Button {
                    store.setMissionStatus(mission.id, .accepted)
                } label: {
                    Label("Accept", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(FleetTheme.Status.ok.color)
                .accessibilityLabel("Accept mission result")

                Button {
                    store.setMissionStatus(mission.id, .discarded)
                } label: {
                    Label("Discard", systemImage: "xmark.circle")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Discard mission result")

                Button {
                    store.startMission(mission.id)
                } label: {
                    Label("Run again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Run mission again")
            }

        case .running:
            Button(role: .destructive) {
                stopMission(mission)
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(FleetTheme.Status.failure.color)
            .accessibilityLabel("Stop running mission")

        case .needsApproval:
            HStack(spacing: FleetTheme.Spacing.s) {
                if store.activeMissionID == mission.id && store.flowLive.stage == .review {
                    Button {
                        store.flowLive.approve()
                        store.setMissionStatus(mission.id, .running)
                    } label: {
                        Label("Approve Plan", systemImage: "checkmark.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("Approve mission plan")

                    Button(role: .destructive) {
                        stopMission(mission)
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Stop mission")
                } else {
                    Button {
                        store.startMission(mission.id)
                    } label: {
                        Label("Start", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("Start mission \(mission.title)")
                }
            }

        case .accepted, .discarded:
            Button {
                store.startMission(mission.id)
            } label: {
                Label("Run again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Run mission again")
        }
    }

    private func stopMission(_ mission: Mission) {
        store.flowLive.stop()
        store.flowDemo.stop()
        if store.activeMissionID == mission.id {
            store.activeMissionID = nil
        }
        if var latest = store.mission(id: mission.id),
           var lastRun = latest.runs.popLast(),
           lastRun.finishedAt == nil {
            lastRun.finishedAt = Date()
            if lastRun.failureReason == nil {
                lastRun.failureReason = "Stopped by operator."
            }
            latest.runs.append(lastRun)
            store.updateMission(latest)
        }
        store.setMissionStatus(mission.id, .needsDecision)
    }

    // MARK: - Goal & Acceptance Criteria

    private func goalAndCriteriaSection(for mission: Mission) -> some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.m) {
            FleetCard {
                Text("Goal")
                    .font(FleetTheme.Typography.cardTitle)

                Text(mission.goal)
                    .font(FleetTheme.Typography.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .contain)

            FleetCard {
                HStack(alignment: .firstTextBaseline) {
                    Text("Acceptance criteria")
                        .font(FleetTheme.Typography.cardTitle)
                    Spacer()
                    Text("\(mission.acceptanceCriteria.count) \(mission.acceptanceCriteria.count == 1 ? "check" : "checks")")
                        .font(FleetTheme.Typography.meta)
                        .foregroundStyle(.secondary)
                }

                if mission.acceptanceCriteria.isEmpty {
                    Text("No acceptance criteria added yet. Add checks below so your team knows what done looks like.")
                        .font(FleetTheme.Typography.content)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
                        ForEach(Array(mission.acceptanceCriteria.enumerated()), id: \.offset) { index, item in
                            HStack(spacing: FleetTheme.Spacing.s) {
                                Image(systemName: mission.status == .accepted ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(mission.status == .accepted ? FleetTheme.Status.ok.color : .secondary)
                                    .accessibilityHidden(true)

                                TextField(
                                    "Acceptance criterion",
                                    text: criterionBinding(for: mission, at: index)
                                )
                                .textFieldStyle(.roundedBorder)
                                .font(FleetTheme.Typography.content)
                                .accessibilityLabel("Acceptance criterion \(index + 1)")

                                Button(role: .destructive) {
                                    removeCriterion(from: mission, at: index)
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Remove criterion")
                                .accessibilityLabel("Remove criterion \(item)")
                            }
                        }
                    }
                }

                HStack(spacing: FleetTheme.Spacing.s) {
                    TextField("Add an acceptance criterion…", text: $newCriterionText)
                        .textFieldStyle(.roundedBorder)
                        .font(FleetTheme.Typography.content)
                        .onSubmit {
                            addCriterion(to: mission)
                        }
                        .accessibilityLabel("New acceptance criterion")

                    Button {
                        addCriterion(to: mission)
                    } label: {
                        Label("Add", systemImage: "plus")
                            .font(FleetTheme.Typography.content)
                    }
                    .disabled(newCriterionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Add acceptance criterion")
                }
                .padding(.top, FleetTheme.Spacing.xs)
            }
            .accessibilityElement(children: .contain)
        }
    }

    // MARK: - Live Run Section (Embedded FlowView)

    private func liveRunSection(for mission: Mission) -> some View {
        FleetCard {
            HStack(alignment: .center, spacing: FleetTheme.Spacing.s) {
                Text("Live run")
                    .font(FleetTheme.Typography.cardTitle)
                StatusBadge(
                    store.safetyMode.title,
                    status: store.safetyMode.themeStatus,
                    systemImage: store.safetyMode.systemImage
                )
                Spacer()
                if mission.status == .running {
                    Button(role: .destructive) {
                        stopMission(mission)
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Stop live run")
                }
            }

            FlowView()
                .frame(minHeight: 460)
                .clipShape(RoundedRectangle(cornerRadius: FleetTheme.Radius.control))
                .overlay(
                    RoundedRectangle(cornerRadius: FleetTheme.Radius.control)
                        .strokeBorder(.separator.opacity(0.5))
                )
        }
    }

    // MARK: - Result Section

    private func resultSection(for mission: Mission) -> some View {
        let summary = resolvedResultSummary(for: mission)
        return FleetCard {
            HStack(alignment: .center, spacing: FleetTheme.Spacing.s) {
                Text("Result")
                    .font(FleetTheme.Typography.cardTitle)
                Spacer()
                if let summary, !summary.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(summary, forType: .string)
                        didCopyResult = true
                    } label: {
                        Label(didCopyResult ? "Copied" : "Copy", systemImage: didCopyResult ? "checkmark" : "doc.on.doc")
                            .font(FleetTheme.Typography.content)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Copy result summary")
                }
            }

            if let summary, !summary.isEmpty {
                Text(summary)
                    .font(FleetTheme.Typography.content)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No result recorded yet. Start this mission to generate a result.")
                    .font(FleetTheme.Typography.content)
                    .foregroundStyle(.secondary)
            }
        }
        .onChange(of: mission.id) { _, _ in
            didCopyResult = false
        }
        .onChange(of: mission.resultSummary) { _, _ in
            didCopyResult = false
        }
        .accessibilityElement(children: .contain)
    }

    private func resolvedResultSummary(for mission: Mission) -> String? {
        if let summary = mission.resultSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !summary.isEmpty {
            return summary
        }
        if let outcome = mission.runs.last?.outcomeSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !outcome.isEmpty {
            return outcome
        }
        return nil
    }

    // MARK: - Runs History Table & Totals Row

    private func runsHistorySection(for mission: Mission) -> some View {
        FleetCard {
            HStack(alignment: .firstTextBaseline) {
                Text("Runs history")
                    .font(FleetTheme.Typography.cardTitle)
                Spacer()
                Text("\(mission.runs.count) \(mission.runs.count == 1 ? "run" : "runs")")
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)
            }

            if mission.runs.isEmpty {
                Text("No runs have been started for this mission yet.")
                    .font(FleetTheme.Typography.content)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
                    runsTableHeader

                    Divider()

                    ForEach(mission.runs) { run in
                        runRow(for: run, mission: mission)
                        Divider()
                    }

                    totalsRow(for: mission)
                }
                .padding(.top, FleetTheme.Spacing.xs)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var runsTableHeader: some View {
        HStack(spacing: FleetTheme.Spacing.m) {
            Text("Start time")
                .frame(width: 145, alignment: .leading)
            Text("Duration")
                .frame(width: 75, alignment: .leading)
            Text("Safety mode")
                .frame(width: 110, alignment: .leading)
            Text("Tokens")
                .frame(width: 80, alignment: .trailing)
            Text("Cost")
                .frame(width: 75, alignment: .trailing)
            Text("Models")
                .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
            Text("Failure / status")
                .frame(minWidth: 130, maxWidth: 200, alignment: .leading)
        }
        .font(FleetTheme.Typography.meta.weight(.semibold))
        .foregroundStyle(.secondary)
    }

    private func runRow(for run: Mission.RunRecord, mission: Mission) -> some View {
        let durationText: String = if let duration = run.duration {
            FleetFormat.duration(duration)
        } else if store.activeMissionID == mission.id && mission.status == .running {
            "Running"
        } else {
            "—"
        }
        let modelsText = run.modelsUsed.isEmpty ? "—" : run.modelsUsed.joined(separator: ", ")

        return HStack(alignment: .center, spacing: FleetTheme.Spacing.m) {
            Text(run.startedAt.formatted(date: .abbreviated, time: .shortened))
                .font(FleetTheme.Typography.content)
                .frame(width: 145, alignment: .leading)

            Text(durationText)
                .font(FleetTheme.Typography.content)
                .foregroundStyle(.secondary)
                .frame(width: 75, alignment: .leading)

            HStack {
                StatusBadge(
                    run.safetyMode.title,
                    status: run.safetyMode.themeStatus,
                    systemImage: run.safetyMode.systemImage
                )
                Spacer(minLength: 0)
            }
            .frame(width: 110, alignment: .leading)

            Text(run.tokens.formatted())
                .font(FleetTheme.Typography.content.monospacedDigit())
                .frame(width: 80, alignment: .trailing)

            Text(FleetFormat.usd(run.estimatedCostUSD))
                .font(FleetTheme.Typography.content.monospacedDigit())
                .frame(width: 75, alignment: .trailing)

            Text(modelsText)
                .font(FleetTheme.Typography.content)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .help(modelsText)
                .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)

            runFailureOrStatusCell(for: run)
                .frame(minWidth: 130, maxWidth: 200, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "Run started \(run.startedAt.formatted(date: .abbreviated, time: .shortened)), duration \(durationText), safety mode \(run.safetyMode.title), \(run.tokens) tokens, cost \(FleetFormat.usd(run.estimatedCostUSD)), models \(modelsText)"
        )
    }

    @ViewBuilder
    private func runFailureOrStatusCell(for run: Mission.RunRecord) -> some View {
        if let failure = run.failureReason?.trimmingCharacters(in: .whitespacesAndNewlines),
           !failure.isEmpty {
            Label(failure, systemImage: FleetTheme.Status.failure.systemImage)
                .font(FleetTheme.Typography.content)
                .foregroundStyle(FleetTheme.Status.failure.color)
                .lineLimit(2)
                .help(failure)
        } else if run.finishedAt != nil {
            StatusBadge("Completed", status: .ok)
        } else {
            StatusBadge("In progress", status: .running)
        }
    }

    private func totalsRow(for mission: Mission) -> some View {
        HStack(spacing: FleetTheme.Spacing.m) {
            Text("Total")
                .font(FleetTheme.Typography.content.weight(.semibold))
                .frame(width: 145, alignment: .leading)

            Text(FleetFormat.duration(mission.totalRunTime))
                .font(FleetTheme.Typography.content.weight(.semibold))
                .frame(width: 75, alignment: .leading)

            Spacer()
                .frame(width: 110)

            Text(mission.totalTokens.formatted())
                .font(FleetTheme.Typography.content.weight(.semibold).monospacedDigit())
                .frame(width: 80, alignment: .trailing)

            Text(FleetFormat.usd(mission.totalCostUSD))
                .font(FleetTheme.Typography.content.weight(.semibold).monospacedDigit())
                .frame(width: 75, alignment: .trailing)

            Spacer()
        }
        .padding(.top, FleetTheme.Spacing.xs)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "Totals: run time \(FleetFormat.duration(mission.totalRunTime)), \(mission.totalTokens) tokens, total cost \(FleetFormat.usd(mission.totalCostUSD))"
        )
    }

    // MARK: - Collapsed Technical Details

    private func technicalDetailsSection(for mission: Mission) -> some View {
        FleetCard {
            DisclosureGroup("Technical details", isExpanded: $showTechnicalDetails) {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
                    technicalDetailRow(label: "Mission ID", value: mission.id.uuidString)
                    technicalDetailRow(
                        label: "Branch",
                        value: (mission.branch?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                            ?? store.selectedTargetBranch
                    )
                    technicalDetailRow(label: "Project path", value: mission.projectPath)
                }
                .padding(.top, FleetTheme.Spacing.s)
            }
            .font(FleetTheme.Typography.content.weight(.medium))
        }
    }

    private func technicalDetailRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: FleetTheme.Spacing.m) {
            Text(label)
                .font(FleetTheme.Typography.meta)
                .foregroundStyle(.secondary)
                .frame(width: 100, alignment: .leading)
            Text(value)
                .font(FleetTheme.Typography.meta.monospaced())
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(value)")
    }

    // MARK: - Bindings & Persistence Helpers

    private func titleBinding(for mission: Mission) -> Binding<String> {
        Binding(
            get: { mission.title },
            set: { newValue in
                guard newValue != mission.title else { return }
                var updated = mission
                updated.title = newValue
                store.updateMission(updated)
            }
        )
    }

    private func clientNameBinding(for mission: Mission) -> Binding<String> {
        Binding(
            get: { mission.clientName ?? "" },
            set: { newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                let normalized: String? = trimmed.isEmpty ? nil : newValue
                guard normalized != mission.clientName else { return }
                var updated = mission
                updated.clientName = normalized
                store.updateMission(updated)
            }
        )
    }

    private func criterionBinding(for mission: Mission, at index: Int) -> Binding<String> {
        Binding(
            get: {
                guard mission.acceptanceCriteria.indices.contains(index) else { return "" }
                return mission.acceptanceCriteria[index]
            },
            set: { newValue in
                guard mission.acceptanceCriteria.indices.contains(index),
                      mission.acceptanceCriteria[index] != newValue else { return }
                var updated = mission
                updated.acceptanceCriteria[index] = newValue
                store.updateMission(updated)
            }
        )
    }

    private func addCriterion(to mission: Mission) {
        let trimmed = newCriterionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = mission
        updated.acceptanceCriteria.append(trimmed)
        newCriterionText = ""
        store.updateMission(updated)
    }

    private func removeCriterion(from mission: Mission, at index: Int) {
        guard mission.acceptanceCriteria.indices.contains(index) else { return }
        var updated = mission
        updated.acceptanceCriteria.remove(at: index)
        store.updateMission(updated)
    }
}

// MARK: - Status Theme Mapping

extension Mission.Status {
    fileprivate var missionThemeStatus: FleetTheme.Status {
        switch self {
        case .draft:
            .neutral
        case .running:
            .running
        case .needsApproval:
            .attention
        case .needsDecision:
            .failure
        case .readyForReview, .accepted:
            .ok
        case .discarded:
            .neutral
        }
    }
}
