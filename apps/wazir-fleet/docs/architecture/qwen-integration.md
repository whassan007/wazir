# Qwen Integration Architecture

Fleet integrates Qwen ecosystem capabilities without duplicating runtime schedulers or registries:

## Reference Repository Capability Matrix

| Repository | License | Disposition | Fleet Target |
|---|---|---|---|
| `QwenLM/qwen-code` | Apache-2.0 | Integrate through adapter | `QwenExecutionPath.qwenCodeHarness` |
| `QwenLM/Qwen-Agent` | Apache-2.0 | Adapt proven pattern | 10-operation structured JSON planning schema |
| `stanford-iris-lab/meta-harness` | Apache-2.0 / Research | Adapt proven pattern | `MetaHarnessOptimizationEngine` |
| `QwenLM/qwen-code-docs` | Apache-2.0 | Reuse directly | Headless CLI & OpenAI-compatible endpoint conventions |
| `QwenLM/Qwen-Live-Harness` | Apache-2.0 | Adapt proven pattern | `QwenBenchmarkProgramme` & `TieredCritiqueEngine` |

## Dual Execution Paths

1. **Path A (`qwenLocalDirect`)**: Direct structured inference over OpenAI-compatible endpoints on symbolic fleet hosts (`dgx`, `jetson`, `studio`, `rtx`, `macbook`).
2. **Path B (`qwenCodeHarness`)**: Bounded `qwen-code` CLI harness execution inside Fleet-isolated Git worktrees with deterministic timeout and budget enforcement.
