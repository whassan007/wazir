import { describe, it, expect, vi } from 'vitest';
import { mkdtemp, rm, readFile, writeFile, mkdir } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import {
  UnifiedQualificationEngine,
  evaluateReleaseQualificationGate,
  QualificationStore,
  QualificationTestRegistry,
  introspectCommanderProgram,
  compareInventoryWithDocs,
  QualificationRepairEngine,
  correlateDiagnostics,
  generateQualificationReportBundle,
  type QualificationTestCase,
  type QualificationEvidenceRecord as RunnerEvidenceRecord,
  type CommanderCommandLike,
  type QualificationTestDefinition,
} from '../src/qualification/index.js';
import type { KeyValueStore } from '../src/persistence/store.js';

function createMemoryKvStore(): {
  store: KeyValueStore;
  rawMap: Map<string, unknown>;
} {
  const rawMap = new Map<string, unknown>();
  const store: KeyValueStore = {
    async get<T>(key: string): Promise<T | undefined> {
      return rawMap.get(key) as T | undefined;
    },
    async put<T>(key: string, value: T): Promise<void> {
      rawMap.set(key, value);
    },
    async delete(key: string): Promise<boolean> {
      return rawMap.delete(key);
    },
    async list(prefix?: string): Promise<Array<{ key: string; value: unknown }>> {
      const results: Array<{ key: string; value: unknown }> = [];
      for (const [k, v] of rawMap.entries()) {
        if (!prefix || k.startsWith(prefix)) {
          results.push({ key: k, value: v });
        }
      }
      return results;
    },
  };
  return { store, rawMap };
}

function makeTestCase(
  id: string,
  overrides: Partial<QualificationTestCase> = {},
): QualificationTestCase {
  return {
    id,
    commandOrCapability: `wazir ${id}`,
    subsystem: 'CLI',
    category: 'command',
    severity: 'P1',
    mandatory: true,
    execute: async () => ({
      passed: true,
      durationMs: 1,
    }),
    ...overrides,
  };
}

describe('UnifiedQualificationEngine lifecycle', () => {
  it('runs tests, records evidence, adjudicates, and updates history & status', async () => {
    const tests = [makeTestCase('cmd-1'), makeTestCase('cmd-2')];
    const engine = new UnifiedQualificationEngine(tests);

    const result = await engine.run({ scope: 'all' });

    expect(result.state).toBe('COMPLETED');
    expect(result.completedTestIds).toEqual(['cmd-1', 'cmd-2']);
    expect(result.records).toHaveLength(2);
    expect(result.adjudication.passed).toBe(true);
    expect(result.releaseGate.passed).toBe(true);

    expect(engine.getStatus(result.runId)?.runId).toBe(result.runId);
    expect(engine.listHistory()).toHaveLength(1);
  });

  it('pauses mid-run and resumes skipping already-completed completedTestIds', async () => {
    const executed: string[] = [];
    const engine = new UnifiedQualificationEngine();

    let capturedRunId = '';
    const tests: QualificationTestCase[] = [
      makeTestCase('t-1', {
        execute: async () => {
          executed.push('t-1');
          const history = engine.listHistory();
          capturedRunId = history[0].runId;
          engine.pause(capturedRunId);
          return { passed: true, durationMs: 1 };
        },
      }),
      makeTestCase('t-2', {
        execute: async () => {
          executed.push('t-2');
          return { passed: true, durationMs: 1 };
        },
      }),
    ];

    const pausedResult = await engine.run({ scope: 'all' }, tests);
    expect(pausedResult.state).toBe('PAUSED');
    expect(pausedResult.completedTestIds).toEqual(['t-1']);
    expect(executed).toEqual(['t-1']);

    const resumedResult = await engine.resume(pausedResult.runId, tests);
    expect(resumedResult.state).toBe('COMPLETED');
    expect(resumedResult.completedTestIds).toEqual(['t-1', 't-2']);
    expect(executed).toEqual(['t-1', 't-2']);
  });

  it('cancels an active run', async () => {
    const engine = new UnifiedQualificationEngine();
    const tests: QualificationTestCase[] = [
      makeTestCase('c-1', {
        execute: async () => {
          const runId = engine.listHistory()[0].runId;
          engine.cancel(runId);
          return { passed: true, durationMs: 1 };
        },
      }),
      makeTestCase('c-2'),
    ];

    const result = await engine.run({ scope: 'all' }, tests);
    expect(result.state).toBe('CANCELLED');
    expect(result.completedTestIds).toEqual(['c-1']);
  });

  it('compares two runs and reports newlyFailing, newlyPassing, and unchangedCount', async () => {
    const engine = new UnifiedQualificationEngine();
    const runA = await engine.run({}, [
      makeTestCase('a', { execute: async () => ({ passed: true, durationMs: 1 }) }),
      makeTestCase('b', { execute: async () => ({ passed: false, durationMs: 1 }) }),
      makeTestCase('c', { execute: async () => ({ passed: true, durationMs: 1 }) }),
    ]);
    const runB = await engine.run({}, [
      makeTestCase('a', { execute: async () => ({ passed: false, durationMs: 1 }) }),
      makeTestCase('b', { execute: async () => ({ passed: true, durationMs: 1 }) }),
      makeTestCase('c', { execute: async () => ({ passed: true, durationMs: 1 }) }),
    ]);

    const diff = engine.compareRuns(runA.runId, runB.runId);
    expect(diff.newlyFailing).toEqual(['a']);
    expect(diff.newlyPassing).toEqual(['b']);
    expect(diff.unchangedCount).toBe(1);
  });
});

