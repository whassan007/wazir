# Meta-Harness Outer-Loop Optimization Architecture

Adapted from `stanford-iris-lab/meta-harness` (arXiv:2603.28052), `MetaHarnessOptimizationEngine` treats Fleet's routing weights, prompt template versions, default orchestration patterns, and retry policies as inspectable, versioned harness artifacts.

## Closed Learning Loop

1. **Trace & Evidence Capture**: Execution outcomes feed `EvidenceDrivenRoutingEngine` and `StructuredExecutionLesson` (16 fields covering problem pattern, failure cause, corrective behavior, applicability conditions, baseline/improved score, confidence, and expiration).
2. **Safety & Quality Gate (`ingestCandidateLesson`)**: Rejects unsafe suggestions (`bypass`, `disable security`), low-confidence lessons (`< 0.65`), or lessons lacking positive net gain over baseline.
3. **Outer-Loop Proposal (`runOptimizationCycle`)**: Proposes bounded parameter updates backed by historical trace IDs.
4. **Governed Promotion & Rollback**: Supports Levels 0–3 (`observationOnly`, `shadowValidation`, `humanApprovedPromotion`, `boundedAutomaticOptimization`) with instant `rollbackToPreviousVersion()`.
