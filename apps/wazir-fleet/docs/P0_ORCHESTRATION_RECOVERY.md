# P0 Orchestration Recovery: Root Causes and Fixes

Principle: deterministic software verifies facts; models reason. Every check below runs real
commands (`git ls-files`, `git grep`, manifest parsing) against the target repository and calls
no model. Lorecraft was used read-only as the regression repository and was not modified.

Regression tests: `Tests/FleetCoreTests/P0OrchestrationRecoveryTests.swift` (one or more tests
per incident, plus a read-only test against `~/Code/lorecraft` that runs when it is present).
New code: `Sources/FleetCore/EvaluationEngine/EvidenceRecoveryEngine.swift`.

## A. Gemini invocation conflict

- **Cause.** `gemini-4-argon-high` carries its reasoning effort in the model id. The Flow
  pipeline also passed `--effort medium`. The CLI rejected the configuration, and the error
  ("exited with no output") was classified as `emptyResponse`, which triggered an unneeded
  fallback.
- **Status.** Fixed before this change (commit `868c591`) and kept:
  `CanonicalProviderInvocationBuilder` and `validateArgumentVector` drop `--effort` for
  embedded-effort models, and a non-zero CLI exit is classified as `subprocessTerminated`.
  A regression test now pins both behaviours.
- **The Gemini orchestration config** (`~/.gemini/config/fleet-orchestration.json`) sets the
  planner to `gemini-4-argon-high` and lists `agy:` models as fallbacks. It is the source of
  the model id, but Fleet decides the CLI flags, so the fix belongs in Fleet. The file holds
  machine addresses and is never copied into this repository.

## B. Repeated incorrect assumptions across runs

- **Cause.** Nothing persisted a rejected claim. Each run started from zero, so the same false
  claims about Tailwind, Playwright location, missing tests and missing packages came back
  against the same commit (`9ba2f894`).
- **Fix.** `ClaimCorrectionLedger` persists every deterministically rejected claim per
  project under `FleetStorage.defaultDirectory/claim-corrections.json`. Later runs:
  - get a "claims verified as false" block in each worker prompt, plus a `RepositoryFactSheet`
    with the frameworks, test systems, apps, packages and CI workflows taken from git;
  - count repeats (`repeatedSubjects`), which is the measure of whether corrections stick;
  - mark a correction resolved when the claim becomes true at a later commit.
  Replaying a run is a no-op, so retries cannot inflate the counts.

## C. Unsupported source references

- **Facts at Lorecraft `9ba2f894`.** None of `MinecraftJavaPlatformAdapter`, `MinecraftJavaAgent`,
  `RobloxPlatformAdapter`, `DesktopPlatformAdapter`, `NativePlatformAdapter`,
  `MinecraftPlatformAdapter`, `MinecraftGenerator` or `MinecraftAgent` occurs in a tracked file.
  `apps/minecraft/java/` does not exist; `apps/minecraft` and `apps/minecraft-java` are separate
  apps.
- **Cause.** The evidence gate checked only file paths that had an extension, and a line was
  marked "verified" if it merely contained a real path. A fabricated class next to a real file
  passed, and directory paths weren't checked at all.
- **Fix.** `ClaimLineVerifier` checks each line before it can be verified:
  - Symbols (backticked CamelCase, or names ending in `Adapter`, `Agent`, `Generator`, …) are
    looked up with a single `git grep -w -F` per run.
  - Paths and directories whose first component is a real top-level entry are checked against
    the tracked file list, with a "did you mean" hint (`apps/minecraft-java`).
  - Lines that propose creating something are not treated as false existence claims.
  - If `git grep` itself fails, symbols are left unjudged rather than rejected.

## D. Unnecessary architectural expansion

