import SwiftUI
import Charts
import WazirControlCenterCore

struct OptimizationLabView: View {
    @Bindable var store: ControlCenterStore
    @State private var severityFilter: String = "all"
    @State private var priorityGoal: String = "reliability"
    @State private var searchText: String = ""
    @State private var copyFeedback: String?

    private var criticalIncidents: [RemediationIncidentDTO] {
        CriticalIssuesExporter.filterCritical(store.remediationIncidents)
    }

    private var hasIssuesOrRecommendations: Bool {
        !store.remediationIncidents.isEmpty
            || !(store.goalOptimization?.failureDiagnostics?.rootCauses.isEmpty ?? true)
            || !(store.goalOptimization?.failureDiagnostics?.hotspots.isEmpty ?? true)
            || !(store.goalOptimization?.candidates.isEmpty ?? true)
            || !store.recommendations.isEmpty
            || store.activeRemediationPlan != nil
    }

    private var totalExportItemCount: Int {
        store.remediationIncidents.count
            + (store.goalOptimization?.failureDiagnostics?.rootCauses.count ?? 0)
            + (store.goalOptimization?.failureDiagnostics?.hotspots.count ?? 0)
            + (store.goalOptimization?.candidates.count ?? 0)
            + store.recommendations.count
    }

    private func copyCriticalIssues(format: CriticalIssuesExportFormat) {
        let payload = CriticalIssuesExporter.format(incidents: criticalIncidents, format: format)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(payload, forType: .string)
        let msg = "Copied \(criticalIncidents.count) critical issues (\(format.displayName))"
        copyFeedback = msg
        store.remediationTerminalLog += "\n[clipboard] \(msg)"
    }

