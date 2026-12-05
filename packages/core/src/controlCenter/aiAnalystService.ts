import type { ControlCenterStore } from './controlCenterStore.js';
import { CanonicalIdentityService } from './canonicalIdentityService.js';
import { FailureDiagnosticsService } from './failureDiagnosticsService.js';
import { ModelCatalogService } from './modelCatalogService.js';

export type AnalystMode =
  | 'infrastructure'
  | 'performance'
  | 'model'
  | 'context'
  | 'cost'
  | 'failure'
  | 'orchestration'
  | 'quality'
  | 'executive';

export type ClaimClassification =
  | 'observed_fact'
  | 'measured_result'
  | 'statistical_association'
  | 'prediction'
  | 'hypothesis'
  | 'recommendation'
  | 'missing_evidence';

export interface AnalystClaim {
  text: string;
  classification: ClaimClassification;
  evidenceCount: number;
}

export interface AnalystChartSpec {
  type: 'bar' | 'sankey';
  title: string;
  items: Array<{ label: string; value: number }>;
}

export interface AnalystAnswer {
  question: string;
  mode?: AnalystMode;
  summary: string;
  directAnswer: string;
  claims: AnalystClaim[];
  chartSpec?: AnalystChartSpec;
  measurementPeriod: string;
  confidenceAndLimitations: string;
  recommendedAction?: string;
  remediationSteps: string[];
  targetWorkspace?: string;
  generatedAt: string;
}

export interface AnalystBriefing {
  generatedAt: string;
  measurementPeriod: string;
  fleetHealthSummary: string;
  criticalIncidents: Array<{ title: string; severity: 'critical' | 'warning' | 'info'; evidence: string; targetWorkspace: string }>;
  topPerformers: Array<{ label: string; metric: string }>;
  underutilizedMachines: Array<{ machineId: string; name: string; ramGb: number | null; runs: number }>;
  topTokenProject: { projectId: string; tokens: number } | null;
  telemetryGaps: string[];
  nextActions: Array<{ title: string; reason: string; targetWorkspace: string }>;
}

function isSuccess(status?: string | null): boolean {
  return ['succeeded', 'completed', 'ok', 'passed'].includes((status || '').toLowerCase());
}

function isFailure(status?: string | null): boolean {
  return ['failed', 'error', 'timeout', 'cancelled'].includes((status || '').toLowerCase());
}

export class AiAnalystService {
  constructor(private readonly store: ControlCenterStore) {}

