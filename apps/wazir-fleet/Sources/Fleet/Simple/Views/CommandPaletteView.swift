import FleetCore
import SwiftUI

/// Spotlight-style ⌘K command palette for the Simple interface.
/// Searches and executes navigation, missions, projects, actions, and fleet commands.
@MainActor
struct CommandPaletteView: View {
    @Environment(FleetStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(InterfaceMode.storageKey) private var interfaceModeRaw = InterfaceMode.defaultMode.rawValue

    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var isSearchFocused: Bool

    private static let maxResultsPerGroup = 8
    private static let fleetCommandVerbs: Set<String> = [
        "add", "pull", "remove", "update", "reload", "refresh", "list", "help"
    ]

    enum GroupKind: String, CaseIterable, Identifiable {
        case actions = "Actions"
        case fleetCommand = "Fleet Command"
        case navigate = "Navigate"
        case missions = "Missions"
        case projects = "Projects"

        var id: String { rawValue }
    }

    struct PaletteItem: Identifiable {
        let id: String
        let group: GroupKind
        let icon: String
        let title: String
        let subtitle: String
        let subtitleIsMonospaced: Bool
        let badgeText: String?
        let badgeStatus: FleetTheme.Status?
        let shortcutHint: String?
        let score: Int
        let action: @MainActor () -> Void
    }

    struct PaletteGroup: Identifiable {
        let kind: GroupKind
        let items: [PaletteItem]
        var id: String { kind.id }
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let groups = buildGroups()
        let flatItems = groups.flatMap(\.items)
        let clampedIndex = flatItems.isEmpty ? 0 : min(max(0, selectedIndex), flatItems.count - 1)
        let selectedID = flatItems.indices.contains(clampedIndex) ? flatItems[clampedIndex].id : nil

        VStack(spacing: 0) {
            searchHeader(flatItems: flatItems, clampedIndex: clampedIndex)
            Divider()
            if flatItems.isEmpty {
                emptyState
            } else {
                resultsList(groups: groups, flatItems: flatItems, selectedID: selectedID)
            }
            Divider()
            footerBar(resultCount: flatItems.count)
        }
        .frame(width: 620, height: 440)
        .background(.background)
        .onAppear {
            selectedIndex = 0
            isSearchFocused = true
            Task { @MainActor in
                isSearchFocused = true
            }
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
    }

    // MARK: - Subviews

    private func searchHeader(flatItems: [PaletteItem], clampedIndex: Int) -> some View {
        HStack(spacing: FleetTheme.Spacing.m) {
            Image(systemName: "magnifyingglass")
                .font(.title3)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("Type a command, mission goal, project, or destination…", text: $query)
                .textFieldStyle(.plain)
                .font(FleetTheme.Typography.body)
                .focused($isSearchFocused)
                .onSubmit {
                    runItem(at: clampedIndex, in: flatItems)
                }
                .onKeyPress(.upArrow) {
                    moveSelection(by: -1, total: flatItems.count)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    moveSelection(by: 1, total: flatItems.count)
                    return .handled
                }
                .onKeyPress(.escape) {
                    closePalette()
                    return .handled
                }
                .accessibilityLabel("Command palette search")
                .accessibilityHint("Filter destinations, missions, projects, actions, or fleet commands. Use Up and Down arrows to select, Return to run, Escape to close.")

            if !query.isEmpty {
                Button {
                    query = ""
                    selectedIndex = 0
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search query")
            }

            Button("Esc") {
                closePalette()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .keyboardShortcut(.cancelAction)
            .help("Close command palette (Esc)")
            .accessibilityLabel("Close command palette")
        }
        .padding(.horizontal, FleetTheme.Spacing.l)
        .padding(.vertical, FleetTheme.Spacing.m)
    }

    private func resultsList(groups: [PaletteGroup], flatItems: [PaletteItem], selectedID: String?) -> some View {
        let indexByID = indexLookup(for: flatItems)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: FleetTheme.Spacing.m) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                            Text(group.kind.rawValue)
                                .font(FleetTheme.Typography.meta.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, FleetTheme.Spacing.s)
                                .accessibilityAddTraits(.isHeader)

                            ForEach(group.items) { item in
                                let itemIndex = indexByID[item.id] ?? 0
                                let isSelected = item.id == selectedID
                                resultRow(item: item, isSelected: isSelected) {
                                    selectedIndex = itemIndex
                                    item.action()
                                }
                                .id(item.id)
                            }
                        }
                    }
                }
                .padding(FleetTheme.Spacing.m)
            }
            .onChange(of: selectedID) { _, newID in
                guard let newID else { return }
                withAnimation(.easeInOut(duration: 0.12)) {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
        }
    }

