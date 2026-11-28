# Fleet P0: Project Isolation, Audit Integrity & Execution Provenance

## 1. Root-Cause Analysis

1. **Auto-Run on Dashboard Appear (`FleetWorkspaces.swift`)**: `ComprehensiveQualityAuditView.onAppear` automatically launched `runProductMaturityProgramme()` and `runUnifiedQualityWorkflow()` whenever no snapshot was present, producing immediate audit results before user confirmation.
2. **Uncleared State on Project Switch (`FleetStore.swift`)**: `loadProjectFolder(path:)` did not clear `activeQualityAuditReport`, `unifiedQualitySnapshot`, or `activeProductMaturityReport`, leaving the previous project's scores visible.
3. **Unscoped Global Persistence (`UnifiedQualityAssuranceEngine.swift`)**: Findings (`unified_quality_findings`) and history (`unified_quality_history`) were stored globally in SQLite and in single shared dictionaries (`customFindings`, `historyPoints`), mixing findings across projects.
4. **Hardcoded Base Scores on Empty Repositories**: Repositories with zero inspectable source files previously received hardcoded domain base scores instead of `Not Assessed`.

## 2. Implemented Isolation Architecture

- **Canonical Identity (`CanonicalProjectResolver`)**: Resolves symlinks, validates directory existence/readability, reads Git metadata & working-tree fingerprint, and computes a deterministic `projectID` (`proj-<sha256>`). Never falls back to Fleet's own repository.
- **Immutable Execution Context (`ImmutableProjectExecutionContext`)**: Captures `projectID`, `repositoryRoot`, `branch`, `commitSHA`, `workingTreeFingerprint`, and `runID` at launch. `validateResultAttribution` rejects mismatched `projectID`, stale `runID`, path traversal, and non-existent file references.
- **Real Repository Scanner (`RealRepositoryAuditScanner`)**: Walks only the target repository, counting discovered/inspected files and lines of code, emitting findings grounded in actual file paths and line ranges, and returning `overallScore = nil` (`Not Assessed`) for empty repositories.
- **Project-Scoped Cache & Storage (`ProjectScopedAuditCache`, `ProjectScopedArtifactStore`, `ProjectScopedConversationRegistry`)**: Keys caches by `projectID + repositoryIdentity + commitSHA + workingTreeFingerprint + policy + scannerVersions`, isolates artifact directories under `projects/<project-id>/`, and prevents conversation ID reuse across projects.
- **Migration & Quarantine (`HistoricalAuditMigrationEngine`)**: Classifies legacy records into verified, recoverable, ambiguous, or invalid, quarantining ambiguous/invalid records from scores and release decisions.
