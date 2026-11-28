# Orchestration Reliability, Machine Health, State Integrity & Workspace Simplification

## 1. Root-Cause Analysis

1. **Offline DGX Execution & Stalled 99% Progress**:
   - `LiveAgentRun.execute` dispatched tasks without revalidating host reachability or circuit breakers, while `tickerTask` drove `node.progress` asymptotically to `0.99` via `RunningFunctionProgressQuantifier` even when `0` tokens had arrived, and `ChatClient.stream` waited up to `600s` without a first-token or offline-endpoint watchdog.
2. **Phantom Startup Prompt**:
   - `FleetStore.activePromptText` and `AgentSimulation.prompt` defaulted to `"Write a market analysis of EV charging in Europe"`, causing `FlowView.onAppear` to persist Revision 0 immediately on startup.
3. **Generic Boilerplate Subtasks & Raw JSON in UI**:
   - Planner JSON was rendered raw in `FlowView.detailCard`, and generic boilerplate plans (`Repository Overview`, `Open Issues Scan`, etc.) were accepted without checking semantic alignment with the user's goal.
4. **Branch Clutter & Unpinned Execution Context**:
   - `branchLanesBar` rendered every temporary `cityloop/*` branch across the main workspace and allowed branch clicks to mutate `selectedTargetBranch` during active runs.

## 2. Architecture & Recovery State Machine

```mermaid
flowchart LR
    Q[Queued] --> PreCheck{Health & Circuit Check}
    PreCheck -->|Offline / Open| Failover[Migrate to Healthy Fallback]
    PreCheck -->|Ready| Connecting[Connecting]
    Connecting --> WaitFT[Waiting for First Token]
    WaitFT -->|Tokens Streaming| Generating[Generating]
    WaitFT -->|Timeout / Offline| Stalled[Stalled -> Watchdog Failover]
    Stalled --> Failover
    Generating --> Completed[Completed + Lease Checkpoint]
```

- **Resource Health Registry**: `AuthoritativeResourceHealthRegistry` tracks 6 independent dimensions (`machineConnectivity`, `endpointHealth`, `modelReadiness`, `executionHealth`, `resourceCapacity`, `providerHealth`) and preserves active streaming connections if a management probe fails while tokens are actively arriving.
- **Scoped Circuit Breakers**: `ScopedCircuitBreakerRegistry` isolates model-level failures from endpoint-wide and machine-wide outages.
- **Stage Checkpoint Migration**: `StageTaskMigrationCoordinator` uses lease IDs (`issueLease`, `acceptOutput`) to preserve completed Planner and parallel worker outputs during Synthesizer failover and reject late responses from superseded workers.
- **Collapsible Observatory & Clean Git Bar**: `FlowView` defaults the Loop Observatory to a 38pt compact bar (supporting Hidden, Compact, Expanded, Full Screen) and replaces the horizontal branch lane strip with a compact `Project | Active branch | Dev/Release status | Git Workspace` header.

## 3. P0 Evidence Integrity, Learning & State Synchronization Recovery

- **11-Layer Configuration Provenance**: `ConfigurationProvenanceResolver` & `ProviderAwareInvocationValidator` normalize conflicting `--effort` flags on embedded-effort models (such as `gemini-4-argon-high`), fingerprint effective configurations, and expose `RunningApplicationBuildVerifier` build identity in Developer Inspector.
- **Authoritative Sequenced Run State**: `AuthoritativeWorkflowRunState` ingests ordered, idempotent `AuthoritativeExecutionEvent` records (`projectId`, `runId`, `taskId`, `nodeId`, `attemptId`, `iterationId`, `eventId`, `sequenceNumber`, `timestamp`, `state`), prevents terminal state regression, excludes the `Result` node from worker task counts, and isolates node selection from global counters.
- **Repository Context Broker & Multi-Segment Grounding**: `RepositoryContextBroker` caches `(projectId, commitSHA, worktreeFingerprint)` inventories and symbol indices, while `RepositoryContextSnapshot.ungroundedPaths` verifies multi-segment directory paths (flagging e.g. `apps/minecraft/java/` while accepting `apps/minecraft-java/`).
- **Per-Worker Evidence Gate, Architectural Restraint & Severity Rubric**: `PerWorkerEvidenceGate` verifies cited files and adapter/agent symbols, enforces `ArchitecturalRestraintPolicyEngine`, and classifies unverified critical claims as `Hypothesis` rather than confirmed `P0`.
- **Four-Part Verified Knowledge Layer & Deduplicated Reports**: `VerifiedRepositoryKnowledgeStore` separates repository facts/contradicted claims, findings, measured agent performance, and user preferences; `SeparatedRunArtifacts` and `IdempotentReportAggregatorAndDeduplicator` ensure one canonical deduplicated report in both `Result` and `finalAnswer`.
