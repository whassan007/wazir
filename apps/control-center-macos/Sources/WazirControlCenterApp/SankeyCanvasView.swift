import SwiftUI
import WazirControlCenterCore

struct SankeyCanvasView: View {
    @Bindable var store: ControlCenterStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerBar

                if let sankey = store.sankey {
                    kpiStrip(summary: sankey.summary)
                    sankeyDiagram(sankey: sankey)
                    nodeChipStrip(nodes: sankey.nodes)
                    insightBanner(text: sankey.summary.efficiencyInsight)
                } else if case .failed(let message) = store.sankeyState {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Unable to load Execution Flow", systemImage: "exclamationmark.triangle.fill")
                            .font(.headline)
                            .foregroundStyle(StudioTheme.statusWarning)
                        Text(message)
                            .font(.callout)
                            .foregroundStyle(StudioTheme.textSecondary)
                        HStack(spacing: 12) {
                            Button("Retry") {
                                Task { await store.loadSankey() }
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Open Setup") {
                                store.selectedNavigationItem = .setup
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studioCard()
                } else {
                    VStack(spacing: 12) {
                        ProgressView("Syncing Execution Flow...")
                        Button("Retry") {
                            Task { await store.loadSankey() }
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, minHeight: 260)
                    .studioCard()
                }
            }
            .padding()
        }
        .background(StudioTheme.canvasBg)
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("WAZIR / FLEET INTELLIGENCE")
                    .font(.headline)
                    .foregroundStyle(StudioTheme.textPrimary)
                Text("Distributed execution flow across sources, machines, models, and outcomes")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.textSecondary)
            }

            Spacer()

            statusPill

            Picker("Lens", selection: $store.selectedLens) {
                ForEach(SankeyLens.allCases) { lens in
                    Text(lens.title).tag(lens)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 140)
            .onChange(of: store.selectedLens) { _, _ in
                Task { await store.loadSankey() }
            }

            Picker("Window", selection: $store.selectedWindowHours) {
                Text("24h").tag(24)
                Text("72h").tag(72)
                Text("7d").tag(168)
                Text("30d").tag(720)
            }
            .pickerStyle(.menu)
            .frame(width: 90)
            .onChange(of: store.selectedWindowHours) { _, _ in
                Task { await store.loadSankey() }
            }

            Button {
                Task { await store.loadSankey() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
        }
    }

    private var statusPill: some View {
        let label = store.isSyncingBackground ? "Syncing..." : (store.loadedFromCacheAt != nil && store.lastSuccessfulRequestAt == nil ? "Cached" : "Live")
        let color = store.isSyncingBackground ? StudioTheme.statusWarning : StudioTheme.statusHealthy
        return Text(label)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.18))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    private func kpiStrip(summary: SankeySummaryDTO) -> some View {
        HStack(spacing: 12) {
            kpiCard(title: "Attempts", value: "\(summary.totalAttempts)", color: StudioTheme.textPrimary)
            kpiCard(title: "Succeeded", value: "\(summary.succeeded)", color: StudioTheme.statusHealthy)
            kpiCard(title: "Local Tokens", value: formatTokens(summary.totalTokens), color: StudioTheme.accentCyan)
            kpiCard(
                title: "Success Rate",
                value: "\(Int((summary.successRate * 100).rounded()))%",
                color: summary.successRate >= 0.5 ? StudioTheme.statusHealthy : StudioTheme.statusWarning
            )
        }
    }

    private func kpiCard(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(StudioTheme.textSecondary)
            Text(value)
                .font(.title2.bold())
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private func sankeyDiagram(sankey: SankeyResultDTO) -> some View {
        let headers = ["SOURCE", "MACHINE", "MODEL", "OUTCOME"]
        return VStack(alignment: .leading, spacing: 8) {
            Canvas { context, size in
                let padX: CGFloat = 24
                let topY: CGFloat = 32
                let bottomPad: CGFloat = 16
                let usableHeight = max(120, size.height - topY - bottomPad)
                let colWidth = (size.width - padX * 2) / 3.0
                let barWidth: CGFloat = 14

                for (idx, title) in headers.enumerated() {
                    let x = padX + CGFloat(idx) * colWidth
                    let anchor: UnitPoint = idx == 0 ? .leading : (idx == 3 ? .trailing : .center)
                    context.draw(
                        Text(title).font(.caption2.bold()).foregroundStyle(StudioTheme.textSecondary),
                        at: CGPoint(x: x, y: 12),
                        anchor: anchor
                    )
                }

                var nodeRects: [String: CGRect] = [:]
                for col in 0...3 {
                    let colNodes = sankey.nodes.filter { $0.column == col }.sorted { $0.value > $1.value }
                    guard !colNodes.isEmpty else { continue }
                    let spacing: CGFloat = 8
                    let totalSpacing = spacing * CGFloat(max(0, colNodes.count - 1))
                    let avail = max(40, usableHeight - totalSpacing)
                    let totalVal = max(1.0, colNodes.reduce(0.0) { $0 + max(1.0, $1.value) })

                    var y = topY
                    let xCenter = padX + CGFloat(col) * colWidth
                    let barX = col == 0 ? xCenter : (col == 3 ? xCenter - barWidth : xCenter - barWidth / 2)

                    for node in colNodes {
                        let rawH = avail * (max(1.0, node.value) / totalVal)
                        let h = max(16, min(avail, rawH))
                        let rect = CGRect(x: barX, y: y, width: barWidth, height: min(h, topY + usableHeight - y))
                        nodeRects[node.id] = rect
                        y += rect.height + spacing
                    }
                }

                let maxLinkVal = max(1.0, sankey.links.map(\.value).max() ?? 1.0)
                for link in sankey.links {
                    guard let src = nodeRects[link.source], let dst = nodeRects[link.target] else { continue }
                    let start = CGPoint(x: src.maxX, y: src.midY)
                    let end = CGPoint(x: dst.minX, y: dst.midY)
                    let dx = (end.x - start.x) * 0.5
                    var path = Path()
                    path.move(to: start)
                    path.addCurve(
                        to: end,
                        control1: CGPoint(x: start.x + dx, y: start.y),
                        control2: CGPoint(x: end.x - dx, y: end.y)
                    )
                    let lw = max(2.0, min(22.0, (link.value / maxLinkVal) * 20.0))
                    let linkColor: Color = link.target.contains("Failed") || link.target.contains("failed")
                        ? StudioTheme.statusCritical
                        : (link.target.contains("Succeeded") || link.target.contains("completed") ? StudioTheme.statusHealthy : StudioTheme.accentCyan)
                    context.stroke(path, with: .color(linkColor.opacity(0.38)), lineWidth: lw)
                }

                for node in sankey.nodes {
                    guard let rect = nodeRects[node.id] else { continue }
                    let color: Color = {
                        switch node.category {
                        case "source": return StudioTheme.accentPrimary
                        case "machine": return StudioTheme.accentCyan
                        case "model": return StudioTheme.statusInfo
                        default:
                            return (node.label == "Succeeded" || node.label == "completed") ? StudioTheme.statusHealthy : StudioTheme.statusCritical
                        }
                    }()
                    context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(color))

                    let labelX = node.column == 3 ? rect.minX - 6 : rect.maxX + 6
                    let anchor: UnitPoint = node.column == 3 ? .trailing : .leading
                    context.draw(
                        Text(node.label).font(.caption2).foregroundStyle(StudioTheme.textPrimary),
                        at: CGPoint(x: labelX, y: rect.midY),
                        anchor: anchor
                    )
                }
            }
            .frame(minHeight: 340)
        }
        .studioCard()
    }

    private func nodeChipStrip(nodes: [SankeyNodeDTO]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(nodes.prefix(24)) { node in
                    Button {
                        store.inspect(title: node.label, value: node)
                    } label: {
                        Text("\(node.label) (\(Int(node.value)))")
                            .font(.caption2)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(StudioTheme.panelBg)
                            .foregroundStyle(StudioTheme.textPrimary)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(StudioTheme.borderSubtle, lineWidth: 1)
                            )
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func insightBanner(text: String) -> some View {
        let display = text.isEmpty ? "Execution telemetry synced from canonical Wazir ledger." : text
        return HStack(spacing: 10) {
            Image(systemName: "lightbulb.fill")
                .foregroundStyle(StudioTheme.statusWarning)
            Text(display)
                .font(.callout)
                .foregroundStyle(StudioTheme.textPrimary)
            Spacer()
        }
        .studioCard()
    }

    private func formatTokens(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.2fM", Double(count) / 1_000_000.0)
        }
        if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000.0)
        }
        return "\(count)"
    }
}
