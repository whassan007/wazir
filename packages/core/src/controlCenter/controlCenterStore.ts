import type { DatabaseSync as DatabaseSyncType } from 'node:sqlite';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { sanitizeUntrustedOutput } from '@wazir/shared';

export interface ControlCenterMachineRecord {
  id: string;
  name: string;
  platform: string;
  arch: string;
  status: string;
  address?: string;
  ssh_alias?: string;
  ram_gb?: number;
  vram_gb?: number;
  cpu_cores?: number;
  gpu_name?: string;
  gpu_util?: number;
  mem_used_gb?: number;
  thermal_c?: number;
  source: string;
  last_seen_at: string;
  metadata_json: string;
}

export interface ControlCenterEndpointRecord {
  id: string;
  machine_id: string;
  runtime: string;
  url: string;
  port: number;
  protocol: string;
  auth_required: number;
  health_level: string;
  reachability_ok: number;
  service_ok: number;
  model_available: number;
  inference_ok: number;
  workload_ok: number;
  latency_ms?: number;
  last_checked_at: string;
  error?: string;
}

export interface ControlCenterModelInstanceRecord {
  id: string;
  model_id: string;
  machine_id: string;
  runtime: string;
  endpoint_id: string;
  state: string;
  context_limit?: number;
  vram_gb?: number;
  quantization?: string;
  compatibility: string;
  last_seen_at: string;
}

export interface ControlCenterRunRecord {
  id: string;
  correlation_id: string;
  project_id: string;
  objective: string;
  authority: string;
  pattern: string;
  status: string;
  machine_id?: string;
  model_id?: string;
  endpoint_id?: string;
  output?: string;
  ttft_ms?: number;
  tps?: number;
  input_tokens?: number;
  output_tokens?: number;
  duration_ms?: number;
  cost_usd?: number;
  error?: string;
  created_at: string;
  updated_at: string;
}

export interface ControlCenterRunStageRecord {
  id: string;
  run_id: string;
  stage_index: number;
  label: string;
  status: string;
  machine_id?: string;
  model_id?: string;
  started_at?: string;
  finished_at?: string;
  detail?: string;
}

export interface ControlCenterEventRecord {
  seq: number;
  event_type: string;
  run_id?: string;
  correlation_id?: string;
  payload_json: string;
  created_at: string;
}

export interface PerformanceHistoryRecord {
  id: string;
  run_id?: string;
  machine_id: string;
  model_id: string;
  runtime: string;
  workload: string;
  ttft_ms?: number;
  tps?: number;
  duration_ms?: number;
  input_tokens?: number;
  output_tokens?: number;
  cost_usd?: number;
  passed: number;
  cold_start: number;
  created_at: string;
}

export interface LlmLogRecord {
  id: string;
  machine_id: string;
  runtime: string;
  source_path: string;
  source_kind: 'local_file' | 'remote_ssh';
  level: 'info' | 'warn' | 'error';
  timestamp: string;
  model_id?: string | null;
  http_status?: number | null;
  latency_ms?: number | null;
  tokens?: number | null;
  tps?: number | null;
  message: string;
  category?: string | null;
  ingested_at: string;
}

export interface FleetAuditRecord {
  id: string;
  actor: string;
  action: string;
  target_machine: string;
  target_model?: string | null;
  runtime?: string | null;
  status: string;
  detail?: string | null;
  created_at: string;
}

export interface RuntimeVersionRecord {
  endpoint_id: string;
  machine_id: string;
  runtime: string;
  installed_version?: string | null;
  latest_version?: string | null;
  status: string;
  checked_at: string;
  detail_json?: string | null;
}

const RUN_UPDATABLE_COLUMNS = new Set([
  'correlation_id',
  'project_id',
  'objective',
  'authority',
  'pattern',
  'status',
  'machine_id',
  'model_id',
  'endpoint_id',
  'output',
  'ttft_ms',
  'tps',
  'input_tokens',
  'output_tokens',
  'duration_ms',
  'cost_usd',
  'error',
  'created_at',
  'updated_at',
]);

export class ControlCenterStore {
  private db: DatabaseSyncType;
  private readonly dbPath: string;

  constructor(dbPath?: string) {
    const wazirHome = process.env.WAZIR_HOME || path.join(os.homedir(), '.wazir');
    this.dbPath = dbPath ?? process.env.WAZIR_CONTROL_CENTER_DB ?? path.join(wazirHome, 'control-center.sqlite');

    if (this.dbPath !== ':memory:') {
      const dir = path.dirname(this.dbPath);
      if (!fs.existsSync(dir)) {
        fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
      }
    }

    const sqlite = process.getBuiltinModule('node:sqlite') as typeof import('node:sqlite');
    this.db = new sqlite.DatabaseSync(this.dbPath);

    // Enable WAL mode and other pragmas
    this.db.exec('PRAGMA journal_mode = WAL;');
    this.db.exec('PRAGMA busy_timeout = 5000;');
    this.db.exec('PRAGMA foreign_keys = ON;');

    this.createTables();
  }

