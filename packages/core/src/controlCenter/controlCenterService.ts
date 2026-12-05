import crypto from 'node:crypto';
import { sanitizeUntrustedOutput } from '@wazir/shared';
import { validateFleetEndpointUrl } from './fleetSecurityGuard.js';
import {
  ControlCenterStore,
  type ControlCenterEndpointRecord,
  type ControlCenterMachineRecord,
  type ControlCenterModelInstanceRecord,
  type ControlCenterRunRecord,
  type ControlCenterRunStageRecord,
} from './controlCenterStore.js';
import { FleetDiscoveryService } from './fleetDiscoveryService.js';
import { FleetLedgerService, type LedgerSyncSummary } from './fleetLedgerService.js';

export interface ExecuteInferenceRequest {
  objective: string;
  projectId?: string;
  machineId?: string;
  modelId?: string;
  endpointId?: string;
  authority?: string;
  pattern?: string;
  maxTokens?: number;
  temperature?: number;
}

export interface ControlCenterOverview {
  machines: { total: number; online: number; degraded: number; offline: number };
  models: { total: number; loaded: number; executing: number };
  endpoints: { total: number; healthy: number; degraded: number };
  runs: { total: number; active: number; completed: number; failed: number };
}

export class ControlCenterService {
  readonly store: ControlCenterStore;
  readonly discovery: FleetDiscoveryService;
  readonly wazirHome: string;

  constructor(options: {
    store: ControlCenterStore;
    discovery: FleetDiscoveryService;
    wazirHome: string;
  }) {
    this.store = options.store;
    this.discovery = options.discovery;
    this.wazirHome = options.wazirHome;
  }

  getOverview(): ControlCenterOverview {
    const machines = this.store.listMachines();
    const models = this.store.listModelInstances();
    const endpoints = this.store.listEndpoints();
    const runs = this.store.listRuns();

    return {
      machines: {
        total: machines.length,
        online: machines.filter((m) => m.status === 'online').length,
        degraded: machines.filter((m) => m.status === 'degraded').length,
        offline: machines.filter((m) => m.status === 'offline').length,
      },
      models: {
        total: models.length,
        loaded: models.filter((m) => m.state === 'loaded' || m.state === 'ready').length,
        executing: models.filter((m) => m.state === 'executing').length,
      },
      endpoints: {
        total: endpoints.length,
        healthy: endpoints.filter((e) => e.inference_ok === 1 || e.service_ok === 1).length,
        degraded: endpoints.filter((e) => e.reachability_ok === 1 && e.inference_ok === 0).length,
      },
      runs: {
        total: runs.length,
        active: runs.filter((r) => r.status === 'running' || r.status === 'paused').length,
        completed: runs.filter((r) => r.status === 'completed').length,
        failed: runs.filter((r) => r.status === 'failed').length,
      },
    };
  }

  getFleet(): { machines: ControlCenterMachineRecord[]; endpoints: ControlCenterEndpointRecord[] } {
    return {
      machines: this.store.listMachines(),
      endpoints: this.store.listEndpoints(),
    };
  }

  async discoverFleet(options?: { probeInference?: boolean; timeoutMs?: number }): Promise<{
    machines: ControlCenterMachineRecord[];
    endpoints: ControlCenterEndpointRecord[];
    modelInstances: ControlCenterModelInstanceRecord[];
    discoveredAt: string;
  }> {
    await this.discovery.discoverAll(options);
    const machines = this.store.listMachines();
    const endpoints = this.store.listEndpoints();
    const modelInstances = this.store.listModelInstances();
    const discoveredAt = new Date().toISOString();
    this.store.appendEvent('fleet.discovered', {
      machineCount: machines.length,
      endpointCount: endpoints.length,
      modelCount: modelInstances.length,
      discoveredAt,
    });
    return { machines, endpoints, modelInstances, discoveredAt };
  }

  getMachine(id: string): ControlCenterMachineRecord | null {
    return this.store.getMachine(id);
  }

  listModels(): ControlCenterModelInstanceRecord[] {
    return this.store.listModelInstances();
  }

  listEndpoints(): ControlCenterEndpointRecord[] {
    return this.store.listEndpoints();
  }

  async testEndpoint(endpointId: string, options?: { probeInference?: boolean; timeoutMs?: number }): Promise<unknown> {
    const result = await this.discovery.testEndpoint(endpointId, options);
    this.store.appendEvent('endpoint.tested', result);
    return result;
  }

  listRuns(): ControlCenterRunRecord[] {
    return this.store.listRuns();
  }

  getRunWithStages(runId: string): { run: ControlCenterRunRecord; stages: ControlCenterRunStageRecord[] } | null {
    const run = this.store.getRun(runId);
    if (!run) return null;
    const stages = this.store.listRunStages(runId);
    return { run, stages };
  }

