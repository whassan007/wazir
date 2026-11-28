# Fleet Git Operations & Repository Reconciliation Runbook

## 1. Architecture Summary

Fleet Git Operations (`Sources/FleetCore/GitOperations/` + `Sources/Fleet/Views/GitOperations/`) sits above Git and GitHub without replacing them:

- **Git Operational Ontology (`GitOntologyModels.swift`)**: 27 versioned entity types (`repository` through `recoveryCheckpoint`) and typed relationships distinguishing `git_authoritative`, `runtime_observed`, and `ai_inferred` facts.
- **Discovery & Topology (`GitDiscoveryAndTopologyEngine.swift`)**: Multi-repository discovery using real `git` commands (`rev-parse`, `worktree list --porcelain`, `for-each-ref`, `git-subtree-dir` commit trailers, `.gitmodules`, and `UPSTREAM_SYNC.json`), paginated Commit DAG loading, 5 topology layouts, and bidirectional subtree synchronization previews.
- **Conflict Intelligence (`ConflictIntelligenceEngine.swift`)**:
  - **Level 1 (Git)**: `git merge-tree --write-tree` authoritative conflict detection.
  - **Level 2 (Structural)**: Function signature collisions, dependency manifest conflicts, database schema migration collisions.
  - **Level 3 (Semantic)**: Competing implementations (marked `ai_inferred` hypotheses) and static security/secret scans.
- **Strategy Engine (`ReconciliationStrategyEngine.swift`)**: 14 reconciliation strategies with topological dependency sorting, cycle detection, and bounded alternative generation.
- **Durable State Machine & Isolated Simulator (`ReconciliationStateMachineAndSimulator.swift`)**: 19-state machine persisted in `FleetStorage` (SQLite3 WAL), idempotent event transitions, target-pin drift (`STALE`) detection, worktree mutation locking, disposable isolated worktree simulation, 8-dimension evaluation rubric with hard gates, and continuous learning capability profiles.
- **GitHub & Governance (`GitHubIntegrationService.swift`)**: Idempotent webhook ingestion, secret redaction, prompt-injection quarantine, least-privilege permission enforcement, and SHA-256 hash-chained audit trail.
- **Visual Artefact Registry (`VisualArtefactRegistry.swift`)**: Persistent registry exporting HTML, JSON, SVG, PNG, and Markdown.

## 2. Operational Procedures

1. **Running Verification & Generating Reports**:
   ```sh
   fleet --json /git status
   fleet --json /git benchmark
   ```
   The acceptance benchmark executes all 20 scenarios against disposable Git repositories and writes `reports/git-operations/latest/index.html`.

2. **Handling Stale Plans**:
   If the target branch advances after a plan is created, `verifyTargetPin` transitions the run to `STALE`. Re-analyze against the new target SHA before simulating or creating a PR.

3. **Recovery & Rollback**:
   - Use `revertIntegratedCommit` to generate an auditable `git revert` commit in an isolated worktree.
   - Always check `GitRecoveryCheckpointNode.includesDatabaseMigrations` and `externalSideEffectsNote`: Git revert restores source code only and does not automatically roll back database migrations or external deployments.
