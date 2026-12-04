import AppKit
import SwiftUI
import WazirControlCenterCore

struct WorkflowStudioView: View {
    @Bindable var store: ControlCenterStore

    var body: some View {
        WorkflowPipelineView(store: store)
    }
}

struct InspectorDrawerView: View {
    @Bindable var store: ControlCenterStore
    @State private var copied = false

    private var highlights: [(String, String)] {
        guard let data = store.inspectorJSON.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        let orderedKeys: [(String, String)] = [
            ("status", "Status"),
            ("attempts", "Attempts"),
            ("succeeded", "Succeeded"),
            ("failed", "Failed"),
            ("successRate", "Pass Rate"),
            ("inputTokens", "Input Tok"),
            ("outputTokens", "Output Tok"),
            ("totalTokens", "Total Tok"),
            ("wastedTokens", "Wasted Tok"),
            ("avgOutputTps", "Avg tok/s"),
            ("peakOutputTps", "Peak tok/s"),
            ("avgTps", "Avg tok/s"),
            ("avgTtftMs", "Avg TTFT"),
            ("durationMs", "Duration"),
            ("latencyMs", "Latency"),
            ("sampleSize", "Samples"),
            ("evidenceStatus", "Evidence"),
            ("lifecycleState", "State")
        ]
        var result: [(String, String)] = []
        var seen = Set<String>()
        for (key, label) in orderedKeys {
            guard !seen.contains(label), let raw = dict[key], !(raw is NSNull) else { continue }
            seen.insert(label)
            if key == "successRate", let num = raw as? Double {
                result.append((label, "\(Int((num * 100).rounded()))%"))
            } else if key.contains("Tps"), let num = raw as? Double {
                result.append((label, String(format: "%.1f tok/s", num)))
            } else if key.hasSuffix("Ms"), let num = raw as? Double {
                result.append((label, "\(Int(num.rounded())) ms"))
            } else if key.contains("Tokens"), let num = raw as? Int {
                result.append((label, formatTokens(num)))
            } else {
                result.append((label, "\(raw)"))
            }
            if result.count >= 8 { break }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("EVIDENCE INSPECTOR")
                        .font(.caption2.bold())
                        .foregroundStyle(StudioTheme.accentCyan)
                    Text(store.inspectorTitle)
                        .font(.subheadline.bold())
                        .foregroundStyle(StudioTheme.textPrimary)
                        .lineLimit(2)
                }
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(store.inspectorJSON, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Copy JSON")

                Button("Ask AI") {
                    store.openAnalystWithContext(
                        store.inspectorTitle,
                        prompt: "Analyze \(store.inspectorTitle) based on current fleet telemetry"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    store.isInspectorVisible = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(StudioTheme.textSecondary)
                }
                .buttonStyle(.plain)
                .help("Close Inspector")
            }
            .padding(12)
            .background(StudioTheme.elevatedBg)

            Divider()

            if !highlights.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(highlights, id: \.0) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.0)
                                .font(.caption2)
                                .foregroundStyle(StudioTheme.textSecondary)
                            Text(item.1)
                                .font(.caption.bold().monospacedDigit())
                                .foregroundStyle(StudioTheme.textPrimary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(StudioTheme.elevatedBg)
                        .cornerRadius(6)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(StudioTheme.borderSubtle, lineWidth: 1))
                    }
                }
                .padding(12)
                Divider()
            }

            if store.inspectorTitle.hasPrefix("Replay:"), let stages = store.selectedReplay?.stages, !stages.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Execution Replay Stages (\(stages.count))")
                        .font(.caption.bold())
                        .foregroundStyle(StudioTheme.accentCyan)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(stages) { st in
                                HStack {
                                    Circle()
                                        .fill(st.status == "completed" || st.status == "succeeded" ? StudioTheme.statusHealthy : StudioTheme.statusWarning)
                                        .frame(width: 7, height: 7)
                                    Text(st.label)
                                        .font(.caption2.bold())
                                        .foregroundStyle(StudioTheme.textPrimary)
                                    Spacer()
                                    Text(st.status)
                                        .font(.caption2)
                                        .foregroundStyle(StudioTheme.textSecondary)
                                }
                                .padding(6)
                                .background(StudioTheme.elevatedBg)
                                .cornerRadius(5)
                            }
                        }
                    }
                    .frame(maxHeight: 170)
                }
                .padding(12)
                Divider()
            }

            ScrollView([.vertical, .horizontal]) {
                Text(store.inspectorJSON)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(StudioTheme.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(StudioTheme.panelBg)
    }

    private func formatTokens(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.2fM", Double(n) / 1_000_000.0) }
        if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1_000.0) }
        return "\(n)"
    }
}

struct CommandPaletteSheet: View {
    @Bindable var store: ControlCenterStore
    @State private var query = ""

    var filteredItems: [ControlCenterStore.NavigationItem] {
        guard !query.isEmpty else { return ControlCenterStore.NavigationItem.allCases }
        return ControlCenterStore.NavigationItem.allCases.filter { item in
            item.title.localizedCaseInsensitiveContains(query) || item.rawValue.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                TextField("Jump to workspace...", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if let first = filteredItems.first {
                            store.selectedNavigationItem = first
                            store.isCommandPalettePresented = false
                        }
                    }
                Button("Close") {
                    store.isCommandPalettePresented = false
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)

            List(filteredItems, id: \.self) { item in
                Button {
                    store.selectedNavigationItem = item
                    store.isCommandPalettePresented = false
                } label: {
                    Label(item.title, systemImage: item.systemImage)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 500, height: 380)
        .background(StudioTheme.panelBg)
    }
}
