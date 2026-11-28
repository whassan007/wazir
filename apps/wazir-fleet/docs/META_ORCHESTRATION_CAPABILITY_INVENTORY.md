# Fleet Meta-Orchestration Capability Inventory & Baseline (Phase 0)

## 1. Repository Capability Inventory

| Capability Area | Classification | Existing Component(s) | Gap / Action Required |
|---|---|---|---|
| Mission lifecycle & budgets | Partially implemented | `DurableWorkflowCheckpoint`, `ResourceBudget` | Add `MissionRecord`, `MissionVersionRecord`, `MissionManager`, 16 lifecycle states, YAML `MissionConfiguration` |
| 8 Operating Modes (`/plan`..`/monitor`) | Partially implemented | `OrchestrationOperatingMode` (6 modes), `FleetSlashCommand` | Implement versioned `OperatingModeRegistry` with all 8 modes, enforcement gates, and contracts |
| Autonomy Levels (`A0`–`A5`) & Governance | Partially implemented | `FrameworkPolicyRegistry`, `PolicyRule` | Add `AutonomyLevel` (`A0`–`A5`), `GovernanceEngine`, effective authority intersection, credential redaction, prompt-injection sanitization, tamper-evident audit log |
| 10 Composable Orchestration Patterns | Partially implemented | `ExecutionTopology` (13 enum cases), `WorkflowRegistry` | Add `PatternRegistry`, `ComposableWorkflowGraph`, `BoundedLoopConstruct`, nested subgraphs, import/export, real pattern execution |
| Automatic Pattern Selection | Missing | `MetaOrchestrator` (decision journal only) | Add `MetaPatternSelector` with 10 heuristics, manual/auto/hybrid/locked modes, explainable `PatternRoutingDecision` |
| Dynamic Hardware & Model Discovery | Implemented | `PhysicalMachineRegistry`, `InstalledModelRegistry`, `AutonomousResourceAllocator`, `DynamicModelSwitcher` | Integrate capacity-aware concurrency with `ConstrainedModelRouter` and Studio inspector |
| Fleet Orchestration Studio (Visual Canvas) | Partially implemented | `VisualOrchestrationStudioView`, `FlowCanvas`, `FlowView` | Upgrade with 17-item palette, 7 view modes, nested subgraphs, undo/redo, planned vs actual, hardware capacity/policy inspector |
| L1/L2/L3 Continuous Improvement | Partially implemented | `OptimizationLoopEngine` (L1), `ExecutionIntelligenceStore` (basic) | Add L1 lineage/rubric checks, L2 `OrchestrationImprovementEngine`, L3 `PersistentLearningRegistry` with 10-stage promotion lifecycle |
| Multidimensional Model Intelligence | Missing | `ExecutionHistoryRecord` (single score) | Add 21-dimension `ModelPerformanceObservation`, 17 `ModelTaskCategory` values, `ModelCapabilityRegistry` & heatmap |
| Constrained Optimization Model Routing | Partially implemented | `CapabilityFallbackRouter`, `WorkloadFallbackChainEngine` | Add `ConstrainedModelRouter` (8 objective profiles, normalized utility, exploration bonus, prediction vs outcome) |
| Independent Evaluation Framework | Implemented | `EvaluationEngine`, `EvaluationRubric`, `EvaluationReport` | Extend with rubric comparability checks, reviewer independence, disagreement matrix |
| Improvement Strategy Registry (12 strategies) | Missing | `RecoveryIntervention` (resilience-focused) | Add `ImprovementStrategyKind` (12 strategies), `ImprovementStrategySelector`, 11 `ImprovementTerminationCondition`s |
| Git Operations & Reconciliation | Implemented | `GitWorktreeCoordinator`, `ProjectRepositorySession`, `GitDiscoveryAndTopologyEngine` | Integrate with Mission/Workflow reconciliation & Studio Git view |
| 16 Visual Telemetry Artifacts | Missing | `FlowTimelineStrip`, `FlowCanvas` | Add `MissionOperationalTelemetryBuilder` generating all 16 telemetry-backed artifacts |
| 12 Consolidated UI Workspaces | Partially implemented | `GenericWorkspace` (19 placeholders), `ContentView` | Consolidate & wire 12 functional workspaces into `FleetWorkspaces.swift` & `ContentView.swift` |
| Fleet Core Extensibility (12 interfaces) | Partially implemented | `ExtensionSDK`, `SyntheticRoboticsExtension`, `SyntheticDataEngineeringExtension` | Extend `FleetExtensionPlugin` with 12 extension interfaces (backward-compatible) + `GenericDomainReferenceExtension` |
| 10 Mandatory Demos (A–J) | Missing | None | Implement `MetaOrchestrationDemoRunner` executing Demos A–J against real FleetCore engines |

## 2. Implementation Dependency Graph

```text
Phase 0 (Baseline & Inventory)
  └─▶ Phase 1: MissionAndModeRegistry (MissionManager, 8 Modes, A0-A5 Governance, YAML Config)
        ├─▶ Phase 2: PatternAndGraphEngine (10 Patterns, Composable Graph, Bounded Loops, Auto-Selector)
        │     └─▶ Phase 3 & 4: LearningAndRoutingEngine (L1/L2/L3, 12 Strategies, 11 Terminations, 21-dim Capability Registry, Constrained Router)
        │           └─▶ Phase 5: VisualTelemetryAndDemos (16 Visual Artifacts, Demos A-J) + ExtensionSDK + ControlPlaneRuntime
        │                 └─▶ Phase 5b: UI Integration (VisualOrchestrationStudioView, 12 FleetWorkspaces, ContentView)
        │                       └─▶ Phase 6: MetaOrchestrationAcceptanceTests + Self-Audit Status Report
```

## 3. Workstream Mapping
- **Workstream A** (Mission lifecycle, modes, governance): `Sources/FleetCore/MetaOrchestration/MissionAndModeRegistry.swift`
- **Workstream B** (Pattern registry & graph execution): `Sources/FleetCore/MetaOrchestration/PatternAndGraphEngine.swift`
- **Workstream C & F** (Resource routing, improvement & learning): `Sources/FleetCore/MetaOrchestration/LearningAndRoutingEngine.swift`
- **Workstream D, E, G, H** (Visual telemetry, 10 Demos, Studio UI, 12 Workspaces, Acceptance Tests): `VisualTelemetryAndDemos.swift`, `ExtensionSDK.swift`, `VisualOrchestrationStudioView.swift`, `FleetWorkspaces.swift`, `MetaOrchestrationAcceptanceTests.swift`
