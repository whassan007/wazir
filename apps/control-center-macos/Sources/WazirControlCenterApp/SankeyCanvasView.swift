import SwiftUI
import WazirControlCenterCore

struct SankeyCanvasView: View {
    @Bindable var store: ControlCenterStore
    @State private var selectedNodeId: String?
    @State private var selectedLinkId: String?
    @State private var hoveredLinkId: String?
    @State private var hoveredNodeId: String?
    @State private var hoverPoint: CGPoint?
    @State private var zoom: CGFloat = 1.0

    private struct SankeyLinkCurve {
        let link: SankeyLinkDTO
        let start: CGPoint
        let end: CGPoint
        let c1: CGPoint
        let c2: CGPoint
        let lineWidth: CGFloat
        let path: Path
    }

    private struct SankeyLayout {
        let nodeRects: [String: CGRect]
        let labelPillRects: [String: CGRect]
        let linkCurves: [SankeyLinkCurve]
        let maxCol: Int
        let colCenters: [CGFloat]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerBar

                if let v7 = store.sankeyV7 {
                    kpiStrip(v7: v7)
                    sankeyDiagram(v7: v7)
                    nodeChipStrip(nodes: v7.nodes)

                    if let linkId = selectedLinkId,
                       let link = v7.links.first(where: { $0.id == linkId }) {
                        selectedLinkPanel(link: link)
                    } else if let nodeId = selectedNodeId,
                              let node = v7.nodes.first(where: { $0.id == nodeId }) {
                        if node.label == "Failed", let fa = v7.failureAnalysis {
                            failedAnalysisPanel(node: node, analysis: fa)
                        } else {
                            selectedNodePanel(node: node)
                        }
                    }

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
                Text("Click any flow line or node (including Failed) to see what happened and why runs failed")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.textSecondary)
            }
            Spacer()
            Picker("Perspective", selection: $store.selectedPerspective) {
                ForEach(SankeyPerspective.allCases) { p in Text(p.title).tag(p) }
            }
            .pickerStyle(.menu)
            .frame(width: 130)
            .onChange(of: store.selectedPerspective) { _, _ in
                selectedNodeId = nil
                selectedLinkId = nil
                Task { await store.loadSankey() }
            }

            Picker("Lens", selection: $store.selectedLensV7) {
                ForEach(SankeyLensV7.allCases) { l in Text(l.title).tag(l) }
            }
            .pickerStyle(.menu)
            .frame(width: 145)
            .onChange(of: store.selectedLensV7) { _, _ in
                Task { await store.loadSankey() }
            }

