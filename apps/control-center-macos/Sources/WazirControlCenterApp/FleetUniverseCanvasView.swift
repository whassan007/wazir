import SwiftUI
import WazirControlCenterCore

struct FleetUniverseCanvasView: View {
    @Bindable var store: ControlCenterStore
    @State private var layoutMode: String = "radial"
    @State private var zoom: CGFloat = 1.0
    @State private var pinnedOffsets: [String: CGSize] = [:]
    @State private var pulsePhase: CGFloat = 0

    private let layouts = [
        ("radial", "Radial"), ("hierarchical", "Hierarchical"), ("force", "Force-Directed"),
        ("hardware", "Hardware-Centered"), ("model", "Model-Centered"),
        ("orchestrator", "Orchestrator-Centered"), ("execution", "Execution-Centered")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("FLEET UNIVERSE TOPOLOGY")
                        .font(.headline)
                        .foregroundStyle(StudioTheme.textPrimary)
                    Text("Control Plane → Canonical Machines → Accelerators → Models → Executions")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.textSecondary)
                }
                Spacer()
                Picker("Layout", selection: $layoutMode) {
                    ForEach(layouts, id: \.0) { l in Text(l.1).tag(l.0) }
                }
                .pickerStyle(.menu)
                .frame(width: 165)

                Button("-") { zoom = max(0.6, zoom - 0.15) }.buttonStyle(.bordered)
                Button("Fit") { zoom = 1.0; pinnedOffsets.removeAll() }.buttonStyle(.bordered)
                Button("+") { zoom = min(2.0, zoom + 0.15) }.buttonStyle(.bordered)

                Button("Discover") {
                    store.discoverFleet()
                }
                .buttonStyle(.borderedProminent)
            }

            let machines = store.canonicalFleet?.machines ?? []
            GeometryReader { geo in
                let size = geo.size
                let center = CGPoint(x: size.width / 2, y: size.height / 2)

                ZStack {
                    StudioTheme.canvasBg

                    Canvas { context, canvasSize in
                        let c = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
                        for (idx, m) in machines.enumerated() {
                            let pos = nodePosition(index: idx, total: max(1, machines.count), center: c, size: canvasSize, id: m.id)
                            var path = Path()
                            path.move(to: c)
                            path.addLine(to: pos)
                            let isOnline = m.status == "online"
                            context.stroke(
                                path,
                                with: .color((isOnline ? StudioTheme.accentCyan : StudioTheme.statusNeutral).opacity(isOnline ? 0.45 : 0.2)),
                                style: StrokeStyle(lineWidth: isOnline ? 2 : 1, dash: isOnline ? [] : [4, 4])
                            )
                            if isOnline && m.totalRuns > 0 {
                                let t = pulsePhase.truncatingRemainder(dividingBy: 1.0)
                                let px = c.x + (pos.x - c.x) * t
                                let py = c.y + (pos.y - c.y) * t
                                context.fill(Path(ellipseIn: CGRect(x: px - 3, y: py - 3, width: 6, height: 6)), with: .color(StudioTheme.statusHealthy))
                            }
                        }
                    }

                    // Control Plane Hub
                    VStack(spacing: 4) {
                        Image(systemName: "cpu.fill").font(.title3).foregroundStyle(StudioTheme.accentPrimary)
                        Text("Wazir Control Plane").font(.caption2.bold()).foregroundStyle(StudioTheme.textPrimary)
                        Text("\(machines.filter { $0.status == "online" }.count)/\(machines.count) online")
                            .font(.caption2).foregroundStyle(StudioTheme.statusHealthy)
                    }
                    .padding(10)
                    .background(StudioTheme.elevatedBg)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(StudioTheme.accentPrimary, lineWidth: 1.5))
                    .cornerRadius(12)
                    .position(center)

                    // Machine Nodes
                    ForEach(Array(machines.enumerated()), id: \.element.id) { idx, m in
                        let pos = nodePosition(index: idx, total: max(1, machines.count), center: center, size: size, id: m.id)
                        machineNodeBadge(m)
                            .position(pos)
                            .gesture(
                                DragGesture()
                                    .onChanged { val in
                                        pinnedOffsets[m.id] = val.translation
                                    }
                            )
                            .onTapGesture {
                                store.inspect(title: m.name, value: m)
                            }
                    }
                }
                .scaleEffect(zoom)
                .cornerRadius(12)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(StudioTheme.borderSubtle, lineWidth: 1))
            }
            .frame(minHeight: 460)
        }
        .padding()
        .background(StudioTheme.canvasBg)
        .onAppear {
            withAnimation(.linear(duration: 2.4).repeatForever(autoreverses: false)) {
                pulsePhase = 1.0
            }
        }
    }

    private func nodePosition(index: Int, total: Int, center: CGPoint, size: CGSize, id: String) -> CGPoint {
        let off = pinnedOffsets[id] ?? .zero
        if layoutMode == "hierarchical" || layoutMode == "hardware" {
            let cols = max(1, min(4, total))
            let row = index / cols
            let col = index % cols
            let x = (size.width / CGFloat(cols + 1)) * CGFloat(col + 1)
            let y = 95 + CGFloat(row) * 145
            return CGPoint(x: x + off.width, y: y + off.height)
        }
        if layoutMode == "orchestrator" {
            let x = size.width * 0.72
            let stepY = max(56.0, (size.height - 80) / CGFloat(max(1, total)))
            let y = 55 + stepY * CGFloat(index)
            return CGPoint(x: x + off.width, y: y + off.height)
        }
        let rx = max(130, size.width * 0.5 - 125)
        let ry = max(110, size.height * 0.5 - 65)
        let angle = (2.0 * .pi / Double(total)) * Double(index) - .pi / 2
        return CGPoint(
            x: center.x + CGFloat(cos(angle)) * rx + off.width,
            y: center.y + CGFloat(sin(angle)) * ry + off.height
        )
    }

    private func machineNodeBadge(_ m: CanonicalMachineDTO) -> some View {
        let isOnline = m.status == "online"
        let ringColor = isOnline ? StudioTheme.statusHealthy : StudioTheme.statusWarning
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle().fill(ringColor).frame(width: 8, height: 8)
                Text(m.name).font(.caption.bold()).lineLimit(1).foregroundStyle(StudioTheme.textPrimary)
            }
            Text("\(m.ramGb.map { "\(Int($0))GB" } ?? "?") · \(m.totalRuns) runs\(m.avgTps.map { String(format: " · %.0f t/s", $0) } ?? "")")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(StudioTheme.textSecondary)
        }
        .padding(8)
        .frame(width: 175, alignment: .leading)
        .background(StudioTheme.elevatedBg)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(ringColor.opacity(0.6), lineWidth: 1))
        .cornerRadius(8)
    }
}
