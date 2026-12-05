import type { ControlCenterStore, PerformanceHistoryRecord } from './controlCenterStore.js';
import type { CanonicalIdentityService } from './canonicalIdentityService.js';
import { FailureDiagnosticsService, type FailureDiagnosticsReport } from './failureDiagnosticsService.js';

export type ModelSizeBand = '<2B' | '2-8B' | '8-16B' | '16-32B' | '32-72B' | '72B+' | 'unknown';
export type AlignmentProfile = 'documented_safety_aligned' | 'instruction_tuned' | 'modified_abliterated' | 'base_pretrained' | 'unknown';

export interface ModelTaskPerf {
  taskType: string;
  attempts: number;
  succeeded: number;
  failed: number;
  successRate: number | null;
  inputTokens: number;
  outputTokens: number;
  totalTokens: number;
  wastedTokens: number;
  avgOutputTps: number | null;
  peakOutputTps: number | null;
  avgDurationMs: number | null;
  measuredTpsSamples: number;
}

export interface ModelMatrixCell {
  model: string;
  shortModel: string;
  family: string;
  taskType: string;
  attempts: number;
  succeeded: number;
  failed: number;
  successRate: number | null;
  inputTokens: number;
  outputTokens: number;
  totalTokens: number;
  avgOutputTps: number | null;
  avgDurationMs: number | null;
}

export interface ModelCatalogSummary {
  totalModels: number;
  totalEntries: number;
  loadedModels: number;
  totalInputTokens: number;
  totalOutputTokens: number;
  totalTokens: number;
  wastedTokens: number;
  avgOutputTps: number | null;
  peakOutputTps: number | null;
  avgTtftMs: number | null;
  measuredTpsSamples: number;
  fastestModel: string | null;
  mostReliableModel: string | null;
  mostReliableRate: number | null;
  mostActiveModel: string | null;
}

export interface ModelCatalogEntry {
  canonicalName: string;
  shortName: string;
  isNonLlmRunner: boolean;
  publisher: string;
  family: string;
  distributionChannel: string;
  totalParamsB: number | null;
  activeParamsB: number | null;
  sizeBand: ModelSizeBand;
  quantization: string | null;
  estimatedStorageGb: number | null;
  contextLimit: number | null;
  alignmentProfile: AlignmentProfile;
  policyEnforcement: {
    wazirPolicyEnforced: boolean;
    sandboxRestricted: boolean;
    projectRestrictions: string[];
  };
  capabilities: string[];
  runtimes: string[];
  deployments: Array<{ machineId: string; machineName: string; runtime: string; state: string }>;
  loadedCount: number;
  attempts: number;
  succeeded: number;
  failed: number;
  successRate: number | null;
  inputTokens: number;
  outputTokens: number;
  totalTokens: number;
  wastedTokens: number;
  tokensPerSuccess: number | null;
  avgTps: number | null;
  avgOutputTps: number | null;
  peakOutputTps: number | null;
  avgTotalTps: number | null;
  avgTtftMs: number | null;
  avgDurationMs: number | null;
  measuredTpsSamples: number;
  byTaskType: ModelTaskPerf[];
  topFailureReason: string | null;
}

const NON_LLM_RUNNER_RE = /^(unknown|shell|playwright[-_].*|vite-vitest-.*|node-audit-generator|pipeline-web-sync)$/i;

function isSuccess(status?: string | null): boolean {
  return ['succeeded', 'completed', 'ok', 'passed'].includes((status || '').toLowerCase());
}

function isFailure(status?: string | null): boolean {
  return ['failed', 'error', 'timeout', 'cancelled'].includes((status || '').toLowerCase());
}

export function normalizeTaskType(raw?: string | null): string {
  const s = (raw || '').trim().toLowerCase();
  if (!s) return 'General';
  if (['coding', 'code_patch', 'refactor'].includes(s)) return 'Coding';
  if (['review', 'architecture_review'].includes(s)) return 'Review';
  if (['testing', 'test_generation', 'e2e_playwright', 'remote_test_shard'].includes(s)) return 'Testing';
  if (s === 'bug_fix') return 'Bug Fix';
  if ([
    'verification', 'vision_qa', 'remote_verification', 'remote_regression_gate',
    'remote_build_and_unit', 'remote_build_gate', 'remote_pipeline_gate', 'remote_perf_shard',
  ].includes(s)) {
    return 'Verification';
  }
  if (s === 'fast_structured') return 'Structured';
  if (['distributed', 'fan_out_fan_in', 'fanout'].includes(s)) return 'Distributed';
  return 'General';
}

