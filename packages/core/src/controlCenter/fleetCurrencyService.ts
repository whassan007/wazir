import type { ControlCenterStore } from './controlCenterStore.js';
import type { CanonicalIdentityService } from './canonicalIdentityService.js';
import { FailureDiagnosticsService } from './failureDiagnosticsService.js';
import { ModelCatalogService } from './modelCatalogService.js';
import {
  type CommandExecutor,
  normalizeEndpointBaseUrl,
  validateFleetEndpointUrl,
} from './fleetSecurityGuard.js';

export type ServerCurrencyStatus = 'up_to_date' | 'outdated' | 'unreachable' | 'unknown';
export type ModelCurrencyStatus = 'up_to_date' | 'update_available' | 'superseded' | 'stale' | 'underperforming';

export interface ServerCurrencyEntry {
  endpointId: string;
  machineId: string;
  machineName: string;
  runtime: string;
  url: string;
  installedVersion: string | null;
  latestVersion: string | null;
  minRecommended: string | null;
  status: ServerCurrencyStatus;
  upgradeSupported: boolean;
  checkedAt: string;
  error?: string;
}

export interface ModelCurrencyEntry {
  id: string;
  machineId: string;
  machineName: string;
  endpointId: string;
  runtime: string;
  modelName: string;
  digest?: string | null;
  upstreamDigest?: string | null;
  sizeBytes?: number | null;
  modifiedAt?: string | null;
  status: ModelCurrencyStatus;
  reason: string;
  recommendedUpgrade?: string | null;
  successRate?: number | null;
  attempts?: number;
}

export interface ModelSuggestionEntry {
  id: string;
  machineId: string;
  machineName: string;
  runtime: string;
  modelId: string;
  category: 'coding' | 'reasoning' | 'fast' | 'vision' | 'embedding';
  paramsB: number;
  fitStatus: string;
  fitReason: string;
  rationale: string;
  priority: number;
}

export interface FleetCurrencyReport {
  checkedAt: string;
  onlineCheckUsed: boolean;
  summary: {
    totalServers: number;
    outdatedServers: number;
    totalModels: number;
    outdatedModels: number;
    underperformingModels: number;
    suggestionsCount: number;
  };
  servers: ServerCurrencyEntry[];
  models: ModelCurrencyEntry[];
  suggestions: ModelSuggestionEntry[];
}

const BASELINE_RUNTIME_VERSIONS: Record<string, { latest: string; minRecommended: string }> = {
  ollama: { latest: '0.13.5', minRecommended: '0.9.0' },
  mlx: { latest: '0.24.0', minRecommended: '0.20.0' },
  lmstudio: { latest: '0.3.15', minRecommended: '0.3.10' },
  vllm: { latest: '0.8.5', minRecommended: '0.7.0' },
  llamacpp: { latest: 'b5000', minRecommended: 'b4500' },
};

interface CatalogSuggestionItem {
  modelId: string;
  mlxModelId?: string;
  category: 'coding' | 'reasoning' | 'fast' | 'vision' | 'embedding';
  paramsB: number;
  quantization: string;
  runtimes: string[];
  minRamGb: number;
  description: string;
}

const SUGGESTION_CATALOG: CatalogSuggestionItem[] = [
  {
    modelId: 'qwen3-coder-next:latest',
    category: 'coding',
    paramsB: 80,
    quantization: '4bit',
    runtimes: ['ollama', 'lmstudio'],
    minRamGb: 64,
    description: 'High-accuracy autonomous coding & multi-file refactoring',
  },
  {
    modelId: 'qwen3-coder:30b',
    mlxModelId: 'mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit',
    category: 'coding',
    paramsB: 30,
    quantization: '4bit',
    runtimes: ['ollama', 'mlx', 'lmstudio'],
    minRamGb: 24,
    description: 'Fast 30B MoE coder for daily coding, tests & review',
  },
  {
    modelId: 'qwen3.6:35b-a3b-q8_0',
    category: 'reasoning',
    paramsB: 35,
    quantization: '8bit',
    runtimes: ['ollama'],
    minRamGb: 48,
    description: 'Strong architecture planning, security review & reasoning',
  },
  {
    modelId: 'gemma4:26b',
    category: 'vision',
    paramsB: 26,
    quantization: '4bit',
    runtimes: ['ollama'],
    minRamGb: 32,
    description: 'Multimodal vision + general reasoning',
  },
  {
    modelId: 'lfm2.5:8b',
    category: 'fast',
    paramsB: 8,
    quantization: '4bit',
    runtimes: ['ollama', 'lmstudio'],
    minRamGb: 12,
    description: 'Low-latency agentic & structured JSON tasks',
  },
  {
    modelId: 'lfm3:1.7b-q8_0',
    category: 'fast',
    paramsB: 1.7,
    quantization: '8bit',
    runtimes: ['ollama', 'lmstudio'],
    minRamGb: 4,
    description: 'Ultra-fast local orchestration & routing',
  },
  {
    modelId: 'qwen3-embedding:latest',
    category: 'embedding',
    paramsB: 8,
    quantization: '4bit',
    runtimes: ['ollama'],
    minRamGb: 8,
    description: 'Semantic retrieval & codebase embeddings',
  },
  {
    modelId: 'deepseek-r1:32b',
    category: 'reasoning',
    paramsB: 32,
    quantization: '4bit',
    runtimes: ['ollama'],
    minRamGb: 32,
    description: 'Deep step-by-step reasoning & verification',
  },
  {
    modelId: 'phi4:14b',
    category: 'coding',
    paramsB: 14,
    quantization: '4bit',
    runtimes: ['ollama'],
    minRamGb: 16,
    description: 'Compact high-signal reasoning & coding',
  },
];

