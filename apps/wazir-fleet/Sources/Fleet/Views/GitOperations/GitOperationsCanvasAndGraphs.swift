import FleetCore
import SwiftUI

// MARK: - Interactive Topology Graph & Commit DAG & Conflict Heatmaps (Sections 5, 6, 9)

struct GitTopologyGraphCanvas: View {
    var snapshot: RepositoryTopologySnapshot
    @Binding var selectedNodeID: String?
    @State private var pan: CGSize = .zero
    @State private var zoom: CGFloat = 1.0
    @State private var dragStartPan: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.05, green: 0.06, blue: 0.08)))
                ctx.translateBy(x: pan.width, y: pan.height)
                ctx.scaleBy(x: zoom, y: zoom)

                let positions = computePositions(size: size)
                for edge in snapshot.edges {
                    guard let from = positions[edge.sourceID], let to = positions[edge.targetID] else { continue }
                    var path = Path()
                    path.move(to: CGPoint(x: from.midX, y: from.midY))
                    path.addLine(to: CGPoint(x: to.midX, y: to.midY))
                    let color: Color = edge.isProposed ? .purple : .blue.opacity(0.65)
                    let style = edge.isProposed
                        ? StrokeStyle(lineWidth: 2, dash: [6, 4])
                        : StrokeStyle(lineWidth: 1.8)
                    ctx.stroke(path, with: .color(color), style: style)
                }

                for node in snapshot.nodes {
                    guard let rect = positions[node.id] else { continue }
                    let selected = selectedNodeID == node.id
                    let borderColor: Color = nodeColor(for: node)
                    let shape = Path(roundedRect: rect, cornerRadius: 10)
                    ctx.fill(shape, with: .color(Color(red: 0.09, green: 0.11, blue: 0.15)))
                    ctx.stroke(shape, with: .color(selected ? .white : borderColor), lineWidth: selected ? 2.2 : 1.4)

                    ctx.draw(
                        Text(node.label).font(.system(size: 12, weight: .semibold)).foregroundColor(.white),
                        at: CGPoint(x: rect.minX + 10, y: rect.minY + 16),
                        anchor: .leading
                    )
                    ctx.draw(
                        Text(node.subtitle).font(.system(size: 10, design: .monospaced)).foregroundColor(.white.opacity(0.65)),
                        at: CGPoint(x: rect.minX + 10, y: rect.minY + 33),
                        anchor: .leading
                    )
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if hypot(v.translation.width, v.translation.height) > 3 {
                            pan = CGSize(width: dragStartPan.width + v.translation.width, height: dragStartPan.height + v.translation.height)
                        }
                    }
                    .onEnded { v in
                        dragStartPan = pan
                        if hypot(v.translation.width, v.translation.height) <= 3 {
                            let world = CGPoint(x: (v.startLocation.x - pan.width) / zoom, y: (v.startLocation.y - pan.height) / zoom)
                            let positions = computePositions(size: geo.size)
                            selectedNodeID = positions.first(where: { $0.value.contains(world) })?.key
                        }
                    }
            )
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 6) {
                    Button("-") { zoom = max(0.5, zoom - 0.15) }.controlSize(.small)
                    Text("\(Int(zoom * 100))%").font(.caption.monospacedDigit())
                    Button("+") { zoom = min(2.0, zoom + 0.15) }.controlSize(.small)
                    Button("Reset") { zoom = 1.0; pan = .zero; dragStartPan = .zero }.controlSize(.small)
                }
                .padding(8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                .padding(10)
            }
        }
    }

    private func computePositions(size: CGSize) -> [String: CGRect] {
        var out: [String: CGRect] = [:]
        let cols = max(2, min(4, Int(max(size.width, 600) / 220)))
        for (idx, n) in snapshot.nodes.enumerated() {
            let col = idx % cols
            let row = idx / cols
            let x = 28 + CGFloat(col) * 220
            let y = 28 + CGFloat(row) * 76
            out[n.id] = CGRect(x: x, y: y, width: 196, height: 50)
        }
        return out
    }

    private func nodeColor(for node: TopologyGraphNode) -> Color {
        if node.isProtected { return .green }
        switch node.syncState {
        case .synchronized: return .green
        case .ahead, .behind: return .blue
        case .diverged, .squashedSubtree: return .orange
        case .unverified: return .gray
        }
    }
}

struct CommitDAGListView: View {
    var commits: [GitCommitNode]
    @Binding var selectedSHAs: Set<String>
    var onAddSelectedToCanvas: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Commit DAG (\(commits.count) loaded)").font(.headline)
                Spacer()
                if !selectedSHAs.isEmpty {
                    Button("Transfer \(selectedSHAs.count) to Reconciliation Canvas") {
                        onAddSelectedToCanvas()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            List(commits) { c in
                HStack(spacing: 10) {
                    Toggle("", isOn: Binding(
                        get: { selectedSHAs.contains(c.sha) },
                        set: { on in if on { selectedSHAs.insert(c.sha) } else { selectedSHAs.remove(c.sha) } }
                    ))
                    .labelsHidden()
                    Circle()
                        .fill(c.isRevert ? Color.red : (c.isMergeCommit ? Color.purple : Color.blue))
                        .frame(width: 9, height: 9)
                    Text(c.shortSHA).font(.caption.monospaced()).foregroundStyle(.secondary)
                    Text(c.subject).font(.callout).lineLimit(1)
                    Spacer()
                    ForEach(c.branchRefs.prefix(2), id: \.self) { ref in
                        Chip(text: ref, color: .green)
                    }
                    ForEach(c.tags.prefix(2), id: \.self) { tag in
                        Chip(text: tag, color: .orange, systemImage: "tag")
                    }
                    Text(c.authorName).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
    }
}

struct ConflictHeatmapAndDiffView: View {
    var report: ConflictAnalysisReport?

    var body: some View {
        if let report {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Cross-Branch Conflict Heatmap").font(.headline)
                    if report.branchHeatmap.isEmpty {
                        Text("Select at least 2 candidates to compute pairwise conflict matrix.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(report.branchHeatmap) { cell in
                            HStack {
                                Text("\(cell.branchA) ↔ \(cell.branchB)").font(.callout.monospaced())
                                Spacer()
                                Chip(text: "\(cell.overlappingFileCount) overlap", color: .blue)
                                Chip(text: "\(cell.confirmedConflictCount) L1", color: cell.confirmedConflictCount > 0 ? .red : .green)
                                Chip(text: "\(cell.structuralConflictCount) L2", color: cell.structuralConflictCount > 0 ? .orange : .green)
                                Chip(text: "\(cell.semanticHypothesisCount) L3", color: cell.semanticHypothesisCount > 0 ? .purple : .gray)
                            }
                            .padding(8)
                            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }

                    Text("Three-Way Diff Preview").font(.headline)
                    ForEach(report.threeWayDiffs, id: \.filePath) { diff in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(diff.filePath).font(.callout.monospaced().weight(.semibold))
                                Spacer()
                                Chip(text: diff.hasConflictMarkers ? "Conflict Markers" : "Clean Merge", color: diff.hasConflictMarkers ? .red : .green)
                            }
                            Text(diff.mergedPreview.prefix(600))
                                .font(.caption.monospaced())
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .padding(10)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(12)
            }
        } else {
            ContentUnavailableView("No Conflict Analysis Yet", systemImage: "exclamationmark.triangle", description: Text("Run Analyze on the Reconciliation Canvas."))
        }
    }
}
