import { beforeEach, afterEach, describe, it, expect } from 'vitest';
import { mkdtempSync, rmSync } from 'fs';
import { tmpdir } from 'os';
import { join } from 'path';
import { ControlCenterStore, ControlCenterIntelligenceEngine } from '../src/controlCenter/index.js';

describe('ControlCenterIntelligenceEngine', () => {
  let store: ControlCenterStore;
  let engine: ControlCenterIntelligenceEngine;
  let tmpDir: string;

  beforeEach(() => {
    tmpDir = mkdtempSync(join(tmpdir(), 'wazir-intel-'));
    store = new ControlCenterStore(join(tmpDir, 'cc.sqlite'));
    engine = new ControlCenterIntelligenceEngine(store);

    const now = new Date().toISOString();
    store.upsertMachine({
      id: 'mac-studio',
      name: 'Mac Studio',
      platform: 'darwin',
      arch: 'arm64',
      status: 'online',
      address: '127.0.0.1',
      ssh_alias: 'studio',
      ram_gb: 192,
      vram_gb: 192,
      cpu_cores: 24,
      gpu_name: 'M2 Ultra',
      gpu_util: 15,
      mem_used_gb: 42,
      thermal_c: 48,
      source: 'local',
      last_seen_at: now,
      metadata_json: '{}',
    });
    store.upsertMachine({
      id: 'gx10',
      name: 'GX10',
      platform: 'linux',
      arch: 'arm64',
      status: 'online',
      address: '100.109.69.111',
      ssh_alias: 'gx10',
      ram_gb: 128,
      vram_gb: 128,
      cpu_cores: 20,
      gpu_name: 'GB10',
      gpu_util: 30,
      mem_used_gb: 36,
      thermal_c: 52,
      source: 'ssh',
      last_seen_at: now,
      metadata_json: '{}',
    });

    store.upsertRun({
      id: 'run-1',
      correlation_id: 'run-1',
      project_id: 'wazir',
      objective: 'test prompt 1',
      authority: 'operator',
      pattern: 'fanout',
      status: 'succeeded',
      machine_id: 'mac-studio',
      model_id: 'qwen3-coder:30b',
      input_tokens: 100,
      output_tokens: 50,
      duration_ms: 1000,
      cost_usd: 0,
      created_at: now,
      updated_at: now,
    });
    store.upsertRun({
      id: 'run-2',
      correlation_id: 'run-2',
      project_id: 'wazir',
      objective: 'test prompt 2',
      authority: 'operator',
      pattern: 'fanout',
      status: 'succeeded',
      machine_id: 'mac-studio',
      model_id: 'qwen3-coder:30b',
      input_tokens: 200,
      output_tokens: 80,
      duration_ms: 1200,
      cost_usd: 0,
      created_at: now,
      updated_at: now,
    });
    store.upsertRun({
      id: 'run-3',
      correlation_id: 'run-3',
      project_id: 'wazir',
      objective: 'test prompt 3',
      authority: 'operator',
      pattern: 'cascade',
      status: 'failed',
      machine_id: 'gx10',
      model_id: 'qwen3.6:35b-a3b-q8_0',
      input_tokens: 300,
      output_tokens: 20,
      duration_ms: 2500,
      cost_usd: 0,
      error: 'timeout',
      created_at: now,
      updated_at: now,
    });

    store.upsertRunStage({
      id: 'stage-1',
      run_id: 'run-1',
      stage_index: 0,
      label: 'dispatch',
      status: 'succeeded',
      machine_id: 'mac-studio',
      model_id: 'qwen3-coder:30b',
      started_at: now,
      finished_at: now,
      detail: 'dispatched',
    });
    store.appendEvent('stage.completed', { ok: true }, 'run-1', 'run-1');
  });

  afterEach(() => {
    store.close();
    rmSync(tmpDir, { recursive: true, force: true });
  });

  it('buildSankey aggregates attempts and tokens across 4 columns', () => {
    const attempts = engine.buildSankey('attempts', 24);
    expect(attempts.summary.totalAttempts).toBe(3);
    expect(attempts.summary.succeeded).toBe(2);
    expect(attempts.summary.failed).toBe(1);
    expect(attempts.nodes.length).toBeGreaterThan(0);
    expect(attempts.links.length).toBeGreaterThan(0);
    expect(attempts.summary.efficiencyInsight.length).toBeGreaterThan(0);

    const tokens = engine.buildSankey('tokens', 24);
    expect(tokens.summary.totalTokens).toBe(750);
  });

  it('getExecutionAccounting aggregates byMachine and byModel', () => {
    const acc = engine.getExecutionAccounting(24);
    expect(acc.totalRuns).toBe(3);
    expect(acc.succeededRuns).toBe(2);
    expect(acc.failedRuns).toBe(1);
    expect(acc.byMachine.length).toBe(2);
    expect(acc.byModel.length).toBe(2);
  });

  it('getAgentGraph returns nodes and edges', () => {
    const graph = engine.getAgentGraph(24);
    expect(graph.nodes.length).toBeGreaterThan(0);
    expect(graph.edges.length).toBeGreaterThan(0);
  });

  it('getReplayTimeline returns run, stages, and events', () => {
    const replay = engine.getReplayTimeline('run-1');
    expect(replay.run?.id).toBe('run-1');
    expect(replay.stages.length).toBe(1);
    expect(replay.events.length).toBe(1);
  });

  it('validateStudioGraph validates DAG, cycles, and dangling edges', () => {
    const valid = engine.validateStudioGraph({
      nodes: [{ id: 'a' }, { id: 'b' }],
      edges: [{ source: 'a', target: 'b' }],
    });
    expect(valid.valid).toBe(true);
    expect(valid.topologicalOrder).toEqual(['a', 'b']);

    const cyclic = engine.validateStudioGraph({
      nodes: [{ id: 'a' }, { id: 'b' }],
      edges: [{ source: 'a', target: 'b' }, { source: 'b', target: 'a' }],
    });
    expect(cyclic.valid).toBe(false);

    const dangling = engine.validateStudioGraph({
      nodes: [{ id: 'a' }],
      edges: [{ source: 'a', target: 'missing' }],
    });
    expect(dangling.valid).toBe(false);
  });
});
