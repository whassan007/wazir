# Adaptive Multi-Model Critique & Quality Assurance Runbook

## Overview

Fleet eliminates unconditional reliance on `openai/gpt-oss-120b` as the default critic and replaces it with a hardware-aware, evidence-driven 5-tier cascade implemented in `Sources/FleetCore/EvaluationEngine/AdaptiveCritiqueCascadeEngine.swift`.

## 5-Tier Cascade

1. **L0 — Deterministic Verification (`DeterministicL0Validator`)**: Compilation, tests, schema validation, lint/static analysis, security scan, requirement coverage, git diff, and artifact existence. Runs first; short-circuits LLM critique when sufficient. A failed L0 check can **never** be overridden by an LLM critic declaring `PASS`.
2. **L1 — Lightweight Critique**: Low-latency screening (`nemotron-nano-4b`, `qwen3-4b`, `qwen3-8b`, `gemma-3-12b`, `lfm-7b`) on RTX/Legion/Jetson.
3. **L2 — Primary Reasoning Critique**: Routine logic, requirement, and edge-case verification (`nemotron-3.5-lightning`, `nemotron-3-nano` on Jetson Thor; `qwen3-30b-a3b` on Mac Studio MLX / DGX; `openai/gpt-oss-20b` on DGX).
4. **L3 — Independent Cross-Model Verification**: Enforces a different model family from both the executor and the L2 critic.
5. **L4 — Heavyweight Arbitration (`GPTOSSUsagePolicy.arbitrationOnly`)**: Reserved for unresolved L2/L3 disagreements, repeated correction failures, or critical security/release sign-off (`openai/gpt-oss-120b`, `claude-opus-5-5-high`, `gemini-4-argon-high`).

## Operating Modes & Governance

- **6 Operating Modes**: `Fast`, `Balanced` (default), `Quality`, `Research`, `Self-Improvement`, `Critical`.
- **6 Rollout Stages**: `Observe` -> `Benchmark` -> `Shadow` -> `Canary` -> `Default` -> `Continuous Improvement` with automatic rollback on defect recall or stability regression.
- **Bounded Correction Loop**: Maximum 3 automatic correction iterations; if all qualified critics are unavailable, tasks are marked `UNVERIFIED` or `BLOCKED` (never `PASS`).
