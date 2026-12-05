import { randomUUID } from 'node:crypto';
import { sanitizeUntrustedOutput } from '@wazir/shared';
import type { ControlCenterStore } from './controlCenterStore.js';
import type { CanonicalIdentityService } from './canonicalIdentityService.js';
import {
  type CommandExecutor,
  FleetSecurityError,
  normalizeEndpointBaseUrl,
  runHardenedCommand,
  runHardenedSshCommand,
  shellEscapeSingleQuoted,
  validateFleetEndpointUrl,
  validateModelName,
} from './fleetSecurityGuard.js';

export class ProtectedModelError extends Error {
  constructor(
    message: string,
    public readonly referencedBy: string[],
  ) {
    super(message);
    this.name = 'ProtectedModelError';
  }
}

export interface RemoteOperationJob {
  jobId: string;
  action: 'pull' | 'update' | 'remove' | 'upgrade' | 'upgrade_server';
  machineId: string;
  endpointId?: string;
  runtime: string;
  modelName?: string;
  targetModelName?: string;
  status: 'running' | 'succeeded' | 'failed';
  progressPct: number;
  progressStatus: string;
  stdout: string;
  stderr: string;
  exitCode: number | null;
  dryRun?: boolean;
  commandPreview?: string;
  startedAt: string;
  finishedAt?: string;
}

const MAX_JOBS = 200;
const MAX_OUTPUT = 20_000;
const VALID_RUNTIMES = new Set(['ollama', 'mlx', 'vllm', 'lmstudio']);

export class RemoteModelManagerService {
  private readonly jobs = new Map<string, RemoteOperationJob>();
  private readonly fetchFn: typeof fetch;
  private readonly executor?: CommandExecutor;
  private readonly timeoutMs: number;

  constructor(
    private readonly store: ControlCenterStore,
    private readonly identity: CanonicalIdentityService,
    opts: {
      fetchFn?: typeof fetch;
      executor?: CommandExecutor;
      timeoutMs?: number;
    } = {},
  ) {
    this.fetchFn = opts.fetchFn ?? fetch;
    this.executor = opts.executor;
    this.timeoutMs = opts.timeoutMs ?? 60_000;
  }

  getJob(jobId: string): RemoteOperationJob | undefined {
    const j = this.jobs.get(jobId);
    return j ? { ...j } : undefined;
  }

  listJobs(limit = 50): RemoteOperationJob[] {
    return [...this.jobs.values()]
      .reverse()
      .slice(0, Math.max(1, Math.min(200, limit)))
      .map((j) => ({ ...j }));
  }

  private evictOldJobsIfNeeded(): void {
    while (this.jobs.size > MAX_JOBS) {
      let evicted = false;
      for (const [id, j] of this.jobs.entries()) {
        if (j.status !== 'running') {
          this.jobs.delete(id);
          evicted = true;
          break;
        }
      }
      if (!evicted) {
        const oldest = this.jobs.keys().next().value;
        if (oldest !== undefined) this.jobs.delete(oldest);
        else break;
      }
    }
  }

  private assertNoConcurrentMachineOp(machineId: string): void {
    for (const j of this.jobs.values()) {
      if (j.machineId === machineId && j.status === 'running') {
        throw new FleetSecurityError(
          `Another remote operation (${j.action}) is already running on machine '${machineId}'`,
          409,
        );
      }
    }
  }

  private findProtectedReferences(machineId: string, modelName: string): string[] {
    const cfg = this.identity.loadFleetConfig();
    const refs: string[] = [];
    if (cfg.orchestrator?.default_model === modelName && (cfg.orchestrator?.node === machineId || machineId === 'm5pro')) {
      refs.push('orchestrator.default_model');
    }
    const farm = cfg.worker_farm || {};
    for (const [key, node] of Object.entries<any>(farm)) {
      if (this.identity.resolveMachineId(key) === machineId && node?.default_model === modelName) {
        refs.push(`worker_farm.${key}.default_model`);
      }
    }
    const routing = cfg.routing_policy || {};
    for (const [role, rules] of Object.entries<any>(routing)) {
      if (Array.isArray(rules)) {
        for (const r of rules) {
          if (this.identity.resolveMachineId(r?.node) === machineId && r?.model === modelName) {
            refs.push(`routing_policy.${role}`);
          }
        }
      }
    }
    return refs;
  }

