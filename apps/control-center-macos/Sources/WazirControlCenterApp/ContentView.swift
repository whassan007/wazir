import SwiftUI
import WazirControlCenterCore

struct ContentView: View {
    @Bindable var store: ControlCenterStore
    
    var body: some View {
        NavigationSplitView {
            List(ControlCenterStore.NavigationItem.allCases, selection: $store.selectedNavigationItem) { item in
                Label(item.title, systemImage: item.systemImage)
                    .tag(item)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        } detail: {
            HSplitView {
                switch store.selectedNavigationItem {
                case .intelligence:
                    SankeyCanvasView(store: store)
                case .universe:
                    FleetUniverseCanvasView(store: store)
                case .overview:
                    OverviewStudioView(store: store)
                case .fleet:
                    FleetTableView(store: store)
                case .models:
                    ModelsMatrixView(store: store)
                case .endpoints:
                    EndpointsView(store: store)
                case .runs:
                    RunsListView(store: store)
                case .studio:
                    WorkflowStudioView(store: store)
                case .optimization:
                    OptimizationLabView(store: store)
                case .analyst:
                    AiAnalystView(store: store)
                case .setup:
                    SetupWorkspaceView(store: store)
                }
                
                if store.isInspectorVisible {
                    InspectorDrawerView(store: store)
                        .frame(minWidth: 260, idealWidth: 320, maxWidth: 400)
                }
            }
        }
        .navigationTitle("Control Center")
        .toolbar {
            ToolbarItem(placement: .status) {
                HStack(spacing: 8) {
                    Text(store.connectionState.label)
                        .font(.caption)
                    
                    Text(store.apiBaseURL)
                        .font(.caption)
                        .truncationMode(.middle)
                        .frame(maxWidth: 200, alignment: .leading)
                    
                    if let version = store.backendVersion {
                        Text(version)
                            .font(.caption)
                    } else {
                        Text("-")
                            .font(.caption)
                    }
                    
                    Button("Retry") {
                        Task {
                            await store.refresh()
                        }
                    }
                    .buttonStyle(.bordered)
                    .font(.caption)
                }
            }
            
            ToolbarItemGroup(placement: .primaryAction) {
                if store.isSyncingBackground {
                    ProgressView()
                        .controlSize(.small)
                }

                Button("Setup") {
                    store.selectedNavigationItem = .setup
                }

                Button("Command Palette") {
                    store.isCommandPalettePresented = true
                }
                .keyboardShortcut("k", modifiers: [.command])
                
                Button("Refresh") {
                    Task {
                        await store.refresh()
                    }
                }
                .keyboardShortcut("r", modifiers: [.command])

                Button {
                    store.isInspectorVisible.toggle()
                } label: {
                    Image(systemName: "sidebar.right")
                }
            }
        }
        .sheet(isPresented: $store.isCommandPalettePresented) {
            CommandPaletteSheet(store: store)
        }
        .task {
            await store.start()
        }
    }
}