export function parseSemver(raw: string): [number, number, number] | null {
  const m = String(raw || '').trim().match(/^v?(\d+)(?:\.(\d+))?(?:\.(\d+))?/i);
  if (!m) return null;
  return [Number(m[1]), Number(m[2] ?? 0), Number(m[3] ?? 0)];
}

export function compareSemver(a: string, b: string): number {
  const pa = parseSemver(a);
  const pb = parseSemver(b);
  if (!pa || !pb) return a.localeCompare(b);
  for (let i = 0; i < 3; i++) {
    if (pa[i]! !== pb[i]!) return pa[i]! < pb[i]! ? -1 : 1;
  }
  return 0;
}

function detectSupersededUpgrade(modelName: string, runtime: string, ramGb: number | null): string | null {
  const lower = modelName.toLowerCase();
  if (lower.includes('qwen2.5-coder')) {
    if (runtime === 'mlx') return 'mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit';
    return (ramGb ?? 0) >= 64 ? 'qwen3-coder-next:latest' : 'qwen3-coder:30b';
  }
  if (lower.includes('qwen2.5vl')) return 'gemma4:26b';
  if (/qwen2\.5[:\-]/i.test(lower)) return (ramGb ?? 0) >= 32 ? 'qwen3:30b-a3b' : 'qwen3:14b';
  if (/llama3(\.1|\.2)?[:\-]/i.test(lower)) return (ramGb ?? 0) >= 64 ? 'llama3.3:70b' : 'qwen3:8b';
  if (lower.includes('gemma2')) return (ramGb ?? 0) >= 32 ? 'gemma3:27b' : 'gemma3:12b';
  if (lower.includes('deepseek-coder') || lower.includes('codellama') || lower.includes('starcoder')) {
    return 'qwen3-coder:30b';
  }
  if (lower.includes('phi3')) return 'phi4:14b';
  if (lower.includes('mistral:7b')) return (ramGb ?? 0) >= 24 ? 'mistral-small3.1:24b' : 'qwen3:8b';
  if (lower.includes('nomic-embed-text') || lower.includes('mxbai-embed-large')) return 'qwen3-embedding:latest';
  return null;
}

export class FleetCurrencyService {
  private readonly fetchFn: typeof fetch;
  private readonly latestVersionsOverride?: Record<string, string>;
  private upstreamCache: { fetchedAt: number; versions: Record<string, string> } | null = null;

  constructor(
    private readonly store: ControlCenterStore,
    private readonly identity: CanonicalIdentityService,
    opts: {
      fetchFn?: typeof fetch;
      executor?: CommandExecutor;
      latestVersionsOverride?: Record<string, string>;
    } = {},
  ) {
    this.fetchFn = opts.fetchFn ?? fetch;
    this.latestVersionsOverride = opts.latestVersionsOverride;
  }

