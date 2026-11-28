import FleetCore
import SwiftUI

// MARK: - 1. Loop Observatory Panel (Section 8)

struct LoopObservatoryPanelView: View {
    let session: PromptEvolutionSessionState
    @Binding var selectedMetricKeys: Set<String>
    @State private var showCharts = false
    @AppStorage("fleet.loopObservatory.isCollapsed") private var isCollapsed = false

    var body: some View {
        let counters = session.counters
        let latestTrackB = session.trackBEvaluations.last
        let baselineTrackB = session.trackBEvaluations.first
        let qualityDelta: String = {
            if let base = baselineTrackB?.verifiedQualityScore, let curr = latestTrackB?.verifiedQualityScore {
                return String(format: "%+.1f", curr - base)
            }
            return "N/M"
        }()
        let totalTokens = session.attempts.reduce(0) { $0 + $1.tokensUsed }
        let costValues = session.attempts.compactMap(\.costUSD)
        let costLabel = costValues.isEmpty ? "N/M" : String(format: "$%.4f", costValues.reduce(0, +))
        let totalPlan = session.loops.reduce(0.0) { $0 + $1.planningSeconds }
        let totalExec = session.loops.reduce(0.0) { $0 + $1.executingSeconds }
        let totalEval = session.loops.reduce(0.0) { $0 + $1.evaluatingSeconds }
        let totalTime = totalPlan + totalExec + totalEval

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.snappy) { isCollapsed.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                        Label("Loop Observatory", systemImage: "gauge.with.dots.needle.33percent")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Chip(text: "L\(session.currentLoopIndex)/\(session.stagnationPolicy.maxLoopBudget)", color: .blue)
                Chip(text: "Revs \(counters.uniquePromptRevisions)", color: .teal)
                Chip(text: "Att \(counters.totalExecutionAttempts)", color: .indigo)

                if isCollapsed {
                    Text("\(totalTokens) tok · \(costLabel) · \(String(format: "%.1fs", totalTime))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Chip(text: "Dup \(counters.duplicateProposals)", color: counters.duplicateProposals == 0 ? .green : .orange)
                    Chip(text: "Fb \(counters.modelFallbackAttempts)", color: counters.modelFallbackAttempts == 0 ? .secondary : .orange)
                    Chip(text: "Appr \(counters.humanApprovals)", color: .green)
                }

                Spacer()
                if let reason = session.stoppingReason {
                    Chip(text: reason.rawValue, color: .orange, systemImage: "pause.circle.fill")
                }
                if !isCollapsed {
                    Button(showCharts ? "Hide Charts" : "Charts") {
                        withAnimation(.snappy) { showCharts.toggle() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            if !isCollapsed {
                HStack(spacing: 8) {
                    observatoryStat("Quality", latestTrackB?.displayQualityLabel ?? "Insufficient evidence")
                    observatoryStat("Δ Base", qualityDelta)
                    observatoryStat("Audit", latestTrackB?.displayAuditLabel ?? "N/M")
                    observatoryStat("Resolved", latestTrackB?.verifiedDefectsResolved.map { "\($0)" } ?? "N/M")
                    observatoryStat("Tokens/Cost", "\(totalTokens) · \(costLabel)")
                    observatoryStat("Time (P/E/V)", String(format: "%.1fs (%.0f/%.0f/%.0fs)", totalTime, totalPlan, totalExec, totalEval))
                }

                if showCharts {
                    HStack(spacing: 8) {
                        sparklineCard("Quality by Loop", values: session.trackBEvaluations.compactMap(\.verifiedQualityScore), color: .green)
                        sparklineCard("Prompt Change Δ", values: session.loops.map(\.changeMagnitude), color: .blue)
                        sparklineCard("Duration / Iter (s)", values: session.loops.map { $0.planningSeconds + $0.executingSeconds + $0.evaluatingSeconds }, color: .purple)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(Color(red: 0.055, green: 0.062, blue: 0.088))
    }

    private func observatoryStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.system(size: 9)).foregroundStyle(.secondary)
            Text(value).font(.caption2.monospacedDigit().weight(.medium)).lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.04)))
    }

    private func sparklineCard(_ title: String, values: [Double], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 9)).foregroundStyle(.secondary)
            if values.isEmpty {
                Text("Insufficient evidence").font(.caption2).foregroundStyle(.secondary)
            } else {
                let maxVal = max(0.01, values.max() ?? 1.0)
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, val in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(color.opacity(0.85))
                            .frame(width: 8, height: max(3, CGFloat(val / maxVal) * 18))
                    }
                }
                .frame(height: 18)
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.04)))
    }
}

