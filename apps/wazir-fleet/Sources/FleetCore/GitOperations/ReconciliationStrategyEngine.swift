import Foundation

// MARK: - Reconciliation Strategy Engine (Section 10)

public struct StrategyGenerationResult: Codable, Sendable, Equatable {
    public var orderedCandidateIDs: [String]
    public var hasDependencyCycle: Bool
    public var recommendedStrategy: GitReconciliationStrategyNode
    public var alternatives: [GitReconciliationStrategyNode]
}

public actor ReconciliationStrategyEngine {
    public init() {}

    /// Generates bounded alternative reconciliation strategies (never brute-forcing N! permutations),
    /// resolves dependency ordering with cycle detection, and explains why each strategy was selected or rejected.
    public func generateStrategies(
        targetBranch: String,
        targetRevisionSHA: String,
        candidates: [GitIntegrationCandidateNode],
        conflicts: [GitConflictNode],
        maxAlternatives: Int = 5
    ) -> StrategyGenerationResult {
        let (ordered, hasCycle) = topologicalOrder(candidates: candidates)
        let orderedIDs = ordered.map(\.id)
        let sourceSHAs = ordered.map(\.immutableCommitSHA)
        let allChangedFiles = Array(Set(ordered.flatMap(\.changedFiles))).sorted()

        let hasCriticalBlockers = conflicts.contains { $0.severity == .criticalGate && $0.isConfirmedConflict }
        let hasTextualConflicts = conflicts.contains { $0.layer == .gitTextual && $0.isConfirmedConflict }
        let hasStructuralConflicts = conflicts.contains { $0.layer == .structural && $0.isConfirmedConflict }
        let hasSemanticHypotheses = conflicts.contains { $0.layer == .semantic }

        var strategies: [GitReconciliationStrategyNode] = []

        if hasCycle {
            strategies.append(GitReconciliationStrategyNode(
                kind: .deferStrategy,
                sourceRevisions: sourceSHAs,
                targetRevision: targetRevisionSHA,
                integrationSequence: orderedIDs,
                knownRisks: ["Dependency cycle detected among candidates"],
                dependencies: orderedIDs,
                requiredValidation: ["Resolve cyclic dependency before integration"],
                approvalRequirements: ["human_maintainer"],
                recoveryProcedure: "No mutations applied; break cycle in candidate dependency graph.",
                rationale: "Selected Defer because candidate dependency graph contains a cycle.",
                isRecommended: true,
                riskScore: 0.95
            ))
        } else if hasCriticalBlockers {
            strategies.append(GitReconciliationStrategyNode(
                kind: .reject,
                sourceRevisions: sourceSHAs,
                targetRevision: targetRevisionSHA,
                integrationSequence: orderedIDs,
                excludedChanges: allChangedFiles,
                knownRisks: conflicts.filter { $0.severity == .criticalGate }.map(\.summary),
                requiredValidation: ["Security & migration gate clearance"],
                approvalRequirements: ["security_reviewer", "human_maintainer"],
                recoveryProcedure: "Candidate quarantined prior to target mutation; no revert needed.",
                rationale: "Selected Reject because critical hard-gate violations (security, prompt injection, or conflicting schema migrations) were detected.",
                isRecommended: true,
                riskScore: 0.98
            ))
        }

        // Sequential Merge (preferred when multiple dependent or clean branches exist)
        let seqRisk = hasTextualConflicts ? 0.55 : (hasStructuralConflicts ? 0.45 : 0.12)
        strategies.append(GitReconciliationStrategyNode(
            kind: .sequentialMerge,
            sourceRevisions: sourceSHAs,
            targetRevision: targetRevisionSHA,
            integrationSequence: orderedIDs,
            expectedChanges: allChangedFiles,
            knownRisks: conflicts.map(\.summary),
            dependencies: orderedIDs,
            requiredValidation: ["build", "unit_tests", "regression_check"],
            approvalRequirements: ["independent_reviewer", "human_maintainer"],
            recoveryProcedure: "git revert -m 1 <merge-commit> (source code only; verify external/DB state separately)",
            rationale: hasTextualConflicts
                ? "Sequential merge in dependency order isolates conflict repair per step."
                : "Clean topological order supports deterministic sequential merge into '\(targetBranch)'.",
            isRecommended: !hasCycle && !hasCriticalBlockers && !hasTextualConflicts && !hasSemanticHypotheses,
            riskScore: seqRisk
        ))

        // Selective / Semantic Reconciliation when conflicts or competing implementations exist
        if hasTextualConflicts || hasStructuralConflicts || hasSemanticHypotheses {
            strategies.append(GitReconciliationStrategyNode(
                kind: .semanticReconciliation,
                sourceRevisions: sourceSHAs,
                targetRevision: targetRevisionSHA,
                integrationSequence: orderedIDs,
                expectedChanges: allChangedFiles,
                knownRisks: conflicts.map(\.summary),
                requiredValidation: ["build", "unit_tests", "semantic_equivalence_check"],
                approvalRequirements: ["independent_reviewer", "human_maintainer"],
                recoveryProcedure: "git revert <reconciled-commit>",
                rationale: "Selected Semantic Reconciliation to resolve structural/semantic overlap in an isolated worktree with repair agent assistance.",
                isRecommended: !hasCycle && !hasCriticalBlockers,
                riskScore: 0.35
            ))
        }

        // Selective Merge / Cherry-Pick / Squash / Isolated Rebase / Component Extraction
        strategies.append(GitReconciliationStrategyNode(
            kind: .selectiveMerge,
            sourceRevisions: sourceSHAs,
            targetRevision: targetRevisionSHA,
            integrationSequence: orderedIDs,
            expectedChanges: allChangedFiles.filter { f in !ordered.flatMap(\.excludedFiles).contains(f) },
            excludedChanges: Array(Set(ordered.flatMap(\.excludedFiles))).sorted(),
            knownRisks: ["Excluded files must remain compatible with target"],
            requiredValidation: ["build", "unit_tests"],
            approvalRequirements: ["human_maintainer"],
            recoveryProcedure: "git revert <selective-commit>",
            rationale: "Alternative: include only non-conflicting files and exclude contested changes.",
            isRecommended: false,
            riskScore: 0.28
        ))

        strategies.append(GitReconciliationStrategyNode(
            kind: .cherryPick,
            sourceRevisions: sourceSHAs,
            targetRevision: targetRevisionSHA,
            integrationSequence: orderedIDs,
            expectedChanges: allChangedFiles,
            requiredValidation: ["build", "unit_tests"],
            approvalRequirements: ["human_maintainer"],
            recoveryProcedure: "git revert <cherry-picked-sha>",
            rationale: "Alternative: transplant individual immutable commits cleanly onto '\(targetBranch)'.",
            isRecommended: false,
            riskScore: 0.32
        ))

        strategies.append(GitReconciliationStrategyNode(
            kind: .isolatedRebase,
            sourceRevisions: sourceSHAs,
            targetRevision: targetRevisionSHA,
            integrationSequence: orderedIDs,
            expectedChanges: allChangedFiles,
            requiredValidation: ["build", "unit_tests"],
            approvalRequirements: ["human_maintainer"],
            recoveryProcedure: "Discard disposable rebase worktree; target branch remains untouched.",
            rationale: "Alternative: linearize history in a disposable candidate worktree without rewriting shared branches.",
            isRecommended: false,
            riskScore: 0.38
        ))

        let bounded = Array(strategies.prefix(max(1, maxAlternatives)))
        let recommended = bounded.first(where: { $0.isRecommended }) ?? bounded[0]
        return StrategyGenerationResult(
            orderedCandidateIDs: orderedIDs,
            hasDependencyCycle: hasCycle,
            recommendedStrategy: recommended,
            alternatives: bounded
        )
    }

    /// Kahn's algorithm for deterministic topological ordering + cycle detection.
    private func topologicalOrder(candidates: [GitIntegrationCandidateNode]) -> (ordered: [GitIntegrationCandidateNode], hasCycle: Bool) {
        let byID = Dictionary(candidates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var inDegree: [String: Int] = [:]
        var dependents: [String: [String]] = [:]

        for c in candidates {
            inDegree[c.id] = inDegree[c.id] ?? 0
            for dep in c.dependsOnCandidateIDs where byID[dep] != nil {
                inDegree[c.id, default: 0] += 1
                dependents[dep, default: []].append(c.id)
            }
        }

        var queue = candidates.filter { (inDegree[$0.id] ?? 0) == 0 }.map(\.id).sorted()
        var ordered: [GitIntegrationCandidateNode] = []

        while !queue.isEmpty {
            let current = queue.removeFirst()
            if let node = byID[current] { ordered.append(node) }
            for next in (dependents[current] ?? []).sorted() {
                inDegree[next, default: 0] -= 1
                if inDegree[next] == 0 {
                    queue.append(next)
                    queue.sort()
                }
            }
        }

        if ordered.count != candidates.count {
            let remaining = candidates.filter { c in !ordered.contains(where: { $0.id == c.id }) }
            return (ordered + remaining, true)
        }
        return (ordered, false)
    }
}
