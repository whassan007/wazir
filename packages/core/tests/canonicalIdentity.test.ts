import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { ControlCenterStore, CanonicalIdentityService, ModelCatalogService, FailureDiagnosticsService, IntelligenceV7Service, AiAnalystService } from '../src/controlCenter/index.js';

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

  it('computes token consumption, derived output TPS, and model x task-type matrix', () => {
    const now = new Date().toISOString();
    store.upsertRun({ id: 'r2', correlation_id: 'r2', project_id: 'lorecraft', objective: 'code', authority: 'operator', pattern: 'coding', status: 'failed', machine_id: 'gx10', model_id: 'qwen3.6:35b-a3b-q8_0', input_tokens: 400, output_tokens: 100, duration_ms: 2000, created_at: now, updated_at: now });
    store.upsertRun({ id: 'r3', correlation_id: 'r3', project_id: 'lorecraft', objective: 'shell test', authority: 'operator', pattern: 'testing', status: 'completed', machine_id: 'gx10', model_id: 'shell', input_tokens: 0, output_tokens: 0, duration_ms: 100, created_at: now, updated_at: now });

    const cat = modelCatalogService.buildCatalog();
    const abliterated = cat.models.find(m => m.canonicalName.includes('abliterated'));
    expect(abliterated?.inputTokens).toBe(100);
    expect(abliterated?.outputTokens).toBe(50);
    expect(abliterated?.avgOutputTps).toBe(100); // 50 tokens in 500ms
    expect(abliterated?.byTaskType[0]?.taskType).toBe('Distributed');

    const qwen = cat.models.find(m => m.canonicalName === 'qwen3.6:35b-a3b-q8_0');
    expect(qwen?.wastedTokens).toBe(500);
    expect(qwen?.avgOutputTps).toBe(50); // 100 tokens in 2000ms
    expect(qwen?.byTaskType[0]?.taskType).toBe('Coding');

    const shellEntry = cat.models.find(m => m.canonicalName === 'shell');
    expect(shellEntry?.isNonLlmRunner).toBe(true);
    expect(cat.matrix.some(c => c.model === 'shell')).toBe(false);
    expect(cat.matrix.some(c => c.model === 'qwen3.6:35b-a3b-q8_0' && c.taskType === 'Coding')).toBe(true);
    expect(cat.summary.totalInputTokens).toBe(500);
    expect(cat.summary.totalOutputTokens).toBe(150);

    const fleet = canonicalService.getCanonicalFleet();
    const gx10 = fleet.machines.find(m => m.id === 'gx10');
    expect(gx10?.inputTokens).toBe(400);
    expect(gx10?.outputTokens).toBe(100);
    expect(gx10?.wastedTokens).toBe(500);
    expect(gx10?.peakTps).toBe(50);
  });

  it('classifies failure root causes, strips ANSI, and identifies model x task hotspots', () => {
    const now = new Date().toISOString();
    for (let i = 0; i < 6; i++) {
      store.upsertRun({
        id: `f-ts-${i}`,
        correlation_id: `f-ts-${i}`,
        project_id: 'lorecraft',
        objective: 'fix ts',
        authority: 'operator',
        pattern: 'coding',
        status: 'failed',
        machine_id: 'gx10',
        model_id: 'qwen3-coder:30b',
        input_tokens: 1000,
        output_tokens: 500,
        error: "\u001b[31merror TS2339: Property 'cityId' does not exist\u001b[39m",
        created_at: now,
        updated_at: now,
      });
    }
    store.upsertRun({ id: 'f-gate', correlation_id: 'f-gate', project_id: 'lorecraft', objective: 'gen test', authority: 'operator', pattern: 'test_generation', status: 'failed', machine_id: 'gx10', model_id: 'qwen3-coder:30b', input_tokens: 2000, output_tokens: 1000, error: 'FAILED_GATE', created_at: now, updated_at: now });

    const diag = new FailureDiagnosticsService(store, canonicalService).analyze();
    expect(diag.totalFailed).toBe(7);
    expect(diag.totalWastedTokens).toBe(12000);
    const tsCause = diag.rootCauses.find(c => c.category === 'compile_or_type_error');
    expect(tsCause?.failureCount).toBe(6);
    expect(tsCause?.sampleErrors[0]).toBe("error TS2339: Property 'cityId' does not exist");
    expect(diag.hotspots[0]?.model).toBe('qwen3-coder:30b');
    expect(diag.hotspots[0]?.taskType).toBe('Coding');

    const v7 = new IntelligenceV7Service(store);
    const sankey = v7.buildSankeyV7({ perspective: 'project', windowHours: 0 });
    expect(sankey.failureAnalysis.totalFailed).toBe(7);
    expect(sankey.links.some(l => (l.sampleRuns?.length ?? 0) > 0)).toBe(true);
    expect(sankey.links.some(l => (l.topFailureReasons?.length ?? 0) > 0)).toBe(true);

    const analyst = new AiAnalystService(store);
    const ans = analyst.answerQuestion('Why are runs failing?', { mode: 'failure' });
    expect(ans.remediationSteps.length).toBeGreaterThan(0);
    expect(ans.targetWorkspace).toBe('optimization');
  });
});
