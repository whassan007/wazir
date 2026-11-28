import Foundation

/// Confidence level of a running function's progress and time-delay quantification.
public enum ProgressQuantificationConfidence: String, Codable, Sendable, Equatable, Hashable {
    case measured
    case hybrid
    case estimated
}

/// Quantified progress and potential remaining time delay for a running function, step, or workflow.
public struct TaskProgressQuantification: Codable, Sendable, Equatable, Hashable, CustomStringConvertible {
    public var percentComplete: Int
    public var fractionComplete: Double
    public var elapsedSeconds: Double
    public var remainingSeconds: Double
    public var estimatedTotalSeconds: Double
    public var confidence: ProgressQuantificationConfidence
    public var throughputLabel: String?

    /// Remaining time delay rounded to whole minutes (minimum 1Min while active, 0Min when complete).
    public var remainingMinutes: Int {
        if percentComplete >= 100 || remainingSeconds <= 0 {
            return 0
        }
        return max(1, Int((remainingSeconds / 60.0).rounded()))
    }

    /// Canonical format: e.g. `"75%- 3Min"`.
    public var formatted: String {
        "\(percentComplete)%- \(remainingMinutes)Min"
    }

    /// Time delay label: e.g. `"3Min"`.
    public var timeDelayLabel: String {
        "\(remainingMinutes)Min"
    }

    /// Detailed representation including seconds when under 1 minute remaining.
    public var detailedFormatted: String {
        if percentComplete >= 100 || remainingSeconds <= 0 {
            return "100%- 0Min"
        }
        if remainingSeconds < 60 {
            return "\(formatted) (\(max(1, Int(remainingSeconds.rounded())))s)"
        }
        return formatted
    }

    public var description: String { formatted }

    public init(
        percentComplete: Int,
        remainingMinutes: Int,
        elapsedSeconds: Double = 0,
        confidence: ProgressQuantificationConfidence = .measured,
        throughputLabel: String? = nil
    ) {
        let clampedPct = min(100, max(0, percentComplete))
        let clampedMin = clampedPct >= 100 ? 0 : max(0, remainingMinutes)
        let remSec = Double(clampedMin) * 60.0
        let elap = max(0, elapsedSeconds)
        self.percentComplete = clampedPct
        self.fractionComplete = Double(clampedPct) / 100.0
        self.elapsedSeconds = elap
        self.remainingSeconds = remSec
        self.estimatedTotalSeconds = elap + remSec
        self.confidence = confidence
        self.throughputLabel = throughputLabel
    }

    public init(
        fractionComplete: Double,
        elapsedSeconds: Double,
        remainingSeconds: Double,
        confidence: ProgressQuantificationConfidence = .measured,
        throughputLabel: String? = nil
    ) {
        let clampedFrac = min(1.0, max(0.0, fractionComplete))
        let pct: Int = if clampedFrac >= 1.0 {
            100
        } else if clampedFrac <= 0.0 {
            0
        } else {
            min(99, max(1, Int((clampedFrac * 100.0).rounded())))
        }
        let elap = max(0, elapsedSeconds)
        let rem = pct >= 100 ? 0.0 : max(0, remainingSeconds)
        self.percentComplete = pct
        self.fractionComplete = clampedFrac
        self.elapsedSeconds = elap
        self.remainingSeconds = rem
        self.estimatedTotalSeconds = elap + rem
        self.confidence = confidence
        self.throughputLabel = throughputLabel
    }

    /// Parses strings such as `"75%- 3Min"`, `"75% - 3Min"`, `"75%-3Min"`, `"90%- 30Sec"`, `"50%- 2Hr"`.
    public static func parse(_ text: String) -> TaskProgressQuantification? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(\d{1,3})\s*%\s*-\s*(\d+(?:\.\d+)?)\s*(Min|Mins|Minute|Minutes|Sec|Secs|Second|Seconds|Hr|Hrs|Hour|Hours|m|s|h)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              match.numberOfRanges == 4,
              let pctRange = Range(match.range(at: 1), in: trimmed),
              let valRange = Range(match.range(at: 2), in: trimmed),
              let unitRange = Range(match.range(at: 3), in: trimmed),
              let pct = Int(trimmed[pctRange]),
              let val = Double(trimmed[valRange]) else {
            return nil
        }