  getDefaultBriefing(projectId?: string): AnalystBriefing {
    const identity = new CanonicalIdentityService(this.store);
    const { machines } = identity.getCanonicalFleet();
    const dq = identity.getDataQualityReport();
    let runs = this.store.listRuns();
    if (projectId && projectId !== 'all') {
      runs = runs.filter(r => (r.project_id || 'Unattributed Project') === projectId);
    }

    const online = machines.filter(m => m.status === 'online').length;
    const degraded = machines.filter(m => m.status !== 'online');
    const succeeded = runs.filter(r => isSuccess(r.status)).length;
    const rate = runs.length > 0 ? Math.round((succeeded / runs.length) * 100) : 0;

    const criticalIncidents: AnalystBriefing['criticalIncidents'] = [];
    if (degraded.length > 0) {
      criticalIncidents.push({
        title: `${degraded.length} machine(s) degraded or offline`,
        severity: 'warning',
        evidence: degraded.map(m => `${m.name} (${m.status})`).slice(0, 4).join(', '),
        targetWorkspace: 'fleet',
      });
    }
    if (dq.staleOrDegradedEndpoints > 0) {
      criticalIncidents.push({
        title: `${dq.staleOrDegradedEndpoints} endpoint(s) not inference-verified`,
        severity: 'warning',
        evidence: 'Run Test All in Endpoint Observatory to refresh readiness.',
        targetWorkspace: 'endpoints',
      });
    }

    const topPerformers = machines
      .filter(m => m.totalRuns > 0)
      .sort((a, b) => b.succeededRuns - a.succeededRuns)
      .slice(0, 3)
      .map(m => ({ label: m.name, metric: `${m.succeededRuns}/${m.totalRuns} succeeded (${Math.round((m.successRate ?? 0) * 100)}%)` }));

    const underutilizedMachines = machines
      .filter(m => (m.ramGb ?? 0) >= 64 && m.totalRuns < 10)
      .map(m => ({ machineId: m.id, name: m.name, ramGb: m.ramGb, runs: m.totalRuns }));

    const projTokens = new Map<string, number>();
    for (const r of runs) {
      const p = r.project_id || 'Unattributed Project';
      projTokens.set(p, (projTokens.get(p) ?? 0) + (r.input_tokens ?? 0) + (r.output_tokens ?? 0));
    }
    const topProj = Array.from(projTokens.entries()).sort((a, b) => b[1] - a[1])[0];

    const telemetryGaps: string[] = [];
    if (dq.telemetryCoverage.pctWithTokens < 90) telemetryGaps.push(`Token telemetry present on ${dq.telemetryCoverage.pctWithTokens}% of runs`);
    if (dq.unattributedRuns > 0) telemetryGaps.push(`${dq.unattributedRuns} run(s) lack project attribution`);

    return {
      generatedAt: new Date().toISOString(),
      measurementPeriod: `All ${runs.length} recorded runs`,
      fleetHealthSummary: `${online}/${machines.length} canonical machines online · ${succeeded}/${runs.length} runs succeeded (${rate}%).`,
      criticalIncidents,
      topPerformers,
      underutilizedMachines,
      topTokenProject: topProj ? { projectId: topProj[0], tokens: topProj[1] } : null,
      telemetryGaps,
      nextActions: [
        { title: 'Inspect Project Execution Flow', reason: 'Trace token & failure paths by project', targetWorkspace: 'intelligence' },
        { title: 'Verify Endpoint Readiness', reason: 'Probe all local & Tailscale runtimes', targetWorkspace: 'endpoints' },
        { title: 'Review Data Quality', reason: `${dq.resolvedDuplicates.length} duplicate machine groups reconciled`, targetWorkspace: 'fleet' },
      ],
    };
  }

