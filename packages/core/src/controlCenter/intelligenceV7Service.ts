import type { ControlCenterStore, ControlCenterRunRecord } from './controlCenterStore.js';
import { CanonicalIdentityService } from './canonicalIdentityService.js';
import { ModelCatalogService } from './modelCatalogService.js';
import { EndpointObservatoryService } from './endpointObservatoryService.js';
import { FailureDiagnosticsService, classifyFailureError, getFailureCauseMeta, stripAnsi } from './failureDiagnosticsService.js';
import { EXECUTION_PATTERNS } from './executionPatterns.js';

export type SankeyPerspective = 'fleet' | 'project' | 'orchestration' | 'verification' | 'failure';
export type SankeyLensV7 =
  | 'attempts'
  | 'unique_work_packages'
  | 'successful_attempts'
  | 'verified_outcomes'
  | 'input_tokens'
  | 'output_tokens'
  | 'total_tokens'
  | 'worker_seconds'
  | 'cost'
  | 'retry_overhead'
  | 'failed_consumption';

function isSuccess(status?: string | null): boolean {
  return ['succeeded', 'completed', 'ok', 'passed'].includes((status || '').toLowerCase());
}

function isFailure(status?: string | null): boolean {
  return ['failed', 'error', 'timeout', 'cancelled'].includes((status || '').toLowerCase());
}

function lensUnit(lens: SankeyLensV7): string {
  switch (lens) {
    case 'input_tokens':
    case 'output_tokens':
    case 'total_tokens':
    case 'failed_consumption':
      return 'tokens';
    case 'worker_seconds':
      return 'worker-sec';
    case 'cost':
      return 'USD';
    default:
      return 'attempts';
  }
}

function lensWeight(lens: SankeyLensV7, run: ControlCenterRunRecord): number {
  const inTok = run.input_tokens ?? 0;
  const outTok = run.output_tokens ?? 0;
  const totTok = inTok + outTok;
  switch (lens) {
    case 'attempts':
    case 'unique_work_packages':
      return 1;
    case 'successful_attempts':
    case 'verified_outcomes':
      return isSuccess(run.status) ? 1 : 0.05;
    case 'input_tokens':
      return Math.max(1, inTok);
    case 'output_tokens':
      return Math.max(1, outTok);
    case 'total_tokens':
      return Math.max(1, totTok);
    case 'worker_seconds':
      return Math.max(0.1, (run.duration_ms ?? 100) / 1000);
    case 'cost':
      return Math.max(0.0001, run.cost_usd ?? 0.0001);
    case 'retry_overhead':
      return isFailure(run.status) ? 1 : 0.1;
    case 'failed_consumption':
      return isFailure(run.status) ? Math.max(1, totTok) : 0.05;
  }
}

export class IntelligenceV7Service {
  public readonly identity: CanonicalIdentityService;
  public readonly modelCatalog: ModelCatalogService;
  public readonly endpointObservatory: EndpointObservatoryService;
  public readonly failureDiagnostics: FailureDiagnosticsService;

  constructor(private readonly store: ControlCenterStore) {
    this.identity = new CanonicalIdentityService(store);
    this.modelCatalog = new ModelCatalogService(store, this.identity);
    this.endpointObservatory = new EndpointObservatoryService(store, this.identity);
    this.failureDiagnostics = new FailureDiagnosticsService(store, this.identity);
  }

