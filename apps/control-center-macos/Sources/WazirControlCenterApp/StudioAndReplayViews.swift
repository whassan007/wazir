import SwiftUI
import WazirControlCenterCore

struct WorkflowStudioView: View {
    @Bindable var store: ControlCenterStore
    
    var body: some View {
        VStack(spacing: 20) {
            HStack {
                Text("Workflow Studio")
                    .font(.largeTitle)
                    .fontWeight(.bold)
                Spacer()
                Button("Validate DAG") {
                    Task { await store.validateCurrentStudioGraph() }
                }
                .buttonStyle(.borderedProminent)
            }
            
            HStack {
                VStack {
                    Text("Templates")
                        .font(.headline)
                    Picker("Template", selection: $store.selectedTemplateId) {
                        ForEach(store.studioTemplates, id: \.id) { template in
                            Text(template.name).tag(template.id)
        }
    }
    .pickerStyle(.menu)
}
                VStack {
                    Text("Nodes")
                        .font(.headline)
                    ScrollView {
                        LazyVStack {
                            ForEach(store.studioNodes) { node in
                                Text(node.label ?? node.id)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.gray.opacity(0.2))
                                    .cornerRadius(4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 2)
            }
        }
        }
        .frame(maxHeight: 200)
        }
        }
        
        ScrollView {
            VStack(spacing: 10) {
                ForEach(store.studioEdges) { edge in
                    HStack {
                        Text(edge.source)
                        Image(systemName: "arrow.right")
                        Text(edge.target)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.gray.opacity(0.2))
                    .cornerRadius(4)
                }
            }
        }
        .frame(maxHeight: 200)
        }
        .padding()
    }
}

struct InspectorDrawerView: View {
    @Bindable var store: ControlCenterStore
    
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(store.inspectorTitle ?? "Inspector")
                    .font(.headline)
                Spacer()
                Button("Close") {
                    store.isInspectorVisible = false
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
            .background(Color.gray.opacity(0.1))
            
            ScrollView {
                Text(store.inspectorJSON)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .padding()
            }
            .frame(maxHeight: 300)
            
            if let stage = store.selectedReplay?.stages.first {
                Divider()
                ScrollView {
                    ForEach(store.selectedReplay?.stages ?? []) { stage in
                        Text(stage.label)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.gray.opacity(0.2))
                        .cornerRadius(4)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                    }
                }
                .frame(maxHeight: 200)
            }
        }
        .frame(width: 300)
        .background(Color.white)
        .border(Color.gray, width: 1)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.gray.opacity(0.3), lineWidth: 1)
        )
    }
}

struct CommandPaletteSheet: View {
    @Bindable var store: ControlCenterStore
    @State private var query = ""
    
    var filteredItems: [ControlCenterStore.NavigationItem] {
        guard !query.isEmpty else { return ControlCenterStore.NavigationItem.allCases }
        return ControlCenterStore.NavigationItem.allCases.filter { item in
            item.rawValue.lowercased().contains(query.lowercased())
        }
    }
    
    var body: some View {
        VStack {
            TextField("Jump to workspace...", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            
            List(filteredItems, id: \.self) { item in
                Text(item.rawValue)
                    .padding(.vertical, 4)
            }
        }
        .frame(width: 500, height: 360)
        .background(StudioTheme.panelBg)
        .cornerRadius(8)
        .shadow(radius: 10)
    }
}