            Button("-") { zoom = max(0.7, zoom - 0.15) }.buttonStyle(.bordered)
            Button("Reset") {
                zoom = 1.0
                selectedNodeId = nil
                selectedLinkId = nil
            }.buttonStyle(.bordered)
            Button("+") { zoom = min(1.8, zoom + 0.15) }.buttonStyle(.bordered)
        }
    }

    private func kpiStrip(v7: SankeyV7ResultDTO) -> some View {
        let summary = v7.summary
        let scope = v7.scope
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
            kpiCard("Attempts", "\(summary.totalAttempts)", StudioTheme.textPrimary)
            kpiCard("Succeeded", "\(summary.succeeded)", StudioTheme.statusHealthy)
            Button {
                if let failedNode = v7.nodes.first(where: { $0.label == "Failed" }) {
                    selectedLinkId = nil
                    selectedNodeId = failedNode.id
                    if let fa = v7.failureAnalysis {
                        store.inspect(title: "Failed Runs Analysis", value: fa)
                    } else {
                        store.inspect(title: "Failed Runs", value: failedNode)
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Failed (Click)").font(.caption).foregroundStyle(StudioTheme.statusCritical)
                        Spacer()
                        Image(systemName: "magnifyingglass").font(.caption2).foregroundStyle(StudioTheme.statusCritical)
                    }
                    Text("\(summary.failed)").font(.title3.bold().monospacedDigit()).foregroundStyle(StudioTheme.statusCritical).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .studioCard()
            }
            .buttonStyle(.plain)

            kpiCard("Input Tokens", formatTokens(summary.inputTokens ?? 0), StudioTheme.accentPrimary)
            kpiCard("Output Tokens", formatTokens(summary.outputTokens ?? 0), StudioTheme.accentCyan)
            kpiCard("Avg Throughput", summary.avgOutputTps.map { String(format: "%.1f tok/s", $0) } ?? "n/a", StudioTheme.statusInfo)
            kpiCard("Success Rate", "\(Int((summary.successRate * 100).rounded()))%", summary.successRate >= 0.5 ? StudioTheme.statusHealthy : StudioTheme.statusWarning)
            kpiCard("Scope", "\(scope.matchedRuns)/\(scope.totalInLedger) (\(v7.unitLabel))", StudioTheme.accentViolet)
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

    private func columnHeaders(for perspective: SankeyPerspective, count: Int) -> [String] {
        switch perspective {
        case .project: return ["Project", "Task", "Machine", "Model", "Outcome"]
        case .orchestration: return ["Project", "Authority", "Machine", "Model", "Outcome"]
        case .verification: return ["Project", "Task", "Machine", "Verification", "Outcome"]
        case .failure: return ["Project", "Machine", "Model", "Error", "Outcome"]
        case .fleet: return ["Task", "Machine", "Model", "Outcome"]
        }
    }

    private func computeSankeyLayout(v7: SankeyV7ResultDTO, size: CGSize) -> SankeyLayout {
        let maxCol = max(3, v7.nodes.map(\.column).max() ?? 3)
        let padX: CGFloat = 28
        let topY: CGFloat = 34
        let usableH = max(140, size.height - topY - 16)
        let colWidth = (size.width - padX * 2) / CGFloat(maxCol)
        let barWidth: CGFloat = 14

        var colCenters: [CGFloat] = []
        for c in 0...maxCol {
            colCenters.append(padX + CGFloat(c) * colWidth)
        }

        var nodeRects: [String: CGRect] = [:]
        var labelPillRects: [String: CGRect] = [:]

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
                let remaining = max(0, topY + usableH - y)
                let rect = CGRect(x: barX, y: y, width: barWidth, height: max(0, min(h, remaining)))
                nodeRects[node.id] = rect

                let shortLbl = node.label.count > 24 ? String(node.label.prefix(21)) + "..." : node.label
                let labelX = node.column == maxCol ? rect.minX - 8 : rect.maxX + 8
                let estW = CGFloat(shortLbl.count) * 6.5 + 14
                let pillX = node.column == maxCol ? labelX - estW : labelX - 4
                labelPillRects[node.id] = CGRect(x: pillX, y: rect.midY - 10, width: estW, height: 20)

                y += rect.height + spacing
            }
        }

        let maxLinkVal = max(1.0, v7.links.map(\.value).max() ?? 1.0)
        var linkCurves: [SankeyLinkCurve] = []
        for link in v7.links {
            guard let src = nodeRects[link.source], let dst = nodeRects[link.target] else { continue }
            let start = CGPoint(x: src.maxX, y: src.midY)
            let end = CGPoint(x: dst.minX, y: dst.midY)
            let dx = (end.x - start.x) * 0.5
            let c1 = CGPoint(x: start.x + dx, y: start.y)
            let c2 = CGPoint(x: end.x - dx, y: end.y)
            var path = Path()
            path.move(to: start)
            path.addCurve(to: end, control1: c1, control2: c2)
            let lw = max(2.5, min(22.0, (link.value / maxLinkVal) * 20.0))
            linkCurves.append(SankeyLinkCurve(link: link, start: start, end: end, c1: c1, c2: c2, lineWidth: lw, path: path))
        }

        return SankeyLayout(nodeRects: nodeRects, labelPillRects: labelPillRects, linkCurves: linkCurves, maxCol: maxCol, colCenters: colCenters)
    }

    private func distanceToCurve(point: CGPoint, curve: SankeyLinkCurve) -> CGFloat {
        var minDist = CGFloat.greatestFiniteMagnitude
        let steps = 24
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let mt = 1 - t
            let x = mt*mt*mt*curve.start.x + 3*mt*mt*t*curve.c1.x + 3*mt*t*t*curve.c2.x + t*t*t*curve.end.x
            let y = mt*mt*mt*curve.start.y + 3*mt*mt*t*curve.c1.y + 3*mt*t*t*curve.c2.y + t*t*t*curve.end.y
            let d = hypot(point.x - x, point.y - y)
            if d < minDist { minDist = d }
        }
        return minDist
    }

    private func hitTest(point: CGPoint, layout: SankeyLayout) -> (nodeId: String?, linkId: String?) {
        for (id, rect) in layout.nodeRects {
            if rect.insetBy(dx: -6, dy: -4).contains(point) {
                return (id, nil)
            }
        }
        for (id, rect) in layout.labelPillRects {
            if rect.insetBy(dx: -4, dy: -3).contains(point) {
                return (id, nil)
            }
        }
        var bestLink: String?
        var bestDist = CGFloat.greatestFiniteMagnitude
        for curve in layout.linkCurves {
            let d = distanceToCurve(point: point, curve: curve)
            let threshold = max(10.0, curve.lineWidth * 0.75)
            if d <= threshold && d < bestDist {
                bestDist = d
                bestLink = curve.link.id
            }
        }
        return (nil, bestLink)
    }

    private func sankeyDiagram(v7: SankeyV7ResultDTO) -> some View {
        let headers = columnHeaders(for: store.selectedPerspective, count: 5)
        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let layout = computeSankeyLayout(v7: v7, size: geo.size)
                ZStack(alignment: .topLeading) {
                    Canvas { context, _ in
                        // Column headers
                        for (idx, cx) in layout.colCenters.enumerated() where idx < headers.count {
                            let anchor: UnitPoint = idx == 0 ? .leading : (idx == layout.maxCol ? .trailing : .center)
                            context.draw(
                                Text(headers[idx].uppercased()).font(.system(size: 10, weight: .bold)).foregroundStyle(StudioTheme.textSecondary),
                                at: CGPoint(x: cx, y: 12),
                                anchor: anchor
                            )
                        }

                        // Links
                        for curve in layout.linkCurves {
                            let link = curve.link
                            let isSelected = selectedLinkId == link.id
                            let isHovered = hoveredLinkId == link.id
                            let hasSelection = selectedLinkId != nil || selectedNodeId != nil
                            let nodeMatch = selectedNodeId != nil && (link.source == selectedNodeId || link.target == selectedNodeId)
                            let opacity: Double = isSelected || isHovered ? 0.94 : (nodeMatch ? 0.80 : (hasSelection ? 0.10 : 0.45))

                            let color: Color = link.target.contains("Failed") ? StudioTheme.statusCritical : (link.target.contains("Succeeded") ? StudioTheme.statusHealthy : StudioTheme.accentCyan)
                            context.stroke(curve.path, with: .color(color.opacity(opacity)), lineWidth: isSelected || isHovered ? curve.lineWidth + 3 : curve.lineWidth)
                            if isSelected || isHovered {
                                context.stroke(curve.path, with: .color(Color.white.opacity(0.65)), lineWidth: 1.5)
                            }
                        }

                        // Nodes & label pills
                        for node in v7.nodes {
                            guard let rect = layout.nodeRects[node.id] else { continue }
                            let isNodeActive = selectedNodeId == node.id || hoveredNodeId == node.id
                            let color: Color = node.label == "Succeeded" ? StudioTheme.statusHealthy : (node.label == "Failed" ? StudioTheme.statusCritical : StudioTheme.accentPrimary)
                            context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(color))
                            if isNodeActive {
                                context.stroke(Path(roundedRect: rect.insetBy(dx: -2, dy: -2), cornerRadius: 5), with: .color(Color.white), lineWidth: 1.5)
                            }

                            if let pillRect = layout.labelPillRects[node.id] {
                                let shortLbl = node.label.count > 24 ? String(node.label.prefix(21)) + "..." : node.label
                                let labelX = node.column == layout.maxCol ? rect.minX - 8 : rect.maxX + 8
                                let anchor: UnitPoint = node.column == layout.maxCol ? .trailing : .leading
                                context.fill(Path(roundedRect: pillRect, cornerRadius: 4), with: .color(StudioTheme.canvasBg.opacity(0.88)))
                                context.stroke(Path(roundedRect: pillRect, cornerRadius: 4), with: .color(isNodeActive ? StudioTheme.accentCyan : StudioTheme.borderSubtle.opacity(0.85)), lineWidth: isNodeActive ? 1.2 : 0.75)
                                context.draw(Text(shortLbl).font(.caption2).foregroundStyle(StudioTheme.textPrimary), at: CGPoint(x: labelX, y: rect.midY), anchor: anchor)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let pt):
                            hoverPoint = pt
                            let hit = hitTest(point: pt, layout: layout)
                            hoveredNodeId = hit.nodeId
                            hoveredLinkId = hit.linkId
                        case .ended:
                            hoverPoint = nil
                            hoveredNodeId = nil
                            hoveredLinkId = nil
                        }
                    }
                    .gesture(
                        SpatialTapGesture().onEnded { value in
                            let hit = hitTest(point: value.location, layout: layout)
                            if let nid = hit.nodeId, let node = v7.nodes.first(where: { $0.id == nid }) {
                                selectedLinkId = nil
                                selectedNodeId = nid
                                store.inspect(title: node.label, value: node)
                            } else if let lid = hit.linkId, let link = v7.links.first(where: { $0.id == lid }) {
                                selectedNodeId = nil
                                selectedLinkId = lid
                                let title = "\(link.sourceLabel ?? link.source) → \(link.targetLabel ?? link.target)"
                                store.inspect(title: title, value: link)
                            }
                        }
                    )

                    if let pt = hoverPoint, let lid = hoveredLinkId, let link = v7.links.first(where: { $0.id == lid }) {
                        let sLbl = link.sourceLabel ?? link.source
                        let tLbl = link.targetLabel ?? link.target
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(sLbl) → \(tLbl)").font(.caption2.bold()).foregroundStyle(StudioTheme.textPrimary)
                            Text("\(link.attempts) attempts · \(link.failures) failed · \(formatTokens(link.tokens)) tok · Click to inspect")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(StudioTheme.accentCyan)
                        }
                        .padding(7)
                        .background(StudioTheme.elevatedBg.opacity(0.95))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(StudioTheme.accentCyan.opacity(0.6), lineWidth: 1))
                        .cornerRadius(6)
                        .position(x: min(max(130, pt.x), max(130, geo.size.width - 140)), y: max(28, pt.y - 26))
                        .allowsHitTesting(false)
                    }
                }
            }
            .frame(minHeight: 390 * zoom)
        }
        .studioCard()
    }

    private func selectedLinkPanel(link: SankeyLinkDTO) -> some View {
        let sLbl = link.sourceLabel ?? link.source
        let tLbl = link.targetLabel ?? link.target
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("ACTIVE FLOW PATH: \(sLbl) → \(tLbl)", systemImage: "arrow.triangle.branch")
                    .font(.subheadline.bold())
                    .foregroundStyle(StudioTheme.accentCyan)
                Spacer()
                Button("Clear") { selectedLinkId = nil }.buttonStyle(.bordered).controlSize(.small)
            }

            HStack(spacing: 14) {
                Text("Attempts: \(link.attempts)").font(.caption.bold().monospacedDigit())
                Text("Failed: \(link.failures)").font(.caption.bold().monospacedDigit()).foregroundStyle(link.failures > 0 ? StudioTheme.statusCritical : StudioTheme.statusHealthy)
                Text("Tokens: \(formatTokens(link.tokens))").font(.caption.monospacedDigit()).foregroundStyle(StudioTheme.accentPrimary)
                if let tps = link.avgOutputTps {
                    Text(String(format: "%.1f tok/s", tps)).font(.caption.bold().monospacedDigit()).foregroundStyle(StudioTheme.statusHealthy)
                }
                Text("Avg Latency: \(Int(link.avgLatencyMs.rounded())) ms").font(.caption.monospacedDigit()).foregroundStyle(StudioTheme.textSecondary)
            }

            if let reasons = link.topFailureReasons, !reasons.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Why runs on this path failed:")
                        .font(.caption.bold())
                        .foregroundStyle(StudioTheme.statusWarning)
                    ForEach(reasons) { r in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(r.count)x").font(.caption2.bold().monospacedDigit()).foregroundStyle(StudioTheme.statusCritical)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(r.title) (\(formatTokens(r.wastedTokens)) wasted)").font(.caption2.bold()).foregroundStyle(StudioTheme.textPrimary)
                                Text("Fix: \(r.fix)").font(.caption2).foregroundStyle(StudioTheme.accentCyan)
                            }
                        }
                    }
                }
                .padding(10)
                .background(StudioTheme.panelBg)
                .cornerRadius(8)
            }

            if let samples = link.sampleRuns, !samples.isEmpty {
                sampleRunsList(title: "What was happening (Sample Runs on this Path)", runs: samples)
            }
        }
        .studioCard()
    }

    private func failedAnalysisPanel(node: SankeyV7NodeDTO, analysis: FailureDiagnosticsDTO) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("WHY RUNS FAILED — ROOT-CAUSE ANALYSIS & FIXES", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(StudioTheme.statusCritical)
                Spacer()
                Text("\(analysis.totalFailed)/\(analysis.totalRuns) failed (\(Int((analysis.overallFailureRate * 100).rounded()))%) · \(formatTokens(analysis.totalWastedTokens)) wasted")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(StudioTheme.textSecondary)
                Button("Open Fix Playbook →") {
                    store.selectedNavigationItem = .optimization
                    Task { await store.analyzeOptimizationGoal("reliability") }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                Button("Ask AI Analyst") {
                    store.openAnalystWithContext("Failed Runs", prompt: "Why are runs failing and how do I fix the top failure causes?", mode: "failure")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 310), spacing: 10)], spacing: 10) {
                ForEach(analysis.rootCauses.prefix(4)) { rc in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(rc.title).font(.caption.bold()).foregroundStyle(StudioTheme.textPrimary).lineLimit(1)
                            Spacer()
                            Text("\(rc.failureCount) · \(formatTokens(rc.wastedTokens))")
                                .font(.caption2.bold().monospacedDigit())
                                .foregroundStyle(StudioTheme.statusCritical)
                        }
                        if let sample = rc.sampleErrors.first {
                            Text(sample).font(.system(size: 10, design: .monospaced)).foregroundStyle(StudioTheme.textSecondary).lineLimit(1)
                        }
                        if let fix = rc.recommendedFixes.first {
                            Text("Fix: \(fix)").font(.caption2).foregroundStyle(StudioTheme.accentCyan).lineLimit(2)
                        }
                    }
                    .padding(10)
                    .background(StudioTheme.panelBg)
                    .cornerRadius(8)
                }
            }

            if let samples = node.sampleRuns, !samples.isEmpty {
                sampleRunsList(title: "Recent Failed Runs", runs: samples)
            }
        }
        .studioCard()
    }

    private func selectedNodePanel(node: SankeyV7NodeDTO) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("NODE BREAKDOWN: \(node.label)")
                    .font(.subheadline.bold())
                    .foregroundStyle(StudioTheme.accentPrimary)
                Spacer()
                Text("Succeeded: \(node.successCount) · Failed: \(node.failureCount) · Tokens: \(formatTokens(node.tokens))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(StudioTheme.textSecondary)
                Button("Clear") { selectedNodeId = nil }.buttonStyle(.bordered).controlSize(.small)
            }
            if let reasons = node.topFailureReasons, !reasons.isEmpty {
                ForEach(reasons) { r in
                    Text("• \(r.title) (\(r.count)x) — Fix: \(r.fix)")
                        .font(.caption2)
                        .foregroundStyle(StudioTheme.statusWarning)
                }
            }
            if let samples = node.sampleRuns, !samples.isEmpty {
                sampleRunsList(title: "Sample Runs through \(node.label)", runs: samples)
            }
        }
        .studioCard()
    }

    private func sampleRunsList(title: String, runs: [SankeySampleRunDTO]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.bold()).foregroundStyle(StudioTheme.textPrimary)
            ForEach(runs.prefix(6)) { r in
                let ok = r.status == "completed" || r.status == "succeeded" || r.status == "ok" || r.status == "passed"
                HStack(spacing: 8) {
                    Circle().fill(ok ? StudioTheme.statusHealthy : StudioTheme.statusCritical).frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.objective).font(.caption2.bold()).foregroundStyle(StudioTheme.textPrimary).lineLimit(1)
                        Text("\(r.machineId) · \(r.modelId) · \(r.pattern) · \(formatTokens(r.tokens)) tok")
                            .font(.system(size: 10)).foregroundStyle(StudioTheme.textSecondary)
                        if let err = r.error, !err.isEmpty {
                            Text(err).font(.system(size: 10, design: .monospaced)).foregroundStyle(StudioTheme.statusCritical).lineLimit(1)
                        }
                    }
                    Spacer()
                    Button("Inspect & Replay") {
                        Task { await store.loadRunReplay(id: r.id) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(8)
                .background(StudioTheme.panelBg)
                .cornerRadius(6)
            }
        }
    }

    private func nodeChipStrip(nodes: [SankeyV7NodeDTO]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(nodes.prefix(24)) { node in
                    Button {
                        selectedLinkId = nil
                        selectedNodeId = (selectedNodeId == node.id) ? nil : node.id
                        store.inspect(title: node.label, value: node)
                    } label: {
                        Text("\(node.label) (\(Int(node.value)))")
                            .font(.caption2)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(selectedNodeId == node.id ? StudioTheme.accentPrimary.opacity(0.25) : StudioTheme.panelBg)
                            .foregroundStyle(node.label == "Failed" ? StudioTheme.statusCritical : StudioTheme.textPrimary)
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
