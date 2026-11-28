import FleetCore
import SwiftUI

/// Objective Progress: the authoritative state of the current objective loop, read from the
/// same `ObjectiveRunRecord` the runner persists. Inspecting an iteration never changes the run.
struct ObjectiveProgressPanel: View {
    let record: ObjectiveRunRecord?
    let isRunning: Bool
    let interrupted: [ObjectiveRunRecord]
    var onRerun: (String) -> Void = { _ in }

    @State private var expanded = true
    @State private var inspected: Int?

    var body: some View {
        if record != nil || !interrupted.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                header
                if expanded {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if let record { details(record) }
                            interruptedRuns
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 250)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Color(red: 0.06, green: 0.07, blue: 0.095))
            .overlay(alignment: .bottom) { Divider() }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Button { withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() } } label: {
                Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption.weight(.bold))
            }
            .buttonStyle(.plain)
            Text("Objective Progress").font(.system(size: 13, weight: .semibold))
            if let record {
                outcomeChip(record.outcome)
                let maxIt = record.contract?.budget.maxIterations ?? 0
                Text("Iteration \(record.iterations.count)/\(maxIt)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Text("Started \(stamp(record.startedAt)) · updated \(stamp(record.updatedAt))")
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Spacer()
            }
        }
    }

    // MARK: Details

    @ViewBuilder private func details(_ r: ObjectiveRunRecord) -> some View {
        Text(r.originalRequest).font(.callout).textSelection(.enabled).lineLimit(3)
        HStack(spacing: 14) {
            labeled("Type", r.kind.displayName)
            labeled("Project", r.contract?.projectName ?? r.preflight?.resolvedPath ?? "—")
            labeled("Commit", r.contract.map { "\($0.branch) @ \($0.repositoryCommit)" } ?? "—")
            labeled("Inspected", r.kind == .codeReview ? "\(r.inspectedFiles.count) of \(max(r.candidateFileCount, r.inspectedFiles.count)) source files" : "—")
            labeled("Tokens", "\(r.tokensUsed)")
        }
        HStack(alignment: .top, spacing: 18) {
            criteria(r)
            VStack(alignment: .leading, spacing: 3) {
                labeled("Verifier", r.verifierVerdictSummary)
                labeled("Critic", r.criticVerdictSummary)
                labeled(r.outcome.isTerminal ? "Stop reason" : "Why another iteration", r.reason)
                if let progress = r.latest?.metrics.evidenceCompleteness {
                    labeled("Verified progress", String(format: "%.0f%% of criteria proven", progress * 100))
                } else {
                    labeled("Verified progress", "no evidence yet")
                }
            }
        }
        if !r.blockers.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("Blockers").font(.caption2.weight(.semibold)).foregroundStyle(FlowStatus.failed.color)
                ForEach(r.blockers, id: \.self) { b in
                    Label(b, systemImage: "xmark.octagon").font(.caption).foregroundStyle(FlowStatus.failed.color).textSelection(.enabled)
                }
            }
        }
        evidence(r)
        if !r.recoveryLog.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("Recovery").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(r.recoveryLog, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
            }
        }
        iterationHistory(r)
    }

    @ViewBuilder private func criteria(_ r: ObjectiveRunRecord) -> some View {
        let satisfied = Set(r.latest?.verification.criteriaSatisfied ?? [])
        let complete = r.outcome == .completed
        VStack(alignment: .leading, spacing: 2) {
            Text("Acceptance criteria").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(r.contract?.acceptanceCriteria ?? []) { c in
                let ok = satisfied.contains(c.check) || (c.check == .objectiveAddressed && complete)
                Label(c.text, systemImage: ok ? "checkmark.circle.fill" : "circle")
                    .font(.caption)
                    .foregroundStyle(ok ? FlowStatus.done.color : .secondary)
            }
        }
        .frame(maxWidth: 420, alignment: .leading)
    }

    @ViewBuilder private func evidence(_ r: ObjectiveRunRecord) -> some View {
        let items = (r.preflight?.checks ?? []) + (r.latest?.evidence ?? [])
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("Evidence").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(items, id: \.self) { Text("• \($0)").font(.caption).foregroundStyle(.secondary) }
                if !r.inspectedFiles.isEmpty {
                    Text("Files: " + r.inspectedFiles.prefix(12).joined(separator: ", ") + (r.inspectedFiles.count > 12 ? " …" : ""))
                        .font(.caption2.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
    }

    // MARK: Iteration history

    @ViewBuilder private func iterationHistory(_ r: ObjectiveRunRecord) -> some View {
        if !r.iterations.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Iteration history (inspecting does not change the run)").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(r.iterations) { it in
                        Button { inspected = inspected == it.number ? nil : it.number } label: {
                            HStack(spacing: 4) {
                                Circle().fill(color(it.outcome)).frame(width: 7, height: 7)
                                Text("#\(it.number)").font(.caption.monospacedDigit())
                                if it.measurableProgress { Image(systemName: "arrow.up.right").font(.caption2) }
                            }
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6).fill(inspected == it.number ? Color.white.opacity(0.12) : Color.white.opacity(0.04)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                if let n = inspected, let it = r.iterations.first(where: { $0.number == n }) {
                    iterationDetail(it)
                }
            }
        }
    }

    private func iterationDetail(_ it: IterationRecord) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 12) {
                labeled("Prompt version", it.promptVersion)
                labeled("Worker", "\(it.model) @ \(it.worker)")
                labeled("When", "\(stamp(it.startedAt)) → \(stamp(it.finishedAt))")
            }
            labeled("Actions", it.actions.joined(separator: " · "))
            labeled("Evidence", it.evidence.joined(separator: " · "))
            labeled("Verified improvement", it.measurableProgress
                ? "yes — criteria \(it.metrics.criteriaCompleted), findings \(it.metrics.verifiedFindings), tests passed \(it.metrics.testsPassed)"
                : "none measured")
            if !it.rejectedClaims.isEmpty { labeled("Rejected claims", it.rejectedClaims.joined(separator: ", ")) }
            if let reason = it.criticInvalidReason { labeled("Critic verdict rejected", reason) }
            labeled("\(it.outcome.rawValue)", it.reason)
            DisclosureGroup("Deliverable excerpt") {
                Text(it.deliverableExcerpt).font(.caption2.monospaced()).textSelection(.enabled)
            }
            .font(.caption2)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.04)))
    }

    @ViewBuilder private var interruptedRuns: some View {
        if !interrupted.isEmpty, !isRunning {
            VStack(alignment: .leading, spacing: 3) {
                Text("Interrupted by a restart").font(.caption2.weight(.semibold)).foregroundStyle(FlowStatus.recovering.color)
                ForEach(interrupted.prefix(3)) { run in
                    HStack {
                        Text(run.originalRequest).font(.caption).lineLimit(1)
                        Spacer()
                        Button("Re-run with preflight") { onRerun(run.originalRequest) }.font(.caption).buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    // MARK: Helpers

    private func labeled(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(label + ":").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Text(value).font(.caption).textSelection(.enabled).lineLimit(3)
        }
    }

    private func outcomeChip(_ o: IntegrityOutcome) -> some View {
        Text(o.rawValue)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(color(o).opacity(0.2)))
            .foregroundStyle(color(o))
    }

    private func color(_ o: IntegrityOutcome) -> Color {
        switch o {
        case .completed: FlowStatus.verified.color
        case .running, .preparing, .continuing: FlowStatus.running.color
        case .recovering, .stagnated, .awaitingUser, .interrupted: FlowStatus.recovering.color
        case .blocked, .failed, .invalid: FlowStatus.failed.color
        case .cancelled: .secondary
        }
    }

    private func stamp(_ d: Date) -> String { ExactTimestampFormatter.localDisplay(d) }
}