  private resolveTarget(machineId: string, endpointId?: string) {
    const { machines } = this.identity.getCanonicalFleet();
    const machine = machines.find((m) => m.id === machineId);
    if (!machine) {
      throw new FleetSecurityError(`Unknown fleet machine: '${machineId}'`, 400);
    }

    const endpoints = this.store.listEndpoints();
    const ep =
      (endpointId ? endpoints.find((e) => e.id === endpointId) : undefined) ??
      endpoints.find((e) => this.identity.resolveMachineId(e.machine_id) === machineId);

    if (ep) {
      validateFleetEndpointUrl(ep.url);
    }
    return { machine, ep };
  }

  private finalizeJob(
    job: RemoteOperationJob,
    status: 'succeeded' | 'failed',
    exitCode: number,
    actor: string,
    detail?: string,
  ): void {
    if (job.status !== 'running') return;
    job.status = status;
    job.exitCode = exitCode;
    if (status === 'succeeded') job.progressPct = 100;
    job.finishedAt = new Date().toISOString();
    this.store.appendFleetAudit({
      actor,
      action: `fleet.${job.action}`,
      target_machine: job.machineId,
      target_model: job.targetModelName ?? job.modelName ?? null,
      runtime: job.runtime,
      status,
      detail: detail ?? (status === 'succeeded' ? job.progressStatus : job.stderr || job.progressStatus),
    });
  }

  startModelOperation(req: {
    action: 'pull' | 'update' | 'remove' | 'upgrade';
    machineId: string;
    endpointId?: string;
    modelName: string;
    targetModelName?: string;
    removeOld?: boolean;
    force?: boolean;
    actor?: string;
  }): RemoteOperationJob {
    const machineId = (req.machineId || '').trim();
    if (!machineId) {
      throw new FleetSecurityError('machineId is required', 400);
    }
    const modelName = validateModelName(req.modelName);
    const targetModelName = req.targetModelName ? validateModelName(req.targetModelName) : undefined;
    const actor = req.actor || 'operator';

    const { machine, ep } = this.resolveTarget(machineId, req.endpointId);
    const runtime = ep?.runtime ?? (machine.id === 'studio' ? 'mlx' : 'ollama');

    if ((req.action === 'remove' || (req.action === 'upgrade' && req.removeOld)) && !req.force) {
      const refs = this.findProtectedReferences(machineId, modelName);
      if (refs.length > 0) {
        throw new ProtectedModelError(
          `Model '${modelName}' on '${machineId}' is referenced by ${refs.join(', ')}. Pass force=true to override.`,
          refs,
        );
      }
    }

    this.assertNoConcurrentMachineOp(machineId);

    const job: RemoteOperationJob = {
      jobId: randomUUID(),
      action: req.action,
      machineId,
      endpointId: ep?.id,
      runtime,
      modelName,
      targetModelName,
      status: 'running',
      progressPct: 0,
      progressStatus: 'starting',
      stdout: '',
      stderr: '',
      exitCode: null,
      startedAt: new Date().toISOString(),
    };
    this.jobs.set(job.jobId, job);
    this.evictOldJobsIfNeeded();

    void this.executeModelOperation(job, machine, ep?.url, Boolean(req.removeOld), actor);
    return { ...job };
  }

