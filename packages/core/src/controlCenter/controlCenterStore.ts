import type { DatabaseSync as DatabaseSyncType } from 'node:sqlite';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';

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

export class ControlCenterStore {
  private db: DatabaseSyncType;
  private readonly dbPath: string;

  constructor(dbPath?: string) {
    const wazirHome = process.env.WAZIR_HOME || path.join(os.homedir(), '.wazir');
    this.dbPath = dbPath ?? process.env.WAZIR_CONTROL_CENTER_DB ?? path.join(wazirHome, 'control-center.sqlite');

    if (this.dbPath !== ':memory:') {
      const dir = path.dirname(this.dbPath);
      if (!fs.existsSync(dir)) {
        fs.mkdirSync(dir, { recursive: true });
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
    const limitClause = limit ? `LIMIT ${limit}` : '';
    const stmt = this.db.prepare(`SELECT * FROM cc_events WHERE seq > ? ORDER BY seq ASC ${limitClause}`);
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
    const limitClause = limit ? `LIMIT ${limit}` : '';
    const stmt = this.db.prepare(`SELECT * FROM performance_history ORDER BY created_at DESC ${limitClause}`);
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
}
