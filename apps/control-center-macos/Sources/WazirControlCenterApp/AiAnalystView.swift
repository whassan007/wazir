import Charts
import SwiftUI
import WazirControlCenterCore

struct AiAnalystView: View {
    @Bindable var store: ControlCenterStore
    @State private var selectedMode: String = "infrastructure"

    private let modes = [
        ("infrastructure", "Infrastructure"), ("performance", "Performance"), ("model", "Model"),
        ("context", "Context"), ("cost", "Cost"), ("failure", "Failure"),
        ("orchestration", "Orchestration"), ("quality", "Quality"), ("executive", "Executive")
    ]

    private let quickQuestions = [
        "Which project consumes the most tokens?",
        "Which machine is my most productive worker?",
        "Why are some runs failing?",
        "How can I reduce execution time?"
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("WAZIR AI INFRASTRUCTURE COPILOT")
                            .font(.headline)
                            .foregroundStyle(StudioTheme.textPrimary)
                        Text("Proactive intelligence briefing, anomaly detection, and evidence-cited analysis")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.textSecondary)
                    }
                    Spacer()
                    Picker("Mode", selection: $selectedMode) {
                        ForEach(modes, id: \.0) { m in Text(m.1).tag(m.0) }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 150)
                }

                if let ctx = store.analystContextLabel {
                    HStack {
                        Label("Context: \(ctx)", systemImage: "scope")
                            .font(.caption.bold())
                            .foregroundStyle(StudioTheme.accentCyan)
                        Spacer()
                        Button("Clear") { store.analystContextLabel = nil }
                            .buttonStyle(.borderless)
                    }
                    .studioCard()
                }

                // Proactive Default Briefing
                if let brief = store.analystBriefing {
                    briefingSection(brief)
                }

                // Natural-Language Query Bar
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        TextField("Ask about machines, models, projects, latency, or failures...", text: $store.analystQuestion)
                            .textFieldStyle(.roundedBorder)
                        Button("Analyze") {
                            Task { await store.askAnalyst() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(quickQuestions, id: \.self) { q in
                                Button(q) {
                                    store.analystQuestion = q
                                    Task { await store.askAnalyst() }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
                .studioCard()

                if let ans = store.analystAnswer {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(ans.summary)
                            .font(.subheadline.bold())
                            .foregroundStyle(StudioTheme.textPrimary)
                        if let chart = ans.chartSpec, !chart.items.isEmpty {
                            Text(chart.title).font(.caption.bold()).foregroundStyle(StudioTheme.textSecondary)
                            Chart(chart.items) { item in
                                BarMark(
                                    x: .value("Value", item.value),
                                    y: .value("Item", item.label)
                                )
                                .foregroundStyle(StudioTheme.accentPrimary)
                            }
                            .frame(height: CGFloat(min(8, chart.items.count) * 26 + 30))
                        }
                        ForEach(ans.claims) { c in
                            Label("\(c.text) (\(c.evidenceCount) records)", systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.accentCyan)
                        }
                    }
                    .studioCard()
                }
            }
            .padding()
        }
        .background(StudioTheme.canvasBg)
    }

    private func briefingSection(_ b: AnalystBriefingDTO) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Proactive Fleet Briefing", systemImage: "sparkles")
                    .font(.subheadline.bold())
                    .foregroundStyle(StudioTheme.accentCyan)
                Spacer()
                Text(b.measurementPeriod).font(.caption2).foregroundStyle(StudioTheme.textSecondary)
            }
            Text(b.fleetHealthSummary)
                .font(.callout)
                .foregroundStyle(StudioTheme.textPrimary)

            if let topP = b.topTokenProject {
                Text("Top Token Consumer: \(topP.projectId) (\(topP.tokens) tokens)")
                    .font(.caption.bold())
                    .foregroundStyle(StudioTheme.accentPrimary)
            }

            if !b.nextActions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(b.nextActions) { act in
                        Button(act.title) {
                            if let nav = ControlCenterStore.NavigationItem(rawValue: act.targetWorkspace) {
                                store.selectedNavigationItem = nav
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        .studioCard()
    }
}
