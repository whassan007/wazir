import { existsSync, readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import type { ControlCenterStore } from './controlCenterStore.js';

export type MemoryType = 'unified' | 'dedicated' | 'system_only' | 'unknown';
export type MemoryBand = '>=128GB' | '64-128GB' | '32-64GB' | '16-32GB' | '<16GB' | 'cpu_only' | 'unknown';

export interface CanonicalMachine {
  id: string;
  name: string;
  aliases: string[];
  sourceRecordIds: string[];
  platform: string;
  arch: string;
  status: string;
  address?: string;
  sshAlias?: string;
  accelerator?: string;
  ramGb: number | null;
  vramGb: number | null;
  memoryType: MemoryType;
  memoryBand: MemoryBand;
  cpuCores: number | null;
  availableMemoryGb: number | null;
  loadedMemoryGb: number;
  gpuUtil: number | null;
  maxConcurrency: number;
  roles: string[];
  excludedProjects: string[];
  loadedModels: string[];
  installedModels: string[];
  activeRuns: number;
  totalRuns: number;
  succeededRuns: number;
  failedRuns: number;
  successRate: number | null;
  inputTokens: number;
  outputTokens: number;
  wastedTokens: number;
  totalTokens: number;
  avgTps: number | null;
  peakTps: number | null;
  avgTtftMs: number | null;
  endpointCount: number;
}

export interface AgentExecutionSource {
  id: string;
  kind: 'agent' | 'tool' | 'unknown';
  runs: number;
  succeeded: number;
  failed: number;
  totalTokens: number;
}

export interface DataQualityReport {
  rawMachineCount: number;
  canonicalMachineCount: number;
  resolvedDuplicates: Array<{ canonicalId: string; canonicalName: string; mergedIds: string[] }>;
  suspectedDuplicates: Array<{ reason: string; ids: string[] }>;
  nonLlmSources: AgentExecutionSource[];
  unattributedRuns: number;
  unknownModelRuns: number;
  staleOrDegradedEndpoints: number;
  totalRuns: number;
  telemetryCoverage: {
    pctWithTokens: number;
    pctWithDuration: number;
    pctWithProject: number;
  };
}

export interface ModelFitResult {
  modelId: string;
  weightsGb: number;
  kvCacheGb: number;
  overheadGb: number;
  totalRequiredGb: number;
  fitStatus: 'fits_comfortably' | 'fits_tight' | 'requires_unload' | 'insufficient_memory' | 'runtime_incompatible';
  reason: string;
}

const NON_LLM_SOURCES = new Set(['agy_gemini', 'codex', 'claude', 'playwright', 'shell', 'unknown', 'gemini']);

function isSuccess(status?: string | null): boolean {
  return ['succeeded', 'completed', 'ok', 'passed'].includes((status || '').toLowerCase());
}

function computeMemoryBand(gb: number | null, isCpuOnly: boolean): MemoryBand {
  if (isCpuOnly) return 'cpu_only';
  if (gb === null || gb <= 0) return 'unknown';
  if (gb >= 128) return '>=128GB';
  if (gb >= 64) return '64-128GB';
  if (gb >= 32) return '32-64GB';
  if (gb >= 16) return '16-32GB';
  return '<16GB';
}

export class CanonicalIdentityService {
  constructor(
    private readonly store: ControlCenterStore,
    private readonly fleetConfigPath = join(homedir(), 'Code', 'llm-fleet.json')
  ) {}

  loadFleetConfig(): Record<string, any> {
    if (!existsSync(this.fleetConfigPath)) return {};
    try {
      return JSON.parse(readFileSync(this.fleetConfigPath, 'utf-8')) as Record<string, any>;
    } catch {
      return {};
    }
  }

  resolveMachineId(rawId?: string | null): string {
    const s = (rawId || 'unknown').trim();
    const lower = s.toLowerCase();
    if (NON_LLM_SOURCES.has(lower)) return lower;
    if (lower.includes('gx10') || lower.includes('100.109.69.111')) return 'gx10';
    if (lower.includes('jetson') || lower.includes('jeston') || lower.includes('100.83.18.14')) return 'jetson';
    if (lower.includes('dgx') || lower.includes('100.113.62.112')) return 'dgx';
    if (lower.includes('studio') || lower.includes('100.76.30.71')) return 'studio';
    if (lower.includes('rtx-ali-desktop') || lower.includes('rtx_desktop') || lower.includes('100.77.192.5')) return 'rtx_desktop';
    if (lower.includes('laptop-rtx') || lower.includes('laptop_rtx') || lower.includes('100.84.209.95')) return 'laptop_rtx';
    if (lower.includes('m5pro') || lower.includes('127.0.0.1')) return 'm5pro';
    if (lower === 'ssh-vps' || lower === 'ssh-vps6' || lower.includes('103.146.102.67')) return 'vps';
    return s;
  }

  getCanonicalFleet(): {
    machines: CanonicalMachine[];
    agentExecutionSources: AgentExecutionSource[];
    projectPolicies: Record<string, unknown>;
  } {
    const cfg = this.loadFleetConfig();
    const rawMachines = this.store.listMachines();
    const endpoints = this.store.listEndpoints();
    const modelInstances = this.store.listModelInstances();
    const runs = this.store.listRuns();

    const map = new Map<string, CanonicalMachine>();
    const ensure = (id: string, name: string): CanonicalMachine => {
      let m = map.get(id);
      if (!m) {
        m = {
          id,
          name,
          aliases: [],
          sourceRecordIds: [],
          platform: 'unknown',
          arch: 'unknown',
          status: 'unknown',
          ramGb: null,
          vramGb: null,
          memoryType: 'unknown',
          memoryBand: 'unknown',
          cpuCores: null,
          availableMemoryGb: null,
          loadedMemoryGb: 0,
          gpuUtil: null,
          maxConcurrency: 1,
          roles: [],
          excludedProjects: [],
          loadedModels: [],
          installedModels: [],
          activeRuns: 0,
          totalRuns: 0,
          succeededRuns: 0,
          failedRuns: 0,
          successRate: null,
          inputTokens: 0,
          outputTokens: 0,
          wastedTokens: 0,
          totalTokens: 0,
          avgTps: null,
          peakTps: null,
          avgTtftMs: null,
          endpointCount: 0,
        };
        map.set(id, m);
      }
      return m;
    };

    // Seed from llm-fleet.json first
    const orch = cfg.orchestrator;
    if (orch && orch.node) {
      const m = ensure(orch.node, `Local Orchestrator (${orch.node})`);
      m.ramGb = orch.hardware?.ram_gb ?? 24;
      m.memoryType = 'unified';
      m.accelerator = orch.hardware?.cpu ?? 'Apple Silicon';
      m.platform = 'darwin';
      m.arch = 'arm64';
      m.installedModels = orch.default_model ? [orch.default_model] : [];
      m.memoryBand = computeMemoryBand(m.ramGb, false);
    }

    const farm = cfg.worker_farm || {};
    for (const [key, node] of Object.entries<any>(farm)) {
      const cid = this.resolveMachineId(key);
      const m = ensure(cid, node.name || cid);
      m.address = node.ip || m.address;
      m.sshAlias = node.ssh_helper || m.sshAlias;
      m.ramGb = typeof node.ram_gb === 'number' ? node.ram_gb : m.ramGb;
      m.accelerator = node.hardware || m.accelerator;
      m.memoryType = (node.hardware || '').toLowerCase().includes('unified') ? 'unified' : (node.ram_class?.includes('RTX') ? 'dedicated' : 'unknown');
      m.maxConcurrency = node.max_concurrency ?? 1;
      m.roles = Array.isArray(node.roles) ? node.roles : [];
      m.excludedProjects = Array.isArray(node.excluded_projects) ? node.excluded_projects : [];
      m.installedModels = Array.isArray(node.models) ? node.models : m.installedModels;
      m.memoryBand = computeMemoryBand(m.ramGb, false);
    }

    const cpuWorkers = cfg.cpu_workers || {};
    for (const [key, node] of Object.entries<any>(cpuWorkers)) {
      const cid = this.resolveMachineId(key);
      const m = ensure(cid, node.name || cid);
      m.address = node.host || m.address;
      m.sshAlias = node.ssh_helper || m.sshAlias;
      m.ramGb = typeof node.ram_gb === 'number' ? node.ram_gb : m.ramGb;
      m.cpuCores = typeof node.cores === 'number' ? node.cores : m.cpuCores;
      m.memoryType = 'system_only';
      m.memoryBand = computeMemoryBand(m.ramGb, true);
      m.roles = Array.isArray(node.roles) ? node.roles : [];
    }

    for (const raw of rawMachines) {
      const cid = this.resolveMachineId(raw.id);
      if (NON_LLM_SOURCES.has(cid)) continue;
      const m = ensure(cid, raw.name || cid);
      if (!m.sourceRecordIds.includes(raw.id)) m.sourceRecordIds.push(raw.id);
      if (raw.name && raw.name !== m.name && !m.aliases.includes(raw.name)) m.aliases.push(raw.name);
      if (m.platform === 'unknown') m.platform = raw.platform;
      if (m.arch === 'unknown') m.arch = raw.arch;
      if (raw.status === 'online' || m.status === 'unknown') m.status = raw.status;
      if (!m.address && raw.address) m.address = raw.address;
      if (!m.sshAlias && raw.ssh_alias) m.sshAlias = raw.ssh_alias;
      if (m.ramGb === null && typeof raw.ram_gb === 'number') m.ramGb = raw.ram_gb;
      if (m.vramGb === null && typeof raw.vram_gb === 'number') m.vramGb = raw.vram_gb;
      if (m.cpuCores === null && typeof raw.cpu_cores === 'number') m.cpuCores = raw.cpu_cores;
      if (!m.accelerator && raw.gpu_name) m.accelerator = raw.gpu_name;
      if (m.gpuUtil === null && typeof raw.gpu_util === 'number') m.gpuUtil = raw.gpu_util;
      m.memoryBand = computeMemoryBand(m.ramGb ?? m.vramGb, m.memoryType === 'system_only');
    }

    for (const ep of endpoints) {
      const cid = this.resolveMachineId(ep.machine_id);
      const m = map.get(cid);
      if (m) m.endpointCount += 1;
    }

    for (const inst of modelInstances) {
      const cid = this.resolveMachineId(inst.machine_id);
      const m = map.get(cid);
      if (!m) continue;
      if (!m.installedModels.includes(inst.model_id)) m.installedModels.push(inst.model_id);
      if (inst.state === 'loaded') {
        if (!m.loadedModels.includes(inst.model_id)) m.loadedModels.push(inst.model_id);
        m.loadedMemoryGb += inst.vram_gb ?? 0;
      }
    }

    const agentMap = new Map<string, AgentExecutionSource>();
    const tpsAcc = new Map<string, { sum: number; count: number; peak: number | null }>();
    const ttftAcc = new Map<string, { sum: number; count: number }>();

    for (const run of runs) {
      const cid = this.resolveMachineId(run.machine_id);
      const inTok = run.input_tokens ?? 0;
      const outTok = run.output_tokens ?? 0;
      const tokens = inTok + outTok;
      if (NON_LLM_SOURCES.has(cid)) {
        let src = agentMap.get(cid);
        if (!src) {
          src = {
            id: cid,
            kind: cid === 'unknown' ? 'unknown' : (cid === 'playwright' || cid === 'shell' ? 'tool' : 'agent'),
            runs: 0,
            succeeded: 0,
            failed: 0,
            totalTokens: 0,
          };
          agentMap.set(cid, src);
        }
        src.runs += 1;
        if (isSuccess(run.status)) src.succeeded += 1;
        else src.failed += 1;
        src.totalTokens += tokens;
        continue;
      }

      const m = map.get(cid);
      if (!m) continue;
      m.totalRuns += 1;
      if (run.status === 'running') m.activeRuns += 1;
      if (isSuccess(run.status)) m.succeededRuns += 1;
      else {
        m.failedRuns += 1;
        m.wastedTokens += tokens;
      }
      m.inputTokens += inTok;
      m.outputTokens += outTok;
      m.totalTokens += tokens;
      const effectiveTps = (typeof run.tps === 'number' && run.tps > 0)
        ? run.tps
        : (outTok > 0 && typeof run.duration_ms === 'number' && run.duration_ms > 0 ? (outTok * 1000) / run.duration_ms : null);
      if (effectiveTps !== null && effectiveTps > 0) {
        const prev = tpsAcc.get(cid) ?? { sum: 0, count: 0, peak: null };
        prev.sum += effectiveTps;
        prev.count += 1;
        prev.peak = prev.peak === null ? effectiveTps : Math.max(prev.peak, effectiveTps);
        tpsAcc.set(cid, prev);
      }
      if (typeof run.ttft_ms === 'number' && run.ttft_ms > 0) {
        const prev = ttftAcc.get(cid) ?? { sum: 0, count: 0 };
        prev.sum += run.ttft_ms;
        prev.count += 1;
        ttftAcc.set(cid, prev);
      }
    }

    for (const m of map.values()) {
      m.successRate = m.totalRuns > 0 ? m.succeededRuns / m.totalRuns : null;
      const t = tpsAcc.get(m.id);
      m.avgTps = t && t.count > 0 ? Number((t.sum / t.count).toFixed(2)) : null;
      m.peakTps = t && t.peak !== null ? Number(t.peak.toFixed(2)) : null;
      const tt = ttftAcc.get(m.id);
      m.avgTtftMs = tt && tt.count > 0 ? Number((tt.sum / tt.count).toFixed(1)) : null;
      const cap = m.ramGb ?? m.vramGb;
      m.availableMemoryGb = cap !== null ? Math.max(0, cap - m.loadedMemoryGb) : null;
    }

    return {
      machines: Array.from(map.values()).sort((a, b) => (b.ramGb ?? 0) - (a.ramGb ?? 0)),
      agentExecutionSources: Array.from(agentMap.values()).sort((a, b) => b.runs - a.runs),
      projectPolicies: (cfg.project_policies as Record<string, unknown>) || {},
    };
  }

  getDataQualityReport(): DataQualityReport {
    const rawMachines = this.store.listMachines();
    const endpoints = this.store.listEndpoints();
    const runs = this.store.listRuns();
    const { machines, agentExecutionSources } = this.getCanonicalFleet();

    const resolvedDuplicates = machines
      .filter(m => m.sourceRecordIds.length > 1)
      .map(m => ({ canonicalId: m.id, canonicalName: m.name, mergedIds: m.sourceRecordIds }));

    const suspectedDuplicates: Array<{ reason: string; ids: string[] }> = [];
    const vpsIds = rawMachines.filter(m => m.id.includes('vps')).map(m => m.id);
    if (vpsIds.length > 1) {
      suspectedDuplicates.push({ reason: 'IPv4/IPv6 dual-stack VPS entries', ids: vpsIds });
    }

    const totalRuns = runs.length;
    const withTokens = runs.filter(r => (r.input_tokens ?? 0) + (r.output_tokens ?? 0) > 0).length;
    const withDuration = runs.filter(r => (r.duration_ms ?? 0) > 0).length;
    const withProject = runs.filter(r => Boolean(r.project_id) && r.project_id !== 'default').length;

    return {
      rawMachineCount: rawMachines.length,
      canonicalMachineCount: machines.length,
      resolvedDuplicates,
      suspectedDuplicates,
      nonLlmSources: agentExecutionSources,
      unattributedRuns: runs.filter(r => !r.project_id || r.project_id === 'default').length,
      unknownModelRuns: runs.filter(r => !r.model_id || r.model_id === 'unknown').length,
      staleOrDegradedEndpoints: endpoints.filter(e => e.health_level !== 'inference_ok' && e.health_level !== 'service_responding').length,
      totalRuns,
      telemetryCoverage: {
        pctWithTokens: totalRuns > 0 ? Math.round((withTokens / totalRuns) * 100) : 0,
        pctWithDuration: totalRuns > 0 ? Math.round((withDuration / totalRuns) * 100) : 0,
        pctWithProject: totalRuns > 0 ? Math.round((withProject / totalRuns) * 100) : 0,
      },
    };
  }

  evaluateModelFit(
    machineId: string,
    models: Array<{ canonicalName: string; totalParamsB: number | null; quantization?: string | null; runtimes: string[] }>
  ): ModelFitResult[] {
    const { machines } = this.getCanonicalFleet();
    const machine = machines.find(m => m.id === machineId || m.sourceRecordIds.includes(machineId));
    const cap = machine?.ramGb ?? machine?.vramGb ?? null;
    const avail = machine?.availableMemoryGb ?? cap;

    return models.map(model => {
      const params = model.totalParamsB ?? 7;
      const quant = (model.quantization || '').toLowerCase();
      const bytesPerParam = quant.includes('8') ? 1.05 : quant.includes('4') ? 0.55 : 0.65;
      const weightsGb = Number((params * bytesPerParam).toFixed(1));
      const kvCacheGb = Number(Math.max(1.0, params * 0.12).toFixed(1));
      const overheadGb = 2.0;
      const totalRequiredGb = Number((weightsGb + kvCacheGb + overheadGb).toFixed(1));

      if (cap === null || avail === null) {
        return { modelId: model.canonicalName, weightsGb, kvCacheGb, overheadGb, totalRequiredGb, fitStatus: 'insufficient_memory', reason: 'Machine memory capacity unknown' };
      }
      if (totalRequiredGb <= avail * 0.85) {
        return { modelId: model.canonicalName, weightsGb, kvCacheGb, overheadGb, totalRequiredGb, fitStatus: 'fits_comfortably', reason: `Requires ~${totalRequiredGb} GB of ${avail.toFixed(1)} GB available` };
      }
      if (totalRequiredGb <= avail) {
        return { modelId: model.canonicalName, weightsGb, kvCacheGb, overheadGb, totalRequiredGb, fitStatus: 'fits_tight', reason: `Tight fit (~${totalRequiredGb} GB / ${avail.toFixed(1)} GB available)` };
      }
      if (totalRequiredGb <= cap) {
        return { modelId: model.canonicalName, weightsGb, kvCacheGb, overheadGb, totalRequiredGb, fitStatus: 'requires_unload', reason: `Fits ${cap} GB total if loaded models are unloaded` };
      }
      return { modelId: model.canonicalName, weightsGb, kvCacheGb, overheadGb, totalRequiredGb, fitStatus: 'insufficient_memory', reason: `Needs ~${totalRequiredGb} GB > ${cap} GB total` };
    });
  }
}