- **Cause.** Nothing compared recommendations against what the repository already declares.
- **Fix.** `ArchitecturalRestraintGuard` reads every `package.json` (and the text of other
  manifests). It rejects recommendations to add undeclared libraries (Knex, Winston, Joi,
  Helmet, express-rate-limit, Socket.IO, …), new shared packages, or new infrastructure such as
  WebSocket layers, and names the existing capability (for example "Existing schema validation:
  Zod"). A line that cites a real file and states a concrete need is downgraded to "needs
  verification" instead of being rejected.

## E. Progress and counter inconsistency

- **Cause.** "Done" counted only `.done`, so stages that moved on to `.learned`, `.evaluated` or
  `.verified` disappeared from the count (the "13% · Done 0/8 · Running 0" snapshot). Snapshots
  also carried no run identity, so screenshots from different runs couldn't be told apart.
- **Fix.** `FlowStatus.isTerminalSuccess` and `isTerminal` drive both the counter and the DAG
  progress. The Inspector shows the run id, a Failed count, and a red "Counter mismatch" line
  whenever `RunCounterSnapshot.inconsistencies` finds a contradiction (for example 100% with a
  running stage).

## F. Stalled critic

- **Cause.** Incorrect heartbeat monitoring and UI state, not a provider failure. The Claude
  critic runs as a batch CLI (`claude -p`) that prints nothing until it finishes. The watchdog
  applied the 15-second first-token timeout to it and painted the node "recovering". The CLI
  path never updated the activity clock and never checked the stall flag, so the node stayed
  "recovering" while the process was healthy. For HTTP streams, a real stall only repainted the
  node; the request kept waiting.
- **Fix.** The watchdog knows the transport. A batch CLI shows "CLI running · awaiting result"
  and counts as stalled only if its process dies or it exceeds the CLI timeout. Each stream
  runs in a cancellable task, so a real stall now aborts the request and triggers failover.
  "Recovering" appears only when failover actually happens.

## G. Duplicated reports

- **Sources found.**
  1. agy's terminal `result` event repeats the text already streamed as deltas, and it was
     appended again (fixed in `AntigravityStreamParser`).
  2. The critic is handed the draft and often reprints it before the corrected version,
     producing near-identical consolidated reports.
  3. The gate summary began with its own `### title (agent: wN)` heading inside the
     synthesizer's `## title` heading, so worker sections appeared twice and internal agent ids
     leaked into reports.
- **Fix.** The synthesizer input no longer carries the gate heading.
  `ReportDuplicateCollapser` drops near-duplicate sections (word 3-gram Jaccard ≥ 0.8, keeping
  the later, refined copy), sections tagged with internal agent ids, and repeated paragraphs.
  `FinalReportEvidenceFilter` then removes lines the synthesizer or critic reintroduced that
  the checks refute, and lists each removal and its reason under "Removed by evidence gate".

## H. Learning telemetry

- **Cause.** Scores were constants: quality 0.85, confidence 0.86 and a final score of 0.88
  fed every credit calculation. The stages without a gate got 0.75, 0.25 and +0.05. "Baseline
  delta" was `quality − 0.5`, every node was labelled `LIVE_MEASURED`, and cost was a hardcoded
  $0.002. On top of that, findings were re-keyed by array position (`"w\(i)"`), so after one
  worker failed, every later worker's credit went to the wrong agent.
- **Fix.**
  - Findings keep the id of the agent that produced them.
  - Workers are scored only from the evidence gate (formula shown in the Inspector).
  - Confidence is `n / (n + 3)`, where n is the number of deterministically checked claims.
  - The baseline delta compares against the model's own persisted history for that role and
    project, and is "n/a" when there is no history.
  - Cost efficiency is omitted unless cost was measured.
  - The planner, synthesizer and critic are labelled `NOT_ASSESSED` instead of being given
    numbers.
- **Integrity dashboard.** The scorecard and the end-to-end rubric were hardcoded to "all
  passed" and "100%". Both are now computed from the run, and domains that weren't inspected
  report "not executed".

## Also fixed

- Repository discovery wrapped `git ls-files` in `try?` with a 6–8 second timeout. Under load
  it returned an empty inventory, so every real file looked nonexistent (a flaky test showed
  this). Required git commands now throw with the command and its stderr.

## Known limits

- Symbol extraction is heuristic: names without backticks and without a type suffix are not
  checked.
- The critic's own effect on quality is not measured yet, so it is reported as not assessed.
