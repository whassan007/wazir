import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { resolveRepoRoot, resolveWazirHome, sanitizeUntrustedOutput } from '@wazir/shared';
import type {
  ControlCenterRunRecord,
  ControlCenterStore,
  PerformanceHistoryRecord,
} from './controlCenterStore.js';

export interface LedgerSyncSummary {
  scannedFiles: number;
  ingestedRuns: number;
  ingestedPerformanceRecords: number;
  byMachine: Record<string, number>;
  byAuthority: Record<string, number>;
  byProject: Record<string, number>;
  byStatus: Record<string, number>;
  totalInputTokens: number;
  totalOutputTokens: number;
  sources: string[];
}

export class FleetLedgerService {
  constructor(
    private readonly store: ControlCenterStore,
    private readonly wazirHome: string = resolveWazirHome(),
  ) {}

  discoverLedgerFiles(extraRoots: string[] = []): string[] {
    const files = new Set<string>();
    const repoRoot = resolveRepoRoot();

    const wazirReportsDir = repoRoot ? path.join(repoRoot, 'reports') : null;
    if (wazirReportsDir && fs.existsSync(wazirReportsDir)) {
      try {
        for (const entry of fs.readdirSync(wazirReportsDir, { withFileTypes: true })) {
          if (entry.isFile() && entry.name.endsWith('.jsonl')) {
            files.add(path.join(wazirReportsDir, entry.name));
          }
        }
      } catch {
        // ignore unreadable reports directory
      }
    }

    const wazirLedgersDir = path.join(this.wazirHome, 'ledgers');
    if (fs.existsSync(wazirLedgersDir)) {
      this.walkForLedgers(wazirLedgersDir, 0, 2, files);
    }

    const wazirJson = path.join(this.wazirHome, 'wazir.json');
    if (fs.existsSync(wazirJson)) {
      files.add(wazirJson);
    }

    const envPaths = (process.env.WAZIR_LEDGER_PATHS ?? '')
      .split(':')
      .map((s) => s.trim())
      .filter(Boolean);
    for (const p of envPaths) {
      if (fs.existsSync(p)) files.add(p);
    }

    const lorecraftRoot = repoRoot ? path.join(path.dirname(repoRoot), 'lorecraft') : null;
    const roots = [lorecraftRoot, ...extraRoots].filter((r): r is string => Boolean(r) && fs.existsSync(r));
    for (const root of roots) {
      this.walkForLedgers(root, 0, 3, files);
    }

    return [...files].sort();
  }