    private func copyAllIssuesAndRecommendations() {
        let payload = CriticalIssuesExporter.formatAllIssuesAndRecommendationsText(
            incidents: store.remediationIncidents,
            goalOptimization: store.goalOptimization,
            recommendations: store.recommendations,
            activePlan: store.activeRemediationPlan
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(payload, forType: .string)
        let msg = "Copied all issues & recommendations (\(totalExportItemCount))"
        copyFeedback = msg
        store.remediationTerminalLog += "\n[clipboard] \(msg)"
    }

    private var filteredIncidents: [RemediationIncidentDTO] {
        store.remediationIncidents.filter { inc in
            let matchesSeverity = severityFilter == "all" || inc.severity.lowercased() == severityFilter
            let matchesSearch = searchText.isEmpty
                || inc.title.localizedCaseInsensitiveContains(searchText)
                || inc.category.localizedCaseInsensitiveContains(searchText)
                || inc.targetModelId.localizedCaseInsensitiveContains(searchText)
            return matchesSeverity && matchesSearch
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            // Zone 1: Top KPIs + Compatibility pill + Goal/Priority picker
            topBar

            // Zones 2, 3, 4: Left Pareto+Incidents | Center Pipeline | Right Action Inspector
            HSplitView {
                leftIncidentPane
                    .frame(minWidth: 280, idealWidth: 320, maxWidth: 400)

                centerPipelineCanvas
                    .frame(minWidth: 280, idealWidth: 340)

                rightActionInspector
                    .frame(minWidth: 340, idealWidth: 420)
            }
            .frame(maxHeight: .infinity)

            // Zone 5: Bottom Live Execution Terminal with Cancel
            bottomTerminalPane
        }
        .padding(16)
        .background(StudioTheme.canvasBg)
        .task {
            await store.loadRemediationCommandCenter()
            await store.analyzeOptimizationGoal(priorityGoal)
        }
        .onChange(of: priorityGoal) { _, newGoal in
            Task { await store.analyzeOptimizationGoal(newGoal) }
        }
    }

    // MARK: - Zone 1: Top Bar

    private var topBar: some View {
        HStack(spacing: 12) {
            kpiCard(title: "Incidents", value: "\(store.remediationIncidents.count)", color: StudioTheme.statusWarning)
            kpiCard(title: "Active Plans", value: "\(store.remediationPipeline?.totalPlans ?? 0)", color: StudioTheme.accentCyan)
            let verifiedCount = store.remediationPipeline?.counts["verified"] ?? 0
            kpiCard(title: "Verified", value: "\(verifiedCount)", color: StudioTheme.statusHealthy)

            if let compat = store.compatibilityReport {
                HStack(spacing: 6) {
                    Circle()
                        .fill(compat.compatible ? StudioTheme.statusHealthy : StudioTheme.statusWarning)
                        .frame(width: 8, height: 8)
                    Text(compat.compatible ? "Schema \(compat.apiSchemaVersion)" : "Schema Mismatch")
                        .font(.caption.bold())
                        .foregroundStyle(StudioTheme.textPrimary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(StudioTheme.elevatedBg)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.borderSubtle, lineWidth: 1))
                .cornerRadius(8)
            }

            Spacer()

            Picker("Goal", selection: $priorityGoal) {
                Text("Reliability").tag("reliability")
                Text("Cost").tag("cost")
                Text("Latency").tag("latency")
            }
            .pickerStyle(.segmented)
            .frame(width: 240)

            Button {
                copyAllIssuesAndRecommendations()
            } label: {
                Label("Copy All Issues & Recommendations", systemImage: "doc.on.clipboard")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!hasIssuesOrRecommendations)
            .help("Copy the text of all issues, root causes, hotspots, and recommendations in one shot")

            Menu {
                Button {
                    copyCriticalIssues(format: .text)
                } label: {
                    Label("Copy as Text", systemImage: "doc.plaintext")
                }
                Button {
                    copyCriticalIssues(format: .csv)
                } label: {
                    Label("Copy as CSV", systemImage: "tablecells")
                }
                Button {
                    copyCriticalIssues(format: .json)
                } label: {
                    Label("Copy as JSON", systemImage: "curlybraces")
                }
            } label: {
                Label("Copy Critical Issues (\(criticalIncidents.count))", systemImage: "doc.on.doc")
            }
            .menuStyle(.borderedButton)
            .disabled(criticalIncidents.isEmpty)
            .help(criticalIncidents.isEmpty ? "No critical issues to copy" : "Copy all critical issues as Text, CSV, or JSON")

            if let feedback = copyFeedback {
                Text(feedback)
                    .font(.caption2.bold())
                    .foregroundStyle(StudioTheme.statusHealthy)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(StudioTheme.statusHealthy.opacity(0.15))
                    .cornerRadius(6)
            }

            Button {
                Task {
                    await store.loadRemediationCommandCenter()
                    await store.analyzeOptimizationGoal(priorityGoal)
                }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
        }
    }

    private func kpiCard(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(StudioTheme.textSecondary)
            Text(value)
                .font(.title3.bold().monospacedDigit())
                .foregroundStyle(color)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(StudioTheme.elevatedBg)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.borderSubtle, lineWidth: 1))
        .cornerRadius(8)
    }

    // MARK: - Zone 2: Left Pareto + Filters + Incident List

    private var leftIncidentPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Failure Pareto & Incidents")
                .font(.headline)
                .foregroundStyle(StudioTheme.textPrimary)

            if !filteredIncidents.isEmpty {
                Chart(filteredIncidents.prefix(6)) { inc in
                    BarMark(
                        x: .value("Failures", inc.failureCount),
                        y: .value("Incident", String(inc.title.prefix(24)))
                    )
                    .foregroundStyle(inc.severity.lowercased() == "critical" ? StudioTheme.statusCritical : StudioTheme.statusWarning)
                }
                .frame(height: 140)
            }