        let unit = trimmed[unitRange].lowercased()
        let remainingSeconds: Double
        if unit.hasPrefix("s") {
            remainingSeconds = val
        } else if unit.hasPrefix("h") {
            remainingSeconds = val * 3600.0
        } else {
            remainingSeconds = val * 60.0
        }

        let clampedPct = min(100, max(0, pct))
        let frac = Double(clampedPct) / 100.0
        let estimatedElapsed = (clampedPct > 0 && clampedPct < 100 && remainingSeconds > 0)
            ? remainingSeconds * frac / (1.0 - frac)
            : 0.0
        return TaskProgressQuantification(
            fractionComplete: frac,
            elapsedSeconds: estimatedElapsed,
            remainingSeconds: clampedPct >= 100 ? 0 : remainingSeconds,
            confidence: .measured
        )
    }
}

/// Telemetry snapshot for a single running function or step.
public struct RunningFunctionTelemetry: Codable, Sendable, Equatable {
    public var functionName: String
    public var explicitProgress: Double?
    public var completedUnits: Double?
    public var totalUnits: Double?
    public var unitName: String?
    public var elapsedSeconds: Double
    public var expectedDurationSeconds: Double?
    public var historicalDurationsSeconds: [Double]
    public var isTerminal: Bool
    public var isPending: Bool

    public init(
        functionName: String = "task",
        explicitProgress: Double? = nil,
        completedUnits: Double? = nil,
        totalUnits: Double? = nil,
        unitName: String? = nil,
        elapsedSeconds: Double = 0,
        expectedDurationSeconds: Double? = nil,
        historicalDurationsSeconds: [Double] = [],
        isTerminal: Bool = false,
        isPending: Bool = false
    ) {
        self.functionName = functionName
        self.explicitProgress = explicitProgress
        self.completedUnits = completedUnits
        self.totalUnits = totalUnits
        self.unitName = unitName
        self.elapsedSeconds = elapsedSeconds
        self.expectedDurationSeconds = expectedDurationSeconds
        self.historicalDurationsSeconds = historicalDurationsSeconds
        self.isTerminal = isTerminal
        self.isPending = isPending
    }
}

/// Node-level input for critical-path DAG quantification across parallel waves.
public struct DAGNodeProgressInput: Codable, Sendable, Equatable {
    public var id: String
    public var wave: Int
    public var isTerminal: Bool
    public var isActive: Bool
    public var progress: Double?
    public var elapsedSeconds: Double
    public var expectedDurationSeconds: Double

    public init(
        id: String,
        wave: Int,
        isTerminal: Bool,
        isActive: Bool,
        progress: Double? = nil,
        elapsedSeconds: Double = 0,
        expectedDurationSeconds: Double = 60
    ) {
        self.id = id
        self.wave = wave
        self.isTerminal = isTerminal
        self.isActive = isActive
        self.progress = progress
        self.elapsedSeconds = elapsedSeconds
        self.expectedDurationSeconds = expectedDurationSeconds
    }
}

/// Deterministic engine that quantifies potential percent complete and potential time delay
/// (e.g. `"75%- 3Min"`) for running functions, steps, operations, token streams, and DAG workflows.
public enum RunningFunctionProgressQuantifier {
    public static func format(percentComplete: Int, remainingMinutes: Int) -> String {
        TaskProgressQuantification(percentComplete: percentComplete, remainingMinutes: remainingMinutes).formatted
    }

    public static func format(fractionComplete: Double, remainingSeconds: Double) -> String {
        TaskProgressQuantification(
            fractionComplete: fractionComplete,
            elapsedSeconds: 0,
            remainingSeconds: remainingSeconds
        ).formatted
    }

