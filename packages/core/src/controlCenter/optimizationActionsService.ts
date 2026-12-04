import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';

export interface OptimizationLifecycleEntry {
  state: string;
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

const MAX_OUTPUT_CHARS = 20_000;
const FIX_TIMEOUT_MS = 120_000;

/**
 * Persists optimization candidate lifecycle state (approve/reject) across
 * `/optimization/analyze` calls, which otherwise regenerate candidates fresh
 * each time, and runs "HOW TO FIX" playbook commands for critical root causes
 * so progress can be polled from the UI.
 */
export class OptimizationActionsService {
  private readonly lifecycle = new Map<string, OptimizationLifecycleEntry>();
  private readonly jobs = new Map<string, OptimizationFixJob>();

  getLifecycle(id: string): OptimizationLifecycleEntry | undefined {
    return this.lifecycle.get(id);
  }

  setLifecycle(id: string, state: string, workflow?: unknown): OptimizationLifecycleEntry {
    const entry: OptimizationLifecycleEntry = { state, updatedAt: new Date().toISOString(), workflow };
    this.lifecycle.set(id, entry);
    return entry;
  }

  getJob(jobId: string): OptimizationFixJob | undefined {
    return this.jobs.get(jobId);
  }

  listJobsForCandidate(candidateId: string): OptimizationFixJob[] {
    return [...this.jobs.values()].filter((j) => j.candidateId === candidateId);
  }

  /** Runs `command` for `candidateId` as a subprocess, or marks it `skipped` if it is guidance-only (a comment). */
  startFix(candidateId: string, rawCommand: string): OptimizationFixJob {
    const command = (rawCommand || '').trim();
    const jobId = randomUUID();
    const isGuidanceOnly = command.length === 0 || command.startsWith('#');

    const job: OptimizationFixJob = {
      jobId,
      candidateId,
      command,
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

    if (isGuidanceOnly) {
      job.finishedAt = new Date().toISOString();
      return job;
    }

    try {
      const child = spawn('/bin/sh', ['-c', command], {
        cwd: process.env.WAZIR_REPO_ROOT || process.cwd(),
        env: process.env,
      });

      const killTimer = setTimeout(() => {
        if (job.status === 'running') {
          child.kill('SIGTERM');
          job.stderr = `${job.stderr}\n[timed out after ${FIX_TIMEOUT_MS / 1000}s]`.slice(-MAX_OUTPUT_CHARS);
        }
      }, FIX_TIMEOUT_MS);

      child.stdout?.on('data', (chunk) => {
        job.stdout = (job.stdout + chunk.toString()).slice(-MAX_OUTPUT_CHARS);
      });
      child.stderr?.on('data', (chunk) => {
        job.stderr = (job.stderr + chunk.toString()).slice(-MAX_OUTPUT_CHARS);
      });
      child.on('close', (code) => {
        clearTimeout(killTimer);
        job.exitCode = code;
        job.status = code === 0 ? 'succeeded' : 'failed';
        job.finishedAt = new Date().toISOString();
      });
      child.on('error', (err) => {
        clearTimeout(killTimer);
        job.stderr = `${job.stderr}\n${err.message}`.slice(-MAX_OUTPUT_CHARS);
        job.status = 'failed';
        job.exitCode = -1;
        job.finishedAt = new Date().toISOString();
      });
    } catch (err) {
      job.status = 'failed';
      job.exitCode = -1;
      job.stderr = err instanceof Error ? err.message : String(err);
      job.finishedAt = new Date().toISOString();
    }

    return job;
  }
}
