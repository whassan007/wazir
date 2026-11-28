import Foundation

// MARK: - Topology Layout & Graph Models (Sections 5, 6, 7)

public enum TopologyLayoutMode: String, Codable, Sendable, CaseIterable, Hashable {
    case hierarchicalTree = "Hierarchical Tree"
    case directedAcyclicGraph = "Directed Acyclic Graph"
    case repositoryRelationshipGraph = "Repository Relationship"
    case machineToRepositoryGraph = "Machine-to-Repository"
    case componentDependencyGraph = "Component Dependency"
}

public struct TopologyGraphNode: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var kind: GitOntologyEntityKind
    public var label: String
    public var subtitle: String
    public var repoID: String
    public var syncState: RepositorySyncState
    public var machineID: String?
    public var agentID: String?
    public var modelID: String?
    public var isProtected: Bool
    public var authority: FactAuthorityLevel

    public init(
        id: String,
        kind: GitOntologyEntityKind,
        label: String,
        subtitle: String,
        repoID: String,
        syncState: RepositorySyncState = .synchronized,
        machineID: String? = nil,
        agentID: String? = nil,
        modelID: String? = nil,
        isProtected: Bool = false,
        authority: FactAuthorityLevel = .authoritativeGitFact
    ) {
        self.id = id
        self.kind = kind
        self.label = label
        self.subtitle = subtitle
        self.repoID = repoID
        self.syncState = syncState
        self.machineID = machineID
        self.agentID = agentID
        self.modelID = modelID
        self.isProtected = isProtected
        self.authority = authority
    }
}

public struct TopologyGraphEdge: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { "\(sourceID)->\(targetID):\(relationship.rawValue)" }
    public var sourceID: String
    public var targetID: String
    public var relationship: GitOntologyRelationshipKind
    public var isProposed: Bool
    public var authority: FactAuthorityLevel
    public var label: String

    public init(
        sourceID: String,
        targetID: String,
        relationship: GitOntologyRelationshipKind,
        isProposed: Bool = false,
        authority: FactAuthorityLevel = .authoritativeGitFact,
        label: String? = nil
    ) {
        self.sourceID = sourceID
        self.targetID = targetID
        self.relationship = relationship
        self.isProposed = isProposed
        self.authority = authority
        self.label = label ?? relationship.rawValue
    }
}

public struct RepositoryTopologySnapshot: Codable, Sendable, Equatable {
    public var layout: TopologyLayoutMode
    public var nodes: [TopologyGraphNode]
    public var edges: [TopologyGraphEdge]
    public var generatedAt: Date

    public init(layout: TopologyLayoutMode, nodes: [TopologyGraphNode], edges: [TopologyGraphEdge], generatedAt: Date = Date()) {
        self.layout = layout
        self.nodes = nodes
        self.edges = edges
        self.generatedAt = generatedAt
    }
}

public struct SubtreeSyncPreview: Codable, Sendable, Equatable {
    public var subtreeID: String
    public var direction: String
    public var upstreamURL: String
    public var upstreamRef: String
    public var prefixPath: String
    public var candidateFiles: [String]
    public var excludedDownstreamFiles: [String]
    public var commands: [String]
    public var summary: String
}

public struct WorkspaceDiscoveryResult: Codable, Sendable, Equatable {
    public var repositories: [GitRepositoryNode]
    public var branches: [GitBranchNode]
    public var worktrees: [GitWorktreeNode]
    public var subtrees: [GitSubtreeNode]
    public var submodules: [GitSubmoduleNode]
    public var discoveredAt: Date
}

public struct QuickGitOperationResult: Codable, Sendable, Equatable {
    public var succeeded: Bool
    public var commitSHA: String?
    public var committedFiles: [String]
    public var mergedBranches: [String]
    public var skippedBranches: [String]
    public var pushed: Bool
    public var summary: String
}

// MARK: - Git Discovery & Topology Engine

