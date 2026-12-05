import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { sanitizeUntrustedOutput } from '@wazir/shared';
import type { ControlCenterStore } from './controlCenterStore.js';
import { sanitizeChildEnv } from './fleetSecurityGuard.js';
import {
  getFailureCauseMeta,
  hasFailureCauseMeta,
  normalizeFailureCauseCategory,
} from './failureDiagnosticsService.js';

export type OptimizationLifecycleState = 'proposed' | 'approved' | 'rejected';

export const VALID_OPTIMIZATION_LIFECYCLE_STATES = new Set<OptimizationLifecycleState>([
  'proposed',
  'approved',
  'rejected',
]);

export class OptimizationFixValidationError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'OptimizationFixValidationError';
  }
}

export interface OptimizationLifecycleEntry {
  state: OptimizationLifecycleState;
  updatedAt: string;
  workflow?: unknown;
}

export interface OptimizationFixJob {
  jobId: string;
  candidateId: string;
  command: string;
  status: 'running' | 'succeeded' | 'failed' | 'skipped';
  stdout: string;
  stderr: string;
  exitCode: number | null;
  startedAt: string;
  finishedAt?: string;
  note?: string;
}

export interface OptimizationActionsServiceOptions {
  store?: ControlCenterStore;
  repoRoot?: string;
  onRefreshEndpoints?: () => Promise<{ stdout: string; stderr?: string; exitCode?: number }>;
  timeoutMs?: number;
}

interface PlaybookStep {
  bin: string;
  args: string[];
}

const MAX_OUTPUT_CHARS = 20_000;
const FIX_TIMEOUT_MS = 120_000;
const MAX_JOBS = 200;
const MAX_LIFECYCLE = 500;
const AUTO_FIX_CATEGORIES = new Set<string>([
  'compile_or_type_error',
  'e2e_or_test_assertion_failure',
  'endpoint_connectivity_or_timeout',
]);

function npmBin(): string {
  return process.platform === 'win32' ? 'npm.cmd' : 'npm';
}

function npxBin(): string {
  return process.platform === 'win32' ? 'npx.cmd' : 'npx';
}

function waCommand(repoRoot: string, args: string[]): PlaybookStep {
  const localWa = path.join(repoRoot, 'bin', 'wa.js');
  if (fs.existsSync(localWa)) {
    return { bin: process.execPath, args: [localWa, ...args] };
  }
  return { bin: 'wa', args };
}

/**
 * Persists optimization candidate lifecycle state (approve/reject) across
 * `/optimization/analyze` calls, and runs server-defined "HOW TO FIX" playbook
 * actions for critical root causes without invoking a shell.
 */
export class OptimizationActionsService {
  private readonly lifecycle = new Map<string, OptimizationLifecycleEntry>();
  private readonly jobs = new Map<string, OptimizationFixJob>();
  private readonly options: OptimizationActionsServiceOptions;

  constructor(options: OptimizationActionsServiceOptions = {}) {
    this.options = options;
    if (options.store) {
      for (const item of options.store.listOptimizationLifecycles()) {
        this.lifecycle.set(item.candidateId, {
          state: item.state as OptimizationLifecycleState,
          updatedAt: item.updatedAt,
          workflow: item.workflow,
        });
      }
    }
  }

  getLifecycle(id: string): OptimizationLifecycleEntry | undefined {
    const entry = this.lifecycle.get(id);
    if (entry) return { ...entry };
    const persisted = this.options.store?.getOptimizationLifecycle(id);
    if (persisted) {
      const hydrated: OptimizationLifecycleEntry = {
        state: persisted.state as OptimizationLifecycleState,
        updatedAt: persisted.updatedAt,
        workflow: persisted.workflow,
      };
      this.lifecycle.set(id, hydrated);
      return { ...hydrated };
    }
    return undefined;
  }

  setLifecycle(id: string, state: string, workflow?: unknown): OptimizationLifecycleEntry {
    if (!VALID_OPTIMIZATION_LIFECYCLE_STATES.has(state as OptimizationLifecycleState)) {
      throw new OptimizationFixValidationError(
        `Invalid lifecycle state '${state}'; expected one of: proposed, approved, rejected`,
      );
    }
    const persisted = this.options.store?.saveOptimizationLifecycle(id, state, workflow);
    const entry: OptimizationLifecycleEntry = {
      state: state as OptimizationLifecycleState,
      updatedAt: persisted?.updatedAt ?? new Date().toISOString(),
      workflow,
    };
    this.lifecycle.delete(id);
    this.lifecycle.set(id, entry);
    if (this.lifecycle.size > MAX_LIFECYCLE) {
      const oldestKey = this.lifecycle.keys().next().value;
      if (oldestKey !== undefined) {
        this.lifecycle.delete(oldestKey);
      }
    }
    this.options.store?.appendFleetAudit({
      actor: 'operator',
      action: `optimization.${state}`,
      target_machine: 'control-plane',
      target_model: id,
      status: 'succeeded',
      detail: `Candidate ${id} marked ${state}`,
    });
    return { ...entry };
  }

