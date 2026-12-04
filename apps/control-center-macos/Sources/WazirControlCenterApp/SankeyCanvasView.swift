import SwiftUI
import WazirControlCenterCore

struct SankeyCanvasView: View {
    @Bindable var store: ControlCenterStore
    
    var body: some View {
        VStack(spacing: 20) {
            // Header Bar
            HStack {
                Text("WAZIR / FLEET INTELLIGENCE")
                    .font(.headline)
                
                Spacer()
                
                Picker("Lens", selection: $store.selectedLens) {
                    ForEach(SankeyLens.allCases, id: \.self) { lens in
                        Text(lens.rawValue).tag(lens)
                    }
                }
                .pickerStyle(MenuPickerStyle())
                .onChange(of: store.selectedLens) { _, _ in
                    Task {
                        await store.loadSankey()
                    }
                }
                
                Picker("Window", selection: $store.selectedWindowHours) {
                    ForEach([24, 72, 168, 720], id: \.self) { hours in
                        Text("\(hours)h").tag(hours)
                    }
                }
                .pickerStyle(MenuPickerStyle())
                .onChange(of: store.selectedWindowHours) { _, _ in
                    Task {
                        await store.loadSankey()
                    }
                }
            }
            
            // KPI Cards
            HStack(spacing: 16) {
                KPIView(title: "Attempts", value: "\(store.sankey?.summary.totalAttempts ?? 0)")
                    .studioCard()
                
                KPIView(title: "Succeeded", value: "\(store.sankey?.summary.succeeded ?? 0)")
                    .studioCard()
                
                KPIView(title: "Local Tokens", value: "\(store.sankey?.summary.totalTokens ?? 0)")
                    .studioCard()
                
                KPIView(title: "Success Rate", value: "\(Int(((store.sankey?.summary.successRate ?? 0) * 100).rounded()))%")
                    .studioCard()
            }
            
            // Canvas
            if let sankey = store.sankey {
                Canvas { context, size in
                    var nodeCenters: [String: CGPoint] = [:]
                    let columns = Dictionary(grouping: sankey.nodes, by: \.column)
                    
                    for col in 0...3 {
                        let nodes = columns[col] ?? []
                        let columnX = 40 + CGFloat(col) * ((size.width - 80) / 3.0)
                        
                        var yPosition: CGFloat = 40
                        
                        let maxVal = max(1.0, nodes.map(\.value).max() ?? 1.0)
                        for node in nodes {
                            let nodeHeight = max(22, (node.value / maxVal) * 100)
                            
                            nodeCenters[node.id] = CGPoint(x: columnX, y: yPosition + nodeHeight / 2)
                            // Draw node rect
                            let rect = CGRect(x: columnX - 40, y: yPosition, width: 80, height: nodeHeight)
                            context.fill(
                                Path(roundedRect: rect, cornerRadius: 6),
                                with: .color(StudioTheme.accentPrimary)
                            )
                            
                            // Draw node label
                            let labelRect = CGRect(x: columnX - 40, y: yPosition + (nodeHeight - 16) / 2, width: 80, height: 16)
                            context.fill(
                                Path(labelRect),
                                with: .color(.white)
                            )
                            
                            // Draw text
                            let text = Text(node.label)
                                .font(.caption2)
                                .foregroundColor(.white)
                            
                            context.draw(text, at: CGPoint(x: columnX, y: yPosition + nodeHeight / 2), anchor: .center)
                            
                            yPosition += nodeHeight + 10
                        }
                    }
                    
                    // Draw ribbons
                    for link in sankey.links {
                        let source = sankey.nodes.first { $0.id == link.source }
                        let target = sankey.nodes.first { $0.id == link.target }
                        
                        guard let sourceNode = source, let targetNode = target else { continue }
                        
                        let sourceColumnX = 40 + CGFloat(sourceNode.column) * ((size.width - 80) / 3.0)
                        let targetColumnX = 40 + CGFloat(targetNode.column) * ((size.width - 80) / 3.0)
                        
                        let sourceY = nodeCenters[sourceNode.id]?.y ?? (size.height / 2)
                        let targetY = nodeCenters[targetNode.id]?.y ?? (size.height / 2)
                        
                        let path = Path { p in
                            p.move(to: CGPoint(x: sourceColumnX + 40, y: sourceY))
                            p.addCurve(
                                to: CGPoint(x: targetColumnX - 40, y: targetY),
                                control1: CGPoint(x: sourceColumnX + 60, y: sourceY),
                                control2: CGPoint(x: targetColumnX - 60, y: targetY)
                            )
                        }
                        
                        let maxLinkVal = max(1.0, sankey.links.map(\.value).max() ?? 1.0)
                        let lineWidth = max(2, min(24, (link.value / maxLinkVal) * 20))
                        
                        context.stroke(
                            path,
                            with: .color(StudioTheme.accentCyan),
                            lineWidth: lineWidth
                        )
                    }
                }
                .frame(minHeight: 320)
                
                // Node Chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(sankey.nodes, id: \.id) { node in
                            Button(action: {
                                store.inspect(title: node.label, value: node)
                            }) {
                                Text(node.label)
                                    .font(.caption2)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8)
                                            .fill(StudioTheme.accentPrimary)
                                    )
                                    .foregroundColor(.white)
                            }
                        }
                    }
                }
                .padding(.top, 8)
                
                // Insight Banner
                Text(sankey.summary.efficiencyInsight)
                    .studioCard()
            } else {
                ProgressView("Loading Execution Flow...")
                Button("Load") {
                    Task {
                        await store.loadSankey()
                    }
                }
            }
        }
        .padding()
    }
}

struct KPIView: View {
    let title: String
    let value: String
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundColor(.secondary)
            
            Text(value)
                .font(.title2)
                .fontWeight(.bold)
        }
    }
}