    /// Convenience quantification for a running function with explicit or indeterminate progress.
    public static func quantify(
        functionName: String = "task",
        explicitProgress: Double? = nil,
        elapsedSeconds: Double,
        expectedDurationSeconds: Double? = nil,
        isTerminal: Bool = false,
        isPending: Bool = false
    ) -> TaskProgressQuantification {
        quantify(RunningFunctionTelemetry(
            functionName: functionName,
            explicitProgress: explicitProgress,
            elapsedSeconds: elapsedSeconds,
            expectedDurationSeconds: expectedDurationSeconds,
            isTerminal: isTerminal,
            isPending: isPending
        ))
    }

    /// Quantifies progress and remaining time delay from a `RunningFunctionTelemetry` snapshot.
    public static func quantify(_ telemetry: RunningFunctionTelemetry) -> TaskProgressQuantification {
        let elapsed = max(0, telemetry.elapsedSeconds)
        let prior = resolvedPriorDuration(for: telemetry)

        if telemetry.isTerminal {
            return TaskProgressQuantification(
                fractionComplete: 1.0,
                elapsedSeconds: elapsed,
                remainingSeconds: 0,
                confidence: .measured
            )
        }

        if telemetry.isPending {
            return TaskProgressQuantification(
                fractionComplete: 0.0,
                elapsedSeconds: 0,
                remainingSeconds: prior,
                confidence: .estimated
            )
        }

        // Resolve unit-based or explicit progress
        let unitProgress: Double? = if let done = telemetry.completedUnits, let total = telemetry.totalUnits, total > 0 {
            min(1.0, max(0.0, done / total))
        } else {
            nil
        }
        let rawProgress = unitProgress ?? telemetry.explicitProgress
        let throughput: String? = if let done = telemetry.completedUnits, elapsed > 0, let unit = telemetry.unitName, !unit.isEmpty {
            String(format: "%.1f %@/s", done / elapsed, unit)
        } else {
            nil
        }

        if let rawP = rawProgress, rawP > 0 {
            let p = min(0.99, rawP)
            let hasPrior = telemetry.expectedDurationSeconds != nil || !telemetry.historicalDurationsSeconds.isEmpty
            let remaining: Double
            let confidence: ProgressQuantificationConfidence

            if elapsed > 0 {
                let rateRemaining = elapsed * (1.0 - p) / p
                if hasPrior && p < 0.25 {
                    let w = p / 0.25
                    let priorRemaining = prior * (1.0 - p)
                    remaining = priorRemaining * (1.0 - w) + rateRemaining * w
                    confidence = .hybrid
                } else {
                    remaining = rateRemaining
                    confidence = .measured
                }
            } else {
                remaining = prior * (1.0 - p)
                confidence = .estimated
            }

            return TaskProgressQuantification(
                fractionComplete: p,
                elapsedSeconds: elapsed,
                remainingSeconds: remaining,
                confidence: confidence,
                throughputLabel: throughput
            )
        }

        // Indeterminate progress: estimate from elapsed vs prior expected duration.
        let ratio = prior > 0 ? elapsed / prior : 0
        let fraction: Double
        let remaining: Double
        if ratio <= 0.75 {
            fraction = max(0.0, ratio)
            remaining = max(0.0, prior - elapsed)
        } else {
            // C^1-continuous exponential asymptote approaching 0.99 without prematurely hitting 100%.
            fraction = min(0.99, 0.75 + 0.24 * (1.0 - exp(-(ratio - 0.75) / 0.24)))
            remaining = max(15.0, prior * 0.25 * exp(-(ratio - 0.75) / 0.48))
        }

        return TaskProgressQuantification(
            fractionComplete: fraction,
            elapsedSeconds: elapsed,
            remainingSeconds: remaining,
            confidence: .estimated,
            throughputLabel: throughput
        )
    }

    public static func quantifyUnits(
        functionName: String = "task",
        completedUnits: Double,
        totalUnits: Double,
        elapsedSeconds: Double,
        unitName: String? = nil,
        expectedDurationSeconds: Double? = nil
    ) -> TaskProgressQuantification {
        quantify(RunningFunctionTelemetry(
            functionName: functionName,
            completedUnits: completedUnits,
            totalUnits: totalUnits,
            unitName: unitName,
            elapsedSeconds: elapsedSeconds,
            expectedDurationSeconds: expectedDurationSeconds,
            isTerminal: totalUnits > 0 && completedUnits >= totalUnits
        ))
    }

