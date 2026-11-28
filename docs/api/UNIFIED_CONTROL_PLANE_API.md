# Unified Control Plane API (Wire v2)

Wazir Engine (`wa`) is the single authoritative control plane for **Wazir Fleet** across macOS/iOS (SwiftUI via `WazirControlPlaneBridge`), Windows/Linux (Web/Tauri `/fleet.html`), and GrapheneOS/Android.

## Architecture
- **Shared Local Snapshot:** `~/.wazir/fleet-state.json`
- **Persistent 3-Scope Learning Store:** `~/.wazir/learning-store.json` (`personal`, `project`, `global` scopes; `AntiMemorizationGuard`; L0–L3 governance; instant policy rollback)
- **Grounded Orchestration (`@wazir/core`):**
  - 8-stage lifecycle (`planned → preflight_validated → running → ... → verified → evaluated → learned`)
  - 11-point deterministic pre-flight gate (`validateOrchestrationPlan`)
  - Transport-aware watchdog (`streaming_http` vs `batch_cli`)
  - Integrity pipeline (`verifyClaimLines`, `checkArchitecturalRestraint`, `collapseDuplicateReportSections`, `filterRefutedEvidenceLines`)

## HTTP & SSE Endpoints (`/api/v1/control-plane/*`)
- `GET /api/v1/control-plane/snapshot?projectId=<id>` — Live `ControlPlaneSnapshotV2` (hosts, runs, approvals, learning summary)
- `POST /api/v1/control-plane/plan` — 11-point pre-flight validation + dry-run plan sheet (`dryRun: true` by default)
- `POST /api/v1/control-plane/runs` & `GET /api/v1/control-plane/runs/:runId` — Governed run creation & counter inspection
- `GET /api/v1/control-plane/events` — Real-time SSE stream (`snapshot`, `run.created`, `learning.observation`, `host.wake`, `heartbeat`)
- `GET /api/v1/control-plane/learning?projectId=<id>` — Governance level, policy history, and project-isolated lessons
- `POST /api/v1/control-plane/learning/observations` — Record model/infra observation (separates `infrastructure` failures from intrinsic model quality)
- `POST /api/v1/control-plane/learning/lessons` — Ingest candidate lesson through `AntiMemorizationGuard`
- `POST /api/v1/control-plane/learning/governance` — Set governance level (`0..3`)
- `POST /api/v1/control-plane/learning/rollback` — Instant rollback to prior `HarnessPolicyVersion`
- `POST /api/v1/control-plane/learning/benchmark` — Run reproducible 3-arm benchmark (Arm A vs B vs C)
- `POST /api/v1/control-plane/hosts/:hostId/wake` — Tailscale/LAN wake probe
- `GET /api/v1/public/control-plane-demo` — Public unauthenticated demo payload for portal/offline cockpit
