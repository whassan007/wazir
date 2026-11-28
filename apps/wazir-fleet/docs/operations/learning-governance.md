# Operations Runbook: Learning Governance

| Level | Mode | Automatic Production Promotion |
|---|---|---|
| Level 0 | `observation_only` | No |
| Level 1 | `shadow_validation` | No (shadow metrics only) |
| Level 2 | `human_approved_promotion` | Requires explicit human approval |
| Level 3 | `bounded_automatic_optimization` | Yes, bounded to `deltaQuality <= 0.15` |

## Rollback Procedure

Invoke `metaHarnessEngine.rollbackToPreviousVersion()` to revert `activePolicyVersionIndex` to the prior validated `HarnessPolicyVersion`.
