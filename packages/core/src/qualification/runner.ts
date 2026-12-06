import { createHash, randomUUID } from 'node:crypto';

export type QualificationScope =
  | 'all'
  | 'quick'
  | 'standard'
  | 'exhaustive'
  | 'release'
  | 'commands'
  | 'journeys'
  | 'faults'
  | 'acceptance'
  | 'models'
  | 'fleet'
  | 'performance'
  | 'security'
  | 'interfaces'
  | 'update'
  | 'regressions'
  | `subsystem:${string}`
  | `command:${string}`;

export type QualificationTestStatus =
  | 'PASS'
  | 'FAIL'
  | 'UNTESTED'
  | 'BLOCKED'
  | 'SKIPPED_UNSAFE';

export type QualificationSeverity = 'P0' | 'P1' | 'P2' | 'P3';

export type QualificationRunState =
  | 'PENDING'
  | 'RUNNING'
  | 'PAUSED'
  | 'CANCELLED'
  | 'COMPLETED'
  | 'FAILED';

export interface QualificationRunOptions {
  scope?: QualificationScope;
  localOnly?: boolean;
  distributed?: boolean;
  node?: string;
  model?: string;
  provider?: string;
  parallel?: number;
  timeoutMs?: number;
  budget?: number;
  severity?: QualificationSeverity;
  dryRun?: boolean;
  failFast?: boolean;
  continueOnError?: boolean;
  maxRetries?: number;
  detail?: boolean;
  executorPrincipalId?: string;
  verifierPrincipalId?: string;
  outputDir?: string;
  workingDir?: string;
  resumeRunId?: string;
}

export interface DeterministicAssertionSpec {
  type: 'exit_code' | 'json_schema' | 'checksum' | 'numeric';
  expectedExitCode?: number;
  actualExitCode?: number;
  payload?: unknown;
  requiredKeys?: string[];
  expectedSha256?: string;
  actualSha256?: string;
  operator?: 'eq' | 'ne' | 'lt' | 'lte' | 'gt' | 'gte';
  actualNumber?: number;
  expectedNumber?: number;
}

export interface QualificationTestCase {
  id: string;
  name: string;
  scope: string;
  severity: QualificationSeverity;
  mandatory?: boolean;
  isRegression?: boolean;
  estimatedMs?: number;
  assertion?: DeterministicAssertionSpec;
  execute?: (ctx: { dryRun: boolean; timeoutMs: number }) => Promise<{
    passed: boolean;
    durationMs: number;
    message?: string;
    metrics?: Record<string, number>;
    model?: string;
    node?: string;
  }>;
}

export interface QualificationEvidenceRecord {
  index: number;
  runId: string;
  testId: string;
  status: QualificationTestStatus;
  severity: QualificationSeverity;
  mandatory: boolean;
  isRegression: boolean;
  durationMs: number;
  timestamp: string;
  executorPrincipalId: string;
  verifierPrincipalId: string;
  message?: string;
  metrics?: Record<string, number>;
  model?: string;
  node?: string;
  prevHash: string;
  recordHash: string;
}

export interface FilAdjudicationResult {
  adjudicated: boolean;
  passed: boolean;
  executorPrincipalId: string;
  verifierPrincipalId: string;
  reason: string;
}

export interface ShahReleaseGateResult {
  passed: boolean;
  blockedReasons: string[];
  mandatoryPassed: number;
  mandatoryTotal: number;
  p0Defects: number;
  p1Defects: number;
}

export interface QualificationRunResult {
  runId: string;
  scope: QualificationScope;
  state: QualificationRunState;
  startedAt: string;
  finishedAt?: string;
  options: QualificationRunOptions;
  completedTestIds: string[];
  records: QualificationEvidenceRecord[];
  adjudication: FilAdjudicationResult;
  releaseGate: ShahReleaseGateResult;
  totalInventoryCount: number;
}

export interface RunComparison {
  runA: string;
  runB: string;
  newlyFailing: string[];
  newlyPassing: string[];
  unchangedCount: number;
}

export const QUICK_TIME_BUDGET_MS = 60_000;

