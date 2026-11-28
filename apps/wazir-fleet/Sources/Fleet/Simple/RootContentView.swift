import FleetCore
import SwiftUI

/// Entry view: routes to the Simple interface (default) or the Wired control plane.
struct ContentView: View {
    @AppStorage(InterfaceMode.storageKey) private var modeRaw = InterfaceMode.defaultMode.rawValue

    var body: some View {
        switch InterfaceMode(rawValue: modeRaw) ?? InterfaceMode.defaultMode {
        case .wired: WiredContentView()
        case .simple: SimpleContentView()
        }
    }
}

/// Menu bar content: the "foreman" in Simple, the full status panel in Wired.
struct MenuBarRootView: View {
    @AppStorage(InterfaceMode.storageKey) private var modeRaw = InterfaceMode.defaultMode.rawValue

    var body: some View {
        if (InterfaceMode(rawValue: modeRaw) ?? InterfaceMode.defaultMode) == .wired {
            MenuBarView()
        } else {
            SimpleMenuBarView()
        }
    }
}

/// The Simple interface: five destinations plus ⌘K, one safety control, one project switcher.
struct SimpleContentView: View {
    @Environment(FleetStore.self) private var store
    @AppStorage("fleet.simple.onboardingComplete") private var onboardingComplete = false

    var body: some View {
        @Bindable var store = store
        NavigationSplitView {
            List(selection: $store.simpleSelection) {
                ForEach(SimpleDestination.allCases) { dest in
                    Label(dest.title, systemImage: dest.systemImage)
                        .badge(badge(for: dest))
                        .tag(dest)
                        .help(dest.question)
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .top) {
                ProjectSwitcherView()
                    .padding(.horizontal, FleetTheme.Spacing.s)
                    .padding(.top, FleetTheme.Spacing.s)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    store.showReleaseNotesSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles.rectangle.stack.fill")
                            .foregroundStyle(Color.accentColor)
                        Text("What's New · \(FleetReleaseNotesCatalog.currentVersionTag)")
                            .font(.caption.weight(.medium))
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                SafetyModeControl()
                Button {
                    store.showCommandPalette = true
                } label: {
                    Label("Search or command", systemImage: "magnifyingglass")
                }
                .help("Search, navigate or run a command (⌘K)")
                Button {
                    store.showNewMissionSheet = true
                } label: {
                    Label("New Mission", systemImage: "plus")
                }
                .help("Start a new mission (⌘N)")
            }
        }
        .sheet(isPresented: $store.showNewMissionSheet) {
            NewMissionSheet().environment(store)
        }
        .sheet(isPresented: $store.showCommandPalette) {
            CommandPaletteView().environment(store)
        }
        .sheet(isPresented: Binding(get: { !onboardingComplete }, set: { if !$0 { onboardingComplete = true } })) {
            OnboardingView().environment(store)
        }
        .sheet(item: $store.pendingPlan) { plan in
            PlanSheet(plan: plan)
        }
        .sheet(isPresented: $store.showReleaseNotesSheet) {
            ReleaseNotesView()
                .frame(minWidth: 860, idealWidth: 920, minHeight: 620, idealHeight: 680)
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusCommandBar)) { _ in
            store.showCommandPalette = true
        }
        .navigationTitle(store.activeProjectName)
    }

    @ViewBuilder private var detail: some View {
        switch store.simpleSelection ?? .today {
        case .today: TodayView()
        case .missions: MissionsView()
        case .ship: ShipView()
        case .team: TeamView()
        case .business: BusinessView()
        }
    }

    private func badge(for dest: SimpleDestination) -> Int {
        switch dest {
        case .today: store.missionsNeedingOperator.count
        case .missions: store.missions.filter { $0.status == .running }.count
        default: 0
        }
    }
}

/// The one global safety control. Always visible, always truthful.
struct SafetyModeControl: View {
    @Environment(FleetStore.self) private var store

    var body: some View {
        let mode = store.safetyMode
        Menu {
            ForEach(SafetyMode.allCases) { m in
                Button {
                    store.setSafetyMode(m)
                } label: {
                    Label("\(m.title) — \(m.explanation)", systemImage: m == mode ? "checkmark" : m.systemImage)
                }
            }
            if store.safetyModeIsInconsistent {
                Divider()
                Text("Some settings disagree. Pick a mode to make them consistent.")
            }
        } label: {
            Label(mode.title, systemImage: mode.systemImage)
                .foregroundStyle(mode.themeStatus.color)
        }
        .help("Safety mode: \(mode.title). \(mode.explanation)")
        .accessibilityLabel("Safety mode, \(mode.title)")
        .accessibilityHint(mode.explanation)
    }
}

/// Menu commands for interface mode and Simple navigation.
struct InterfaceCommands: Commands {
    var store: FleetStore
    @AppStorage(InterfaceMode.storageKey) private var modeRaw = InterfaceMode.defaultMode.rawValue

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Picker("Interface", selection: $modeRaw) {
                ForEach(InterfaceMode.allCases) { mode in
                    Text(mode.title).tag(mode.rawValue)
                }
            }
            .pickerStyle(.inline)
            Button(modeRaw == InterfaceMode.wired.rawValue ? "Switch to Simple Interface" : "Switch to Wired Interface") {
                modeRaw = modeRaw == InterfaceMode.wired.rawValue ? InterfaceMode.simple.rawValue : InterfaceMode.wired.rawValue
            }
            .keyboardShortcut("w", modifiers: [.command, .option])
            Divider()
            ForEach(SimpleDestination.allCases) { dest in
                Button(dest.title) {
                    modeRaw = InterfaceMode.simple.rawValue
                    store.simpleSelection = dest
                }
                .keyboardShortcut(dest.shortcut, modifiers: .command)
            }
        }
        CommandGroup(replacing: .newItem) {
            Button("New Mission…") {
                modeRaw = InterfaceMode.simple.rawValue
                store.showNewMissionSheet = true
            }
            .keyboardShortcut("n", modifiers: .command)
        }
    }
}
