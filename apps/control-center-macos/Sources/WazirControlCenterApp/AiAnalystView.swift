import Charts
import SwiftUI
import WazirControlCenterCore

struct AiAnalystView: View {
    @Bindable var store: ControlCenterStore

    private let modes = [
        ("failure", "Failure"), ("model", "Model"), ("performance", "Performance"),
        ("infrastructure", "Infrastructure"), ("cost", "Cost"), ("context", "Context"),
        ("orchestration", "Orchestration"), ("quality", "Quality"), ("executive", "Executive")
    ]

    private let quickQuestions = [
        "Why are runs failing and how do I fix them?",
        "Which models perform best by task type?",
        "Which project wastes the most tokens?",
        "What are my fastest models (tok/s)?"
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("WAZIR AI INFRASTRUCTURE COPILOT")
                            .font(.headline)
                            .foregroundStyle(StudioTheme.textPrimary)
                        Text("Proactive intelligence briefing, root-cause failure diagnosis, and evidence-cited fixes")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.textSecondary)
                    }
                    Spacer()
                    Picker("Mode", selection: $store.selectedAnalystMode) {
                        ForEach(modes, id: \.0) { m in Text(m.1).tag(m.0) }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 155)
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
                        TextField("Ask about failures, models, tok/s, projects, or fixes (leave blank for mode summary)...", text: $store.analystQuestion)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                Task { await store.askAnalyst() }
                            }
                        Button {
                            Task { await store.askAnalyst() }
                        } label: {
                            if store.isAskingAnalyst {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("Analyze")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isAskingAnalyst)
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

                if let err = store.analystError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(StudioTheme.statusCritical)
                        Text("Analysis failed: \(err)").font(.caption).foregroundStyle(StudioTheme.statusCritical)
                        Spacer()
                        Button("Retry") { Task { await store.askAnalyst() } }.buttonStyle(.bordered).controlSize(.small)
                    }
                    .studioCard()
                }

                if let ans = store.analystAnswer {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(ans.summary)
                                .font(.callout.bold())
                                .foregroundStyle(StudioTheme.textPrimary)
                            Spacer()
                            if let period = ans.measurementPeriod {
                                Text(period)
                                    .font(.caption2)
                                    .foregroundStyle(StudioTheme.textSecondary)
                            }
                        }

                        if let chart = ans.chartSpec, !chart.items.isEmpty {
                            Text(chart.title).font(.caption.bold()).foregroundStyle(StudioTheme.textSecondary)
                            Chart(chart.items) { item in
                                BarMark(
                                    x: .value("Value", item.value),
                                    y: .value("Item", item.label)
                                )
                                .foregroundStyle(StudioTheme.accentPrimary)
                            }
                            .frame(height: CGFloat(min(8, chart.items.count) * 28 + 32))
                        }

                        if let fixes = ans.remediationSteps, !fixes.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("Recommended Fixes", systemImage: "wrench.and.screwdriver.fill")
                                    .font(.caption.bold())
                                    .foregroundStyle(StudioTheme.statusHealthy)
                                ForEach(Array(fixes.enumerated()), id: \.offset) { idx, step in
                                    Text("\(idx + 1). \(step)")
                                        .font(.caption)
                                        .foregroundStyle(StudioTheme.textPrimary)
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(StudioTheme.statusHealthy.opacity(0.10))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.statusHealthy.opacity(0.35), lineWidth: 1))
                            .cornerRadius(8)
                        }

                        if let plan = ans.proposedRemediationPlan {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Label("Proposed Remediation Plan: \(plan.title)", systemImage: "bolt.shield.fill")
                                        .font(.caption.bold())
                                        .foregroundStyle(StudioTheme.accentCyan)
                                    Spacer()
                                    Text(plan.state.uppercased())
                                        .font(.caption2.monospaced().bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(StudioTheme.accentCyan.opacity(0.18))
                                        .cornerRadius(4)
                                }
                                Text(plan.humanExplanation)
                                    .font(.caption)
                                    .foregroundStyle(StudioTheme.textSecondary)
                                HStack(spacing: 8) {
                                    Button("Inspect") {
                                        store.activeRemediationPlan = plan
                                        store.selectedNavigationItem = .optimization
                                    }
                                    .buttonStyle(.bordered)
                                    Button("Preflight") {
                                        Task { await store.runRemediationStep("preflight", remediationId: plan.remediationId) }
                                    }
                                    .buttonStyle(.bordered)
                                    Button("Approve") {
                                        Task { await store.runRemediationStep("approve", remediationId: plan.remediationId) }
                                    }
                                    .buttonStyle(.bordered)
                                    Button("Execute") {
                                        Task { await store.runRemediationStep("execute", remediationId: plan.remediationId) }
                                    }
                                    .buttonStyle(.borderedProminent)
                                }
                                .controlSize(.small)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(StudioTheme.accentCyan.opacity(0.08))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.accentCyan.opacity(0.35), lineWidth: 1))
                            .cornerRadius(8)
                        }

                        ForEach(ans.claims) { c in
                            Label("\(c.text) (\(c.evidenceCount) records)", systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.accentCyan)
                        }

                        HStack {
                            if let target = ans.targetWorkspace,
                               let nav = ControlCenterStore.NavigationItem(rawValue: target) {
                                Button("Open \(nav.title) →") {
                                    store.selectedNavigationItem = nav
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            Spacer()
                            Button("Inspect Raw Evidence") {
                                store.inspect(title: "AI Analyst: \(ans.question)", value: ans)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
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
