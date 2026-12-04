import AppKit
import Charts
import SwiftUI
import WazirControlCenterCore

struct OptimizationLabView: View {
    @Bindable var store: ControlCenterStore
    @State private var diagFilter: String = "all" // all | critical | hotspots
    @State private var copiedFixId: String?

    private let goals = [
        ("balanced", "Balanced"),
        ("speed", "Speed"),
        ("token_efficiency", "Token Efficiency"),
        ("cost", "Cost"),
        ("quality", "Quality"),
        ("infrastructure", "Infrastructure"),
        ("reliability", "Reliability")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("GOAL-BASED OPTIMIZATION LAB")
                            .font(.headline)
                            .foregroundStyle(StudioTheme.textPrimary)
                        Text("Root-cause failure diagnosis, empirical candidate comparison, and mandatory verification gates")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.textSecondary)
                    }
                    Spacer()
                    Picker("Goal", selection: $store.selectedOptimizationGoal) {
                        ForEach(goals, id: \.0) { g in
                            Text(g.1).tag(g.0)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 170)
                    .onChange(of: store.selectedOptimizationGoal) { _, newGoal in
                        Task { await store.analyzeOptimizationGoal(newGoal) }
                    }
                }

                if let opt = store.goalOptimization {
                    HStack(spacing: 8) {
                        Text("Mandatory Gates:").font(.caption.bold()).foregroundStyle(StudioTheme.textSecondary)
                        ForEach(opt.mandatoryGates, id: \.self) { gate in
                            Label(gate, systemImage: "checkmark.shield.fill")
                                .font(.caption2)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(StudioTheme.statusHealthy.opacity(0.15))
                                .foregroundStyle(StudioTheme.statusHealthy)
                                .cornerRadius(4)
                        }
                    }

                    if let diag = opt.failureDiagnostics, diag.totalFailed > 0 {
                        failureDiagnosticsSection(diag)
                    }

                    if !opt.paretoPoints.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Machine Latency vs Success Rate (Pareto View)")
                                .font(.subheadline.bold())
                                .foregroundStyle(StudioTheme.textPrimary)
                            Chart(opt.paretoPoints) { pt in
                                PointMark(
                                    x: .value("Latency (ms)", pt.avgLatencyMs),
                                    y: .value("Success %", pt.successRate * 100)
                                )
                                .foregroundStyle(StudioTheme.accentCyan)
                                .annotation(position: .top) {
                                    Text(pt.label).font(.caption2).foregroundStyle(StudioTheme.textSecondary)
                                }
                            }
                            .frame(height: 170)
                        }
                        .studioCard()
                    }

                    Text("Optimization Candidates (\(opt.candidates.count))")
                        .font(.subheadline.bold())
                        .foregroundStyle(StudioTheme.accentCyan)

                    ForEach(opt.candidates) { c in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(c.title).font(.subheadline.bold()).foregroundStyle(StudioTheme.textPrimary)
                                Spacer()
                                Text(c.evidenceStatus == "measured" ? "Measured (\(c.sampleSize) samples)" : "Experiment Recommended (\(c.sampleSize) samples)")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background((c.evidenceStatus == "measured" ? StudioTheme.statusHealthy : StudioTheme.statusWarning).opacity(0.2))
                                    .foregroundStyle(c.evidenceStatus == "measured" ? StudioTheme.statusHealthy : StudioTheme.statusWarning)
                                    .cornerRadius(4)
                            }
                            Text("Current: \(c.baselineMetric)").font(.caption2.monospaced()).foregroundStyle(StudioTheme.textSecondary)
                            Text("Candidate: \(c.candidateAction)").font(.caption2.monospaced()).foregroundStyle(StudioTheme.accentCyan)
                            HStack(spacing: 8) {
                                Button("Inspect Evidence") { store.inspect(title: c.title, value: c) }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                Button("Approve") { Task { await store.applyOptimizationAction(id: c.id, action: "approved") } }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                Button("Reject") { Task { await store.applyOptimizationAction(id: c.id, action: "rejected") } }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                Spacer()
                                Text("State: \(c.lifecycleState)").font(.caption2).foregroundStyle(StudioTheme.textSecondary)
                            }
                        }
                        .studioCard()
                    }
                } else {
                    ProgressView("Analyzing Optimization Goals...")
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding()
        }
        .background(StudioTheme.canvasBg)
    }

    @ViewBuilder
    private func failureDiagnosticsSection(_ diag: FailureDiagnosticsDTO) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("HIGH FAILURE RATE ROOT-CAUSE DIAGNOSIS & FIX PLAYBOOK")
                    .font(.subheadline.bold())
                    .foregroundStyle(StudioTheme.statusWarning)
                Spacer()
                Picker("Filter", selection: $diagFilter) {
                    Text("All Issues").tag("all")
                    Text("Critical Only").tag("critical")
                    Text("Model Hotspots").tag("hotspots")
                }
                .pickerStyle(.segmented)
                .frame(width: 280)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 10)], spacing: 10) {
                diagKpi("Overall Failure Rate", "\(Int((diag.overallFailureRate * 100).rounded()))%", "\(diag.totalFailed)/\(diag.totalRuns) runs", StudioTheme.statusCritical)
                diagKpi("Wasted Tokens", formatTokens(diag.totalWastedTokens), "\(Int((diag.wastedTokenShare * 100).rounded()))% of all tokens", StudioTheme.statusWarning)
                if let top = diag.rootCauses.first {
                    diagKpi("#1 Root Cause", "\(top.failureCount) failures", top.title, StudioTheme.accentPrimary)
                }
                if let hs = diag.hotspots.first {
                    diagKpi("#1 Failing Hotspot", "\(Int((hs.failureRate * 100).rounded()))% fail", "\(hs.shortModel) · \(hs.taskType)", StudioTheme.accentViolet)
                }
            }

            if !diag.rootCauses.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Failure Volume by Root Cause")
                        .font(.caption.bold())
                        .foregroundStyle(StudioTheme.textPrimary)
                    Chart(diag.rootCauses.prefix(8)) { rc in
                        BarMark(
                            x: .value("Failures", rc.failureCount),
                            y: .value("Cause", rc.title)
                        )
                        .foregroundStyle(severityColor(rc.severity))
                        .annotation(position: .trailing) {
                            Text("\(rc.failureCount) (\(formatTokens(rc.wastedTokens)) tok)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(StudioTheme.textSecondary)
                        }
                    }
                    .frame(height: CGFloat(min(8, diag.rootCauses.count) * 28 + 26))
                }
                .studioCard()

                let shownCauses = diagFilter == "critical"
                    ? diag.rootCauses.filter { $0.severity == "critical" }
                    : diag.rootCauses
                if diagFilter != "hotspots" {
                    ForEach(shownCauses.prefix(6)) { rc in
                        rootCauseCard(rc)
                    }
                }
            }

            if !diag.hotspots.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("High-Failure Model × Task Hotspots")
                        .font(.caption.bold())
                        .foregroundStyle(StudioTheme.accentCyan)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 10)], spacing: 10) {
                        ForEach(diag.hotspots.prefix(6)) { hs in
                            hotspotCard(hs)
                        }
                    }
                }
            }
        }
    }

    private func diagKpi(_ title: String, _ value: String, _ sub: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2).foregroundStyle(StudioTheme.textSecondary)
            Text(value).font(.title3.bold().monospacedDigit()).foregroundStyle(color).lineLimit(1)
            Text(sub).font(.caption2).foregroundStyle(StudioTheme.textSecondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private func rootCauseCard(_ rc: FailureRootCauseDTO) -> some View {
        let sevColor = severityColor(rc.severity)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(rc.severity.uppercased())
                    .font(.caption2.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(sevColor.opacity(0.2))
                    .foregroundStyle(sevColor)
                    .cornerRadius(4)
                Text(rc.title)
                    .font(.subheadline.bold())
                    .foregroundStyle(StudioTheme.textPrimary)
                Spacer()
                Text("\(rc.failureCount) failures (\(Int((rc.shareOfFailures * 100).rounded()))%) · \(formatTokens(rc.wastedTokens)) wasted")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(StudioTheme.statusWarning)
            }

            Text(rc.whyItHappens)
                .font(.caption)
                .foregroundStyle(StudioTheme.textSecondary)

            if let sample = rc.sampleErrors.first {
                Text(sample)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(StudioTheme.statusCritical)
                    .lineLimit(2)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(StudioTheme.panelBg)
                    .cornerRadius(5)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("HOW TO FIX — STEP-BY-STEP GUIDE", systemImage: "wrench.and.screwdriver.fill")
                        .font(.caption.bold())
                        .foregroundStyle(StudioTheme.statusHealthy)
                    Spacer()
                    Text(rc.expectedImpact)
                        .font(.caption2.bold())
                        .foregroundStyle(StudioTheme.statusHealthy)
                }
                ForEach(Array(rc.recommendedFixes.enumerated()), id: \.offset) { idx, fix in
                    Text("\(idx + 1). \(fix)")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.textPrimary)
                }
                if let snippet = rc.fixSnippet, !snippet.isEmpty {
                    HStack(spacing: 8) {
                        Text(snippet)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(StudioTheme.accentCyan)
                            .lineLimit(2)
                        Spacer()
                        Button(copiedFixId == rc.id ? "Copied" : "Copy Fix") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(snippet, forType: .string)
                            copiedFixId = rc.id
                            Task {
                                try? await Task.sleep(nanoseconds: 1_500_000_000)
                                if copiedFixId == rc.id { copiedFixId = nil }
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(8)
                    .background(StudioTheme.canvasBg.opacity(0.6))
                    .cornerRadius(6)
                }
            }
            .padding(10)
            .background(StudioTheme.statusHealthy.opacity(0.08))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.statusHealthy.opacity(0.35), lineWidth: 1))
            .cornerRadius(8)

            HStack {
                Text("Affected: \(rc.topTasks.joined(separator: ", ")) · \(rc.topMachines.joined(separator: ", "))")
                    .font(.caption2)
                    .foregroundStyle(StudioTheme.textSecondary)
                    .lineLimit(1)
                Spacer()
                Button("Ask AI How to Fix") {
                    store.openAnalystWithContext(
                        rc.title,
                        prompt: "Give me an exact step-by-step fix for '\(rc.title)' affecting \(rc.topModels.joined(separator: ", "))",
                        mode: "failure"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("Inspect Evidence") {
                    store.inspect(title: rc.title, value: rc)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .studioCard()
    }

    private func hotspotCard(_ hs: FailureHotspotDTO) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(hs.shortModel) · \(hs.taskType)")
                    .font(.caption.bold())
                    .foregroundStyle(StudioTheme.textPrimary)
                    .lineLimit(1)
                Spacer()
                Text("\(Int((hs.failureRate * 100).rounded()))% fail (\(hs.failed)/\(hs.attempts))")
                    .font(.caption2.bold().monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(StudioTheme.statusCritical.opacity(0.2))
                    .foregroundStyle(StudioTheme.statusCritical)
                    .cornerRadius(4)
            }
            Text("Cause: \(hs.dominantCause) · \(formatTokens(hs.wastedTokens)) wasted")
                .font(.caption2)
                .foregroundStyle(StudioTheme.textSecondary)
            if let alt = hs.betterAlternative {
                Text("Better alternative: \(alt)")
                    .font(.caption2.bold())
                    .foregroundStyle(StudioTheme.statusHealthy)
            }
            Text("Fix: \(hs.suggestedAction)")
                .font(.caption2)
                .foregroundStyle(StudioTheme.accentCyan)
                .lineLimit(2)
            HStack {
                Spacer()
                Button("Inspect") {
                    store.inspect(title: "\(hs.shortModel) · \(hs.taskType)", value: hs)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .studioCard()
    }

    private func severityColor(_ sev: String) -> Color {
        switch sev {
        case "critical": return StudioTheme.statusCritical
        case "high": return StudioTheme.statusWarning
        default: return StudioTheme.accentCyan
        }
    }

    private func formatTokens(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.2fM", Double(n) / 1_000_000.0) }
        if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1_000.0) }
        return "\(n)"
    }
}
