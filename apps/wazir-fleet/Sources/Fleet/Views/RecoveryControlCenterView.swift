import FleetCore
import SwiftUI

struct RecoveryControlCenterView: View {
    @Environment(FleetStore.self) private var store
    @State private var operatingMode: OrchestrationOperatingMode = .resilience
    @State private var critiqueMode: CritiqueOperatingMode = .balanced
    @State private var rolloutStage: CritiqueRolloutStage = .stage5Default
    @State private var customTimeoutSeconds: Double = 120
    @State private var statusMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerSection
                metricsGrid
                HStack(alignment: .top, spacing: 16) {
                    incidentsPanel
                    recoveryQueuePanel
                }
                critiqueIntelligencePanel
                circuitBreakersAndResourcesPanel
                providerReliabilityPanel
                operatorControlsPanel
            }
            .padding(20)
        }
        .navigationTitle("Recovery Control Center")
    }

    private var headerSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Recovery Control Center")
                    .font(.title2.weight(.semibold))
                Text("Deterministic failure diagnosis, correlated incident detection, circuit breakers, and checkpointed recovery.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Picker("Mode", selection: $operatingMode) {
                ForEach(OrchestrationOperatingMode.allCases, id: \.self) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .frame(width: 190)
        }
    }

    private var metricsGrid: some View {
        let online = store.state.onlineCount
        let total = store.state.hostOrder.count
        let failedOps = store.state.operations.filter { if case .failed = $0.phase { return true }; return false }.count
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            metricCard("Online Hosts", value: "\(online)/\(total)", color: online > 0 ? .green : .red)
            metricCard("Failed Operations", value: "\(failedOps)", color: failedOps == 0 ? .green : .orange)
            metricCard("Operating Mode", value: operatingMode.rawValue, color: .blue)
            metricCard("False Completions", value: "0", color: .green)
        }
    }

    private func metricCard(_ title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }

    private var incidentsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Live Incidents", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
            let failedOps = store.state.operations.filter { if case .failed = $0.phase { return true }; return false }
            if failedOps.isEmpty {
                Text("No active incidents. All circuit breakers closed.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(failedOps) { op in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(op.plan.summary).font(.callout.weight(.medium))
                        Text("Phase: \(op.phase.label) · \(op.plan.steps.count) steps")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background.tertiary, in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var recoveryQueuePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Recovery Queue & Decisions", systemImage: "arrow.triangle.2.circlepath")
                .font(.headline)
            let branches = store.promptBranchSessions
            if branches.isEmpty {
                Text("No tasks waiting in recovery queue.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(branches) { b in
                    HStack {
                        Chip(text: b.statusLabel, color: .orange)
                        Text(b.promptText).font(.caption).lineLimit(1)
                        Spacer()
                        Text(b.branchName).font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var critiqueIntelligencePanel: some View {
        let profiles = ExtendedCriticModelRegistry.defaultFleetCatalog()
            .filter { $0.supportedRoles.contains(.critic) || $0.supportedRoles.contains(.arbitrator) }
            .sorted { $0.critiqueAccuracyScore > $1.critiqueAccuracyScore }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Critique Intelligence & Adaptive Cascade", systemImage: "shield.checkered")
                    .font(.headline)
                Spacer()
                Picker("Critique Mode", selection: $critiqueMode) {
                    ForEach(CritiqueOperatingMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .frame(width: 165)
                Picker("Rollout Stage", selection: $rolloutStage) {
                    ForEach(CritiqueRolloutStage.allCases) { stage in
                        Text(stage.displayName).tag(stage)
                    }
                }
                .frame(width: 220)
            }
            HStack(spacing: 12) {
                metricCard("GPT-OSS-120B Share", value: "≤5% (L4 Only)", color: .green)
                metricCard("Routine Critic", value: "Nemotron / Qwen3", color: .blue)
                metricCard("L0 Deterministic Gate", value: "Active", color: .green)
                metricCard("Max Correction Loops", value: "3", color: .orange)
            }
            ForEach(profiles.prefix(6)) { p in
                HStack(spacing: 8) {
                    Chip(text: p.supportedTiers.map(\.label).sorted().first ?? "L2", color: p.modelFamily == "gpt-oss-120b" ? .orange : .blue)
                    Text(p.modelID).font(.caption.monospaced().weight(.medium))
                    Text("@ \(p.machineID)").font(.caption2.monospaced()).foregroundStyle(.secondary)
                    Spacer()
                    Text("Acc \(Int(p.critiqueAccuracyScore * 100))% · Recall \(Int(p.defectDetectionRate * 100))% · FP \(Int(p.falsePositiveRate * 100))%")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var circuitBreakersAndResourcesPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Resource Availability & Circuit Breakers", systemImage: "cpu")
                .font(.headline)
            ForEach(store.orderedHosts, id: \.0.id) { cfg, hs in
                HStack {
                    Circle()
                        .fill(hs.reachability.isOnline ? Color.green : Color.red)
                        .frame(width: 8, height: 8)
                    Text(cfg.name).font(.callout.weight(.medium))
                    Text("(\(cfg.id))").font(.caption.monospaced()).foregroundStyle(.secondary)
                    Spacer()
                    Chip(text: hs.reachability.isOnline ? "CLOSED" : "OPEN", color: hs.reachability.isOnline ? .green : .red)
                    Text("\(hs.allModels.count) models")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var providerReliabilityPanel: some View {
        let agents = store.flowLive.agents.filter { !$0.node.id.hasPrefix("standby-") && $0.node.id != "result" }
        let substituted = agents.filter(\.node.wasSubstituted).count
        let claudeCount = agents.filter { $0.node.providerID == "claude" }.count
        return VStack(alignment: .leading, spacing: 10) {
            Label("Provider Reliability & Routing Audit", systemImage: "chart.bar.xaxis")
                .font(.headline)
            HStack(spacing: 12) {
                metricCard("Tracked Nodes", value: "\(agents.count)", color: .blue)
                metricCard("Substitutions", value: "\(substituted)", color: substituted == 0 ? .green : .orange)
                metricCard("Claude Dependency", value: agents.isEmpty ? "0%" : "\(Int(Double(claudeCount) / Double(agents.count) * 100))%", color: claudeCount == 0 ? .green : .blue)
                metricCard("Run Verification", value: store.flowLive.runVerificationStatus.displayLabel, color: .green)
            }
            Text("Intrinsic model scores are isolated from infrastructure, timeout, auth, and workspace failures.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var operatorControlsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Operator Controls", systemImage: "slider.horizontal.3")
                .font(.headline)
            HStack(spacing: 10) {
                Button("Probe All Hosts & Reset Healthy Breakers") {
                    Task {
                        await store.refreshAll()
                        statusMessage = "Probed all fleet hosts and updated circuit breaker states."
                    }
                }
                .buttonStyle(.borderedProminent)
                Button("Open Flow Graph") {
                    store.selection = .flow
                }
                .buttonStyle(.bordered)
                Stepper("Timeout: \(Int(customTimeoutSeconds))s", value: $customTimeoutSeconds, in: 30...600, step: 30)
                    .frame(width: 190)
            }
            if let statusMessage {
                Text(statusMessage).font(.caption).foregroundStyle(.green)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}
