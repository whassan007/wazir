import type { ControlCenterEndpointRecord } from './controlCenterStore.js';
import type { CanonicalIdentityService } from './canonicalIdentityService.js';

export type EndpointReadinessState = 'inference_verified' | 'reachable' | 'configured' | 'offline';
export interface EndpointObservatoryEntry {
  id: string;
  machineId: string;
  machineName: string;
  runtime: string;
  url: string;
  port: number;
  protocol: string;
  authRequired: boolean;
  healthLevel: string;
  readinessState: EndpointReadinessState;
  latencyMs: number | null;
  lastCheckedAt: string;
  error?: string;
}

export class EndpointObservatoryService {
  constructor(
    private store: any,
    private identity: any
  ) {}

  listObservatory() {
    const raw = this.store.listEndpoints();
    const { machines } = this.identity.getCanonicalFleet();
    const names = new Map<string, string>(machines.map((m: any) => [m.id, m.name]));
    const endpoints: EndpointObservatoryEntry[] = raw.map((ep: any) => {
      const mid = this.identity.resolveMachineId(ep.machine_id);
      const readinessState: EndpointReadinessState =
        ep.health_level === 'offline' ? 'offline' :
        ep.inference_ok ? 'inference_verified' :
        ep.reachability_ok ? 'reachable' : 'configured';
      return {
        id: ep.id,
        machineId: mid,
        machineName: names.get(mid) ?? mid,
        runtime: ep.runtime,
        url: ep.url,
        port: ep.port,
        protocol: ep.protocol,
        authRequired: ep.auth_required === 1,
        healthLevel: ep.health_level,
        readinessState,
        latencyMs: ep.latency_ms ?? null,
        lastCheckedAt: ep.last_checked_at,
        error: ep.error,
      };
    });
    const byRuntimeMap = new Map<string, { runtime: string; count: number; healthy: number }>();
    for (const e of endpoints) {
      const cur = byRuntimeMap.get(e.runtime) ?? { runtime: e.runtime, count: 0, healthy: 0 };
      cur.count += 1;
      if (e.readinessState === 'inference_verified' || e.readinessState === 'reachable') cur.healthy += 1;
      byRuntimeMap.set(e.runtime, cur);
    }
    const lowestLatency = endpoints
      .filter(e => typeof e.latencyMs === 'number' && e.latencyMs > 0)
      .sort((a, b) => (a.latencyMs ?? 99999) - (b.latencyMs ?? 99999))[0] ?? null;
    return { endpoints, byRuntime: Array.from(byRuntimeMap.values()), lowestLatency };
  }

  async testAllEndpoints(timeoutMs = 1500) {
    const endpoints = this.store.listEndpoints();
    await Promise.all(endpoints.map(async (ep: any) => {
      const t0 = Date.now();
      const base = String(ep.url).replace(/\/+$/, '');
      const target = ep.runtime === 'ollama'
        ? `${base.replace(/\/v1$/i, '')}/api/tags`
        : (/\/v1$/i.test(base) ? `${base}/models` : `${base}/v1/models`);
      try {
        const res = await fetch(target, { signal: AbortSignal.timeout(timeoutMs) });
        const latencyMs = Date.now() - t0;
        this.store.upsertEndpoint({
          ...ep,
          reachability_ok: res.ok ? 1 : 0,
          service_ok: res.ok ? 1 : 0,
          inference_ok: res.ok ? ep.inference_ok : 0,
          health_level: res.ok ? 'service_responding' : 'offline',
          latency_ms: latencyMs,
          last_checked_at: new Date().toISOString(),
          error: res.ok ? undefined : `HTTP ${res.status}`,
        });
      } catch (err) {
        this.store.upsertEndpoint({
          ...ep,
          reachability_ok: 0,
          service_ok: 0,
          inference_ok: 0,
          health_level: 'offline',
          latency_ms: Date.now() - t0,
          last_checked_at: new Date().toISOString(),
          error: err instanceof Error ? err.message : 'unreachable',
        });
      }
    }));
    const obs = this.listObservatory();
    const healthy = obs.endpoints.filter(e => e.readinessState === 'inference_verified' || e.readinessState === 'reachable').length;
    return {
      tested: obs.endpoints.length,
      healthy,
      offline: obs.endpoints.length - healthy,
      endpoints: obs.endpoints,
      byRuntime: obs.byRuntime,
      lowestLatency: obs.lowestLatency,
    };
  }
}
