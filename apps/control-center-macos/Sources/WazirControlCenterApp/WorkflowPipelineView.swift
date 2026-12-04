import SwiftUI
import WazirControlCenterCore

struct WorkflowPipelineView: View {
    @Bindable var store: ControlCenterStore
    @State private var objective: String = "Audit distributed fleet health and optimize token routing"
    @State private var orchestrator: String = "gemini"
    @State private var pattern: String = "fan_out_fan_in"
    @State private var mode: String = "Draft"

    private let patterns = [
        "sequential", "fan_out_fan_in", "planner_executor_reviewer", "evaluator_optimizer",
        "model_competition", "hierarchical_agents", "independent_peer_review",
        "adaptive_routing", "dag", "meta_optimization"
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("WAZIR WATER-PIPELINE WORKFLOW STUDIO")
                            .font(.headline)
                            .foregroundStyle(StudioTheme.textPrimary)
                        Text("Industrial SCADA-inspired orchestration pipeline across reservoirs, pumps, manifolds, processing plants, and filtration gates")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.textSecondary)
                    }
                    Spacer()
                    Picker("Mode", selection: $mode) {
                        ForEach(["Draft", "Validate", "Simulate", "Deploy", "Monitor", "Compare"], id: \.self) { m in
                            Text(m).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 380)
                }

                // Prompt-to-Workflow Generator
                VStack(alignment: .leading, spacing: 10) {
                    Text("Prompt-to-Workflow Generator")
                        .font(.subheadline.bold())
                        .foregroundStyle(StudioTheme.textPrimary)
                    HStack(spacing: 10) {
                        TextField("Enter orchestration objective...", text: $objective)
                            .textFieldStyle(.roundedBorder)
                        Picker("Orchestrator", selection: $orchestrator) {
                            Text("Gemini").tag("gemini")
                            Text("DeepSeek Meta-Harness").tag("deepseek_meta_harness")
                            Text("Local").tag("local")
                        }
                        .frame(width: 170)
                        Picker("Pattern", selection: $pattern) {
                            ForEach(patterns, id: \.self) { p in
                                Text(p).tag(p)
                            }
                        }
                        .frame(width: 180)
                        Button("Generate Pipeline") {
                            Task { await store.generateWorkflowFromPrompt(objective: objective, orchestrator: orchestrator, pattern: pattern) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .studioCard()

                // 2D Water Pipeline Canvas
                pipelineCanvas

                if let wf = store.generatedWorkflow {
                    Text(wf.rationale)
                        .font(.caption)
                        .foregroundStyle(StudioTheme.accentCyan)
                        .studioCard()
                }
            }
            .padding()
        }
        .background(StudioTheme.canvasBg)
    }

    private var pipelineCanvas: some View {
        let nodes = store.generatedWorkflow?.nodes ?? [
            WorkflowPipelineNodeDTO(id: "reservoir_in", kind: "reservoir_in", label: "Objective Reservoir", detail: "User prompt & constraints"),
            WorkflowPipelineNodeDTO(id: "pump_orch", kind: "pump", label: "Control Pump (\(orchestrator))", detail: pattern),
            WorkflowPipelineNodeDTO(id: "manifold", kind: "manifold", label: "Distribution Manifold", detail: "Parallel shard split"),
            WorkflowPipelineNodeDTO(id: "plant_gx10", kind: "plant", label: "GX10 Plant", detail: "121GB · qwen3-coder:30b"),
            WorkflowPipelineNodeDTO(id: "filter_qa", kind: "filter_gate", label: "Verification Gate", detail: "Policy + QA"),
            WorkflowPipelineNodeDTO(id: "reservoir_out", kind: "reservoir_out", label: "Verified Output", detail: "Learning feedback")
        ]

        return VStack(alignment: .leading, spacing: 10) {
            Text("2D Process-Control Pipeline (\(mode) Mode)")
                .font(.subheadline.bold())
                .foregroundStyle(StudioTheme.textPrimary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(Array(nodes.enumerated()), id: \.element.id) { idx, node in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Image(systemName: iconForKind(node.kind))
                                    .foregroundStyle(colorForKind(node.kind))
                                Text(node.kind.uppercased())
                                    .font(.caption2.bold())
                                    .foregroundStyle(colorForKind(node.kind))
                            }
                            Text(node.label)
                                .font(.caption.bold())
                                .foregroundStyle(StudioTheme.textPrimary)
                            Text(node.detail)
                                .font(.caption2)
                                .foregroundStyle(StudioTheme.textSecondary)
                                .lineLimit(2)
                        }
                        .frame(width: 155, alignment: .leading)
                        .studioCard()
                        .onTapGesture {
                            store.inspect(title: node.label, value: node)
                        }

                        if idx < nodes.count - 1 {
                            Image(systemName: "arrow.right.circle.fill")
                                .foregroundStyle(StudioTheme.accentCyan)
                        }
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .studioCard()
    }

    private func iconForKind(_ kind: String) -> String {
        switch kind {
        case "reservoir_in": return "cylinder.split.1x2"
        case "pump": return "gauge.with.dots.needle.67percent"
        case "manifold": return "arrow.triangle.branch"
        case "plant": return "cpu"
        case "filter_gate": return "checkmark.shield"
        default: return "tray.full"
        }
    }

    private func colorForKind(_ kind: String) -> Color {
        switch kind {
        case "reservoir_in": return StudioTheme.accentPrimary
        case "pump": return StudioTheme.accentViolet
        case "manifold": return StudioTheme.accentCyan
        case "plant": return StudioTheme.statusInfo
        case "filter_gate": return StudioTheme.statusHealthy
        default: return StudioTheme.statusHealthy
        }
    }
}