  private async resolveLatestVersions(online: boolean, timeoutMs: number): Promise<Record<string, string>> {
    const out: Record<string, string> = {};
    for (const [k, v] of Object.entries(BASELINE_RUNTIME_VERSIONS)) {
      out[k] = this.latestVersionsOverride?.[k] ?? v.latest;
    }

    if (!online) return out;
    if (this.upstreamCache && Date.now() - this.upstreamCache.fetchedAt < 6 * 3600 * 1000) {
      return { ...out, ...this.upstreamCache.versions };
    }

    const fetched: Record<string, string> = {};
    try {
      const ghUrl = validateFleetEndpointUrl('https://api.github.com/repos/ollama/ollama/releases/latest', { allowExternalRegistry: true });
      const res = await this.fetchFn(ghUrl.toString(), {
        headers: { Accept: 'application/vnd.github+json', 'User-Agent': 'wazir-control-center' },
        signal: AbortSignal.timeout(timeoutMs),
      });
      if (res.ok) {
        const data = (await res.json()) as { tag_name?: string };
        if (data.tag_name) fetched.ollama = data.tag_name.replace(/^v/i, '');
      }
    } catch {
      // fallback to baseline
    }

    try {
      const pypiUrl = validateFleetEndpointUrl('https://pypi.org/pypi/mlx-lm/json', { allowExternalRegistry: true });
      const res = await this.fetchFn(pypiUrl.toString(), { signal: AbortSignal.timeout(timeoutMs) });
      if (res.ok) {
        const data = (await res.json()) as { info?: { version?: string } };
        if (data.info?.version) fetched.mlx = data.info.version;
      }
    } catch {
      // fallback to baseline
    }

    this.upstreamCache = { fetchedAt: Date.now(), versions: fetched };
    return { ...out, ...fetched };
  }

  private async fetchOllamaUpstreamDigest(modelName: string, timeoutMs: number): Promise<string | null> {
    try {
      const [repoPart, tagPart] = modelName.includes(':') ? modelName.split(':') : [modelName, 'latest'];
      const fullRepo = repoPart!.includes('/') ? repoPart! : `library/${repoPart!}`;
      const url = validateFleetEndpointUrl(
        `https://registry.ollama.ai/v2/${fullRepo}/manifests/${tagPart || 'latest'}`,
        { allowExternalRegistry: true },
      );
      const res = await this.fetchFn(url.toString(), {
        headers: { Accept: 'application/vnd.docker.distribution.manifest.v2+json' },
        signal: AbortSignal.timeout(timeoutMs),
      });
      if (!res.ok) return null;
      const headerDigest = res.headers.get('docker-content-digest');
      if (headerDigest) return headerDigest.replace(/^sha256:/, '');
      const body = (await res.json()) as { config?: { digest?: string } };
      return body.config?.digest ? body.config.digest.replace(/^sha256:/, '') : null;
    } catch {
      return null;
    }
  }

