# Fleet Meta-Orchestration Architecture

**Principle:** *Qwen thinks. Fleet controls. Specialized agents execute. Independent evaluators verify. Meta-Harness learns.*

## Logical Architecture

```text
Fleet Visual Control Center (Command Center / Orchestration Studio)
              |
              v
Meta-Orchestration Gateway (MetaOrchestrationGateway)
              |
    +---------+---------+
    |                   |
Qwen Orchestrator   Alternative Orchestrators
(Local / Code CLI / Cloud)   (Claude / Codex / Gemini / Deterministic)
    +---------+---------+
              |
              v
Fleet Policy and Validation Engine (11-Point Deterministic Checks)
              |
              v
Fleet Deterministic Execution Runtime (ComposableWorkflowGraph, Worktrees, Scheduler)
              |
    +---------+---------+---------+
    |         |         |         |
  dgx      jetson    studio      rtx / macbook
              |
              v
Tiered Critique & Verification Pipeline (Tiers 0-4, Independent Evaluator)
              |
              v
Meta-Harness Outer-Loop Optimization Engine (StructuredExecutionLesson, Governance 0-3)
```

## Authority Separation

The orchestrator intelligence proposes structured plans across 10 operations (`OrchestrationOperationKind`), 15 orchestration patterns (`QwenOrchestrationPattern`), and 5 operating modes (`QwenOperatingMode`). Fleet's deterministic `validatePlan` engine enforces 11 hard constraints before execution:

1. Host availability
2. Model availability
3. Memory feasibility
4. Token budget
5. Cost budget
6. Cloud permission
7. Workspace boundary
8. Protected Git branch safety
9. Security / policy bypass prohibition
10. DAG acyclicity (`ComposableWorkflowGraph.validateGraph()`)
11. Independent verification requirement on high-risk tasks
