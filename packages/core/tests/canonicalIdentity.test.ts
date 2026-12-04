import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { ControlCenterStore, CanonicalIdentityService, ModelCatalogService } from '../src/controlCenter/index.js';

describe('CanonicalIdentityService & ModelCatalogService', () => {
  let tempDir: string;
  let store: ControlCenterStore;
  let canonicalService: CanonicalIdentityService;
  let modelCatalogService: ModelCatalogService;

  beforeEach(() => {
    tempDir = mkdtempSync(join(tmpdir(), 'wazir-canon-'));
    const fleetPath = join(tempDir, 'llm-fleet.json');
    writeFileSync(fleetPath, JSON.stringify({
      worker_farm: {
        gx10: { name: 'ASUS Ascent GX10', ip: '100.109.69.111', ssh_helper: 'gx10', ram_gb: 121, hardware: 'NVIDIA GB10 (unified)', max_concurrency: 4, models: ['qwen3.6:35b-a3b-q8_0'] },
      },
    }));

    store = new ControlCenterStore(join(tempDir, 'cc.sqlite'));
    const now = new Date().toISOString();
    store.upsertMachine({ id: 'host-ASUS Ascent GX10-100.109.69.111', name: 'ASUS Ascent GX10', platform: 'linux', arch: 'arm64', status: 'online', address: '100.109.69.111', source: 'fleet-discovery', last_seen_at: now, metadata_json: '{}' });
    store.upsertMachine({ id: 'ssh-gx10', name: 'gx10', platform: 'linux', arch: 'arm64', status: 'online', address: 'gx10-d982.tail16d8d9.ts.net', source: 'fleet-discovery', last_seen_at: now, metadata_json: '{}' });
    store.upsertRun({ id: 'r1', correlation_id: 'r1', project_id: 'lorecraft', objective: 'test', authority: 'operator', pattern: 'fanout', status: 'completed', machine_id: 'agy_gemini', model_id: 'huihui_ai/Qwen3.8-abliterated:27b', input_tokens: 100, output_tokens: 50, duration_ms: 500, created_at: now, updated_at: now });
    store.upsertModelInstance({ id: 'mi-1', model_id: 'qwen3.6:35b-a3b-q8_0', machine_id: 'ssh-gx10', runtime: 'ollama', endpoint_id: 'ep-1', state: 'loaded', vram_gb: 36, compatibility: 'compatible', last_seen_at: now });

    canonicalService = new CanonicalIdentityService(store, fleetPath);
    modelCatalogService = new ModelCatalogService(store, canonicalService);
  });

  afterEach(() => {
    store.close();
    rmSync(tempDir, { recursive: true, force: true });
  });

  it('merges duplicate GX10 records and separates non-LLM sources', () => {
    const fleet = canonicalService.getCanonicalFleet();
    expect(fleet.machines.length).toBe(1);
    expect(fleet.machines[0].id).toBe('gx10');
    expect(fleet.machines[0].sourceRecordIds.length).toBe(2);
    expect(fleet.agentExecutionSources.some(s => s.id === 'agy_gemini')).toBe(true);
  });

  it('reports resolved duplicates in data quality report', () => {
    const report = canonicalService.getDataQualityReport();
    expect(report.resolvedDuplicates.length).toBeGreaterThanOrEqual(1);
  });

  it('parses MoE params and alignment profile in ModelCatalogService', () => {
    const { models } = modelCatalogService.buildCatalog();
    const moe = models.find(m => m.canonicalName === 'qwen3.6:35b-a3b-q8_0');
    expect(moe?.totalParamsB).toBe(35);
    expect(moe?.activeParamsB).toBe(3);

    const abliterated = models.find(m => m.canonicalName.includes('abliterated'));
    expect(abliterated?.alignmentProfile).toBe('modified_abliterated');
  });

  it('evaluates model fit for 30B on 121GB GX10 as fits_comfortably', () => {
    const fit = canonicalService.evaluateModelFit('gx10', [
      { canonicalName: 'qwen3-coder:30b', totalParamsB: 30, quantization: 'Q4_K_M', runtimes: ['ollama'] },
    ]);
    expect(fit[0].fitStatus).toBe('fits_comfortably');
  });
});