describe('QualificationStore hash-chained evidence', () => {
  it('verifies a valid evidence chain and detects tampering', async () => {
    const { store, rawMap } = createMemoryKvStore();
    const qStore = new QualificationStore(store);

    await qStore.createRun('run-chain-1', 'quick', {}, ['t1', 't2']);

    await qStore.appendEvidence('run-chain-1', {
      evidenceId: 'ev-1',
      testId: 't1',
      timestamp: '2026-01-01T00:00:01.000Z',
      command: 'wazir status',
      sanitizedInput: {},
      sanitizedOutput: 'ok',
      expected: 'ok',
      actual: 'ok',
      exitCode: 0,
      machine: 'local',
      gitCommit: 'abc123',
      cliVersion: '1.0.0',
      durationMs: 10,
      resourceUtilization: {},
      verificationResult: 'PASS',
      logs: [],
      executionIds: [],
    });

    await qStore.appendEvidence('run-chain-1', {
      evidenceId: 'ev-2',
      testId: 't2',
      timestamp: '2026-01-01T00:00:02.000Z',
      command: 'wazir doctor',
      sanitizedInput: {},
      sanitizedOutput: 'ok',
      expected: 'ok',
      actual: 'ok',
      exitCode: 0,
      machine: 'local',
      gitCommit: 'abc123',
      cliVersion: '1.0.0',
      durationMs: 15,
      resourceUtilization: {},
      verificationResult: 'PASS',
      logs: [],
      executionIds: [],
    });

    const validCheck = await qStore.verifyEvidenceChain('run-chain-1');
    expect(validCheck.valid).toBe(true);
    expect(validCheck.checkedCount).toBe(2);

    // Tamper with ev-1's sanitizedOutput directly in the underlying KV store
    const ev1Key = 'qualification/evidence/run-chain-1/ev-1';
    const ev1 = rawMap.get(ev1Key) as Record<string, unknown>;
    rawMap.set(ev1Key, { ...ev1, sanitizedOutput: 'TAMPERED' });

    const tamperedCheck = await qStore.verifyEvidenceChain('run-chain-1');
    expect(tamperedCheck.valid).toBe(false);
    expect(tamperedCheck.brokenAtEvidenceId).toBe('ev-1');
    expect(tamperedCheck.reason).toContain('sha256 mismatch');
  });
});