  buildSankeyV7(opts: {
    perspective?: SankeyPerspective;
    lens?: SankeyLensV7;
    projects?: string[];
    windowHours?: number;
    maxPerColumn?: number;
  } = {}) {
    const perspective: SankeyPerspective = opts.perspective ?? 'fleet';
    const lens: SankeyLensV7 = opts.lens ?? 'attempts';
    const windowHours = opts.windowHours ?? 24;
    const maxPerCol = Math.max(3, Math.min(12, opts.maxPerColumn ?? 7));

    const allRuns = this.store.listRuns();
    const availableProjects = Array.from(new Set(allRuns.map(r => r.project_id || 'Unattributed Project'))).sort();

    let runs = allRuns;
    let windowFallback = false;
    if (windowHours > 0) {
      const cutoff = new Date(Date.now() - windowHours * 3600 * 1000).toISOString();
      const inWindow = allRuns.filter(r => r.created_at >= cutoff);
      if (inWindow.length > 0) runs = inWindow;
      else if (allRuns.length > 0) windowFallback = true;
    }

    if (opts.projects && opts.projects.length > 0) {
      const set = new Set(opts.projects);
      runs = runs.filter(r => set.has(r.project_id || 'Unattributed Project'));
    }

    // Extract column labels per run according to perspective
    const rows = runs.map(run => {
      const proj = run.project_id || 'Unattributed Project';
      const src = run.pattern || 'orchestrator';
      const mach = this.identity.resolveMachineId(run.machine_id);
      const model = run.model_id || 'unknown';
      const out = isSuccess(run.status) ? 'Succeeded' : isFailure(run.status) ? 'Failed' : 'Other';
      const role = run.authority || 'operator';
      const failCat = isFailure(run.status)
        ? getFailureCauseMeta(classifyFailureError(run.error, run.pattern, run.model_id)).title
        : 'none';

      let cols: string[];
      if (perspective === 'project') cols = [proj, src, mach, model, out];
      else if (perspective === 'orchestration') cols = [proj, role, mach, model, out];
      else if (perspective === 'verification') cols = [proj, src, mach, isSuccess(run.status) ? 'Verified' : 'Unverified', out];
      else if (perspective === 'failure') cols = [proj, mach, model, failCat, out];
      else cols = [src, mach, model, out];

      return { run, cols, weight: lensWeight(lens, run) };
    });

    // Top-N folding per column
    const colCount = rows[0]?.cols.length ?? 4;
    const topSets: Set<string>[] = [];
    for (let c = 0; c < colCount; c++) {
      const totals = new Map<string, number>();
      for (const row of rows) {
        const lbl = row.cols[c]!;
        totals.set(lbl, (totals.get(lbl) ?? 0) + row.weight);
      }
      const sorted = Array.from(totals.entries()).sort((a, b) => b[1] - a[1]);
      topSets.push(new Set(sorted.slice(0, maxPerCol).map(([k]) => k)));
    }

    const nodeMap = new Map<string, {
      id: string;
      label: string;
      column: number;
      category: string;
      value: number;
      successCount: number;
      failureCount: number;
      tokens: number;
      wastedTokens: number;
      foldedCount: number;
      causeCounts: Map<string, { count: number; wastedTokens: number }>;
      sampleRuns: Array<{ id: string; projectId: string; objective: string; status: string; machineId: string; modelId: string; pattern: string; tokens: number; durationMs: number | null; error: string | null; createdAt: string }>;
    }>();
    const linkMap = new Map<string, {
      id: string;
      source: string;
      target: string;
      sourceLabel: string;
      targetLabel: string;
      value: number;
      attempts: number;
      succeeded: number;
      tokens: number;
      inputTokens: number;
      outputTokens: number;
      wastedTokens: number;
      avgLatencyMs: number;
      tpsSum: number;
      tpsCount: number;
      failures: number;
      causeCounts: Map<string, { count: number; wastedTokens: number }>;
      sampleRuns: Array<{ id: string; projectId: string; objective: string; status: string; machineId: string; modelId: string; pattern: string; tokens: number; durationMs: number | null; error: string | null; createdAt: string }>;
    }>();

    let succeeded = 0;
    let failed = 0;
    let totalTokens = 0;
    let inputTokens = 0;
    let outputTokens = 0;
    let wastedTokens = 0;
    let tpsSum = 0;
    let tpsCount = 0;
    let peakOutputTps: number | null = null;

    for (const { run, cols, weight } of rows) {
      const ok = isSuccess(run.status);
      const fail = isFailure(run.status);
      if (ok) succeeded++;
      else if (fail) failed++;
      const inTok = run.input_tokens ?? 0;
      const outTok = run.output_tokens ?? 0;
      const tok = inTok + outTok;
      inputTokens += inTok;
      outputTokens += outTok;
      totalTokens += tok;
      if (fail) wastedTokens += tok;
      const effTps = (typeof run.tps === 'number' && run.tps > 0)
        ? run.tps
        : (outTok > 0 && typeof run.duration_ms === 'number' && run.duration_ms > 0 ? (outTok * 1000) / run.duration_ms : null);
      if (effTps !== null && effTps > 0) {
        tpsSum += effTps;
        tpsCount += 1;
        peakOutputTps = peakOutputTps === null ? effTps : Math.max(peakOutputTps, effTps);
      }

      const failCat = fail ? classifyFailureError(run.error, run.pattern, run.model_id) : null;
      const sampleRun = {
        id: run.id,
        projectId: run.project_id || 'Unattributed Project',
        objective: (run.objective || '').slice(0, 120),
        status: run.status,
        machineId: this.identity.resolveMachineId(run.machine_id),
        modelId: run.model_id || 'unknown',
        pattern: run.pattern || 'orchestrator',
        tokens: tok,
        durationMs: run.duration_ms ?? null,
        error: run.error ? stripAnsi(run.error) : null,
        createdAt: run.created_at,
      };

      const nodeIds: string[] = [];
      const nodeLabels: string[] = [];
      for (let c = 0; c < cols.length; c++) {
        const rawLbl = cols[c]!;
        const kept = topSets[c]!.has(rawLbl);
        const displayLbl = kept ? rawLbl : 'Other';
        const lbl = kept ? rawLbl : `Other (c${c})`;
        const id = `c${c}:${lbl}`;
        nodeIds.push(id);
        nodeLabels.push(displayLbl);
        let n = nodeMap.get(id);
        if (!n) {
          n = { id, label: displayLbl, column: c, category: c === cols.length - 1 ? 'outcome' : (c === 0 ? 'source' : 'stage'), value: 0, successCount: 0, failureCount: 0, tokens: 0, wastedTokens: 0, foldedCount: 0, causeCounts: new Map(), sampleRuns: [] };
          nodeMap.set(id, n);
        }
        n.value += weight;
        if (ok) n.successCount += 1;
        if (fail) {
          n.failureCount += 1;
          n.wastedTokens += tok;
          if (failCat) {
            const cc = n.causeCounts.get(failCat) ?? { count: 0, wastedTokens: 0 };
            cc.count += 1;
            cc.wastedTokens += tok;
            n.causeCounts.set(failCat, cc);
          }
        }
        n.tokens += tok;
        if (!kept) n.foldedCount += 1;
        if (n.sampleRuns.length < 8) {
          n.sampleRuns.push(sampleRun);
        } else if (fail && n.sampleRuns.every(sr => isSuccess(sr.status))) {
          n.sampleRuns[n.sampleRuns.length - 1] = sampleRun;
        }
      }

      for (let c = 0; c < nodeIds.length - 1; c++) {
        const s = nodeIds[c]!;
        const t = nodeIds[c + 1]!;
        const lid = `${s}->${t}`;
        let l = linkMap.get(lid);
        if (!l) {
          l = { id: lid, source: s, target: t, sourceLabel: nodeLabels[c]!, targetLabel: nodeLabels[c + 1]!, value: 0, attempts: 0, succeeded: 0, tokens: 0, inputTokens: 0, outputTokens: 0, wastedTokens: 0, avgLatencyMs: 0, tpsSum: 0, tpsCount: 0, failures: 0, causeCounts: new Map(), sampleRuns: [] };
          linkMap.set(lid, l);
        }
        l.value += weight;
        l.attempts += 1;
        if (ok) l.succeeded += 1;
        l.tokens += tok;
        l.inputTokens += inTok;
        l.outputTokens += outTok;
        if (fail) {
          l.wastedTokens += tok;
          l.failures += 1;
          if (failCat) {
            const cc = l.causeCounts.get(failCat) ?? { count: 0, wastedTokens: 0 };
            cc.count += 1;
            cc.wastedTokens += tok;
            l.causeCounts.set(failCat, cc);
          }
        }
        l.avgLatencyMs = (l.avgLatencyMs * (l.attempts - 1) + (run.duration_ms ?? 0)) / l.attempts;
        if (effTps !== null && effTps > 0) {
          l.tpsSum += effTps;
          l.tpsCount += 1;
        }
        if (l.sampleRuns.length < 8) {
          l.sampleRuns.push(sampleRun);
        } else if (fail && l.sampleRuns.every(sr => isSuccess(sr.status))) {
          l.sampleRuns[l.sampleRuns.length - 1] = sampleRun;
        }
      }
    }

    const toReasons = (causeCounts: Map<string, { count: number; wastedTokens: number }>) =>
      Array.from(causeCounts.entries())
        .sort((a, b) => b[1].count - a[1].count)
        .slice(0, 4)
        .map(([category, stats]) => {
          const meta = getFailureCauseMeta(category);
          return {
            category,
            title: meta.title,
            count: stats.count,
            wastedTokens: stats.wastedTokens,
            fix: meta.recommendedFixes[0] || meta.expectedImpact,
          };
        });

    const failureAnalysis = this.failureDiagnostics.analyze(runs);

    const totalAttempts = rows.length;
    const successRate = totalAttempts > 0 ? succeeded / totalAttempts : 0;
    const efficiencyInsight = totalAttempts > 0
      ? `${succeeded}/${totalAttempts} (${Math.round(successRate * 100)}%) succeeded across ${availableProjects.length} project(s), consuming ${(totalTokens / 1000).toFixed(1)}K tokens.`
      : 'No execution runs matched the current filter.';

    return {
      perspective,
      lens,
      unitLabel: lensUnit(lens),
      windowHours,
      windowFallback,
      availableProjects,
      scope: {
        windowHours,
        totalInLedger: allRuns.length,
        matchedRuns: totalAttempts,
        timestamp: new Date().toISOString(),
      },
      summary: {
        totalAttempts,
        succeeded,
        failed,
        totalTokens,
        inputTokens,
        outputTokens,
        wastedTokens,
        avgOutputTps: tpsCount > 0 ? Number((tpsSum / tpsCount).toFixed(2)) : null,
        peakOutputTps: peakOutputTps !== null ? Number(peakOutputTps.toFixed(2)) : null,
        successRate,
        efficiencyInsight,
      },
      nodes: Array.from(nodeMap.values()).map(({ causeCounts, ...rest }) => ({
        ...rest,
        topFailureReasons: toReasons(causeCounts),
      })),
      links: Array.from(linkMap.values()).map(({ causeCounts, tpsSum: _ts, tpsCount: _tc, ...rest }) => ({
        ...rest,
        avgOutputTps: _tc > 0 ? Number((_ts / _tc).toFixed(2)) : null,
        topFailureReasons: toReasons(causeCounts),
      })),
      failureAnalysis,
    };
  }

