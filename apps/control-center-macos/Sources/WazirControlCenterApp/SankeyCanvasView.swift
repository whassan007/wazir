import SwiftUI
import WazirControlCenterCore

struct SankeyCanvasView: View {
    @Bindable var store: ControlCenterStore
    @State private var highlightedNodeId: String?
    @State private var zoom: CGFloat = 1.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerBar

                if let v7 = store.sankeyV7 {
                    kpiStrip(summary: v7.summary, unitLabel: v7.unitLabel, scope: v7.scope)
                    sankeyDiagram(v7: v7)
                    nodeChipStrip(nodes: v7.nodes)
                    insightBanner(text: v7.summary.efficiencyInsight)
                } else if case .failed(let message) = store.sankeyState {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Unable to load Execution Flow", systemImage: "exclamationmark.triangle.fill")
                            .font(.headline)
                            .foregroundStyle(StudioTheme.statusWarning)
                        Text(message).font(.callout).foregroundStyle(StudioTheme.textSecondary)
                        HStack(spacing: 12) {
                            Button("Retry") { Task { await store.loadSankey() } }.buttonStyle(.borderedProminent)
                            Button("Open Setup") { store.selectedNavigationItem = .setup }.buttonStyle(.bordered)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studioCard()
                } else {
                    ProgressView("Syncing Execution Flow...")
                        .frame(maxWidth: .infinity, minHeight: 260)
                        .studioCard()
                }
            }
            .padding()
        }
        .background(StudioTheme.canvasBg)
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("WAZIR / EXECUTION FLOW")
                    .font(.headline)
                    .foregroundStyle(StudioTheme.textPrimary)
                Text("Perspective-driven Sankey with Top-N folding, path highlighting, and reconciled scope")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.textSecondary)
            }
            Spacer()
            Picker("Perspective", selection: $store.selectedPerspective) {
                ForEach(SankeyPerspective.allCases) { p in Text(p.title).tag(p) }
            }
            .pickerStyle(.menu)
            .frame(width: 130)
            .onChange(of: store.selectedPerspective) { _, _ in Task { await store.loadSankey() } }

            Picker("Lens", selection: $store.selectedLensV7) {
                ForEach(SankeyLensV7.allCases) { l in Text(l.title).tag(l) }
            }
            .pickerStyle(.menu)
            .frame(width: 145)
            .onChange(of: store.selectedLensV7) { _, _ in Task { await store.loadSankey() } }

            Button("-") { zoom = max(0.7, zoom - 0.15) }.buttonStyle(.bordered)
            Button("Reset") { zoom = 1.0; highlightedNodeId = nil }.buttonStyle(.bordered)
            Button("+") { zoom = min(1.8, zoom + 0.15) }.buttonStyle(.bordered)
        }
    }

    private func kpiStrip(summary: SankeySummaryDTO, unitLabel: String, scope: SankeyScopeDTO) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 10)], spacing: 10) {
            kpiCard("Attempts", "\(summary.totalAttempts)", StudioTheme.textPrimary)
            kpiCard("Succeeded", "\(summary.succeeded)", StudioTheme.statusHealthy)
            kpiCard("Input Tokens", formatTokens(summary.inputTokens ?? 0), StudioTheme.accentPrimary)
            kpiCard("Output Tokens", formatTokens(summary.outputTokens ?? 0), StudioTheme.accentCyan)
            kpiCard("Avg Throughput", summary.avgOutputTps.map { String(format: "%.1f tok/s", $0) } ?? "n/a", StudioTheme.statusInfo)
            kpiCard("Success Rate", "\(Int((summary.successRate * 100).rounded()))%", summary.successRate >= 0.5 ? StudioTheme.statusHealthy : StudioTheme.statusWarning)
            kpiCard("Scope", "\(scope.matchedRuns)/\(scope.totalInLedger) (\(unitLabel))", StudioTheme.accentViolet)
        }
    }

    private func kpiCard(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(StudioTheme.textSecondary)
            Text(value).font(.title3.bold().monospacedDigit()).foregroundStyle(color).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private func sankeyDiagram(v7: SankeyV7ResultDTO) -> some View {
        let maxCol = max(3, v7.nodes.map(\.column).max() ?? 3)
        return VStack(alignment: .leading, spacing: 8) {
            Canvas { context, size in
                let padX: CGFloat = 24
                let topY: CGFloat = 24
                let usableH = max(140, size.height - topY - 16)
                let colWidth = (size.width - padX * 2) / CGFloat(maxCol)
                let barWidth: CGFloat = 14

                var nodeRects: [String: CGRect] = [:]
                for col in 0...maxCol {
                    let colNodes = v7.nodes.filter { $0.column == col }.sorted { $0.value > $1.value }
                    guard !colNodes.isEmpty else { continue }
                    let spacing: CGFloat = 8
                    let avail = max(40, usableH - spacing * CGFloat(max(0, colNodes.count - 1)))
                    let totalVal = max(1.0, colNodes.reduce(0.0) { $0 + max(1.0, $1.value) })
                    var y = topY
                    let xCenter = padX + CGFloat(col) * colWidth
                    let barX = col == 0 ? xCenter : (col == maxCol ? xCenter - barWidth : xCenter - barWidth / 2)

                    for node in colNodes {
                        let h = max(16, min(avail, avail * (max(1.0, node.value) / totalVal)))
                        let rect = CGRect(x: barX, y: y, width: barWidth, height: min(h, topY + usableH - y))
                        nodeRects[node.id] = rect
                        y += rect.height + spacing
                    }
                }

                let maxLinkVal = max(1.0, v7.links.map(\.value).max() ?? 1.0)
                for link in v7.links {
                    guard let src = nodeRects[link.source], let dst = nodeRects[link.target] else { continue }
                    let isHighlighted = highlightedNodeId == nil || link.source == highlightedNodeId || link.target == highlightedNodeId
                    let start = CGPoint(x: src.maxX, y: src.midY)
                    let end = CGPoint(x: dst.minX, y: dst.midY)
                    let dx = (end.x - start.x) * 0.5
                    var path = Path()
                    path.move(to: start)
                    path.addCurve(to: end, control1: CGPoint(x: start.x + dx, y: start.y), control2: CGPoint(x: end.x - dx, y: end.y))
                    let lw = max(2.0, min(22.0, (link.value / maxLinkVal) * 20.0))
                    let color: Color = link.target.contains("Failed") ? StudioTheme.statusCritical : (link.target.contains("Succeeded") ? StudioTheme.statusHealthy : StudioTheme.accentCyan)
                    context.stroke(path, with: .color(color.opacity(isHighlighted ? 0.48 : 0.08)), lineWidth: lw)
                }

                for node in v7.nodes {
                    guard let rect = nodeRects[node.id] else { continue }
                    let color: Color = node.label == "Succeeded" ? StudioTheme.statusHealthy : (node.label == "Failed" ? StudioTheme.statusCritical : StudioTheme.accentPrimary)
                    context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(color))
                    let shortLbl = node.label.count > 24 ? String(node.label.prefix(21)) + "..." : node.label
                    let labelX = node.column == maxCol ? rect.minX - 8 : rect.maxX + 8
                    let anchor: UnitPoint = node.column == maxCol ? .trailing : .leading
                    let estW = CGFloat(shortLbl.count) * 6.5 + 12
                    let pillX = node.column == maxCol ? labelX - estW : labelX - 4
                    let pillRect = CGRect(x: pillX, y: rect.midY - 9, width: estW, height: 18)
                    context.fill(Path(roundedRect: pillRect, cornerRadius: 4), with: .color(StudioTheme.canvasBg.opacity(0.86)))
                    context.stroke(Path(roundedRect: pillRect, cornerRadius: 4), with: .color(StudioTheme.borderSubtle.opacity(0.8)), lineWidth: 0.75)
                    context.draw(Text(shortLbl).font(.caption2).foregroundStyle(StudioTheme.textPrimary), at: CGPoint(x: labelX, y: rect.midY), anchor: anchor)
                }
            }
            .frame(minHeight: 360 * zoom)
        }
        .studioCard()
    }

    private func nodeChipStrip(nodes: [SankeyV7NodeDTO]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(nodes.prefix(24)) { node in
                    Button {
                        highlightedNodeId = (highlightedNodeId == node.id) ? nil : node.id
                        store.inspect(title: node.label, value: node)
                    } label: {
                        Text("\(node.label) (\(Int(node.value)))")
                            .font(.caption2)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(highlightedNodeId == node.id ? StudioTheme.accentPrimary.opacity(0.25) : StudioTheme.panelBg)
                            .foregroundStyle(StudioTheme.textPrimary)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(StudioTheme.borderSubtle, lineWidth: 1))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func insightBanner(text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "lightbulb.fill").foregroundStyle(StudioTheme.statusWarning)
            Text(text).font(.callout).foregroundStyle(StudioTheme.textPrimary)
            Spacer()
        }
        .studioCard()
    }

    private func formatTokens(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.2fM", Double(count) / 1_000_000.0) }
        if count >= 1_000 { return String(format: "%.1fK", Double(count) / 1_000.0) }
        return "\(count)"
    }
}