  answerQuestion(question: string, opts?: { mode?: AnalystMode; projectId?: string; contextObject?: string }): AnalystAnswer {
    const identity = new CanonicalIdentityService(this.store);
    const { machines } = identity.getCanonicalFleet();
    let runs = this.store.listRuns();
    if (opts?.projectId && opts.projectId !== 'all') {
      runs = runs.filter(r => (r.project_id || 'Unattributed Project') === opts.projectId);
    }

    const q = question.toLowerCase();
    const mode = opts?.mode;
    const succeeded = runs.filter(r => isSuccess(r.status)).length;
    const failed = runs.filter(r => isFailure(r.status)).length;
    const totalTokens = runs.reduce((s, r) => s + (r.input_tokens ?? 0) + (r.output_tokens ?? 0), 0);

    let directAnswer = `Across ${runs.length} runs, ${succeeded} succeeded (${runs.length > 0 ? Math.round((succeeded / runs.length) * 100) : 0}%) consuming ${(totalTokens / 1000).toFixed(1)}K tokens.`;
    let targetWorkspace = 'overview';
    let items: Array<{ label: string; value: number }> = machines.slice(0, 6).map(m => ({ label: m.name, value: m.totalRuns }));
    let chartTitle = 'Runs by Canonical Machine';
    let claims: AnalystClaim[] = [
      { text: directAnswer, classification: 'measured_result', evidenceCount: runs.length },
      { text: `${machines.length} canonical machines evaluated`, classification: 'observed_fact', evidenceCount: machines.length },
    ];
    let remediationSteps: string[] = [];
    let recommendedAction = 'Open Overview to inspect live fleet metrics.';

    const isFailureIntent = mode === 'failure' || /fail|error|degraded|fix|why|broken|issue|critical/.test(q);
    const isModelIntent = mode === 'model' || /model|qwen|mlx|task|coding|review|testing/.test(q);
    const isPerfIntent = mode === 'performance' || /speed|tps|tok\/s|latency|time|slow|fast|reduce execution/.test(q);
    const isCostIntent = mode === 'cost' || mode === 'context' || /project|token|cost|waste|context/.test(q);

    if (isFailureIntent) {
      const diag = new FailureDiagnosticsService(this.store, identity).analyze(runs);
      const logStats = this.store.getLlmLogStats();
      const topCauses = diag.rootCauses.slice(0, 4);
      const topCauseStr = topCauses.slice(0, 3).map(c => `${c.title} (${c.failureCount})`).join('; ');
      const logErrNote = logStats.recentErrors.length > 0
        ? ` Plus ${logStats.recentErrors.length} recent LLM server log error(s) across ${Object.keys(logStats.byMachine).length} machine(s).`
        : '';
      directAnswer = `${diag.totalFailed} of ${diag.totalRuns} runs failed (${Math.round(diag.overallFailureRate * 100)}%), wasting ${(diag.totalWastedTokens / 1000).toFixed(1)}K tokens. Top causes: ${topCauseStr || 'none recorded'}.${logErrNote}`;
      claims = [
        ...topCauses.map(c => ({
          text: `${c.title}: ${c.failureCount} failures (${(c.wastedTokens / 1000).toFixed(1)}K wasted tok)`,
          classification: 'measured_result' as ClaimClassification,
          evidenceCount: c.failureCount,
        })),
        ...(logStats.recentErrors.slice(0, 2).map(e => ({
          text: `[${e.machine_id}/${e.runtime}] ${e.message.slice(0, 100)}`,
          classification: 'observed_fact' as ClaimClassification,
          evidenceCount: 1,
        }))),
      ];
      remediationSteps = [
        ...topCauses.slice(0, 3).map(c => c.recommendedFixes[0]).filter((s): s is string => Boolean(s)),
        ...diag.hotspots.slice(0, 2).map(h => h.suggestedAction),
      ].slice(0, 5);
      items = diag.rootCauses.slice(0, 6).map(c => ({ label: c.title, value: c.failureCount }));
      chartTitle = 'Failures by Root Cause';
      targetWorkspace = 'optimization';
      recommendedAction = 'Open Optimization Lab to inspect step-by-step fix playbooks and approve routing guards.';
    } else if (isModelIntent) {
      const catalog = new ModelCatalogService(this.store, identity).buildCatalog();
      const active = catalog.models.filter(m => !m.isNonLlmRunner && m.attempts > 0);
      const best = catalog.summary.mostReliableModel;
      const fastest = catalog.summary.fastestModel;
      directAnswer = `${active.length} active LLM models evaluated. Most reliable: ${best ?? 'n/a'}${catalog.summary.mostReliableRate !== null ? ` (${Math.round(catalog.summary.mostReliableRate * 100)}% pass)` : ''}; fastest peak: ${fastest ?? 'n/a'}${catalog.summary.peakOutputTps !== null ? ` (${catalog.summary.peakOutputTps} tok/s)` : ''}.`;
      claims = active.slice(0, 4).map(m => ({
        text: `${m.shortName}: ${m.attempts} runs, ${Math.round((m.successRate ?? 0) * 100)}% pass${m.avgOutputTps ? `, ${m.avgOutputTps} tok/s` : ''}`,
        classification: 'measured_result' as ClaimClassification,
        evidenceCount: m.attempts,
      }));
      remediationSteps = catalog.failureDiagnostics.hotspots.slice(0, 3).map(h => h.suggestedAction);
      items = active.slice(0, 6).map(m => ({ label: m.shortName, value: Math.round((m.successRate ?? 0) * 100) }));
      chartTitle = 'Model Success Rate (%)';
      targetWorkspace = 'models';
      recommendedAction = 'Open Models Observatory to inspect the Model × Task Type Performance Matrix.';
    } else if (isPerfIntent) {
      const catalog = new ModelCatalogService(this.store, identity).buildCatalog();
      const withTps = catalog.models.filter(m => !m.isNonLlmRunner && (m.avgOutputTps ?? 0) > 0);
      const avgTps = catalog.summary.avgOutputTps;
      const peakTps = catalog.summary.peakOutputTps;
      directAnswer = avgTps !== null
        ? `Average measured throughput is ${avgTps} tok/s (peak ${peakTps ?? avgTps} tok/s on ${catalog.summary.fastestModel ?? 'local'}). ${failed} failed runs consumed avoidable worker time.`
        : `No measured tok/s samples in this scope yet; ${machines.filter(m => m.status === 'online').length}/${machines.length} machines are online.`;
      items = withTps.length > 0
        ? withTps.slice(0, 6).map(m => ({ label: m.shortName, value: m.avgOutputTps ?? 0 }))
        : machines.slice(0, 6).map(m => ({ label: m.name, value: m.totalRuns }));
      chartTitle = withTps.length > 0 ? 'Measured Throughput (tok/s)' : 'Runs by Canonical Machine';
      remediationSteps = [
        'Keep primary 30B coder models preloaded on GX10 and Mac Studio to avoid cold-load latency.',
        'Route latency-sensitive structured tasks to fastest measured models (e.g. lfm2.5:8b / qwen3-coder-next).',
        'Eliminate top failure retries in Optimization Lab to reclaim wasted worker-seconds.',
      ];
      targetWorkspace = 'models';
      recommendedAction = 'Open Models Observatory to compare tok/s vs reliability.';
    } else if (isCostIntent) {
      const projMap = new Map<string, number>();
      for (const r of runs) {
        const p = r.project_id || 'Unattributed Project';
        projMap.set(p, (projMap.get(p) ?? 0) + (r.input_tokens ?? 0) + (r.output_tokens ?? 0));
      }
      const sorted = Array.from(projMap.entries()).sort((a, b) => b[1] - a[1]);
      if (sorted[0]) directAnswer = `Top token consumer is ${sorted[0][0]} with ${(sorted[0][1] / 1000).toFixed(1)}K tokens across ${runs.length} runs.`;
      items = sorted.slice(0, 6).map(([label, value]) => ({ label, value }));
      chartTitle = 'Tokens by Project';
      remediationSteps = [
        'Compact oversized prompts on failed coding/test_generation runs to cut wasted token burn.',
        'Route low-pass-rate workloads to higher-reliability models before retrying.',
      ];
      targetWorkspace = 'intelligence';
      recommendedAction = 'Open Execution Flow to trace token consumption by project.';
    } else {
      const online = machines.filter(m => m.status === 'online');
      const topMach = machines.filter(m => m.totalRuns > 0).sort((a, b) => b.succeededRuns - a.succeededRuns)[0];
      directAnswer = `${online.length}/${machines.length} canonical machines online · ${succeeded}/${runs.length} runs succeeded (${runs.length > 0 ? Math.round((succeeded / runs.length) * 100) : 0}%).${topMach ? ` Top worker: ${topMach.name} (${topMach.succeededRuns}/${topMach.totalRuns} succeeded).` : ''}`;
      items = machines.slice(0, 6).map(m => ({ label: m.name, value: m.succeededRuns }));
      chartTitle = 'Succeeded Runs by Canonical Machine';
      remediationSteps = [
        'Inspect offline/degraded nodes in Fleet & Memory Capacity.',
        'Review top failure drivers in Optimization Lab to lift overall pass rate.',
      ];
      targetWorkspace = 'fleet';
      recommendedAction = 'Open Fleet to inspect machine capacity and readiness.';
    }

    return {
      question,
      mode,
      summary: directAnswer,
      directAnswer,
      claims,
      chartSpec: { type: 'bar', title: chartTitle, items },
      measurementPeriod: `All ${runs.length} recorded runs`,
      confidenceAndLimitations: 'Deterministic query over canonical SQLite ledger.',
      recommendedAction,
      remediationSteps,
      targetWorkspace,
      generatedAt: new Date().toISOString(),
    };
  }
}
