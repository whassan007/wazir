import { evidencePassed, oracleSatisfied, missingAcceptanceCriteria } from '@wazir/core';
import fs from 'node:fs';
import path from 'node:path';
import type {
  AcceptanceContract,
  CheckRunRecord,
  EvaluationResult,
  EvidenceType,
  ExecutionRecord,
  ToolCallRecord,
  VerificationEvidence,
} from '@wazir/core';

export * from './types/verification.js';
export * from './continuousVerification.js';
export * from './evaluationService.js';
export * from './benchmarkService.js';
export * from './metaOptimizerService.js';
export * from './selfImprovementSupervisor.js';
export * from './gitSynchronizationPolicy.js';
export * from './canaryService.js';
export * from './causalAttributionService.js';
export * from './multiObjectiveOptimizer.js';
export * from './regressionGuard.js';
export * from './distributedBenchmarkFabric.js';
export * from './comparativeRouterBenchmark.js';
export * from './trajectoryContrastService.js';
export * from './traceDigester.js';
export * from './codeSpaceSearch.js';
export * from './rrsiRegularizer.js';
export * from './continualHarness.js';
export * from './mosibRouter.js';
export * from './unifiedOptimizationEngine.js';
export * from './fleetLearningEngine.js';
export * from './editors/governanceFence.js';
export * from './editors/behavioralEditor.js';
export * from './editors/domainKnowledgeEditor.js';
export {
  ConcurrencyBenchmarkRunner,
  compareBenchmarkReports,
  DEFAULT_CONCURRENCY_LEVELS,
} from './concurrencyBenchmarkRunner.js';
export type {
  BenchmarkExecutionMode,
  LatencyDistribution,
  MemorySnapshotDelta,
  TokenUsageMetrics,
  ConcurrencyLevelBenchmarkResult,
  SubsystemMicrobenchmarkMetrics,
  BenchmarkSuiteRunReport,
  BenchmarkComparisonSummary,
} from './concurrencyBenchmarkRunner.js';
export {
  PerformanceRegressionGate,
  evaluatePerformanceGate,
  summarizeSamples,
  welchTTest,
  mannWhitneyUTest,
} from './performanceGate.js';
export type {
  PerformanceMetricCategory,
  PerformanceGateStatus,
  LatencySummaryMetrics,
  MemorySummaryMetrics,
  ThroughputSummaryMetrics,
  CorrectnessMetrics,
  PerformanceSnapshot,
  PerformanceGateOptions,
  PerformanceGateCheck,
  PerformanceGateVerdict,
} from './performanceGate.js';

export interface EvaluationOptions {
  /** If set, the task is only successful when each of these files changed. */
  expectedFiles?: string[];
  /** Expected evidence criteria, e.g. ["file_exists: src/main.cpp", "check_passed: test", "no_errors"] */
  expectedEvidence?: string[];
  /** Project or worktree root for verifying file existence on disk. */
  projectRoot?: string;
  /** Whether code modification is explicitly required for success. */
  mutationRequired?: boolean;
  /** Files that must NOT be modified. */
  protectedFiles?: string[];
  /** Acceptance contract defining required evidence types (BUILD, TEST, RUN, STATIC_CHECK). */
  acceptanceContract?: AcceptanceContract;
}

export interface VerifierParams {
  workspaceRevision: number;
  acceptanceContract: AcceptanceContract;
  evidence: VerificationEvidence[];
}

export interface VerifierResult {
  passed: boolean;
  reasons: string[];
  latestSuccessfulBuildRevision: number | null;
  latestSuccessfulTestRevision: number | null;
}

