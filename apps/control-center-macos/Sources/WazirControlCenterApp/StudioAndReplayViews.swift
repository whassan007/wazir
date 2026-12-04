import SwiftUI
import WazirControlCenterCore

struct WorkflowStudioView: View {
    @Bindable var store: ControlCenterStore
    
    var body: some View {
        VStack {
            HStack {
                Button("Validate DAG") {
                    Task { await store.validateCurrentStudioGraph() }
                }
                Spacer()
            }
            .padding()
            
            ScrollView {
                VStack {
                    ForEach(store.studioTemplates) { template in
                        Text(template.name)
                    }
                }
            }
        }
    }
}

struct InspectorDrawerView: View {
    let store: ControlCenterStore
    
    var body: some View {
        VStack {
            Text(store.inspectorTitle)
            Text(store.inspectorJSON)
        }
    }
}

struct CommandPaletteSheet: View {
    @Bindable var store: ControlCenterStore
    
    var body: some View {
        VStack {
            ForEach(ControlCenterStore.NavigationItem.allCases) { item in
                Button(item.rawValue) {
                    store.selectedNavigationItem = item
                    store.isCommandPalettePresented = false
                }
            }
        }
    }
}