  getJob(jobId: string): OptimizationFixJob | undefined {
    const job = this.jobs.get(jobId);
    return job ? { ...job } : undefined;
  }

  listJobsForCandidate(candidateId: string): OptimizationFixJob[] {
    return [...this.jobs.values()]
      .filter((j) => j.candidateId === candidateId)
      .map((j) => ({ ...j }));
  }

  getLatestJobForCandidate(candidateId: string): OptimizationFixJob | undefined {
    const matching = [...this.jobs.values()].filter((j) => j.candidateId === candidateId);
    const latest = matching[matching.length - 1];
    return latest ? { ...latest } : undefined;
  }

  canAutoFix(candidateId: string): boolean {
    const category = normalizeFailureCauseCategory(candidateId);
    return AUTO_FIX_CATEGORIES.has(category);
  }

  /**
   * Executes the server-defined playbook for `candidateId`, or marks it `skipped`
   * if it is guidance-only. Rejects unknown candidates or arbitrary client commands.
   */
  startFix(candidateId: string, requestedCommand?: string): OptimizationFixJob {
    const category = normalizeFailureCauseCategory(candidateId);
    if (!category || !hasFailureCauseMeta(category)) {
      throw new OptimizationFixValidationError(`Unknown optimization fix candidate: ${candidateId}`);
    }

    const meta = getFailureCauseMeta(category);
    const canonicalCommand = meta.fixSnippet.trim();
    const trimmedRequest = (requestedCommand ?? '').trim();
    if (trimmedRequest.length > 0 && trimmedRequest !== canonicalCommand) {
      throw new OptimizationFixValidationError(
        'Arbitrary commands are not permitted; only server-defined playbook fixes can be executed',
      );
    }

    const existingRunning = [...this.jobs.values()].find(
      (j) => j.candidateId === candidateId && j.status === 'running',
    );
    if (existingRunning) {
      return { ...existingRunning };
    }

    const jobId = randomUUID();
    const isGuidanceOnly = !AUTO_FIX_CATEGORIES.has(category) || canonicalCommand.startsWith('#');

    const job: OptimizationFixJob = {
      jobId,
      candidateId,
      command: canonicalCommand,
      status: isGuidanceOnly ? 'skipped' : 'running',
      stdout: '',
      stderr: '',
      exitCode: null,
      startedAt: new Date().toISOString(),
      note: isGuidanceOnly
        ? 'This root cause needs a manual configuration change; there is no shell command to run automatically.'
        : undefined,
    };

    this.jobs.set(jobId, job);
    this.evictOldJobsIfNeeded();

    if (isGuidanceOnly) {
      job.finishedAt = new Date().toISOString();
      this.options.store?.appendFleetAudit({
        actor: 'operator',
        action: 'optimization.fix',
        target_machine: 'control-plane',
        target_model: candidateId,
        status: 'skipped',
        detail: job.note,
      });
      return { ...job };
    }

    this.options.store?.appendFleetAudit({
      actor: 'operator',
      action: 'optimization.fix',
      target_machine: 'control-plane',
      target_model: candidateId,
      status: 'started',
      detail: canonicalCommand,
    });

    if (category === 'endpoint_connectivity_or_timeout' && this.options.onRefreshEndpoints) {
      void this.runAsyncCallback(job, this.options.onRefreshEndpoints);
      return { ...job };
    }

    const repoRoot = this.options.repoRoot || process.env.WAZIR_REPO_ROOT || process.cwd();
    const steps = this.buildPlaybookSteps(category, repoRoot);
    this.runStepsSequentially(job, steps, repoRoot, 0);

    return { ...job };
  }

  private evictOldJobsIfNeeded(): void {
    while (this.jobs.size > MAX_JOBS) {
      let evicted = false;
      for (const [id, entry] of this.jobs.entries()) {
        if (entry.status !== 'running') {
          this.jobs.delete(id);
          evicted = true;
          break;
        }
      }
      if (!evicted) {
        const oldestKey = this.jobs.keys().next().value;
        if (oldestKey !== undefined) {
          this.jobs.delete(oldestKey);
        } else {
          break;
        }
      }
    }
  }