export const verifier = {
  verify(params: VerifierParams): VerifierResult {
    const reasons: string[] = [];
    let passed = true;

    const buildEvidences = params.evidence.filter((e) => e.type === 'BUILD');
    const successfulBuilds = buildEvidences.filter(evidencePassed);
    let latestSuccessfulBuildRevision: number | null = null;
    if (successfulBuilds.length > 0) {
      latestSuccessfulBuildRevision = Math.max(...successfulBuilds.map((e) => e.revision));
    }

    const testEvidences = params.evidence.filter((e) => e.type === 'TEST');
    const successfulTests = testEvidences.filter(evidencePassed);
    let latestSuccessfulTestRevision: number | null = null;
    if (successfulTests.length > 0) {
      latestSuccessfulTestRevision = Math.max(...successfulTests.map((e) => e.revision));
    }

    for (const required of params.acceptanceContract.requiredEvidence) {
      if (oracleSatisfied(params.evidence, params.workspaceRevision, required)) {
        reasons.push(`evidence verified: ${required} passed for revision ${params.workspaceRevision}`);
      } else {
        passed = false;
        const historical = params.evidence.some(e => (e.oracle ?? e.type) === required && evidencePassed(e) && (e.workspaceRevision ?? e.revision) < params.workspaceRevision);
        const code = historical ? `${required}_EVIDENCE_STALE` : required === 'BUILD' ? 'NO_BUILD_EVIDENCE' : `${required}_EVIDENCE_MISSING`;
        reasons.push(`${code}: No current all-passing ${required} evidence for revision ${params.workspaceRevision}`);
      }
    }
    for (const id of missingAcceptanceCriteria(params.acceptanceContract, params.evidence, params.workspaceRevision)) {
      passed = false;
      reasons.push(`ACCEPTANCE_EVIDENCE_MISSING: ${id}`);
    }

    return { passed, reasons, latestSuccessfulBuildRevision, latestSuccessfulTestRevision };
  },
};

/**
 * Deterministic post-execution evaluation:
 * - expected files changed (when the task declared them)
 * - expected evidence satisfied (file existence, check success, error freedom)
 * - every executed check (test / lint / typecheck / build) passed
 * - no fatal errors were recorded during execution
 * - acceptance contract satisfied by external evidence bound to current revision
 *
 * Model claims in prose or summaries are hypotheses, never evidence.
 */
/**
 * Derives a revision timeline purely from an ExecutionRecord's event log, for
 * records that were not produced by ExecutionEngine (and so carry no
 * `workspaceState`). Each `files.changed` event is a physical mutation and
 * advances the revision; a `check.completed` event is bound to the revision
 * in effect at the moment it occurred, so a check that ran before a later
 * mutation is stale relative to the final revision.
 */
function deriveEventRevisions(events: ExecutionRecord['events']): {
  currentRevision: number;
  checkRevision: Map<string, number>;
} {
  const sorted = [...events].sort((a, b) => a.timestamp.getTime() - b.timestamp.getTime());
  let revision = 0;
  const checkRevision = new Map<string, number>();
  for (const event of sorted) {
    if (event.type === 'files.changed') {
      revision += 1;
    } else if (event.type === 'check.completed') {
      const name = (event.data as { name?: string } | undefined)?.name;
      if (name) {
        checkRevision.set(name, revision);
      }
    }
  }
  return { currentRevision: revision, checkRevision };
}

const CHECK_TOOL_NAMES = new Set(['test', 'build', 'lint', 'typecheck']);
const HARD_POLICY_DENIAL_RULES = new Set([
  'shell-dangerous-deny',
  'network-default-deny',
  'filesystem-outside-deny',
  'git-push-deny',
  'isolation-unavailable',
  'unknown-tool',
  'mcp-explicit-approval',
  'spec-write-fence-deny',
  'spec-approval-human-only-deny',
]);

function toTimestampMs(value: Date | string | number | undefined): number | undefined {
  if (value === undefined) return undefined;
  const ms = new Date(value).getTime();
  return Number.isFinite(ms) ? ms : undefined;
}

function isHardPolicyDenial(call: ToolCallRecord): boolean {
  if (call.policyEffect !== 'deny') return false;
  const rule = call.policyRule;
  if (typeof rule !== 'string' || !rule) return false;
  if (HARD_POLICY_DENIAL_RULES.has(rule)) return true;
  return /(?:^|-)deny$/i.test(rule) && !rule.includes('ask');
}

