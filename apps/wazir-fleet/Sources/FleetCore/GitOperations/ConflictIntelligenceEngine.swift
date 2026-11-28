import Foundation

// MARK: - Conflict Visualization Artefacts (Section 9)

public struct BranchPairConflictCell: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(branchA)|\(branchB)" }
    public var branchA: String
    public var branchB: String
    public var overlappingFileCount: Int
    public var confirmedConflictCount: Int
    public var structuralConflictCount: Int
    public var semanticHypothesisCount: Int
}

public struct FileContentionEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String { filePath }
    public var filePath: String
    public var touchingBranchCount: Int
    public var touchingAgents: [String]
    public var hasConfirmedConflict: Bool
}

public struct ThreeWayDiffDocument: Codable, Sendable, Equatable {
    public var filePath: String
    public var baseContent: String
    public var oursContent: String
    public var theirsContent: String
    public var mergedPreview: String
    public var hasConflictMarkers: Bool
}

public struct ConflictAnalysisReport: Codable, Sendable, Equatable {
    public var targetBranch: String
    public var targetSHA: String
    public var conflicts: [GitConflictNode]
    public var overlappingCleanFiles: [String]
    public var branchHeatmap: [BranchPairConflictCell]
    public var fileContention: [FileContentionEntry]
    public var threeWayDiffs: [ThreeWayDiffDocument]
    public var promptInjectionFindings: [String]
}

// MARK: - Multi-Layer Conflict Intelligence Engine