  async checkFleetCurrency(opts: {
    machineId?: string;
    online?: boolean;
    timeoutMs?: number;
  } = {}): Promise<FleetCurrencyReport> {
    const online = Boolean(opts.online);
    const timeoutMs = opts.timeoutMs ?? 2500;
    const checkedAt = new Date().toISOString();

    const latestVersions = await this.resolveLatestVersions(online, timeoutMs);
    const { machines } = this.identity.getCanonicalFleet();
    const machineMap = new Map(machines.map((m) => [m.id, m]));
    const catalog = new ModelCatalogService(this.store, this.identity).buildCatalog();
    const catalogByName = new Map(catalog.models.map((m) => [m.canonicalName, m]));

    const endpoints = this.store.listEndpoints().filter((ep) => {
      if (!opts.machineId || opts.machineId === 'all') return true;
      return this.identity.resolveMachineId(ep.machine_id) === opts.machineId;
    });

    const servers: ServerCurrencyEntry[] = [];
    const models: ModelCurrencyEntry[] = [];
    const seenModelKeys = new Set<string>();

    for (const ep of endpoints) {
      const mid = this.identity.resolveMachineId(ep.machine_id);
      const machine = machineMap.get(mid);
      const machineName = machine?.name ?? mid;
      const latestVersion = latestVersions[ep.runtime] ?? null;
      const minRecommended = BASELINE_RUNTIME_VERSIONS[ep.runtime]?.minRecommended ?? null;

      let installedVersion: string | null = null;
      let serverStatus: ServerCurrencyStatus = 'unknown';
      let probeError: string | undefined;

      try {
        validateFleetEndpointUrl(ep.url);
        const base = normalizeEndpointBaseUrl(ep.url, ep.runtime);

        if (ep.runtime === 'ollama') {
          const verRes = await this.fetchFn(`${base}/api/version`, { signal: AbortSignal.timeout(timeoutMs) });
          if (verRes.ok) {
            const verJson = (await verRes.json()) as { version?: string };
            installedVersion = verJson.version ?? null;
            if (installedVersion && latestVersion) {
              serverStatus = compareSemver(installedVersion, latestVersion) < 0 ? 'outdated' : 'up_to_date';
            } else {
              serverStatus = 'up_to_date';
            }
          } else {
            serverStatus = 'unreachable';
            probeError = `HTTP ${verRes.status}`;
          }

          const tagsRes = await this.fetchFn(`${base}/api/tags`, { signal: AbortSignal.timeout(timeoutMs) });
          if (tagsRes.ok) {
            const tagsJson = (await tagsRes.json()) as {
              models?: Array<{ name?: string; digest?: string; size?: number; modified_at?: string }>;
            };
            for (const tm of tagsJson.models || []) {
              if (!tm.name) continue;
              const key = `${mid}::${tm.name}`;
              seenModelKeys.add(key);

              let upstreamDigest: string | null = null;
              if (online && tm.digest) {
                upstreamDigest = await this.fetchOllamaUpstreamDigest(tm.name, timeoutMs);
              }

              const perf = catalogByName.get(tm.name);
              const supersededBy = detectSupersededUpgrade(tm.name, ep.runtime, machine?.ramGb ?? null);
              const isStale = tm.modified_at
                ? Date.now() - Date.parse(tm.modified_at) > 180 * 24 * 3600 * 1000
                : false;

              let status: ModelCurrencyStatus = 'up_to_date';
              let reason = 'Model is current';
              let recommendedUpgrade: string | null = null;

              if (upstreamDigest && tm.digest && upstreamDigest !== tm.digest.replace(/^sha256:/, '')) {
                status = 'update_available';
                reason = 'Newer manifest digest available on Ollama registry';
                recommendedUpgrade = tm.name;
              } else if (supersededBy) {
                status = 'superseded';
                reason = `Older model generation; superseded by ${supersededBy}`;
                recommendedUpgrade = supersededBy;
              } else if (perf && perf.attempts >= 5 && (perf.successRate ?? 1) < 0.25) {
                status = 'underperforming';
                reason = `Low pass rate (${Math.round((perf.successRate ?? 0) * 100)}% over ${perf.attempts} runs)`;
                recommendedUpgrade = 'qwen3-coder:30b';
              } else if (isStale) {
                status = 'stale';
                reason = 'Not updated in >180 days';
              }

              models.push({
                id: `${mid}:${tm.name}`,
                machineId: mid,
                machineName,
                endpointId: ep.id,
                runtime: ep.runtime,
                modelName: tm.name,
                digest: tm.digest ?? null,
                upstreamDigest,
                sizeBytes: tm.size ?? null,
                modifiedAt: tm.modified_at ?? null,
                status,
                reason,
                recommendedUpgrade,
                successRate: perf?.successRate ?? null,
                attempts: perf?.attempts ?? 0,
              });
            }
          }
        } else {
          const target = /\/v1$/i.test(base) ? `${base}/models` : `${base}/v1/models`;
          const res = await this.fetchFn(target, { signal: AbortSignal.timeout(timeoutMs) });
          serverStatus = res.ok ? 'up_to_date' : 'unreachable';
          if (!res.ok) probeError = `HTTP ${res.status}`;
        }
      } catch (err) {
        serverStatus = 'unreachable';
        probeError = err instanceof Error ? err.message : 'unreachable';
      }

      this.store.upsertRuntimeVersion({
        endpoint_id: ep.id,
        machine_id: mid,
        runtime: ep.runtime,
        installed_version: installedVersion,
        latest_version: latestVersion,
        status: serverStatus,
        checked_at: checkedAt,
        detail_json: probeError ? JSON.stringify({ error: probeError }) : null,
      });

      servers.push({
        endpointId: ep.id,
        machineId: mid,
        machineName,
        runtime: ep.runtime,
        url: ep.url,
        installedVersion,
        latestVersion,
        minRecommended,
        status: serverStatus,
        upgradeSupported: ['ollama', 'mlx', 'vllm', 'lmstudio'].includes(ep.runtime),
        checkedAt,
        error: probeError,
      });
    }

    // Include stored model instances not already returned by live /api/tags
    for (const inst of this.store.listModelInstances()) {
      const mid = this.identity.resolveMachineId(inst.machine_id);
      if (opts.machineId && opts.machineId !== 'all' && mid !== opts.machineId) continue;
      const key = `${mid}::${inst.model_id}`;
      if (seenModelKeys.has(key)) continue;
      seenModelKeys.add(key);

      const machine = machineMap.get(mid);
      const perf = catalogByName.get(inst.model_id);
      const supersededBy = detectSupersededUpgrade(inst.model_id, inst.runtime, machine?.ramGb ?? null);

      let status: ModelCurrencyStatus = 'up_to_date';
      let reason = 'Model is current';
      let recommendedUpgrade: string | null = null;
      if (supersededBy) {
        status = 'superseded';
        reason = `Older model generation; superseded by ${supersededBy}`;
        recommendedUpgrade = supersededBy;
      } else if (perf && perf.attempts >= 5 && (perf.successRate ?? 1) < 0.25) {
        status = 'underperforming';
        reason = `Low pass rate (${Math.round((perf.successRate ?? 0) * 100)}% over ${perf.attempts} runs)`;
        recommendedUpgrade = 'qwen3-coder:30b';
      }

      models.push({
        id: `${mid}:${inst.model_id}`,
        machineId: mid,
        machineName: machine?.name ?? mid,
        endpointId: inst.endpoint_id,
        runtime: inst.runtime,
        modelName: inst.model_id,
        status,
        reason,
        recommendedUpgrade,
        successRate: perf?.successRate ?? null,
        attempts: perf?.attempts ?? 0,
      });
    }

    const suggestions = this.suggestNewModels({ machineId: opts.machineId });
    const outdatedServers = servers.filter((s) => s.status === 'outdated').length;
    const outdatedModels = models.filter((m) => ['update_available', 'superseded', 'stale'].includes(m.status)).length;
    const underperformingModels = models.filter((m) => m.status === 'underperforming').length;

    return {
      checkedAt,
      onlineCheckUsed: online,
      summary: {
        totalServers: servers.length,
        outdatedServers,
        totalModels: models.length,
        outdatedModels,
        underperformingModels,
        suggestionsCount: suggestions.length,
      },
      servers,
      models,
      suggestions,
    };
  }