function isCheckPassed(check: CheckRunRecord): boolean {
  return 'ok' in check ? check.ok : Boolean((check as { passed?: boolean }).passed);
}

/**
 * Returns the latest timestamp (ms) of a passing verification check at `currentRevision`
 * within the current attempt (`>= resumedAt`), or `undefined` when checks carry no timestamps.
 */
function getLatestPassingCurrentCheckAt(params: {
  currentRevision: number;
  currentEvidence: readonly VerificationEvidence[];
  events: ExecutionRecord['events'] | undefined;
  toolCalls: readonly ToolCallRecord[] | undefined;
  eventDerived: boolean;
  resumedAt: number;
}): number | undefined {
  let latest: number | undefined;
  const updateLatest = (ts: number | undefined): void => {
    if (ts !== undefined && ts >= params.resumedAt && (latest === undefined || ts > latest)) {
      latest = ts;
    }
  };

  for (const ev of params.currentEvidence) {
    if (evidencePassed(ev)) {
      updateLatest(toTimestampMs(ev.completedAt));
    }
  }

  const sortedEvents = [...(params.events ?? [])].sort(
    (a, b) => (toTimestampMs(a.timestamp) ?? 0) - (toTimestampMs(b.timestamp) ?? 0),
  );
  let lastMutationAt = -Infinity;
  for (const event of sortedEvents) {
    const eventType = event.eventType ?? event.type;
    if (
      eventType === 'files.changed' ||
      eventType === 'workspace.mutated' ||
      eventType === 'workspace.revision_changed' ||
      eventType === 'workspace.revision.changed'
    ) {
      const eventAt = toTimestampMs(event.timestamp);
      if (eventAt !== undefined && eventAt >= params.resumedAt && eventAt > lastMutationAt) {
        lastMutationAt = eventAt;
      }
    }
  }

  let eventRev = 0;
  for (const event of sortedEvents) {
    const eventType = event.eventType ?? event.type;
    const eventAt = toTimestampMs(event.timestamp);
    if (eventType === 'files.changed') {
      eventRev += 1;
      continue;
    }
    const data = event.data as { ok?: unknown; workspaceRevision?: unknown } | undefined;
    if (eventType === 'check.completed') {
      const revMatches = typeof data?.workspaceRevision === 'number'
        ? data.workspaceRevision === params.currentRevision
        : params.eventDerived
          ? eventRev === params.currentRevision
          : (eventAt === undefined || eventAt >= lastMutationAt);
      if (data?.ok !== false && revMatches) {
        updateLatest(eventAt);
      }
    } else if (eventType === 'build.completed' || eventType === 'test.completed') {
      const revMatches = typeof data?.workspaceRevision === 'number'
        ? data.workspaceRevision === params.currentRevision
        : (eventAt === undefined || eventAt >= lastMutationAt);
      if (data?.ok === true && revMatches) {
        updateLatest(eventAt);
      }
    }
  }

  for (const call of params.toolCalls ?? []) {
    if (!CHECK_TOOL_NAMES.has(call.tool) || !call.ok) continue;
    const callAt = toTimestampMs(call.at);
    if (callAt !== undefined && callAt >= lastMutationAt) {
      updateLatest(callAt);
    }
  }

  return latest;
}

/**
 * Evaluates whether any `shell` command in the current attempt ended in an unresolved
 * failure or policy denial. An earlier exploratory failure or non-dangerous ask-escalation
 * denial (such as invoking `node --test` directly before switching to the `test` tool)
 * is resolved once verification checks pass on the current revision.
 */
