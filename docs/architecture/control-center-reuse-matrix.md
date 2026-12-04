```markdown
# Wazir Control Center — Repository Reuse Matrix

| Component | Existing Implementation | Operational Status | Reuse Strategy | Required Changes |
|----------|-------------------------|--------------------|----------------|------------------|
| Scheduler | `packages/core/src/services/scheduler.ts`, `packages/scheduler` | Active | Reuse unchanged / Extend | Add support for new job types, extend scheduling policies |
| Job Manager & Orchestrator | `packages/core/src/services/jobManager.ts`, `jobOrchestrator.ts` | Active | Reuse unchanged / Integrate | Integrate with V3 governance kernel; preserve I1-I12 |
| V3 Governance Kernel & Principals | `packages/core/src/v3/governanceKernel.ts`, `principals.ts`, `orchestratorProcess.ts`, `verifierProcess.ts`, `attestation.ts` | Active | Reuse unchanged | Preserve I1-I12 interfaces, maintain backward compatibility |
| Grounded Orchestrator | `packages/core/src/orchestration/groundedOrchestrator.ts` | Active | Reuse unchanged | Preserve I1 classless advisory behavior |
| Meta-Harness | `packages/core/src/metaHarness/*` | Active | Repair & Integrate | Remove hardcoded claude=0 ban, static lab IPs; wire into V3 leases |
| DeepSeek Harness | DSH / Cordis / AcpHarnessDriver | Active | Integrate via quarantined SubprocessAcpTransport | Isolate transport layer for security and scalability |
| Fleet Discovery & Probes | `packages/workers/src/hardwareDiscovery.ts`, `packages/core/src/fleet/fleetProbes.ts`, `llm-fleet.json`, `fleet_dispatch.py` | Active | Extend & Consolidate | Merge discovery logic, unify fleet probe interfaces |
| Dead Mock Discovery | `packages/workers/src/discovery/index.ts` | Inactive | Retire | Remove unused codebase |
| Model Registry & Lifecycle | `packages/core/src/services/modelRegistry.ts`, `modelLifecycleService.ts`, `modelDiscoveryStatus.ts` | Active | Extend | Add EXECUTING state, persistence layer, remote sync capability |
| Runtimes | `packages/runtimes/{ollama,mlx,lmstudio,openai,anthropic,google,nvidia}` | Active | Extend | Add vllm, llama-cpp, openai-compatible, deepseek support |
| Context & Memory | `packages/core/src/services/contextAllocation.ts`, `contextCompiler.ts`, `contextMemoryEstimator.ts`, `packages/memory/*` | Active | Extend | Enhance memory estimation and allocation strategies |
| Adapter Observatory (LoRA/QLoRA/merged) | — | Missing | Build | Implement from scratch; no existing equivalent |
| Evaluation & Learning | `packages/evaluation/src/fleetLearningEngine.ts`, `benchmarkService.ts`, `canaryService.ts`, `unifiedOptimizationEngine.ts` | Active | Integrate | Preserve I6 import-graph fence on `fleetLearningEngine.ts`; integrate with new metrics |
| API Server & Cockpit | `apps/api/src/server.ts`, `fleetCockpitRoutes.ts`, `goalStudio/*`, `mobile/*` | Active | Extend & Repair | Fix diagnosticsRoutes RBAC, wire ControlCenterService, upgrade SSE |
| Web Dashboard | `apps/web/public/{index.html,fleet.html,mission-control.html,goal-studio/*}` | Active | Repair & Extend | Add `/control-center SPA`, fix broken routes and approval logic |
| Native macOS App | `apps/control-center-macos SwiftUI + Swift Charts` | Missing | Build | Clean-room AGPL-3.0-only SwiftPM implementation; retire legacy `wazir-fleet` |
| CLI & TUI | `apps/cli/src/*` | Active | Extend & Repair | Fix shellCommand meta-commands, unshadow inspect, wire assure, add Control Center commands |
| Portal | `apps/portal/*` | Active | Extend & Repair | Add Control Center section, real screenshots, dynamic release-manifest, fix duplicate dark theme |
```