export function runDeterministicAssertion(spec: DeterministicAssertionSpec): {
  passed: boolean;
  reason: string;
} {
  switch (spec.type) {
    case 'exit_code': {
      const expected = spec.expectedExitCode ?? 0;
      const passed = spec.actualExitCode === expected;
      return {
        passed,
        reason: passed
          ? `Exit code ${spec.actualExitCode} matched ${expected}`
          : `Expected exit code ${expected}, got ${spec.actualExitCode}`,
      };
    }
    case 'json_schema': {
      const obj = spec.payload;
      if (typeof obj !== 'object' || obj === null || Array.isArray(obj)) {
        return { passed: false, reason: 'Payload is not a JSON object' };
      }
      const missing = (spec.requiredKeys ?? []).filter(
        (k) => !(k in (obj as Record<string, unknown>)),
      );
      return {
        passed: missing.length === 0,
        reason:
          missing.length === 0
            ? 'All required JSON keys present'
            : `Missing JSON keys: ${missing.join(', ')}`,
      };
    }
    case 'checksum': {
      const passed =
        Boolean(spec.expectedSha256) &&
        spec.expectedSha256 === spec.actualSha256;
      return {
        passed,
        reason: passed
          ? 'SHA-256 checksum matched'
          : `Checksum mismatch: expected ${spec.expectedSha256}, got ${spec.actualSha256}`,
      };
    }
    case 'numeric': {
      const a = spec.actualNumber ?? NaN;
      const b = spec.expectedNumber ?? NaN;
      if (Number.isNaN(a) || Number.isNaN(b)) {
        return { passed: false, reason: 'Numeric comparison received NaN' };
      }
      const op = spec.operator ?? 'eq';
      const ops: Record<string, boolean> = {
        eq: a === b,
        ne: a !== b,
        lt: a < b,
        lte: a <= b,
        gt: a > b,
        gte: a >= b,
      };
      const passed = Boolean(ops[op]);
      return {
        passed,
        reason: `${a} ${op} ${b} => ${passed}`,
      };
    }
  }
}

export function evaluateReleaseQualificationGate(
  run: Pick<QualificationRunResult, 'records'>,
): ShahReleaseGateResult {
  const mandatory = run.records.filter((r) => r.mandatory);
  const mandatoryPassed = mandatory.filter((r) => r.status === 'PASS').length;
  const p0Defects = run.records.filter(
    (r) => r.status === 'FAIL' && r.severity === 'P0',
  ).length;
  const p1Defects = run.records.filter(
    (r) => r.status === 'FAIL' && r.severity === 'P1',
  ).length;

  const blockedReasons: string[] = [];
  if (mandatoryPassed < mandatory.length) {
    blockedReasons.push(
      `Mandatory gates incomplete: ${mandatoryPassed}/${mandatory.length}`,
    );
  }
  if (p0Defects > 0) {
    blockedReasons.push(`P0 defects present: ${p0Defects}`);
  }
  if (p1Defects > 0) {
    blockedReasons.push(`P1 defects present: ${p1Defects}`);
  }

  return {
    passed: blockedReasons.length === 0,
    blockedReasons,
    mandatoryPassed,
    mandatoryTotal: mandatory.length,
    p0Defects,
    p1Defects,
  };
}

export class UnifiedQualificationEngine {
  private readonly runs = new Map<string, QualificationRunResult>();
  private readonly controlFlags = new Map<string, 'PAUSED' | 'CANCELLED'>();

  constructor(private readonly defaultTests: QualificationTestCase[] = []) {}

