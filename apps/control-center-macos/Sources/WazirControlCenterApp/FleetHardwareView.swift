import SwiftUI
import WazirControlCenterCore

struct FleetHardwareView: View {
    @Bindable var store: ControlCenterStore
    @State private var grouping: String = "memory"
    @State private var showDataQuality = false
    @State private var fitMachineId: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerBar

                if let fleet = store.canonicalFleet {
                    let groups = groupedMachines(fleet.machines)
                    ForEach(groups, id: \.0) { band, items in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(band)
                                    .font(.subheadline.bold())
                                    .foregroundStyle(StudioTheme.accentCyan)
                                Text("(\(items.count))")
                                    .font(.caption)
                                    .foregroundStyle(StudioTheme.textSecondary)
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 12)], spacing: 12) {
                                ForEach(items) { m in
                                    machineCard(m)
                                }
                            }
                        }
                    }

                    if !fleet.agentExecutionSources.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Non-LLM Execution Sources & Agents (Separated from Hardware)")
                                .font(.subheadline.bold())
                                .foregroundStyle(StudioTheme.accentViolet)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 10)], spacing: 10) {
                                ForEach(fleet.agentExecutionSources) { src in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(src.id).font(.caption.bold()).foregroundStyle(StudioTheme.textPrimary)
                                        Text("\(src.kind) · \(src.runs) runs").font(.caption2).foregroundStyle(StudioTheme.textSecondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(8)
                                    .background(StudioTheme.panelBg)
                                    .cornerRadius(6)
                                }
                            }
                        }
                        .studioCard()
                    }
                } else {
                    ProgressView("Loading Canonical Hardware Fleet...")
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding()
        }
        .background(StudioTheme.canvasBg)
        .sheet(isPresented: $showDataQuality) {
            dataQualitySheet
        }
        .sheet(isPresented: Binding(get: { fitMachineId != nil }, set: { if !$0 { fitMachineId = nil } })) {
            modelFitSheet
        }
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("CANONICAL FLEET & MEMORY CAPACITY")
                    .font(.headline)
                    .foregroundStyle(StudioTheme.textPrimary)
                Text("Grouped by accelerator-accessible memory; unified memory is never double-counted")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.textSecondary)
            }
            Spacer()
            Picker("Group", selection: $grouping) {
                Text("Memory Band").tag("memory")
                Text("Architecture").tag("arch")
                Text("OS").tag("os")
                Text("Availability").tag("status")
            }
            .pickerStyle(.menu)
            .frame(width: 140)

            Button("Data Quality") { showDataQuality = true }
                .buttonStyle(.bordered)

            Button("Discover") {
                store.discoverFleet()
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func machineCard(_ m: CanonicalMachineDTO) -> some View {
        let cap = m.ramGb ?? m.vramGb ?? 0
        let usedPct = cap > 0 ? min(1.0, m.loadedMemoryGb / cap) : 0
        let statusColor = m.status == "online" ? StudioTheme.statusHealthy : StudioTheme.statusWarning

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: m.platform == "darwin" ? "desktopcomputer" : "server.rack")
                    .foregroundStyle(StudioTheme.accentCyan)
                VStack(alignment: .leading, spacing: 1) {
                    Text(m.name).font(.subheadline.bold()).foregroundStyle(StudioTheme.textPrimary)
                    Text("\(m.arch) · \(m.platform) · \(m.memoryType)")
                        .font(.caption2)
                        .foregroundStyle(StudioTheme.textSecondary)
                }
                Spacer()
                Text(m.status)
                    .font(.caption2.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(statusColor.opacity(0.2))
                    .foregroundStyle(statusColor)
                    .cornerRadius(4)
            }

            if let acc = m.accelerator {
                Text(acc).font(.caption2).lineLimit(1).foregroundStyle(StudioTheme.textSecondary)
            }

            // Stacked Memory Bar
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Memory: \(cap > 0 ? "\(Int(cap)) GB" : "Unknown")")
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(StudioTheme.textPrimary)
                    Spacer()
                    if let avail = m.availableMemoryGb {
                        Text("\(String(format: "%.1f", avail)) GB free")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(StudioTheme.statusHealthy)
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4).fill(StudioTheme.panelBg)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(StudioTheme.accentPrimary)
                            .frame(width: geo.size.width * usedPct)
                    }
                }
                .frame(height: 8)
            }

            HStack(spacing: 10) {
                Text("Runs: \(m.totalRuns)").font(.caption2.monospacedDigit()).foregroundStyle(StudioTheme.textSecondary)
                if let sr = m.successRate {
                    Text("Pass: \(Int((sr * 100).rounded()))%").font(.caption2.monospacedDigit()).foregroundStyle(StudioTheme.statusHealthy)
                }
                if let tps = m.avgTps {
                    Text(String(format: "%.1f tok/s", tps)).font(.caption2.bold().monospacedDigit()).foregroundStyle(StudioTheme.accentCyan)
                }
                Spacer()
                Button("Check Fit") {
                    fitMachineId = m.id
                    Task { await store.evaluateModelFit(machineId: m.id) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("Inspect") {
                    store.inspect(title: m.name, value: m)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .studioCard()
    }

    private func groupedMachines(_ machines: [CanonicalMachineDTO]) -> [(String, [CanonicalMachineDTO])] {
        let dict = Dictionary(grouping: machines) { m -> String in
            switch grouping {
            case "arch": return m.arch
            case "os": return m.platform
            case "status": return m.status
            default: return m.memoryBand
            }
        }
        return dict.sorted { $0.key < $1.key }
    }

    private var dataQualitySheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Infrastructure Identity & Data Quality")
                    .font(.headline)
                Spacer()
                Button("Close") { showDataQuality = false }
            }
            if let dq = store.dataQuality {
                Text("Raw Machine Records: \(dq.rawMachineCount) → Canonical Machines: \(dq.canonicalMachineCount)")
                    .font(.subheadline.bold())
                Text("Telemetry Coverage: Tokens \(dq.telemetryCoverage.pctWithTokens)% · Duration \(dq.telemetryCoverage.pctWithDuration)% · Project \(dq.telemetryCoverage.pctWithProject)%")
                    .font(.caption)
                Divider()
                Text("Resolved Duplicates").font(.subheadline.bold())
                List(dq.resolvedDuplicates) { dup in
                    VStack(alignment: .leading) {
                        Text(dup.canonicalName).font(.caption.bold())
                        Text("Merged: \(dup.mergedIds.joined(separator: ", "))").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            } else {
                ProgressView("Loading Data Quality...")
            }
        }
        .padding()
        .frame(width: 560, height: 420)
    }

    private var modelFitSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Model Deployment Eligibility: \(fitMachineId ?? "")")
                    .font(.headline)
                Spacer()
                Button("Close") { fitMachineId = nil }
            }
            if let fit = store.modelFitResults {
                List(fit.results.prefix(30)) { r in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(r.modelId).font(.caption.bold())
                            Text(r.reason).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(r.fitStatus)
                            .font(.caption2.bold())
                            .foregroundStyle(r.fitStatus == "fits_comfortably" ? StudioTheme.statusHealthy : StudioTheme.statusWarning)
                    }
                }
            } else {
                ProgressView("Evaluating model memory fit...")
            }
        }
        .padding()
        .frame(width: 580, height: 440)
    }
}
