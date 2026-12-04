import Charts
import SwiftUI
import WazirControlCenterCore

struct ModelObservatoryView: View {
    @Bindable var store: ControlCenterStore
    @State private var groupBy: String = "family"
    @State private var search: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("MODEL INTELLIGENCE CATALOG")
                            .font(.headline)
                            .foregroundStyle(StudioTheme.textPrimary)
                        Text("Classified by family, MoE/total parameters, alignment provenance, and Wazir policy enforcement")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.textSecondary)
                    }
                    Spacer()
                    TextField("Search models...", text: $search)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                    Picker("Group", selection: $groupBy) {
                        Text("Family").tag("family")
                        Text("Size Band").tag("size")
                        Text("Alignment").tag("alignment")
                    }
                    .pickerStyle(.menu)
                    .frame(width: 130)
                }

                if let cat = store.modelCatalog {
                    Chart(cat.families.prefix(8)) { fam in
                        BarMark(
                            x: .value("Family", fam.family),
                            y: .value("Models", fam.count)
                        )
                        .foregroundStyle(StudioTheme.accentPrimary)
                    }
                    .frame(height: 150)
                    .studioCard()

                    let filtered = cat.models.filter { search.isEmpty || $0.canonicalName.localizedCaseInsensitiveContains(search) }
                    let groups = Dictionary(grouping: filtered) { m -> String in
                        switch groupBy {
                        case "size": return m.sizeBand
                        case "alignment": return m.alignmentProfile
                        default: return m.family
                        }
                    }.sorted { $0.key < $1.key }

                    ForEach(groups, id: \.0) { groupName, items in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(groupName) (\(items.count))")
                                .font(.subheadline.bold())
                                .foregroundStyle(StudioTheme.accentCyan)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 10)], spacing: 10) {
                                ForEach(items) { m in
                                    modelCard(m)
                                }
                            }
                        }
                    }
                } else {
                    ProgressView("Loading Model Catalog...")
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding()
        }
        .background(StudioTheme.canvasBg)
    }

    private func modelCard(_ m: ModelCatalogEntryDTO) -> some View {
        VStack(alignment: .leading, spacing: 6) {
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

            HStack {
                Text("Deployments: \(m.deployments.count) · Runs: \(m.attempts)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(StudioTheme.textSecondary)
                Spacer()
                Button("Inspect") {
                    store.inspect(title: m.canonicalName, value: m)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .studioCard()
    }
}
