import FleetCore
import SwiftUI

/// Animated telemetry stats tab and detachable window pane driven by `TimelineView(.animation)`.
/// Displays radial tachometers, a reticulating constellation radar, a loop convergence oscilloscope,
/// and animated liquid host harmonic cards.
struct AnimatedFleetStatsView: View {
    @Environment(FleetStore.self) private var store
    var activeRunTokens: Int = 0
    var activeLoopIteration: Int = 1
    var maxLoopIterations: Int = 3
    var activePatternName: String = "Parallel Fan-Out"
    var isEmbeddedInSidebar: Bool = false
    var isRunActive: Bool = false

    var body: some View {
        TimelineView(.animation) { tl in
            let clock = tl.date.timeIntervalSinceReferenceDate
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    headerBanner(clock: clock)
                    radialTachometersGrid(clock: clock)
                    reticulatingConstellationRadar(clock: clock)
                    loopOscilloscope(clock: clock)
                    hostHarmonicCards(clock: clock)
                }
                .padding(isEmbeddedInSidebar ? 12 : 18)
            }
        }
        .background(Color(red: 0.035, green: 0.04, blue: 0.065))
        .environment(\.colorScheme, .dark)
    }

    private func headerBanner(clock: Double) -> some View {
        let pulse = 0.55 + 0.45 * sin(clock * 3.2)
        return HStack(spacing: 10) {
            Circle()
                .fill(FlowStatus.running.color)
                .frame(width: 9, height: 9)
                .opacity(pulse)
            VStack(alignment: .leading, spacing: 2) {
                Text("Live Fleet Telemetry").font(.headline)
                Text("Pattern: \(activePatternName) · Loop \(activeLoopIteration)/\(maxLoopIterations)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !isEmbeddedInSidebar {
                Button("Close") { store.showDetachedStatsWindow = false }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    // MARK: - Animated Radial Tachometers

    private func radialTachometersGrid(clock: Double) -> some View {
        let onlineHosts = store.orderedHosts.filter { $0.1.reachability.isOnline }
        let totalHosts = max(1, store.orderedHosts.count)
        let hostRatio = Double(onlineHosts.count) / Double(totalHosts)

        let totalLoaded = store.orderedHosts.reduce(0) { $0 + $1.1.loadedCount }
        let totalModels = max(1, store.orderedHosts.reduce(0) { $0 + $1.1.modelCount })
        let loadedRatio = min(1.0, Double(totalLoaded) / Double(totalModels))

        let memFractions = onlineHosts.compactMap { $0.1.metrics?.memoryUsedFraction }
        let avgMem = memFractions.isEmpty ? 0.25 : memFractions.reduce(0, +) / Double(memFractions.count)

        let loopRatio = min(1.0, Double(activeLoopIteration) / Double(max(1, maxLoopIterations)))

        let cols = isEmbeddedInSidebar
            ? [GridItem(.flexible()), GridItem(.flexible())]
            : [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]

        return LazyVGrid(columns: cols, spacing: 10) {
            tachometerCard(
                title: "Online Fleet",
                valueText: "\(onlineHosts.count)/\(totalHosts)",
                fraction: hostRatio,
                color: Color(red: 0.22, green: 0.92, blue: 0.56),
                clock: clock,
                phase: 0.0
            )
            tachometerCard(
                title: "Loaded Models",
                valueText: "\(totalLoaded)",
                fraction: max(0.08, loadedRatio),
                color: Color(red: 0.20, green: 0.68, blue: 1.00),
                clock: clock,
                phase: 1.3
            )
            tachometerCard(
                title: "Loop Pass",
                valueText: "\(activeLoopIteration)/\(maxLoopIterations)",
                fraction: loopRatio,
                color: Color(red: 0.68, green: 0.42, blue: 1.00),
                clock: clock,
                phase: 2.4
            )
            tachometerCard(
                title: "Avg Memory",
                valueText: "\(Int(avgMem * 100))%",
                fraction: avgMem,
                color: avgMem > 0.8 ? .orange : Color(red: 0.12, green: 0.86, blue: 0.96),
                clock: clock,
                phase: 3.7
            )
        }
    }

    private func tachometerCard(title: String, valueText: String, fraction: Double, color: Color, clock: Double, phase: Double) -> some View {
        VStack(spacing: 6) {
            Canvas { ctx, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2 + 4)
                let radius = min(size.width, size.height) * 0.38
                let startAngle = Angle.degrees(140)
                let sweep = 260.0
                let wobble = 0.025 * sin(clock * 2.8 + phase)
                let clamped = min(1.0, max(0.04, fraction + wobble))

                var track = Path()
                track.addArc(center: center, radius: radius, startAngle: startAngle,
                             endAngle: Angle.degrees(140 + sweep), clockwise: false)
                ctx.stroke(track, with: .color(.white.opacity(0.10)), style: StrokeStyle(lineWidth: 6, lineCap: .round))

                var arc = Path()
                arc.addArc(center: center, radius: radius, startAngle: startAngle,
                           endAngle: Angle.degrees(140 + sweep * clamped), clockwise: false)
                ctx.drawLayer { l in
                    l.addFilter(.blur(radius: 4))
                    l.stroke(arc, with: .color(color.opacity(0.6)), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                }
                ctx.stroke(arc, with: .color(color), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            }
            .frame(height: 68)
            .overlay {
                Text(valueText)
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .offset(y: 4)
            }
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(color.opacity(0.22)))
    }

    // MARK: - Reticulating Constellation Radar

    private func reticulatingConstellationRadar(clock: Double) -> some View {
        let hosts = store.orderedHosts
        let active = isRunActive || !store.state.runningOperations.isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Sub-Agent Reticulation Radar").font(.caption.weight(.semibold))
                Spacer()
                Text("\(activeRunTokens.formatted()) tok")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Canvas { ctx, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let maxR = min(size.width, size.height) * 0.42

                for ring in [0.35, 0.68, 1.0] {
                    let r = maxR * ring
                    ctx.stroke(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                               with: .color(.white.opacity(0.06)), lineWidth: 1)
                }

                // Sweeping radar beam
                let sweepAngle = active ? (clock * 1.1) : -0.6
                var beam = Path()
                beam.move(to: center)
                beam.addLine(to: CGPoint(x: center.x + cos(sweepAngle) * maxR, y: center.y + sin(sweepAngle) * maxR))
                ctx.stroke(beam, with: .color(FlowStatus.running.color.opacity(active ? 0.35 : 0.15)), lineWidth: 1.5)

                // Core orchestrator orb
                ctx.fill(Path(ellipseIn: CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16)),
                         with: .color(FlowStatus.running.color))

                let count = max(1, hosts.count)
                for (i, pair) in hosts.enumerated() {
                    let (cfg, hs) = pair
                    let angle = (Double(i) / Double(count)) * (.pi * 2) + (active ? clock * 0.12 : 0)
                    let orbitR = maxR * (hs.reachability.isOnline ? 0.72 : 0.92)
                    let hx = center.x + cos(angle) * orbitR
                    let hy = center.y + sin(angle) * orbitR
                    let hPt = CGPoint(x: hx, y: hy)
                    let col = hs.reachability.isOnline ? MachinePalette.color(for: cfg.id) : Color.gray.opacity(0.45)

                    var spoke = Path()
                    spoke.move(to: center)
                    spoke.addLine(to: hPt)
                    ctx.stroke(spoke, with: .color(col.opacity(hs.reachability.isOnline ? 0.35 : 0.12)),
                               style: StrokeStyle(lineWidth: 1, dash: [3, 4], dashPhase: active ? CGFloat(-clock * 20) : 0))

                    // Orbiting sub-agent satellites around each host dot (stationary when idle/completed)
                    let satCount = hs.reachability.isOnline ? max(2, min(4, hs.loadedCount + 1)) : 1
                    for s in 0..<satCount {
                        let satSpeed = active ? (hs.reachability.isOnline ? 2.1 : 0.4) : 0.0
                        let sa = clock * satSpeed + Double(s) * (.pi * 2 / Double(satCount))
                        let sp = CGPoint(x: hx + cos(sa) * 12, y: hy + sin(sa) * 12)
                        var fil = Path()
                        fil.move(to: hPt)
                        fil.addLine(to: sp)
                        ctx.stroke(fil, with: .color(col.opacity(0.45)), lineWidth: 0.8)
                        ctx.fill(Path(ellipseIn: CGRect(x: sp.x - 2.2, y: sp.y - 2.2, width: 4.4, height: 4.4)), with: .color(col))
                    }

                    ctx.fill(Path(ellipseIn: CGRect(x: hx - 5, y: hy - 5, width: 10, height: 10)), with: .color(col))
                    ctx.draw(Text(cfg.id).font(.system(size: 8.5, design: .monospaced)).foregroundColor(.white.opacity(0.7)),
                             at: CGPoint(x: hx, y: hy + 13))
                }
            }
            .frame(height: isEmbeddedInSidebar ? 165 : 220)
            .background(RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.28)))
        }
    }

    // MARK: - Loop & Throughput Oscilloscope

    private func loopOscilloscope(clock: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Harmonic Throughput & Loop Wave").font(.caption.weight(.semibold))
            Canvas { ctx, size in
                let midY = size.height / 2
                let colors: [(Color, Double, Double, Double)] = [
                    (Color(red: 0.20, green: 0.68, blue: 1.00), 1.0, 2.8, 0.0),
                    (Color(red: 0.68, green: 0.42, blue: 1.00), 0.72, 4.1, 1.4),
                    (Color(red: 0.22, green: 0.92, blue: 0.56), 0.48, 5.6, 2.6),
                ]
                for (col, ampScale, speed, phase) in colors {
                    var path = Path()
                    let amp = (size.height * 0.34) * ampScale
                    for x in stride(from: 0.0, through: Double(size.width), by: 4.0) {
                        let nx = x / max(1.0, Double(size.width))
                        let env = sin(nx * .pi)
                        let y = midY + sin(nx * 10.0 - clock * speed + phase) * amp * env
                        if x == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    ctx.stroke(path, with: .color(col.opacity(0.85)), lineWidth: 1.8)
                }
            }
            .frame(height: 74)
            .background(RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.28)))
        }
    }

    // MARK: - Host Harmonic Cards

    private func hostHarmonicCards(clock: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Host Harmonics").font(.caption.weight(.semibold))
            ForEach(store.orderedHosts, id: \.0.id) { cfg, hs in
                let col = MachinePalette.color(for: cfg.id)
                let mem = hs.metrics?.memoryUsedFraction ?? 0
                let gpu = hs.metrics?.gpus.first?.utilizationPercent.map { $0 / 100 } ?? 0
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Circle()
                            .fill(hs.reachability.isOnline ? col : .gray)
                            .frame(width: 7, height: 7)
                        Text(cfg.name).font(.caption.weight(.medium)).lineLimit(1)
                        Spacer()
                        Text("\(hs.loadedCount)/\(hs.modelCount) loaded")
                            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    GeometryReader { g in
                        let w = g.size.width * CGFloat(min(1.0, max(0.03, mem + (hs.reachability.isOnline ? 0.02 * sin(clock * 3) : 0))))
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.08))
                            Capsule().fill(col.opacity(0.8)).frame(width: w)
                        }
                    }
                    .frame(height: 5)
                    if gpu > 0 {
                        Text("GPU \(Int(gpu * 100))% · Mem \(Int(mem * 100))%")
                            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.04)))
            }
        }
    }
}