// MARK: - 2. Horizontal Prompt Evolution Timeline (Section 3)

struct PromptEvolutionTimelineView: View {
    let session: PromptEvolutionSessionState
    @Binding var isCompact: Bool
    let onSelectRevision: (ImmutablePromptRevision) -> Void
    @AppStorage("fleet.promptTimeline.isCollapsed") private var isTimelineCollapsed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.snappy) { isTimelineCollapsed.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isTimelineCollapsed ? "chevron.right" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                        Label("Prompt Evolution Timeline (\(session.revisions.count) revision\(session.revisions.count == 1 ? "" : "s"))", systemImage: "clock.arrow.circlepath")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Spacer()
                if !isTimelineCollapsed {
                    Button(isCompact ? "Expand Cards" : "Compact Mode") {
                        withAnimation(.snappy) { isCompact.toggle() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            if !isTimelineCollapsed {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: true) {
                        LazyHStack(spacing: 8) {
                            ForEach(session.revisions) { rev in
                                promptCard(rev)
                                    .id(rev.revisionID)
                                    .onTapGesture { onSelectRevision(rev) }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .onChange(of: session.revisions.count) { _, _ in
                        if let last = session.revisions.last {
                            withAnimation { proxy.scrollTo(last.revisionID, anchor: .trailing) }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(Color(red: 0.048, green: 0.055, blue: 0.078))
    }

    private func promptCard(_ rev: ImmutablePromptRevision) -> some View {
        let isActive = rev.revisionID == session.activeRevisionID
        let isInspected = rev.revisionID == session.inspectedRevisionID
        let color = stateColor(rev.visualState)
        let localTime = ExactTimestampFormatter.parseUTC(rev.createdAt).map { ExactTimestampFormatter.localDisplay($0) } ?? rev.createdAt

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("L\(rev.loopIndex) · R\(rev.revisionNumber) · #\(rev.latestAttemptNumber)")
                    .font(.caption.monospaced().weight(.bold))
                Chip(text: rev.visualState.rawValue, color: color)
                if isActive {
                    Chip(text: "ACTIVE", color: .blue)
                }
            }

            Text(rev.title)
                .font(.caption.weight(.medium))
                .lineLimit(1)

            if !isCompact {
                Text("Hash \(rev.promptHash.prefix(10)) · Parent \(rev.parentRevisionID.map { String($0.prefix(6)) } ?? "ROOT")")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                Text("By \(rev.createdByModel) (\(rev.providerID)) @ \(rev.workerID)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(localTime)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Text("+\(rev.requirementsAdded) -\(rev.requirementsRemoved) ~\(rev.requirementsModified)")
                        .font(.caption2.monospacedDigit())
                    if let q = rev.trackAPromptQualityScore {
                        Text(String(format: "P:%.0f", q)).font(.caption2.monospacedDigit()).foregroundStyle(.teal)
                    }
                    Text(rev.trackBAuditScore.map { String(format: "A:%.0f", $0) } ?? "A:N/M")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(rev.trackBAuditScore != nil ? .green : .secondary)
                    Text("✓\(rev.verifiedIssuesResolved) ✕\(rev.verifiedIssuesIntroduced)")
                        .font(.caption2.monospacedDigit())
                }
            }
        }
        .padding(8)
        .frame(width: isCompact ? 210 : 275, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(red: 0.08, green: 0.09, blue: 0.13)))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isInspected ? Color.accentColor : color.opacity(0.45), lineWidth: isInspected ? 2 : 1)
        )
    }

    private func stateColor(_ state: PromptRevisionVisualState) -> Color {
        switch state {
        case .draft, .queued: return .gray
        case .awaitingApproval: return .orange
        case .approved, .completed: return .green
        case .executing: return .blue
        case .failed, .rejected, .regressed: return .red
        case .duplicate, .stagnated: return .yellow
        case .superseded, .cancelled: return .secondary
        }
    }
}

// MARK: - 3. Visual Prompt Comparison View (Section 7)

struct PromptRevisionComparisonView: View {
    let session: PromptEvolutionSessionState
    @Binding var target: PromptComparisonTarget
    @State private var diffMode: DiffMode = .textInline
    @State private var isExpanded = false

    enum DiffMode: String, CaseIterable {
        case textInline = "Text (Inline)"
        case textSideBySide = "Text (Side-by-Side)"
        case structural = "Structural (10)"
        case semantic = "Semantic"
    }

    private var inspected: ImmutablePromptRevision? { session.inspectedRevision }

    private var baseRevision: ImmutablePromptRevision? {
        guard let inspected else { return nil }
        switch target {
        case .previousRevision:
            return session.revisions.first { $0.revisionID == inspected.parentRevisionID } ?? session.revisions.first
        case .originalPrompt:
            return session.revisions.first
        case .mostRecentApproved:
            return session.revisions.last { $0.approvedByActor != nil && $0.revisionID != inspected.revisionID } ?? session.revisions.first
        case .mostRecentSuccessful:
            return session.revisions.last { $0.visualState == .completed && $0.revisionID != inspected.revisionID } ?? session.revisions.first
        case .manualRevision(let id):
            return session.revisions.first { $0.revisionID == id } ?? session.revisions.first
        }
    }

    var body: some View {
        if let inspected {
            if session.revisions.count <= 1 || baseRevision?.revisionID == inspected.revisionID {
                HStack(spacing: 8) {
                    Text("Revision R\(inspected.revisionNumber) (Initial prompt — no prior revision to compare)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(Color(red: 0.042, green: 0.048, blue: 0.068))
            } else if let base = baseRevision {
            let bundle = PromptComparisonEngine.compare(base: base, target: inspected)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Button(isExpanded ? "▾ Revision Inspector: R\(inspected.revisionNumber) vs R\(base.revisionNumber)" : "▸ Inspecting R\(inspected.revisionNumber) vs R\(base.revisionNumber) (\(bundle.semanticDiff.classification.rawValue))") {
                        withAnimation(.snappy) { isExpanded.toggle() }
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))

                    Chip(text: bundle.semanticDiff.classification.rawValue, color: .purple)
                    Text("+\(bundle.textDiff.addedCount) -\(bundle.textDiff.deletedCount) ~\(bundle.textDiff.modifiedCount)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()

                    if isExpanded {
                        Picker("Compare", selection: $target) {
                            Text("Previous").tag(PromptComparisonTarget.previousRevision)
                            Text("Original (R0)").tag(PromptComparisonTarget.originalPrompt)
                            Text("Last Approved").tag(PromptComparisonTarget.mostRecentApproved)
                            Text("Last Succeeded").tag(PromptComparisonTarget.mostRecentSuccessful)
                        }
                        .frame(width: 145)

                        Picker("Mode", selection: $diffMode) {
                            ForEach(DiffMode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
                        }
                        .frame(width: 160)
                    }
                }

                if isExpanded {
                    Group {
                        switch diffMode {
                        case .textInline:
                            ScrollView {
                                VStack(alignment: .leading, spacing: 2) {
                                    ForEach(bundle.textDiff.lines.prefix(60)) { line in
                                        Text(linePrefix(line) + (line.kind == .deleted ? line.leftText : line.rightText))
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(lineColor(line.kind))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                            .frame(maxHeight: 130)
                        case .textSideBySide:
                            ScrollView {
                                VStack(alignment: .leading, spacing: 2) {
                                    ForEach(bundle.textDiff.lines.prefix(60)) { line in
                                        HStack(spacing: 8) {
                                            Text(line.leftText)
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(line.kind == .deleted || line.kind == .modified ? .red : .secondary)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                            Text(line.rightText)
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(line.kind == .added || line.kind == .modified ? .green : .primary)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                    }
                                }
                            }
                            .frame(maxHeight: 130)
                        case .structural:
                            ScrollView {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(bundle.structuralDiff.sectionDeltas.filter(\.hasChanges)) { delta in
                                        Text("\(delta.section.rawValue): +\(delta.addedItems.count) -\(delta.removedItems.count) ~\(delta.modifiedItems.count)")
                                            .font(.caption2.weight(.semibold))
                                    }
                                }
                            }
                            .frame(maxHeight: 130)
                        case .semantic:
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(bundle.semanticDiff.classification.rawValue) — \(bundle.semanticDiff.summary)")
                                    .font(.caption)
                                Text("Method: \(bundle.semanticDiff.evaluationMethod) · Evaluator: \(bundle.semanticDiff.evaluatorModel) · Confidence: \(Int(bundle.semanticDiff.confidence * 100))% · Length Δ: \(bundle.semanticDiff.lengthDeltaCharacters) chars")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.03)))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color(red: 0.042, green: 0.048, blue: 0.068))
            }
        }
    }

    private func linePrefix(_ line: PromptTextDiffLine) -> String {
        switch line.kind {
        case .added: return "+ "
        case .deleted: return "- "
        case .modified: return "~ "
        case .unchanged: return "  "
        }
    }

    private func lineColor(_ kind: PromptDiffLineKind) -> Color {
        switch kind {
        case .added: return .green
        case .deleted: return .red
        case .modified: return .orange
        case .unchanged: return .secondary
        }
    }
}

// MARK: - 4. Synchronized Execution & Approval Controls Bar (Sections 10 & 11)

struct SynchronizedExecutionControlsBar: View {
    @Environment(FleetStore.self) private var store
    let onApproveAndExecute: () -> Void
    let onContinueLoop: () -> Void

    var body: some View {
        let coord = store.promptEvolution
        if let session = coord.activeSession {
            HStack(spacing: 8) {
                Chip(text: "Phase: \(session.executionPhase.rawValue)", color: .blue)
                Chip(text: "State v\(session.stateVersion)", color: .secondary)

                Button("Approve Prompt") {
                    Task {
                        let ok = await coord.approveActiveRevision()
                        if ok { store.isPromptAccepted = true }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(coord.isTransitionPending || coord.isCurrentRevisionApproved)

                Button("Approve & Execute") {
                    onApproveAndExecute()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .disabled(coord.isTransitionPending)

                Button("Continue Loop") {
                    onContinueLoop()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(coord.isTransitionPending)

                if session.executionPhase == .paused {
                    Button("Resume") {
                        Task { await coord.resume(overrideReason: "Operator resumed") }
                    }
                    .buttonStyle(.bordered)
                    .tint(.green)
                    .controlSize(.mini)
                } else {
                    Button("Pause") {
                        Task { await coord.pause() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Button("Reject") {
                    Task { await coord.rejectInspected() }
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .controlSize(.mini)

                Button("Restore Inspected") {
                    Task {
                        await coord.restoreInspected()
                        if let text = coord.activeSession?.activeRevision?.promptContent {
                            store.activePromptText = text
                            store.flowDemo.prompt = text
                            store.isPromptAccepted = false
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Spacer()
                if let notice = coord.lastActionNotice {
                    Text(notice).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .background(Color(red: 0.05, green: 0.056, blue: 0.08))
        }
    }
}
