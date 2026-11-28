import AppKit
import FleetCore
import SwiftUI
import UniformTypeIdentifiers

/// Business destination ("What did it cost and what did it earn?").
/// Summarises mission spend, delivery outcomes, estimated hours saved, per-client and
/// per-project breakdowns, offline HTML client report export, and cloud service budgets.
@MainActor
struct BusinessView: View {
    @Environment(FleetStore.self) private var store

    enum PeriodPreset: String, CaseIterable, Identifiable {
        case thisWeek = "This week"
        case thisMonth = "This month"
        case last30Days = "Last 30 days"
        case allTime = "All time"

        var id: String { rawValue }

        func dateInterval(referenceNow: Date = Date(), missions: [Mission]) -> DateInterval {
            let calendar = Calendar.current
            let latestRecorded = Self.latestDate(in: missions, fallback: referenceNow)
            let effectiveEnd = max(referenceNow, latestRecorded).addingTimeInterval(1)

            switch self {
            case .thisWeek:
                if let interval = calendar.dateInterval(of: .weekOfYear, for: referenceNow),
                   interval.end > interval.start {
                    return interval
                }
                let start = calendar.date(byAdding: .day, value: -7, to: referenceNow)
                    ?? referenceNow.addingTimeInterval(-7 * 86_400)
                return Self.safeInterval(start: start, end: effectiveEnd)

            case .thisMonth:
                if let interval = calendar.dateInterval(of: .month, for: referenceNow),
                   interval.end > interval.start {
                    return interval
                }
                let start = calendar.date(byAdding: .day, value: -30, to: referenceNow)
                    ?? referenceNow.addingTimeInterval(-30 * 86_400)
                return Self.safeInterval(start: start, end: effectiveEnd)

            case .last30Days:
                let rawStart = calendar.date(byAdding: .day, value: -30, to: referenceNow)
                    ?? referenceNow.addingTimeInterval(-30 * 86_400)
                let start = calendar.startOfDay(for: rawStart)
                return Self.safeInterval(start: start, end: effectiveEnd)

            case .allTime:
                let earliest = Self.earliestDate(in: missions, fallback: referenceNow)
                let start = calendar.startOfDay(for: earliest)
                return Self.safeInterval(start: start, end: effectiveEnd)
            }
        }

        private static func safeInterval(start: Date, end: Date) -> DateInterval {
            let validEnd = max(start.addingTimeInterval(1), end)
            return DateInterval(start: start, end: validEnd)
        }

        private static func earliestDate(in missions: [Mission], fallback: Date) -> Date {
            var earliest: Date?
            for mission in missions {
                earliest = minDate(earliest, mission.createdAt)
                earliest = minDate(earliest, mission.updatedAt)
                for run in mission.runs {
                    earliest = minDate(earliest, run.startedAt)
                }
            }
            if let earliest {
                return min(earliest, fallback)
            }
            return Calendar.current.date(byAdding: .year, value: -1, to: fallback)
                ?? fallback.addingTimeInterval(-365 * 86_400)
        }

        private static func latestDate(in missions: [Mission], fallback: Date) -> Date {
            var latest = fallback
            for mission in missions {
                if mission.createdAt > latest { latest = mission.createdAt }
                if mission.updatedAt > latest { latest = mission.updatedAt }
                for run in mission.runs {
                    if run.startedAt > latest { latest = run.startedAt }
                    if let finishedAt = run.finishedAt, finishedAt > latest {
                        latest = finishedAt
                    }
                }
            }
            return latest
        }

        private static func minDate(_ current: Date?, _ candidate: Date) -> Date {
            guard let current else { return candidate }
            return min(current, candidate)
        }
    }

    @State private var selectedPeriod: PeriodPreset = .thisMonth
    @State private var selectedClient: String = ""
    @State private var exportErrorMessage: String?

    private var activeDateInterval: DateInterval {
        selectedPeriod.dateInterval(missions: store.missions)
    }

    private var summary: BusinessLedger.Summary {
        BusinessLedger.summarize(missions: store.missions, period: activeDateInterval)
    }

