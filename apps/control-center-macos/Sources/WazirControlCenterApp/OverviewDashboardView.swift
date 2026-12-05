import Charts
import SwiftUI
import WazirControlCenterCore

struct OverviewDashboardView: View {
    @Bindable var store: ControlCenterStore
    @State private var copyFeedback: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerBar

                if let ov = store.executiveOverview {
                    kpiRow(ov.kpis)

                    HStack(alignment: .top, spacing: 14) {
                        outcomeDonutCard(ov.kpis)
                        tokenTimeSeriesCard(ov.timeSeries)
                    }

                    HStack(alignment: .top, spacing: 14) {
                        projectTreemapCard(ov.byProject)
                        machineHeatmapCard(ov.machines)
                    }

                    modelScatterCard(ov.topModels)

                    if let brief = store.analystBriefing, !brief.criticalIncidents.isEmpty {
                        incidentsCard(brief.criticalIncidents)
                    }
                } else {
                    VStack(spacing: 12) {
                        ProgressView("Loading Executive Overview...")
                        Button("Refresh") {
                            Task { await store.loadV7Observatories() }
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, minHeight: 240)
                    .studioCard()
                }
            }
            .padding()
        }
        .background(StudioTheme.canvasBg)
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("EXECUTIVE COMMAND CENTER")
                    .font(.headline)
                    .foregroundStyle(StudioTheme.textPrimary)
                Text("Real-time infrastructure productivity, resource consumption, and operational health")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.textSecondary)
            }
            Spacer()
            if let ts = store.executiveOverview?.timestamp {
                Text("Scope: \(store.selectedProject == "all" ? "All Projects" : store.selectedProject) · \(ts.prefix(19))")
                    .font(.caption2.monospaced())
                    .foregroundStyle(StudioTheme.textSecondary)
            }
        }
    }

    private func kpiRow(_ k: ExecutiveKPIsDTO) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            kpiCard("Physical Machines", "\(k.onlineMachines)/\(k.canonicalMachines) online", StudioTheme.accentCyan)
            kpiCard("Endpoints", "\(k.healthyEndpoints)/\(k.totalEndpoints) healthy", StudioTheme.statusHealthy)
            kpiCard("Models", "\(k.uniqueModels) (\(k.loadedModels) loaded)", StudioTheme.statusInfo)
            kpiCard("Success Rate", "\(Int((k.attemptSuccessRate * 100).rounded()))%", k.attemptSuccessRate >= 0.5 ? StudioTheme.statusHealthy : StudioTheme.statusWarning)
            kpiCard("Input Tokens", formatTokens(k.inputTokens ?? 0), StudioTheme.accentPrimary)
            kpiCard("Output Tokens", formatTokens(k.outputTokens ?? 0), StudioTheme.accentCyan)
            kpiCard("Avg Throughput", k.avgOutputTps.map { String(format: "%.1f tok/s", $0) } ?? "n/a", StudioTheme.statusHealthy)
            kpiCard("Wasted Tokens", formatTokens(k.wastedTokens ?? 0), (k.wastedTokens ?? 0) > 0 ? StudioTheme.statusWarning : StudioTheme.statusHealthy)
            kpiCard("Tokens / Success", k.tokensPerSuccess.map { formatTokens($0) } ?? "n/a", StudioTheme.accentViolet)
            kpiCard("Worker Time", "\(k.workerSeconds)s", StudioTheme.textPrimary)
        }
    }

    private func kpiCard(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(StudioTheme.textSecondary)
            Text(value).font(.title3.bold().monospacedDigit()).foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private func outcomeDonutCard(_ k: ExecutiveKPIsDTO) -> some View {
        let items: [(String, Int, Color)] = [
            ("Succeeded", k.succeededRuns, StudioTheme.statusHealthy),
            ("Failed", k.failedRuns, StudioTheme.statusCritical),
            ("Running", k.runningWorkPackages, StudioTheme.accentCyan)
        ].filter { $0.1 > 0 }

        return VStack(alignment: .leading, spacing: 8) {
            Text("Execution Outcomes (\(k.totalRuns) runs)")
                .font(.subheadline.bold())
                .foregroundStyle(StudioTheme.textPrimary)
            if items.isEmpty {
                Text("No runs recorded").font(.caption).foregroundStyle(StudioTheme.textSecondary)
            } else {
                Chart(items, id: \.0) { item in
                    SectorMark(
                        angle: .value("Count", item.1),
                        innerRadius: .ratio(0.58),
                        angularInset: 2
                    )
                    .foregroundStyle(item.2)
                }
                .frame(height: 170)
                HStack(spacing: 12) {
                    ForEach(items, id: \.0) { item in
                        Label("\(item.0): \(item.1)", systemImage: "circle.fill")
                            .font(.caption2)
                            .foregroundStyle(item.2)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private func tokenTimeSeriesCard(_ series: [HourlyBucketDTO]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Token Consumption Timeline")
                .font(.subheadline.bold())
                .foregroundStyle(StudioTheme.textPrimary)
            if series.isEmpty {
                Text("No timestamped history available").font(.caption).foregroundStyle(StudioTheme.textSecondary)
                    .frame(height: 170)
            } else {
                Chart(series) { pt in
                    AreaMark(
                        x: .value("Hour", String(pt.hour.suffix(5))),
                        y: .value("Tokens", pt.tokens)
                    )
                    .foregroundStyle(StudioTheme.accentPrimary.opacity(0.3))
                    LineMark(
                        x: .value("Hour", String(pt.hour.suffix(5))),
                        y: .value("Tokens", pt.tokens)
                    )
                    .foregroundStyle(StudioTheme.accentCyan)
                }
                .frame(height: 190)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private func projectTreemapCard(_ projects: [ProjectActivityDTO]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Project Resource Consumption")
                .font(.subheadline.bold())
                .foregroundStyle(StudioTheme.textPrimary)
            ForEach(projects.prefix(6)) { p in
                Button {
                    store.selectedProject = p.projectId
                    Task {
                        await store.loadSankey()
                        await store.loadV7Observatories()
                    }
                } label: {
                    HStack {
                        Text(p.projectId)
                            .font(.caption.bold())
                            .foregroundStyle(StudioTheme.textPrimary)
                        Spacer()
                        Text("\(p.runs) runs · \(formatTokens(p.tokens))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(StudioTheme.accentCyan)
                    }
                    .padding(8)
                    .background(StudioTheme.panelBg)
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private func machineHeatmapCard(_ machines: [CanonicalMachineDTO]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Canonical Machine Productivity")
                .font(.subheadline.bold())
                .foregroundStyle(StudioTheme.textPrimary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                ForEach(machines) { m in
                    let rate = m.successRate ?? 0
                    let bg = m.totalRuns == 0 ? StudioTheme.statusNeutral : (rate >= 0.5 ? StudioTheme.statusHealthy : StudioTheme.statusWarning)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.name).font(.caption.bold()).lineLimit(1).foregroundStyle(StudioTheme.textPrimary)
                        Text("\(m.totalRuns) runs · \(formatTokens(m.totalTokens))\(m.avgTps.map { String(format: " · %.1f t/s", $0) } ?? "")")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(StudioTheme.textSecondary)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(bg.opacity(0.18))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(bg.opacity(0.5), lineWidth: 1))
                    .cornerRadius(6)
                    .onTapGesture { store.inspect(title: m.name, value: m) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private func modelScatterCard(_ models: [ModelCatalogEntryDTO]) -> some View {
        let active = models.filter { $0.attempts > 0 && $0.isNonLlmRunner != true }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Model Attempts vs Success Rate")
                .font(.subheadline.bold())
                .foregroundStyle(StudioTheme.textPrimary)
            if active.isEmpty {
                Text("No model execution telemetry yet").font(.caption).foregroundStyle(StudioTheme.textSecondary)
            } else {
                Chart(active) { m in
                    PointMark(
                        x: .value("Attempts", m.attempts),
                        y: .value("Success %", (m.successRate ?? 0) * 100)
                    )
                    .foregroundStyle(StudioTheme.accentPrimary)
                    .annotation(position: .top) {
                        Text(m.shortName ?? m.canonicalName).font(.caption2).foregroundStyle(StudioTheme.textSecondary)
                    }
                }
                .frame(height: 180)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private func incidentsCard(_ incidents: [BriefingIncidentDTO]) -> some View {
        let critical = CriticalIssuesExporter.filterCritical(incidents)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Operational Incidents & Next Actions")
                    .font(.subheadline.bold())
                    .foregroundStyle(StudioTheme.textPrimary)
                Spacer()
                if let feedback = copyFeedback {
                    Text(feedback)
                        .font(.caption2.bold())
                        .foregroundStyle(StudioTheme.statusHealthy)
                }
                Menu {
                    Button {
                        copyBriefingCriticalIssues(critical, format: .text)
                    } label: {
                        Label("Copy as Text", systemImage: "doc.plaintext")
                    }
                    Button {
                        copyBriefingCriticalIssues(critical, format: .csv)
                    } label: {
                        Label("Copy as CSV", systemImage: "tablecells")
                    }
                    Button {
                        copyBriefingCriticalIssues(critical, format: .json)
                    } label: {
                        Label("Copy as JSON", systemImage: "curlybraces")
                    }
                } label: {
                    Label("Copy Critical Issues (\(critical.count))", systemImage: "doc.on.doc")
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .disabled(critical.isEmpty)
            }
            ForEach(incidents) { inc in
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(StudioTheme.statusWarning)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(inc.title).font(.caption.bold()).foregroundStyle(StudioTheme.textPrimary)
                        Text(inc.evidence).font(.caption2).foregroundStyle(StudioTheme.textSecondary)
                    }
                    Spacer()
                    Button("Investigate") {
                        if let nav = ControlCenterStore.NavigationItem(rawValue: inc.targetWorkspace) {
                            store.selectedNavigationItem = nav
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .studioCard()
    }

    private func copyBriefingCriticalIssues(_ critical: [BriefingIncidentDTO], format: CriticalIssuesExportFormat) {
        let payload = CriticalIssuesExporter.format(briefingIncidents: critical, format: format)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(payload, forType: .string)
        copyFeedback = "Copied \(critical.count) (\(format.displayName))"
    }

    private func formatTokens(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.2fM", Double(n) / 1_000_000.0) }
        if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1_000.0) }
        return "\(n)"
    }
}