  suggestNewModels(opts: { machineId?: string } = {}): ModelSuggestionEntry[] {
    const { machines, projectPolicies } = this.identity.getCanonicalFleet();
    const diag = new FailureDiagnosticsService(this.store, this.identity).analyze();
    const hasCodingHotspot = diag.hotspots.some((h) => h.taskType.toLowerCase().includes('coding'));

    const unsafeMarkers: string[] = [];
    for (const pol of Object.values(projectPolicies)) {
      if (pol && typeof pol === 'object') {
        const p = pol as { disallow_unsafe_checkpoints?: boolean; child_unsafe_model_markers?: string[] };
        if (p.disallow_unsafe_checkpoints && Array.isArray(p.child_unsafe_model_markers)) {
          unsafeMarkers.push(...p.child_unsafe_model_markers.map((m) => m.toLowerCase()));
        }
      }
    }

    const suggestions: ModelSuggestionEntry[] = [];
    for (const machine of machines) {
      if (opts.machineId && opts.machineId !== 'all' && machine.id !== opts.machineId) continue;
      if (machine.memoryType === 'system_only') continue;

      const installedLower = new Set(machine.installedModels.map((m) => m.toLowerCase()));
      const runtime = machine.platform === 'darwin' && machine.id === 'studio' ? 'mlx' : 'ollama';

      const fitCandidates = SUGGESTION_CATALOG.filter((item) => {
        if (!item.runtimes.includes(runtime)) return false;
        const targetId = runtime === 'mlx' && item.mlxModelId ? item.mlxModelId : item.modelId;
        if (installedLower.has(targetId.toLowerCase())) return false;
        if (unsafeMarkers.some((marker) => targetId.toLowerCase().includes(marker))) return false;
        return true;
      });

      const fitResults = this.identity.evaluateModelFit(
        machine.id,
        fitCandidates.map((c) => ({
          canonicalName: runtime === 'mlx' && c.mlxModelId ? c.mlxModelId : c.modelId,
          totalParamsB: c.paramsB,
          quantization: c.quantization,
          runtimes: [runtime],
        })),
      );

      for (let i = 0; i < fitCandidates.length; i++) {
        const item = fitCandidates[i]!;
        const fit = fitResults[i]!;
        const allowTight = fit.fitStatus === 'fits_comfortably' || fit.fitStatus === 'fits_tight';
        const allowUnload = fit.fitStatus === 'requires_unload' && (machine.ramGb ?? 0) >= 32;
        if (!allowTight && !allowUnload) continue;

        let priority = fit.fitStatus === 'fits_comfortably' ? 80 : 60;
        if (machine.roles.some((r) => r.includes(item.category))) priority += 15;
        if (hasCodingHotspot && item.category === 'coding') priority += 10;

        suggestions.push({
          id: `suggest-${machine.id}-${fit.modelId}`,
          machineId: machine.id,
          machineName: machine.name,
          runtime,
          modelId: fit.modelId,
          category: item.category,
          paramsB: item.paramsB,
          fitStatus: fit.fitStatus,
          fitReason: fit.reason,
          rationale: item.description,
          priority,
        });
      }
    }

    return suggestions.sort((a, b) => b.priority - a.priority).slice(0, 24);
  }
}
