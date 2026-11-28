import Foundation

// MARK: - Durable Execution State Machine (Section 21)

public struct ReconciliationStateTransitionEvent: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var runID: UUID
    public var idempotencyKey: String
    public var fromState: ReconciliationExecutionState
    public var toState: ReconciliationExecutionState
    public var reason: String
    public var actorID: String
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        runID: UUID,
        idempotencyKey: String,
        fromState: ReconciliationExecutionState,
        toState: ReconciliationExecutionState,
        reason: String,
        actorID: String = "system",
        timestamp: Date = Date()
    ) {
        self.id = id
        self.runID = runID
        self.idempotencyKey = idempotencyKey
        self.fromState = fromState
        self.toState = toState
        self.reason = reason
        self.actorID = actorID
        self.timestamp = timestamp
    }
}

public struct DurableReconciliationRun: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var plan: GitReconciliationPlanNode
    public var mode: GitOrchestrationMode
    public var state: ReconciliationExecutionState
    public var events: [ReconciliationStateTransitionEvent]
    public var processedIdempotencyKeys: Set<String>
    public var retryCount: Int
    public var maxRetries: Int
    public var completedCandidateSHAs: [String]
    public var lastAttempt: GitIntegrationAttemptNode?
    public var evaluation: GitEvaluationResultNode?
    public var recoveryCheckpoint: GitRecoveryCheckpointNode?
    public var assignedWorkers: [String: String] // GitAgentRole.rawValue -> machineID/model
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        plan: GitReconciliationPlanNode,
        mode: GitOrchestrationMode = .planningMode,
        state: ReconciliationExecutionState = .discovered,
        maxRetries: Int = 3
    ) {
        self.id = id
        self.plan = plan
        self.mode = mode
        self.state = state
        self.events = []
        self.processedIdempotencyKeys = []
        self.retryCount = 0
        self.maxRetries = maxRetries
        self.completedCandidateSHAs = []
        self.assignedWorkers = [:]
        self.updatedAt = Date()
    }
}

// MARK: - Continuous Learning Profiles (Section 15)

public enum EngineeringCapabilityKind: String, Codable, Sendable, CaseIterable, Hashable {
    case codeGeneration = "Code Generation"
    case refactoring = "Refactoring"
    case architecture = "Architecture"
    case conflictResolution = "Conflict Resolution"
    case testGeneration = "Test Generation"
    case dependencyManagement = "Dependency Management"
    case debugging = "Debugging"
    case securityReview = "Security Review"
    case repositoryReconciliation = "Repository Reconciliation"
}

public struct GitModelOutcomeRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var modelID: String
    public var modelVersion: String
    public var agentRole: GitAgentRole
    public var capability: EngineeringCapabilityKind
    public var promptVersion: String
    public var repoID: String
    public var complexityScore: Double
    public var testsPassed: Bool
    public var conflictsIntroduced: Int
    public var conflictsResolved: Int
    public var humanInterventions: Int
    public var repairIterations: Int
    public var durationSeconds: Double
    public var integratedSuccessfully: Bool
    public var subsequentlyReverted: Bool
    public var regressionDetected: Bool
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        modelID: String,
        modelVersion: String = "1.0",
        agentRole: GitAgentRole,
        capability: EngineeringCapabilityKind,
        promptVersion: String = "v1",
        repoID: String,
        complexityScore: Double = 0.5,
        testsPassed: Bool,
        conflictsIntroduced: Int = 0,
        conflictsResolved: Int = 0,
        humanInterventions: Int = 0,
        repairIterations: Int = 0,
        durationSeconds: Double = 1.0,
        integratedSuccessfully: Bool,
        subsequentlyReverted: Bool = false,
        regressionDetected: Bool = false,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.modelID = modelID
        self.modelVersion = modelVersion
        self.agentRole = agentRole
        self.capability = capability
        self.promptVersion = promptVersion
        self.repoID = repoID
        self.complexityScore = complexityScore
        self.testsPassed = testsPassed
        self.conflictsIntroduced = conflictsIntroduced
        self.conflictsResolved = conflictsResolved
        self.humanInterventions = humanInterventions
        self.repairIterations = repairIterations
        self.durationSeconds = durationSeconds
        self.integratedSuccessfully = integratedSuccessfully
        self.subsequentlyReverted = subsequentlyReverted
        self.regressionDetected = regressionDetected
        self.timestamp = timestamp
    }

    /// True engineering quality score: penalizes regressions, reverts, and human rework (Section 15).
    public var netOutcomeScore: Double {
        var score = testsPassed ? 0.6 : 0.0
        score += integratedSuccessfully ? 0.25 : 0.0
        score += min(0.15, Double(conflictsResolved) * 0.05)
        score -= Double(conflictsIntroduced) * 0.1
        score -= Double(humanInterventions) * 0.08
        if regressionDetected { score -= 0.45 }
        if subsequentlyReverted { score -= 0.50 }
        return max(0.0, min(1.0, score))
    }
}

