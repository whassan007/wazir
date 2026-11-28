import FleetCore
import SwiftUI

/// Modal sheet for creating a new Mission as a draft or starting it immediately.
struct NewMissionSheet: View {
    @Environment(FleetStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private struct CriterionDraft: Identifiable, Equatable {
        var id: UUID = UUID()
        var text: String
    }

    @State private var goal: String = ""
    @State private var title: String = ""
    @State private var clientName: String = ""
    @State private var criteria: [CriterionDraft] = []
    @State private var newCriterionText: String = ""
    @State private var suggestionFeedback: String?

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 0) {
            headerSection
                .padding(.horizontal, FleetTheme.Spacing.page)
                .padding(.top, FleetTheme.Spacing.l)
                .padding(.bottom, FleetTheme.Spacing.m)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.l) {
                    projectAndSafetySection
                    goalSection
                    detailsSection
                    acceptanceCriteriaSection
                }
                .padding(FleetTheme.Spacing.page)
            }

            Divider()

            footerSection
                .padding(.horizontal, FleetTheme.Spacing.page)
                .padding(.vertical, FleetTheme.Spacing.m)
        }
        .frame(minWidth: 560, idealWidth: 640, minHeight: 480, idealHeight: 620)
        .onAppear {
            if goal.isEmpty, !store.newMissionDraftGoal.isEmpty {
                goal = store.newMissionDraftGoal
            }
        }
        .onDisappear {
            store.newMissionDraftGoal = ""
        }
    }

    // MARK: - Sections

    private var headerSection: some View {
        SimplePageHeader(
            title: "New Mission",
            subtitle: "Describe the outcome you want your team to deliver."
        ) {
            projectBadge
        }
    }

    private var projectBadge: some View {
        HStack(spacing: FleetTheme.Spacing.s) {
            Label(store.activeProjectName, systemImage: "folder.fill")
                .font(FleetTheme.Typography.content.weight(.medium))
            Text("·")
                .foregroundStyle(.secondary)
            Label(activeBranchName, systemImage: "arrow.triangle.branch")
                .font(FleetTheme.Typography.meta.monospaced())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, FleetTheme.Spacing.m)
        .padding(.vertical, FleetTheme.Spacing.xs + 2)
        .background(.background.secondary, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator.opacity(0.5)))
        .help(store.projectFolderPath)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Project \(store.activeProjectName), branch \(activeBranchName)")
    }

    private var projectAndSafetySection: some View {
        FleetCard(padding: FleetTheme.Spacing.m) {
            HStack(alignment: .center, spacing: FleetTheme.Spacing.m) {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                    HStack(spacing: FleetTheme.Spacing.s) {
                        Text("Safety Mode")
                            .font(FleetTheme.Typography.cardTitle)
                        StatusBadge(store.safetyMode.title, status: store.safetyMode.themeStatus)
                    }
                    Text(store.safetyMode.explanation)
                        .font(FleetTheme.Typography.content)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: FleetTheme.Spacing.m)

                Picker("Safety Mode", selection: safetyModeBinding) {
                    ForEach(SafetyMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(maxWidth: 240)
                .accessibilityLabel("Safety Mode")
                .accessibilityValue(store.safetyMode.title)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var goalSection: some View {
        VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text("Goal")
                    .font(FleetTheme.Typography.cardTitle)
                Spacer()
                Text("Required")
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $goal)
                    .font(FleetTheme.Typography.body)
                    .scrollContentBackground(.hidden)
                    .padding(FleetTheme.Spacing.s)
                    .frame(minHeight: 110, maxHeight: 180)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: FleetTheme.Radius.control))
                    .overlay(
                        RoundedRectangle(cornerRadius: FleetTheme.Radius.control)
                            .strokeBorder(.separator.opacity(0.6))
                    )
                    .accessibilityLabel("Mission goal")

                if goal.isEmpty {
                    Text("What should your team build, fix, or verify? Tip: include sentences with “must”, “should”, or “verify” to auto-suggest acceptance criteria.")
                        .font(FleetTheme.Typography.content)
                        .foregroundStyle(.tertiary)
                        .padding(FleetTheme.Spacing.m)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private var detailsSection: some View {
        HStack(alignment: .top, spacing: FleetTheme.Spacing.l) {
            VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Title")
                        .font(FleetTheme.Typography.cardTitle)
                    Spacer()
                    Text("Optional")
                        .font(FleetTheme.Typography.meta)
                        .foregroundStyle(.secondary)
                }
                TextField(suggestedTitlePlaceholder, text: $title)
                    .textFieldStyle(.roundedBorder)
                    .font(FleetTheme.Typography.content)
                    .accessibilityLabel("Mission title, optional. Defaults to \(suggestedTitlePlaceholder)")
            }
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Client")
                        .font(FleetTheme.Typography.cardTitle)
                    Spacer()
                    Text("Optional")
                        .font(FleetTheme.Typography.meta)
                        .foregroundStyle(.secondary)
                }
                TextField("Client or account name", text: $clientName)
                    .textFieldStyle(.roundedBorder)
                    .font(FleetTheme.Typography.content)
                    .accessibilityLabel("Client name, optional")

                if !clientSuggestions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: FleetTheme.Spacing.xs) {
                            Text("Recent:")
                                .font(FleetTheme.Typography.meta)
                                .foregroundStyle(.secondary)
                            ForEach(clientSuggestions, id: \.self) { suggestion in
                                Button {
                                    clientName = suggestion
                                } label: {
                                    Text(suggestion)
                                        .font(FleetTheme.Typography.meta.weight(.medium))
                                        .padding(.horizontal, FleetTheme.Spacing.s)
                                        .padding(.vertical, 2)
                                        .background(
                                            clientName == suggestion
                                                ? Color.accentColor.opacity(0.18)
                                                : Color.secondary.opacity(0.12),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Use client \(suggestion)")
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var acceptanceCriteriaSection: some View {
        FleetCard(padding: FleetTheme.Spacing.m) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Acceptance Criteria")
                        .font(FleetTheme.Typography.cardTitle)
                    Text("Checks your team should satisfy before delivering.")
                        .font(FleetTheme.Typography.meta)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    suggestCriteriaFromGoal()
                } label: {
                    Label("Suggest from goal", systemImage: "sparkles")
                        .font(FleetTheme.Typography.content)
                }
                .controlSize(.small)
                .disabled(trimmedGoal.isEmpty)
                .help("Extract sentences or bullets from the goal containing 'must', 'should', or 'verify'")
                .accessibilityLabel("Suggest acceptance criteria from goal")
            }

            if let suggestionFeedback {
                Text(suggestionFeedback)
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: FleetTheme.Spacing.s) {
                TextField("Add an acceptance check…", text: $newCriterionText)
                    .textFieldStyle(.roundedBorder)
                    .font(FleetTheme.Typography.content)
                    .onSubmit {
                        addNewCriterion()
                    }
                    .accessibilityLabel("New acceptance criterion")

                Button {
                    addNewCriterion()
                } label: {
                    Label("Add", systemImage: "plus")
                        .font(FleetTheme.Typography.content)
                }
                .disabled(trimmedNewCriterion.isEmpty)
                .accessibilityLabel("Add acceptance criterion")
            }

            if criteria.isEmpty {
                ContentUnavailableView {
                    Label("No Acceptance Criteria Yet", systemImage: "checklist")
                        .font(FleetTheme.Typography.content.weight(.medium))
                } description: {
                    Text("Add criteria above or suggest them from a goal that uses words like “must”, “should”, or “verify”.")
                        .font(FleetTheme.Typography.meta)
                } actions: {
                    if !trimmedGoal.isEmpty {
                        Button("Suggest from goal") {
                            suggestCriteriaFromGoal()
                        }
                        .controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 110)
            } else {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                    ForEach($criteria) { $item in
                        HStack(spacing: FleetTheme.Spacing.s) {
                            Image(systemName: "checkmark.circle")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)

                            TextField("Criterion", text: $item.text)
                                .textFieldStyle(.roundedBorder)
                                .font(FleetTheme.Typography.content)
                                .accessibilityLabel("Acceptance criterion")

                            Button(role: .destructive) {
                                removeCriterion(id: item.id)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Remove criterion")
                            .accessibilityLabel("Remove criterion \(item.text)")
                        }
                    }
                }
                .padding(.top, FleetTheme.Spacing.xs)
            }
        }
    }

    private var footerSection: some View {
        HStack(spacing: FleetTheme.Spacing.m) {
            HStack(spacing: FleetTheme.Spacing.xs) {
                Text("Project:")
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)
                Text(store.activeProjectName)
                    .font(FleetTheme.Typography.meta.weight(.semibold))
                Text("(\(activeBranchName))")
                    .font(FleetTheme.Typography.meta.monospaced())
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Target project \(store.activeProjectName) on branch \(activeBranchName)")

            Spacer()

            Button("Cancel", role: .cancel) {
                cancelAndDismiss()
            }
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Cancel new mission")

            Button("Save as Draft") {
                saveDraftAndDismiss()
            }
            .disabled(trimmedGoal.isEmpty)
            .accessibilityLabel("Save mission as draft")

            Button("Start Mission") {
                startMissionAndDismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(trimmedGoal.isEmpty)
            .accessibilityLabel("Start mission now")
        }
    }

    // MARK: - Derived State & Bindings

    private var trimmedGoal: String {
        goal.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedNewCriterion: String {
        newCriterionText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var suggestedTitlePlaceholder: String {
        Mission.suggestedTitle(for: goal)
    }

    private var activeBranchName: String {
        let branch = store.selectedTargetBranch.trimmingCharacters(in: .whitespacesAndNewlines)
        if !branch.isEmpty { return branch }
        if let gitBranch = store.projectContext?.gitBranch.trimmingCharacters(in: .whitespacesAndNewlines),
           !gitBranch.isEmpty {
            return gitBranch
        }
        return "main"
    }

    private var safetyModeBinding: Binding<SafetyMode> {
        Binding(
            get: { store.safetyMode },
            set: { store.setSafetyMode($0) }
        )
    }

    private var clientSuggestions: [String] {
        var seen = Set<String>()
        var distinct: [String] = []
        for raw in store.missions.compactMap(\.clientName) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                distinct.append(trimmed)
            }
        }
        return distinct.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var resolvedCriteriaList: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in criteria {
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        let pending = trimmedNewCriterion
        if !pending.isEmpty, seen.insert(pending.lowercased()).inserted {
            result.append(pending)
        }
        return result
    }

    // MARK: - Actions

    private func addNewCriterion() {
        let text = trimmedNewCriterion
        guard !text.isEmpty else { return }
        let exists = criteria.contains {
            $0.text.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(text) == .orderedSame
        }
        if !exists {
            criteria.append(CriterionDraft(text: text))
        }
        newCriterionText = ""
        suggestionFeedback = nil
    }

    private func removeCriterion(id: UUID) {
        criteria.removeAll { $0.id == id }
    }

    private func suggestCriteriaFromGoal() {
        let suggestions = Self.suggestAcceptanceCriteria(from: goal)
        guard !suggestions.isEmpty else {
            suggestionFeedback = "No sentences or bullets with “must”, “should”, or “verify” found in the goal."
            return
        }
        var addedCount = 0
        for suggestion in suggestions {
            let alreadyPresent = criteria.contains {
                $0.text.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(suggestion) == .orderedSame
            }
            if !alreadyPresent {
                criteria.append(CriterionDraft(text: suggestion))
                addedCount += 1
            }
        }
        suggestionFeedback = addedCount > 0
            ? "Added \(addedCount) suggested \(addedCount == 1 ? "check" : "checks") from goal."
            : "All matching checks from the goal are already in the list."
    }

    @discardableResult
    private func createMissionFromForm() -> Mission {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanClient = clientName.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.createMission(
            goal: trimmedGoal,
            title: cleanTitle.isEmpty ? nil : cleanTitle,
            acceptanceCriteria: resolvedCriteriaList,
            clientName: cleanClient.isEmpty ? nil : cleanClient
        )
    }

    private func cancelAndDismiss() {
        store.newMissionDraftGoal = ""
        store.showNewMissionSheet = false
        dismiss()
    }

    private func saveDraftAndDismiss() {
        guard !trimmedGoal.isEmpty else { return }
        _ = createMissionFromForm()
        store.newMissionDraftGoal = ""
        store.showNewMissionSheet = false
        dismiss()
    }

    private func startMissionAndDismiss() {
        guard !trimmedGoal.isEmpty else { return }
        let mission = createMissionFromForm()
        store.startMission(mission.id)
        store.newMissionDraftGoal = ""
        store.showNewMissionSheet = false
        dismiss()
    }

    // MARK: - Local Deterministic Criterion Extraction

    /// Splits a goal into sentences or bullet lines containing `must`, `should`, or `verify`.
    static func suggestAcceptanceCriteria(from goal: String) -> [String] {
        let keywords = ["must", "should", "verify"]
        var candidates: [String] = []

        for rawLine in goal.components(separatedBy: .newlines) {
            let strippedLine = stripBulletPrefix(from: rawLine)
            guard !strippedLine.isEmpty else { continue }
            let sentences = splitIntoSentences(strippedLine)
            for sentence in sentences {
                let cleaned = stripBulletPrefix(from: sentence)
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".;")))
                guard !cleaned.isEmpty else { continue }
                let fitsKeyword = keywords.contains { keyword in
                    cleaned.localizedCaseInsensitiveContains(keyword)
                }
                if fitsKeyword {
                    candidates.append(cleaned)
                }
            }
        }

        var seen = Set<String>()
        var deduplicated: [String] = []
        for candidate in candidates {
            let key = candidate.lowercased()
            if seen.insert(key).inserted {
                deduplicated.append(candidate)
            }
        }
        return deduplicated
    }

    private static func stripBulletPrefix(from text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = ["- [ ] ", "- [x] ", "- [X] ", "[ ] ", "[x] ", "[X] ", "- ", "* ", "• ", "+ "]
        for prefix in prefixes where result.hasPrefix(prefix) {
            result = String(result.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return result
        }
        // Strip leading numbered list prefixes such as "1. " or "2) "
        var digitsCount = 0
        for ch in result {
            if ch.isNumber {
                digitsCount += 1
            } else {
                break
            }
        }
        if digitsCount > 0 {
            let afterDigits = result.dropFirst(digitsCount)
            if afterDigits.hasPrefix(". ") || afterDigits.hasPrefix(") ") {
                result = String(afterDigits.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return result
    }

    private static func splitIntoSentences(_ line: String) -> [String] {
        var results: [String] = []
        var current = ""
        var iterator = line.makeIterator()
        var currentChar = iterator.next()

        while let ch = currentChar {
            let nextChar = iterator.next()
            if ch == "." || ch == "!" || ch == "?" || ch == ";" {
                let nextIsBoundary = nextChar?.isWhitespace ?? true
                if nextIsBoundary {
                    let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        results.append(trimmed)
                    }
                    current = ""
                    currentChar = nextChar
                    continue
                }
            }
            current.append(ch)
            currentChar = nextChar
        }

        let remaining = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !remaining.isEmpty {
            results.append(remaining)
        }
        return results
    }
}