  private createTables() {
    this.db.exec(`
      CREATE TABLE IF NOT EXISTS machines (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        platform TEXT NOT NULL,
        arch TEXT NOT NULL,
        status TEXT NOT NULL,
        address TEXT,
        ssh_alias TEXT,
        ram_gb REAL,
        vram_gb REAL,
        cpu_cores INTEGER,
        gpu_name TEXT,
        gpu_util REAL,
        mem_used_gb REAL,
        thermal_c REAL,
        source TEXT NOT NULL,
        last_seen_at TEXT NOT NULL,
        metadata_json TEXT NOT NULL
      );
    `);

    this.db.exec(`
      CREATE TABLE IF NOT EXISTS endpoints (
        id TEXT PRIMARY KEY,
        machine_id TEXT NOT NULL,
        runtime TEXT NOT NULL,
        url TEXT NOT NULL,
        port INTEGER NOT NULL,
        protocol TEXT NOT NULL,
        auth_required INTEGER NOT NULL,
        health_level TEXT NOT NULL,
        reachability_ok INTEGER NOT NULL,
        service_ok INTEGER NOT NULL,
        model_available INTEGER NOT NULL,
        inference_ok INTEGER NOT NULL,
        workload_ok INTEGER NOT NULL,
        latency_ms REAL,
        last_checked_at TEXT NOT NULL,
        error TEXT,
        FOREIGN KEY (machine_id) REFERENCES machines(id)
      );
    `);

    this.db.exec(`
      CREATE TABLE IF NOT EXISTS model_instances (
        id TEXT PRIMARY KEY,
        model_id TEXT NOT NULL,
        machine_id TEXT NOT NULL,
        runtime TEXT NOT NULL,
        endpoint_id TEXT NOT NULL,
        state TEXT NOT NULL,
        context_limit INTEGER,
        vram_gb REAL,
        quantization TEXT,
        compatibility TEXT NOT NULL,
        last_seen_at TEXT NOT NULL
      );
    `);

    this.db.exec(`
      CREATE TABLE IF NOT EXISTS cc_runs (
        id TEXT PRIMARY KEY,
        correlation_id TEXT NOT NULL,
        project_id TEXT NOT NULL,
        objective TEXT NOT NULL,
        authority TEXT NOT NULL,
        pattern TEXT NOT NULL,
        status TEXT NOT NULL,
        machine_id TEXT,
        model_id TEXT,
        endpoint_id TEXT,
        output TEXT,
        ttft_ms REAL,
        tps REAL,
        input_tokens INTEGER,
        output_tokens INTEGER,
        duration_ms REAL,
        cost_usd REAL,
        error TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    `);

    this.db.exec(`
      CREATE TABLE IF NOT EXISTS cc_run_stages (
        id TEXT PRIMARY KEY,
        run_id TEXT NOT NULL,
        stage_index INTEGER NOT NULL,
        label TEXT NOT NULL,
        status TEXT NOT NULL,
        machine_id TEXT,
        model_id TEXT,
        started_at TEXT,
        finished_at TEXT,
        detail TEXT,
        FOREIGN KEY (run_id) REFERENCES cc_runs(id)
      );
    `);

    this.db.exec(`
      CREATE TABLE IF NOT EXISTS cc_events (
        seq INTEGER PRIMARY KEY AUTOINCREMENT,
        event_type TEXT NOT NULL,
        run_id TEXT,
        correlation_id TEXT,
        payload_json TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    `);

    this.db.exec(`
      CREATE TABLE IF NOT EXISTS performance_history (
        id TEXT PRIMARY KEY,
        run_id TEXT,
        machine_id TEXT NOT NULL,
        model_id TEXT NOT NULL,
        runtime TEXT NOT NULL,
        workload TEXT NOT NULL,
        ttft_ms REAL,
        tps REAL,
        duration_ms REAL,
        input_tokens INTEGER,
        output_tokens INTEGER,
        cost_usd REAL,
        passed INTEGER NOT NULL,
        cold_start INTEGER NOT NULL,
        created_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS config_versions (
        config_id TEXT NOT NULL,
        version INTEGER NOT NULL,
        parent_version INTEGER,
        project_id TEXT NOT NULL,
        authority TEXT NOT NULL,
        pattern TEXT NOT NULL,
        data_json TEXT NOT NULL,
        content_hash TEXT NOT NULL,
        status TEXT NOT NULL,
        created_at TEXT NOT NULL,
        PRIMARY KEY (config_id, version)
      );

      CREATE TABLE IF NOT EXISTS topology_layouts (
        lens TEXT PRIMARY KEY,
        layout_json TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS llm_logs (
        id TEXT PRIMARY KEY,
        machine_id TEXT NOT NULL,
        runtime TEXT NOT NULL,
        source_path TEXT NOT NULL,
        source_kind TEXT NOT NULL,
        level TEXT NOT NULL,
        timestamp TEXT NOT NULL,
        model_id TEXT,
        http_status INTEGER,
        latency_ms REAL,
        tokens INTEGER,
        tps REAL,
        message TEXT NOT NULL,
        category TEXT,
        ingested_at TEXT NOT NULL
      );

      CREATE INDEX IF NOT EXISTS idx_llm_logs_machine_ts ON llm_logs(machine_id, timestamp DESC);
      CREATE INDEX IF NOT EXISTS idx_llm_logs_level_ts ON llm_logs(level, timestamp DESC);

      CREATE TABLE IF NOT EXISTS optimization_lifecycle (
        candidate_id TEXT PRIMARY KEY,
        state TEXT NOT NULL,
        workflow_json TEXT,
        updated_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS fleet_audit_log (
        id TEXT PRIMARY KEY,
        actor TEXT NOT NULL,
        action TEXT NOT NULL,
        target_machine TEXT NOT NULL,
        target_model TEXT,
        runtime TEXT,
        status TEXT NOT NULL,
        detail TEXT,
        created_at TEXT NOT NULL
      );

      CREATE INDEX IF NOT EXISTS idx_fleet_audit_ts ON fleet_audit_log(created_at DESC);

      CREATE TABLE IF NOT EXISTS runtime_versions (
        endpoint_id TEXT PRIMARY KEY,
        machine_id TEXT NOT NULL,
        runtime TEXT NOT NULL,
        installed_version TEXT,
        latest_version TEXT,
        status TEXT NOT NULL,
        checked_at TEXT NOT NULL,
        detail_json TEXT
      );

      CREATE TABLE IF NOT EXISTS remediation_plans (
        remediation_id TEXT PRIMARY KEY,
        incident_id TEXT NOT NULL,
        state TEXT NOT NULL,
        repair_type TEXT NOT NULL,
        idempotency_key TEXT UNIQUE,
        config_version INTEGER,
        plan_json TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

      CREATE INDEX IF NOT EXISTS idx_remediation_plans_incident ON remediation_plans(incident_id, updated_at DESC);

      CREATE TABLE IF NOT EXISTS remediation_transitions (
        id TEXT PRIMARY KEY,
        remediation_id TEXT NOT NULL,
        previous_state TEXT,
        new_state TEXT NOT NULL,
        actor TEXT NOT NULL,
        target TEXT NOT NULL,
        config_revision TEXT,
        evidence_json TEXT NOT NULL,
        reason TEXT,
        timestamp TEXT NOT NULL
      );

      CREATE INDEX IF NOT EXISTS idx_remediation_transitions_rem ON remediation_transitions(remediation_id, timestamp ASC);

      CREATE TABLE IF NOT EXISTS remediation_jobs (
        job_id TEXT PRIMARY KEY,
        remediation_id TEXT NOT NULL,
        operation_id TEXT,
        status TEXT NOT NULL,
        target_machine TEXT NOT NULL,
        working_directory TEXT,
        command_preview TEXT,
        stdout TEXT NOT NULL,
        stderr TEXT NOT NULL,
        exit_code INTEGER,
        started_at TEXT NOT NULL,
        finished_at TEXT,
        cancelled INTEGER NOT NULL DEFAULT 0
      );

      CREATE TABLE IF NOT EXISTS run_evidence_metadata (
        run_id TEXT PRIMARY KEY,
        work_package_id TEXT,
        attempt_id TEXT,
        base_commit TEXT,
        model_revision TEXT,
        inference_backend TEXT,
        inference_host TEXT,
        attribution_source TEXT,
        gate_failure_json TEXT,
        test_results_json TEXT,
        tool_calls_json TEXT,
        artifacts_json TEXT,
        updated_at TEXT NOT NULL
      );
    `);
  }

