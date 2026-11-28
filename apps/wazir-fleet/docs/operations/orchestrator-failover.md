# Operations Runbook: Orchestrator Failover

## Failover Chain

`MetaOrchestrationGateway.resolveHealthyOrchestrator` monitors provider availability across:

1. `qwen_local` (`dgx`, `studio`, `jetson`, `rtx`, `macbook`)
2. `qwen_code_cli`
3. `qwen_cloud` (disabled in `offline_air_gapped` mode)
4. `claude` / `gemini` / `codex` (disabled in `offline_air_gapped` mode)
5. `deterministic_rule` (always available)

## Verification

Run `fleet /benchmark` or check `Decision Inspector` in the Command Center UI to verify `failoverOccurred` and `failoverFrom` telemetry.
