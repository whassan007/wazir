import SwiftUI
import WazirControlCenterCore

struct ContentView: View {
    @Bindable var store: ControlCenterStore
    @AppStorage("studioColorScheme") private var colorSchemePref: String = "dark"

    var body: some View {
        NavigationSplitView {
            List(ControlCenterStore.NavigationItem.allCases, selection: $store.selectedNavigationItem) { item in
                Label(item.title, systemImage: item.systemImage)
                    .tag(item)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 220)
        } detail: {
            HStack(spacing: 0) {
                Group {
                    switch store.selectedNavigationItem {
                    case .intelligence:
                        SankeyCanvasView(store: store)
                    case .universe:
                        FleetUniverseCanvasView(store: store)
                    case .overview:
                        OverviewDashboardView(store: store)
                    case .fleet:
                        FleetHardwareView(store: store)
                    case .models:
                        ModelObservatoryView(store: store)
                    case .endpoints:
                        EndpointObservatoryView(store: store)
                    case .runs:
                        RunsInvestigationView(store: store)
                    case .studio:
                        WorkflowPipelineView(store: store)
                    case .optimization:
                        OptimizationLabView(store: store)
                    case .analyst:
                        AiAnalystView(store: store)
                    case .logs:
                        FleetLogsView(store: store)
                    case .lifecycle:
                        FleetLifecycleView(store: store)
                    case .setup:
                        SetupWorkspaceView(store: store)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)

                if store.isInspectorVisible {
                    Divider()
                    InspectorDrawerView(store: store)
                        .frame(width: 370)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Wazir Fleet Intelligence Studio")
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Picker("Project", selection: $store.selectedProject) {
                    Text("All Projects").tag("all")
                    ForEach(store.availableProjects, id: \.self) { p in
                        Text(p).tag(p)
                    }
                }
                .frame(width: 140)
                .onChange(of: store.selectedProject) { _, _ in
                    Task {
                        await store.loadSankey()
                        await store.loadV7Observatories()
                    }
                }

                Picker("Range", selection: $store.selectedWindowHours) {
                    Text("All Time").tag(0)
                    Text("24h").tag(24)
                    Text("72h").tag(72)
                    Text("7d").tag(168)
                    Text("30d").tag(720)
                }
                .frame(width: 100)
                .onChange(of: store.selectedWindowHours) { _, _ in
                    Task {
                        await store.loadSankey()
                        await store.loadV7Observatories()
                    }
                }
            }

            ToolbarItem(placement: .status) {
                Button {
                    store.showDiagnosticsPopover.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(store.connectionState.color)
                            .frame(width: 8, height: 8)
                        Text(store.connectionState.label)
                            .font(.caption.weight(.medium))
                    }
                }
                .buttonStyle(.plain)
                .popover(isPresented: $store.showDiagnosticsPopover) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Control Plane Diagnostics").font(.headline)
                        Text("URL: \(store.apiBaseURL)").font(.caption.monospaced())
                        Text("Backend Version: \(store.backendVersion ?? "-")").font(.caption)
                        Text("App Build: \(store.appBuildIdentifier)").font(.caption.monospaced())
                        if let compat = store.compatibilityReport {
                            HStack(spacing: 6) {
                                Image(systemName: compat.compatible ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(compat.compatible ? .green : .orange)
                                Text(compat.compatible ? "Compatible (Schema \(compat.apiSchemaVersion))" : "Incompatible: \(compat.mismatches.joined(separator: ", "))")
                                    .font(.caption)
                            }
                        }
                        Text("State: \(store.connectionState.label)").font(.caption)
                        if store.connectionState != .connected {
                            Button("Retry Connection") {
                                Task { await store.refresh() }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding()
                    .frame(width: 340)
                }
            }

            ToolbarItemGroup(placement: .primaryAction) {
                if store.isSyncingBackground {
                    ProgressView().controlSize(.small)
                }
                Button("Command Palette") {
                    store.isCommandPalettePresented = true
                }
                .keyboardShortcut("k", modifiers: [.command])

                Button {
                    Task { await store.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .keyboardShortcut("r", modifiers: [.command])

                Button {
                    colorSchemePref = (colorSchemePref == "dark") ? "light" : "dark"
                } label: {
                    Image(systemName: colorSchemePref == "dark" ? "sun.max" : "moon.stars")
                }
                .help("Toggle Dark / Light Appearance")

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
