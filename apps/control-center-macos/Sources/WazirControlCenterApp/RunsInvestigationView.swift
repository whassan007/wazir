import Charts
import SwiftUI
import WazirControlCenterCore

struct RunsInvestigationView: View {
    @Bindable var store: ControlCenterStore
    @State private var statusFilter: String = "all"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("EXECUTION INVESTIGATION & REPLAY")
                            .font(.headline)
                            .foregroundStyle(StudioTheme.textPrimary)
                        Text("Human-readable execution attempts with project attribution, token accounting, and failure evidence")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.textSecondary)
                    }
                    Spacer()
                    Picker("Status", selection: $statusFilter) {
                        Text("All").tag("all")
                        Text("Completed").tag("completed")
                        Text("Failed").tag("failed")
                    }
                    .pickerStyle(.menu)
                    .frame(width: 120)
                }

                if let inv = store.runsInvestigation {
                    let filtered = inv.runs.filter { statusFilter == "all" || $0.status == statusFilter }
                    Text("Showing \(filtered.count) of \(inv.totalMatched) matched runs")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.textSecondary)

                    ForEach(filtered.prefix(60)) { run in
                        let ok = run.status == "completed" || run.status == "succeeded"
                        let color = ok ? StudioTheme.statusHealthy : StudioTheme.statusCritical
                        HStack(spacing: 12) {
                            Circle().fill(color).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(run.projectId)
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(StudioTheme.accentPrimary.opacity(0.18))
                                        .foregroundStyle(StudioTheme.accentPrimary)
                                        .cornerRadius(4)
                                    Text(run.objective)
                                        .font(.subheadline.bold())
                                        .lineLimit(1)
                                        .foregroundStyle(StudioTheme.textPrimary)
                                }
                                Text("\(run.machineId) · \(run.modelId) · \(run.pattern) · \(run.tokens) tok\(run.tps.map { String(format: " · %.1f tok/s", $0) } ?? "")\(run.durationMs.map { " · \(Int($0))ms" } ?? "")")
                                    .font(.caption2)
                                    .foregroundStyle(StudioTheme.textSecondary)
                                if let err = run.error, !err.isEmpty {
                                    Text(err).font(.caption2).lineLimit(1).foregroundStyle(StudioTheme.statusCritical)
                                }
                            }
                            Spacer()
                            Button("Inspect & Replay") {
                                Task { await store.loadRunReplay(id: run.id) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .studioCard()
                    }
                } else {
                    ProgressView("Loading Execution Investigation...")
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding()
        }
        .background(StudioTheme.canvasBg)
    }
}