  public async run(
    options: QualificationRunOptions = {},
    tests: QualificationTestCase[] = this.defaultTests,
  ): Promise<QualificationRunResult> {
    const scope: QualificationScope = options.scope ?? 'all';
    const runId = options.resumeRunId ?? randomUUID();
    const existing = options.resumeRunId ? this.runs.get(runId) : undefined;

    const executorPrincipalId = options.executorPrincipalId ?? 'executor-agent';
    const verifierPrincipalId = options.verifierPrincipalId ?? 'verifier-fil-agent';

    const selectedTests = this.filterTestsByScope(tests, scope, options.severity);
    const completedSet = new Set(existing?.completedTestIds ?? []);
    const records: QualificationEvidenceRecord[] = [...(existing?.records ?? [])];
    let prevHash =
      records.length > 0 ? records[records.length - 1].recordHash : 'GENESIS';

    const result: QualificationRunResult = existing ?? {
      runId,
      scope,
      state: 'RUNNING',
      startedAt: new Date().toISOString(),
      options,
      completedTestIds: [],
      records,
      adjudication: {
        adjudicated: false,
        passed: false,
        executorPrincipalId,
        verifierPrincipalId,
        reason: 'Pending',
      },
      releaseGate: {
        passed: false,
        blockedReasons: ['Pending'],
        mandatoryPassed: 0,
        mandatoryTotal: 0,
        p0Defects: 0,
        p1Defects: 0,
      },
      totalInventoryCount: selectedTests.length,
    };
    result.state = 'RUNNING';
    this.runs.set(runId, result);
    this.controlFlags.delete(runId);

    const startMs = Date.now();
    const timeBudgetMs =
      scope === 'quick'
        ? Math.min(options.budget ?? QUICK_TIME_BUDGET_MS, QUICK_TIME_BUDGET_MS)
        : options.budget;
    const timeoutMs = options.timeoutMs ?? 30_000;
    const maxRetries = options.maxRetries ?? 0;

    for (const test of selectedTests) {
      if (completedSet.has(test.id)) {
        continue;
      }

      const flag = this.controlFlags.get(runId);
      if (flag === 'PAUSED' || flag === 'CANCELLED') {
        result.state = flag;
        return result;
      }

      if (timeBudgetMs !== undefined && Date.now() - startMs >= timeBudgetMs) {
        const record = this.buildRecord({
          index: records.length,
          runId,
          test,
          status: 'UNTESTED',
          durationMs: 0,
          executorPrincipalId,
          verifierPrincipalId,
          message: `Skipped due to ${scope} time budget (${timeBudgetMs}ms)`,
          prevHash,
        });
        records.push(record);
        prevHash = record.recordHash;
        continue;
      }

      let status: QualificationTestStatus = 'PASS';
      let durationMs = 0;
      let message: string | undefined;
      let metrics: Record<string, number> | undefined;
      let node = options.node;
      let model = options.model;

      if (test.assertion) {
        const det = runDeterministicAssertion(test.assertion);
        status = det.passed ? 'PASS' : 'FAIL';
        message = det.reason;
      } else if (test.execute) {
        let attempts = 0;
        while (attempts <= maxRetries) {
          attempts++;
          try {
            const out = await test.execute({
              dryRun: Boolean(options.dryRun),
              timeoutMs,
            });
            durationMs += out.durationMs;
            message = out.message;
            metrics = out.metrics;
            node = out.node ?? node;
            model = out.model ?? model;
            if (out.passed) {
              status = 'PASS';
              break;
            }
            status = 'FAIL';
          } catch (err) {
            status = 'FAIL';
            message = err instanceof Error ? err.message : String(err);
          }
        }
      }

      const record = this.buildRecord({
        index: records.length,
        runId,
        test,
        status,
        durationMs,
        executorPrincipalId,
        verifierPrincipalId,
        message,
        metrics,
        model,
        node,
        prevHash,
      });
      records.push(record);
      prevHash = record.recordHash;
      completedSet.add(test.id);
      result.completedTestIds = Array.from(completedSet);

      if (status === 'FAIL' && options.failFast && !options.continueOnError) {
        break;
      }
    }

    result.adjudication = this.adjudicate(
      records,
      executorPrincipalId,
      verifierPrincipalId,
    );
    result.releaseGate = evaluateReleaseQualificationGate(result);
    result.state = result.adjudication.passed ? 'COMPLETED' : 'FAILED';
    result.finishedAt = new Date().toISOString();
    this.runs.set(runId, result);
    return result;
  }

  public async resume(
    runId: string,
    tests: QualificationTestCase[] = this.defaultTests,
  ): Promise<QualificationRunResult> {
    const existing = this.runs.get(runId);
    if (!existing) {
      throw new Error(`Qualification run not found: ${runId}`);
    }
    return this.run({ ...existing.options, resumeRunId: runId }, tests);
  }