    private var availableClients: [String] {
        var names = Set<String>()
        for row in summary.perClient {
            names.insert(row.name)
        }
        for mission in store.missions {
            names.insert(BusinessLedger.clientLabel(mission.clientName))
        }
        let sorted = names.sorted()
        return sorted.isEmpty ? [BusinessLedger.clientLabel(nil)] : sorted
    }

    private var effectiveSelectedClient: String {
        let clients = availableClients
        if clients.contains(selectedClient) {
            return selectedClient
        }
        return clients.first ?? BusinessLedger.clientLabel(nil)
    }

    private var selectedClientBinding: Binding<String> {
        Binding(
            get: { effectiveSelectedClient },
            set: { selectedClient = $0 }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FleetTheme.Spacing.l) {
                SimplePageHeader(
                    title: "Business",
                    subtitle: "What your AI team cost and delivered"
                ) {
                    periodPicker
                }

                if store.missions.isEmpty {
                    emptyMissionsCard
                } else {
                    kpiGrid
                    perClientSection
                    perProjectSection
                }

                budgetsSection
            }
            .frame(maxWidth: 960, alignment: .leading)
            .padding(FleetTheme.Spacing.page)
            .frame(maxWidth: .infinity)
        }
        .onAppear {
            syncSelectedClient()
        }
        .onChange(of: store.missions) { _, _ in
            syncSelectedClient()
        }
    }

    // MARK: - Header Controls

    private var periodPicker: some View {
        Picker("Period", selection: $selectedPeriod) {
            ForEach(PeriodPreset.allCases) { preset in
                Text(preset.rawValue).tag(preset)
            }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 380)
        .accessibilityLabel("Reporting period")
    }

    // MARK: - Empty State

    private var emptyMissionsCard: some View {
        FleetCard(padding: FleetTheme.Spacing.xl) {
            ContentUnavailableView {
                Label("No missions yet", systemImage: "chart.line.uptrend.xyaxis")
            } description: {
                Text("Start a mission to track estimated spend, delivered work, hours saved, and client reports.")
            } actions: {
                Button("New Mission") {
                    store.showNewMissionSheet = true
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel("New Mission")
            }
            .frame(maxWidth: .infinity, minHeight: 220)
        }
    }

    // MARK: - KPI Row (4 FleetCards)

    private var kpiGrid: some View {
        let totals = summary.totals
        let columns = Array(
            repeating: GridItem(.flexible(minimum: 180), spacing: FleetTheme.Spacing.m),
            count: 4
        )

        return LazyVGrid(columns: columns, alignment: .leading, spacing: FleetTheme.Spacing.m) {
            kpiCard(
                title: "Spend",
                value: FleetFormat.usd(totals.spendUSD),
                detail: "\(totals.runs) \(totals.runs == 1 ? "run" : "runs") in period · estimate",
                badge: StatusBadge("Estimated", status: .neutral, systemImage: "dollarsign.circle")
            )

            kpiCard(
                title: "Missions delivered",
                value: "\(totals.accepted)",
                detail: "\(totals.missions) active in period",
                badge: StatusBadge(
                    totals.accepted > 0 ? "Accepted" : "No deliveries yet",
                    status: totals.accepted > 0 ? .ok : .neutral
                )
            )

            kpiCard(
                title: "Acceptance rate",
                value: formattedAcceptanceRate(totals.acceptanceRate),
                detail: acceptanceRateDetail(totals),
                badge: acceptanceRateBadge(totals.acceptanceRate)
            )

            kpiCard(
                title: "Hours saved (estimate)",
                value: String(format: "%.1fh", totals.estimatedHoursSaved),
                detail: String(
                    format: "Estimate · %.1fh per accepted mission",
                    summary.hoursSavedPerAcceptedMission
                ),
                badge: StatusBadge("Estimate", status: .neutral, systemImage: "clock")
            )
        }
    }

    private func kpiCard(
        title: String,
        value: String,
        detail: String,
        badge: StatusBadge
    ) -> some View {
        FleetCard {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(FleetTheme.Typography.content.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: FleetTheme.Spacing.xs)
                badge
            }

            Text(value)
                .font(.title.weight(.bold))
                .foregroundStyle(.primary)

            Text(detail)
                .font(FleetTheme.Typography.meta)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }

    private func formattedAcceptanceRate(_ rate: Double?) -> String {
        guard let rate else { return "—" }
        let percent = Int((rate * 100).rounded())
        return "\(percent)%"
    }

    private func acceptanceRateDetail(_ totals: BusinessLedger.Totals) -> String {
        let decided = totals.accepted + totals.discarded
        guard decided > 0 else { return "No decided missions in period" }
        return "\(totals.accepted) accepted · \(totals.discarded) discarded"
    }

    private func acceptanceRateBadge(_ rate: Double?) -> StatusBadge {
        guard let rate else {
            return StatusBadge("Pending verdict", status: .neutral)
        }
        if rate >= 0.75 {
            return StatusBadge("Strong", status: .ok)
        } else if rate >= 0.5 {
            return StatusBadge("Moderate", status: .warning)
        } else {
            return StatusBadge("Needs review", status: .warning)
        }
    }

    // MARK: - Per-Client Section & Export Client Report

    private var perClientSection: some View {
        FleetCard {
            VStack(alignment: .leading, spacing: FleetTheme.Spacing.m) {
                HStack(alignment: .center, spacing: FleetTheme.Spacing.m) {
                    VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                        Text("Clients")
                            .font(FleetTheme.Typography.sectionTitle)
                        Text("Spend, missions, and accepted deliveries per client in \(selectedPeriod.rawValue.lowercased()).")
                            .font(FleetTheme.Typography.meta)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Picker("Client", selection: selectedClientBinding) {
                        ForEach(availableClients, id: \.self) { clientName in
                            Text(clientName).tag(clientName)
                        }
                    }
                    .frame(minWidth: 160, maxWidth: 220)
                    .accessibilityLabel("Client for report export")

                    Button {
                        exportClientReport(for: effectiveSelectedClient)
                    } label: {
                        Label("Export Client Report…", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                    .help("Save a portable offline HTML delivery report for \(effectiveSelectedClient) and open it")
                    .accessibilityLabel("Export Client Report for \(effectiveSelectedClient)")
                }

                if let exportErrorMessage {
                    HStack(spacing: FleetTheme.Spacing.s) {
                        StatusBadge("Export failed", status: .failure)
                        Text(exportErrorMessage)
                            .font(FleetTheme.Typography.content)
                            .foregroundStyle(FleetTheme.Status.failure.color)
                        Spacer()
                        Button("Dismiss") {
                            self.exportErrorMessage = nil
                        }
                        .buttonStyle(.borderless)
                        .font(FleetTheme.Typography.meta)
                        .accessibilityLabel("Dismiss export error")
                    }
                    .padding(FleetTheme.Spacing.s)
                    .background(
                        FleetTheme.Status.failure.color.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: FleetTheme.Radius.control)
                    )
                    .accessibilityElement(children: .combine)
                }

                Divider()

                if summary.perClient.isEmpty {
                    Text("No client activity in \(selectedPeriod.rawValue.lowercased()). Switch the period to All time to see earlier work.")
                        .font(FleetTheme.Typography.content)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, FleetTheme.Spacing.xs)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: FleetTheme.Spacing.l, verticalSpacing: FleetTheme.Spacing.s) {
                        GridRow {
                            Text("Client")
                                .font(FleetTheme.Typography.meta.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text("Missions")
                                .font(FleetTheme.Typography.meta.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .gridColumnAlignment(.trailing)
                            Text("Accepted")
                                .font(FleetTheme.Typography.meta.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .gridColumnAlignment(.trailing)
                            Text("Runs")
                                .font(FleetTheme.Typography.meta.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .gridColumnAlignment(.trailing)
                            Text("Hours saved (estimate)")
                                .font(FleetTheme.Typography.meta.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .gridColumnAlignment(.trailing)
                            Text("Spend")
                                .font(FleetTheme.Typography.meta.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .gridColumnAlignment(.trailing)
                        }

                        Divider()
                            .gridCellUnsizedAxes(.horizontal)

                        ForEach(summary.perClient) { row in
                            GridRow {
                                Text(row.name)
                                    .font(FleetTheme.Typography.content.weight(.medium))
                                Text("\(row.totals.missions)")
                                    .font(FleetTheme.Typography.content)
                                Text("\(row.totals.accepted)")
                                    .font(FleetTheme.Typography.content)
                                Text("\(row.totals.runs)")
                                    .font(FleetTheme.Typography.content)
                                Text(String(format: "%.1fh", row.totals.estimatedHoursSaved))
                                    .font(FleetTheme.Typography.content)
                                    .foregroundStyle(.secondary)
                                Text(FleetFormat.usd(row.totals.spendUSD))
                                    .font(FleetTheme.Typography.content.weight(.semibold))
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel(
                                "\(row.name): \(row.totals.missions) missions, \(row.totals.accepted) accepted, \(row.totals.runs) runs, \(String(format: "%.1f", row.totals.estimatedHoursSaved)) estimated hours saved, spend \(FleetFormat.usd(row.totals.spendUSD))"
                            )
                        }
                    }
                }
            }
        }
    }

    private func exportClientReport(for clientLabel: String) {
        exportErrorMessage = nil
        let panel = NSSavePanel()
        panel.title = "Export Client Report"
        panel.prompt = "Export"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = "\(sanitizedClientFilename(clientLabel))-report.html"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let reportHTML = ClientReport.html(
            client: clientLabel,
            missions: store.missions,
            period: activeDateInterval,
            generatedAt: Date()
        )

        do {
            try reportHTML.write(to: url, atomically: true, encoding: .utf8)
            NSWorkspace.shared.open(url)
        } catch {
            exportErrorMessage = "Couldn't write report to \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    private func sanitizedClientFilename(_ clientLabel: String) -> String {
        let trimmed = clientLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidden = CharacterSet(charactersIn: "/:\\\0\n\r")
        let cleaned = trimmed
            .components(separatedBy: forbidden)
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "client" : cleaned
    }

    // MARK: - Per-Project List

    private var perProjectSection: some View {
        FleetCard {
            VStack(alignment: .leading, spacing: FleetTheme.Spacing.m) {
                VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                    Text("Projects")
                        .font(FleetTheme.Typography.sectionTitle)
                    Text("Activity and estimated spend grouped by project folder.")
                        .font(FleetTheme.Typography.meta)
                        .foregroundStyle(.secondary)
                }

                Divider()

                if summary.perProject.isEmpty {
                    Text("No project activity in \(selectedPeriod.rawValue.lowercased()).")
                        .font(FleetTheme.Typography.content)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, FleetTheme.Spacing.xs)
                } else {
                    VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
                        ForEach(summary.perProject) { project in
                            projectRow(project)
                            if project.id != summary.perProject.last?.id {
                                Divider()
                            }
                        }
                    }
                }
            }
        }
    }

    private func projectRow(_ project: BusinessLedger.Breakdown) -> some View {
        let isCurrentProject = project.id == store.projectFolderPath
        return HStack(alignment: .firstTextBaseline, spacing: FleetTheme.Spacing.m) {
            VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                HStack(spacing: FleetTheme.Spacing.s) {
                    Text(project.name)
                        .font(FleetTheme.Typography.cardTitle)
                    if isCurrentProject {
                        StatusBadge("Current project", status: .ok)
                    }
                }
                Text(project.id)
                    .font(FleetTheme.Typography.meta.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(project.id)
            }

            Spacer(minLength: FleetTheme.Spacing.m)

            HStack(spacing: FleetTheme.Spacing.l) {
                labeledStat(
                    label: "Missions",
                    value: "\(project.totals.missions)"
                )
                labeledStat(
                    label: "Accepted",
                    value: "\(project.totals.accepted)"
                )
                labeledStat(
                    label: "Run time",
                    value: FleetFormat.duration(project.totals.runTime)
                )
                labeledStat(
                    label: "Hours saved (est.)",
                    value: String(format: "%.1fh", project.totals.estimatedHoursSaved)
                )
                labeledStat(
                    label: "Spend",
                    value: FleetFormat.usd(project.totals.spendUSD),
                    emphasized: true
                )
            }
        }
        .padding(.vertical, FleetTheme.Spacing.xs)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "Project \(project.name): \(project.totals.missions) missions, \(project.totals.accepted) accepted, run time \(FleetFormat.duration(project.totals.runTime)), \(String(format: "%.1f", project.totals.estimatedHoursSaved)) estimated hours saved, spend \(FleetFormat.usd(project.totals.spendUSD))"
        )
    }

    private func labeledStat(label: String, value: String, emphasized: Bool = false) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(label)
                .font(FleetTheme.Typography.meta)
                .foregroundStyle(.secondary)
            Text(value)
                .font(emphasized ? FleetTheme.Typography.content.weight(.semibold) : FleetTheme.Typography.content)
                .foregroundStyle(.primary)
        }
    }

    // MARK: - Budgets Section

    private var budgetsSection: some View {
        let services = store.orderedCloudServices
        let attribution = computeServiceSpendAttribution(for: services.map(\.0))

        return FleetCard {
            VStack(alignment: .leading, spacing: FleetTheme.Spacing.m) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: FleetTheme.Spacing.xs) {
                        Text("Budgets")
                            .font(FleetTheme.Typography.sectionTitle)
                        Text(attribution.note)
                            .font(FleetTheme.Typography.meta)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    StatusBadge(
                        "Period cloud spend: \(FleetFormat.usd(summary.totals.spendUSD))",
                        status: .neutral,
                        systemImage: "cloud"
                    )
                }

                Divider()

                if services.isEmpty {
                    Text("No cloud services configured.")
                        .font(FleetTheme.Typography.content)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: FleetTheme.Spacing.m) {
                        ForEach(services, id: \.0.id) { cfg, _ in
                            budgetServiceRow(
                                cfg: cfg,
                                spendUSD: attribution.spend(for: cfg.id),
                                isDirectAttribution: attribution.hasDirectModelAttribution
                            )
                        }
                    }
                }
            }
        }
    }

    private func budgetServiceRow(
        cfg: CloudServicePlanConfig,
        spendUSD: Double,
        isDirectAttribution: Bool
    ) -> some View {
        let ceiling = max(0, cfg.totalBudgetCeilingUSD)
        let progressTotal = max(0.01, ceiling)
        let progressValue = min(max(0, spendUSD), progressTotal)
        let utilization = ceiling > 0 ? (spendUSD / ceiling) : 0
        let percentUsed = Int((utilization * 100).rounded())
        let isWarning = utilization >= 0.8

        return VStack(alignment: .leading, spacing: FleetTheme.Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: FleetTheme.Spacing.s) {
                Text(cfg.displayName)
                    .font(FleetTheme.Typography.cardTitle)

                Text(cfg.planName)
                    .font(FleetTheme.Typography.meta)
                    .foregroundStyle(.secondary)

                Spacer()

                if isWarning {
                    StatusBadge(
                        utilization >= 1.0
                            ? "Budget limit reached (\(percentUsed)%)"
                            : "Approaching limit (\(percentUsed)%)",
                        status: .warning
                    )
                } else {
                    StatusBadge(
                        "\(percentUsed)% of budget",
                        status: .ok
                    )
                }
            }

            ProgressView(value: progressValue, total: progressTotal)
                .tint(isWarning ? FleetTheme.Status.warning.color : FleetTheme.Status.ok.color)
                .accessibilityLabel("\(cfg.displayName) budget usage")
                .accessibilityValue("\(FleetFormat.usd(spendUSD)) of \(FleetFormat.usd(ceiling)) (\(percentUsed) percent)")

            HStack(alignment: .firstTextBaseline) {
                Text(
                    isDirectAttribution
                        ? "\(FleetFormat.usd(spendUSD)) attributed in \(selectedPeriod.rawValue.lowercased())"
                        : "\(FleetFormat.usd(spendUSD)) total period cloud spend (unpartitioned ledger total)"
                )
                .font(FleetTheme.Typography.content)
                .foregroundStyle(.secondary)

                Spacer()

                Text("Ceiling: \(FleetFormat.usd(ceiling))")
                    .font(FleetTheme.Typography.content.weight(.medium))
            }
        }
        .padding(FleetTheme.Spacing.m)
        .background(
            .background,
            in: RoundedRectangle(cornerRadius: FleetTheme.Radius.control)
        )
        .overlay(
            RoundedRectangle(cornerRadius: FleetTheme.Radius.control)
                .strokeBorder(.separator.opacity(0.4))
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: - Spend Attribution Helper

    private struct ServiceSpendAttribution {
        let perServiceUSD: [String: Double]
        let fallbackTotalUSD: Double
        let hasDirectModelAttribution: Bool
        let note: String

        func spend(for serviceID: String) -> Double {
            if hasDirectModelAttribution {
                return perServiceUSD[serviceID] ?? 0
            }
            return fallbackTotalUSD
        }
    }

    /// BusinessLedger summarises totals per mission, client, and project rather than per cloud
    /// provider. When period runs record provider-identifiable model names, spend is attributed
    /// proportionally across matching services; otherwise each service compares against total
    /// period cloud spend with an explicit note.
    private func computeServiceSpendAttribution(
        for configs: [CloudServicePlanConfig]
    ) -> ServiceSpendAttribution {
        let period = activeDateInterval
        var byService: [String: Double] = [:]
        for cfg in configs {
            byService[cfg.id] = 0
        }

        var matchedSpendTotal: Double = 0
        var unmatchedSpendTotal: Double = 0

        for mission in store.missions {
            for run in mission.runs where BusinessLedger.contains(run.startedAt, in: period) {
                let spend = BusinessLedger.recordedSpend(for: run)
                guard spend > 0 else { continue }

                let matchedIDs = matchingServiceIDs(for: run.modelsUsed, configs: configs)
                if matchedIDs.isEmpty {
                    unmatchedSpendTotal += spend
                } else {
                    matchedSpendTotal += spend
                    let share = spend / Double(matchedIDs.count)
                    for id in matchedIDs {
                        byService[id, default: 0] += share
                    }
                }
            }
        }

        if matchedSpendTotal > 0 && unmatchedSpendTotal == 0 {
            return ServiceSpendAttribution(
                perServiceUSD: byService,
                fallbackTotalUSD: summary.totals.spendUSD,
                hasDirectModelAttribution: true,
                note: "Period spend attributed to each service from recorded model usage."
            )
        } else {
            return ServiceSpendAttribution(
                perServiceUSD: byService,
                fallbackTotalUSD: summary.totals.spendUSD,
                hasDirectModelAttribution: false,
                note: "BusinessLedger records total mission spend rather than per-provider invoices; comparing total period cloud spend against each service ceiling."
            )
        }
    }

    private func matchingServiceIDs(
        for models: [String],
        configs: [CloudServicePlanConfig]
    ) -> [String] {
        guard !models.isEmpty else { return [] }
        var matched: [String] = []
        for model in models {
            let lower = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let cfg = configs.first(where: { serviceMatches(model: lower, config: $0) }) {
                matched.append(cfg.id)
            }
        }
        return matched
    }

    private func serviceMatches(model: String, config: CloudServicePlanConfig) -> Bool {
        switch config.kind {
        case .agy:
            return model.contains("gemini") || model.contains("agy") || model.contains("antigravity")
        case .codex:
            return model.contains("gpt-") || model.contains("codex") || model.contains("openai")
                || model.hasPrefix("o1") || model.hasPrefix("o3") || model.hasPrefix("o4")
        case .claude:
            return model.contains("claude") || model.contains("opus")
                || model.contains("sonnet") || model.contains("haiku") || model.contains("anthropic")
        case .custom:
            let idLower = config.id.lowercased()
            let nameLower = config.displayName.lowercased()
            return (!idLower.isEmpty && model.contains(idLower))
                || (!nameLower.isEmpty && model.contains(nameLower))
        }
    }

    private func syncSelectedClient() {
        let clients = availableClients
        if !clients.contains(selectedClient) {
            selectedClient = clients.first ?? BusinessLedger.clientLabel(nil)
        }
    }
}