function hasUnresolvedShellFailure(params: {
  record: Pick<ExecutionRecord, 'checks'> & Partial<Pick<ExecutionRecord, 'events' | 'workspaceState' | 'toolCalls'>>;
  checks: readonly CheckRunRecord[];
  evidenceList: readonly VerificationEvidence[];
  currentRevision: number;
  eventDerived: boolean;
}): boolean {
  const resumed = [...(params.record.events ?? [])].reverse().find(e => (e.eventType ?? e.type) === 'execution.resumed');
  const resumedAt = resumed ? (toTimestampMs(resumed.timestamp) ?? -Infinity) : -Infinity;

  const isRevisionTracked = Boolean(params.record.workspaceState && params.record.workspaceState.revision > 0) || params.eventDerived;
  const currentEvidence = params.evidenceList.filter((e) => (e.workspaceRevision ?? e.revision) === params.currentRevision);
  const allCurrentChecksPassed =
    params.checks.length > 0 &&
    (isRevisionTracked
      ? currentEvidence.length > 0 && currentEvidence.every(evidencePassed)
      : params.checks.every(isCheckPassed) && (currentEvidence.length === 0 || currentEvidence.every(evidencePassed)));

  const latestPassingCurrentCheckAt = allCurrentChecksPassed
    ? getLatestPassingCurrentCheckAt({
        currentRevision: params.currentRevision,
        currentEvidence,
        events: params.record.events,
        toolCalls: params.record.toolCalls,
        eventDerived: params.eventDerived,
        resumedAt,
      })
    : undefined;

  const shellOutcomes = new Map<string, { ok: boolean; call: ToolCallRecord; atMs: number | undefined }>();
  for (const call of params.record.toolCalls ?? []) {
    const callAtMs = toTimestampMs(call.at);
    if (call.tool !== 'shell' || (callAtMs !== undefined && callAtMs < resumedAt)) continue;
    const input = call.input as { command?: unknown; cwd?: unknown } | undefined;
    if (typeof input?.command !== 'string') continue;
    if (params.checks.some(check => check.command === input.command)) continue;
    shellOutcomes.set(JSON.stringify([input.command, input.cwd ?? '']), {
      ok: call.ok,
      call,
      atMs: callAtMs,
    });
  }

  return [...shellOutcomes.values()].some((outcome) => {
    if (outcome.ok) return false;
    if (!allCurrentChecksPassed || isHardPolicyDenial(outcome.call)) return true;
    if (latestPassingCurrentCheckAt === undefined) return false;
    return outcome.atMs === undefined || outcome.atMs > latestPassingCurrentCheckAt;
  });
}

/**
 * Errors belonging to the attempt being evaluated. A resumed execution keeps earlier
 * attempts' errors as history; its `execution.resumed` event records how many existed
 * when it resumed, and only errors after the latest resumption decide this attempt.
 */
export function currentAttemptErrors(record: Pick<ExecutionRecord, 'errors'> & Partial<Pick<ExecutionRecord, 'events'>>): string[] {
  const resumed = [...(record.events ?? [])].reverse().find((e) => (e.eventType ?? e.type) === 'execution.resumed');
  const before = (resumed?.data as { errorsBefore?: unknown } | undefined)?.errorsBefore;
  return (typeof before === 'number' ? record.errors?.slice(before) : record.errors) ?? [];
}