            HStack(spacing: 8) {
                TextField("Filter incidents...", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                Picker("Severity", selection: $severityFilter) {
                    Text("All").tag("all")
                    Text("Critical").tag("critical")
                    Text("High").tag("high")
                    Text("Medium").tag("medium")
                }
                .frame(width: 100)
            }

            List(filteredIncidents) { inc in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(inc.title)
                            .font(.subheadline.bold())
                            .lineLimit(1)
                        Spacer()
                        Text("\(inc.failureCount)")
                            .font(.caption.monospacedDigit().bold())
                            .foregroundStyle(StudioTheme.statusWarning)
                    }
                    HStack(spacing: 6) {
                        Text(inc.category)
                        Text("•")
                        Text(inc.targetModelId)
                        Spacer()
                        Text(inc.remediationState)
                            .foregroundStyle(StudioTheme.accentCyan)
                    }
                    .font(.caption2)
                    .foregroundStyle(StudioTheme.textSecondary)

                    HStack(spacing: 6) {
                        Button("Evidence") {
                            Task { await store.inspectIncidentEvidence(inc) }
                        }
                        Button("Diagnose") {
                            Task { await store.diagnoseIncident(inc) }
                        }
                        Button("Plan") {
                            Task { await store.prepareRemediationPlan(for: inc) }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
                .onTapGesture {
                    store.selectedRemediationIncident = inc
                }
            }
            .listStyle(.inset)
        }
        .padding(12)
        .background(StudioTheme.elevatedBg)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioTheme.borderSubtle, lineWidth: 1))
        .cornerRadius(10)
    }

    // MARK: - Zone 3: Center Proportional Remediation Pipeline Canvas

    private var centerPipelineCanvas: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Remediation Pipeline")
                .font(.headline)
                .foregroundStyle(StudioTheme.textPrimary)

            let counts = store.remediationPipeline?.counts ?? [:]
            let stages = ["diagnosed", "preflighted", "approved", "executing", "verified", "rolled_back"]
            let total = max(1, stages.reduce(0) { $0 + (counts[$1] ?? 0) })

            ForEach(stages, id: \.self) { stage in
                let count = counts[stage] ?? 0
                let ratio = Double(count) / Double(total)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(stage.replacingOccurrences(of: "_", with: " ").capitalized)
                            .font(.caption.bold())
                        Spacer()
                        Text("\(count)")
                            .font(.caption.monospacedDigit())
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(StudioTheme.borderSubtle.opacity(0.4))
                            RoundedRectangle(cornerRadius: 4)
                                .fill(stage == "verified" ? StudioTheme.statusHealthy : StudioTheme.accentCyan)
                                .frame(width: max(4, geo.size.width * ratio))
                        }
                    }
                    .frame(height: 10)
                }
            }

            if let plan = store.activeRemediationPlan, let transitions = plan.transitions, !transitions.isEmpty {
                Divider()
                Text("State Transitions")
                    .font(.caption.bold())
                    .foregroundStyle(StudioTheme.textSecondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(transitions) { t in
                            Text("\(t.fromState) → \(t.toState) (\(t.timestamp))")
                                .font(.caption2.monospaced())
                                .foregroundStyle(StudioTheme.textSecondary)
                        }
                    }
                }
                .frame(maxHeight: 140)
            }

            Spacer()
        }
        .padding(12)
        .background(StudioTheme.elevatedBg)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioTheme.borderSubtle, lineWidth: 1))
        .cornerRadius(10)
    }

    // MARK: - Zone 4: Right Action Inspector

    private var rightActionInspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Action Inspector")
                    .font(.headline)
                    .foregroundStyle(StudioTheme.textPrimary)

                if let plan = store.activeRemediationPlan {
                    HStack {
                        Text(plan.title)
                            .font(.subheadline.bold())
                        Spacer()
                        Text(plan.state.uppercased())
                            .font(.caption2.monospaced().bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(StudioTheme.accentCyan.opacity(0.2))
                            .cornerRadius(4)
                    }

                    inspectorSection(title: "Human Explanation", content: plan.humanExplanation)

                    if let op = plan.executableOperations.first {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Executable Command")
                                .font(.caption.bold())
                                .foregroundStyle(StudioTheme.textSecondary)
                            let cmd = op.commandPreviewPosix ?? ([op.executable].compactMap { $0 } + (op.arguments ?? [])).joined(separator: " ")
                            Text(cmd)
                                .font(.caption.monospaced())
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.black.opacity(0.25))
                                .cornerRadius(6)
                            if let safeCopy = RemediationClipboardFormatter.validatedCopyText(for: cmd) {
                                Button("Copy Safe Command") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(safeCopy, forType: .string)
                                    copyFeedback = "Copied"
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            } else {
                                Text("Command blocked from clipboard copy by safety validator.")
                                    .font(.caption2)
                                    .foregroundStyle(StudioTheme.statusWarning)
                            }
                        }
                    }

                    if let patch = plan.configPatch, !patch.isEmpty {
                        inspectorSection(title: "Config Patch", content: patch, monospaced: true)
                    }
                    if let task = plan.codingTask, !task.isEmpty {
                        inspectorSection(title: "Coding Task", content: task)
                    }
                    if let verif = plan.verificationPlan, !verif.isEmpty {
                        inspectorSection(title: "Verification Plan", content: verif)
                    }
                    if let rollback = plan.rollbackPlan, !rollback.isEmpty {
                        inspectorSection(title: "Rollback Plan", content: rollback)
                    }

                    if let comp = store.remediationComparison ?? plan.comparison {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Before → Candidate → Verified")
                                .font(.caption.bold())
                                .foregroundStyle(StudioTheme.textSecondary)
                            HStack(spacing: 12) {
                                Text("Before: \(comp.beforeFailureRate.map { String(format: "%.1f%%", $0 * 100) } ?? "-")")
                                Text("Candidate: \(comp.candidateFailureRate.map { String(format: "%.1f%%", $0 * 100) } ?? "-")")
                                Text("Verified: \(comp.verifiedFailureRate.map { String(format: "%.1f%%", $0 * 100) } ?? "-")")
                            }
                            .font(.caption.monospaced())
                            if let summary = comp.summary {
                                Text(summary).font(.caption2).foregroundStyle(StudioTheme.textSecondary)
                            }
                        }
                        .padding(8)
                        .background(StudioTheme.accentCyan.opacity(0.08))
                        .cornerRadius(6)
                    }

                    HStack(spacing: 8) {
                        Button("Preflight") { Task { await store.runRemediationStep("preflight", remediationId: plan.remediationId) } }
                        Button("Approve") { Task { await store.runRemediationStep("approve", remediationId: plan.remediationId) } }
                        Button("Execute") { Task { await store.runRemediationStep("execute", remediationId: plan.remediationId) } }
                            .buttonStyle(.borderedProminent)
                        Button("Verify") { Task { await store.runRemediationStep("verify", remediationId: plan.remediationId) } }
                        Button("Compare") { Task { await store.compareRemediationPlan(remediationId: plan.remediationId) } }
                        Button("Reject") { Task { await store.rejectRemediationPlan(remediationId: plan.remediationId) } }
                        Button("Rollback") { Task { await store.runRemediationStep("rollback", remediationId: plan.remediationId) } }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Text("Select an incident and click Diagnose or Plan to inspect remediation details.")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.textSecondary)
                }
            }
            .padding(12)
        }
        .background(StudioTheme.elevatedBg)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioTheme.borderSubtle, lineWidth: 1))
        .cornerRadius(10)
    }

    private func inspectorSection(title: String, content: String, monospaced: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(StudioTheme.textSecondary)
            Text(content)
                .font(monospaced ? .caption.monospaced() : .caption)
                .foregroundStyle(StudioTheme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Zone 5: Bottom Live Execution Terminal

    private var bottomTerminalPane: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Live Execution Terminal", systemImage: "terminal.fill")
                    .font(.caption.bold())
                Spacer()
                if let plan = store.activeRemediationPlan {
                    Button("Cancel Execution") {
                        Task { await store.cancelRemediationPlan(remediationId: plan.remediationId) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                Button("Clear") {
                    store.remediationTerminalLog = "[terminal] Ready."
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            ScrollView {
                Text(store.remediationTerminalLog)
                    .font(.caption.monospaced())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(height: 110)
            .padding(8)
            .background(Color.black.opacity(0.35))
            .cornerRadius(6)
        }
        .padding(10)
        .background(StudioTheme.elevatedBg)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioTheme.borderSubtle, lineWidth: 1))
        .cornerRadius(10)
    }
}