export function shortenModelName(name: string): string {
  let s = name.trim();
  const isMlx = s.toLowerCase().includes('mlx');
  s = s.replace(/^mlx-community\//i, '').replace(/^hf\.co\/[^/]+\//i, '').replace(/^huihui_ai\//i, '');
  s = s.replace(/-Instruct-4bit$/i, '-4bit').replace(/-Instruct-8bit$/i, '-8bit');
  if (isMlx && !s.toLowerCase().includes('mlx')) {
    s = `${s} (MLX)`;
  }
  if (s.length > 26) {
    s = `${s.slice(0, 23)}...`;
  }
  return s;
}

function parseFamilyAndPublisher(name: string, isNonLlmRunner: boolean): { family: string; publisher: string } {
  if (isNonLlmRunner) return { family: 'Execution Tool', publisher: 'Local Runner' };
  const l = name.toLowerCase();
  if (l.includes('qwen')) return { family: 'Qwen', publisher: 'Alibaba / Qwen' };
  if (l.includes('deepseek')) return { family: 'DeepSeek', publisher: 'DeepSeek' };
  if (l.includes('lfm') || l.includes('liquid')) return { family: 'Liquid AI', publisher: 'Liquid AI' };
  if (l.includes('gemma')) return { family: 'Gemma', publisher: 'Google' };
  if (l.includes('gemini')) return { family: 'Gemini', publisher: 'Google' };
  if (l.includes('gpt-oss')) return { family: 'GPT-OSS', publisher: 'OpenAI' };
  if (l.includes('glm')) return { family: 'GLM', publisher: 'Zhipu AI' };
  if (l.includes('inkling')) return { family: 'Inkling', publisher: 'Inkling' };
  if (l.includes('llama')) return { family: 'Llama', publisher: 'Meta' };
  if (l.includes('nemotron')) return { family: 'Nemotron', publisher: 'NVIDIA' };
  return { family: 'Other', publisher: 'Unknown' };
}

function parseParams(name: string): { totalParamsB: number | null; activeParamsB: number | null; sizeBand: ModelSizeBand } {
  const m = name.match(/(\d+(?:\.\d+)?)b(?:-a(\d+(?:\.\d+)?)b)?/i);
  if (!m) return { totalParamsB: null, activeParamsB: null, sizeBand: 'unknown' };
  const total = Number(m[1]);
  const active = m[2] ? Number(m[2]) : null;
  let sizeBand: ModelSizeBand = 'unknown';
  if (total < 2) sizeBand = '<2B';
  else if (total < 8) sizeBand = '2-8B';
  else if (total < 16) sizeBand = '8-16B';
  else if (total < 32) sizeBand = '16-32B';
  else if (total < 72) sizeBand = '32-72B';
  else sizeBand = '72B+';
  return { totalParamsB: total, activeParamsB: active, sizeBand };
}

function parseChannel(name: string, runtimes: string[]): string {
  const l = name.toLowerCase();
  if (l.startsWith('hf.co/') || l.includes('gguf')) return 'Hugging Face GGUF';
  if (l.includes('mlx') || runtimes.includes('mlx')) return 'MLX Community';
  if (runtimes.includes('lmstudio')) return 'LM Studio';
  if (runtimes.includes('ollama')) return 'Ollama Registry';
  return 'Local';
}

function parseAlignment(name: string): AlignmentProfile {
  const l = name.toLowerCase();
  if (l.includes('abliterated')) return 'modified_abliterated';
  if (l.includes('instruct') || l.includes('coder') || l.includes('chat')) return 'instruction_tuned';
  return 'unknown';
}

function parseCapabilities(name: string): string[] {
  const l = name.toLowerCase();
  const caps: string[] = [];
  if (l.includes('coder')) caps.push('coding');
  if (l.includes('vl') || l.includes('vision')) caps.push('vision');
  if (l.includes('omni') || l.includes('audio')) caps.push('audio');
  if (l.includes('embed')) caps.push('embeddings');
  if (l.includes('deepseek') || l.includes('qwen3') || l.includes('gpt-oss')) caps.push('reasoning');
  if (caps.length === 0) caps.push('general');
  return caps;
}

interface TaskAcc {
  attempts: number;
  succeeded: number;
  failed: number;
  inputTokens: number;
  outputTokens: number;
  wastedTokens: number;
  outTpsSum: number;
  outTpsCount: number;
  peakOutTps: number | null;
  durSum: number;
  durCount: number;
}

export class ModelCatalogService {
  constructor(
    private readonly store: ControlCenterStore,
    private readonly identity: CanonicalIdentityService
  ) {}

  buildCatalog(): {
    models: ModelCatalogEntry[];
    families: Array<{ family: string; count: number }>;
    sizeBands: Array<{ band: string; count: number }>;
    summary: ModelCatalogSummary;
    taskTypes: string[];
    matrix: ModelMatrixCell[];
    failureDiagnostics: FailureDiagnosticsReport;
  } {
    const instances = this.store.listModelInstances();
    const runs = this.store.listRuns();
    const perfRows = this.store.listPerformanceHistory();
    const perfByRunId = new Map<string, PerformanceHistoryRecord>();
    for (const p of perfRows) {
      if (p.run_id && !perfByRunId.has(p.run_id)) {
        perfByRunId.set(p.run_id, p);
      }
    }

    const { machines } = this.identity.getCanonicalFleet();
    const machineNames = new Map(machines.map(m => [m.id, m.name]));

    const map = new Map<string, ModelCatalogEntry>();
    const ensure = (name: string): ModelCatalogEntry => {
      let entry = map.get(name);
      if (!entry) {
        const isNonLlmRunner = NON_LLM_RUNNER_RE.test(name.trim());
        const { family, publisher } = parseFamilyAndPublisher(name, isNonLlmRunner);
        const { totalParamsB, activeParamsB, sizeBand } = parseParams(name);
        const alignmentProfile = parseAlignment(name);
        const l = name.toLowerCase();
        const projectRestrictions = (l.includes('abliterated') || l.includes('osint') || l.includes('cyber'))
          ? ['lorecraft:disallowed', 'lorequest:disallowed']
          : [];
        entry = {
          canonicalName: name,
          shortName: shortenModelName(name),
          isNonLlmRunner,
          publisher,
          family,
          distributionChannel: 'Local',
          totalParamsB,
          activeParamsB,
          sizeBand,
          quantization: null,
          estimatedStorageGb: totalParamsB ? Number((totalParamsB * 0.65).toFixed(1)) : null,
          contextLimit: null,
          alignmentProfile,
          policyEnforcement: {
            wazirPolicyEnforced: true,
            sandboxRestricted: true,
            projectRestrictions,
          },
          capabilities: parseCapabilities(name),
          runtimes: [],
          deployments: [],
          loadedCount: 0,
          attempts: 0,
          succeeded: 0,
          failed: 0,
          successRate: null,
          inputTokens: 0,
          outputTokens: 0,
          totalTokens: 0,
          wastedTokens: 0,
          tokensPerSuccess: null,
          avgTps: null,
          avgOutputTps: null,
          peakOutputTps: null,
          avgTotalTps: null,
          avgTtftMs: null,
          avgDurationMs: null,
          measuredTpsSamples: 0,
          byTaskType: [],
          topFailureReason: null,
        };
        map.set(name, entry);
      }
      return entry;
    };

    for (const inst of instances) {
      const entry = ensure(inst.model_id);
      const cid = this.identity.resolveMachineId(inst.machine_id);
      if (!entry.runtimes.includes(inst.runtime)) entry.runtimes.push(inst.runtime);
      if (!entry.quantization && inst.quantization) entry.quantization = inst.quantization;
      if (!entry.contextLimit && inst.context_limit) entry.contextLimit = inst.context_limit;
      if (inst.vram_gb && (!entry.estimatedStorageGb || inst.vram_gb > entry.estimatedStorageGb)) {
        entry.estimatedStorageGb = inst.vram_gb;
      }
      if (inst.state === 'loaded') entry.loadedCount += 1;
      entry.deployments.push({
        machineId: cid,
        machineName: machineNames.get(cid) ?? cid,
        runtime: inst.runtime,
        state: inst.state,
      });
    }

    const outTpsAcc = new Map<string, { sum: number; count: number; peak: number | null }>();
    const totalTpsAcc = new Map<string, { sum: number; count: number }>();
    const ttftAcc = new Map<string, { sum: number; count: number }>();
    const durAcc = new Map<string, { sum: number; count: number }>();
    const taskMap = new Map<string, Map<string, TaskAcc>>();

    let globalOutTpsSum = 0;
    let globalOutTpsCount = 0;
    let globalPeakOutTps: number | null = null;
    let globalTtftSum = 0;
    let globalTtftCount = 0;

    for (const run of runs) {
      const name = run.model_id || 'unknown';
      const entry = ensure(name);
      const perf = perfByRunId.get(run.id);

      const ok = isSuccess(run.status);
      const inTok = run.input_tokens ?? perf?.input_tokens ?? 0;
      const outTok = run.output_tokens ?? perf?.output_tokens ?? 0;
      const totTok = inTok + outTok;
      const durMs = (typeof run.duration_ms === 'number' && run.duration_ms > 0)
        ? run.duration_ms
        : (typeof perf?.duration_ms === 'number' && perf.duration_ms > 0 ? perf.duration_ms : null);
      const rawTps = (typeof run.tps === 'number' && run.tps > 0)
        ? run.tps
        : (typeof perf?.tps === 'number' && perf.tps > 0 ? perf.tps : null);
      const effectiveOutTps = rawTps ?? (outTok > 0 && durMs !== null ? (outTok * 1000) / durMs : null);
      const effectiveTotalTps = (totTok > 0 && durMs !== null)
        ? (totTok * 1000) / durMs
        : effectiveOutTps;
      const ttftMs = (typeof run.ttft_ms === 'number' && run.ttft_ms > 0)
        ? run.ttft_ms
        : (typeof perf?.ttft_ms === 'number' && perf.ttft_ms > 0 ? perf.ttft_ms : null);

      entry.attempts += 1;
      if (ok) entry.succeeded += 1;
      else if (isFailure(run.status)) {
        entry.failed += 1;
        entry.wastedTokens += totTok;
      }
      entry.inputTokens += inTok;
      entry.outputTokens += outTok;
      entry.totalTokens += totTok;

      if (effectiveOutTps !== null && effectiveOutTps > 0) {
        const p = outTpsAcc.get(name) ?? { sum: 0, count: 0, peak: null };
        p.sum += effectiveOutTps;
        p.count += 1;
        p.peak = p.peak === null ? effectiveOutTps : Math.max(p.peak, effectiveOutTps);
        outTpsAcc.set(name, p);

        if (!entry.isNonLlmRunner) {
          globalOutTpsSum += effectiveOutTps;
          globalOutTpsCount += 1;
          globalPeakOutTps = globalPeakOutTps === null ? effectiveOutTps : Math.max(globalPeakOutTps, effectiveOutTps);
        }
      }
      if (effectiveTotalTps !== null && effectiveTotalTps > 0) {
        const p = totalTpsAcc.get(name) ?? { sum: 0, count: 0 };
        p.sum += effectiveTotalTps;
        p.count += 1;
        totalTpsAcc.set(name, p);
      }
      if (ttftMs !== null && ttftMs > 0) {
        const p = ttftAcc.get(name) ?? { sum: 0, count: 0 };
        p.sum += ttftMs;
        p.count += 1;
        ttftAcc.set(name, p);
        if (!entry.isNonLlmRunner) {
          globalTtftSum += ttftMs;
          globalTtftCount += 1;
        }
      }
      if (durMs !== null && durMs > 0) {
        const p = durAcc.get(name) ?? { sum: 0, count: 0 };
        p.sum += durMs;
        p.count += 1;
        durAcc.set(name, p);
      }

      const taskType = normalizeTaskType(run.pattern || perf?.workload);
      let perModelTasks = taskMap.get(name);
      if (!perModelTasks) {
        perModelTasks = new Map<string, TaskAcc>();
        taskMap.set(name, perModelTasks);
      }
      const tAcc = perModelTasks.get(taskType) ?? {
        attempts: 0,
        succeeded: 0,
        failed: 0,
        inputTokens: 0,
        outputTokens: 0,
        wastedTokens: 0,
        outTpsSum: 0,
        outTpsCount: 0,
        peakOutTps: null,
        durSum: 0,
        durCount: 0,
      };
      tAcc.attempts += 1;
      if (ok) tAcc.succeeded += 1;
      else if (isFailure(run.status)) {
        tAcc.failed += 1;
        tAcc.wastedTokens += totTok;
      }
      tAcc.inputTokens += inTok;
      tAcc.outputTokens += outTok;
      if (effectiveOutTps !== null && effectiveOutTps > 0) {
        tAcc.outTpsSum += effectiveOutTps;
        tAcc.outTpsCount += 1;
        tAcc.peakOutTps = tAcc.peakOutTps === null ? effectiveOutTps : Math.max(tAcc.peakOutTps, effectiveOutTps);
      }
      if (durMs !== null && durMs > 0) {
        tAcc.durSum += durMs;
        tAcc.durCount += 1;
      }
      perModelTasks.set(taskType, tAcc);
    }

    const familyCounts = new Map<string, number>();
    const bandCounts = new Map<string, number>();
    for (const entry of map.values()) {
      entry.distributionChannel = parseChannel(entry.canonicalName, entry.runtimes);
      entry.successRate = entry.attempts > 0 ? entry.succeeded / entry.attempts : null;
      entry.tokensPerSuccess = entry.succeeded > 0 ? Math.round(entry.totalTokens / entry.succeeded) : null;

      const ot = outTpsAcc.get(entry.canonicalName);
      entry.avgOutputTps = ot && ot.count > 0 ? Number((ot.sum / ot.count).toFixed(2)) : null;
      entry.avgTps = entry.avgOutputTps;
      entry.peakOutputTps = ot && ot.peak !== null ? Number(ot.peak.toFixed(2)) : null;
      entry.measuredTpsSamples = ot?.count ?? 0;

      const ttTotal = totalTpsAcc.get(entry.canonicalName);
      entry.avgTotalTps = ttTotal && ttTotal.count > 0 ? Number((ttTotal.sum / ttTotal.count).toFixed(2)) : null;

      const tt = ttftAcc.get(entry.canonicalName);
      entry.avgTtftMs = tt && tt.count > 0 ? Number((tt.sum / tt.count).toFixed(1)) : null;

      const da = durAcc.get(entry.canonicalName);
      entry.avgDurationMs = da && da.count > 0 ? Number((da.sum / da.count).toFixed(1)) : null;

      const perModelTasks = taskMap.get(entry.canonicalName);
      if (perModelTasks) {
        entry.byTaskType = Array.from(perModelTasks.entries())
          .map(([taskType, a]): ModelTaskPerf => ({
            taskType,
            attempts: a.attempts,
            succeeded: a.succeeded,
            failed: a.failed,
            successRate: a.attempts > 0 ? a.succeeded / a.attempts : null,
            inputTokens: a.inputTokens,
            outputTokens: a.outputTokens,
            totalTokens: a.inputTokens + a.outputTokens,
            wastedTokens: a.wastedTokens,
            avgOutputTps: a.outTpsCount > 0 ? Number((a.outTpsSum / a.outTpsCount).toFixed(2)) : null,
            peakOutputTps: a.peakOutTps !== null ? Number(a.peakOutTps.toFixed(2)) : null,
            avgDurationMs: a.durCount > 0 ? Number((a.durSum / a.durCount).toFixed(1)) : null,
            measuredTpsSamples: a.outTpsCount,
          }))
          .sort((a, b) => b.attempts - a.attempts);
      }

      if (!entry.isNonLlmRunner) {
        familyCounts.set(entry.family, (familyCounts.get(entry.family) ?? 0) + 1);
        bandCounts.set(entry.sizeBand, (bandCounts.get(entry.sizeBand) ?? 0) + 1);
      }
    }

    const failureDiagnostics = new FailureDiagnosticsService(this.store, this.identity).analyze(runs);
    for (const entry of map.values()) {
      entry.topFailureReason = failureDiagnostics.modelTopCause[entry.canonicalName] ?? null;
    }

    const models = Array.from(map.values()).sort((a, b) => b.attempts - a.attempts || b.deployments.length - a.deployments.length);
    const llmModels = models.filter(m => !m.isNonLlmRunner);
    const activeLlmModels = llmModels.filter(m => m.attempts > 0);

    // Build Model x Task-Type matrix for top 12 active LLM models
    const matrixModels = activeLlmModels.slice(0, 12);
    const taskTotals = new Map<string, number>();
    const matrix: ModelMatrixCell[] = [];
    for (const m of matrixModels) {
      for (const t of m.byTaskType) {
        taskTotals.set(t.taskType, (taskTotals.get(t.taskType) ?? 0) + t.attempts);
        matrix.push({
          model: m.canonicalName,
          shortModel: m.shortName,
          family: m.family,
          taskType: t.taskType,
          attempts: t.attempts,
          succeeded: t.succeeded,
          failed: t.failed,
          successRate: t.successRate,
          inputTokens: t.inputTokens,
          outputTokens: t.outputTokens,
          totalTokens: t.totalTokens,
          avgOutputTps: t.avgOutputTps,
          avgDurationMs: t.avgDurationMs,
        });
      }
    }
    const taskTypes = Array.from(taskTotals.entries())
      .sort((a, b) => b[1] - a[1])
      .map(([k]) => k);

    const fastest = llmModels
      .filter(m => (m.peakOutputTps ?? 0) > 0)
      .sort((a, b) => (b.peakOutputTps ?? 0) - (a.peakOutputTps ?? 0))[0] ?? null;

    const reliablePool = llmModels.filter(m => m.attempts >= 5 && m.successRate !== null);
    const mostReliable = (reliablePool.length > 0 ? reliablePool : activeLlmModels.filter(m => m.successRate !== null))
      .sort((a, b) => (b.successRate ?? 0) - (a.successRate ?? 0) || b.attempts - a.attempts)[0] ?? null;

    const summary: ModelCatalogSummary = {
      totalModels: llmModels.length,
      totalEntries: models.length,
      loadedModels: llmModels.reduce((s, m) => s + m.loadedCount, 0),
      totalInputTokens: models.reduce((s, m) => s + m.inputTokens, 0),
      totalOutputTokens: models.reduce((s, m) => s + m.outputTokens, 0),
      totalTokens: models.reduce((s, m) => s + m.totalTokens, 0),
      wastedTokens: models.reduce((s, m) => s + m.wastedTokens, 0),
      avgOutputTps: globalOutTpsCount > 0 ? Number((globalOutTpsSum / globalOutTpsCount).toFixed(2)) : null,
      peakOutputTps: globalPeakOutTps !== null ? Number(globalPeakOutTps.toFixed(2)) : null,
      avgTtftMs: globalTtftCount > 0 ? Number((globalTtftSum / globalTtftCount).toFixed(1)) : null,
      measuredTpsSamples: globalOutTpsCount,
      fastestModel: fastest?.canonicalName ?? null,
      mostReliableModel: mostReliable?.canonicalName ?? null,
      mostReliableRate: mostReliable?.successRate ?? null,
      mostActiveModel: activeLlmModels[0]?.canonicalName ?? null,
    };

    return {
      models,
      families: Array.from(familyCounts.entries()).map(([family, count]) => ({ family, count })).sort((a, b) => b.count - a.count),
      sizeBands: Array.from(bandCounts.entries()).map(([band, count]) => ({ band, count })),
      summary,
      taskTypes,
      matrix,
      failureDiagnostics,
    };
  }
}
