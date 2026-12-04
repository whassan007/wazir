import Charts
import SwiftUI
import WazirControlCenterCore

struct EndpointObservatoryView: View {
    @Bindable var store: ControlCenterStore
    @State private var groupBy: String = "runtime"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ENDPOINT & LATENCY OBSERVATORY")
                            .font(.headline)
                            .foregroundStyle(StudioTheme.textPrimary)
                        Text("Grouped by verified runtime, readiness state, and measured probe latency")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.textSecondary)
                    }
                    Spacer()
                    Picker("Group", selection: $groupBy) {
                        Text("Runtime").tag("runtime")
                        Text("Machine").tag("machine")
                        Text("Readiness").tag("readiness")
                    }
                    .pickerStyle(.menu)
                    .frame(width: 120)

                    Button("Test All") {
                        Task { await store.testAllEndpointsV7() }
                    }
                    .buttonStyle(.borderedProminent)
                }

                if let obs = store.endpointObservatory {
                    let withLatency = obs.endpoints.filter { ($0.latencyMs ?? 0) > 0 }.sorted { ($0.latencyMs ?? 0) < ($1.latencyMs ?? 0) }
                    if !withLatency.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Sorted Endpoint Latency (ms)")
                                .font(.subheadline.bold())
                                .foregroundStyle(StudioTheme.textPrimary)
                            Chart(withLatency.prefix(12)) { ep in
                                BarMark(
                                    x: .value("Latency (ms)", ep.latencyMs ?? 0),
                                    y: .value("Endpoint", "\(ep.machineName) (\(ep.runtime))")
                                )
                                .foregroundStyle(ep.readinessState == "inference_verified" ? StudioTheme.statusHealthy : StudioTheme.accentCyan)
                            }
                            .frame(height: CGFloat(min(12, withLatency.count) * 24 + 30))
                        }
                        .studioCard()
                    }

                    let groups = Dictionary(grouping: obs.endpoints) { ep -> String in
                        switch groupBy {
                        case "machine": return ep.machineName
                        case "readiness": return ep.readinessState
                        default: return ep.runtime.uppercased()
                        }
                    }.sorted { $0.key < $1.key }

                    ForEach(groups, id: \.0) { groupName, items in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(groupName) (\(items.count))")
                                .font(.subheadline.bold())
                                .foregroundStyle(StudioTheme.accentCyan)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 10)], spacing: 10) {
                                ForEach(items) { ep in
                                    endpointCard(ep)
                                }
                            }
                        }
                    }
                } else {
                    ProgressView("Loading Endpoint Observatory...")
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding()
        }
        .background(StudioTheme.canvasBg)
    }

    private func endpointCard(_ ep: EndpointObservatoryEntryDTO) -> some View {
        let color = ep.readinessState == "inference_verified" ? StudioTheme.statusHealthy : (ep.readinessState == "reachable" ? StudioTheme.accentCyan : StudioTheme.statusWarning)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(ep.machineName).font(.subheadline.bold()).foregroundStyle(StudioTheme.textPrimary)
                Spacer()
                Text(ep.readinessState)
                    .font(.caption2.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(color.opacity(0.2))
                    .foregroundStyle(color)
                    .cornerRadius(4)
            }
            Text(ep.url).font(.caption2.monospaced()).foregroundStyle(StudioTheme.textSecondary)
            HStack {
                Text("\(ep.runtime) · :\(ep.port)").font(.caption2).foregroundStyle(StudioTheme.textSecondary)
                if let ms = ep.latencyMs {
                    Text("· \(Int(ms)) ms").font(.caption2.monospacedDigit()).foregroundStyle(StudioTheme.accentPrimary)
                }
                Spacer()
                Button("Test") {
                    Task { await store.testEndpoint(id: ep.id) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("Inspect") {
                    store.inspect(title: ep.url, value: ep)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .studioCard()
    }
}
