# Objective integrity: contract, verifier, critic and loop termination

## Incident

A code review of Lorecraft ran with the working directory `/`. The workers had no repository
access. Fleet still produced a theoretical Solidity, OpenZeppelin and governance review. Later
iterations kept those assumptions, and the critic approved the result with "No changes are needed."

## Root cause

1. **No preflight.** `FleetStore.projectFolderPath` falls back to `FileManager.default.currentDirectoryPath`,
   which is `/` when the app is launched as a bundle. `LiveAgentRun` never checked that the path was a
   repository. It only ran `git status` after the run.
2. **No source reached the models.** Local chat workers only ever saw text prompts. Nothing read the
   repository, so a "code review" was a request to invent one.
3. **The critic was a free-text rewriter.** Its prompt was "reply with only the improved final answer".
   Its output was used as the answer without being parsed or checked, so coherent text counted as approval.
4. **Verification treated any non-empty text as success.** `ExecutionModeVerifier` returned
   `.planningComplete` for any non-empty reply, because "review" was not in its list of implementation
   keywords.
5. **The loop rewrote the objective.** "Loop Result to Prompt" replaced the prompt with
   "Execute the following finalized plan … <answer>". The unverified answer became the next objective.
6. **Learning used fixed scores.** Credit assignment used hard-coded quality values (0.85 and 0.88), so
   failed runs were scored as successes.

7. **Process output could be lost.** `ProcessRunner.capture` was built on the streaming API, where pipe
   handlers race the termination handler. Under load, `git ls-files` could come back empty, and an empty
   listing reads as "no files". `capture` now reads both pipes to EOF before taking the exit status.
8. **Reasoning was used as the answer.** When a thinking model returned no visible content,
   `LiveAgentRun` used its reasoning text as the answer. It now fails over instead.

## Design (FleetCore, `Sources/FleetCore/MetaOrchestration/`)

| File | Responsibility |
| --- | --- |
| `ObjectiveContract.swift` | Immutable `ObjectiveContract`; `RepositoryPreflight` (resolves only from registered projects, checks identity and commit, profiles languages and technologies from source); `SourceEvidenceCollector` (Fleet reads real files; this is the **executor**); `IntegrityGate` and its BLOCKED / FAILED / INVALID classification |
| `ObjectiveVerification.swift` | `DeliverableVerifier` (deterministic **verifier**: references, foreign-project files, unsupported technology, fabricated execution, acknowledged inability, plan-instead-of-deliverable, grounded findings); typed `CriticVerdict` and a strict parser (**critic**); `CompletionAdjudicator` (the critic cannot override a failed gate); `IterationMetrics` and `ProgressComparator`; `LoopTerminationEngine`; `ProjectContextLedger` (provenance, quarantine, rejected claims); `LearningEligibilityPolicy` and `VerifiedRoutingHistory` |
| `ObjectiveLoopRunner.swift` | The single loop used by the app, the `fleet objective` CLI and the tests. `ObjectiveLoopStore` provides project-scoped persistence and marks runs interrupted by a restart. |

The loop runs: preflight (with bounded recovery) → contract → evidence or plan → workers → [synthesize →
verify → typed critic → adjudicate → terminate?]. A mandatory gate failure ends the loop. An
infrastructure failure goes to bounded recovery and never to the improvement loop. No model is called
until preflight passes.

## Remaining limitations

- Implementation objectives require Fleet to observe working-tree changes and a passing test run. Fleet
  does not run test suites automatically, so with chat-only workers an implementation objective reports
  "not verified complete" instead of COMPLETED.
- A review inspects a bounded sample (`ExecutionBudget.maxFilesInspected`). The panel shows coverage as
  "N of M source files", and further iterations extend it.
- Technology grounding uses a keyword table (Solidity, Django, Rails, Spring, Kubernetes, Flutter,
  Angular). Other domains are not checked for contamination.
- Completion of a sampled review is reported as "N of M source files inspected (sampled review)". It is
  never presented as a full-repository review.
- The CLI's `--no-think` sends `reasoning_effort: "none"`. It was verified with LM Studio and Qwen 3.5;
  other servers may ignore it.
- An interrupted run is flagged and can be re-run with a fresh preflight. It is never resumed silently.