export function evaluateExecution(
  record: Pick<ExecutionRecord, 'filesChanged' | 'checks' | 'errors'> &
    Partial<Pick<ExecutionRecord, 'execution' | 'events' | 'workspaceState' | 'evidence' | 'acceptanceContract' | 'task' | 'result' | 'executionContract' | 'toolCalls'>>,
  options: EvaluationOptions = {},
): EvaluationResult {
  const errors = currentAttemptErrors(record);
  const reasons: string[] = [];
  const checks: CheckRunRecord[] = [...record.checks];
  const evidenceList: VerificationEvidence[] = record.evidence ? [...record.evidence] : [];

  // When ExecutionEngine has already tracked workspaceState, trust it. Otherwise, for a
  // standalone record that only carries an event log, derive revision progression from
  // the ordering of files.changed vs. check.completed events.
  const eventDerived =
    !record.workspaceState && record.events && record.events.length > 0
      ? deriveEventRevisions(record.events)
      : null;

  const currentRevision =
    record.workspaceState?.revision ?? eventDerived?.currentRevision ?? ((record.filesChanged?.length ?? 0) > 0 ? 1 : 0);

  // If evidenceList is empty but checks exist, construct baseline evidence bound to the
  // revision each check actually ran at (event-derived when available, else currentRevision).
  if (evidenceList.length === 0 && checks.length > 0) {
    for (const check of checks) {
      const evidenceType: EvidenceType | undefined =
        check.name === 'build' ? 'BUILD' :
        check.name === 'test' ? 'TEST' :
        check.name === 'lint' || check.name === 'typecheck' ? 'STATIC_CHECK' : undefined;
      if (evidenceType) {
        const boundRevision = eventDerived?.checkRevision.get(check.name) ?? currentRevision;
        evidenceList.push({
          id: `evd-${check.name}-${boundRevision}`,
          type: evidenceType,
          revision: boundRevision,
          command: check.command,
          exitCode: check.ok ? 0 : 1,
          durationMs: check.durationMs,
          output: check.output,
        });
      }
    }
  }

  const buildEvidences = evidenceList.filter((e) => e.type === 'BUILD');
  const successfulBuilds = buildEvidences.filter(evidencePassed);
  let latestSuccessfulBuildRevision: number | null = null;
  if (successfulBuilds.length > 0) {
    latestSuccessfulBuildRevision = Math.max(...successfulBuilds.map((e) => e.revision));
  }

  let success = true;

  const executionStatus = record.execution?.status;
  if (executionStatus === 'failed' || executionStatus === 'cancelled') {
    success = false;
    reasons.push(`execution status is ${executionStatus}`);
  }

  // Ordinary shell failures are not necessarily build/test checks. A model's
  // done message cannot erase them. A successful retry of the same command can;
  // an earlier exploratory shell failure or non-dangerous ask-escalation denial
  // (e.g. trying `node --test` directly before running the dedicated `test` tool)
  // is also resolved once verification checks pass on the current revision.
  // Revision-aware checks retain their existing recovery rules below.
  if (hasUnresolvedShellFailure({
    record,
    checks,
    evidenceList,
    currentRevision,
    eventDerived: Boolean(eventDerived),
  })) {
    success = false;
    reasons.push('unresolved shell command failure or policy denial');
  }

  // 1. Acceptance contract evaluation
  const contract = record.executionContract?.acceptance
    ?? options.acceptanceContract
    ?? record.acceptanceContract
    ?? record.task?.acceptanceContract;

  if (contract && contract.requiredEvidence && contract.requiredEvidence.length > 0) {
    const contractResult = verifier.verify({
      workspaceRevision: currentRevision,
      acceptanceContract: contract,
      evidence: evidenceList,
    });
    if (!contractResult.passed) {
      success = false;
    }
    reasons.push(...contractResult.reasons);
  }

  const mutationRequired =
    options.mutationRequired ??
    (record.task as { mutationRequired?: boolean; requirements?: { mutationRequired?: boolean } } | undefined)?.mutationRequired ??
    (record.task as { requirements?: { mutationRequired?: boolean } } | undefined)?.requirements?.mutationRequired ??
    (record as { executionContract?: { mutationRequired?: boolean; requirements?: { mutationRequired?: boolean } } }).executionContract?.mutationRequired ??
    (record as { executionContract?: { requirements?: { mutationRequired?: boolean } } }).executionContract?.requirements?.mutationRequired;
  if (mutationRequired === true && record.filesChanged.length === 0) {
    success = false;
    reasons.push('mutation required: task requires code modification but no files changed');
  }

  if (options.protectedFiles && options.protectedFiles.length > 0) {
    const changed = record.filesChanged.map((f) => f.replace(/\\/g, '/'));
    const violated = options.protectedFiles.filter(protectedFile => {
      const normalized = protectedFile.replace(/\\/g, '/');
      return changed.some((c) => c === normalized || c.endsWith(`/${normalized}`));
    });
    if (violated.length > 0) {
      success = false;
      reasons.push(`PROTECTED_FIXTURE_MODIFIED: agent modified protected files: ${violated.join(', ')}`);
    }
  }

  if (options.expectedFiles && options.expectedFiles.length > 0) {
    const changed = record.filesChanged.map((f) => f.replace(/\\/g, '/'));
    const missing = options.expectedFiles.filter((expected) => {
      const normalized = expected.replace(/\\/g, '/');
      return !changed.some((c) => c === normalized || c.endsWith(`/${normalized}`));
    });
    if (missing.length > 0) {
      success = false;
      reasons.push(`expected files were not changed: ${missing.join(', ')}`);
    } else {
      reasons.push(`all expected files changed: ${options.expectedFiles.join(', ')}`);
    }
  } else if (record.filesChanged.length > 0) {
    reasons.push(`files changed: ${record.filesChanged.length}`);
  } else {
    reasons.push('no files changed');
  }

  // Verify expected evidence criteria
  if (options.expectedEvidence && options.expectedEvidence.length > 0) {
    const changed = record.filesChanged.map((f) => f.replace(/\\/g, '/'));
    for (const evidence of options.expectedEvidence) {
      const trimmed = evidence.trim();
      if (!trimmed) continue;

      if (trimmed.startsWith('file_exists:') || trimmed.startsWith('source_file_exists:')) {
        const target = trimmed.replace(/^(source_)?file_exists:\s*/, '').trim();
        const normalized = target.replace(/\\/g, '/');
        const inChanged = changed.some((c) => c === normalized || c.endsWith(`/${normalized}`));
        const onDisk = options.projectRoot ? fs.existsSync(path.resolve(options.projectRoot, target)) : false;
        if (!inChanged && !onDisk) {
          success = false;
          reasons.push(`evidence missing: file '${target}' does not exist`);
        } else {
          reasons.push(`evidence verified: file '${target}' exists`);
        }
      } else if (trimmed.startsWith('file_changed:')) {
        const target = trimmed.replace(/^file_changed:\s*/, '').trim();
        const normalized = target.replace(/\\/g, '/');
        const inChanged = changed.some((c) => c === normalized || c.endsWith(`/${normalized}`));
        if (!inChanged) {
          success = false;
          reasons.push(`evidence missing: file '${target}' was not changed`);
        } else {
          reasons.push(`evidence verified: file '${target}' was changed`);
        }
      } else if (trimmed.startsWith('check_passed:') || trimmed.startsWith('check_ok:')) {
        const checkName = trimmed.replace(/^check_(passed|ok):\s*/, '').trim();
        const found = checks.find((c) => c.name === checkName);
        if (!found || !found.ok) {
          success = false;
          reasons.push(`evidence missing: check '${checkName}' did not pass`);
        } else {
          reasons.push(`evidence verified: check '${checkName}' passed`);
        }
      } else if (trimmed === 'no_errors') {
        if (errors.length > 0) {
          success = false;
          reasons.push(`evidence missing: errors were recorded (${errors.length})`);
        } else {
          reasons.push('evidence verified: no errors recorded');
        }
      } else if (trimmed === 'exit_code_zero' || trimmed === 'checks_pass') {
        if (checks.length === 0) {
          success = false;
          reasons.push('evidence missing: no checks were executed to verify against');
        } else {
          // If workspaceState exists (revision > 0) or a revision was derived from the event
          // log, check whether evidence at the current revision exists.
          if ((record.workspaceState && record.workspaceState.revision > 0) || eventDerived) {
            const currentChecks = evidenceList.filter((e) => e.revision === currentRevision);
            if (currentChecks.length === 0) {
              success = false;
              reasons.push('evidence missing: BUILD_EVIDENCE_STALE: checks were not run on current revision');
            } else {
              const failedCurrent = currentChecks.filter((e) => e.exitCode !== 0);
              if (failedCurrent.length > 0) {
                success = false;
                reasons.push(`evidence missing: checks failed: ${failedCurrent.map((c) => c.type).join(', ')}`);
              } else {
                reasons.push('evidence verified: all checks passed');
              }
            }
          } else {
            const failedChecks = checks.filter((c) => !c.ok);
            if (failedChecks.length > 0) {
              success = false;
              reasons.push(`evidence missing: checks failed: ${failedChecks.map((c) => c.name).join(', ')}`);
            } else {
              reasons.push('evidence verified: all checks passed');
            }
          }
        }
      } else if (trimmed === 'mutation_required' || trimmed === 'requires_mutation') {
        if (record.filesChanged.length === 0) {
          success = false;
          reasons.push('evidence missing: mutation required but no files were changed');
        } else {
          reasons.push(`evidence verified: files were changed (${record.filesChanged.length})`);
        }
      } else if (trimmed === 'source_contains_cpp') {
        // Only look at files the agent actually touched — guessing a hardcoded
        // filename like 'main.cpp' here means this check can fail even when the
        // agent correctly wrote e.g. quick_sort.cpp, since expectedArtifacts is
        // the sole mechanism responsible for pinning a required filename.
        const cppFile = changed.find((f) => f.endsWith('.cpp') || f.endsWith('.cc') || f.endsWith('.cxx'));
        if (!cppFile) {
          success = false;
          reasons.push('evidence missing: no C++ source file found');
        } else {
          reasons.push(`evidence verified: C++ source file '${cppFile}' exists`);
        }
      } else if (trimmed === 'compilation_succeeds') {
        const buildAtCurrent = successfulBuilds.find((b) => b.revision === currentRevision);
        if (buildAtCurrent) {
          reasons.push('evidence verified: compilation succeeded');
        } else {
          success = false;
          if (latestSuccessfulBuildRevision !== null) {
            reasons.push(
              `evidence missing: BUILD_EVIDENCE_STALE: build evidence is stale (latest successful build was revision ${latestSuccessfulBuildRevision}, current workspace revision is ${currentRevision})`,
            );
          } else {
            const failedBuild = buildEvidences.find((b) => b.revision === currentRevision && b.exitCode !== 0);
            if (failedBuild) {
              reasons.push('evidence missing: compilation did not succeed');
            } else {
              reasons.push(
                `evidence missing: NO_BUILD_EVIDENCE: no successful build exists for current workspace revision ${currentRevision}`,
              );
            }
          }
        }
      }
    }
  }

  // Check failure detection: a check that failed on an earlier revision
  // and was subsequently superseded by a passing check on a later revision
  // does not fail the execution. Only un-repaired failures fail the execution.
  if (record.workspaceState && record.workspaceState.revision > 0) {
    const failedCurrent = evidenceList.filter((e) => e.revision === currentRevision && e.exitCode !== 0);
    if (failedCurrent.length > 0) {
      success = false;
      reasons.push(`failed checks: ${failedCurrent.map((c) => `${c.type} (${c.command ?? ''})`).join(', ')}`);
    } else if (checks.length > 0) {
      reasons.push(`checks passed for current revision (${checks.map((c) => c.name).join(', ')})`);
    }
  } else {
    const failed = checks.filter((check) => !('ok' in check ? check.ok : (check as any).passed));
    if (failed.length > 0) {
      success = false;
      reasons.push(`failed checks: ${failed.map((c) => `${c.name} (${c.command})`).join(', ')}`);
    } else if (checks.length > 0) {
      reasons.push(`all ${checks.length} checks passed (${checks.map((c) => c.name).join(', ')})`);
    } else {
      reasons.push('no checks were executed');
    }
  }

  if (errors.length > 0) {
    success = false;
    reasons.push(`${errors.length} error(s) recorded during execution`);
  }

  return {
    success,
    reasons,
    filesChanged: record.filesChanged,
    checks,
    evaluatedAt: new Date(),
    workspaceRevision: currentRevision,
    latestSuccessfulBuildRevision,
    evidence: evidenceList,
  };
}
