import { createHash } from 'node:crypto';
import type { KeyValueStore } from '@wazir/shared';
import type {
  QualificationEvidenceRecord,
  QualificationHistoryEntry,
  QualificationLifecycleState,
  QualificationOptions,
  QualificationProfile,
  QualificationReleaseVerdict,
  QualificationResultClassification,
  QualificationRunState,
  QualificationTestDefinition,
} from './types.js';

export const GENESIS_EVIDENCE_HASH = '0'.repeat(64);

const RUN_KEY_PREFIX = 'qualification/runs/';
const INDEX_KEY = 'qualification/index';
const REGISTRY_KEY = 'qualification/registry-v1';
const EVIDENCE_KEY_PREFIX = 'qualification/evidence/';
const HISTORY_KEY = 'qualification/history';

const VALID_TRANSITIONS: Record<QualificationLifecycleState, readonly QualificationLifecycleState[]> = {
  DISCOVERING: ['PLANNING', 'FAILED', 'BLOCKED', 'CANCELLED', 'PAUSED'],
  PLANNING: ['QUEUED', 'RUNNING', 'FAILED', 'BLOCKED', 'CANCELLED', 'PAUSED'],
  QUEUED: ['RUNNING', 'PAUSED', 'CANCELLED', 'FAILED', 'BLOCKED'],
  RUNNING: ['VERIFYING', 'REPAIRING', 'PAUSED', 'COMPLETED', 'FAILED', 'BLOCKED', 'CANCELLED'],
  VERIFYING: ['REPAIRING', 'COMPLETED', 'FAILED', 'BLOCKED', 'PAUSED', 'CANCELLED'],
  REPAIRING: ['RUNNING', 'VERIFYING', 'COMPLETED', 'FAILED', 'BLOCKED', 'PAUSED', 'CANCELLED'],
  PAUSED: ['DISCOVERING', 'PLANNING', 'QUEUED', 'RUNNING', 'VERIFYING', 'REPAIRING', 'CANCELLED'],
  COMPLETED: [],
  FAILED: [],
  BLOCKED: ['RUNNING', 'CANCELLED'],
  CANCELLED: [],
};

export interface QualificationIndex {
  runIds: string[];
  latestRunId?: string;
}

export interface PersistedQualificationRegistry {
  version: string;
  updatedAt: string;
  tests: QualificationTestDefinition[];
}

export interface EvidenceChainVerificationResult {
  valid: boolean;
  checkedCount: number;
  brokenAtEvidenceId?: string;
  reason?: string;
}

async function atomicUpdate<T>(
  store: KeyValueStore,
  key: string,
  mutate: (current: T | undefined) => T,
): Promise<T> {
  if (typeof store.update === 'function') {
    return store.update<T>(key, mutate);
  }
  const current = await store.get<T>(key);
  const next = mutate(current);
  await store.put(key, next);
  return next;
}

export function computeEvidenceHash(
  record: Omit<QualificationEvidenceRecord, 'sha256'>,
): string {
  const payload = JSON.stringify({
    evidenceId: record.evidenceId,
    runId: record.runId,
    testId: record.testId,
    timestamp: record.timestamp,
    command: record.command,
    sanitizedInput: record.sanitizedInput,
    sanitizedOutput: record.sanitizedOutput,
    expected: record.expected,
    actual: record.actual,
    exitCode: record.exitCode,
    machine: record.machine,
    model: record.model,
    runtime: record.runtime,
    gitCommit: record.gitCommit,
    cliVersion: record.cliVersion,
    durationMs: record.durationMs,
    resourceUtilization: record.resourceUtilization,
    errorClassification: record.errorClassification,
    verificationResult: record.verificationResult,
    prevHash: record.prevHash,
    logs: record.logs,
    executionIds: record.executionIds,
  });
  return createHash('sha256').update(payload).digest('hex');
}

export class QualificationStore {
  constructor(private readonly store: KeyValueStore) {}

  async createRun(
    runId: string,
    profile: QualificationProfile,
    options: QualificationOptions = {},
    plannedTestIds: string[] = [],
  ): Promise<QualificationRunState> {
    const now = new Date().toISOString();
    const initial: QualificationRunState = {
      runId,
      profile,
      state: 'DISCOVERING',
      options,
      startedAt: now,
      updatedAt: now,
      plannedTestIds,
      completedTestIds: [],
      results: {},
      lastEvidenceHash: GENESIS_EVIDENCE_HASH,
      evidenceCount: 0,
      repairIterations: 0,
    };

    await atomicUpdate<QualificationRunState>(this.store, `${RUN_KEY_PREFIX}${runId}`, (existing) => {
      if (existing) {
        throw new Error(`Qualification run "${runId}" already exists`);
      }
      return initial;
    });

    await atomicUpdate<QualificationIndex>(this.store, INDEX_KEY, (current) => {
      const runIds = current?.runIds ?? [];
      if (!runIds.includes(runId)) {
        runIds.push(runId);
      }
      return { runIds, latestRunId: runId };
    });

    return initial;
  }