describe('evaluateReleaseQualificationGate', () => {
  const baseRecord = (
    overrides: Partial<RunnerEvidenceRecord>,
  ): RunnerEvidenceRecord => ({
    testId: 't-1',
    status: 'PASS',
    severity: 'P2',
    mandatory: true,
    durationMs: 5,
    timestamp: new Date().toISOString(),
    prevHash: 'GENESIS',
    recordHash: 'hash',
    ...overrides,
  });

  it('passes when all mandatory gates pass and no P0/P1 defects exist', () => {
    const gate = evaluateReleaseQualificationGate({
      records: [
        baseRecord({ testId: 'm1', mandatory: true, status: 'PASS', severity: 'P0' }),
        baseRecord({ testId: 'opt', mandatory: false, status: 'FAIL', severity: 'P2' }),
      ],
    });
    expect(gate.passed).toBe(true);
    expect(gate.blockedReasons).toEqual([]);
  });

  it('rejects on failed mandatory gate, open P0 defect, or open P1 defect', () => {
    const gate = evaluateReleaseQualificationGate({
      records: [
        baseRecord({ testId: 'm1', mandatory: true, status: 'FAIL', severity: 'P0' }),
        baseRecord({ testId: 'm2', mandatory: false, status: 'FAIL', severity: 'P1' }),
      ],
    });
    expect(gate.passed).toBe(false);
    expect(gate.p0Defects).toBe(1);
    expect(gate.p1Defects).toBe(1);
    expect(gate.blockedReasons.length).toBeGreaterThanOrEqual(3);
  });
});

describe('QualificationTestRegistry & Commander introspection', () => {
  it('introspects a Commander-like program and compares inventory with docs', async () => {
    const program: CommanderCommandLike = {
      name: () => 'wazir',
      description: () => 'Wazir CLI',
      commands: [
        {
          name: () => 'status',
          description: () => 'Show status',
          options: [{ flags: '-j, --json', description: 'JSON output' }],
        },
        {
          name: () => 'undocumented-cmd',
          description: () => 'Not in docs',
        },
      ],
    };

    const inventory = introspectCommanderProgram(program);
    expect(inventory.commands.map((c) => c.commandPath)).toEqual([
      'status',
      'undocumented-cmd',
    ]);

    const tempDir = await mkdtemp(path.join(tmpdir(), 'wazir-inv-'));
    try {
      const docPath = path.join(tempDir, 'README.md');
      await writeFile(docPath, 'Use `wazir status` to inspect.', 'utf8');

      const report = await compareInventoryWithDocs(inventory, tempDir);
      expect(report.dispositions.some((d) => d.commandPath === 'status' && d.documentedInDocs)).toBe(true);
      expect(report.undocumentedCommands).toContain('undocumented-cmd');
    } finally {
      await rm(tempDir, { recursive: true, force: true });
    }
  });

  it('populates registry from inventory and filters by profile', () => {
    const program: CommanderCommandLike = {
      name: () => 'wazir',
      description: () => 'Wazir CLI',
      commands: [
        {
          name: () => 'status',
          description: () => 'Show status',
        },
      ],
    };
    const inventory = introspectCommanderProgram(program);
    const registry = new QualificationTestRegistry(inventory);

    expect(registry.getAll().length).toBeGreaterThan(0);
    expect(registry.selectForProfile('commands').length).toBeGreaterThan(0);
    expect(registry.selectForProfile('subsystem:CLI').length).toBeGreaterThan(0);
  });
});

