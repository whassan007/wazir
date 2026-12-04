import type { ControlCenterStore } from './controlCenterStore.js';
import type { CanonicalIdentityService } from './canonicalIdentityService.js';

export type ModelSizeBand = '<2B' | '2-8B' | '8-16B' | '16-32B' | '32-72B' | '72B+' | 'unknown';
export type AlignmentProfile = 'documented_safety_aligned' | 'instruction_tuned' | 'modified_abliterated' | 'base_pretrained' | 'unknown';

export interface ModelCatalogEntry {
  canonicalName: string;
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
  avgTps: number | null;
  avgTtftMs: number | null;
  totalTokens: number;
}

function isSuccess(status?: string | null): boolean {
  return ['succeeded', 'completed', 'ok', 'passed'].includes((status || '').toLowerCase());
}

function parseFamilyAndPublisher(name: string): { family: string; publisher: string } {
  const l = name.toLowerCase();
  if (l.includes('qwen')) return { family: 'Qwen', publisher: 'Alibaba / Qwen' };
  if (l.includes('deepseek')) return { family: 'DeepSeek', publisher: 'DeepSeek' };
  if (l.includes('lfm') || l.includes('liquid')) return { family: 'Liquid AI', publisher: 'Liquid AI' };
  if (l.includes('gemma')) return { family: 'Gemma', publisher: 'Google' };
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

export class ModelCatalogService {
  constructor(
    private readonly store: ControlCenterStore,
    private readonly identity: CanonicalIdentityService
  ) {}

  buildCatalog(): {
    models: ModelCatalogEntry[];
    families: Array<{ family: string; count: number }>;
    sizeBands: Array<{ band: string; count: number }>;
  } {
    const instances = this.store.listModelInstances();
    const runs = this.store.listRuns();
    const { machines } = this.identity.getCanonicalFleet();
    const machineNames = new Map(machines.map(m => [m.id, m.name]));

    const map = new Map<string, ModelCatalogEntry>();
    const ensure = (name: string): ModelCatalogEntry => {
      let entry = map.get(name);
      if (!entry) {
        const { family, publisher } = parseFamilyAndPublisher(name);
        const { totalParamsB, activeParamsB, sizeBand } = parseParams(name);
        const alignmentProfile = parseAlignment(name);
        const l = name.toLowerCase();
        const projectRestrictions = (l.includes('abliterated') || l.includes('osint') || l.includes('cyber'))
          ? ['lorecraft:disallowed', 'lorequest:disallowed']
          : [];
        entry = {
          canonicalName: name,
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
          avgTps: null,
          avgTtftMs: null,
          totalTokens: 0,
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

    const tpsAcc = new Map<string, { sum: number; count: number }>();
    const ttftAcc = new Map<string, { sum: number; count: number }>();
    for (const run of runs) {
      const name = run.model_id || 'unknown';
      const entry = ensure(name);
      entry.attempts += 1;
      if (isSuccess(run.status)) entry.succeeded += 1;
      else entry.failed += 1;
      entry.totalTokens += (run.input_tokens ?? 0) + (run.output_tokens ?? 0);
      if (typeof run.tps === 'number' && run.tps > 0) {
        const p = tpsAcc.get(name) ?? { sum: 0, count: 0 };
        p.sum += run.tps;
        p.count += 1;
        tpsAcc.set(name, p);
      }
      if (typeof run.ttft_ms === 'number' && run.ttft_ms > 0) {
        const p = ttftAcc.get(name) ?? { sum: 0, count: 0 };
        p.sum += run.ttft_ms;
        p.count += 1;
        ttftAcc.set(name, p);
      }
    }

    const familyCounts = new Map<string, number>();
    const bandCounts = new Map<string, number>();
    for (const entry of map.values()) {
      entry.distributionChannel = parseChannel(entry.canonicalName, entry.runtimes);
      entry.successRate = entry.attempts > 0 ? entry.succeeded / entry.attempts : null;
      const t = tpsAcc.get(entry.canonicalName);
      entry.avgTps = t && t.count > 0 ? t.sum / t.count : null;
      const tt = ttftAcc.get(entry.canonicalName);
      entry.avgTtftMs = tt && tt.count > 0 ? tt.sum / tt.count : null;
      familyCounts.set(entry.family, (familyCounts.get(entry.family) ?? 0) + 1);
      bandCounts.set(entry.sizeBand, (bandCounts.get(entry.sizeBand) ?? 0) + 1);
    }

    const models = Array.from(map.values()).sort((a, b) => b.attempts - a.attempts || b.deployments.length - a.deployments.length);
    return {
      models,
      families: Array.from(familyCounts.entries()).map(([family, count]) => ({ family, count })).sort((a, b) => b.count - a.count),
      sizeBands: Array.from(bandCounts.entries()).map(([band, count]) => ({ band, count })),
    };
  }
}
