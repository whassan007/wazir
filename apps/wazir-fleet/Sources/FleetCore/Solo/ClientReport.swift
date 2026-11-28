import Foundation

/// A portable, offline client report. All mission-supplied text is escaped, including
/// model output. Evidence is reported as recorded, never promoted to verified test results.
public enum ClientReport {
    public static func html(client: String?, missions: [Mission], period: DateInterval, generatedAt: Date) -> String {
        let label = BusinessLedger.clientLabel(client)
        let clientMissions = missions.filter { BusinessLedger.clientLabel($0.clientName) == label }
        let delivered = clientMissions.filter {
            $0.status == .accepted && BusinessLedger.contains($0.updatedAt, in: period)
        }.sorted { $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt < $1.updatedAt }
        let summary = BusinessLedger.summarize(missions: clientMissions, period: period)
        let sections = delivered.map { mission in
            let criteria = mission.acceptanceCriteria.isEmpty
                ? "<p>No acceptance criteria recorded.</p>"
                : "<ul>" + mission.acceptanceCriteria.map { "<li>\(escape($0))</li>" }.joined() + "</ul>"
            let runs = mission.runs.sorted { $0.startedAt < $1.startedAt }.enumerated().map { index, run in
                let duration = run.duration.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
                let durationLabel = duration.map { "\(number($0 / 60)) minutes" } ?? "Not recorded"
                let failure = run.failureReason.map { "<p><strong>Recorded failure:</strong> \(escape($0))</p>" } ?? ""
                return """
                <li class="run">
                  <h4>Run \(index + 1) · \(escape(run.safetyMode.title))</h4>
                  <p class="meta">Started \(date(run.startedAt)) · Duration: \(durationLabel) · Estimated cost: \(money(BusinessLedger.recordedSpend(for: run)))</p>
                  <p>\(escape(run.outcomeSummary ?? "No outcome evidence recorded."))</p>
                  \(failure)
                  <details><summary>Run details</summary><p>Models: \(escape(run.modelsUsed.isEmpty ? "Not recorded" : run.modelsUsed.joined(separator: ", ")))</p><p>Tokens: \(max(0, run.tokens))</p></details>
                </li>
                """
            }.joined(separator: "\n")
            let cost = mission.runs.reduce(0) { $0 + BusinessLedger.recordedSpend(for: $1) }
            let branch = mission.branch.map { "<p class=\"meta\">Branch: \(escape($0))</p>" } ?? ""
            return """
            <article>
              <p class="eyebrow">Delivered · \(escape(mission.projectName))</p>
              <h2>\(escape(mission.title))</h2>
              <p>\(escape(mission.goal))</p>
              <p>\(escape(mission.resultSummary ?? "No delivery summary recorded."))</p>
              <p class="meta">Latest update: \(date(mission.updatedAt)) · All-run estimated cost: \(money(cost))</p>
              \(branch)
              <h3>Acceptance criteria</h3>\(criteria)
              <h3>Recorded run evidence</h3>
              \(runs.isEmpty ? "<p>No run evidence recorded.</p>" : "<ol class=\"runs\">\(runs)</ol>")
            </article>
            """
        }.joined(separator: "\n")
        return """
        <!doctype html>
        <html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <title>Delivery report · \(escape(label))</title>
        <style>
        :root { color-scheme: light; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; color: #19323c; background: #edf2f4; }
        * { box-sizing: border-box; } body { margin: 0 auto; max-width: 960px; padding: 48px 24px; line-height: 1.6; }
        header { border-top: 6px solid #17655b; padding: 28px 0; } h1 { font-size: 36px; margin: 8px 0; line-height: 1.2; }
        h2 { font-size: 24px; margin: 4px 0 16px; } h3 { font-size: 18px; margin-top: 24px; } h4 { margin: 0; font-size: 16px; }
        p, li { overflow-wrap: anywhere; white-space: pre-wrap; } .eyebrow { text-transform: uppercase; letter-spacing: .12em; font-size: 13px; font-weight: 700; color: #17655b; }
        .meta, footer { color: #52666e; font-size: 14px; } .metrics { display: flex; flex-wrap: wrap; gap: 16px; margin: 12px 0 32px; }
        .metric { background: white; border: 1px solid #d4e0e4; border-radius: 12px; padding: 20px; flex: 1 1 180px; }
        .metric strong { display: block; font-size: 28px; } article { background: white; border: 1px solid #d4e0e4; border-radius: 12px; padding: 28px; margin: 24px 0; }
        .runs { padding-left: 24px; } .run { border-top: 1px solid #d4e0e4; padding-top: 16px; margin-top: 16px; white-space: normal; }
        details { margin: 12px 0; } summary { cursor: pointer; } summary:focus-visible { outline: 2px solid #17655b; outline-offset: 4px; }
        @media print { :root { background: white; } body { padding: 0; } article { break-inside: avoid; } }
        </style></head><body>
        <header><p class="eyebrow">Fleet · Client delivery report</p><h1>\(escape(label))</h1>
        <p>\(date(period.start)) to \(date(period.end)) (end exclusive)</p><p class="meta">Generated \(date(generatedAt)) · All dates UTC</p></header>
        <section class="metrics" aria-label="Period totals">
          <div class="metric"><span>Missions delivered</span><strong>\(delivered.count)</strong></div>
          <div class="metric"><span>Period spend (estimated)</span><strong>\(money(summary.totals.spendUSD))</strong></div>
          <div class="metric"><span>Hours saved (estimated)</span><strong>\(number(summary.totals.estimatedHoursSaved))</strong></div>
        </section>
        \(sections.isEmpty ? "<article><h2>No delivered missions in this period</h2><p>Delivered missions are those marked accepted with their latest update in the reporting period.</p></article>" : sections)
        <footer><p>Delivery dates use each accepted mission’s latest update; verdict history is not recorded. Period spend includes all client runs started in the period, including work not yet delivered. Each delivered mission lists its complete run history and all-run cost, which may span other periods.</p>
        <p>Costs are recorded estimates in USD, not invoices. Rehearsals incur no spend. Local electricity and hardware costs are not measured. Hours saved assumes \(number(summary.hoursSavedPerAcceptedMission)) hours per accepted mission; this is an estimate, not measured or billable time.</p>
        <p>Run summaries are recorded evidence, not independent verification. Structured test results, quality gates and commit references are not available in these mission records.</p></footer>
        </body></html>
        """
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func date(_ value: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "MMM d, yyyy HH:mm 'UTC'"
        return escape(formatter.string(from: value))
    }

    private static func number(_ value: Double) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private static func money(_ value: Double) -> String {
        String(format: "$%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
