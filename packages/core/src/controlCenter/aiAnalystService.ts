import type { ControlCenterStore } from './controlCenterStore.js';
import { CanonicalIdentityService } from './canonicalIdentityService.js';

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
    const succeeded = runs.filter(r => isSuccess(r.status)).length;
    const totalTokens = runs.reduce((s, r) => s + (r.input_tokens ?? 0) + (r.output_tokens ?? 0), 0);

    let directAnswer = `Across ${runs.length} runs, ${succeeded} succeeded (${runs.length > 0 ? Math.round((succeeded / runs.length) * 100) : 0}%) consuming ${(totalTokens / 1000).toFixed(1)}K tokens.`;
    let targetWorkspace = 'overview';
    let items: Array<{ label: string; value: number }> = machines.slice(0, 6).map(m => ({ label: m.name, value: m.totalRuns }));
    let chartTitle = 'Runs by Canonical Machine';

    if (q.includes('project') || q.includes('token')) {
      const projMap = new Map<string, number>();
      for (const r of runs) {
        const p = r.project_id || 'Unattributed Project';
        projMap.set(p, (projMap.get(p) ?? 0) + (r.input_tokens ?? 0) + (r.output_tokens ?? 0));
      }
      const sorted = Array.from(projMap.entries()).sort((a, b) => b[1] - a[1]);
      if (sorted[0]) directAnswer = `Top token consumer is ${sorted[0][0]} with ${(sorted[0][1] / 1000).toFixed(1)}K tokens.`;
      items = sorted.slice(0, 6).map(([label, value]) => ({ label, value }));
      chartTitle = 'Tokens by Project';
      targetWorkspace = 'intelligence';
    } else if (q.includes('fail') || q.includes('error') || q.includes('degraded')) {
      const failed = runs.filter(r => !isSuccess(r.status));
      directAnswer = `${failed.length} of ${runs.length} runs failed. Check Runs & Replay or Endpoint Observatory for root causes.`;
      targetWorkspace = 'runs';
    }

    return {
      question,
      mode: opts?.mode,
      summary: directAnswer,
      directAnswer,
      claims: [
        { text: directAnswer, classification: 'measured_result', evidenceCount: runs.length },
        { text: `${machines.length} canonical machines evaluated`, classification: 'observed_fact', evidenceCount: machines.length },
      ],
      chartSpec: { type: 'bar', title: chartTitle, items },
      measurementPeriod: `All ${runs.length} recorded runs`,
      confidenceAndLimitations: 'Deterministic query over canonical SQLite ledger.',
      recommendedAction: `Open ${targetWorkspace} to inspect supporting records.`,
      targetWorkspace,
      generatedAt: new Date().toISOString(),
    };
  }
}