    public static func quantifyTokenStream(
        agentID: String = "agent",
        role: OrchestrationRole = .executor,
        tokensGenerated: Int,
        tokenBudget: Int,
        elapsedSeconds: Double,
        expectedDurationSeconds: Double? = nil
    ) -> TaskProgressQuantification {
        let effectiveBudget = max(1, tokenBudget)
        let roleDefaultPrior: Double = switch role {
        case .planner: 45.0
        case .synthesizer: 75.0
        case .critic, .reviewer, .evaluator: 60.0
        default: 90.0
        }
        return quantify(RunningFunctionTelemetry(
            functionName: agentID,
            completedUnits: Double(max(0, tokensGenerated)),
            totalUnits: Double(effectiveBudget),
            unitName: "tok",
            elapsedSeconds: elapsedSeconds,
            expectedDurationSeconds: expectedDurationSeconds ?? roleDefaultPrior
        ))
    }

    public static func quantifyStep(
        _ step: PlanStep,
        status: StepStatus,
        startedAt: Date?,
        finishedAt: Date?,
        planEstimatedBytes: Int64? = nil,
        now: Date = Date()
    ) -> TaskProgressQuantification {
        switch status {
        case .succeeded, .failed, .skipped:
            let elapsed = (startedAt != nil && finishedAt != nil) ? max(0, finishedAt!.timeIntervalSince(startedAt!)) : 0
            return TaskProgressQuantification(
                fractionComplete: 1.0,
                elapsedSeconds: elapsed,
                remainingSeconds: 0,
                confidence: .measured
            )
        case .pending:
            let prior = defaultExpectedDuration(for: step, planEstimatedBytes: planEstimatedBytes)
            return TaskProgressQuantification(
                fractionComplete: 0.0,
                elapsedSeconds: 0,
                remainingSeconds: prior,
                confidence: .estimated
            )
        case .running(let progress, _):
            let elapsed = startedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0
            let prior = defaultExpectedDuration(for: step, planEstimatedBytes: planEstimatedBytes)
            return quantify(RunningFunctionTelemetry(
                functionName: step.title,
                explicitProgress: progress,
                elapsedSeconds: elapsed,
                expectedDurationSeconds: prior
            ))
        }
    }

    public static func quantifyOperation(_ op: OperationRecord, now: Date = Date()) -> TaskProgressQuantification {
        if op.phase.isTerminal {
            let elapsed = (op.finishedAt ?? now).timeIntervalSince(op.startedAt)
            return TaskProgressQuantification(
                fractionComplete: 1.0,
                elapsedSeconds: max(0, elapsed),
                remainingSeconds: 0,
                confidence: .measured
            )
        }
        let steps = op.plan.steps
        guard !steps.isEmpty else {
            return TaskProgressQuantification(
                fractionComplete: 0.0,
                elapsedSeconds: max(0, now.timeIntervalSince(op.startedAt)),
                remainingSeconds: 60.0,
                confidence: .estimated
            )
        }

        let totalBytes = op.plan.estimatedBytes
        let perStepBytes = totalBytes.map { $0 / Int64(max(1, steps.count)) }

        var totalFraction = 0.0
        var totalRemaining = 0.0
        var anyMeasured = false
        var anyEstimated = false

        for step in steps {
            let st = op.steps[step.id] ?? .pending
            let q = quantifyStep(
                step,
                status: st,
                startedAt: op.stepStartedAt[step.id],
                finishedAt: op.stepFinishedAt[step.id],
                planEstimatedBytes: perStepBytes,
                now: now
            )
            totalFraction += q.fractionComplete
            totalRemaining += q.remainingSeconds
            if q.confidence == .measured || q.confidence == .hybrid { anyMeasured = true }
            if q.confidence == .estimated || q.confidence == .hybrid { anyEstimated = true }
        }

        let avgFraction = min(0.99, max(0.0, totalFraction / Double(steps.count)))
        let elapsed = max(0, now.timeIntervalSince(op.startedAt))
        let confidence: ProgressQuantificationConfidence = (anyMeasured && anyEstimated) ? .hybrid : (anyMeasured ? .measured : .estimated)

        return TaskProgressQuantification(
            fractionComplete: avgFraction,
            elapsedSeconds: elapsed,
            remainingSeconds: totalRemaining,
            confidence: confidence
        )
    }