  async getRun(runId: string): Promise<QualificationRunState | undefined> {
    return this.store.get<QualificationRunState>(`${RUN_KEY_PREFIX}${runId}`);
  }

  async transitionRunState(
    runId: string,
    nextState: QualificationLifecycleState,
    patch: Partial<
      Pick<
        QualificationRunState,
        'plannedTestIds' | 'verdict' | 'pauseReason' | 'cancelReason' | 'error' | 'repairIterations'
      >
    > = {},
  ): Promise<QualificationRunState> {
    const updated = await atomicUpdate<QualificationRunState>(
      this.store,
      `${RUN_KEY_PREFIX}${runId}`,
      (current) => {
        if (!current) {
          throw new Error(`Qualification run "${runId}" not found`);
        }
        if (current.state !== nextState) {
          const allowed = VALID_TRANSITIONS[current.state] ?? [];
          if (!allowed.includes(nextState)) {
            throw new Error(
              `Invalid qualification state transition: ${current.state} -> ${nextState}`,
            );
          }
        }
        const now = new Date().toISOString();
        const isTerminal =
          nextState === 'COMPLETED' || nextState === 'FAILED' || nextState === 'CANCELLED';
        return {
          ...current,
          ...patch,
          state: nextState,
          updatedAt: now,
          completedAt: isTerminal ? now : current.completedAt,
        };
      },
    );

    if (
      updated.state === 'COMPLETED' ||
      updated.state === 'FAILED' ||
      updated.state === 'CANCELLED'
    ) {
      await this.recordHistory(updated);
    }

    return updated;
  }

  async recordTestResult(
    runId: string,
    testId: string,
    classification: QualificationResultClassification,
  ): Promise<{ run: QualificationRunState; duplicate: boolean }> {
    let duplicate = false;
    const run = await atomicUpdate<QualificationRunState>(
      this.store,
      `${RUN_KEY_PREFIX}${runId}`,
      (current) => {
        if (!current) {
          throw new Error(`Qualification run "${runId}" not found`);
        }
        if (current.completedTestIds.includes(testId)) {
          duplicate = true;
          return current;
        }
        return {
          ...current,
          completedTestIds: [...current.completedTestIds, testId],
          results: {
            ...current.results,
            [testId]: classification,
          },
          updatedAt: new Date().toISOString(),
        };
      },
    );
    return { run, duplicate };
  }

  async hasCompletedTest(runId: string, testId: string): Promise<boolean> {
    const run = await this.getRun(runId);
    return run ? run.completedTestIds.includes(testId) : false;
  }

  async appendEvidence(
    runId: string,
    evidence: Omit<QualificationEvidenceRecord, 'sha256' | 'prevHash' | 'runId'>,
  ): Promise<QualificationEvidenceRecord> {
    const run = await atomicUpdate<QualificationRunState>(
      this.store,
      `${RUN_KEY_PREFIX}${runId}`,
      (current) => {
        if (!current) {
          throw new Error(`Qualification run "${runId}" not found`);
        }
        return current;
      },
    );

    const prevHash = run.lastEvidenceHash || GENESIS_EVIDENCE_HASH;
    const unsignedRecord: Omit<QualificationEvidenceRecord, 'sha256'> = {
      ...evidence,
      runId,
      prevHash,
    };
    const sha256 = computeEvidenceHash(unsignedRecord);
    const fullRecord: QualificationEvidenceRecord = {
      ...unsignedRecord,
      sha256,
    };

    const evidenceKey = `${EVIDENCE_KEY_PREFIX}${runId}/${evidence.evidenceId}`;
    await atomicUpdate<QualificationEvidenceRecord>(this.store, evidenceKey, (existing) => {
      if (existing) {
        throw new Error(`Evidence record "${evidence.evidenceId}" already exists (append-only)`);
      }
      return fullRecord;
    });

    await atomicUpdate<QualificationRunState>(this.store, `${RUN_KEY_PREFIX}${runId}`, (current) => {
      if (!current) {
        throw new Error(`Qualification run "${runId}" not found`);
      }
      return {
        ...current,
        lastEvidenceHash: sha256,
        evidenceCount: current.evidenceCount + 1,
        updatedAt: new Date().toISOString(),
      };
    });

    return fullRecord;
  }