describe('QualificationRepairEngine.runBoundedRepair', () => {
  it('stops with NON_REPRODUCIBLE when defect does not reproduce', async () => {
    const engine = new QualificationRepairEngine();
    const result = await engine.runBoundedRepair({
      defectId: 'def-1',
      reproduce: async () => ({ reproduced: false }),
    });
    expect(result.stopReason).toBe('NON_REPRODUCIBLE');
    expect(result.verified).toBe(false);
  });

  it('stops with VERIFIED_FIX when fix is applied and verified', async () => {
    const engine = new QualificationRepairEngine();
    const updateRegistry = vi.fn(async () => {});
    const result = await engine.runBoundedRepair({
      defectId: 'def-2',
      reproduce: async () => ({ reproduced: true, rootCause: 'typo', affectedFiles: ['a.ts'] }),
      applyMinimalFix: async () => ({ applied: true, regressionTestAdded: true, cost: 1 }),
      verifyFix: async () => ({
        passed: true,
        records: [
          {
            testId: 'def-2',
            status: 'PASS',
            severity: 'P1',
            mandatory: true,
            durationMs: 5,
            timestamp: new Date().toISOString(),
            prevHash: 'GENESIS',
            recordHash: 'h1',
          },
        ],
      }),
      updateRegistry,
    });
    expect(result.stopReason).toBe('VERIFIED_FIX');
    expect(result.verified).toBe(true);
    expect(updateRegistry).toHaveBeenCalledWith('def-2', 'FIXED');
  });

  it('stops with BUDGET_EXHAUSTED when repair cost exceeds budget', async () => {
    const engine = new QualificationRepairEngine();
    const result = await engine.runBoundedRepair({
      defectId: 'def-3',
      budget: 2,
      maxIterations: 5,
      applyMinimalFix: async () => ({ applied: true, regressionTestAdded: true, cost: 3 }),
      verifyFix: async () => ({ passed: false, records: [] }),
    });
    expect(result.stopReason).toBe('BUDGET_EXHAUSTED');
    expect(result.verified).toBe(false);
  });

  it('stops with RETRIES_REACHED when maxRetries is exhausted', async () => {
    const engine = new QualificationRepairEngine();
    const result = await engine.runBoundedRepair({
      defectId: 'def-4',
      maxIterations: 5,
      maxRetries: 1,
      budget: 100,
      applyMinimalFix: async () => ({ applied: true, regressionTestAdded: true, cost: 1 }),
      verifyFix: async () => ({ passed: false, records: [] }),
    });
    expect(result.stopReason).toBe('RETRIES_REACHED');
    expect(result.verified).toBe(false);
  });
});

describe('correlateDiagnostics & generateQualificationReportBundle', () => {
  it('correlates failing/blocked records with raw log lines and writes report bundle', async () => {
    const engine = new UnifiedQualificationEngine([
      makeTestCase('pass-1', { execute: async () => ({ passed: true, durationMs: 1 }) }),
      makeTestCase('fail-1', { execute: async () => ({ passed: false, durationMs: 1 }) }),
    ]);
    const run = await engine.run({ scope: 'all' });

    const correlations = correlateDiagnostics(
      'INFO starting\nERROR fail-1 timed out\nINFO done',
      run.records,
    );
    expect(correlations).toHaveLength(1);
    expect(correlations[0].testId).toBe('fail-1');
    expect(correlations[0].matchedLines).toEqual(['ERROR fail-1 timed out']);

    const outDir = await mkdtemp(path.join(tmpdir(), 'wazir-report-'));
    try {
      const bundle = await generateQualificationReportBundle(run, outDir);
      expect(bundle.metrics.inventoryTotal).toBe(2);
      expect(bundle.metrics.executedCount).toBe(2);
      expect(bundle.metrics.passRateAmongExecuted).toBe(0.5);

      const summary = await readFile(path.join(outDir, 'summary.md'), 'utf8');
      expect(summary).toContain(run.runId);
      const coverage = JSON.parse(
        await readFile(path.join(outDir, 'coverage.json'), 'utf8'),
      );
      expect(coverage.executedCount).toBe(2);
    } finally {
      await rm(outDir, { recursive: true, force: true });
    }
  });
});