  getExecutiveOverview(opts: { projectId?: string; windowHours?: number } = {}) {
    const fleet = this.identity.getCanonicalFleet();
    const catalog = this.modelCatalog.buildCatalog();
    const obs = this.endpointObservatory.listObservatory();
    let runs = this.store.listRuns();
    if (opts.windowHours && opts.windowHours > 0) {
      const cutoff = new Date(Date.now() - opts.windowHours * 3600 * 1000).toISOString();
      const inWindow = runs.filter(r => r.created_at >= cutoff);
      if (inWindow.length > 0) runs = inWindow;
    }
    if (opts.projectId && opts.projectId !== 'all') {
      runs = runs.filter(r => (r.project_id || 'Unattributed Project') === opts.projectId);
    }

    const succeeded = runs.filter(r => isSuccess(r.status)).length;
    const failed = runs.filter(r => isFailure(r.status)).length;
    const running = runs.filter(r => r.status === 'running').length;
    const inputTokens = runs.reduce((s, r) => s + (r.input_tokens ?? 0), 0);
    const outputTokens = runs.reduce((s, r) => s + (r.output_tokens ?? 0), 0);
    const totalTokens = inputTokens + outputTokens;
    const wastedTokens = runs.filter(r => isFailure(r.status)).reduce((s, r) => s + (r.input_tokens ?? 0) + (r.output_tokens ?? 0), 0);
    const totalCostUsd = runs.reduce((s, r) => s + (r.cost_usd ?? 0), 0);
    const totalDurationMs = runs.reduce((s, r) => s + (r.duration_ms ?? 0), 0);
    const durRuns = runs.filter(r => typeof r.duration_ms === 'number' && r.duration_ms > 0);
    const ttftRuns = runs.filter(r => typeof r.ttft_ms === 'number' && r.ttft_ms > 0);
    let tpsSum = 0;
    let tpsCount = 0;
    let peakOutputTps: number | null = null;
    for (const r of runs) {
      const outTok = r.output_tokens ?? 0;
      const effTps = (typeof r.tps === 'number' && r.tps > 0)
        ? r.tps
        : (outTok > 0 && typeof r.duration_ms === 'number' && r.duration_ms > 0 ? (outTok * 1000) / r.duration_ms : null);
      if (effTps !== null && effTps > 0) {
        tpsSum += effTps;
        tpsCount += 1;
        peakOutputTps = peakOutputTps === null ? effTps : Math.max(peakOutputTps, effTps);
      }
    }

    const byProjectMap = new Map<string, { projectId: string; runs: number; succeeded: number; failed: number; inputTokens: number; outputTokens: number; tokens: number; tpsSum: number; tpsCount: number }>();
    const hourlyMap = new Map<string, { hour: string; succeeded: number; failed: number; inputTokens: number; outputTokens: number; tokens: number }>();
    for (const r of runs) {
      const p = r.project_id || 'Unattributed Project';
      const inTok = r.input_tokens ?? 0;
      const outTok = r.output_tokens ?? 0;
      const totTok = inTok + outTok;
      const effTps = (typeof r.tps === 'number' && r.tps > 0)
        ? r.tps
        : (outTok > 0 && typeof r.duration_ms === 'number' && r.duration_ms > 0 ? (outTok * 1000) / r.duration_ms : null);

      const pe = byProjectMap.get(p) ?? { projectId: p, runs: 0, succeeded: 0, failed: 0, inputTokens: 0, outputTokens: 0, tokens: 0, tpsSum: 0, tpsCount: 0 };
      pe.runs += 1;
      if (isSuccess(r.status)) pe.succeeded += 1;
      else if (isFailure(r.status)) pe.failed += 1;
      pe.inputTokens += inTok;
      pe.outputTokens += outTok;
      pe.tokens += totTok;
      if (effTps !== null && effTps > 0) {
        pe.tpsSum += effTps;
        pe.tpsCount += 1;
      }
      byProjectMap.set(p, pe);

      const hr = (r.created_at || '').slice(0, 13) + ':00';
      const he = hourlyMap.get(hr) ?? { hour: hr, succeeded: 0, failed: 0, inputTokens: 0, outputTokens: 0, tokens: 0 };
      if (isSuccess(r.status)) he.succeeded += 1;
      else if (isFailure(r.status)) he.failed += 1;
      he.inputTokens += inTok;
      he.outputTokens += outTok;
      he.tokens += totTok;
      hourlyMap.set(hr, he);
    }

    return {
      timestamp: new Date().toISOString(),
      kpis: {
        canonicalMachines: fleet.machines.length,
        onlineMachines: fleet.machines.filter(m => m.status === 'online').length,
        healthyEndpoints: obs.endpoints.filter(e => e.readinessState === 'inference_verified' || e.readinessState === 'reachable').length,
        totalEndpoints: obs.endpoints.length,
        uniqueModels: catalog.summary.totalModels,
        loadedModels: catalog.summary.loadedModels,
        totalRuns: runs.length,
        runningWorkPackages: running,
        succeededRuns: succeeded,
        failedRuns: failed,
        attemptSuccessRate: runs.length > 0 ? succeeded / runs.length : 0,
        inputTokens,
        outputTokens,
        totalTokens,
        wastedTokens,
        tokensPerSuccess: succeeded > 0 ? Math.round(totalTokens / succeeded) : null,
        avgOutputTps: tpsCount > 0 ? Number((tpsSum / tpsCount).toFixed(2)) : null,
        peakOutputTps: peakOutputTps !== null ? Number(peakOutputTps.toFixed(2)) : null,
        avgTtftMs: ttftRuns.length > 0 ? Number((ttftRuns.reduce((s, r) => s + (r.ttft_ms ?? 0), 0) / ttftRuns.length).toFixed(1)) : null,
        avgDurationMs: durRuns.length > 0 ? Number((durRuns.reduce((s, r) => s + (r.duration_ms ?? 0), 0) / durRuns.length).toFixed(1)) : null,
        measuredTpsRuns: tpsCount,
        totalCostUsd,
        workerSeconds: Math.round(totalDurationMs / 1000),
      },
      byProject: Array.from(byProjectMap.values())
        .map(p => ({
          projectId: p.projectId,
          runs: p.runs,
          succeeded: p.succeeded,
          failed: p.failed,
          inputTokens: p.inputTokens,
          outputTokens: p.outputTokens,
          tokens: p.tokens,
          avgOutputTps: p.tpsCount > 0 ? Number((p.tpsSum / p.tpsCount).toFixed(2)) : null,
        }))
        .sort((a, b) => b.tokens - a.tokens),
      timeSeries: Array.from(hourlyMap.values()).sort((a, b) => a.hour.localeCompare(b.hour)).slice(-24),
      machines: fleet.machines.slice(0, 12),
      topModels: catalog.models.slice(0, 10),
    };
  }