    private func resultRow(item: PaletteItem, isSelected: Bool, onTrigger: @escaping () -> Void) -> some View {
        Button(action: onTrigger) {
            HStack(spacing: FleetTheme.Spacing.m) {
                Image(systemName: item.icon)
                    .font(.body.weight(.medium))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .frame(width: 24, alignment: .center)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(FleetTheme.Typography.content.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(item.subtitle)
                        .font(item.subtitleIsMonospaced ? FleetTheme.Typography.meta.monospaced() : FleetTheme.Typography.meta)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: FleetTheme.Spacing.s)

                if let badgeText = item.badgeText, let badgeStatus = item.badgeStatus {
                    StatusBadge(badgeText, status: badgeStatus)
                }

                if let shortcutHint = item.shortcutHint {
                    Text(shortcutHint)
                        .font(FleetTheme.Typography.meta.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 4))
                }
            }
            .padding(.horizontal, FleetTheme.Spacing.m)
            .padding(.vertical, FleetTheme.Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected ? Color.accentColor.opacity(0.14) : Color.clear,
                in: RoundedRectangle(cornerRadius: FleetTheme.Radius.control)
            )
            .overlay(
                RoundedRectangle(cornerRadius: FleetTheme.Radius.control)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.45) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: FleetTheme.Radius.control))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.title). \(item.subtitle)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Matching Results", systemImage: "magnifyingglass")
        } description: {
            Text("Start a new mission from your query or clear the search filter.")
        } actions: {
            Button("New Mission from Search") {
                startNewMissionFromQuery(trimmedQuery)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel("Start a new mission from current search query")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func footerBar(resultCount: Int) -> some View {
        HStack(spacing: FleetTheme.Spacing.l) {
            Label("↑↓ Move", systemImage: "arrow.up.arrow.down")
            Label("↩ Run", systemImage: "return")
            Label("Esc Close", systemImage: "escape")
            Spacer()
            Text("\(resultCount) \(resultCount == 1 ? "command" : "commands")")
        }
        .font(FleetTheme.Typography.meta)
        .foregroundStyle(.secondary)
        .padding(.horizontal, FleetTheme.Spacing.l)
        .padding(.vertical, FleetTheme.Spacing.s)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Selection & Execution

    private func moveSelection(by delta: Int, total: Int) {
        guard total > 0 else {
            selectedIndex = 0
            return
        }
        let current = min(max(0, selectedIndex), total - 1)
        selectedIndex = (current + delta + total) % total
    }

    private func runItem(at index: Int, in items: [PaletteItem]) {
        guard items.indices.contains(index) else { return }
        items[index].action()
    }

    private func closePalette() {
        store.showCommandPalette = false
        dismiss()
    }

    private func startNewMissionFromQuery(_ goalText: String) {
        store.newMissionDraftGoal = goalText
        store.showCommandPalette = false
        dismiss()
        store.showNewMissionSheet = true
        Task { @MainActor in
            store.showNewMissionSheet = true
        }
    }

    private func indexLookup(for items: [PaletteItem]) -> [String: Int] {
        var map: [String: Int] = [:]
        for (idx, item) in items.enumerated() {
            map[item.id] = idx
        }
        return map
    }

    // MARK: - Providers

    private func buildGroups() -> [PaletteGroup] {
        let q = trimmedQuery
        let actions = buildActionItems(query: q)
        let fleetCommands = buildFleetCommandItems(query: q)
        let navigation = buildNavigationItems(query: q)
        let missions = buildMissionItems(query: q)
        let projects = buildProjectItems(query: q)

        let orderedCandidates: [(GroupKind, [PaletteItem])]
        if q.isEmpty {
            orderedCandidates = [
                (.navigate, navigation),
                (.actions, actions),
                (.missions, missions),
                (.projects, projects),
            ]
        } else {
            orderedCandidates = [
                (.actions, actions),
                (.fleetCommand, fleetCommands),
                (.navigate, navigation),
                (.missions, missions),
                (.projects, projects),
            ]
        }

        return orderedCandidates.compactMap { kind, items in
            let capped = Array(items.prefix(Self.maxResultsPerGroup))
            guard !capped.isEmpty else { return nil }
            return PaletteGroup(kind: kind, items: capped)
        }
    }

    private func buildNavigationItems(query: String) -> [PaletteItem] {
        var results: [PaletteItem] = []
        let activeDestination = store.simpleSelection ?? .today

        for dest in SimpleDestination.allCases {
            let title = "Go to \(dest.title)"
            let subtitle = dest.question
            guard let score = matchScore(query: query, primary: title, secondary: subtitle, keywords: [dest.rawValue, dest.title]) else {
                continue
            }
            let isCurrent = activeDestination == dest
            results.append(
                PaletteItem(
                    id: "nav.\(dest.rawValue)",
                    group: .navigate,
                    icon: dest.systemImage,
                    title: title,
                    subtitle: subtitle,
                    subtitleIsMonospaced: false,
                    badgeText: isCurrent ? "Current" : nil,
                    badgeStatus: isCurrent ? .neutral : nil,
                    shortcutHint: shortcutLabel(for: dest),
                    score: score,
                    action: {
                        store.simpleSelection = dest
                        closePalette()
                    }
                )
            )
        }

        return sortItems(results, queryIsEmpty: query.isEmpty)
    }

    private func buildMissionItems(query: String) -> [PaletteItem] {
        var results: [PaletteItem] = []
        for mission in store.missions {
            let title = mission.title
            let clientPrefix = mission.clientName.map { "\($0) · " } ?? ""
            let subtitle = "\(clientPrefix)\(mission.projectName) — \(mission.goal)"
            guard let score = matchScore(
                query: query,
                primary: title,
                secondary: subtitle,
                keywords: [mission.status.title, mission.projectName, mission.clientName ?? "", mission.branch ?? ""]
            ) else {
                continue
            }
            results.append(
                PaletteItem(
                    id: "mission.\(mission.id.uuidString)",
                    group: .missions,
                    icon: "target",
                    title: title,
                    subtitle: subtitle,
                    subtitleIsMonospaced: false,
                    badgeText: mission.status.title,
                    badgeStatus: themeStatus(for: mission.status),
                    shortcutHint: nil,
                    score: score,
                    action: {
                        store.selectedMissionID = mission.id
                        store.simpleSelection = .missions
                        closePalette()
                    }
                )
            )
        }
        return Array(sortItems(results, queryIsEmpty: query.isEmpty).prefix(Self.maxResultsPerGroup))
    }

    private func buildProjectItems(query: String) -> [PaletteItem] {
        var results: [PaletteItem] = []
        for path in store.discoveredCodeProjects {
            let folderName = URL(fileURLWithPath: path).lastPathComponent
            let title = folderName.isEmpty ? path : folderName
            let isCurrent = path == store.projectFolderPath
            guard let score = matchScore(
                query: query,
                primary: title,
                secondary: path,
                keywords: ["project", "switch", "repo", folderName]
            ) else {
                continue
            }
            results.append(
                PaletteItem(
                    id: "project.\(path)",
                    group: .projects,
                    icon: "folder",
                    title: title,
                    subtitle: path,
                    subtitleIsMonospaced: true,
                    badgeText: isCurrent ? "Active" : nil,
                    badgeStatus: isCurrent ? .ok : nil,
                    shortcutHint: nil,
                    score: score,
                    action: {
                        store.loadProjectFolder(path: path)
                        closePalette()
                    }
                )
            )
        }
        return Array(sortItems(results, queryIsEmpty: query.isEmpty).prefix(Self.maxResultsPerGroup))
    }

    private func buildActionItems(query: String) -> [PaletteItem] {
        var staticActions: [PaletteItem] = []

        // 1. Check ship readiness
        let shipTitle = "Check ship readiness"
        let shipSubtitle = "Review quality gates, blockers, and delivery checklist"
        if let score = matchScore(query: query, primary: shipTitle, secondary: shipSubtitle, keywords: ["ship", "deliver", "client", "readiness", "gates"]) {
            staticActions.append(
                PaletteItem(
                    id: "action.checkShipReadiness",
                    group: .actions,
                    icon: "shippingbox",
                    title: shipTitle,
                    subtitle: shipSubtitle,
                    subtitleIsMonospaced: false,
                    badgeText: nil,
                    badgeStatus: nil,
                    shortcutHint: nil,
                    score: score,
                    action: {
                        store.simpleSelection = .ship
                        closePalette()
                    }
                )
            )
        }

        // 2. Safety modes: Rehearse / Ask Me / Autopilot
        let currentSafety = store.safetyMode
        for mode in SafetyMode.allCases {
            let title = "Safety: \(mode.title)"
            let subtitle = mode.explanation
            if let score = matchScore(query: query, primary: title, secondary: subtitle, keywords: ["safety", "mode", mode.rawValue, mode.title]) {
                let isCurrent = currentSafety == mode
                staticActions.append(
                    PaletteItem(
                        id: "action.safety.\(mode.rawValue)",
                        group: .actions,
                        icon: mode.systemImage,
                        title: title,
                        subtitle: subtitle,
                        subtitleIsMonospaced: false,
                        badgeText: isCurrent ? "Active" : nil,
                        badgeStatus: isCurrent ? mode.themeStatus : nil,
                        shortcutHint: nil,
                        score: score,
                        action: {
                            store.setSafetyMode(mode)
                            closePalette()
                        }
                    )
                )
            }
        }

        // 3. Switch to Wired interface
        let wiredTitle = "Switch to Wired interface"
        let wiredSubtitle = InterfaceMode.wired.explanation
        if let score = matchScore(query: query, primary: wiredTitle, secondary: wiredSubtitle, keywords: ["wired", "advanced", "interface", "control plane", "developer"]) {
            staticActions.append(
                PaletteItem(
                    id: "action.switchToWired",
                    group: .actions,
                    icon: "slider.horizontal.3",
                    title: wiredTitle,
                    subtitle: wiredSubtitle,
                    subtitleIsMonospaced: false,
                    badgeText: nil,
                    badgeStatus: nil,
                    shortcutHint: "⌥⌘W",
                    score: score,
                    action: {
                        interfaceModeRaw = InterfaceMode.wired.rawValue
                        closePalette()
                    }
                )
            )
        }

        let sortedStatic = sortItems(staticActions, queryIsEmpty: query.isEmpty)

        // When query is non-empty, "New mission: <query>" is ALWAYS first.
        guard !query.isEmpty else {
            return Array(sortedStatic.prefix(Self.maxResultsPerGroup))
        }

        let newMissionItem = PaletteItem(
            id: "action.newMissionDraft",
            group: .actions,
            icon: "plus.circle.fill",
            title: "New mission: \(query)",
            subtitle: "Open the new mission sheet with this goal in \(store.activeProjectName)",
            subtitleIsMonospaced: false,
            badgeText: store.safetyMode.title,
            badgeStatus: store.safetyMode.themeStatus,
            shortcutHint: "↩",
            score: Int.max,
            action: {
                startNewMissionFromQuery(query)
            }
        )

        var combined = [newMissionItem]
        combined.append(contentsOf: sortedStatic.prefix(Self.maxResultsPerGroup - 1))
        return combined
    }

    private func buildFleetCommandItems(query: String) -> [PaletteItem] {
        guard !query.isEmpty else { return [] }
        let parser = CommandParser(config: store.config)
        let parsedCommand = try? parser.parse(query)
        let hasFleetPrefix = startsWithFleetVerb(query)

        guard parsedCommand != nil || hasFleetPrefix else { return [] }

        let subtitle: String
        let badgeText: String
        let badgeStatus: FleetTheme.Status
        if parsedCommand != nil {
            subtitle = "Execute or plan this fleet command across your machines"
            badgeText = "Ready"
            badgeStatus = .ok
        } else {
            subtitle = "Submit to the fleet command parser (add, pull, remove, update, reload, refresh, list, help)"
            badgeText = "Command"
            badgeStatus = .neutral
        }

        return [
            PaletteItem(
                id: "fleet.command",
                group: .fleetCommand,
                icon: "terminal",
                title: "Run fleet command: \(query)",
                subtitle: subtitle,
                subtitleIsMonospaced: false,
                badgeText: badgeText,
                badgeStatus: badgeStatus,
                shortcutHint: nil,
                score: 900,
                action: {
                    store.commandText = query
                    store.submitCommand()
                    closePalette()
                }
            )
        ]
    }

    // MARK: - Fuzzy & Contains Matching

    private func startsWithFleetVerb(_ input: String) -> Bool {
        guard let firstToken = CommandParser.tokenize(input).first?.lowercased() else {
            return false
        }
        return Self.fleetCommandVerbs.contains(firstToken)
    }

    /// Returns a positive score when `query` matches `primary`, `secondary`, or `keywords`
    /// via case-insensitive contains or character-subsequence fuzzy match; returns `nil` otherwise.
    private func matchScore(query: String, primary: String, secondary: String, keywords: [String] = []) -> Int? {
        guard !query.isEmpty else { return 1 }

        let needle = query.lowercased()
        let primaryLow = primary.lowercased()
        let secondaryLow = secondary.lowercased()
        let keywordsLow = keywords.joined(separator: " ").lowercased()
        let combined = "\(primaryLow) \(secondaryLow) \(keywordsLow)"

        if primaryLow == needle { return 1000 }
        if primaryLow.hasPrefix(needle) { return 850 }
        if primaryLow.contains(needle) { return 700 }
        if keywordsLow.contains(needle) { return 600 }
        if secondaryLow.contains(needle) { return 500 }

        // Multi-token match: every word in the query matches via contains or subsequence.
        let queryTokens = needle.split(whereSeparator: \.isWhitespace).map(String.init)
        if queryTokens.count > 1 {
            var tokenScore = 0
            for token in queryTokens {
                if primaryLow.contains(token) {
                    tokenScore += 120
                } else if combined.contains(token) {
                    tokenScore += 80
                } else if let fuzzy = subsequenceScore(needle: token, haystack: primaryLow) {
                    tokenScore += fuzzy
                } else {
                    return nil
                }
            }
            return tokenScore
        }

        // Single-token fuzzy subsequence match against primary title or keywords.
        if let primaryFuzzy = subsequenceScore(needle: needle, haystack: primaryLow) {
            return 200 + primaryFuzzy
        }
        for kw in keywords where !kw.isEmpty {
            if let kwFuzzy = subsequenceScore(needle: needle, haystack: kw.lowercased()) {
                return 100 + kwFuzzy
            }
        }

        return nil
    }

    /// Checks whether all characters of `needle` appear in order in `haystack`.
    /// Rewards contiguous runs and word-boundary hits.
    private func subsequenceScore(needle: String, haystack: String) -> Int? {
        guard !needle.isEmpty, needle.count <= haystack.count else { return nil }
        var hIndex = haystack.startIndex
        var score = 0
        var consecutive = 0

        for ch in needle {
            guard let found = haystack[hIndex...].firstIndex(of: ch) else {
                return nil
            }
            if found == hIndex {
                consecutive += 1
                score += 15 + consecutive * 5
            } else {
                consecutive = 0
                score += 5
            }
            hIndex = haystack.index(after: found)
        }
        return score
    }

    private func sortItems(_ items: [PaletteItem], queryIsEmpty: Bool) -> [PaletteItem] {
        guard !queryIsEmpty else { return items }
        return items.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    private func shortcutLabel(for dest: SimpleDestination) -> String {
        switch dest {
        case .today: "⌘1"
        case .missions: "⌘2"
        case .ship: "⌘3"
        case .team: "⌘4"
        case .business: "⌘5"
        }
    }

    private func themeStatus(for status: Mission.Status) -> FleetTheme.Status {
        switch status {
        case .draft: .neutral
        case .running: .running
        case .needsApproval: .attention
        case .needsDecision: .failure
        case .readyForReview: .warning
        case .accepted: .ok
        case .discarded: .neutral
        }
    }
}