  private async pullOllamaModel(job: RemoteOperationJob, baseUrl: string, model: string): Promise<void> {
    const res = await this.fetchFn(`${baseUrl}/api/pull`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ name: model, stream: true }),
      signal: AbortSignal.timeout(this.timeoutMs),
    });
    if (!res.ok) {
      const errText = await res.text().catch(() => '');
      throw new Error(`HTTP ${res.status}: ${errText.slice(0, 200)}`);
    }

    const bodyText = await res.text();
    for (const line of bodyText.split(/\r?\n/)) {
      const trimmed = line.trim();
      if (!trimmed) continue;
      let chunk: { status?: string; total?: number; completed?: number; error?: string };
      try {
        chunk = JSON.parse(trimmed) as { status?: string; total?: number; completed?: number; error?: string };
      } catch {
        continue;
      }
      if (chunk.error) {
        throw new Error(chunk.error);
      }
      if (chunk.status) {
        job.progressStatus = chunk.status;
        job.stdout = sanitizeUntrustedOutput(`${job.stdout}\n${chunk.status}`).slice(-MAX_OUTPUT);
      }
      if (typeof chunk.total === 'number' && chunk.total > 0 && typeof chunk.completed === 'number') {
        job.progressPct = Math.min(99, Math.round((chunk.completed / chunk.total) * 100));
      }
    }
  }

  private async executeModelOperation(
    job: RemoteOperationJob,
    machine: { id: string; address?: string; sshAlias?: string },
    endpointUrl: string | undefined,
    removeOld: boolean,
    actor: string,
  ): Promise<void> {
    try {
      if (job.runtime === 'ollama') {
        if (!endpointUrl) {
          throw new Error(`No Ollama endpoint registered for machine '${job.machineId}'`);
        }
        const base = normalizeEndpointBaseUrl(endpointUrl, 'ollama');
        const target = job.targetModelName || job.modelName!;

        if (job.action === 'pull' || job.action === 'update') {
          await this.pullOllamaModel(job, base, target);
          this.store.upsertModelInstance({
            id: `${job.machineId}:${target}`,
            model_id: target,
            machine_id: job.machineId,
            runtime: 'ollama',
            endpoint_id: job.endpointId || `ep-${job.machineId}-11434`,
            state: 'installed',
            compatibility: 'compatible',
            last_seen_at: new Date().toISOString(),
          });
          job.progressStatus = `Pulled ${target}`;
          this.finalizeJob(job, 'succeeded', 0, actor);
          return;
        }

        if (job.action === 'remove') {
          const delRes = await this.fetchFn(`${base}/api/delete`, {
            method: 'DELETE',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ name: job.modelName }),
            signal: AbortSignal.timeout(this.timeoutMs),
          });
          if (!delRes.ok) {
            const errText = await delRes.text().catch(() => '');
            throw new Error(`Delete failed HTTP ${delRes.status}: ${errText.slice(0, 200)}`);
          }
          this.store.deleteModelInstancesForMachineModel(job.machineId, job.modelName!);
          job.progressStatus = `Removed ${job.modelName}`;
          job.stdout = `Deleted ${job.modelName} from ${job.machineId}`;
          this.finalizeJob(job, 'succeeded', 0, actor);
          return;
        }

        if (job.action === 'upgrade') {
          await this.pullOllamaModel(job, base, target);
          const tagsRes = await this.fetchFn(`${base}/api/tags`, { signal: AbortSignal.timeout(10_000) });
          if (!tagsRes.ok) {
            throw new Error(`Verification failed: /api/tags returned HTTP ${tagsRes.status}`);
          }
          const tagsJson = (await tagsRes.json()) as { models?: Array<{ name?: string }> };
          const installedNames = new Set((tagsJson.models || []).map((m) => m.name));
          if (!installedNames.has(target)) {
            throw new Error(`Verification failed: '${target}' not found in /api/tags after pull`);
          }
          this.store.upsertModelInstance({
            id: `${job.machineId}:${target}`,
            model_id: target,
            machine_id: job.machineId,
            runtime: 'ollama',
            endpoint_id: job.endpointId || `ep-${job.machineId}-11434`,
            state: 'installed',
            compatibility: 'compatible',
            last_seen_at: new Date().toISOString(),
          });
          if (removeOld && job.modelName && target !== job.modelName) {
            const delRes = await this.fetchFn(`${base}/api/delete`, {
              method: 'DELETE',
              headers: { 'Content-Type': 'application/json' },
              body: JSON.stringify({ name: job.modelName }),
              signal: AbortSignal.timeout(this.timeoutMs),
            });
            if (delRes.ok) {
              this.store.deleteModelInstancesForMachineModel(job.machineId, job.modelName);
            }
          }
          job.progressStatus = `Upgraded to ${target}`;
          this.finalizeJob(job, 'succeeded', 0, actor);
          return;
        }
      }

      // Non-Ollama (MLX / LM Studio) via hardened SSH or local command
      const target = job.targetModelName || job.modelName!;
      const isLocal = machine.id === 'm5pro' || machine.address === '127.0.0.1';
      let bin = 'huggingface-cli';
      let args = ['download', target];
      let remoteCmd = `huggingface-cli download ${shellEscapeSingleQuoted(target)}`;
      if (job.runtime === 'lmstudio' && job.action === 'remove') {
        bin = 'lms';
        args = ['rm', target];
        remoteCmd = `lms rm ${shellEscapeSingleQuoted(target)}`;
      }

      const res = isLocal
        ? await (this.executor ?? runHardenedCommand)({ bin, args, timeoutMs: this.timeoutMs })
        : await runHardenedSshCommand(machine.sshAlias || machine.id, remoteCmd, {
            timeoutMs: this.timeoutMs,
            executor: this.executor,
          });
      job.stdout = res.stdout;
      job.stderr = res.stderr;
      if (res.exitCode === 0) {
        job.progressStatus = `${job.action} completed`;
        this.finalizeJob(job, 'succeeded', 0, actor);
      } else {
        job.progressStatus = `${job.action} failed`;
        this.finalizeJob(job, 'failed', res.exitCode, actor);
      }
    } catch (err) {
      job.stderr = sanitizeUntrustedOutput(err instanceof Error ? err.message : String(err)).slice(-MAX_OUTPUT);
      job.progressStatus = 'failed';
      this.finalizeJob(job, 'failed', -1, actor);
    }
  }

  startServerUpgrade(req: {
    machineId: string;
    runtime: string;
    dryRun?: boolean;
    actor?: string;
  }): RemoteOperationJob {
    const machineId = (req.machineId || '').trim();
    const runtime = (req.runtime || '').trim().toLowerCase();
    if (!machineId) {
      throw new FleetSecurityError('machineId is required', 400);
    }
    if (!VALID_RUNTIMES.has(runtime)) {
      throw new FleetSecurityError(`Unsupported runtime for server upgrade: '${runtime}'`, 400);
    }

    const { machine } = this.resolveTarget(machineId);
    const isLocal = machine.id === 'm5pro' || machine.address === '127.0.0.1';
    const isMac = machine.platform === 'darwin';
    const actor = req.actor || 'operator';

    let commandPreview = '';
    let localBin = 'sh';
    let localArgs: string[] = [];

    if (runtime === 'ollama') {
      if (isMac) {
        commandPreview = 'brew upgrade ollama || true && ollama --version';
        localBin = 'brew';
        localArgs = ['upgrade', 'ollama'];
      } else {
        commandPreview = 'curl -fsSL https://ollama.com/install.sh | sh && ollama --version';
      }
    } else if (runtime === 'mlx') {
      commandPreview = 'python3 -m pip install --upgrade mlx-lm && python3 -m pip show mlx-lm';
      localBin = 'python3';
      localArgs = ['-m', 'pip', 'install', '--upgrade', 'mlx-lm'];
    } else if (runtime === 'vllm') {
      commandPreview = 'python3 -m pip install --upgrade vllm && python3 -m pip show vllm';
      localBin = 'python3';
      localArgs = ['-m', 'pip', 'install', '--upgrade', 'vllm'];
    } else {
      commandPreview = 'lms update || lms version';
      localBin = 'lms';
      localArgs = ['update'];
    }

    if (req.dryRun) {
      const job: RemoteOperationJob = {
        jobId: randomUUID(),
        action: 'upgrade_server',
        machineId,
        runtime,
        status: 'succeeded',
        progressPct: 100,
        progressStatus: 'dry_run',
        stdout: `Dry run only — pass dryRun: false to execute allowlisted upgrade:\n${commandPreview}`,
        stderr: '',
        exitCode: 0,
        dryRun: true,
        commandPreview,
        startedAt: new Date().toISOString(),
        finishedAt: new Date().toISOString(),
      };
      this.jobs.set(job.jobId, job);
      this.evictOldJobsIfNeeded();
      this.store.appendFleetAudit({
        actor,
        action: 'fleet.upgrade_server.dry_run',
        target_machine: machineId,
        runtime,
        status: 'dry_run',
        detail: commandPreview,
      });
      return { ...job };
    }

    this.assertNoConcurrentMachineOp(machineId);

    const job: RemoteOperationJob = {
      jobId: randomUUID(),
      action: 'upgrade_server',
      machineId,
      runtime,
      status: 'running',
      progressPct: 10,
      progressStatus: `Upgrading ${runtime} on ${machineId}`,
      stdout: '',
      stderr: '',
      exitCode: null,
      dryRun: false,
      commandPreview,
      startedAt: new Date().toISOString(),
    };
    this.jobs.set(job.jobId, job);
    this.evictOldJobsIfNeeded();

    void (async () => {
      try {
        const res = isLocal
          ? await (this.executor ?? runHardenedCommand)({
              bin: localBin,
              args: localArgs,
              timeoutMs: this.timeoutMs,
            })
          : await runHardenedSshCommand(machine.sshAlias || machine.id, commandPreview, {
              timeoutMs: this.timeoutMs,
              executor: this.executor,
            });
        job.stdout = res.stdout;
        job.stderr = res.stderr;
        if (res.exitCode === 0) {
          job.progressStatus = `Upgraded ${runtime}`;
          this.finalizeJob(job, 'succeeded', 0, actor);
        } else {
          job.progressStatus = `Upgrade failed (exit ${res.exitCode})`;
          this.finalizeJob(job, 'failed', res.exitCode, actor);
        }
      } catch (err) {
        job.stderr = sanitizeUntrustedOutput(err instanceof Error ? err.message : String(err)).slice(-MAX_OUTPUT);
        job.progressStatus = 'failed';
        this.finalizeJob(job, 'failed', -1, actor);
      }
    })();

    return { ...job };
  }
}