  getRunsInvestigation(opts: { projectId?: string; status?: string; limit?: number } = {}) {
    let runs = this.store.listRuns();
    if (opts.projectId && opts.projectId !== 'all') {
      runs = runs.filter(r => (r.project_id || 'Unattributed Project') === opts.projectId);
    }
    if (opts.status && opts.status !== 'all') {
      runs = runs.filter(r => r.status === opts.status);
    }
    const limit = Math.min(200, opts.limit ?? 100);
    const items = runs.slice(0, limit).map(r => ({
      id: r.id,
      projectId: r.project_id || 'Unattributed Project',
      objective: r.objective,
      authority: r.authority,
      pattern: r.pattern,
      status: r.status,
      machineId: this.identity.resolveMachineId(r.machine_id),
      modelId: r.model_id || 'unknown',
      inputTokens: r.input_tokens ?? 0,
      outputTokens: r.output_tokens ?? 0,
      tokens: (r.input_tokens ?? 0) + (r.output_tokens ?? 0),
      tps: (typeof r.tps === 'number' && r.tps > 0)
        ? r.tps
        : ((r.output_tokens ?? 0) > 0 && typeof r.duration_ms === 'number' && r.duration_ms > 0
          ? Number((((r.output_tokens ?? 0) * 1000) / r.duration_ms).toFixed(2))
          : null),
      ttftMs: r.ttft_ms ?? null,
      durationMs: r.duration_ms ?? null,
      costUsd: r.cost_usd ?? 0,
      error: r.error ?? null,
      createdAt: r.created_at,
    }));

    return {
      totalMatched: runs.length,
      runs: items,
    };
  }

