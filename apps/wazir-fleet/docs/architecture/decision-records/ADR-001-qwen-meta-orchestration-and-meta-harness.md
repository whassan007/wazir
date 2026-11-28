# ADR-001: Qwen Meta-Orchestration and Meta-Harness Integration

- **Status:** Accepted
- **Context:** Fleet needed a model-independent meta-orchestration intelligence layer and a closed-loop harness optimization engine without introducing a second scheduler, database, or execution authority.
- **Decision:** Introduce `MetaOrchestrationGateway`, `EvidenceDrivenRoutingEngine`, `TieredCritiqueEngine`, and `MetaHarnessOptimizationEngine` in `Sources/FleetCore/MetaOrchestration/QwenMetaOrchestrationGateway.swift`, bridging `QwenOrchestrationPattern` (15 patterns) onto `ComposableWorkflowGraph` and `OrchestrationPatternKind` (preserving existing 10-template contracts).
- **Consequences:** Qwen serves as the preferred local-first orchestrator with deterministic 11-point policy validation and automatic failover to Claude, Gemini, Codex, or deterministic rules.
