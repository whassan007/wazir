import { describe, it, expect, afterEach } from 'vitest';
import {
  AdaptiveOptimizerService,
  CanonicalIdentityService,
  ControlCenterStore,
  EndpointObservatoryService,
  FailureDiagnosticsService,
  IntelligenceV7Service,
  ModelCatalogService,
  OptimizationActionsService,
  OptimizationFixValidationError,
  ReportingService,
  getFailureCauseMeta,
} from '../src/controlCenter/index.js';

describe('Control Center Core Fixes', () => {
  const stores: ControlCenterStore[] = [];

  function createStore(): ControlCenterStore {
    const store = new ControlCenterStore(':memory:');
    stores.push(store);
    return store;
  }

  afterEach(() => {
    for (const s of stores.splice(0)) {
      s.close();
    }
  });

  it('OptimizationActionsService rejects unknown IDs, arbitrary shell commands, and invalid lifecycle states', async () => {
    let refreshCalled = 0;
    const svc = new OptimizationActionsService({
      onRefreshEndpoints: async () => {
        refreshCalled += 1;
        return { stdout: 'refreshed 2 endpoints', exitCode: 0 };
      },
    });

    expect(() => svc.startFix('unknown-id')).toThrow(OptimizationFixValidationError);
    expect(() => svc.startFix('cause-compile_or_type_error', 'rm -rf /')).toThrow(OptimizationFixValidationError);
    expect(() => svc.setLifecycle('cause-compile_or_type_error', 'bogus')).toThrow(OptimizationFixValidationError);

    const skipped = svc.startFix('cause-verification_gate_failure');
    expect(skipped.status).toBe('skipped');
    expect(skipped.note).toBeTruthy();

    const job = svc.startFix('cause-endpoint_connectivity_or_timeout');
    expect(job.status).toBe('running');
    const dedup = svc.startFix('cause-endpoint_connectivity_or_timeout');
    expect(dedup.jobId).toBe(job.jobId);

    await new Promise((r) => setTimeout(r, 20));
    expect(refreshCalled).toBe(1);
    const finished = svc.getJob(job.jobId);
    expect(finished?.status).toBe('succeeded');
    expect(finished?.stdout).toContain('refreshed 2 endpoints');
  });

  it('AdaptiveOptimizerService handles undefined optional fields without NaN and preserves colons in model IDs', () => {
    const now = new Date().toISOString();
    const recs = AdaptiveOptimizerService.analyze([
      {
        id: 'p1',
        machine_id: 'dgx',
        model_id: 'qwen3-coder:30b',
        runtime: 'ollama',
        workload: 'coding',
        passed: 0,
        cold_start: 0,
        created_at: now,
      },
      {
        id: 'p2',
        machine_id: 'dgx',
        model_id: 'qwen3-coder:30b',
        runtime: 'ollama',
        workload: 'coding',
        passed: 0,
        cold_start: 0,
        created_at: now,
      },
      {
        id: 'p3',
        machine_id: 'dgx',
        model_id: 'qwen3-coder:30b',
        runtime: 'ollama',
        workload: 'coding',
        passed: 0,
        cold_start: 0,
        created_at: now,
      },
    ]);

    const failureRec = recs.find((r) => r.category === 'failure');
    expect(failureRec).toBeDefined();
    expect(failureRec?.currentConfig.modelId).toBe('qwen3-coder:30b');
    expect(failureRec?.id).toBe('failure-dgx:qwen3-coder:30b');
    for (const r of recs) {
      for (const v of Object.values(r.currentConfig)) {
        if (typeof v === 'number') {
          expect(Number.isNaN(v)).toBe(false);
        }
      }
    }
  });

  it('FailureDiagnosticsService and ModelCatalogService ignore running/queued/paused runs in failure counts', () => {
    const store = createStore();
    const now = new Date().toISOString();
    store.createRun({
      id: 'run-running',
      correlation_id: 'c1',
      project_id: 'proj',
      objective: 'test',
      authority: 'op',
      pattern: 'coding',
      status: 'running',
      machine_id: 'dgx',
      model_id: 'qwen3-coder:30b',
      input_tokens: 1000,
      output_tokens: 500,
      created_at: now,
      updated_at: now,
    });
    store.createRun({
      id: 'run-ok',
      correlation_id: 'c2',
      project_id: 'proj',
      objective: 'test2',
      authority: 'op',
      pattern: 'coding',
      status: 'completed',
      machine_id: 'dgx',
      model_id: 'qwen3-coder:30b',
      input_tokens: 1000,
      output_tokens: 500,
      created_at: now,
      updated_at: now,
    });

    const identity = new CanonicalIdentityService(store);
    const diag = new FailureDiagnosticsService(store, identity).analyze();
    expect(diag.totalFailed).toBe(0);
    expect(diag.totalWastedTokens).toBe(0);
    expect(getFailureCauseMeta('endpoint_connectivity_or_timeout').fixSnippet).not.toContain('<worker>');

    const cat = new ModelCatalogService(store, identity).buildCatalog();
    const model = cat.models.find((m) => m.canonicalName === 'qwen3-coder:30b');
    expect(model?.failed).toBe(0);
    expect(model?.wastedTokens).toBe(0);
  });

  it('EndpointObservatoryService handles /v1 URLs and marks unreachable endpoints offline', async () => {
    const store = createStore();
    const now = new Date().toISOString();
    store.upsertMachine({
      id: 'dgx',
      name: 'DGX',
      platform: 'linux',
      arch: 'arm64',
      status: 'online',
      source: 'test',
      last_seen_at: now,
      metadata_json: '{}',
    });
    store.upsertEndpoint({
      id: 'ep-1',
      machine_id: 'dgx',
      runtime: 'mlx',
      url: 'http://127.0.0.1:1/v1',
      port: 1,
      protocol: 'http',
      auth_required: 0,
      health_level: 'inference_verified',
      reachability_ok: 1,
      service_ok: 1,
      model_available: 1,
      inference_ok: 1,
      workload_ok: 1,
      last_checked_at: now,
    });

    const identity = new CanonicalIdentityService(store);
    const obs = new EndpointObservatoryService(store, identity);
    const res = await obs.testAllEndpoints(200);
    expect(res.tested).toBe(1);
    expect(res.offline).toBe(1);
    expect(res.endpoints[0]?.readinessState).toBe('offline');
  });

  it('IntelligenceV7Service respects windowHours, cleans failure Sankey labels, and builds connected DAG with 0 online machines', () => {
    const store = createStore();
    const oldTs = new Date(Date.now() - 48 * 3600 * 1000).toISOString();
    const recentTs = new Date().toISOString();
    store.createRun({
      id: 'old-run',
      correlation_id: 'c-old',
      project_id: 'p1',
      objective: 'old',
      authority: 'op',
      pattern: 'coding',
      status: 'failed',
      machine_id: 'dgx',
      model_id: 'qwen3-coder:30b',
      error: '\u001b[31mFAILED_GATE\u001b[0m',
      created_at: oldTs,
      updated_at: oldTs,
    });
    store.createRun({
      id: 'new-run',
      correlation_id: 'c-new',
      project_id: 'p1',
      objective: 'new',
      authority: 'op',
      pattern: 'coding',
      status: 'completed',
      machine_id: 'dgx',
      model_id: 'qwen3-coder:30b',
      created_at: recentTs,
      updated_at: recentTs,
    });

    const v7 = new IntelligenceV7Service(store);
    const exec = v7.getExecutiveOverview({ windowHours: 24 });
    expect(exec.kpis.totalRuns).toBe(1);
    expect(exec.kpis.succeededRuns).toBe(1);

    const sankey = v7.buildSankeyV7({ perspective: 'failure', windowHours: 0 });
    expect(sankey.nodes.some((n) => n.label.includes('\u001b'))).toBe(false);

    const wf = v7.generateWorkflowFromPrompt('Test workflow');
    expect(wf.nodes.some((n) => n.id === 'plant_local')).toBe(true);
    expect(wf.edges.some((e) => e.source === 'manifold_split' && e.target === 'plant_local')).toBe(true);
    expect(wf.edges.some((e) => e.source === 'plant_local' && e.target === 'filter_qa')).toBe(true);
  });

  it('ReportingService generates valid PDF xref and startxref byte offsets', () => {
    const store = createStore();
    const svc = new ReportingService(store);
    const report = svc.generateReport({ reportType: 'fleet_health', format: 'pdf' });
    expect(Buffer.isBuffer(report.content)).toBe(true);
    const buf = report.content as Buffer;
    const text = buf.toString('utf8');
    const match = text.match(/startxref\n(\d+)\n%%EOF$/);
    expect(match).not.toBeNull();
    const startxref = Number(match![1]);
    expect(buf.subarray(startxref, startxref + 4).toString('utf8')).toBe('xref');
  });
});