public actor GitDiscoveryAndTopologyEngine {
    public init() {}

    /// Discovers all real Git repositories under `workspaceRoot` (and optional explicit repo paths)
    /// without mutating any repository or inferring subtrees solely from directory names.
    public func discoverWorkspace(rootPath: String, extraRepoPaths: [String] = []) async -> WorkspaceDiscoveryResult {
        var candidatePaths: [String] = []
        let fm = FileManager.default
        if let entries = try? fm.contentsOfDirectory(atPath: rootPath) {
            for entry in entries.sorted() {
                if entry.hasPrefix(".") { continue }
                let full = URL(fileURLWithPath: rootPath).appendingPathComponent(entry).path
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue {
                    if fm.fileExists(atPath: URL(fileURLWithPath: full).appendingPathComponent(".git").path) {
                        candidatePaths.append(full)
                    }
                }
            }
        }
        for extra in extraRepoPaths where !candidatePaths.contains(extra) {
            if fm.fileExists(atPath: URL(fileURLWithPath: extra).appendingPathComponent(".git").path) {
                candidatePaths.append(extra)
            }
        }

        var repos: [GitRepositoryNode] = []
        var allBranches: [GitBranchNode] = []
        var allWorktrees: [GitWorktreeNode] = []
        var allSubtrees: [GitSubtreeNode] = []
        var allSubmodules: [GitSubmoduleNode] = []

        for path in candidatePaths {
            if let inspected = await inspectRepository(at: path) {
                repos.append(inspected.repo)
                allBranches.append(contentsOf: inspected.branches)
                allWorktrees.append(contentsOf: inspected.worktrees)
                allSubtrees.append(contentsOf: inspected.subtrees)
                allSubmodules.append(contentsOf: inspected.submodules)
            }
        }

        // Cross-reference canonical upstreams vs downstream/forks based on remote URLs and root SHAs.
        let rootSHAsByOrigin = Dictionary(grouping: repos, by: { $0.remotes.first?.fetchURL ?? $0.id })
        for idx in repos.indices {
            let url = repos[idx].remotes.first?.fetchURL ?? ""
            if repos[idx].name.lowercased() == "fleet" {
                repos[idx].classification = .canonicalUpstream
            } else if allSubtrees.contains(where: { $0.repoID == repos[idx].id }) {
                repos[idx].classification = .downstream
            } else if let group = rootSHAsByOrigin[url], group.count > 1, repos[idx].path != group.first?.path {
                repos[idx].classification = .fork
            }
        }

        return WorkspaceDiscoveryResult(
            repositories: repos,
            branches: allBranches,
            worktrees: allWorktrees,
            subtrees: allSubtrees,
            submodules: allSubmodules,
            discoveredAt: Date()
        )
    }

    public func inspectRepository(at repoPath: String) async -> (
        repo: GitRepositoryNode,
        branches: [GitBranchNode],
        worktrees: [GitWorktreeNode],
        subtrees: [GitSubtreeNode],
        submodules: [GitSubmoduleNode]
    )? {
        guard FileManager.default.fileExists(atPath: URL(fileURLWithPath: repoPath).appendingPathComponent(".git").path) else {
            return nil
        }

        let name = URL(fileURLWithPath: repoPath).lastPathComponent
        let repoID = name.lowercased().replacingOccurrences(of: " ", with: "-")

        let currentBranch = (await gitCapture(repoPath, ["rev-parse", "--abbrev-ref", "HEAD"]))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "HEAD"
        let headSHA = (await gitCapture(repoPath, ["rev-parse", "HEAD"]))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rootSHA = (await gitCapture(repoPath, ["rev-list", "--max-parents=0", "HEAD"]))?
            .split(whereSeparator: \.isNewline).first.map(String.init)

        // Remotes
        var remotes: [GitRemoteNode] = []
        if let remOut = await gitCapture(repoPath, ["remote", "-v"]) {
            var seen: Set<String> = []
            for line in remOut.split(whereSeparator: \.isNewline) {
                let cols = line.split(whereSeparator: \.isWhitespace).map(String.init)
                if cols.count >= 2, !seen.contains(cols[0]) {
                    seen.insert(cols[0])
                    remotes.append(GitRemoteNode(
                        repoID: repoID,
                        name: cols[0],
                        fetchURL: cols[1],
                        isUpstream: cols[0] == "upstream" || cols[0] == "origin"
                    ))
                }
            }
        }

        // Dirty files in main checkout
        let dirtyFiles = await dirtyStatusFiles(at: repoPath)

        // Branches
        var branches: [GitBranchNode] = []
        if let brOut = await gitCapture(repoPath, ["for-each-ref", "--format=%(refname:short)|%(refname)|%(HEAD)|%(objectname)|%(upstream:short)|%(committerdate:unix)", "refs/heads/"]) {
            let now = Date()
            for line in brOut.split(whereSeparator: \.isNewline) {
                let parts = line.split(separator: "|", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
                guard parts.count >= 4, !parts[0].isEmpty else { continue }
                let bName = parts[0]
                let fullRef = parts[1]
                let isCur = parts[2].trimmingCharacters(in: .whitespaces) == "*"
                let sha = parts[3]
                let upstream = parts.count > 4 && !parts[4].isEmpty ? parts[4] : nil
                let date = parts.count > 5 ? Double(parts[5]).map { Date(timeIntervalSince1970: $0) } : nil
                let isStale = date.map { now.timeIntervalSince($0) > 60 * 60 * 24 * 30 } ?? false
                let isProtected = bName == "main" || bName == "master" || bName.hasPrefix("release/")
                var ahead = 0, behind = 0
                if let up = upstream, let lr = await gitCapture(repoPath, ["rev-list", "--left-right", "--count", "\(bName)...\(up)"]) {
                    let nums = lr.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
                    if nums.count == 2 { ahead = nums[0]; behind = nums[1] }
                }
                branches.append(GitBranchNode(
                    repoID: repoID,
                    name: bName,
                    fullRef: fullRef,
                    commitSHA: sha,
                    upstreamRef: upstream,
                    aheadCount: ahead,
                    behindCount: behind,
                    isCurrent: isCur,
                    isProtected: isProtected,
                    isStale: isStale,
                    lastCommitDate: date
                ))
            }
        }

        // Worktrees
        var worktrees: [GitWorktreeNode] = []
        if let wtOut = await gitCapture(repoPath, ["worktree", "list", "--porcelain"]) {
            let blocks = wtOut.components(separatedBy: "\n\n")
            for (idx, block) in blocks.enumerated() {
                var wtPath = ""
                var wtSHA = ""
                var wtBranch = "detached"
                var prunable = false
                for line in block.split(whereSeparator: \.isNewline) {
                    let s = String(line)
                    if s.hasPrefix("worktree ") { wtPath = String(s.dropFirst("worktree ".count)) }
                    else if s.hasPrefix("HEAD ") { wtSHA = String(s.dropFirst("HEAD ".count)) }
                    else if s.hasPrefix("branch ") { wtBranch = String(s.dropFirst("branch refs/heads/".count)) }
                    else if s.hasPrefix("prunable") { prunable = true }
                }
                guard !wtPath.isEmpty else { continue }
                let wtDirty = FileManager.default.fileExists(atPath: wtPath) ? await dirtyStatusFiles(at: wtPath) : []
                worktrees.append(GitWorktreeNode(
                    repoID: repoID,
                    path: wtPath,
                    branchName: wtBranch,
                    headSHA: wtSHA,
                    isMainWorktree: idx == 0,
                    isPrunable: prunable,
                    isDirty: !wtDirty.isEmpty,
                    dirtyFiles: wtDirty,
                    isHumanActive: !wtDirty.isEmpty
                ))
            }
        }

        // Authoritative Subtree Detection: git-subtree-dir trailers OR UPSTREAM_SYNC.json manifests
        var subtrees: [GitSubtreeNode] = []
        if let subOut = await gitCapture(repoPath, ["log", "--grep=git-subtree-dir:", "--format=%H|%B---END---", "-n", "10"]) {
            var seenPrefixes: Set<String> = []
            for entry in subOut.components(separatedBy: "---END---") {
                let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let lines = trimmed.split(whereSeparator: \.isNewline).map(String.init)
                let commitSHA = lines.first?.split(separator: "|").first.map(String.init) ?? headSHA
                var dir: String?
                var splitSHA: String?
                for l in lines {
                    if let r = l.range(of: "git-subtree-dir:") {
                        dir = String(l[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                    }
                    if let r = l.range(of: "git-subtree-split:") {
                        splitSHA = String(l[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                    }
                }
                if let dir, !dir.isEmpty, seenPrefixes.insert(dir).inserted {
                    let isSquashed = trimmed.lowercased().contains("squashed")
                    let localMods = dirtyFiles.filter { $0.hasPrefix(dir + "/") }
                    let syncState: RepositorySyncState = isSquashed
                        ? .squashedSubtree(lastSyncSHA: splitSHA ?? commitSHA)
                        : .synchronized
                    subtrees.append(GitSubtreeNode(
                        repoID: repoID,
                        repoPath: repoPath,
                        prefixPath: dir,
                        componentOwner: "fleet-core",
                        mechanism: .gitSubtree,
                        currentRevisionSHA: commitSHA,
                        upstreamRepoURL: "https://github.com/whassan007/Fleet.git",
                        upstreamRef: "main",
                        lastSynchronizedSHA: splitSHA ?? commitSHA,
                        isSquashedHistory: isSquashed,
                        localModificationFiles: localMods,
                        divergenceStatus: syncState,
                        pendingChangesCount: localMods.count,
                        validationStatus: .inconclusive,
                        authority: .authoritativeGitFact
                    ))
                }
            }
        }

        // Also check UPSTREAM_SYNC.json manifests (e.g., Wazir/apps/wazir-fleet/UPSTREAM_SYNC.json)
        let syncManifestCandidates = [
            URL(fileURLWithPath: repoPath).appendingPathComponent("apps/wazir-fleet/UPSTREAM_SYNC.json"),
            URL(fileURLWithPath: repoPath).appendingPathComponent("UPSTREAM_SYNC.json"),
        ]
        for manifestURL in syncManifestCandidates where FileManager.default.fileExists(atPath: manifestURL.path) {
            if let data = try? Data(contentsOf: manifestURL),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let commit = obj["commit"] as? String ?? headSHA
                let branch = obj["branch"] as? String ?? "main"
                let upstream = obj["upstreamPath"] as? String ?? "https://github.com/whassan007/Fleet.git"
                let relDir = manifestURL.deletingLastPathComponent().path.replacingOccurrences(of: repoPath + "/", with: "")
                let prefix = relDir == repoPath ? "." : relDir
                if !subtrees.contains(where: { $0.prefixPath == prefix }) {
                    subtrees.append(GitSubtreeNode(
                        repoID: repoID,
                        repoPath: repoPath,
                        prefixPath: prefix,
                        componentOwner: "downstream-sync",
                        mechanism: .upstreamSyncManifest,
                        currentRevisionSHA: commit,
                        upstreamRepoURL: upstream,
                        upstreamRef: branch,
                        lastSynchronizedSHA: commit,
                        isSquashedHistory: true,
                        localModificationFiles: dirtyFiles.filter { $0.hasPrefix(prefix) },
                        divergenceStatus: .squashedSubtree(lastSyncSHA: commit),
                        pendingChangesCount: 0,
                        validationStatus: .passed,
                        authority: .observedRuntimeFact
                    ))
                }
            }
        }

        // Submodules
        var submodules: [GitSubmoduleNode] = []
        let gitmodulesURL = URL(fileURLWithPath: repoPath).appendingPathComponent(".gitmodules")
        if FileManager.default.fileExists(atPath: gitmodulesURL.path),
           let smOut = await gitCapture(repoPath, ["submodule", "status"]) {
            for line in smOut.split(whereSeparator: \.isNewline) {
                let trimmed = String(line).trimmingCharacters(in: .whitespaces)
                let cols = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
                if cols.count >= 2 {
                    let sha = cols[0].trimmingCharacters(in: CharacterSet(charactersIn: "+-U"))
                    let smPath = cols[1]
                    submodules.append(GitSubmoduleNode(
                        repoID: repoID,
                        name: URL(fileURLWithPath: smPath).lastPathComponent,
                        path: smPath,
                        url: "",
                        pinnedSHA: sha,
                        initialized: !cols[0].hasPrefix("-")
                    ))
                }
            }
        }

        let currentBranchNode = branches.first(where: { $0.isCurrent })
        let repoSync: RepositorySyncState = {
            guard let b = currentBranchNode else { return .synchronized }
            if b.aheadCount > 0 && b.behindCount > 0 { return .diverged(ahead: b.aheadCount, behind: b.behindCount) }
            if b.aheadCount > 0 { return .ahead(b.aheadCount) }
            if b.behindCount > 0 { return .behind(b.behindCount) }
            return .synchronized
        }()

        let repoNode = GitRepositoryNode(
            id: repoID,
            name: name,
            path: repoPath,
            classification: .independent,
            defaultBranch: branches.contains(where: { $0.name == "main" }) ? "main" : currentBranch,
            currentBranch: currentBranch,
            headSHA: headSHA,
            rootCommitSHA: rootSHA,
            remotes: remotes,
            isProtected: currentBranch == "main" || currentBranch == "master",
            machineID: "macbook",
            syncState: repoSync,
            dirtyFileCount: dirtyFiles.count,
            authority: .authoritativeGitFact
        )

        return (repoNode, branches, worktrees, subtrees, submodules)
    }

    /// Paginated commit DAG loader (Section 6): never loads entire repo history at once.
    public func loadCommitDAG(
        repoPath: String,
        repoID: String,
        limit: Int = 80,
        skip: Int = 0,
        branchFilter: String? = nil
    ) async -> [GitCommitNode] {
        var args = [
            "log",
            "--topo-order",
            "--max-count=\(max(1, limit))",
            "--skip=\(max(0, skip))",
            "--format=%H|%P|%an|%ae|%at|%D|%s"
        ]
        if let branchFilter, !branchFilter.isEmpty {
            args.append(branchFilter)
        } else {
            args.append("--all")
        }

        guard let out = await gitCapture(repoPath, args) else { return [] }
        var nodes: [GitCommitNode] = []
        for line in out.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "|", maxSplits: 6, omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 7 else { continue }
            let sha = parts[0]
            let parents = parts[1].split(whereSeparator: \.isWhitespace).map(String.init)
            let author = parts[2]
            let email = parts[3]
            let ts = Double(parts[4]).map { Date(timeIntervalSince1970: $0) } ?? Date()
            let refsRaw = parts[5]
            let subject = parts[6]

            var branchRefs: [String] = []
            var tags: [String] = []
            for r in refsRaw.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !r.isEmpty {
                if r.hasPrefix("tag: ") {
                    tags.append(String(r.dropFirst(5)))
                } else {
                    branchRefs.append(r.replacingOccurrences(of: "HEAD -> ", with: ""))
                }
            }

            let isRevert = subject.lowercased().hasPrefix("revert \"") || subject.lowercased().hasPrefix("revert:")
            nodes.append(GitCommitNode(
                repoID: repoID,
                sha: sha,
                parentSHAs: parents,
                authorName: author,
                authorEmail: email,
                timestamp: ts,
                subject: subject,
                branchRefs: branchRefs,
                tags: tags,
                isMergeCommit: parents.count > 1,
                isRevert: isRevert
            ))
        }
        return nodes
    }

    /// Computes common ancestor SHA between two revisions.
    public func mergeBase(repoPath: String, revA: String, revB: String) async -> String? {
        await gitCapture(repoPath, ["merge-base", revA, revB])?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Builds a topology graph snapshot in any of the 5 required layouts (Section 5).
    public func buildTopology(
        layout: TopologyLayoutMode,
        discovery: WorkspaceDiscoveryResult,
        proposedEdges: [TopologyGraphEdge] = []
    ) -> RepositoryTopologySnapshot {
        var nodes: [TopologyGraphNode] = []
        var edges: [TopologyGraphEdge] = []

        for repo in discovery.repositories {
            nodes.append(TopologyGraphNode(
                id: "repo:\(repo.id)",
                kind: .repository,
                label: repo.name,
                subtitle: "\(repo.classification.rawValue) · \(repo.currentBranch)",
                repoID: repo.id,
                syncState: repo.syncState,
                machineID: repo.machineID,
                isProtected: repo.isProtected,
                authority: repo.authority
            ))
        }

        if layout == .machineToRepositoryGraph {
            let machineIDs = Set(discovery.repositories.map(\.machineID) + discovery.worktrees.map(\.machineID))
            for m in machineIDs.sorted() {
                nodes.append(TopologyGraphNode(
                    id: "machine:\(m)",
                    kind: .machine,
                    label: m,
                    subtitle: "Compute Host",
                    repoID: "fleet",
                    machineID: m,
                    authority: .observedRuntimeFact
                ))
            }
            for repo in discovery.repositories {
                edges.append(TopologyGraphEdge(
                    sourceID: "machine:\(repo.machineID)",
                    targetID: "repo:\(repo.id)",
                    relationship: .executedOn,
                    authority: .observedRuntimeFact
                ))
            }
        }

        for wt in discovery.worktrees where !wt.isMainWorktree {
            let wtID = "wt:\(wt.path)"
            nodes.append(TopologyGraphNode(
                id: wtID,
                kind: .worktree,
                label: URL(fileURLWithPath: wt.path).lastPathComponent,
                subtitle: wt.branchName + (wt.isDirty ? " (dirty)" : ""),
                repoID: wt.repoID,
                syncState: wt.isDirty ? .diverged(ahead: wt.dirtyFiles.count, behind: 0) : .synchronized,
                machineID: wt.machineID,
                authority: .authoritativeGitFact
            ))
            edges.append(TopologyGraphEdge(
                sourceID: "repo:\(wt.repoID)",
                targetID: wtID,
                relationship: .contains,
                authority: .authoritativeGitFact
            ))
        }

        for sub in discovery.subtrees {
            let subID = "subtree:\(sub.id)"
            nodes.append(TopologyGraphNode(
                id: subID,
                kind: .subtree,
                label: sub.prefixPath,
                subtitle: sub.mechanism.rawValue,
                repoID: sub.repoID,
                syncState: sub.divergenceStatus,
                authority: sub.authority
            ))
            edges.append(TopologyGraphEdge(
                sourceID: "repo:\(sub.repoID)",
                targetID: subID,
                relationship: .contains,
                authority: sub.authority
            ))
            if sub.upstreamRepoURL.lowercased().contains("fleet"),
               discovery.repositories.contains(where: { $0.id == "fleet" }) {
                edges.append(TopologyGraphEdge(
                    sourceID: "repo:fleet",
                    targetID: subID,
                    relationship: .tracks,
                    authority: sub.authority
                ))
            }
        }

        edges.append(contentsOf: proposedEdges)
        return RepositoryTopologySnapshot(layout: layout, nodes: nodes, edges: edges)
    }

    /// Previews bidirectional subtree pull/push or extracts an isolated reusable upstream patch (Section 7).
    public func previewSubtreeSynchronization(
        subtree: GitSubtreeNode,
        direction: String,
        changedFilesInPrefix: [String],
        downstreamSpecificMarkers: [String] = ["lorecraft", "90nf", "miraverse"]
    ) -> SubtreeSyncPreview {
        let genericFiles = changedFilesInPrefix.filter { path in
            let lower = path.lowercased()
            return !downstreamSpecificMarkers.contains { lower.contains($0) }
        }
        let excludedFiles = changedFilesInPrefix.filter { !genericFiles.contains($0) }

        let cmds: [String]
        if direction == "pull" {
            cmds = [
                "git subtree pull --prefix=\(subtree.prefixPath) \(subtree.upstreamRepoURL) \(subtree.upstreamRef) --squash"
            ]
        } else {
            cmds = [
                "git subtree split --prefix=\(subtree.prefixPath) -b promote/\(subtree.repoID)-to-core",
                "git format-patch -1 promote/\(subtree.repoID)-to-core -- \(genericFiles.joined(separator: " "))"
            ]
        }

        return SubtreeSyncPreview(
            subtreeID: subtree.id,
            direction: direction,
            upstreamURL: subtree.upstreamRepoURL,
            upstreamRef: subtree.upstreamRef,
            prefixPath: subtree.prefixPath,
            candidateFiles: genericFiles,
            excludedDownstreamFiles: excludedFiles,
            commands: cmds,
            summary: "\(direction.capitalized) preview for '\(subtree.prefixPath)': \(genericFiles.count) reusable file(s), \(excludedFiles.count) downstream-specific file(s) excluded."
        )
    }

    // MARK: - Quick Commit & Merge All (Simplified Git Operations)

    public func workingTreeChangedFiles(repoPath: String, excludedFiles: Set<String> = ["HANDOFF.md"]) async -> [String] {
        let dirty = await dirtyStatusFiles(at: repoPath)
        return dirty.filter { path in
            let name = URL(fileURLWithPath: path).lastPathComponent
            return !excludedFiles.contains(path) && !excludedFiles.contains(name)
        }
    }

    public func quickCommitAll(
        repoPath: String,
        message: String?,
        excludedFiles: [String] = ["HANDOFF.md"],
        push: Bool = false
    ) async throws(FleetError) -> QuickGitOperationResult {
        let changed = await workingTreeChangedFiles(repoPath: repoPath, excludedFiles: Set(excludedFiles))
        guard !changed.isEmpty else {
            var pushed = false
            if push {
                let p = try await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "push"], timeout: 30)
                if p.status != 0 { throw FleetError("git push failed: \(p.stderr)") }
                pushed = true
            }
            let head = await gitCapture(repoPath, ["rev-parse", "HEAD"])?.trimmingCharacters(in: .whitespacesAndNewlines)
            return QuickGitOperationResult(
                succeeded: true,
                commitSHA: head,
                committedFiles: [],
                mergedBranches: [],
                skippedBranches: [],
                pushed: pushed,
                summary: pushed ? "Working tree clean; pushed to remote." : "Working tree clean; nothing to commit."
            )
        }

        var addArgs = ["-C", repoPath, "add", "-A", "--", "."]
        for ex in excludedFiles where !ex.isEmpty {
            addArgs.append(":!\(ex)")
        }
        let addRes = try await ProcessRunner.capture("/usr/bin/git", addArgs, timeout: 10)
        guard addRes.status == 0 else {
            throw FleetError("git add failed: \(addRes.stderr)")
        }

        let cleanMsg = (message ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let finalMsg = cleanMsg.isEmpty ? "chore: commit \(changed.count) changed file(s) from Fleet" : cleanMsg

        let commitRes = try await ProcessRunner.capture(
            "/usr/bin/git",
            ["-C", repoPath, "commit", "-m", finalMsg],
            timeout: 15
        )
        guard commitRes.status == 0 else {
            throw FleetError("git commit failed: \(commitRes.stderr.isEmpty ? commitRes.stdout : commitRes.stderr)")
        }

        let head = await gitCapture(repoPath, ["rev-parse", "HEAD"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        var pushed = false
        if push {
            let p = try await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "push"], timeout: 30)
            if p.status != 0 { throw FleetError("Committed \(head?.prefix(7) ?? ""), but git push failed: \(p.stderr)") }
            pushed = true
        }

        return QuickGitOperationResult(
            succeeded: true,
            commitSHA: head,
            committedFiles: changed,
            mergedBranches: [],
            skippedBranches: [],
            pushed: pushed,
            summary: "Committed \(changed.count) file(s) (\(head?.prefix(7) ?? "HEAD"))\(pushed ? " and pushed" : "")."
        )
    }

    public func quickMergeAllAndCommit(
        repoPath: String,
        targetBranch: String? = nil,
        message: String? = nil,
        excludedFiles: [String] = ["HANDOFF.md"],
        push: Bool = false
    ) async throws(FleetError) -> QuickGitOperationResult {
        if let targetBranch, !targetBranch.isEmpty {
            let current = await gitCapture(repoPath, ["rev-parse", "--abbrev-ref", "HEAD"])?.trimmingCharacters(in: .whitespacesAndNewlines)
            if current != targetBranch {
                let co = try await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "checkout", targetBranch], timeout: 10)
                if co.status != 0 { throw FleetError("Failed to checkout '\(targetBranch)': \(co.stderr)") }
            }
        }

        let preCommit = try await quickCommitAll(repoPath: repoPath, message: message, excludedFiles: excludedFiles, push: false)

        let unmergedOut = await gitCapture(repoPath, ["branch", "--format=%(refname:short)", "--no-merged", "HEAD"]) ?? ""
        let unmerged = unmergedOut.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

        var merged: [String] = []
        var skipped: [String] = []
        for branch in unmerged {
            let m = try await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "merge", "--no-edit", branch], timeout: 20)
            if m.status == 0 {
                merged.append(branch)
            } else {
                _ = try? await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "merge", "--abort"], timeout: 8)
                skipped.append(branch)
            }
        }

        let head = await gitCapture(repoPath, ["rev-parse", "HEAD"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        var pushed = false
        if push {
            let p = try await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath, "push"], timeout: 30)
            if p.status != 0 { throw FleetError("Merged \(merged.count) branch(es), but git push failed: \(p.stderr)") }
            pushed = true
        }

        let summaryParts = [
            preCommit.committedFiles.isEmpty ? nil : "committed \(preCommit.committedFiles.count) file(s)",
            "merged \(merged.count) branch(es)",
            skipped.isEmpty ? nil : "skipped \(skipped.count) conflicting (\(skipped.joined(separator: ", ")))",
            pushed ? "pushed" : nil,
        ].compactMap { $0 }

        return QuickGitOperationResult(
            succeeded: skipped.isEmpty,
            commitSHA: head,
            committedFiles: preCommit.committedFiles,
            mergedBranches: merged,
            skippedBranches: skipped,
            pushed: pushed,
            summary: summaryParts.joined(separator: " · ").capitalized + " (\(head?.prefix(7) ?? "HEAD"))."
        )
    }

    // MARK: - Helpers

    private func dirtyStatusFiles(at path: String) async -> [String] {
        guard let out = await gitCapture(path, ["status", "--porcelain"]) else { return [] }
        return out.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.count > 3 else { return nil }
            let f = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            return f.isEmpty ? nil : f
        }
    }

    private func gitCapture(_ repoPath: String, _ args: [String]) async -> String? {
        guard let res = try? await ProcessRunner.capture("/usr/bin/git", ["-C", repoPath] + args, timeout: 8),
              res.status == 0 else {
            return nil
        }
        return res.stdout
    }
}
