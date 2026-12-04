import Charts
import SwiftUI
import WazirControlCenterCore

struct ModelObservatoryView: View {
    @Bindable var store: ControlCenterStore
    @State private var groupBy: String = "family"
    @State private var search: String = ""
    @State private var hideToolRunners: Bool = true
    @State private var heatmapMetric: String = "success" // success | tokens | tps | attempts
    @State private var frontierXAxis: String = "tokens" // tokens | tps

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerBar

                if let cat = store.modelCatalog {
                    if let summary = cat.summary {
                        kpiStrip(summary)
                    }

                    if let matrix = cat.matrix, !matrix.isEmpty, let taskTypes = cat.taskTypes, !taskTypes.isEmpty {
                        modelTaskHeatmap(matrix: matrix, taskTypes: taskTypes, models: cat.models)
                    }

                    if let diag = cat.failureDiagnostics, diag.totalFailed > 0 {
                        failureDriversCard(diag)
                    }

                    HStack(alignment: .top, spacing: 14) {
                        tokenConsumptionChart(cat.models)
                        performanceFrontierChart(cat.models)
                    }

                    let filtered = cat.models.filter { m in
                        if hideToolRunners && (m.isNonLlmRunner == true) { return false }
                        return search.isEmpty || m.canonicalName.localizedCaseInsensitiveContains(search)
                    }

                    let groups: [(String, [ModelCatalogEntryDTO])] = {
                        if groupBy == "performance" {
                            return [("Ranked by Runs & Reliability", filtered.sorted { $0.attempts > $1.attempts })]
                        }
                        return Dictionary(grouping: filtered) { m -> String in
                            switch groupBy {
                            case "size": return m.sizeBand
                            case "alignment": return m.alignmentProfile
                            default: return m.family
                            }
                        }.sorted { $0.key < $1.key }
                    }()

                    ForEach(groups, id: \.0) { groupName, items in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(groupName) (\(items.count))")
                                .font(.subheadline.bold())
                                .foregroundStyle(StudioTheme.accentCyan)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 310), spacing: 10)], spacing: 10) {
                                ForEach(items) { m in
                                    modelCard(m)
                                }
                            }
                        }
                    }
                } else {
                    ProgressView("Loading Model Catalog...")
                        .frame(maxWidth: .infinity, minHeight: 220)
                }
            }
            .padding()
        }
        .background(StudioTheme.canvasBg)
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("MODEL INTELLIGENCE & PERFORMANCE OBSERVATORY")
                    .font(.headline)
                    .foregroundStyle(StudioTheme.textPrimary)
                Text("Token consumption, throughput (tok/s), and per-task-type reliability across local models")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.textSecondary)
            }
            Spacer()
            Toggle("Hide Tool Runners", isOn: $hideToolRunners)
                .toggleStyle(.checkbox)
                .font(.caption)
            TextField("Search models...", text: $search)
                .textFieldStyle(.roundedBorder)
                .frame(width: 170)
            Picker("Group", selection: $groupBy) {
                Text("Family").tag("family")
                Text("Size Band").tag("size")
                Text("Alignment").tag("alignment")
                Text("Performance").tag("performance")
            }
            .pickerStyle(.menu)
            .frame(width: 130)
        }
    }

    private func kpiStrip(_ s: ModelCatalogSummaryDTO) -> some View {
        let tot = max(1, s.totalTokens)
        let inPct = Int((Double(s.totalInputTokens) / Double(tot) * 100).rounded())
        let wastedPct = Int((Double(s.wastedTokens) / Double(tot) * 100).rounded())
        let outRatio = s.totalInputTokens > 0 ? String(format: "%.2fx in", Double(s.totalOutputTokens) / Double(s.totalInputTokens)) : "-"

        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 10)], spacing: 10) {
            kpiCard("Input Tokens", formatTokens(s.totalInputTokens), "\(inPct)% of total", StudioTheme.accentPrimary)
            kpiCard("Output Tokens", formatTokens(s.totalOutputTokens), outRatio, StudioTheme.accentCyan)
            kpiCard(
                "Avg Throughput",
                s.avgOutputTps.map { String(format: "%.1f tok/s", $0) } ?? "n/a",
                "\(s.measuredTpsSamples) measured runs",
                StudioTheme.statusInfo
            )
            kpiCard(
                "Peak Throughput",
                s.peakOutputTps.map { String(format: "%.1f tok/s", $0) } ?? "n/a",
                s.fastestModel.map { shorten($0) } ?? "no TPS data",
                StudioTheme.statusHealthy
            )
            kpiCard(
                "Wasted (Failed)",
                formatTokens(s.wastedTokens),
                "\(wastedPct)% of tokens",
                s.wastedTokens > 0 ? StudioTheme.statusWarning : StudioTheme.statusHealthy
            )
            kpiCard(
                "Most Reliable",
                s.mostReliableRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "n/a",
                s.mostReliableModel.map { shorten($0) } ?? "\(s.loadedModels) loaded",
                StudioTheme.accentViolet
            )
        }
    }

    private func kpiCard(_ title: String, _ value: String, _ subtitle: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(StudioTheme.textSecondary)
            Text(value).font(.title3.bold().monospacedDigit()).foregroundStyle(color).lineLimit(1)
            Text(subtitle).font(.caption2).foregroundStyle(StudioTheme.textSecondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private func modelTaskHeatmap(matrix: [ModelMatrixCellDTO], taskTypes: [String], models: [ModelCatalogEntryDTO]) -> some View {
        let modelOrder = Array(Set(matrix.map(\.model))).sorted { a, b in
            let ma = models.first(where: { $0.canonicalName == a })?.attempts ?? 0
            let mb = models.first(where: { $0.canonicalName == b })?.attempts ?? 0
            return ma > mb
        }
        let cellMap = Dictionary(uniqueKeysWithValues: matrix.map { ("\($0.model)::\($0.taskType)", $0) })
        let maxTokens = max(1, matrix.map(\.totalTokens).max() ?? 1)
        let maxTps = max(1.0, matrix.compactMap(\.avgOutputTps).max() ?? 1.0)
        let maxAttempts = max(1, matrix.map(\.attempts).max() ?? 1)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MODEL × TASK TYPE PERFORMANCE MATRIX")
                        .font(.subheadline.bold())
                        .foregroundStyle(StudioTheme.textPrimary)
                    Text("Click any cell to inspect token consumption, throughput, and pass rate for that model & workload")
                        .font(.caption2)
                        .foregroundStyle(StudioTheme.textSecondary)
                }
                Spacer()
                Picker("Metric", selection: $heatmapMetric) {
                    Text("Success %").tag("success")
                    Text("Tokens").tag("tokens")
                    Text("Speed (tok/s)").tag("tps")
                    Text("Attempts").tag("attempts")
                }
                .pickerStyle(.segmented)
                .frame(width: 340)
            }

            ScrollView(.horizontal, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 4) {
                    // Column Headers
                    HStack(spacing: 4) {
                        Text("Model")
                            .font(.caption2.bold())
                            .foregroundStyle(StudioTheme.textSecondary)
                            .frame(width: 175, alignment: .leading)
                        ForEach(taskTypes, id: \.self) { task in
                            Text(task)
                                .font(.caption2.bold())
                                .foregroundStyle(StudioTheme.textPrimary)
                                .frame(width: 84, alignment: .center)
                                .lineLimit(1)
                        }
                    }
                    .padding(.bottom, 2)

                    ForEach(modelOrder, id: \.self) { modelName in
                        let entry = models.first(where: { $0.canonicalName == modelName })
                        HStack(spacing: 4) {
                            Button {
                                if let entry { store.inspect(title: entry.canonicalName, value: entry) }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(entry?.shortName ?? shorten(modelName))
                                        .font(.caption2.bold())
                                        .foregroundStyle(StudioTheme.textPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    if let att = entry?.attempts {
                                        Text("\(att)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(StudioTheme.textSecondary)
                                    }
                                }
                                .frame(width: 175, alignment: .leading)
                            }
                            .buttonStyle(.plain)

                            ForEach(taskTypes, id: \.self) { task in
                                if let cell = cellMap["\(modelName)::\(task)"] {
                                    heatmapCellButton(cell, maxTokens: maxTokens, maxTps: maxTps, maxAttempts: maxAttempts)
                                } else {
                                    RoundedRectangle(cornerRadius: 5)
                                        .fill(StudioTheme.panelBg.opacity(0.45))
                                        .frame(width: 84, height: 36)
                                        .overlay(Text("—").font(.caption2).foregroundStyle(StudioTheme.textSecondary.opacity(0.4)))
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            HStack(spacing: 14) {
                legendChip("Strong (>=80%)", StudioTheme.statusHealthy)
                legendChip("Moderate (50-79%)", StudioTheme.accentCyan)
                legendChip("Degraded (25-49%)", StudioTheme.statusWarning)
                legendChip("Critical (<25%)", StudioTheme.statusCritical)
                Spacer()
                Text("\(modelOrder.count) models × \(taskTypes.count) task types")
                    .font(.caption2)
                    .foregroundStyle(StudioTheme.textSecondary)
            }
        }
        .studioCard()
    }

    private func heatmapCellButton(_ cell: ModelMatrixCellDTO, maxTokens: Int, maxTps: Double, maxAttempts: Int) -> some View {
        let (primary, secondary, color): (String, String, Color) = {
            switch heatmapMetric {
            case "tokens":
                let ratio = Double(cell.totalTokens) / Double(maxTokens)
                return (formatTokens(cell.totalTokens), "\(cell.attempts) runs", StudioTheme.accentPrimary.opacity(0.18 + 0.55 * ratio))
            case "tps":
                if let tps = cell.avgOutputTps {
                    let ratio = min(1.0, tps / maxTps)
                    return (String(format: "%.1f t/s", tps), "\(cell.attempts) runs", StudioTheme.accentCyan.opacity(0.22 + 0.55 * ratio))
                }
                return ("n/a", "\(cell.attempts) runs", StudioTheme.statusNeutral.opacity(0.18))
            case "attempts":
                let ratio = Double(cell.attempts) / Double(maxAttempts)
                return ("\(cell.attempts)", cell.successRate.map { "\(Int(($0 * 100).rounded()))% ok" } ?? "-", StudioTheme.statusInfo.opacity(0.18 + 0.55 * ratio))
            default:
                let rate = cell.successRate ?? 0
                let c: Color = rate >= 0.8 ? StudioTheme.statusHealthy : (rate >= 0.5 ? StudioTheme.accentCyan : (rate >= 0.25 ? StudioTheme.statusWarning : StudioTheme.statusCritical))
                return ("\(Int((rate * 100).rounded()))%", "\(cell.attempts) runs", c.opacity(0.24 + 0.35 * min(1.0, Double(cell.attempts) / 20.0)))
            }
        }()

        return Button {
            store.inspect(title: "\(cell.shortModel) · \(cell.taskType)", value: cell)
        } label: {
            VStack(spacing: 1) {
                Text(primary)
                    .font(.caption2.bold().monospacedDigit())
                    .foregroundStyle(StudioTheme.textPrimary)
                    .lineLimit(1)
                Text(secondary)
                    .font(.system(size: 9).monospacedDigit())
                    .foregroundStyle(StudioTheme.textSecondary)
                    .lineLimit(1)
            }
            .frame(width: 84, height: 36)
            .background(color)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(StudioTheme.borderSubtle.opacity(0.6), lineWidth: 1))
            .cornerRadius(5)
        }
        .buttonStyle(.plain)
    }

    private func legendChip(_ label: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3).fill(color.opacity(0.7)).frame(width: 10, height: 10)
            Text(label).font(.caption2).foregroundStyle(StudioTheme.textSecondary)
        }
    }

    private func tokenConsumptionChart(_ models: [ModelCatalogEntryDTO]) -> some View {
        let top = models.filter { $0.isNonLlmRunner != true && $0.totalTokens > 0 }
            .sorted { $0.totalTokens > $1.totalTokens }
            .prefix(8)

        struct TokSlice: Identifiable {
            let id: String
            let model: String
            let kind: String
            let tokens: Int
        }

        let slices: [TokSlice] = top.flatMap { m in
            let label = m.shortName ?? shorten(m.canonicalName)
            return [
                TokSlice(id: "\(m.canonicalName)-in", model: label, kind: "Input", tokens: m.inputTokens ?? 0),
                TokSlice(id: "\(m.canonicalName)-out", model: label, kind: "Output", tokens: m.outputTokens ?? 0)
            ]
        }

        return VStack(alignment: .leading, spacing: 8) {
            Text("Input vs Output Token Consumption (Top Models)")
                .font(.subheadline.bold())
                .foregroundStyle(StudioTheme.textPrimary)
            if slices.isEmpty {
                Text("No token telemetry recorded yet")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.textSecondary)
                    .frame(height: 190)
            } else {
                Chart(slices) { s in
                    BarMark(
                        x: .value("Tokens", s.tokens),
                        y: .value("Model", s.model)
                    )
                    .foregroundStyle(by: .value("Type", s.kind))
                }
                .chartForegroundStyleScale([
                    "Input": StudioTheme.accentPrimary,
                    "Output": StudioTheme.accentCyan
                ])
                .frame(height: CGFloat(max(160, top.count * 26 + 32)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private func performanceFrontierChart(_ models: [ModelCatalogEntryDTO]) -> some View {
        let active = models.filter { $0.isNonLlmRunner != true && $0.attempts > 0 }
        let points = frontierXAxis == "tps"
            ? active.filter { ($0.avgOutputTps ?? 0) > 0 }
            : active.filter { $0.totalTokens > 0 }

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Model Performance Frontier")
                    .font(.subheadline.bold())
                    .foregroundStyle(StudioTheme.textPrimary)
                Spacer()
                Picker("X-Axis", selection: $frontierXAxis) {
                    Text("Tokens").tag("tokens")
                    Text("tok/s").tag("tps")
                }
                .pickerStyle(.segmented)
                .frame(width: 140)
            }

            if points.isEmpty {
                Text(frontierXAxis == "tps" ? "No models with measured tok/s yet" : "No active model token data")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.textSecondary)
                    .frame(height: 190)
            } else {
                Chart(points.prefix(12)) { m in
                    let xVal = frontierXAxis == "tps" ? (m.avgOutputTps ?? 0) : Double(m.totalTokens) / 1000.0
                    PointMark(
                        x: .value(frontierXAxis == "tps" ? "Output tok/s" : "Total Tokens (K)", xVal),
                        y: .value("Success %", (m.successRate ?? 0) * 100)
                    )
                    .symbolSize(max(45, min(280, Double(m.attempts) * 1.4)))
                    .foregroundStyle(by: .value("Family", m.family))
                    .annotation(position: .top) {
                        Text(m.shortName ?? shorten(m.canonicalName))
                            .font(.system(size: 9))
                            .foregroundStyle(StudioTheme.textSecondary)
                    }
                }
                .chartYScale(domain: 0...105)
                .frame(height: 210)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private func modelCard(_ m: ModelCatalogEntryDTO) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(m.canonicalName)
                    .font(.caption.bold())
                    .lineLimit(1)
                    .foregroundStyle(StudioTheme.textPrimary)
                Spacer()
                if m.loadedCount > 0 {
                    Text("\(m.loadedCount) loaded")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(StudioTheme.statusHealthy.opacity(0.2))
                        .foregroundStyle(StudioTheme.statusHealthy)
                        .cornerRadius(4)
                }
            }
            Text("\(m.publisher) · \(m.distributionChannel)")
                .font(.caption2)
                .foregroundStyle(StudioTheme.textSecondary)

            HStack(spacing: 8) {
                if let p = m.totalParamsB {
                    let activeStr = m.activeParamsB.map { " (A\(Int($0))B)" } ?? ""
                    Text("\(Int(p))B\(activeStr)").font(.caption2.monospacedDigit()).foregroundStyle(StudioTheme.accentPrimary)
                }
                Text(m.alignmentProfile)
                    .font(.caption2)
                    .foregroundStyle(m.alignmentProfile == "modified_abliterated" ? StudioTheme.statusWarning : StudioTheme.textSecondary)
                Spacer()
                if m.policyEnforcement.wazirPolicyEnforced {
                    Label("Policy", systemImage: "shield.checkmark.fill")
                        .font(.caption2)
                        .foregroundStyle(StudioTheme.statusHealthy)
                }
            }

            // Token & Speed Telemetry Bar
            HStack(spacing: 8) {
                Text("In \(formatTokens(m.inputTokens ?? 0)) · Out \(formatTokens(m.outputTokens ?? 0))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(StudioTheme.accentCyan)
                Spacer()
                if let tps = m.avgOutputTps {
                    Text(String(format: "%.1f tok/s", tps))
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(StudioTheme.statusHealthy)
                }
                if let sr = m.successRate {
                    Text("\(Int((sr * 100).rounded()))% pass")
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(sr >= 0.5 ? StudioTheme.statusHealthy : StudioTheme.statusWarning)
                }
            }

            if let tasks = m.byTaskType, !tasks.isEmpty {
                HStack(spacing: 5) {
                    ForEach(tasks.prefix(3)) { t in
                        let rate = t.successRate ?? 0
                        let c: Color = rate >= 0.7 ? StudioTheme.statusHealthy : (rate >= 0.4 ? StudioTheme.statusWarning : StudioTheme.statusCritical)
                        Text("\(t.taskType) \(Int((rate * 100).rounded()))%")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(c.opacity(0.16))
                            .foregroundStyle(c)
                            .cornerRadius(4)
                    }
                    Spacer()
                }
            }

            if let reason = m.topFailureReason, (m.successRate ?? 1.0) < 0.65 {
                Text("Top issue: \(reason)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(StudioTheme.statusWarning)
                    .lineLimit(1)
            }

            HStack {
                Text("Deployments: \(m.deployments.count) · Runs: \(m.attempts)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(StudioTheme.textSecondary)
                Spacer()
                Button("Ask AI") {
                    store.openAnalystWithContext(m.canonicalName, prompt: "Analyze performance and task-type fit for model \(m.canonicalName)")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("Inspect") {
                    store.inspect(title: m.canonicalName, value: m)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .studioCard()
    }

    private func failureDriversCard(_ diag: FailureDiagnosticsDTO) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("HIGH FAILURE RATE DRIVERS & HOW TO FIX THEM", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(StudioTheme.statusWarning)
                Spacer()
                Text("\(diag.totalFailed)/\(diag.totalRuns) failed (\(Int((diag.overallFailureRate * 100).rounded()))%) · \(formatTokens(diag.totalWastedTokens)) wasted")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(StudioTheme.textSecondary)
                Button("Open Full Fix Playbook →") {
                    store.selectedNavigationItem = .optimization
                    Task { await store.analyzeOptimizationGoal("reliability") }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 310), spacing: 10)], spacing: 10) {
                ForEach(diag.rootCauses.prefix(3)) { rc in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(rc.title).font(.caption.bold()).foregroundStyle(StudioTheme.textPrimary).lineLimit(1)
                            Spacer()
                            Text("\(rc.failureCount) · \(formatTokens(rc.wastedTokens))")
                                .font(.caption2.bold().monospacedDigit())
                                .foregroundStyle(StudioTheme.statusCritical)
                        }
                        if let fix = rc.recommendedFixes.first {
                            Text("Fix: \(fix)")
                                .font(.caption2)
                                .foregroundStyle(StudioTheme.accentCyan)
                                .lineLimit(2)
                        }
                        HStack {
                            Spacer()
                            Button("Inspect") {
                                store.inspect(title: rc.title, value: rc)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .background(StudioTheme.panelBg)
                    .cornerRadius(8)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.borderSubtle, lineWidth: 1))
                }
            }
        }
        .studioCard()
    }

    private func shorten(_ s: String) -> String {
        let stripped = s.replacingOccurrences(of: "mlx-community/", with: "")
        return stripped.count > 22 ? String(stripped.prefix(19)) + "..." : stripped
    }

    private func formatTokens(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.2fM", Double(n) / 1_000_000.0) }
        if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1_000.0) }
        return "\(n)"
    }
}