  async listEvidence(runId: string): Promise<QualificationEvidenceRecord[]> {
    const entries = await this.store.list(`${EVIDENCE_KEY_PREFIX}${runId}/`);
    return entries
      .map((e) => e.value as QualificationEvidenceRecord)
      .sort((a, b) => a.timestamp.localeCompare(b.timestamp));
  }

  async verifyEvidenceChain(runId: string): Promise<EvidenceChainVerificationResult> {
    const records = await this.listEvidence(runId);
    let expectedPrevHash = GENESIS_EVIDENCE_HASH;

    for (let i = 0; i < records.length; i += 1) {
      const record = records[i];
      if (record.prevHash !== expectedPrevHash) {
        return {
          valid: false,
          checkedCount: i + 1,
          brokenAtEvidenceId: record.evidenceId,
          reason: `prevHash mismatch at ${record.evidenceId}`,
        };
      }
      const { sha256, ...unsigned } = record;
      const computed = computeEvidenceHash(unsigned);
      if (computed !== sha256) {
        return {
          valid: false,
          checkedCount: i + 1,
          brokenAtEvidenceId: record.evidenceId,
          reason: `sha256 mismatch at ${record.evidenceId}`,
        };
      }
      expectedPrevHash = sha256;
    }

    return {
      valid: true,
      checkedCount: records.length,
    };
  }

  async pauseRun(runId: string, reason?: string): Promise<QualificationRunState> {
    return this.transitionRunState(runId, 'PAUSED', { pauseReason: reason });
  }

  async cancelRun(runId: string, reason?: string): Promise<QualificationRunState> {
    return this.transitionRunState(runId, 'CANCELLED', { cancelReason: reason });
  }

  async resumeRunState(
    runId: string,
    targetState: QualificationLifecycleState = 'RUNNING',
  ): Promise<QualificationRunState> {
    const current = await this.getRun(runId);
    if (!current) {
      throw new Error(`Qualification run "${runId}" not found`);
    }
    if (current.state !== 'PAUSED' && current.state !== 'BLOCKED') {
      throw new Error(`Cannot resume run "${runId}" from state ${current.state}`);
    }
    return this.transitionRunState(runId, targetState, { pauseReason: undefined });
  }

  async saveRegistry(version: string, tests: QualificationTestDefinition[]): Promise<PersistedQualificationRegistry> {
    const payload: PersistedQualificationRegistry = {
      version,
      updatedAt: new Date().toISOString(),
      tests,
    };
    return atomicUpdate<PersistedQualificationRegistry>(this.store, REGISTRY_KEY, () => payload);
  }

  async loadRegistry(): Promise<PersistedQualificationRegistry | undefined> {
    return this.store.get<PersistedQualificationRegistry>(REGISTRY_KEY);
  }

  async listHistory(limit?: number): Promise<QualificationHistoryEntry[]> {
    const history = (await this.store.get<QualificationHistoryEntry[]>(HISTORY_KEY)) ?? [];
    if (limit !== undefined && limit >= 0) {
      return history.slice(-limit);
    }
    return history;
  }

  private async recordHistory(run: QualificationRunState): Promise<void> {
    const values = Object.values(run.results);
    const entry: QualificationHistoryEntry = {
      runId: run.runId,
      profile: run.profile,
      state: run.state,
      verdict: run.verdict,
      startedAt: run.startedAt,
      completedAt: run.completedAt,
      totalTests: run.plannedTestIds.length || values.length,
      passed: values.filter((v) => v === 'PASS').length,
      failed: values.filter((v) => v === 'FAIL').length,
      blocked: values.filter((v) => v === 'BLOCKED').length,
    };

    await atomicUpdate<QualificationHistoryEntry[]>(this.store, HISTORY_KEY, (current) => {
      const list = current ?? [];
      const filtered = list.filter((item) => item.runId !== run.runId);
      return [...filtered, entry];
    });
  }
}

export function deriveReleaseVerdict(
  results: Record<string, QualificationResultClassification>,
  plannedCount: number,
): QualificationReleaseVerdict {
  const values = Object.values(results);
  if (values.some((v) => v === 'FAIL')) {
    return 'FAILED_QUALIFICATION';
  }
  if (values.length < plannedCount || values.some((v) => v === 'UNTESTED')) {
    return 'INCOMPLETE_QUALIFICATION';
  }
  if (values.some((v) => v === 'PARTIAL' || v === 'BLOCKED' || v === 'SKIPPED_UNSAFE')) {
    return 'CONDITIONALLY_QUALIFIED';
  }
  return 'VERIFIED_RELEASE';
}