    /// Quantifies a multi-wave DAG by averaging node progress and summing the critical-path
    /// maximum remaining time delay across each wave.
    public static func quantifyDAG(nodes: [DAGNodeProgressInput]) -> TaskProgressQuantification {
        guard !nodes.isEmpty else {
            return TaskProgressQuantification(fractionComplete: 0, elapsedSeconds: 0, remainingSeconds: 0, confidence: .estimated)
        }

        if nodes.allSatisfy(\.isTerminal) {
            let maxElapsed = nodes.map(\.elapsedSeconds).max() ?? 0
            return TaskProgressQuantification(
                fractionComplete: 1.0,
                elapsedSeconds: maxElapsed,
                remainingSeconds: 0,
                confidence: .measured
            )
        }

        var fractionSum = 0.0
        var waveMaxRemaining: [Int: Double] = [:]
        var maxElapsed = 0.0
        var hasMeasured = false
        var hasEstimated = false

        for node in nodes {
            maxElapsed = max(maxElapsed, node.elapsedSeconds)
            let q = quantify(RunningFunctionTelemetry(
                functionName: node.id,
                explicitProgress: node.progress,
                elapsedSeconds: node.elapsedSeconds,
                expectedDurationSeconds: node.expectedDurationSeconds,
                isTerminal: node.isTerminal,
                isPending: !node.isTerminal && !node.isActive
            ))
            fractionSum += q.fractionComplete
            if !node.isTerminal {
                waveMaxRemaining[node.wave] = max(waveMaxRemaining[node.wave] ?? 0, q.remainingSeconds)
            }
            if q.confidence == .measured || q.confidence == .hybrid { hasMeasured = true }
            if q.confidence == .estimated || q.confidence == .hybrid { hasEstimated = true }
        }

        let overallFraction = min(0.99, max(0.0, fractionSum / Double(nodes.count)))
        let criticalRemaining = waveMaxRemaining.values.reduce(0.0, +)
        let confidence: ProgressQuantificationConfidence = (hasMeasured && hasEstimated) ? .hybrid : (hasMeasured ? .measured : .estimated)

        return TaskProgressQuantification(
            fractionComplete: overallFraction,
            elapsedSeconds: maxElapsed,
            remainingSeconds: criticalRemaining,
            confidence: confidence
        )
    }

    /// Wraps an asynchronous running function, periodically reporting its quantified percent complete
    /// and remaining time delay (`"75%- 3Min"`), then emitting `"100%- 0Min"` upon completion.
    public static func monitor<T: Sendable>(
        functionName: String,
        expectedDurationSeconds: Double,
        pollIntervalSeconds: Double = 0.2,
        onUpdate: @escaping @Sendable (TaskProgressQuantification) -> Void,
        body: @escaping @Sendable (@Sendable (Double) -> Void) async throws -> T
    ) async rethrows -> T {
        let start = Date()
        let latestProgress = ProgressBox()

        let monitorTask = Task {
            let intervalNs = UInt64(max(0.02, pollIntervalSeconds) * 1_000_000_000)
            while !Task.isCancelled {
                let elapsed = Date().timeIntervalSince(start)
                let explicit = await latestProgress.get()
                let q = quantify(RunningFunctionTelemetry(
                    functionName: functionName,
                    explicitProgress: explicit,
                    elapsedSeconds: elapsed,
                    expectedDurationSeconds: expectedDurationSeconds
                ))
                onUpdate(q)
                try? await Task.sleep(nanoseconds: intervalNs)
            }
        }

        do {
            let result = try await body { p in
                Task { await latestProgress.set(p) }
            }
            monitorTask.cancel()
            let totalElapsed = Date().timeIntervalSince(start)
            onUpdate(TaskProgressQuantification(
                fractionComplete: 1.0,
                elapsedSeconds: totalElapsed,
                remainingSeconds: 0,
                confidence: .measured
            ))
            return result
        } catch {
            monitorTask.cancel()
            throw error
        }
    }

