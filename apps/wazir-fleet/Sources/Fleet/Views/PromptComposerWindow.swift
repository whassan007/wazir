import AppKit
import FleetCore
import SwiftUI

struct PromptComposerView: View {
    @Environment(FleetStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    enum SourceTab: String, CaseIterable {
        case cloud = "Frontier Cloud"
        case local = "Local Fleet ($0)"
        case instant = "Instant (<0.1s)"
    }

    @State private var sourceTab: SourceTab = .cloud
    @State private var selectedSourceID: String = ""
    @State private var style: PromptTemplateStyle = .engineeringGoal
    @State private var includeRepoContext = true
    @State private var roughIdea = ""
    @State private var generatedPrompt = ""
    @State private var isGenerating = false
    @State private var generationPhase: PromptGenerationPhase = .idle
    @State private var elapsedSeconds: Double = 0
    @State private var lastCraftDuration: Double?
    @State private var acceptanceGates: [PromptAcceptanceGate] = []
    @State private var reconciliationResult: AcceptanceGateReconciliationResult?
    @State private var diagnosticBanners: [String] = []
    @State private var isPromptAccepted = false
    @State private var copiedFeedback = false
    @State private var activeGenerationID: UUID?
    @State private var generationProjectPath: String = ""
    @State private var generationTask: Task<Void, Never>?
    @State private var timerTask: Task<Void, Never>?
    @State private var coordinator = PromptGenerationCoordinator()
    private let recoveryStore = PromptSessionRecoveryStore(storage: (try? FleetStorage()) ?? FleetStorage.inMemoryOrFallback())

    private let cardBG = Color(red: 0.065, green: 0.075, blue: 0.105)
    private let elevatedBG = Color(red: 0.09, green: 0.105, blue: 0.145)

    private var localSources: [PromptGeneratorSource] {
        var out: [PromptGeneratorSource] = []
        for (cfg, hs) in store.orderedHosts where hs.reachability.isOnline {
            for (kind, m) in hs.allModels {
                guard let rt = cfg.enabledRuntimes.first(where: { $0.kind == kind }),
                      let base = Endpoint.baseURL(host: cfg, runtime: rt, state: hs) else { continue }
                out.append(.localModel(hostID: cfg.id, hostName: cfg.name, model: m.name,
                                       runtime: kind, baseURL: base, isLoaded: m.isLoaded))
            }
        }
        return out.sorted { a, b in
            let l0: Bool = { if case .localModel(_, _, _, _, _, let l) = a { return l }; return false }()
            let l1: Bool = { if case .localModel(_, _, _, _, _, let l) = b { return l }; return false }()
            return l0 && !l1
        }
    }

    private var cloudSources: [PromptGeneratorSource] {
        var out: [PromptGeneratorSource] = []
        let snaps = store.state.cloudSnapshots.isEmpty
            ? Dictionary(
                CloudServiceBudgetEngine().discoverAll(configs: store.config.cloudServices).map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            : store.state.cloudSnapshots
        for cfg in store.config.cloudServices {
            let models = snaps[cfg.id]?.discoveredModels ?? []
            for m in models {
                out.append(.cloudModel(providerID: cfg.id, providerName: cfg.displayName,
                                       modelID: m.id, executablePath: cfg.executablePath))
            }
        }
        return PromptArchitectEngine().rankSources(out)
    }

    private var currentSources: [PromptGeneratorSource] {
        switch sourceTab {
        case .cloud: cloudSources
        case .local: localSources
        case .instant: []
        }
    }

    private var activeSource: PromptGeneratorSource? {
        guard sourceTab != .instant else { return nil }
        return currentSources.first { $0.id == selectedSourceID } ?? currentSources.first
    }

    private var executionEstimate: PromptExecutionEstimate {
        let activeProgress: Double? = isGenerating ? min(0.92, max(0.08, elapsedSeconds / style.expectedCraftSeconds)) : nil
        return PromptArchitectEngine().estimateExecution(
            for: generatedPrompt.isEmpty ? roughIdea : generatedPrompt,
            style: style,
            activeProgress: activeProgress ?? 0,
            elapsedSeconds: elapsedSeconds,
            isCompleted: !isGenerating && !generatedPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }

    private var acceptedGatesCount: Int {
        acceptanceGates.filter(\.isAccepted).count
    }

    private var canAcceptPrompt: Bool {
        let hasText = !generatedPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasBlockers = (reconciliationResult?.hasUnresolvedConflicts ?? false)
            || acceptanceGates.contains { $0.status == .failed || $0.status == .quarantined || ($0.isMandatory && $0.status == .unknown) }
        return hasText && !isGenerating && !hasBlockers
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            studioHeader
            controlsAndStylesBar
            telemetryAndPhaseBar
            diagnosticBannerBar
            workbenchSplit
            acceptanceFooter
        }
        .padding(18)
        .background(FlowTheme.background)
        .environment(\.colorScheme, .dark)
        .onAppear {
            generationProjectPath = store.projectFolderPath
            if selectedSourceID.isEmpty {
                selectedSourceID = PromptArchitectEngine().selectPrimarySource(
                    cloudSources: cloudSources,
                    localSources: localSources
                )?.id ?? currentSources.first?.id ?? ""
            }
            let recovered = recoveryStore.load(projectPath: store.projectFolderPath)
            if let snap = recovered.snapshot {
                if !snap.roughIdea.isEmpty { roughIdea = snap.roughIdea }
                if !snap.generatedPrompt.isEmpty { generatedPrompt = snap.generatedPrompt }
                if !snap.acceptanceGates.isEmpty { acceptanceGates = snap.acceptanceGates }
                if let diag = recovered.diagnostic, !diag.userFacingMessage.isEmpty {
                    diagnosticBanners = [diag.userFacingMessage]
                }
            }
            if roughIdea.isEmpty && !store.activePromptText.isEmpty {
                roughIdea = store.activePromptText
            }
            if generatedPrompt.isEmpty {
                generatedPrompt = store.activePromptText
            }
            refreshAcceptanceGates()
        }
        .onDisappear {
            if let gid = activeGenerationID {
                Task { await coordinator.cancelGeneration(gid) }
            }
            activeGenerationID = nil
            timerTask?.cancel()
            generationTask?.cancel()
            persistSessionSnapshot(interrupted: isGenerating)
            isGenerating = false
        }
        .onChange(of: store.projectFolderPath) { _, newPath in
            if let gid = activeGenerationID {
                Task { await coordinator.cancelGeneration(gid) }
            }
            activeGenerationID = nil
            timerTask?.cancel()
            generationTask?.cancel()
            isGenerating = false
            generationProjectPath = newPath
            Task { await coordinator.switchProject(to: newPath) }
            let recovered = recoveryStore.load(projectPath: newPath)
            if let snap = recovered.snapshot {
                roughIdea = snap.roughIdea
                generatedPrompt = snap.generatedPrompt
                acceptanceGates = snap.acceptanceGates
                if let diag = recovered.diagnostic, !diag.userFacingMessage.isEmpty {
                    diagnosticBanners = [diag.userFacingMessage]
                }
            } else {
                diagnosticBanners = []
            }
            refreshAcceptanceGates()
        }
        .onChange(of: sourceTab) { _, _ in
            selectedSourceID = currentSources.first?.id ?? ""
        }
        .onChange(of: generatedPrompt) { _, _ in
            if !isGenerating {
                refreshAcceptanceGates()
                persistSessionSnapshot(interrupted: false)
            }
        }
    }

    @ViewBuilder
    private var diagnosticBannerBar: some View {
        if !diagnosticBanners.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(diagnosticBanners, id: \.self) { msg in
                    let isWarning = msg.lowercased().contains("conflict") || msg.lowercased().contains("invalid")
                    HStack(spacing: 8) {
                        Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "info.circle.fill")
                            .foregroundStyle(isWarning ? Color.orange : FlowStatus.running.color)
                        Text(msg)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Button {
                            diagnosticBanners.removeAll { $0 == msg }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill((isWarning ? Color.orange : FlowStatus.running.color).opacity(0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke((isWarning ? Color.orange : FlowStatus.running.color).opacity(0.35))
                    )
                }
            }
        }
    }

    // MARK: - Header

    private var studioHeader: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [FlowStatus.running.color.opacity(0.35), Color.purple.opacity(0.3)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 40, height: 40)
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(FlowStatus.running.color)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("AI Prompt Architect Studio")
                        .font(.title3.weight(.semibold))
                    if sourceTab == .instant {
                        Chip(text: "Instant Architect (<0.1s)", color: .teal, systemImage: "bolt.fill")
                    } else if activeSource?.isCodex == true {
                        Chip(text: "Codex Primary Architect", color: .green, systemImage: "checkmark.seal.fill")
                    } else if sourceTab == .local {
                        Chip(text: "Local Fleet · $0", color: .cyan, systemImage: "desktopcomputer")
                    }
                }
                Text("Craft structured, acceptance-gated prompts with live duration & progress telemetry.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            statusDurationPill

            let repoName = URL(fileURLWithPath: store.projectFolderPath).lastPathComponent
            Chip(text: "\(repoName) · \(store.projectContext?.gitBranch ?? store.selectedTargetBranch)",
                 color: .blue, systemImage: "folder.fill")
            Button("Folder…") { store.promptForProjectFolder() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    private var statusDurationPill: some View {
        let (label, color, icon): (String, Color, String) = {
            if isGenerating {
                return (
                    String(format: "Crafting · %@ · %.1fs", executionEstimate.quantification.detailedFormatted, elapsedSeconds),
                    FlowStatus.running.color,
                    "waveform"
                )
            } else if isPromptAccepted {
                let dur = lastCraftDuration.map { String(format: " · %.1fs", $0) } ?? ""
                return ("Accepted\(dur)", FlowStatus.done.color, "checkmark.seal.fill")
            } else if let dur = lastCraftDuration {
                return (String(format: "Crafted in %.1fs", dur), FlowStatus.done.color, "clock.badge.checkmark")
            } else {
                return ("Ready", .secondary, "circle.dashed")
            }
        }()
        return Chip(text: label, color: color, systemImage: icon)
    }

    // MARK: - Controls & Style Cards

    private var controlsAndStylesBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Picker("Source", selection: $sourceTab) {
                    ForEach(SourceTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 340)

                if sourceTab != .instant {
                    Picker("Model", selection: $selectedSourceID) {
                        if currentSources.isEmpty {
                            Text("No models online (using Instant fallback)").tag("")
                        } else {
                            ForEach(currentSources) { src in
                                Text(src.displayName).tag(src.id)
                            }
                        }
                    }
                    .frame(minWidth: 240, maxWidth: 340)
                }

                Spacer()

                Toggle(isOn: $includeRepoContext) {
                    HStack(spacing: 4) {
                        Text("Repo Context")
                        if let ctx = store.projectContext {
                            Text("(\(ctx.trackedFiles.count) files · \(ctx.detectedBuildSystem.rawValue))")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption)
                }
                .toggleStyle(.checkbox)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(PromptTemplateStyle.allCases) { s in
                        let selected = style == s
                        Button {
                            style = s
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 5) {
                                    Image(systemName: s.symbol)
                                        .font(.caption)
                                        .foregroundStyle(selected ? FlowStatus.running.color : .secondary)
                                    Text(s.shortTitle)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                }
                                Text(s.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(width: 196, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(selected ? FlowStatus.running.color.opacity(0.16) : cardBG)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(selected ? FlowStatus.running.color.opacity(0.75) : .white.opacity(0.08), lineWidth: selected ? 1.5 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Live Telemetry & Phase Stepper

    private var telemetryAndPhaseBar: some View {
        let est = executionEstimate
        let phaseSteps: [(Int, String)] = [
            (1, "Context & Model"),
            (2, "Synthesize Prompt"),
            (3, "Acceptance Gates"),
            (4, isPromptAccepted ? "Accepted" : "Ready"),
        ]
        return VStack(spacing: 8) {
            HStack(spacing: 10) {
                ForEach(phaseSteps, id: \.0) { idx, title in
                    let done = generationPhase.stepIndex > idx || (idx == 4 && (generationPhase == .completed || generationPhase == .accepted))
                    let active = isGenerating && generationPhase.stepIndex == idx
                    HStack(spacing: 5) {
                        if done {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(FlowStatus.done.color)
                        } else if active {
                            ProgressView().controlSize(.mini)
                        } else {
                            Circle()
                                .fill(Color.white.opacity(0.2))
                                .frame(width: 7, height: 7)
                        }
                        Text(title)
                            .font(.caption.weight(active || done ? .semibold : .regular))
                            .foregroundStyle(done ? FlowStatus.done.color : (active ? .white : .secondary))
                    }
                    if idx < 4 {
                        Rectangle()
                            .fill(done ? FlowStatus.done.color.opacity(0.5) : .white.opacity(0.1))
                            .frame(height: 1.5)
                            .frame(maxWidth: 36)
                    }
                }

                Spacer()

                HStack(spacing: 12) {
                    Label(String(format: "%.1fs", elapsedSeconds), systemImage: "timer")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(isGenerating ? FlowStatus.running.color : .secondary)

                    Text("Est. Flow: ~\(max(1, Int((est.estimatedDurationSeconds / 60.0).rounded())))m · \(est.estimatedSubtasks) subtasks")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if isGenerating || !generatedPrompt.isEmpty {
                HStack(spacing: 10) {
                    ProgressView(value: isGenerating ? est.quantification.fractionComplete : 1.0)
                        .tint(isGenerating ? FlowStatus.running.color : FlowStatus.done.color)
                    Text(isGenerating ? "\(generationPhase.rawValue) · \(est.quantification.detailedFormatted)" : "100%- 0Min · \(acceptedGatesCount)/\(acceptanceGates.count) gates accepted")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(isGenerating ? FlowStatus.running.color : FlowStatus.done.color)
                        .fixedSize()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(cardBG))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.09)))
    }

    // MARK: - Split Workbench

    private var workbenchSplit: some View {
        HStack(alignment: .top, spacing: 12) {
            // Left: Input + Acceptance Gates
            VStack(alignment: .leading, spacing: 12) {
                roughIdeaCard
                acceptanceGatesCard
            }
            .frame(minWidth: 360, maxWidth: .infinity)

            // Right: Crafted Output
            craftedOutputCard
                .frame(minWidth: 420, maxWidth: .infinity)
        }
        .frame(maxHeight: .infinity)
    }

    private var roughIdeaCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Rough Idea or Goal", systemImage: "text.bubble")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                let words = roughIdea.split(whereSeparator: \.isWhitespace).count
                Text("\(words) words")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ZStack(alignment: .topLeading) {
                if roughIdea.isEmpty {
                    Text("Describe the feature, bug fix, or UX/UI improvement you want Fleet to orchestrate…")
                        .font(.callout)
                        .foregroundStyle(.secondary.opacity(0.6))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $roughIdea)
                    .font(.callout)
                    .scrollContentBackground(.hidden)
                    .padding(6)
            }
            .frame(minHeight: 108, maxHeight: 130)
            .background(elevatedBG, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(.white.opacity(0.1)))

            // Scope enhancers
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    enhancerChip("+ Acceptance Gates", addition: "Include strict, testable acceptance criteria.")
                    enhancerChip("+ Duration & Progress", addition: "Show live execution progress, elapsed duration, and completion state.")
                    enhancerChip("+ Automated Tests", addition: "Add unit tests and verify full test suite passes.")
                    enhancerChip("+ Parallel Waves", addition: "Decompose into independent parallel work waves.")
                }
            }

            HStack(spacing: 8) {
                Button {
                    generate(instantOnly: sourceTab == .instant)
                } label: {
                    HStack(spacing: 6) {
                        if isGenerating {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "wand.and.stars")
                        }
                        Text(isGenerating ? "Crafting…" : (sourceTab == .instant ? "Synthesize Prompt" : "Craft with AI"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(roughIdea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isGenerating)

                if sourceTab != .instant {
                    Button {
                        generate(instantOnly: true)
                    } label: {
                        Label("Instant Draft", systemImage: "bolt.fill")
                    }
                    .buttonStyle(.bordered)
                    .disabled(roughIdea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isGenerating)
                }

                if isGenerating {
                    Button("Stop", role: .destructive) {
                        stopGeneration()
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardBG))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.white.opacity(0.09)))
    }

    private func enhancerChip(_ label: String, addition: String) -> some View {
        Button {
            let trimmed = roughIdea.trimmingCharacters(in: .whitespacesAndNewlines)
            roughIdea = trimmed.isEmpty ? addition : "\(trimmed)\n- \(addition)"
        } label: {
            Text(label)
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(.white.opacity(0.07)))
                .overlay(Capsule().stroke(.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }

    private var acceptanceGatesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Acceptance Criteria (\(acceptedGatesCount)/\(acceptanceGates.count))", systemImage: "checklist")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(acceptedGatesCount == acceptanceGates.count && !acceptanceGates.isEmpty ? "All Accepted" : "Accept All") {
                    for i in acceptanceGates.indices {
                        acceptanceGates[i].isAccepted = true
                    }
                }
                .buttonStyle(.borderless)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(FlowStatus.done.color)
                .disabled(acceptanceGates.isEmpty)
            }

            if acceptanceGates.isEmpty {
                Text("Craft or paste a prompt to extract verifiable acceptance gates.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach($acceptanceGates) { $gate in
                            Button {
                                gate.isAccepted.toggle()
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: gate.isAccepted ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(gate.isAccepted ? FlowStatus.done.color : .secondary)
                                        .font(.caption)
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(gate.title)
                                                .font(.caption)
                                                .foregroundStyle(.primary)
                                                .multilineTextAlignment(.leading)
                                            if gate.duplicateCount > 1 {
                                                Chip(text: "×\(gate.duplicateCount)", color: .blue)
                                            }
                                            if gate.status == .conflicting {
                                                Chip(text: "Conflict", color: .orange)
                                            } else if gate.status == .failed {
                                                Chip(text: "Failed", color: .red)
                                            }
                                        }
                                        if let cmd = gate.verificationCommand {
                                            Text(cmd)
                                                .font(.caption2.monospaced())
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.07)))
                                                .foregroundStyle(FlowStatus.running.color)
                                        }
                                        if !gate.conflictingDefinitions.isEmpty {
                                            ForEach(gate.conflictingDefinitions, id: \.self) { def in
                                                Text("• \(def)")
                                                    .font(.caption2)
                                                    .foregroundStyle(.orange)
                                            }
                                            Button("Resolve Conflict") {
                                                resolveConflict(for: gate.canonicalID)
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.mini)
                                            .tint(.orange)
                                        }
                                    }
                                    Spacer()
                                }
                                .padding(7)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(gate.isAccepted ? FlowStatus.done.color.opacity(0.08) : elevatedBG)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardBG))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.white.opacity(0.09)))
    }

    private var craftedOutputCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Generated Prompt Specification (Editable)", systemImage: "doc.text.magnifyingglass")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                let words = generatedPrompt.split(whereSeparator: \.isWhitespace).count
                let estTokens = Int(Double(words) * 1.35)
                Text("\(words) words · ~\(estTokens) tok")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(generatedPrompt, forType: .string)
                    copiedFeedback = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copiedFeedback = false
                    }
                } label: {
                    Label(copiedFeedback ? "Copied!" : "Copy", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(generatedPrompt.isEmpty)
            }

            ZStack(alignment: .topLeading) {
                if generatedPrompt.isEmpty && !isGenerating {
                    Text("Your structured prompt will stream here with Objective, Implementation Waves, Acceptance Criteria, and Verification targets.")
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary.opacity(0.55))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $generatedPrompt)
                    .font(.system(size: 12.5, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(elevatedBG, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(isGenerating ? FlowStatus.running.color.opacity(0.5) : .white.opacity(0.1)))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardBG))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.white.opacity(0.09)))
    }

    // MARK: - Footer

    private var acceptanceFooter: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: isPromptAccepted ? "checkmark.seal.fill" : "shield.checkered")
                    .foregroundStyle(isPromptAccepted ? FlowStatus.done.color : .secondary)
                Text(isPromptAccepted
                     ? "Prompt accepted for branch `\(store.selectedTargetBranch)`"
                     : "Review & accept prompt to apply to `\(store.selectedTargetBranch)`")
                    .font(.caption)
                    .foregroundStyle(isPromptAccepted ? FlowStatus.done.color : .secondary)
            }

            Spacer()

            Button("Cancel") {
                stopGeneration()
                let rejectedProj = store.projectFolderPath
                let hadPrompt = !generatedPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if hadPrompt {
                    Task {
                        _ = await store.controlPlane.persistentLearningEngine.recordEvent(
                            type: .promptRejected,
                            projectPathOrID: rejectedProj,
                            scope: .project,
                            outcome: "rejected",
                            metadata: ["workflow": "prompt"]
                        )
                    }
                }
                dismiss()
            }

            Button("Accept Prompt") {
                acceptPrompt(openFlow: false, executeNow: false)
            }
            .buttonStyle(.bordered)
            .disabled(!canAcceptPrompt)

            Button("Accept & Open in Flow") {
                acceptPrompt(openFlow: true, executeNow: false)
            }
            .buttonStyle(.bordered)
            .disabled(!canAcceptPrompt)

            Button {
                acceptPrompt(openFlow: true, executeNow: true)
            } label: {
                Label("Accept & Run in Flow Now", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(FlowStatus.done.color)
            .disabled(!canAcceptPrompt)
        }
    }

    // MARK: - Actions

    private func generate(instantOnly: Bool) {
        if let prevID = activeGenerationID {
            Task { await coordinator.cancelGeneration(prevID) }
        }
        generationTask?.cancel()
        timerTask?.cancel()

        let engine = PromptArchitectEngine()
        let ctx = includeRepoContext ? store.projectContext : nil
        let reqProject = store.projectFolderPath
        let began = Date()

        isPromptAccepted = false
        elapsedSeconds = 0
        lastCraftDuration = nil

        if instantOnly || activeSource == nil {
            generationPhase = .preparingContext
            let fallback = engine.synthesizeStructuredFallbackPrompt(roughIdea: roughIdea, style: style, repoContext: ctx)
            generatedPrompt = fallback
            let dur = max(0.05, Date().timeIntervalSince(began))
            elapsedSeconds = dur
            lastCraftDuration = dur
            generationPhase = .completed
            refreshAcceptanceGates(providerProvenance: "instant")
            persistSessionSnapshot(interrupted: false)
            return
        }

        guard let src = activeSource else { return }
        let genID = UUID()
        activeGenerationID = genID
        generationProjectPath = reqProject
        isGenerating = true
        generationPhase = .connectingModel
        generatedPrompt = ""
        persistSessionSnapshot(interrupted: true)

        timerTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                await MainActor.run {
                    guard activeGenerationID == genID, store.projectFolderPath == reqProject, isGenerating else { return }
                    elapsedSeconds = Date().timeIntervalSince(began)
                }
            }
        }

        generationTask = Task {
            _ = await coordinator.beginGeneration(projectPath: reqProject)
            do {
                for try await text in engine.generatePrompt(roughIdea: roughIdea, style: style, source: src, repoContext: ctx) {
                    if Task.isCancelled { break }
                    await MainActor.run {
                        guard activeGenerationID == genID, store.projectFolderPath == reqProject, !Task.isCancelled else { return }
                        generationPhase = .streamingDraft
                        generatedPrompt = text
                    }
                }
            } catch {
                await MainActor.run {
                    guard activeGenerationID == genID, store.projectFolderPath == reqProject, !Task.isCancelled else { return }
                    generatedPrompt = engine.synthesizeStructuredFallbackPrompt(roughIdea: roughIdea, style: style, repoContext: ctx)
                }
            }

            await MainActor.run {
                guard activeGenerationID == genID, store.projectFolderPath == reqProject, !Task.isCancelled else { return }
                timerTask?.cancel()
                let total = Date().timeIntervalSince(began)
                elapsedSeconds = total
                lastCraftDuration = total
                isGenerating = false
                generationPhase = .verifyingGates
                refreshAcceptanceGates(providerProvenance: src.displayName)
                generationPhase = .completed
                persistSessionSnapshot(interrupted: false)
            }
        }
    }

    private func stopGeneration() {
        if let gid = activeGenerationID {
            Task { await coordinator.cancelGeneration(gid) }
        }
        activeGenerationID = nil
        generationTask?.cancel()
        timerTask?.cancel()
        isGenerating = false
        if generatedPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            generationPhase = .idle
        } else {
            generationPhase = .completed
            refreshAcceptanceGates()
        }
        persistSessionSnapshot(interrupted: false)
    }

    private func refreshAcceptanceGates(providerProvenance: String? = nil) {
        let engine = PromptArchitectEngine()
        let trimmed = generatedPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            acceptanceGates = []
            reconciliationResult = nil
            return
        }
        let extracted = engine.extractAcceptanceGates(from: trimmed, repoContext: includeRepoContext ? store.projectContext : nil)
        let result = engine.reconcileAcceptanceGates(
            incoming: extracted,
            existing: acceptanceGates,
            projectID: store.projectFolderPath,
            generationID: activeGenerationID,
            providerProvenance: providerProvenance
        )
        reconciliationResult = result
        acceptanceGates = result.gates
        for msg in result.bannerMessages where !diagnosticBanners.contains(msg) {
            diagnosticBanners.append(msg)
        }
    }

    private func resolveConflict(for canonicalID: String) {
        guard let idx = acceptanceGates.firstIndex(where: { $0.canonicalID == canonicalID }) else { return }
        acceptanceGates[idx].conflictingDefinitions = []
        acceptanceGates[idx].status = .pending
        acceptanceGates[idx].isAccepted = false
        reconciliationResult = PromptArchitectEngine().reconcileAcceptanceGates(
            incoming: acceptanceGates,
            existing: acceptanceGates,
            projectID: store.projectFolderPath,
            generationID: activeGenerationID
        )
        diagnosticBanners.removeAll { $0.lowercased().contains("conflict") }
        persistSessionSnapshot(interrupted: false)
    }

    private func persistSessionSnapshot(interrupted: Bool) {
        let snap = PromptComposerSessionSnapshot(
            projectPath: store.projectFolderPath,
            generationID: activeGenerationID,
            roughIdea: roughIdea,
            generatedPrompt: generatedPrompt,
            acceptanceGates: acceptanceGates,
            wasInterruptedDuringGeneration: interrupted,
            isAccepted: isPromptAccepted
        )
        recoveryStore.save(snap)
    }

    private func acceptPrompt(openFlow: Bool, executeNow: Bool) {
        guard canAcceptPrompt else { return }
        for i in acceptanceGates.indices {
            acceptanceGates[i].isAccepted = true
            if acceptanceGates[i].status == .pending {
                acceptanceGates[i].status = .passed
            }
        }
        isPromptAccepted = true
        generationPhase = .accepted
        store.activePromptText = generatedPrompt
        store.isPromptAccepted = true
        store.lastAcceptedPromptDuration = lastCraftDuration ?? elapsedSeconds
        let branch = store.selectedTargetBranch
        let proj = store.projectFolderPath
        let acceptedText = generatedPrompt
        Task {
            _ = await store.controlPlane.persistentLearningEngine.recordEvent(
                type: .promptAccepted,
                projectPathOrID: proj,
                scope: .project,
                durationMS: Int((lastCraftDuration ?? elapsedSeconds) * 1000),
                outcome: "accepted",
                metadata: ["workflow": "prompt", "branch": branch]
            )
            _ = await store.promptEvolution.ensureSession(
                projectID: proj,
                branchName: branch,
                initialPrompt: acceptedText
            )
            await store.promptEvolution.editDraftPrompt(newContent: acceptedText)
            _ = await store.promptEvolution.approveActiveRevision(actor: "prompt_composer")
        }
        persistSessionSnapshot(interrupted: false)
        store.recordPromptOnBranch(
            prompt: generatedPrompt,
            branch: store.selectedTargetBranch,
            status: executeNow ? "Running" : "Accepted"
        )
        if executeNow {
            store.triggerFlowRunOnAppear = true
        }
        if openFlow {
            store.selection = .flow
        }
        dismiss()
    }
}