  upsertMachine(record: ControlCenterMachineRecord): void {
    const stmt = this.db.prepare(`
      INSERT OR REPLACE INTO machines (
        id, name, platform, arch, status, address, ssh_alias, ram_gb, vram_gb,
        cpu_cores, gpu_name, gpu_util, mem_used_gb, thermal_c, source, last_seen_at, metadata_json
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);
    stmt.run(
      record.id,
      record.name,
      record.platform,
      record.arch,
      record.status,
      record.address,
      record.ssh_alias,
      record.ram_gb,
      record.vram_gb,
      record.cpu_cores,
      record.gpu_name,
      record.gpu_util,
      record.mem_used_gb,
      record.thermal_c,
      record.source,
      record.last_seen_at,
      record.metadata_json
    );
  }

  listMachines(): ControlCenterMachineRecord[] {
    const stmt = this.db.prepare('SELECT * FROM machines');
    return stmt.all() as unknown as ControlCenterMachineRecord[];
  }

  getMachine(id: string): ControlCenterMachineRecord | null {
    const stmt = this.db.prepare('SELECT * FROM machines WHERE id = ?');
    const row = stmt.get(id);
    return row as unknown as ControlCenterMachineRecord | null;
  }

  upsertEndpoint(record: ControlCenterEndpointRecord): void {
    const stmt = this.db.prepare(`
      INSERT OR REPLACE INTO endpoints (
        id, machine_id, runtime, url, port, protocol, auth_required,
        health_level, reachability_ok, service_ok, model_available,
        inference_ok, workload_ok, latency_ms, last_checked_at, error
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);
    stmt.run(
      record.id,
      record.machine_id,
      record.runtime,
      record.url,
      record.port,
      record.protocol,
      record.auth_required,
      record.health_level,
      record.reachability_ok,
      record.service_ok,
      record.model_available,
      record.inference_ok,
      record.workload_ok,
      record.latency_ms,
      record.last_checked_at,
      record.error
    );
  }

  listEndpoints(): ControlCenterEndpointRecord[] {
    const stmt = this.db.prepare('SELECT * FROM endpoints');
    return stmt.all() as unknown as ControlCenterEndpointRecord[];
  }

  getEndpoint(id: string): ControlCenterEndpointRecord | null {
    const stmt = this.db.prepare('SELECT * FROM endpoints WHERE id = ?');
    const row = stmt.get(id);
    return row as unknown as ControlCenterEndpointRecord | null;
  }

  upsertModelInstance(record: ControlCenterModelInstanceRecord): void {
    const stmt = this.db.prepare(`
      INSERT OR REPLACE INTO model_instances (
        id, model_id, machine_id, runtime, endpoint_id, state, context_limit,
        vram_gb, quantization, compatibility, last_seen_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);
    stmt.run(
      record.id,
      record.model_id,
      record.machine_id,
      record.runtime,
      record.endpoint_id,
      record.state,
      record.context_limit,
      record.vram_gb,
      record.quantization,
      record.compatibility,
      record.last_seen_at
    );
  }

  listModelInstances(): ControlCenterModelInstanceRecord[] {
    const stmt = this.db.prepare('SELECT * FROM model_instances');
    return stmt.all() as unknown as ControlCenterModelInstanceRecord[];
  }

  getModelInstance(id: string): ControlCenterModelInstanceRecord | null {
    const stmt = this.db.prepare('SELECT * FROM model_instances WHERE id = ?');
    const row = stmt.get(id);
    return row as unknown as ControlCenterModelInstanceRecord | null;
  }

  createRun(record: ControlCenterRunRecord): void {
    const stmt = this.db.prepare(`
      INSERT INTO cc_runs (
        id, correlation_id, project_id, objective, authority, pattern,
        status, machine_id, model_id, endpoint_id, output, ttft_ms, tps,
        input_tokens, output_tokens, duration_ms, cost_usd, error, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);
    stmt.run(
      record.id,
      record.correlation_id,
      record.project_id,
      record.objective,
      record.authority,
      record.pattern,
      record.status,
      record.machine_id,
      record.model_id,
      record.endpoint_id,
      record.output,
      record.ttft_ms,
      record.tps,
      record.input_tokens,
      record.output_tokens,
      record.duration_ms,
      record.cost_usd,
      record.error,
      record.created_at,
      record.updated_at
    );
  }

  upsertRun(record: ControlCenterRunRecord): void {
    const stmt = this.db.prepare(`
      INSERT OR REPLACE INTO cc_runs (
        id, correlation_id, project_id, objective, authority, pattern,
        status, machine_id, model_id, endpoint_id, output, ttft_ms, tps,
        input_tokens, output_tokens, duration_ms, cost_usd, error, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);
    stmt.run(
      record.id,
      record.correlation_id,
      record.project_id,
      record.objective,
      record.authority,
      record.pattern,
      record.status,
      record.machine_id,
      record.model_id,
      record.endpoint_id,
      record.output,
      record.ttft_ms,
      record.tps,
      record.input_tokens,
      record.output_tokens,
      record.duration_ms,
      record.cost_usd,
      record.error,
      record.created_at,
      record.updated_at
    );
  }

  updateRun(id: string, updates: Partial<ControlCenterRunRecord>): void {
    const keys = Object.keys(updates);
    if (keys.length === 0) return;

    for (const key of keys) {
      if (!RUN_UPDATABLE_COLUMNS.has(key)) {
        throw new Error(`Invalid run update column: '${key}'`);
      }
    }

    const setClause = keys.map(k => `${k} = ?`).join(', ');
    const values = keys.map(k => (updates as any)[k]);
    values.push(id);

    const stmt = this.db.prepare(`UPDATE cc_runs SET ${setClause} WHERE id = ?`);
    stmt.run(...values);
  }

  getRun(id: string): ControlCenterRunRecord | null {
    const stmt = this.db.prepare('SELECT * FROM cc_runs WHERE id = ?');
    const row = stmt.get(id);
    return row as unknown as ControlCenterRunRecord | null;
  }

  listRuns(): ControlCenterRunRecord[] {
    const stmt = this.db.prepare('SELECT * FROM cc_runs ORDER BY created_at DESC');
    return stmt.all() as unknown as ControlCenterRunRecord[];
  }

  upsertRunStage(record: ControlCenterRunStageRecord): void {
    const stmt = this.db.prepare(`
      INSERT OR REPLACE INTO cc_run_stages (
        id, run_id, stage_index, label, status, machine_id, model_id,
        started_at, finished_at, detail
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);
    stmt.run(
      record.id,
      record.run_id,
      record.stage_index,
      record.label,
      record.status,
      record.machine_id,
      record.model_id,
      record.started_at,
      record.finished_at,
      record.detail
    );
  }

  listRunStages(runId: string): ControlCenterRunStageRecord[] {
    const stmt = this.db.prepare('SELECT * FROM cc_run_stages WHERE run_id = ? ORDER BY stage_index ASC');
    return stmt.all(runId) as unknown as ControlCenterRunStageRecord[];
  }

  appendEvent(
    eventType: string,
    payload: any,
    runId?: string,
    correlationId?: string
  ): ControlCenterEventRecord {
    const now = new Date().toISOString();
    const payloadJson = JSON.stringify(payload);
    const stmt = this.db.prepare(`
      INSERT INTO cc_events (event_type, run_id, correlation_id, payload_json, created_at)
      VALUES (?, ?, ?, ?, ?)
    `);
    const info = stmt.run(eventType, runId, correlationId, payloadJson, now);
    return {
      seq: Number(info.lastInsertRowid),
      event_type: eventType,
      run_id: runId,
      correlation_id: correlationId,
      payload_json: payloadJson,
      created_at: now
    };
  }

  listEventsSince(afterSeq: number, limit?: number): ControlCenterEventRecord[] {
    if (limit !== undefined) {
      const safeLimit = Math.max(1, Math.min(5000, Math.floor(Number(limit) || 100)));
      const stmt = this.db.prepare('SELECT * FROM cc_events WHERE seq > ? ORDER BY seq ASC LIMIT ?');
      return stmt.all(afterSeq, safeLimit) as unknown as ControlCenterEventRecord[];
    }
    const stmt = this.db.prepare('SELECT * FROM cc_events WHERE seq > ? ORDER BY seq ASC');
    return stmt.all(afterSeq) as unknown as ControlCenterEventRecord[];
  }

  recordPerformance(record: PerformanceHistoryRecord): void {
    const stmt = this.db.prepare(`
      INSERT INTO performance_history (
        id, run_id, machine_id, model_id, runtime, workload, ttft_ms, tps,
        duration_ms, input_tokens, output_tokens, cost_usd, passed, cold_start, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);
    stmt.run(
      record.id,
      record.run_id,
      record.machine_id,
      record.model_id,
      record.runtime,
      record.workload,
      record.ttft_ms,
      record.tps,
      record.duration_ms,
      record.input_tokens,
      record.output_tokens,
      record.cost_usd,
      record.passed,
      record.cold_start,
      record.created_at
    );
  }

  upsertPerformance(record: PerformanceHistoryRecord): void {
    const stmt = this.db.prepare(`
      INSERT OR REPLACE INTO performance_history (
        id, run_id, machine_id, model_id, runtime, workload, ttft_ms, tps,
        duration_ms, input_tokens, output_tokens, cost_usd, passed, cold_start, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);
    stmt.run(
      record.id,
      record.run_id,
      record.machine_id,
      record.model_id,
      record.runtime,
      record.workload,
      record.ttft_ms,
      record.tps,
      record.duration_ms,
      record.input_tokens,
      record.output_tokens,
      record.cost_usd,
      record.passed,
      record.cold_start,
      record.created_at
    );
  }

  listPerformanceHistory(limit?: number): PerformanceHistoryRecord[] {
    if (limit !== undefined) {
      const safeLimit = Math.max(1, Math.min(5000, Math.floor(Number(limit) || 100)));
      const stmt = this.db.prepare('SELECT * FROM performance_history ORDER BY created_at DESC LIMIT ?');
      return stmt.all(safeLimit) as unknown as PerformanceHistoryRecord[];
    }
    const stmt = this.db.prepare('SELECT * FROM performance_history ORDER BY created_at DESC');
    return stmt.all() as unknown as PerformanceHistoryRecord[];
  }

  close(): void {
    this.db.close();
  }

  saveTopologyLayout(lens: string, layout: unknown): void {
    this.db.prepare(`
      INSERT INTO topology_layouts (lens, layout_json, updated_at)
      VALUES (?, ?, ?)
      ON CONFLICT(lens) DO UPDATE SET layout_json = excluded.layout_json, updated_at = excluded.updated_at
    `).run(lens, JSON.stringify(layout), new Date().toISOString());
  }

  getTopologyLayout(lens: string): unknown | null {
    const row = this.db.prepare('SELECT layout_json FROM topology_layouts WHERE lens = ?').get(lens) as { layout_json?: string } | undefined;
    if (!row?.layout_json) return null;
    try {
      return JSON.parse(row.layout_json);
    } catch {
      return null;
    }
  }

  upsertLlmLogs(records: LlmLogRecord[], maxRetained = 5000): number {
    if (records.length === 0) return 0;
    const stmt = this.db.prepare(`
      INSERT OR REPLACE INTO llm_logs (
        id, machine_id, runtime, source_path, source_kind, level, timestamp,
        model_id, http_status, latency_ms, tokens, tps, message, category, ingested_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);

    this.db.exec('BEGIN');
    try {
      for (const r of records) {
        stmt.run(
          r.id,
          r.machine_id,
          r.runtime,
          r.source_path,
          r.source_kind,
          r.level,
          r.timestamp,
          r.model_id ?? null,
          r.http_status ?? null,
          r.latency_ms ?? null,
          r.tokens ?? null,
          r.tps ?? null,
          sanitizeUntrustedOutput(r.message),
          r.category ?? null,
          r.ingested_at,
        );
      }
      this.db.prepare(`
        DELETE FROM llm_logs
        WHERE id NOT IN (
          SELECT id FROM llm_logs ORDER BY timestamp DESC, ingested_at DESC LIMIT ?
        )
      `).run(Math.max(100, Math.floor(maxRetained)));
      this.db.exec('COMMIT');
    } catch (err) {
      try {
        this.db.exec('ROLLBACK');
      } catch {
        // ignore rollback error
      }
      throw err;
    }
    return records.length;
  }

  queryLlmLogs(opts: {
    machineId?: string;
    runtime?: string;
    level?: string;
    search?: string;
    limit?: number;
  } = {}): LlmLogRecord[] {
    const conditions: string[] = [];
    const params: Array<string | number> = [];

    if (opts.machineId && opts.machineId !== 'all') {
      conditions.push('machine_id = ?');
      params.push(opts.machineId);
    }
    if (opts.runtime && opts.runtime !== 'all') {
      conditions.push('runtime = ?');
      params.push(opts.runtime);
    }
    if (opts.level && opts.level !== 'all') {
      conditions.push('level = ?');
      params.push(opts.level);
    }
    if (opts.search && opts.search.trim()) {
      conditions.push('(message LIKE ? OR COALESCE(model_id, \'\') LIKE ? OR COALESCE(category, \'\') LIKE ?)');
      const term = `%${opts.search.trim()}%`;
      params.push(term, term, term);
    }

    const whereClause = conditions.length > 0 ? `WHERE ${conditions.join(' AND ')}` : '';
    const limit = Math.max(1, Math.min(500, Math.floor(Number(opts.limit ?? 200) || 200)));
    params.push(limit);

    const stmt = this.db.prepare(`SELECT * FROM llm_logs ${whereClause} ORDER BY timestamp DESC, ingested_at DESC LIMIT ?`);
    return stmt.all(...params) as unknown as LlmLogRecord[];
  }

  getLlmLogStats(): {
    total: number;
    byMachine: Record<string, number>;
    byRuntime: Record<string, number>;
    byLevel: Record<string, number>;
    recentErrors: LlmLogRecord[];
  } {
    const totalRow = this.db.prepare('SELECT COUNT(*) AS cnt FROM llm_logs').get() as { cnt?: number } | undefined;
    const byMachineRows = this.db.prepare('SELECT machine_id AS k, COUNT(*) AS cnt FROM llm_logs GROUP BY machine_id').all() as Array<{ k: string; cnt: number }>;
    const byRuntimeRows = this.db.prepare('SELECT runtime AS k, COUNT(*) AS cnt FROM llm_logs GROUP BY runtime').all() as Array<{ k: string; cnt: number }>;
    const byLevelRows = this.db.prepare('SELECT level AS k, COUNT(*) AS cnt FROM llm_logs GROUP BY level').all() as Array<{ k: string; cnt: number }>;
    const recentErrors = this.queryLlmLogs({ level: 'error', limit: 20 });

    const toMap = (rows: Array<{ k: string; cnt: number }>) => {
      const out: Record<string, number> = {};
      for (const r of rows) out[r.k] = r.cnt;
      return out;
    };

    return {
      total: totalRow?.cnt ?? 0,
      byMachine: toMap(byMachineRows),
      byRuntime: toMap(byRuntimeRows),
      byLevel: toMap(byLevelRows),
      recentErrors,
    };
  }

  saveOptimizationLifecycle(
    candidateId: string,
    state: string,
    workflow?: unknown,
  ): { state: string; updatedAt: string; workflow?: unknown } {
    const updatedAt = new Date().toISOString();
    const workflowJson = workflow !== undefined ? JSON.stringify(workflow) : null;
    this.db.prepare(`
      INSERT OR REPLACE INTO optimization_lifecycle (candidate_id, state, workflow_json, updated_at)
      VALUES (?, ?, ?, ?)
    `).run(candidateId, state, workflowJson, updatedAt);
    return { state, updatedAt, workflow };
  }

  getOptimizationLifecycle(
    candidateId: string,
  ): { state: string; updatedAt: string; workflow?: unknown } | undefined {
    const row = this.db.prepare(
      'SELECT state, workflow_json, updated_at FROM optimization_lifecycle WHERE candidate_id = ?',
    ).get(candidateId) as { state: string; workflow_json: string | null; updated_at: string } | undefined;
    if (!row) return undefined;
    let workflow: unknown;
    if (row.workflow_json) {
      try {
        workflow = JSON.parse(row.workflow_json);
      } catch {
        workflow = undefined;
      }
    }
    return { state: row.state, updatedAt: row.updated_at, workflow };
  }

  listOptimizationLifecycles(): Array<{ candidateId: string; state: string; updatedAt: string; workflow?: unknown }> {
    const rows = this.db.prepare(
      'SELECT candidate_id, state, workflow_json, updated_at FROM optimization_lifecycle ORDER BY updated_at DESC',
    ).all() as Array<{ candidate_id: string; state: string; workflow_json: string | null; updated_at: string }>;
    return rows.map((row) => {
      let workflow: unknown;
      if (row.workflow_json) {
        try {
          workflow = JSON.parse(row.workflow_json);
        } catch {
          workflow = undefined;
        }
      }
      return { candidateId: row.candidate_id, state: row.state, updatedAt: row.updated_at, workflow };
    });
  }

  appendFleetAudit(
    entry: Omit<FleetAuditRecord, 'id' | 'created_at'> & { id?: string; created_at?: string },
  ): FleetAuditRecord {
    const record: FleetAuditRecord = {
      id: entry.id || `audit-${crypto.randomUUID()}`,
      actor: entry.actor || 'operator',
      action: entry.action,
      target_machine: entry.target_machine,
      target_model: entry.target_model ?? null,
      runtime: entry.runtime ?? null,
      status: entry.status,
      detail: entry.detail ? sanitizeUntrustedOutput(entry.detail) : null,
      created_at: entry.created_at || new Date().toISOString(),
    };
    this.db.prepare(`
      INSERT INTO fleet_audit_log (
        id, actor, action, target_machine, target_model, runtime, status, detail, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      record.id,
      record.actor,
      record.action,
      record.target_machine,
      record.target_model,
      record.runtime,
      record.status,
      record.detail,
      record.created_at,
    );
    this.db.prepare(`
      DELETE FROM fleet_audit_log
      WHERE id NOT IN (
        SELECT id FROM fleet_audit_log ORDER BY created_at DESC LIMIT 2000
      )
    `).run();
    return record;
  }

  listFleetAudit(limit = 100): FleetAuditRecord[] {
    const safeLimit = Math.max(1, Math.min(1000, Math.floor(Number(limit) || 100)));
    return this.db.prepare('SELECT * FROM fleet_audit_log ORDER BY created_at DESC LIMIT ?').all(safeLimit) as unknown as FleetAuditRecord[];
  }

  upsertRuntimeVersion(record: RuntimeVersionRecord): void {
    this.db.prepare(`
      INSERT OR REPLACE INTO runtime_versions (
        endpoint_id, machine_id, runtime, installed_version, latest_version, status, checked_at, detail_json
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      record.endpoint_id,
      record.machine_id,
      record.runtime,
      record.installed_version ?? null,
      record.latest_version ?? null,
      record.status,
      record.checked_at,
      record.detail_json ?? null,
    );
  }

  listRuntimeVersions(): RuntimeVersionRecord[] {
    return this.db.prepare('SELECT * FROM runtime_versions ORDER BY checked_at DESC').all() as unknown as RuntimeVersionRecord[];
  }

  deleteModelInstancesForMachineModel(machineId: string, modelId: string): number {
    const res = this.db.prepare('DELETE FROM model_instances WHERE machine_id = ? AND model_id = ?').run(machineId, modelId);
    return Number(res.changes ?? 0);
  }

  upsertRemediationPlan(plan: {
    remediation_id: string;
    incident_id: string;
    state: string;
    repair_type: string;
    idempotency_key: string;
    config_version: number;
    plan_json: string;
    created_at: string;
    updated_at: string;
  }): void {
    this.db.prepare(`
      INSERT OR REPLACE INTO remediation_plans (
        remediation_id, incident_id, state, repair_type, idempotency_key, config_version, plan_json, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      plan.remediation_id,
      plan.incident_id,
      plan.state,
      plan.repair_type,
      plan.idempotency_key,
      plan.config_version,
      plan.plan_json,
      plan.created_at,
      plan.updated_at,
    );
  }

  getRemediationPlanRow(remediationId: string): { plan_json: string; state: string; updated_at: string } | undefined {
    return this.db.prepare('SELECT plan_json, state, updated_at FROM remediation_plans WHERE remediation_id = ?').get(remediationId) as
      | { plan_json: string; state: string; updated_at: string }
      | undefined;
  }

  listRemediationPlanRows(limit = 200): Array<{ plan_json: string }> {
    const safeLimit = Math.max(1, Math.min(1000, Math.floor(Number(limit) || 200)));
    return this.db.prepare('SELECT plan_json FROM remediation_plans ORDER BY updated_at DESC LIMIT ?').all(safeLimit) as Array<{ plan_json: string }>;
  }

  appendRemediationTransition(rec: {
    id: string;
    remediation_id: string;
    previous_state: string | null;
    new_state: string;
    actor: string;
    target: string;
    config_revision?: string | null;
    evidence_json: string;
    reason?: string | null;
    timestamp: string;
  }): void {
    this.db.prepare(`
      INSERT INTO remediation_transitions (
        id, remediation_id, previous_state, new_state, actor, target, config_revision, evidence_json, reason, timestamp
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      rec.id,
      rec.remediation_id,
      rec.previous_state,
      rec.new_state,
      rec.actor,
      rec.target,
      rec.config_revision ?? null,
      rec.evidence_json,
      rec.reason ?? null,
      rec.timestamp,
    );
  }

  upsertRemediationJob(job: {
    job_id: string;
    remediation_id: string;
    operation_id?: string | null;
    status: string;
    target_machine: string;
    working_directory?: string | null;
    command_preview?: string | null;
    stdout: string;
    stderr: string;
    exit_code: number | null;
    started_at: string;
    finished_at?: string | null;
    cancelled?: number;
  }): void {
    this.db.prepare(`
      INSERT OR REPLACE INTO remediation_jobs (
        job_id, remediation_id, operation_id, status, target_machine, working_directory,
        command_preview, stdout, stderr, exit_code, started_at, finished_at, cancelled
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      job.job_id,
      job.remediation_id,
      job.operation_id ?? null,
      job.status,
      job.target_machine,
      job.working_directory ?? null,
      job.command_preview ?? null,
      job.stdout,
      job.stderr,
      job.exit_code,
      job.started_at,
      job.finished_at ?? null,
      job.cancelled ?? 0,
    );
  }

  upsertRunEvidenceMetadata(meta: {
    run_id: string;
    work_package_id?: string | null;
    attempt_id?: string | null;
    base_commit?: string | null;
    model_revision?: string | null;
    inference_backend?: string | null;
    inference_host?: string | null;
    attribution_source?: string | null;
    gate_failure_json?: string | null;
    test_results_json?: string | null;
    tool_calls_json?: string | null;
    artifacts_json?: string | null;
    updated_at: string;
  }): void {
    this.db.prepare(`
      INSERT OR REPLACE INTO run_evidence_metadata (
        run_id, work_package_id, attempt_id, base_commit, model_revision, inference_backend,
        inference_host, attribution_source, gate_failure_json, test_results_json,
        tool_calls_json, artifacts_json, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      meta.run_id,
      meta.work_package_id ?? null,
      meta.attempt_id ?? null,
      meta.base_commit ?? null,
      meta.model_revision ?? null,
      meta.inference_backend ?? null,
      meta.inference_host ?? null,
      meta.attribution_source ?? null,
      meta.gate_failure_json ?? null,
      meta.test_results_json ?? null,
      meta.tool_calls_json ?? null,
      meta.artifacts_json ?? null,
      meta.updated_at,
    );
  }

  getRunEvidenceMetadata(runId: string): Record<string, unknown> | undefined {
    return this.db.prepare('SELECT * FROM run_evidence_metadata WHERE run_id = ?').get(runId) as
      | Record<string, unknown>
      | undefined;
  }

  saveConfigVersion(record: {
    config_id: string;
    version: number;
    parent_version?: number | null;
    project_id: string;
    authority: string;
    pattern: string;
    data_json: string;
    content_hash: string;
    status: string;
    created_at: string;
  }): void {
    this.db.prepare(`
      INSERT OR REPLACE INTO config_versions (
        config_id, version, parent_version, project_id, authority, pattern, data_json, content_hash, status, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      record.config_id,
      record.version,
      record.parent_version ?? null,
      record.project_id,
      record.authority,
      record.pattern,
      record.data_json,
      record.content_hash,
      record.status,
      record.created_at,
    );
  }

  listConfigVersions(configId: string): Array<{
    config_id: string;
    version: number;
    parent_version: number | null;
    project_id: string;
    authority: string;
    pattern: string;
    data_json: string;
    content_hash: string;
    status: string;
    created_at: string;
  }> {
    return this.db.prepare('SELECT * FROM config_versions WHERE config_id = ? ORDER BY version ASC').all(configId) as Array<{
      config_id: string;
      version: number;
      parent_version: number | null;
      project_id: string;
      authority: string;
      pattern: string;
      data_json: string;
      content_hash: string;
      status: string;
      created_at: string;
    }>;
  }
}