public struct CapabilityPerformanceProfile: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(modelID):\(capability.rawValue)" }
    public var modelID: String
    public var capability: EngineeringCapabilityKind
    public var sampleCount: Int
    public var meanNetScore: Double
    public var standardError: Double
    public var revertRate: Double
    public var meetsMinimumSampleThreshold: Bool
}

// MARK: - Reconciliation State Machine & Isolated Simulator

public actor ReconciliationStateMachineAndSimulator {
    private var runs: [UUID: DurableReconciliationRun] = [:]
    private var repoMutationLocks: Set<String> = []
    private var worktreeMutationLocks: [String: String] = [:] // worktreePath -> agentID
    private var outcomeRecords: [GitModelOutcomeRecord] = []
    private let storage: FleetStorage?
    private let evaluationEngine = EvaluationEngine()

    public static let standardReconciliationRubric = EvaluationRubric(
        id: "fleet.git.reconciliation.v1",
        version: "1.0.0",
        title: "Fleet Git Reconciliation Rubric",
        criteria: [
            RubricCriterion(id: "functional_correctness", name: "Functional Correctness", weight: 0.25, minimumPassingScore: 0.70, isNonNegotiableGate: true),
            RubricCriterion(id: "regression_prevention", name: "Regression Prevention", weight: 0.20, minimumPassingScore: 0.75, isNonNegotiableGate: true),
            RubricCriterion(id: "architectural_compatibility", name: "Architectural Compatibility", weight: 0.15, minimumPassingScore: 0.65),
            RubricCriterion(id: "test_quality", name: "Test Quality & Coverage", weight: 0.10, minimumPassingScore: 0.60),
            RubricCriterion(id: "security", name: "Security", weight: 0.10, minimumPassingScore: 0.85, isNonNegotiableGate: true),
            RubricCriterion(id: "maintainability", name: "Maintainability", weight: 0.10, minimumPassingScore: 0.60),
            RubricCriterion(id: "dependency_compatibility", name: "Dependency Compatibility", weight: 0.05, minimumPassingScore: 0.70),
            RubricCriterion(id: "integration_cost", name: "Integration Cost", weight: 0.05, minimumPassingScore: 0.50),
        ],
        regressionThreshold: 0.02
    )

    public init(storage: FleetStorage? = nil) {
        self.storage = storage
    }

    // MARK: - Durable State Machine

    public func createRun(plan: GitReconciliationPlanNode, mode: GitOrchestrationMode) -> DurableReconciliationRun {
        let run = DurableReconciliationRun(plan: plan, mode: mode, state: .discovered)
        runs[run.id] = run
        persistRun(run)
        return run
    }

    public func loadRun(id: UUID) -> DurableReconciliationRun? {
        if let mem = runs[id] { return mem }
        if let disk = try? storage?.load(DurableReconciliationRun.self, namespace: "git_reconciliation_runs", id: id.uuidString) {
            runs[id] = disk
            return disk
        }
        return nil
    }

    public func allRuns() -> [DurableReconciliationRun] {
        if let disk = try? storage?.loadAll(DurableReconciliationRun.self, namespace: "git_reconciliation_runs"), !disk.isEmpty {
            for r in disk where runs[r.id] == nil { runs[r.id] = r }
        }
        return runs.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    @discardableResult
    public func transition(
        runID: UUID,
        to nextState: ReconciliationExecutionState,
        idempotencyKey: String,
        reason: String,
        actorID: String = "orchestrator"
    ) throws(FleetError) -> DurableReconciliationRun {
        guard var run = loadRun(id: runID) else {
            throw FleetError("Reconciliation run '\(runID)' not found.")
        }
        if run.processedIdempotencyKeys.contains(idempotencyKey) {
            return run
        }
        if run.state.isTerminal && nextState != .reverted && nextState != .analyzing {
            throw FleetError("Illegal state transition from terminal state '\(run.state.rawValue)' to '\(nextState.rawValue)'.")
        }
        let event = ReconciliationStateTransitionEvent(
            runID: runID,
            idempotencyKey: idempotencyKey,
            fromState: run.state,
            toState: nextState,
            reason: reason,
            actorID: actorID
        )
        run.state = nextState
        run.events.append(event)
        run.processedIdempotencyKeys.insert(idempotencyKey)
        run.updatedAt = Date()
        runs[runID] = run
        persistRun(run)
        return run
    }

    /// Detects if target branch HEAD moved after plan creation; transitions to STALE if so (Scenario 13).
    public func verifyTargetPin(runID: UUID, repoPath: String) async throws(FleetError) -> Bool {
        guard var run = loadRun(id: runID) else { throw FleetError("Run '\(runID)' not found.") }
        guard let res = try? await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "rev-parse", run.plan.targetBranch], timeout: 5),
              res.status == 0 else {
            return false
        }
        let currentSHA = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if currentSHA != run.plan.pinnedTargetSHA {
            run.plan.isStale = true
            runs[runID] = run
            _ = try transition(
                runID: runID,
                to: .stale,
                idempotencyKey: "stale-\(currentSHA)",
                reason: "Target '\(run.plan.targetBranch)' advanced from \(run.plan.pinnedTargetSHA.prefix(7)) to \(currentSHA.prefix(7))"
            )
            return false
        }
        return true
    }

    // MARK: - Worktree & Repository Mutation Locking (Scenarios 12 & 16)

    public func acquireWorktreeLock(worktreePath: String, agentID: String) throws(FleetError) {
        if let owner = worktreeMutationLocks[worktreePath], owner != agentID {
            throw FleetError("Worktree mutation conflict: '\(worktreePath)' is locked by '\(owner)'; '\(agentID)' rejected.")
        }
        worktreeMutationLocks[worktreePath] = agentID
    }

    public func releaseWorktreeLock(worktreePath: String, agentID: String) {
        if worktreeMutationLocks[worktreePath] == agentID {
            worktreeMutationLocks.removeValue(forKey: worktreePath)
        }
    }

    // MARK: - 11-Step Isolated Git Simulation (Section 11)

    public func simulateInIsolatedWorktree(
        runID: UUID,
        repoPath: String,
        retainWorktreeOnFailure: Bool = false,
        validationCommand: [String]? = nil
    ) async throws(FleetError) -> GitIntegrationAttemptNode {
        guard var run = loadRun(id: runID) else { throw FleetError("Run '\(runID)' not found.") }
        guard FileManager.default.fileExists(atPath: repoPath) else {
            throw FleetError("Repository unavailable at '\(repoPath)'.")
        }

        // Verify target hasn't drifted before simulation
        let pinValid = await (try? verifyTargetPin(runID: runID, repoPath: repoPath)) ?? true
        if !pinValid {
            throw FleetError("Plan '\(run.plan.id)' is STALE because target branch advanced.")
        }

        run = try transition(runID: runID, to: .simulating, idempotencyKey: "simulate-\(run.plan.version)", reason: "Starting isolated worktree simulation")

        // Step 4: Create disposable isolated worktree (never touch active checkout)
        let wtDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fleet-sim-\(run.id.uuidString.prefix(8))-\(UUID().uuidString.prefix(4))").path
        try acquireWorktreeLock(worktreePath: wtDir, agentID: "simulator-\(run.id.uuidString.prefix(6))")
        defer { releaseWorktreeLock(worktreePath: wtDir, agentID: "simulator-\(run.id.uuidString.prefix(6))") }

        let addRes = try await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "worktree", "add", "--detach", wtDir, run.plan.pinnedTargetSHA], timeout: 10)
        guard addRes.status == 0 else {
            _ = try? transition(runID: runID, to: .failed, idempotencyKey: "sim-wt-fail-\(run.plan.version)", reason: addRes.stderr)
            throw FleetError("Failed to create isolated worktree: \(addRes.stderr)")
        }

        var succeeded = true
        var detectedConflicts: [GitConflictNode] = []
        var candidateSHA: String?
        var diffText = ""
        var validationStatuses: [String: CheckExecutionStatus] = [:]

        // Step 5: Apply integration sequence in order (supports resume by skipping completedCandidateSHAs)
        let orderedCandidates = run.plan.selectedStrategy.integrationSequence.compactMap { cid in
            run.plan.candidates.first(where: { $0.id == cid })
        }

        for cand in orderedCandidates {
            if run.completedCandidateSHAs.contains(cand.immutableCommitSHA) {
                continue
            }
            let mergeRes = try await ProcessRunner.capture(
                "/usr/bin/git",
                ["-C", wtDir, "merge", "--no-ff", "--no-commit", cand.immutableCommitSHA],
                timeout: 15
            )
            if mergeRes.status != 0 {
                succeeded = false
                let conflictedFiles = (try? await ProcessRunner.capture("/usr/bin/git", ["-C", wtDir, "diff", "--name-only", "--diff-filter=U"], timeout: 5))?.stdout
                    .split(whereSeparator: \.isNewline).map(String.init) ?? []
                for f in conflictedFiles {
                    detectedConflicts.append(GitConflictNode(
                        layer: .gitTextual,
                        severity: .error,
                        category: "simulation_merge_conflict",
                        filePath: f,
                        sourceCandidateIDs: [cand.id],
                        summary: "Merge conflict applying '\(cand.branchName)' (\(cand.immutableCommitSHA.prefix(7)))",
                        evidence: mergeRes.stderr.isEmpty ? mergeRes.stdout : mergeRes.stderr,
                        isConfirmedConflict: true,
                        authority: .authoritativeGitFact
                    ))
                }
                _ = try? await ProcessRunner.capture("/usr/bin/git", ["-C", wtDir, "merge", "--abort"], timeout: 5)
                break
            } else {
                _ = try? await ProcessRunner.capture(
                    "/usr/bin/git",
                    ["-C", wtDir, "-c", "user.name=Fleet Simulator", "-c", "user.email=fleet@localhost",
                     "commit", "-m", "sim: integrate \(cand.branchName) (\(cand.immutableCommitSHA.prefix(7)))"],
                    timeout: 8
                )
                run.completedCandidateSHAs.append(cand.immutableCommitSHA)
            }
        }

        if succeeded {
            candidateSHA = (try? await ProcessRunner.capture("/usr/bin/git", ["-C", wtDir, "rev-parse", "HEAD"], timeout: 5))?.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            diffText = (try? await ProcessRunner.capture("/usr/bin/git", ["-C", wtDir, "diff", "\(run.plan.pinnedTargetSHA)..HEAD"], timeout: 10))?.stdout ?? ""

            // Step 8: Run validation if provided
            if let cmd = validationCommand, !cmd.isEmpty {
                let exe = cmd[0]
                let args = Array(cmd.dropFirst())
                if let valRes = try? await ProcessRunner.capture(exe, args, timeout: 60) {
                    validationStatuses["validation_command"] = valRes.status == 0 ? .passed : .failed
                    if valRes.status != 0 { succeeded = false }
                } else {
                    validationStatuses["validation_command"] = .unavailable
                }
            } else {
                validationStatuses["git_merge_simulation"] = .passed
            }
        } else {
            validationStatuses["git_merge_simulation"] = .failed
        }

        let cleanDiff = SecretScanner.redactSecrets(in: diffText)
        let shouldRetain = !succeeded && retainWorktreeOnFailure
        if !shouldRetain {
            _ = try? await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "worktree", "remove", "--force", wtDir], timeout: 8)
        }

        let attempt = GitIntegrationAttemptNode(
            planID: run.plan.id,
            targetRevisionSHA: run.plan.pinnedTargetSHA,
            sourceRevisionSHAs: run.plan.candidates.map(\.immutableCommitSHA),
            isolatedWorktreePath: wtDir,
            candidateCommitSHA: candidateSHA,
            candidateDiff: cleanDiff,
            conflictsDetected: detectedConflicts,
            validationStatuses: validationStatuses,
            succeeded: succeeded,
            retainedWorktree: shouldRetain
        )

        run.lastAttempt = attempt
        run.recoveryCheckpoint = GitRecoveryCheckpointNode(
            repoID: run.plan.repoID,
            branchName: run.plan.targetBranch,
            preIntegrationSHA: run.plan.pinnedTargetSHA,
            postIntegrationSHA: candidateSHA,
            includesDatabaseMigrations: run.plan.candidates.flatMap(\.changedFiles).contains { $0.lowercased().contains("migration") || $0.hasSuffix(".sql") }
        )
        runs[runID] = run
        persistRun(run)

        if !detectedConflicts.isEmpty {
            _ = try? transition(runID: runID, to: .conflictDetected, idempotencyKey: "sim-conflict-\(attempt.id)", reason: "Conflicts detected during isolated simulation")
        } else if succeeded {
            _ = try? transition(runID: runID, to: .readyForReview, idempotencyKey: "sim-ready-\(attempt.id)", reason: "Isolated simulation passed")
        } else {
            _ = try? transition(runID: runID, to: .failed, idempotencyKey: "sim-failed-\(attempt.id)", reason: "Validation check failed during simulation")
        }

        return attempt
    }

    // MARK: - Evidence-Based Evaluation (Section 14)

    public func evaluateCandidate(
        runID: UUID,
        candidateSHA: String,
        authorAgentID: String,
        evaluatorAgentID: String,
        evidence: [EvaluationEvidence],
        checkStatuses: [String: CheckExecutionStatus],
        hardGateViolations: [String]
    ) throws(FleetError) -> GitEvaluationResultNode {
        if authorAgentID == evaluatorAgentID {
            throw FleetError("Evaluation gate violation: agent '\(authorAgentID)' cannot be the sole evaluator of its own implementation.")
        }
        let report = evaluationEngine.evaluate(
            rubric: Self.standardReconciliationRubric,
            executionOutcome: .completed,
            evidence: evidence
        )
        let failedChecks = checkStatuses.filter { $0.value == .failed }.map(\.key)
        let blocking = hardGateViolations + failedChecks.map { "Mandatory check failed: \($0)" }
        let gatesPassed = blocking.isEmpty && report.validationState.isVerifiedPass

        let result = GitEvaluationResultNode(
            candidateSHA: candidateSHA,
            report: report,
            checkStatuses: checkStatuses,
            hardGatesPassed: gatesPassed,
            blockingReasons: blocking,
            evaluatorAgentID: evaluatorAgentID,
            authorAgentID: authorAgentID
        )

        if var run = loadRun(id: runID) {
            run.evaluation = result
            runs[runID] = run
            persistRun(run)
        }
        return result
    }

    // MARK: - Auditable Git Revert (Section 18, Scenario 15)

    public func revertIntegratedCommit(
        repoPath: String,
        branch: String,
        commitSHA: String,
        checkpoint: GitRecoveryCheckpointNode
    ) async throws(FleetError) -> GitRecoveryCheckpointNode {
        let wtDir = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-revert-\(UUID().uuidString.prefix(6))").path
        let addRes = try await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "worktree", "add", "--detach", wtDir, commitSHA], timeout: 8)
        guard addRes.status == 0 else {
            throw FleetError("Failed to prepare isolated revert worktree: \(addRes.stderr)")
        }
        defer {
            Task { _ = try? await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "worktree", "remove", "--force", wtDir], timeout: 5) }
        }

        // Check parent count (merge commit needs -m 1)
        let parentsOut = (try? await ProcessRunner.capture("/usr/bin/git", ["-C", wtDir, "rev-list", "--parents", "-n", "1", commitSHA], timeout: 5))?.stdout ?? ""
        let parentCount = max(0, parentsOut.split(whereSeparator: \.isWhitespace).count - 1)
        var revertArgs = ["-C", wtDir, "-c", "user.name=Fleet Recovery", "-c", "user.email=fleet@localhost", "revert", "--no-edit"]
        if parentCount > 1 { revertArgs.append(contentsOf: ["-m", "1"]) }
        revertArgs.append(commitSHA)

        let revRes = try await ProcessRunner.capture("/usr/bin/git", revertArgs, timeout: 10)
        guard revRes.status == 0 else {
            throw FleetError("Git revert failed: \(revRes.stderr)")
        }
        let revertSHA = (try? await ProcessRunner.capture("/usr/bin/git", ["-C", wtDir, "rev-parse", "HEAD"], timeout: 5))?.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        var updated = checkpoint
        updated.revertCommitSHA = revertSHA
        if updated.includesDatabaseMigrations {
            updated.externalSideEffectsNote = "WARNING: Candidate included database migrations. Git revert restored source code at \(revertSHA?.prefix(7) ?? "HEAD"), but database schema migrations require explicit DB rollback."
        }
        return updated
    }

    // MARK: - Continuous Learning & Capability Profiles (Section 15)

    public func recordOutcome(_ outcome: GitModelOutcomeRecord) {
        outcomeRecords.append(outcome)
        try? storage?.save(outcome, namespace: "git_model_outcomes", id: outcome.id.uuidString)
    }

    public func capabilityProfiles(minimumSamples: Int = 3) -> [CapabilityPerformanceProfile] {
        let grouped = Dictionary(grouping: outcomeRecords, by: { "\($0.modelID)|\($0.capability.rawValue)" })
        return grouped.values.compactMap { group in
            guard let first = group.first else { return nil }
            let scores = group.map(\.netOutcomeScore)
            let n = scores.count
            let mean = scores.reduce(0, +) / Double(n)
            let variance = n > 1 ? scores.reduce(0) { $0 + pow($1 - mean, 2) } / Double(n - 1) : 0.0
            let stdErr = n > 1 ? sqrt(variance / Double(n)) : 0.5
            let reverts = Double(group.filter(\.subsequentlyReverted).count) / Double(n)
            return CapabilityPerformanceProfile(
                modelID: first.modelID,
                capability: first.capability,
                sampleCount: n,
                meanNetScore: mean,
                standardError: stdErr,
                revertRate: reverts,
                meetsMinimumSampleThreshold: n >= minimumSamples
            )
        }.sorted { ($0.meanNetScore, $0.sampleCount) > ($1.meanNetScore, $1.sampleCount) }
    }

    public func bestModel(for capability: EngineeringCapabilityKind, minimumSamples: Int = 2) -> String? {
        let profiles = capabilityProfiles(minimumSamples: minimumSamples)
            .filter { $0.capability == capability && $0.meetsMinimumSampleThreshold }
        return profiles.first?.modelID
    }

    private func persistRun(_ run: DurableReconciliationRun) {
        try? storage?.save(run, namespace: "git_reconciliation_runs", id: run.id.uuidString)
    }
}