  async executeInferenceRun(req: ExecuteInferenceRequest): Promise<{ run: ControlCenterRunRecord; stages: ControlCenterRunStageRecord[] }> {
    const machines = this.store.listMachines();
    const endpoints = this.store.listEndpoints();
    const models = this.store.listModelInstances();

    const onlineMachineIds = new Set(machines.filter((m) => m.status === 'online').map((m) => m.id));
    const targetEndpoint =
      (req.endpointId ? endpoints.find((e) => e.id === req.endpointId) : undefined) ??
      endpoints.find(
        (e) =>
          (!req.machineId || e.machine_id === req.machineId) &&
          onlineMachineIds.has(e.machine_id) &&
          (e.inference_ok === 1 || e.service_ok === 1),
      );

    if (!targetEndpoint) {
      throw new Error('No online healthy inference endpoint available. Run fleet discovery first.');
    }

    const targetModel =
      (req.modelId
        ? models.find((m) => m.model_id === req.modelId && m.endpoint_id === targetEndpoint.id) ??
          models.find((m) => m.model_id === req.modelId)
        : undefined) ??
      models.find((m) => m.endpoint_id === targetEndpoint.id && !m.model_id.toLowerCase().includes('embed') && (m.state === 'loaded' || m.state === 'installed')) ??
      models.find((m) => m.machine_id === targetEndpoint.machine_id && !m.model_id.toLowerCase().includes('embed')) ??
      models.find((m) => m.machine_id === targetEndpoint.machine_id);

    const modelId = req.modelId ?? targetModel?.model_id;
    if (!modelId) {
      throw new Error(`No model available on endpoint '${targetEndpoint.id}'.`);
    }

    const runId = `cc-run-${crypto.randomUUID().slice(0, 8)}`;
    const correlationId = `corr-${crypto.randomUUID().slice(0, 8)}`;
    const now = new Date().toISOString();

    const run: ControlCenterRunRecord = {
      id: runId,
      correlation_id: correlationId,
      project_id: req.projectId ?? 'default',
      objective: req.objective,
      authority: req.authority ?? 'wazir-orch',
      pattern: req.pattern ?? 'sequential',
      status: 'running',
      machine_id: targetEndpoint.machine_id,
      model_id: modelId,
      endpoint_id: targetEndpoint.id,
      cost_usd: 0,
      created_at: now,
      updated_at: now,
    };

    this.store.createRun(run);
    this.store.upsertRunStage({
      id: `${runId}:plan`,
      run_id: runId,
      stage_index: 0,
      label: 'Plan & Route',
      status: 'completed',
      machine_id: targetEndpoint.machine_id,
      model_id: modelId,
      started_at: now,
      finished_at: now,
      detail: `Selected ${modelId} on ${targetEndpoint.machine_id}`,
    });
    this.store.upsertRunStage({
      id: `${runId}:dispatch`,
      run_id: runId,
      stage_index: 1,
      label: 'Execute Inference',
      status: 'running',
      machine_id: targetEndpoint.machine_id,
      model_id: modelId,
      started_at: now,
    });
    this.store.upsertRunStage({
      id: `${runId}:verify`,
      run_id: runId,
      stage_index: 2,
      label: 'Verify & Record',
      status: 'pending',
    });

    this.store.appendEvent('run.created', { run }, runId, correlationId);

    const safeUrl = validateFleetEndpointUrl(targetEndpoint.url);
    const baseUrl = safeUrl.toString().replace(/\/+$/, '');
    const chatUrl = baseUrl.endsWith('/v1') ? `${baseUrl}/chat/completions` : `${baseUrl}/v1/chat/completions`;
    const startedMs = Date.now();

    try {
      const resp = await fetch(chatUrl, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          model: modelId,
          messages: [{ role: 'user', content: req.objective }],
          max_tokens: req.maxTokens ?? 512,
          temperature: req.temperature ?? 0.2,
          stream: false,
        }),
        signal: AbortSignal.timeout(120_000),
      });

      if (!resp.ok) {
        const errText = await resp.text().catch(() => '');
        throw new Error(`HTTP ${resp.status}: ${errText.slice(0, 200)}`);
      }

      const data = (await resp.json()) as {
        choices?: Array<{ message?: { content?: string } }>;
        usage?: { prompt_tokens?: number; completion_tokens?: number };
      };
      const output = sanitizeUntrustedOutput(String(data.choices?.[0]?.message?.content ?? '').trim());
      if (!output) {
        throw new Error('Inference endpoint returned empty response content.');
      }

      const durationMs = Date.now() - startedMs;
      const inputTokens = Number(data.usage?.prompt_tokens ?? 0);
      const outputTokens = Number(data.usage?.completion_tokens ?? 0);
      const tps = durationMs > 0 && outputTokens > 0 ? Number(((outputTokens / durationMs) * 1000).toFixed(2)) : 0;
      const finishedAt = new Date().toISOString();

      this.store.updateRun(runId, {
        status: 'completed',
        output,
        duration_ms: durationMs,
        input_tokens: inputTokens,
        output_tokens: outputTokens,
        tps,
        ttft_ms: durationMs,
        updated_at: finishedAt,
      });

      this.store.upsertRunStage({
        id: `${runId}:dispatch`,
        run_id: runId,
        stage_index: 1,
        label: 'Execute Inference',
        status: 'completed',
        machine_id: targetEndpoint.machine_id,
        model_id: modelId,
        started_at: now,
        finished_at: finishedAt,
        detail: `${outputTokens} tokens in ${durationMs}ms (${tps} tok/s)`,
      });
      this.store.upsertRunStage({
        id: `${runId}:verify`,
        run_id: runId,
        stage_index: 2,
        label: 'Verify & Record',
        status: 'completed',
        machine_id: targetEndpoint.machine_id,
        model_id: modelId,
        started_at: finishedAt,
        finished_at: finishedAt,
        detail: 'Non-empty verified output persisted',
      });

      this.store.recordPerformance({
        id: `perf-${crypto.randomUUID().slice(0, 8)}`,
        run_id: runId,
        machine_id: targetEndpoint.machine_id,
        model_id: modelId,
        runtime: targetEndpoint.runtime,
        workload: 'inference',
        ttft_ms: durationMs,
        tps,
        duration_ms: durationMs,
        input_tokens: inputTokens,
        output_tokens: outputTokens,
        cost_usd: 0,
        passed: 1,
        cold_start: 0,
        created_at: finishedAt,
      });

      const completed = this.getRunWithStages(runId)!;
      this.store.appendEvent('run.completed', completed, runId, correlationId);
      return completed;
    } catch (error) {
      const finishedAt = new Date().toISOString();
      const message = sanitizeUntrustedOutput(error instanceof Error ? error.message : String(error));
      const durationMs = Date.now() - startedMs;
      this.store.updateRun(runId, {
        status: 'failed',
        error: message,
        duration_ms: durationMs,
        updated_at: finishedAt,
      });
      this.store.upsertPerformance({
        id: `perf-${runId}`,
        run_id: runId,
        machine_id: targetEndpoint.machine_id,
        model_id: modelId,
        runtime: targetEndpoint.runtime,
        workload: 'inference',
        duration_ms: durationMs,
        cost_usd: 0,
        passed: 0,
        cold_start: 0,
        created_at: finishedAt,
      });
      this.store.upsertRunStage({
        id: `${runId}:dispatch`,
        run_id: runId,
        stage_index: 1,
        label: 'Execute Inference',
        status: 'failed',
        machine_id: targetEndpoint.machine_id,
        model_id: modelId,
        started_at: now,
        finished_at: finishedAt,
        detail: message,
      });
      const failed = this.getRunWithStages(runId)!;
      this.store.appendEvent('run.failed', failed, runId, correlationId);
      return failed;
    }
  }

  pauseRun(runId: string): ControlCenterRunRecord | null {
    const run = this.store.getRun(runId);
    if (!run) return null;
    this.store.updateRun(runId, { status: 'paused', updated_at: new Date().toISOString() });
    const updated = this.store.getRun(runId)!;
    this.store.appendEvent('run.paused', { runId }, runId, run.correlation_id);
    return updated;
  }

  resumeRun(runId: string): ControlCenterRunRecord | null {
    const run = this.store.getRun(runId);
    if (!run) return null;
    this.store.updateRun(runId, { status: 'running', updated_at: new Date().toISOString() });
    const updated = this.store.getRun(runId)!;
    this.store.appendEvent('run.resumed', { runId }, runId, run.correlation_id);
    return updated;
  }

  cancelRun(runId: string): ControlCenterRunRecord | null {
    const run = this.store.getRun(runId);
    if (!run) return null;
    this.store.updateRun(runId, { status: 'cancelled', updated_at: new Date().toISOString() });
    const updated = this.store.getRun(runId)!;
    this.store.appendEvent('run.cancelled', { runId }, runId, run.correlation_id);
    return updated;
  }

  syncExecutionLedgers(options?: { roots?: string[] }): LedgerSyncSummary {
    const ledgerSvc = new FleetLedgerService(this.store, this.wazirHome);
    const summary = ledgerSvc.syncAll(options);
    this.store.appendEvent('fleet.ledgers_synced', {
      scannedFiles: summary.scannedFiles,
      ingestedRuns: summary.ingestedRuns,
    });
    return summary;
  }
}
