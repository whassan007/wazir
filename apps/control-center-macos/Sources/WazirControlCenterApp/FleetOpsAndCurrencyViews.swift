import SwiftUI
import WazirControlCenterCore

struct FleetLogsView: View {
    @Bindable var store: ControlCenterStore
    @State private var selectedLevel: String = "all"
    @State private var includeRemote: Bool = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("MULTI-MACHINE LLM SERVER LOGS")
                            .font(.headline)
                            .foregroundStyle(StudioTheme.textPrimary)
                        Text("Aggregated Ollama, LM Studio, MLX, vLLM, and Wazir logs across local and SSH nodes")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.textSecondary)
                    }
                    Spacer()
                    Toggle("Include Remote SSH", isOn: $includeRemote)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                    Picker("Level", selection: $selectedLevel) {
                        Text("All").tag("all")
                        Text("Errors").tag("error")
                        Text("Warnings").tag("warn")
                        Text("Info").tag("info")
                    }
                    .frame(width: 110)
                    .onChange(of: selectedLevel) { _, newVal in
                        Task { await store.loadFleetLogs(level: newVal) }
                    }
                    Button(store.isCollectingLogs ? "Collecting..." : "Collect Logs") {
                        Task { await store.collectFleetLogs(includeRemote: includeRemote) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isCollectingLogs)
                }

                if let stats = store.llmLogStats {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                        kpiCard("Total Logs", "\(stats.total)", StudioTheme.textPrimary)
                        kpiCard("Errors", "\(stats.byLevel["error"] ?? 0)", StudioTheme.statusCritical)
                        kpiCard("Warnings", "\(stats.byLevel["warn"] ?? 0)", StudioTheme.statusWarning)
                        kpiCard("Machines", "\(stats.byMachine.count)", StudioTheme.accentCyan)
                    }
                }

                ForEach(store.llmLogs.prefix(80)) { entry in
                    Button {
                        store.inspect(title: "\(entry.machine_id) · \(entry.runtime)", value: entry)
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Text(entry.level.uppercased())
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background((entry.level == "error" ? StudioTheme.statusCritical : (entry.level == "warn" ? StudioTheme.statusWarning : StudioTheme.accentCyan)).opacity(0.2))
                                .foregroundStyle(entry.level == "error" ? StudioTheme.statusCritical : (entry.level == "warn" ? StudioTheme.statusWarning : StudioTheme.accentCyan))
                                .cornerRadius(4)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(entry.machine_id) · \(entry.runtime) · \(String(entry.timestamp.prefix(19)))")
                                    .font(.caption2)
                                    .foregroundStyle(StudioTheme.textSecondary)
                                Text(entry.message)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(StudioTheme.textPrimary)
                                    .lineLimit(2)
                            }
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studioCard()
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .background(StudioTheme.canvasBg)
    }

    private func kpiCard(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(StudioTheme.textSecondary)
            Text(value).font(.title3.bold().monospacedDigit()).foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }
}

struct FleetLifecycleView: View {
    @Bindable var store: ControlCenterStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("UPDATES, CURRENCY & REMOTE MODEL CONTROL")
                            .font(.headline)
                            .foregroundStyle(StudioTheme.textPrimary)
                        Text("Detect outdated servers/models, run remote upgrades, and install recommended models")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.textSecondary)
                    }
                    Spacer()
                    Button(store.isCheckingCurrency ? "Checking..." : "Check Upstream Versions") {
                        Task { await store.loadFleetCurrency(online: true) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isCheckingCurrency)
                }

                if let job = store.activeOperationJob {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Operation: \(job.action) on \(job.machineId) — \(job.status) (\(job.progressPct)%)")
                            .font(.caption.bold())
                            .foregroundStyle(job.status == "failed" ? StudioTheme.statusCritical : StudioTheme.accentCyan)
                        Text(job.progressStatus).font(.caption2).foregroundStyle(StudioTheme.textSecondary)
                        if !job.stdout.isEmpty || !job.stderr.isEmpty {
                            Text(job.stderr.isEmpty ? job.stdout : job.stderr)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(StudioTheme.textPrimary)
                                .lineLimit(5)
                        }
                    }
                    .studioCard()
                }

                if let cur = store.fleetCurrency {
                    Text("Server Runtime Versions (\(cur.servers.count))")
                        .font(.subheadline.bold())
                        .foregroundStyle(StudioTheme.accentCyan)
                    ForEach(cur.servers) { s in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(s.machineName) · \(s.runtime)").font(.caption.bold()).foregroundStyle(StudioTheme.textPrimary)
                                Text("Installed: \(s.installedVersion ?? "unknown") · Latest: \(s.latestVersion ?? "n/a") · Status: \(s.status)")
                                    .font(.caption2)
                                    .foregroundStyle(StudioTheme.textSecondary)
                            }
                            Spacer()
                            Button("Dry Run") {
                                Task { await store.runRemoteServerUpgrade(machineId: s.machineId, runtime: s.runtime, dryRun: true) }
                            }.buttonStyle(.bordered).controlSize(.small)
                            Button("Upgrade") {
                                Task { await store.runRemoteServerUpgrade(machineId: s.machineId, runtime: s.runtime, dryRun: false) }
                            }.buttonStyle(.borderedProminent).controlSize(.small)
                        }
                        .studioCard()
                    }

                    Text("Installed Models (\(cur.models.count))")
                        .font(.subheadline.bold())
                        .foregroundStyle(StudioTheme.accentCyan)
                    ForEach(cur.models.prefix(30)) { m in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(m.modelName) (\(m.machineName))").font(.caption.bold()).foregroundStyle(StudioTheme.textPrimary)
                                Text("\(m.status) · \(m.reason)")
                                    .font(.caption2)
                                    .foregroundStyle(m.status == "up_to_date" ? StudioTheme.textSecondary : StudioTheme.statusWarning)
                            }
                            Spacer()
                            Button("Update") {
                                Task { await store.runRemoteModelAction(action: "update", machineId: m.machineId, modelName: m.modelName) }
                            }.buttonStyle(.bordered).controlSize(.small)
                            if let up = m.recommendedUpgrade {
                                Button("Upgrade → \(up)") {
                                    Task { await store.runRemoteModelAction(action: "upgrade", machineId: m.machineId, modelName: m.modelName, targetModelName: up) }
                                }.buttonStyle(.borderedProminent).controlSize(.small)
                            }
                            Button("Remove") {
                                Task { await store.runRemoteModelAction(action: "remove", machineId: m.machineId, modelName: m.modelName) }
                            }.buttonStyle(.bordered).controlSize(.small)
                        }
                        .studioCard()
                    }

                    if !cur.suggestions.isEmpty {
                        Text("Suggested New Models (\(cur.suggestions.count))")
                            .font(.subheadline.bold())
                            .foregroundStyle(StudioTheme.statusHealthy)
                        ForEach(cur.suggestions.prefix(12)) { sg in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(sg.modelId) → \(sg.machineName)").font(.caption.bold()).foregroundStyle(StudioTheme.textPrimary)
                                    Text("\(sg.fitStatus) · \(sg.rationale)").font(.caption2).foregroundStyle(StudioTheme.textSecondary)
                                }
                                Spacer()
                                Button("Install") {
                                    Task { await store.runRemoteModelAction(action: "pull", machineId: sg.machineId, modelName: sg.modelId) }
                                }.buttonStyle(.borderedProminent).controlSize(.small)
                            }
                            .studioCard()
                        }
                    }
                } else {
                    ProgressView("Checking Fleet Currency...")
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding()
        }
        .background(StudioTheme.canvasBg)
    }
}