    // MARK: - Private Helpers

    private static func resolvedPriorDuration(for telemetry: RunningFunctionTelemetry) -> Double {
        if let exp = telemetry.expectedDurationSeconds, exp > 0 {
            return exp
        }
        let validHist = telemetry.historicalDurationsSeconds.filter { $0 > 0 }
        if !validHist.isEmpty {
            return validHist.reduce(0, +) / Double(validHist.count)
        }
        return 120.0
    }

    private static func defaultExpectedDuration(for step: PlanStep, planEstimatedBytes: Int64?) -> Double {
        switch step.verb {
        case .add, .update:
            if let bytes = planEstimatedBytes, bytes > 0 {
                // Assume ~25 MB/s nominal transfer + setup overhead
                return max(30.0, Double(bytes) / 25_000_000.0)
            }
            return 180.0
        case .reload:
            return 45.0
        case .remove:
            return 15.0
        }
    }
}

private actor ProgressBox {
    private var value: Double?
    func set(_ v: Double) { value = v }
    func get() -> Double? { value }
}

// MARK: - Convenience Extensions

extension OperationRecord {
    public func progressQuantification(now: Date = Date()) -> TaskProgressQuantification {
        RunningFunctionProgressQuantifier.quantifyOperation(self, now: now)
    }

    public func stepProgressQuantification(for stepID: Int, now: Date = Date()) -> TaskProgressQuantification? {
        guard let step = plan.steps.first(where: { $0.id == stepID }) else { return nil }
        let st = steps[stepID] ?? .pending
        let perStepBytes = plan.estimatedBytes.map { $0 / Int64(max(1, plan.steps.count)) }
        return RunningFunctionProgressQuantifier.quantifyStep(
            step,
            status: st,
            startedAt: stepStartedAt[stepID],
            finishedAt: stepFinishedAt[stepID],
            planEstimatedBytes: perStepBytes,
            now: now
        )
    }
}

extension DurableTaskRecord {
    public func progressQuantification(now: Date = Date()) -> TaskProgressQuantification {
        if state.isTerminal {
            return TaskProgressQuantification(fractionComplete: 1.0, elapsedSeconds: 0, remainingSeconds: 0, confidence: .measured)
        }
        let started = attemptHistory.last?.startedAt
        let elapsed = started.map { max(0, now.timeIntervalSince($0)) } ?? 0
        let expected: Double = switch role {
        case .planner: 45.0
        case .synthesizer: 75.0
        case .critic, .reviewer, .evaluator: 60.0
        default: 120.0
        }
        return RunningFunctionProgressQuantifier.quantify(RunningFunctionTelemetry(
            functionName: title,
            explicitProgress: nil,
            elapsedSeconds: elapsed,
            expectedDurationSeconds: expected,
            isTerminal: state.isTerminal,
            isPending: !state.isActive && !state.isTerminal
        ))
    }
}

extension DurableWorkflowCheckpoint {
    public func progressQuantification(now: Date = Date()) -> TaskProgressQuantification {
        if state == .completed || state == .cancelled || state == .failed || state == .blocked {
            return TaskProgressQuantification(
                fractionComplete: 1.0,
                elapsedSeconds: max(0, updatedAt.timeIntervalSince(createdAt)),
                remainingSeconds: 0,
                confidence: .measured
            )
        }
        let inputs: [DAGNodeProgressInput] = tasks.map { t in
            let started = t.attemptHistory.last?.startedAt
            let elapsed = started.map { max(0, now.timeIntervalSince($0)) } ?? 0
            return DAGNodeProgressInput(
                id: t.id,
                wave: t.decompositionDepth,
                isTerminal: t.state.isTerminal,
                isActive: t.state.isActive,
                progress: nil,
                elapsedSeconds: elapsed,
                expectedDurationSeconds: 120.0
            )
        }
        return RunningFunctionProgressQuantifier.quantifyDAG(nodes: inputs)
    }
}