  private walkForLedgers(dir: string, depth: number, maxDepth: number, out: Set<string>): void {
    if (depth > maxDepth) return;
    let entries: fs.Dirent[];
    try {
      entries = fs.readdirSync(dir, { withFileTypes: true });
    } catch {
      return;
    }

    for (const entry of entries) {
      if (entry.name === 'node_modules' || entry.name === '.git' || entry.name.endsWith('.lock')) {
        continue;
      }
      const fullPath = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        this.walkForLedgers(fullPath, depth + 1, maxDepth, out);
      } else if (
        entry.isFile() &&
        (entry.name === 'events.jsonl' || entry.name === '03-events-ledger.jsonl')
      ) {
        out.add(fullPath);
      }
    }
  }

  syncAll(options?: { roots?: string[] }): LedgerSyncSummary {
    const sources = this.discoverLedgerFiles(options?.roots ?? []);
    const summary: LedgerSyncSummary = {
      scannedFiles: sources.length,
      ingestedRuns: 0,
      ingestedPerformanceRecords: 0,
      byMachine: {},
      byAuthority: {},
      byProject: {},
      byStatus: {},
      totalInputTokens: 0,
      totalOutputTokens: 0,
      sources,
    };

    for (const filePath of sources) {
      if (path.basename(filePath) === 'wazir.json') {
        this.ingestWazirJson(filePath, summary);
      } else {
        this.ingestJsonlFile(filePath, summary);
      }
    }

    return summary;
  }

  private ingestJsonlFile(filePath: string, summary: LedgerSyncSummary): void {
    let raw: string;
    try {
      raw = fs.readFileSync(filePath, 'utf8');
    } catch {
      return;
    }

    const lines = raw.split(/\r?\n/);
    const isWazirBuild = filePath.includes('control-center-build-telemetry.jsonl');
    const fallbackProject = isWazirBuild ? 'wazir-control-center' : 'lorecraft';

    for (let i = 0; i < lines.length; i++) {
      const line = lines[i]?.trim();
      if (!line) continue;
      let rec: Record<string, unknown>;
      try {
        rec = JSON.parse(line) as Record<string, unknown>;
      } catch {
        continue;
      }

      const keySeed = `${filePath}:${i}:${String(rec.run_id ?? rec.work_package_id ?? rec.package_id ?? '')}:${String(rec.start_time ?? rec.started_at ?? rec.event_ts ?? '')}`;
      const id = `ledger-${crypto.createHash('sha256').update(keySeed).digest('hex').slice(0, 12)}`;

      const machineId = String(rec.worker_id ?? rec.machine_id ?? rec.computer_id ?? rec.execution_host ?? 'unknown');
      const modelId = String(rec.model_id ?? rec.model ?? 'unknown');
      const authority = String(rec.parent_id ?? (isWazirBuild ? 'fleet-dispatch' : 'wazir-orch'));
      const projectId = String(rec.project_id ?? fallbackProject);
      const objective = String(rec.package_id ?? rec.work_package_id ?? rec.task_class ?? 'Fleet execution');

      const rawStatus = String(rec.acceptance_status ?? rec.verification_result ?? rec.status ?? '').toLowerCase();
      const testResultsObj = (rec.test_results && typeof rec.test_results === 'object' ? rec.test_results : undefined) as Record<string, unknown> | undefined;
      const executedCleanly = rawStatus === 'executed' && (testResultsObj?.all_passed === true || rec.patch_applied === true);
      const passed =
        rawStatus === 'accepted' ||
        rawStatus === 'ok' ||
        rawStatus === 'success' ||
        rawStatus === 'succeeded' ||
        rawStatus === 'verified' ||
        executedCleanly ||
        rawStatus.includes('pass') ||
        rawStatus.includes('completed');
      const status = passed ? 'completed' : 'failed';

      const createdAt = String(rec.start_time ?? rec.started_at ?? rec.queued_at ?? rec.event_ts ?? new Date().toISOString());
      const updatedAt = String(rec.end_time ?? rec.ended_at ?? rec.event_ts ?? createdAt);

      const inputTokens = Number(rec.input_tokens ?? 0) || 0;
      const outputTokens = Number(rec.output_tokens ?? 0) || 0;
      const durationSec = typeof rec.execution_time === 'number' ? rec.execution_time : undefined;
      const durationMs = durationSec !== undefined
        ? Math.round(durationSec * 1000)
        : (typeof rec.duration_ms === 'number' ? rec.duration_ms : undefined);
      const ttftMs = typeof rec.ttft_ms === 'number' ? rec.ttft_ms : undefined;
      const tps = durationMs && durationMs > 0 && outputTokens > 0
        ? Number(((outputTokens / durationMs) * 1000).toFixed(2))
        : undefined;
      const costUsd = Number(rec.estimated_cost ?? rec.cost_usd ?? 0) || 0;
      const rawError = typeof rec.error === 'string'
        ? rec.error
        : (typeof rec.failure_reason === 'string'
          ? rec.failure_reason
          : (Array.isArray(rec.errors) && rec.errors.length > 0
            ? String(rec.errors[0])
            : (typeof rec.stderr === 'string' && rec.stderr.trim() ? rec.stderr.trim() : undefined)));
      const errorMsg = rawError ? sanitizeUntrustedOutput(rawError) : undefined;

      const runRecord: ControlCenterRunRecord = {
        id,
        correlation_id: String(rec.run_id ?? id),
        project_id: projectId,
        objective,
        authority,
        pattern: String(rec.task_class ?? 'distributed'),
        status,
        machine_id: machineId,
        model_id: modelId,
        ttft_ms: ttftMs,
        tps,
        input_tokens: inputTokens,
        output_tokens: outputTokens,
        duration_ms: durationMs,
        cost_usd: costUsd,
        error: errorMsg,
        created_at: createdAt,
        updated_at: updatedAt,
      };
      this.store.upsertRun(runRecord);

      const perfRecord: PerformanceHistoryRecord = {
        id: `perf-${id}`,
        run_id: id,
        machine_id: machineId,
        model_id: modelId,
        runtime: String(rec.inference_backend ?? rec.provider ?? 'ollama'),
        workload: String(rec.task_class ?? 'coding'),
        ttft_ms: ttftMs,
        tps,
        duration_ms: durationMs,
        input_tokens: inputTokens,
        output_tokens: outputTokens,
        cost_usd: costUsd,
        passed: passed ? 1 : 0,
        cold_start: 0,
        created_at: updatedAt,
      };
      this.store.upsertPerformance(perfRecord);

      this.bumpSummary(summary, machineId, authority, projectId, status, inputTokens, outputTokens);
    }
  }

  private ingestWazirJson(filePath: string, summary: LedgerSyncSummary): void {
    let parsed: Record<string, unknown>;
    try {
      parsed = JSON.parse(fs.readFileSync(filePath, 'utf8')) as Record<string, unknown>;
    } catch {
      return;
    }

    for (const [key, value] of Object.entries(parsed)) {
      if (!key.startsWith('execution/') || !value || typeof value !== 'object') continue;
      const rec = value as Record<string, unknown>;
      const ex = (rec.execution as Record<string, unknown> | undefined) ?? {};
      const task = (rec.task as Record<string, unknown> | undefined) ?? {};
      const usage = (rec.usage as Record<string, unknown> | undefined) ?? {};

      const id = String(ex.id ?? key.replace('execution/', ''));
      const machineId = String(rec.computerId ?? ex.computerId ?? 'local');
      const modelId = String(rec.modelId ?? ex.modelId ?? 'default');
      const authority = String(rec.agentId ?? ex.agentId ?? 'wazir-orch');
      const projectId = 'wazir';
      const status = String(ex.status ?? 'completed');
      const inputTokens = Number(usage.input ?? 0) || 0;
      const outputTokens = Number(usage.output ?? 0) || 0;
      const createdAt = String(ex.createdAt ?? new Date().toISOString());
      const updatedAt = String(ex.completedAt ?? createdAt);

      const firstErr = typeof rec.error === 'string'
        ? rec.error
        : (Array.isArray(rec.errors) && rec.errors.length > 0 ? String(rec.errors[0]) : undefined);
      this.store.upsertRun({
        id,
        correlation_id: String(rec.requestId ?? id),
        project_id: projectId,
        objective: String(task.input ?? 'Wazir execution').slice(0, 200),
        authority,
        pattern: 'sequential',
        status,
        machine_id: machineId,
        model_id: modelId,
        input_tokens: inputTokens,
        output_tokens: outputTokens,
        cost_usd: 0,
        error: firstErr ? sanitizeUntrustedOutput(firstErr) : undefined,
        created_at: createdAt,
        updated_at: updatedAt,
      });

      this.store.upsertPerformance({
        id: `perf-${id}`,
        run_id: id,
        machine_id: machineId,
        model_id: modelId,
        runtime: String(rec.runtimeId ?? ex.runtimeId ?? 'local'),
        workload: 'execution',
        input_tokens: inputTokens,
        output_tokens: outputTokens,
        cost_usd: 0,
        passed: status === 'completed' || status === 'recorded' ? 1 : 0,
        cold_start: 0,
        created_at: updatedAt,
      });

      this.bumpSummary(summary, machineId, authority, projectId, status, inputTokens, outputTokens);
    }
  }

  private bumpSummary(
    summary: LedgerSyncSummary,
    machineId: string,
    authority: string,
    projectId: string,
    status: string,
    inputTokens: number,
    outputTokens: number,
  ): void {
    summary.ingestedRuns += 1;
    summary.ingestedPerformanceRecords += 1;
    summary.byMachine[machineId] = (summary.byMachine[machineId] ?? 0) + 1;
    summary.byAuthority[authority] = (summary.byAuthority[authority] ?? 0) + 1;
    summary.byProject[projectId] = (summary.byProject[projectId] ?? 0) + 1;
    summary.byStatus[status] = (summary.byStatus[status] ?? 0) + 1;
    summary.totalInputTokens += inputTokens;
    summary.totalOutputTokens += outputTokens;
  }
}
