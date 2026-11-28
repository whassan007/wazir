# Fleet Generic Audit, Assurance & Continuous Engineering Improvement Engine

## 1. Architecture Overview

`GenericAuditAssuranceEngine` (`Sources/FleetCore/EvaluationEngine/GenericAuditAndAssuranceEngine.swift`) transforms Fleet into an objective-driven, evidence-backed engineering assurance platform. It is wired directly into `ControlPlaneRuntime` (`auditAssuranceEngine`) and exposed in the Quality Center UI (`AuditAssuranceCenterSubView` in `Sources/Fleet/Views/Workspaces/FleetWorkspaces.swift`).

Core design guarantees:
- **Evidence over claims**: Agent completion prose, scripts, and documentation updates never count as verified closure. Only passing deterministic checks (unit/integration/security/reproducibility tests, build checks, or independent review) qualify as `qualifiesForVerifiedClosure`.
- **Technology-agnostic core**: All 12 built-in `AuditProfileKind` definitions separate generic controls from language-specific scanners and support custom non-Swift profiles (e.g., Go/PostgreSQL, TypeScript/React, Python/FastAPI).
- **Single authoritative persisted state**: Uses `FleetStorage` (SQLite3 WAL with JSON namespace storage and in-memory fallback) for crash-safe persistence across restarts.

---

## 2. Built-in Audit Profiles (`AuditProfileKind`)

1. `systemArchitecture` — System Architecture
2. `dataArchitecture` — Data Architecture
3. `softwareQuality` — Software Quality
4. `security` — Security
5. `privacy` — Privacy
6. `reliabilityFaultTolerance` — Reliability & Fault Tolerance
7. `performance` — Performance
8. `scalability` — Scalability
9. `uxAccessibility` — UX/UI & Accessibility
10. `aiOrchestrationModelIntelligence` — AI Orchestration & Model Intelligence
11. `devOpsReleaseEngineering` — DevOps & Release Engineering
12. `custom` — Custom User-Defined Audits

---

## 3. Canonical Persistent Data Model & Backup

All 16 canonical entities are `Codable`, `Sendable`, versioned, and project-isolated:
- `AuditProfile`, `AuditDomain`, `AuditControl`
- `AuditRun`, `AuditSnapshot`, `AuditFinding`, `AuditEvidence`, `ControlAssessment`
- `RemediationTask`, `VerificationResult`, `ImprovementObjective`, `ImprovementCycle`
- `AcceptanceGate`, `RiskAcceptance`, `ScoreChange`, `AuditDecision`

### SQLite Namespaces & Backup/Restore
State is persisted in `FleetStorage` under the namespaces:
- `audit_profiles`, `audit_findings`, `audit_evidence`, `audit_snapshots`, `audit_objectives`, `audit_cycles`, `audit_decisions`

Portable JSON backup and restore are built into `GenericAuditAssuranceEngine`:
- `exportDatabaseBackupJSON()` — serializes all profiles, findings, evidence, snapshots, objectives, cycles, and decisions.
- `restoreFromBackupJSON(_:)` — restores full engine state and re-persists to SQLite.
- `exportPortableArtifacts(to:publicSanitized:)` — writes `reports/audits/` (`audit-summary.md`, `findings.json`, `scorecard.json`, `audit-decisions.json`, `audit-dashboard.html`) with optional secret redaction (`redactSensitiveEvidence(_:)`).

---

## 4. Findings Lifecycle, Deduplication & Strict Verification Gates

13 lifecycle states (`AuditFindingLifecycleState`):
`detected` → `confirmed` → `planned` → `inProgress` → `implemented` → `verificationPending` → `resolved`, plus `reopened`, `blocked`, `disputed`, `falsePositive`, `deferred`, and `riskAccepted`.

- **Cross-profile deduplication**: `AuditFinding.makeCanonicalID(projectID:controlID:targetIdentifier:)` produces a stable canonical identifier so overlapping findings across profiles (e.g., `Security` and `Privacy`) cross-reference instead of duplicating.
- **Independent verification**: `transitionFinding(...)` rejects self-approval (`verifierID == remediatorID` or `verifierTeam == remediatorTeam`) and rejects closure when no passing deterministic verification evidence exists (`AuditEvidence.qualifiesForVerifiedClosure`).
- **Regression reopening**: Re-running an audit with failing evidence automatically transitions previously `resolved` findings back to `reopened`.

---

## 5. Transparent Scoring & Governance

`TransparentScoreBreakdown` computes deterministic scores without hidden heuristics:
- Unassessed controls remain `.unknown` and receive **0 credit** (never auto-passed).
- Mandatory `AcceptanceGate`s cap the final score and block `eligibleForClosure` when unmet.
- Rubric or weight mutations (`registerOrUpdateProfile(_:governanceDecision:)`) and severity downgrades (`lowerFindingSeverity(...)`) require an explicit `AuditDecision` with rationale and approver identity.
- Score discontinuities caused by rubric version changes are explicitly flagged on `ScoreChange` (`isRubricDiscontinuity`).

---

## 6. Fleet Flow Nodes, Operating Modes & Self-Audit Pilot

- **15 Flow Audit Node Kinds (`FlowAuditNodeKind`)**: `auditProfileSelector`, `repositoryScanner`, `evidenceCollector`, `architectureMapper`, `securityAndPrivacyAuditor`, `qualityAndTestAuditor`, `performanceAndReliabilityAuditor`, `remediationPlanner`, `codeChangeExecutor`, `independentVerifier`, `regressionTestGate`, `scoreCalculator`, `riskAcceptanceGate`, `auditReportExporter`, `continuousImprovementLoopController`.
- **3 Operating Modes (`AuditImprovementOperatingMode`)**: `manualAuditOnly`, `guidedRemediationWithApproval`, `autonomousBoundedImprovement` (enforcing cycle/time/cost caps and halting on diminishing returns or budget exhaustion).
- **Fleet Self-Audit Pilot (`runFleetSelfAuditPilot(projectPath:)`)**: Imports provisional `System Architecture (57/100)` and `Data Architecture (58/100)` baselines, executes baseline assessments across Architecture, Data, Security, Software Quality, and Reliability, reconciles findings, and tracks progress toward the 85/100 objective.

---

## 7. Verification Results & Known Limitations

- **Test Suite Verification**: `swift build --target FleetCoreTests` + `swift test --skip-build` executed **229 tests in 23 suites** with **0 failures** (`"Live fleet (read-only)"` skipped in sandbox). All 5 test functions in `"Fleet Generic Audit, Assurance & Continuous Engineering Improvement"` (covering acceptance criteria 1–15) passed.
- **Known Limitations**:
  - `reports/audits/` portable export writes static HTML/Markdown/JSON snapshots; live multi-host hardware metrics inside audits still depend on `ReachabilityProbe` / live fleet connectivity when `FLEET_LIVE=1` is enabled.
  - Because `Package.swift` defines both `Fleet` (GUI) and `fleet` (CLI) products, building both concurrently on a case-insensitive APFS volume with Xcode's Swift Build system can encounter `Fleet-p.build` vs `fleet-p.build` path collisions; building `--target FleetCoreTests` and running `swift test --skip-build` avoids the collision.