  private buildPlaybookSteps(category: string, repoRoot: string): PlaybookStep[] {
    switch (category) {
      case 'compile_or_type_error':
        return [
          waCommand(repoRoot, ['doctor', '--json']),
          { bin: npmBin(), args: ['run', 'typecheck'] },
        ];
      case 'e2e_or_test_assertion_failure':
        return [
          { bin: npxBin(), args: ['playwright', 'test', '--retries=1', '--trace=on-first-retry'] },
        ];
      case 'endpoint_connectivity_or_timeout':
        return [waCommand(repoRoot, ['fleet', 'discover'])];
      default:
        return [];
    }
  }

  private async runAsyncCallback(
    job: OptimizationFixJob,
    fn: () => Promise<{ stdout: string; stderr?: string; exitCode?: number }>,
  ): Promise<void> {
    try {
      const result = await fn();
      job.stdout = sanitizeUntrustedOutput(result.stdout || '').slice(-MAX_OUTPUT_CHARS);
      if (result.stderr) {
        job.stderr = sanitizeUntrustedOutput(result.stderr).slice(-MAX_OUTPUT_CHARS);
      }
      const code = result.exitCode ?? 0;
      job.exitCode = code;
      job.status = code === 0 ? 'succeeded' : 'failed';
    } catch (err) {
      job.stderr = sanitizeUntrustedOutput(`${job.stderr}\n${err instanceof Error ? err.message : String(err)}`.trim()).slice(-MAX_OUTPUT_CHARS);
      job.exitCode = 1;
      job.status = 'failed';
    } finally {
      job.finishedAt = new Date().toISOString();
    }
  }

  private runStepsSequentially(
    job: OptimizationFixJob,
    steps: PlaybookStep[],
    repoRoot: string,
    index: number,
  ): void {
    const step = steps[index];
    if (!step) {
      job.exitCode = 0;
      job.status = 'succeeded';
      job.finishedAt = new Date().toISOString();
      return;
    }

    const timeoutMs = this.options.timeoutMs ?? FIX_TIMEOUT_MS;
    const env = sanitizeChildEnv();
    let settled = false;
    let sigkillTimer: NodeJS.Timeout | undefined;

    try {
      const child = spawn(step.bin, step.args, {
        cwd: repoRoot,
        env,
        shell: false,
        detached: process.platform !== 'win32',
      });

      const killTimer = setTimeout(() => {
        if (settled) return;
        job.stderr = `${job.stderr}\n[timed out after ${timeoutMs / 1000}s]`.slice(-MAX_OUTPUT_CHARS);
        try {
          if (process.platform !== 'win32' && child.pid) {
            process.kill(-child.pid, 'SIGTERM');
          } else {
            child.kill('SIGTERM');
          }
        } catch {
          try {
            child.kill('SIGTERM');
          } catch {
            // ignore
          }
        }
        sigkillTimer = setTimeout(() => {
          if (settled) return;
          try {
            if (process.platform !== 'win32' && child.pid) {
              process.kill(-child.pid, 'SIGKILL');
            } else {
              child.kill('SIGKILL');
            }
          } catch {
            // ignore
          }
        }, 5000);
        sigkillTimer.unref();
      }, timeoutMs);
      killTimer.unref();

      child.stdout?.on('data', (chunk) => {
        job.stdout = sanitizeUntrustedOutput(job.stdout + chunk.toString()).slice(-MAX_OUTPUT_CHARS);
      });
      child.stderr?.on('data', (chunk) => {
        job.stderr = sanitizeUntrustedOutput(job.stderr + chunk.toString()).slice(-MAX_OUTPUT_CHARS);
      });
      child.on('close', (code) => {
        if (settled) return;
        settled = true;
        clearTimeout(killTimer);
        if (sigkillTimer) clearTimeout(sigkillTimer);
        if (code === 0 && index + 1 < steps.length) {
          this.runStepsSequentially(job, steps, repoRoot, index + 1);
          return;
        }
        job.exitCode = code ?? -1;
        job.status = code === 0 ? 'succeeded' : 'failed';
        job.finishedAt = new Date().toISOString();
      });
      child.on('error', (err) => {
        if (settled) return;
        settled = true;
        clearTimeout(killTimer);
        if (sigkillTimer) clearTimeout(sigkillTimer);
        job.stderr = `${job.stderr}\n${err.message}`.trim().slice(-MAX_OUTPUT_CHARS);
        job.status = 'failed';
        job.exitCode = -1;
        job.finishedAt = new Date().toISOString();
      });
    } catch (err) {
      if (settled) return;
      settled = true;
      job.status = 'failed';
      job.exitCode = -1;
      job.stderr = err instanceof Error ? err.message : String(err);
      job.finishedAt = new Date().toISOString();
    }
  }
}