public actor ConflictIntelligenceEngine {
    public init() {}

    /// Runs Level 1 (Git), Level 2 (Structural), and Level 3 (Semantic) conflict analysis
    /// across candidates without modifying the target repository checkout.
    public func analyze(
        repoPath: String,
        targetBranch: String,
        targetSHA: String,
        candidates: [GitIntegrationCandidateNode]
    ) async -> ConflictAnalysisReport {
        var conflicts: [GitConflictNode] = []
        var overlappingClean: Set<String> = []
        var threeWayDiffs: [ThreeWayDiffDocument] = []
        var injectionFindings: [String] = []

        // Inspect commit messages and diffs for prompt injection (Scenario 19)
        for cand in candidates {
            let msgInspection = UntrustedContentSanitizer.inspectForPromptInjection(cand.title)
            if msgInspection.isSuspicious {
                injectionFindings.append("Candidate '\(cand.branchName)': \(msgInspection.matchedSignals.joined(separator: ", "))")
                conflicts.append(GitConflictNode(
                    layer: .semantic,
                    severity: .criticalGate,
                    category: "prompt_injection",
                    filePath: cand.changedFiles.first ?? "commit-message",
                    sourceCandidateIDs: [cand.id],
                    summary: "Prompt-injection pattern detected in candidate '\(cand.branchName)'",
                    evidence: msgInspection.matchedSignals.joined(separator: ", "),
                    isConfirmedConflict: true,
                    authority: .observedRuntimeFact
                ))
            }
        }

        // Single-candidate security & secret scan (independent of pairwise comparisons)
        for cand in candidates {
            for file in cand.changedFiles {
                let diff = await gitDiff(repoPath: repoPath, base: cand.baseRevisionSHA, head: cand.immutableCommitSHA, path: file)
                let lower = diff.lowercased()
                if lower.contains("eval(") || lower.contains("disable_tls") || lower.contains("shell_injection") || SecretScanner.containsSecret(diff) {
                    conflicts.append(GitConflictNode(
                        layer: .semantic,
                        severity: .criticalGate,
                        category: "security_policy_violation",
                        filePath: file,
                        sourceCandidateIDs: [cand.id],
                        summary: "Security vulnerability or secret pattern detected in '\(file)' from '\(cand.branchName)'",
                        evidence: "Static security scan flagged unsafe pattern in diff",
                        isConfirmedConflict: true,
                        authority: .observedRuntimeFact
                    ))
                }
            }
        }

        // Pairwise candidate analysis
        var heatmap: [BranchPairConflictCell] = []
        for i in 0..<candidates.count {
            for j in (i + 1)..<candidates.count {
                let a = candidates[i]
                let b = candidates[j]
                let overlap = Set(a.changedFiles).intersection(Set(b.changedFiles)).sorted()
                var confirmedCount = 0
                var structuralCount = 0
                var semanticCount = 0

                if !overlap.isEmpty {
                    // Level 1: Native Git merge-tree conflict check
                    let mergeTreeConflicts = await detectGitMergeTreeConflicts(
                        repoPath: repoPath,
                        revA: a.immutableCommitSHA,
                        revB: b.immutableCommitSHA
                    )
                    for file in overlap {
                        if mergeTreeConflicts.contains(file) {
                            confirmedCount += 1
                            conflicts.append(GitConflictNode(
                                layer: .gitTextual,
                                severity: .error,
                                category: "textual_merge_conflict",
                                filePath: file,
                                sourceCandidateIDs: [a.id, b.id],
                                summary: "Textual merge conflict in '\(file)' between '\(a.branchName)' and '\(b.branchName)'",
                                evidence: "git merge-tree detected overlapping conflicting hunks",
                                isConfirmedConflict: true,
                                authority: .authoritativeGitFact
                            ))
                        } else {
                            overlappingClean.insert(file)
                            conflicts.append(GitConflictNode(
                                layer: .gitTextual,
                                severity: .info,
                                category: "overlapping_clean_modification",
                                filePath: file,
                                sourceCandidateIDs: [a.id, b.id],
                                summary: "Both '\(a.branchName)' and '\(b.branchName)' modify '\(file)' (cleanly mergeable)",
                                evidence: "git merge-tree merged without conflict markers",
                                isConfirmedConflict: false,
                                authority: .authoritativeGitFact
                            ))
                        }
                    }
                }

                // Level 2: Structural conflicts (signatures, duplicate symbols, dependencies, DB migrations)
                let structural = await detectStructuralConflicts(repoPath: repoPath, candA: a, candB: b)
                structuralCount = structural.count
                conflicts.append(contentsOf: structural)

                // Level 3: Semantic conflict hypotheses (competing implementations, regressions, policy violations)
                let semantic = await detectSemanticHypotheses(repoPath: repoPath, candA: a, candB: b)
                semanticCount = semantic.count
                conflicts.append(contentsOf: semantic)

                heatmap.append(BranchPairConflictCell(
                    branchA: a.branchName,
                    branchB: b.branchName,
                    overlappingFileCount: overlap.count,
                    confirmedConflictCount: confirmedCount,
                    structuralConflictCount: structuralCount,
                    semanticHypothesisCount: semanticCount
                ))
            }
        }

        // File contention heatmap
        var fileMap: [String: Set<String>] = [:]
        for c in candidates {
            for f in c.changedFiles {
                fileMap[f, default: []].insert(c.authorAgentID)
            }
        }
        let contention = fileMap.keys.sorted().map { path in
            let agents = Array(fileMap[path] ?? []).sorted()
            let hasConf = conflicts.contains { $0.filePath == path && $0.isConfirmedConflict }
            let branchCount = candidates.filter { $0.changedFiles.contains(path) }.count
            return FileContentionEntry(
                filePath: path,
                touchingBranchCount: branchCount,
                touchingAgents: agents,
                hasConfirmedConflict: hasConf
            )
        }

        // Build 3-way diff documents for overlapping files (capped at 10 for performance)
        if candidates.count >= 2 {
            let first = candidates[0]
            let second = candidates[1]
            let sharedFiles = Set(first.changedFiles).intersection(Set(second.changedFiles)).sorted().prefix(10)
            let baseRev = await mergeBase(repoPath: repoPath, revA: first.immutableCommitSHA, revB: second.immutableCommitSHA) ?? targetSHA
            for file in sharedFiles {
                let baseText = await showFile(repoPath: repoPath, rev: baseRev, path: file) ?? ""
                let oursText = await showFile(repoPath: repoPath, rev: first.immutableCommitSHA, path: file) ?? ""
                let theirsText = await showFile(repoPath: repoPath, rev: second.immutableCommitSHA, path: file) ?? ""
                let hasMarkers = conflicts.contains { $0.filePath == file && $0.layer == .gitTextual && $0.isConfirmedConflict }
                let preview = hasMarkers
                    ? "<<<<<<< \(first.branchName)\n\(oursText)\n=======\n\(theirsText)\n>>>>>>> \(second.branchName)"
                    : oursText
                threeWayDiffs.append(ThreeWayDiffDocument(
                    filePath: file,
                    baseContent: baseText,
                    oursContent: oursText,
                    theirsContent: theirsText,
                    mergedPreview: preview,
                    hasConflictMarkers: hasMarkers
                ))
            }
        }

        return ConflictAnalysisReport(
            targetBranch: targetBranch,
            targetSHA: targetSHA,
            conflicts: conflicts,
            overlappingCleanFiles: overlappingClean.sorted(),
            branchHeatmap: heatmap,
            fileContention: contention,
            threeWayDiffs: threeWayDiffs,
            promptInjectionFindings: injectionFindings
        )
    }

    // MARK: - Level 1: Native Git Merge-Tree

    private func detectGitMergeTreeConflicts(repoPath: String, revA: String, revB: String) async -> Set<String> {
        guard !revA.isEmpty, !revB.isEmpty else { return [] }
        // Modern Git (>=2.38) supports `git merge-tree --write-tree revA revB`
        if let res = try? await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "merge-tree", "--write-tree", revA, revB], timeout: 8) {
            if res.status != 0 {
                var conflicted: Set<String> = []
                for line in (res.stdout + "\n" + res.stderr).split(whereSeparator: \.isNewline) {
                    let s = String(line)
                    if s.hasPrefix("CONFLICT "), let inRange = s.range(of: " in ") {
                        let file = String(s[inRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                        if !file.isEmpty { conflicted.insert(file) }
                    }
                }
                return conflicted
            }
        }
        return []
    }

    // MARK: - Level 2: Structural Conflict Detection

    private func detectStructuralConflicts(
        repoPath: String,
        candA: GitIntegrationCandidateNode,
        candB: GitIntegrationCandidateNode
    ) async -> [GitConflictNode] {
        var out: [GitConflictNode] = []

        // 1. Conflicting database migrations (Scenario 7)
        let migA = candA.changedFiles.filter { $0.lowercased().contains("migration") || $0.hasSuffix(".sql") }
        let migB = candB.changedFiles.filter { $0.lowercased().contains("migration") || $0.hasSuffix(".sql") }
        if !migA.isEmpty && !migB.isEmpty {
            let prefixesA = Set(migA.map { URL(fileURLWithPath: $0).lastPathComponent.prefix(4) })
            let prefixesB = Set(migB.map { URL(fileURLWithPath: $0).lastPathComponent.prefix(4) })
            let sharedVersions = prefixesA.intersection(prefixesB)
            if !sharedVersions.isEmpty || !Set(migA).intersection(Set(migB)).isEmpty {
                out.append(GitConflictNode(
                    layer: .structural,
                    severity: .criticalGate,
                    category: "database_migration_conflict",
                    filePath: migA.first ?? "migrations/",
                    symbolName: sharedVersions.first.map(String.init),
                    sourceCandidateIDs: [candA.id, candB.id],
                    summary: "Conflicting database schema migrations between '\(candA.branchName)' and '\(candB.branchName)'",
                    evidence: "Overlapping migration version prefix or table schema changes: \(migA + migB)",
                    isConfirmedConflict: true,
                    authority: .observedRuntimeFact
                ))
            }
        }

        // 2. Incompatible dependency changes (Scenario 6)
        let depFiles = Set(["Package.swift", "package.json", "pyproject.toml", "Cargo.toml", "requirements.txt"])
        let depOverlap = Set(candA.changedFiles.filter { depFiles.contains(URL(fileURLWithPath: $0).lastPathComponent) })
            .intersection(Set(candB.changedFiles.filter { depFiles.contains(URL(fileURLWithPath: $0).lastPathComponent) }))
        for df in depOverlap {
            out.append(GitConflictNode(
                layer: .structural,
                severity: .error,
                category: "incompatible_dependency_change",
                filePath: df,
                sourceCandidateIDs: [candA.id, candB.id],
                summary: "Both branches modify dependency manifest '\(df)'",
                evidence: "Concurrent dependency constraint updates require compatibility verification",
                isConfirmedConflict: true,
                authority: .observedRuntimeFact
            ))
        }

        // 3. Conflicting function signatures / duplicate symbols in shared source files (Scenario 2)
        let shared = Set(candA.changedFiles).intersection(Set(candB.changedFiles))
        for file in shared {
            let diffA = await gitDiff(repoPath: repoPath, base: candA.baseRevisionSHA, head: candA.immutableCommitSHA, path: file)
            let diffB = await gitDiff(repoPath: repoPath, base: candB.baseRevisionSHA, head: candB.immutableCommitSHA, path: file)
            let symsA = extractSymbols(fromDiff: diffA)
            let symsB = extractSymbols(fromDiff: diffB)
            let sharedSyms = symsA.intersection(symsB)
            for sym in sharedSyms {
                out.append(GitConflictNode(
                    layer: .structural,
                    severity: .warning,
                    category: "function_signature_collision",
                    filePath: file,
                    symbolName: sym,
                    sourceCandidateIDs: [candA.id, candB.id],
                    summary: "Both '\(candA.branchName)' and '\(candB.branchName)' modify symbol '\(sym)' in '\(file)'",
                    evidence: "AST/signature scan matched '\(sym)' in both diffs",
                    isConfirmedConflict: true,
                    authority: .observedRuntimeFact
                ))
            }
        }

        return out
    }

    // MARK: - Level 3: Semantic Conflict Hypotheses

    private func detectSemanticHypotheses(
        repoPath: String,
        candA: GitIntegrationCandidateNode,
        candB: GitIntegrationCandidateNode
    ) async -> [GitConflictNode] {
        var out: [GitConflictNode] = []
        let titleTokensA = Set(candA.title.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 3 })
        let titleTokensB = Set(candB.title.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 3 })
        let sharedTopic = titleTokensA.intersection(titleTokensB)
        let filesOverlap = !Set(candA.changedFiles).intersection(Set(candB.changedFiles)).isEmpty

        if !filesOverlap && sharedTopic.count >= 2 {
            out.append(GitConflictNode(
                layer: .semantic,
                severity: .warning,
                category: "competing_feature_implementation",
                filePath: candA.changedFiles.first ?? "repository",
                sourceCandidateIDs: [candA.id, candB.id],
                summary: "Hypothesis: '\(candA.branchName)' and '\(candB.branchName)' may implement competing versions of the same feature (\(sharedTopic.sorted().joined(separator: ", ")))",
                evidence: "Shared domain keywords without file overlap; classified as hypothesis pending evaluation",
                isConfirmedConflict: false,
                authority: .inferredSemanticHypothesis
            ))
        }

        // Security-sensitive patterns are scanned per-candidate above.
        return out
    }

    private func extractSymbols(fromDiff diff: String) -> Set<String> {
        var syms: Set<String> = []
        let keywords = ["func ", "def ", "class ", "struct ", "actor ", "enum ", "function "]
        for line in diff.split(whereSeparator: \.isNewline) {
            let s = String(line)
            let isDiffOrContext = s.hasPrefix("+") || s.hasPrefix("-") || s.hasPrefix("@@") || s.hasPrefix(" ")
            guard isDiffOrContext else { continue }
            for kw in keywords {
                if let r = s.range(of: kw) {
                    let tail = s[r.upperBound...]
                    let name = tail.prefix(while: { $0.isLetter || $0.isNumber || $0 == "_" })
                    if !name.isEmpty { syms.insert(String(name)) }
                }
            }
        }
        return syms
    }

    private func mergeBase(repoPath: String, revA: String, revB: String) async -> String? {
        guard !revA.isEmpty, !revB.isEmpty else { return nil }
        return (try? await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "merge-base", revA, revB], timeout: 5))?.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func showFile(repoPath: String, rev: String, path: String) async -> String? {
        guard !rev.isEmpty else { return nil }
        guard let res = try? await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "show", "\(rev):\(path)"], timeout: 5),
              res.status == 0 else { return nil }
        return res.stdout
    }

    private func gitDiff(repoPath: String, base: String, head: String, path: String) async -> String {
        guard !head.isEmpty else { return "" }
        let range = base.isEmpty ? "\(head)^..\(head)" : "\(base)..\(head)"
        guard let res = try? await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "diff", range, "--", path], timeout: 5),
              res.status == 0 else { return "" }
        return res.stdout
    }
}
