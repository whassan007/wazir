import Charts
import SwiftUI
import WazirControlCenterCore

struct OptimizationLabView: View {
    @Bindable var store: ControlCenterStore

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
                        Text("Empirical candidate comparison with mandatory security, correctness, and verification gates")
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
}