  public pause(runId: string): boolean {
    if (!this.runs.has(runId)) return false;
    this.controlFlags.set(runId, 'PAUSED');
    return true;
  }

  public cancel(runId: string): boolean {
    if (!this.runs.has(runId)) return false;
    this.controlFlags.set(runId, 'CANCELLED');
    return true;
  }

  public getStatus(runId: string): QualificationRunResult | undefined {
    return this.runs.get(runId);
  }

  public listHistory(): QualificationRunResult[] {
    return Array.from(this.runs.values());
  }

  public compareRuns(runAId: string, runBId: string): RunComparison {
    const runA = this.runs.get(runAId);
    const runB = this.runs.get(runBId);
    if (!runA || !runB) {
      throw new Error(`Cannot compare missing run(s): ${runAId}, ${runBId}`);
    }
    const mapA = new Map(runA.records.map((r) => [r.testId, r.status]));
    const mapB = new Map(runB.records.map((r) => [r.testId, r.status]));
    const newlyFailing: string[] = [];
    const newlyPassing: string[] = [];
    let unchangedCount = 0;

    for (const [id, statusB] of mapB.entries()) {
      const statusA = mapA.get(id);
      if (statusA === statusB) {
        unchangedCount++;
      } else if (statusB === 'FAIL') {
        newlyFailing.push(id);
      } else if (statusB === 'PASS' && statusA === 'FAIL') {
        newlyPassing.push(id);
      }
    }

    return { runA: runAId, runB: runBId, newlyFailing, newlyPassing, unchangedCount };
  }

  private filterTestsByScope(
    tests: QualificationTestCase[],
    scope: QualificationScope,
    severity?: QualificationSeverity,
  ): QualificationTestCase[] {
    return tests.filter((t) => {
      if (severity && t.severity !== severity) return false;
      if (
        scope === 'all' ||
        scope === 'quick' ||
        scope === 'standard' ||
        scope === 'exhaustive' ||
        scope === 'release'
      ) {
        return true;
      }
      return t.scope === scope || t.id.startsWith(scope);
    });
  }

  private adjudicate(
    records: QualificationEvidenceRecord[],
    executorPrincipalId: string,
    verifierPrincipalId: string,
  ): FilAdjudicationResult {
    if (executorPrincipalId === verifierPrincipalId) {
      return {
        adjudicated: false,
        passed: false,
        executorPrincipalId,
        verifierPrincipalId,
        reason: 'FIL independence violation: verifierPrincipalId must differ from executorPrincipalId',
      };
    }
    const failed = records.filter((r) => r.status === 'FAIL').length;
    return {
      adjudicated: true,
      passed: failed === 0,
      executorPrincipalId,
      verifierPrincipalId,
      reason: failed === 0 ? 'All executed tests passed' : `${failed} test(s) failed`,
    };
  }

  private buildRecord(params: {
    index: number;
    runId: string;
    test: QualificationTestCase;
    status: QualificationTestStatus;
    durationMs: number;
    executorPrincipalId: string;
    verifierPrincipalId: string;
    message?: string;
    metrics?: Record<string, number>;
    model?: string;
    node?: string;
    prevHash: string;
  }): QualificationEvidenceRecord {
    const timestamp = new Date().toISOString();
    const payload = JSON.stringify({
      index: params.index,
      runId: params.runId,
      testId: params.test.id,
      status: params.status,
      durationMs: params.durationMs,
      timestamp,
      prevHash: params.prevHash,
    });
    const recordHash = createHash('sha256').update(payload).digest('hex');

    return {
      index: params.index,
      runId: params.runId,
      testId: params.test.id,
      status: params.status,
      severity: params.test.severity,
      mandatory: Boolean(params.test.mandatory),
      isRegression: Boolean(params.test.isRegression),
      durationMs: params.durationMs,
      timestamp,
      executorPrincipalId: params.executorPrincipalId,
      verifierPrincipalId: params.verifierPrincipalId,
      message: params.message,
      metrics: params.metrics,
      model: params.model,
      node: params.node,
      prevHash: params.prevHash,
      recordHash,
    };
  }
}