  generateWorkflowFromPrompt(objective: string, opts: { orchestrator?: string; pattern?: string } = {}) {
    const fleet = this.identity.getCanonicalFleet();
    const online = fleet.machines.filter(m => m.status === 'online');
    const pattern = opts.pattern && EXECUTION_PATTERNS.includes(opts.pattern as any) ? opts.pattern : 'fan_out_fan_in';
    const orchestrator = opts.orchestrator || 'gemini';

    const plantTargets = online.length > 0
      ? online.slice(0, 3).map(m => ({
          id: `plant_${m.id}`,
          kind: 'plant',
          label: m.name,
          detail: `${m.ramGb ?? '?'}GB · ${m.installedModels[0] ?? 'local'}`,
        }))
      : [{
          id: 'plant_local',
          kind: 'plant',
          label: 'Local Runtime',
          detail: 'Fallback local worker',
        }];

    const nodes = [
      { id: 'reservoir_in', kind: 'reservoir_in', label: 'Objective Reservoir', detail: objective.slice(0, 80) },
      { id: 'pump_orch', kind: 'pump', label: `Orchestrator (${orchestrator})`, detail: `Pattern: ${pattern}` },
      { id: 'manifold_split', kind: 'manifold', label: 'Task Manifold', detail: `${Math.max(1, online.length)} eligible nodes` },
      ...plantTargets,
      { id: 'filter_qa', kind: 'filter_gate', label: 'Verification Gate', detail: 'Independent QA + Policy' },
      { id: 'reservoir_out', kind: 'reservoir_out', label: 'Verified Output', detail: 'Learning Engine Feedback' },
    ];

    const edges: Array<{ source: string; target: string }> = [
      { source: 'reservoir_in', target: 'pump_orch' },
      { source: 'pump_orch', target: 'manifold_split' },
      ...plantTargets.map(p => ({ source: 'manifold_split', target: p.id })),
      ...plantTargets.map(p => ({ source: p.id, target: 'filter_qa' })),
      { source: 'filter_qa', target: 'reservoir_out' },
    ];

    return {
      objective,
      orchestrator,
      pattern,
      rationale: `Selected ${pattern} with ${orchestrator} controller across ${online.slice(0, 3).map(m => m.id).join(', ') || 'local'}.`,
      nodes,
      edges,
      validation: { valid: true, errors: [], warnings: [] },
    };
  }
}
