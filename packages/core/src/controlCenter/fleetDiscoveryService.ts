import fs from 'fs';
import path from 'path';
import os from 'os';
import net from 'net';
import http from 'http';
import { exec } from 'child_process';
import { promisify } from 'util';
import { URL } from 'url';
import type { ControlCenterStore } from './controlCenterStore.js';

const execAsync = promisify(exec);

interface ControlCenterMachineRecord {
  id: string;
  name: string;
  platform: string;
  arch: string;
  status: string;
  address?: string;
  ssh_alias?: string;
  ram_gb?: number;
  vram_gb?: number;
  cpu_cores?: number;
  gpu_name?: string;
  gpu_util?: number;
  mem_used_gb?: number;
  thermal_c?: number;
  source: string;
  last_seen_at: string;
  metadata_json: string;
}

interface ControlCenterEndpointRecord {
  id: string;
  machine_id: string;
  runtime: string;
  url: string;
  port: number;
  protocol: string;
  auth_required: number;
  health_level: string;
  reachability_ok: number;
  service_ok: number;
  model_available: number;
  inference_ok: number;
  workload_ok: number;
  latency_ms?: number;
  last_checked_at: string;
  error?: string;
}

interface ControlCenterModelInstanceRecord {
  id: string;
  model_id: string;
  machine_id: string;
  runtime: string;
  endpoint_id: string;
  state: string;
  context_limit?: number;
  vram_gb?: number;
  quantization?: string;
  compatibility: string;
  last_seen_at: string;
}

interface TailscalePeerRecord {
  hostName: string;
  dnsName?: string;
  ips: string[];
  online: boolean;
  lastSeen?: string;
  os?: string;
  isSelf: boolean;
}

interface HostConfig {
  orchestrator?: string;
  worker_farm?: string[];
  fallback_ollama_endpoint?: string;
}

interface FleetHost {
  id: string;
  name: string;
  online: boolean;
  address?: string;
  latencyMS?: number;
  loadedModels: string[];
  installedModels: string[];
}

interface SharedFleetState {
  schemaVersion: number;
  updatedAt: string;
  source: string;
  hosts: FleetHost[];
}

const DEFAULT_TIMEOUT_MS = 2000;

export class FleetDiscoveryService {
  private readonly store?: ControlCenterStore;
  private wazirHome: string;

  constructor(storeOrHome?: ControlCenterStore | string, wazirHome?: string) {
    if (typeof storeOrHome === 'string') {
      this.store = undefined;
      this.wazirHome = storeOrHome || process.env.WAZIR_HOME || path.join(os.homedir(), '.wazir');
    } else {
      this.store = storeOrHome;
      this.wazirHome = wazirHome || process.env.WAZIR_HOME || path.join(os.homedir(), '.wazir');
    }
  }

  private async readFleetConfig(): Promise<HostConfig | null> {
    const configPaths = [
      process.env.WAZIR_FLEET_CONFIG,
      path.resolve(process.cwd(), '../llm-fleet.json'),
      path.join(this.wazirHome, 'fleet-hosts.json'),
    ];

    for (const p of configPaths) {
      if (!p) continue;
      try {
        const content = fs.readFileSync(p, 'utf8');
        return JSON.parse(content) as HostConfig;
      } catch {
        continue;
      }
    }
    return null;
  }

  private async parseSSHConfig(): Promise<Map<string, string>> {
    const sshConfigPath = path.join(os.homedir(), '.ssh', 'config');
    const aliases = new Map<string, string>();

    try {
      const content = fs.readFileSync(sshConfigPath, 'utf8');
      const lines = content.split('\n');
      let currentHost: string | null = null;

      for (const line of lines) {
        const trimmed = line.trim();
        if (!trimmed || trimmed.startsWith('#')) continue;

        if (trimmed.toLowerCase().startsWith('host ')) {
          const hosts = trimmed.substring(5).trim().split(/\s+/);
          currentHost = hosts[0];
        } else if (currentHost && trimmed.toLowerCase().startsWith('hostname ')) {
          const hostname = trimmed.substring(9).trim();
          aliases.set(currentHost, hostname);
        }
      }
    } catch {
      // Ignore missing or unreadable SSH config
    }

    return aliases;
  }

  private async getTailscalePeers(): Promise<TailscalePeerRecord[]> {
    try {
      const { stdout } = await execAsync('tailscale status --json');
      const data = JSON.parse(stdout);
      return (data.Peers || []) as TailscalePeerRecord[];
    } catch {
      return [];
    }
  }

  private async probePort(host: string, port: number, timeoutMs: number): Promise<boolean> {
    return new Promise((resolve) => {
      const socket = new net.Socket();
      const timeout = setTimeout(() => {
        socket.destroy();
        resolve(false);
      }, timeoutMs);

      socket.on('connect', () => {
        clearTimeout(timeout);
        socket.destroy();
        resolve(true);
      });

      socket.on('error', () => {
        clearTimeout(timeout);
        resolve(false);
      });

      socket.connect({ host, port });
    });
  }

  private async probeHTTP(
    url: string,
    timeoutMs: number,
    method: 'GET' | 'POST' = 'GET',
    body?: string
  ): Promise<{ ok: boolean; latencyMs?: number; error?: string }> {
    return new Promise((resolve) => {
      const startTime = Date.now();
      let resolved = false;

      const req = http.request(
        url,
        { method, timeout: timeoutMs },
        (res) => {
          if (resolved) return;
          resolved = true;
          const latencyMs = Date.now() - startTime;
          res.resume(); // Consume data to free memory
          resolve({ ok: res.statusCode && res.statusCode >= 200 && res.statusCode < 300, latencyMs });
        }
      );

      req.on('timeout', () => {
        if (resolved) return;
        resolved = true;
        req.destroy();
        resolve({ ok: false, latencyMs: Date.now() - startTime, error: 'timeout' });
      });

      req.on('error', (err) => {
        if (resolved) return;
        resolved = true;
        resolve({ ok: false, latencyMs: Date.now() - startTime, error: err.message });
      });

      if (body) {
        req.write(body);
      }
      req.end();
    });
  }

  private async probeOllamaTags(url: string, timeoutMs: number): Promise<{ ok: boolean; models?: string[]; latencyMs?: number; error?: string }> {
    const res = await this.probeHTTP(`${url}/api/tags`, timeoutMs);
    if (!res.ok) return { ok: false, latencyMs: res.latencyMs };
    try {
      const data = JSON.parse(res.latencyMs ? '' : ''); // placeholder; actual parsing below
      // We'll re-fetch with full response body
      return this.probeOllamaTagsWithBody(url, timeoutMs);
    } catch {
      return { ok: false, latencyMs: res.latencyMs };
    }
  }

  private async probeOllamaTagsWithBody(url: string, timeoutMs: number): Promise<{ ok: boolean; models?: string[]; latencyMs?: number; error?: string }> {
    return new Promise((resolve) => {
      const startTime = Date.now();
      let resolved = false;

      http.get(`${url}/api/tags`, { timeout: timeoutMs }, (res) => {
        if (resolved) return;
        let data = '';
        res.on('data', chunk => data += chunk);
        res.on('end', () => {
          if (resolved) return;
          resolved = true;
          const latencyMs = Date.now() - startTime;
          try {
            const parsed = JSON.parse(data);
            const models = (parsed.models || []).map((m: any) => m.name || '');
            resolve({ ok: true, models, latencyMs });
          } catch {
            resolve({ ok: false, latencyMs });
          }
        });
      }).on('error', (err) => {
        if (resolved) return;
        resolved = true;
        resolve({ ok: false, latencyMs: Date.now() - startTime, error: err.message });
      }).on('timeout', () => {
        if (resolved) return;
        resolved = true;
        resolve({ ok: false, latencyMs: Date.now() - startTime, error: 'timeout' });
      });
    });
  }

  private async probeOpenAICompatModels(url: string, timeoutMs: number): Promise<{ ok: boolean; models?: string[]; latencyMs?: number; error?: string }> {
    return new Promise((resolve) => {
      const startTime = Date.now();
      let resolved = false;

      http.get(`${url}/v1/models`, { timeout: timeoutMs }, (res) => {
        if (resolved) return;
        let data = '';
        res.on('data', chunk => data += chunk);
        res.on('end', () => {
          if (resolved) return;
          resolved = true;
          const latencyMs = Date.now() - startTime;
          try {
            const parsed = JSON.parse(data);
            const models = (parsed.data || []).map((m: any) => m.id || '');
            resolve({ ok: true, models, latencyMs });
          } catch {
            resolve({ ok: false, latencyMs });
          }
        });
      }).on('error', (err) => {
        if (resolved) return;
        resolved = true;
        resolve({ ok: false, latencyMs: Date.now() - startTime, error: err.message });
      }).on('timeout', () => {
        if (resolved) return;
        resolved = true;
        resolve({ ok: false, latencyMs: Date.now() - startTime, error: 'timeout' });
      });
    });
  }

  private async probeInference(
    url: string,
    runtime: string,
    timeoutMs: number
  ): Promise<{ ok: boolean; latencyMs?: number; error?: string }> {
    const body = JSON.stringify({
      model: 'dummy',
      messages: [{ role: 'user', content: 'hi' }],
      max_tokens: 1,
      stream: false,
    });

    if (runtime === 'ollama') {
      return this.probeHTTP(`${url}/api/chat`, timeoutMs, 'POST', body);
    } else {
      // OpenAI-compatible
      return this.probeHTTP(`${url}/v1/chat/completions`, timeoutMs, 'POST', body);
    }
  }

  private async discoverFromConfig(config: HostConfig, timeoutMs: number): Promise<FleetHost[]> {
    const hosts: FleetHost[] = [];

    const addHost = async (endpoint: string, name: string, source: string) => {
      try {
        const parsed = new URL(endpoint);
        const port = parsed.port ? parseInt(parsed.port, 10) : (parsed.protocol === 'https:' ? 443 : 80);
        const host = parsed.hostname;
        const address = host;

        const portOpen = await this.probePort(host, port, timeoutMs);
        if (!portOpen) return;

        let models: string[] = [];
        let latencyMs: number | undefined;

        if (source === 'ollama') {
          const res = await this.probeOllamaTags(endpoint, timeoutMs);
          if (res.ok) {
            models = res.models || [];
            latencyMs = res.latencyMs;
          }
        } else {
          const res = await this.probeOpenAICompatModels(endpoint, timeoutMs);
          if (res.ok) {
            models = res.models || [];
            latencyMs = res.latencyMs;
          }
        }

        hosts.push({
          id: `host-${name}-${address}`,
          name,
          online: true,
          address,
          latencyMS: latencyMs,
          loadedModels: [],
          installedModels: models,
        });
      } catch {
        // Skip invalid endpoints
      }
    };

    const orchEndpoint = typeof config.orchestrator === 'string'
      ? config.orchestrator
      : (config.orchestrator as any)?.endpoint;
    if (orchEndpoint) {
      await addHost(orchEndpoint, (config.orchestrator as any)?.node ?? 'orchestrator', 'ollama');
    }

    if (config.worker_farm) {
      const entries: Array<[string, any]> = Array.isArray(config.worker_farm)
        ? config.worker_farm.map((e, i) => [`worker-${i + 1}`, e])
        : Object.entries(config.worker_farm);
      for (const [id, entry] of entries) {
        const ep = typeof entry === 'string' ? entry : entry?.endpoint;
        if (ep) await addHost(ep, entry?.name ?? id, 'ollama');
        if (entry?.fallback_ollama_endpoint) {
          await addHost(entry.fallback_ollama_endpoint, `${entry?.name ?? id} (Ollama)`, 'ollama');
        }
      }
    }

    if (config.fallback_ollama_endpoint) {
      // Only add if not already present
      const existing = new Set(hosts.map(h => h.address));
      const parsed = new URL(config.fallback_ollama_endpoint);
      const host = parsed.hostname;
      if (!existing.has(host)) {
        await addHost(config.fallback_ollama_endpoint, 'fallback-ollama', 'ollama');
      }
    }

    return hosts;
  }

  private async discoverFromSSH(sshAliases: Map<string, string>, timeoutMs: number): Promise<FleetHost[]> {
    const port = 22;
    const results = await Promise.all(
      Array.from(sshAliases.entries()).map(async ([alias, hostname]): Promise<FleetHost | null> => {
        const portOpen = await this.probePort(hostname, port, timeoutMs);
        if (!portOpen) return null;
        return {
          id: `ssh-${alias}`,
          name: alias,
          online: true,
          address: hostname,
          latencyMS: 0,
          loadedModels: [],
          installedModels: [],
        };
      }),
    );
    return results.filter((h): h is FleetHost => h !== null);
  }

  private async discoverFromTailscale(peers: TailscalePeerRecord[], timeoutMs: number): Promise<FleetHost[]> {
    const results = await Promise.all(
      peers.map(async (peer): Promise<FleetHost | null> => {
        if (peer.isSelf) return null;
        const address = peer.ips[0];
        if (!address) return null;

        const ports = [11434, 8080, 3000];
        let foundPort = 0;
        for (const port of ports) {
          if (await this.probePort(address, port, timeoutMs)) {
            foundPort = port;
            break;
          }
        }
        if (foundPort === 0) return null;

        const endpoint = `http://${address}:${foundPort}`;
        const res = await this.probeOllamaTags(endpoint, timeoutMs);
        return {
          id: `ts-${peer.hostName}`,
          name: peer.hostName,
          online: peer.online,
          address,
          latencyMS: res.latencyMs,
          loadedModels: [],
          installedModels: res.models || [],
        };
      }),
    );
    return results.filter((h): h is FleetHost => h !== null);
  }

  private async discoverLocal(timeoutMs: number): Promise<FleetHost[]> {
    const hostname = os.hostname();
    const address = '127.0.0.1';

    // Try common local ports
    const ports = [11434, 8080, 3000];
    let foundPort = 0;

    for (const port of ports) {
      if (await this.probePort(address, port, timeoutMs)) {
        foundPort = port;
        break;
      }
    }

    if (foundPort === 0) return [];

    const endpoint = `http://${address}:${foundPort}`;
    const res = await this.probeOllamaTags(endpoint, timeoutMs);

    return [{
      id: `local-${hostname}`,
      name: hostname,
      online: true,
      address,
      latencyMS: res.latencyMs,
      loadedModels: [],
      installedModels: res.models || [],
    }];
  }

  private async enrichWithProbes(hosts: FleetHost[], probeInference: boolean, timeoutMs: number): Promise<void> {
    await Promise.all(
      hosts.map(async (host) => {
        if (!host.address) return;
        const ports = [11434, 8080, 3000];
        let servicePort = 0;
        let runtime: 'ollama' | 'openai' | 'unknown' = 'unknown';

        for (const port of ports) {
          if (await this.probePort(host.address, port, timeoutMs)) {
            servicePort = port;
            const endpoint = `http://${host.address}:${port}`;
            const ollamaRes = await this.probeOllamaTags(endpoint, timeoutMs);
            if (ollamaRes.ok) {
              runtime = 'ollama';
              host.installedModels = ollamaRes.models || [];
              host.latencyMS = ollamaRes.latencyMs;
              break;
            }
            const openaiRes = await this.probeOpenAICompatModels(endpoint, timeoutMs);
            if (openaiRes.ok) {
              runtime = 'openai';
              host.installedModels = openaiRes.models || [];
              host.latencyMS = openaiRes.latencyMs;
              break;
            }
          }
        }

        if (servicePort > 0 && probeInference) {
          const endpoint = `http://${host.address}:${servicePort}`;
          const inferenceRes = await this.probeInference(endpoint, runtime, timeoutMs);
          if (inferenceRes.ok) {
            host.loadedModels = host.installedModels;
          }
        }
      }),
    );
  }

  private async writeSharedFleetState(hosts: FleetHost[]): Promise<void> {
    const state: SharedFleetState = {
      schemaVersion: 1,
      updatedAt: new Date().toISOString(),
      source: 'wazir-control-center',
      hosts,
    };

    const statePath = path.join(this.wazirHome, 'fleet-state.json');
    fs.mkdirSync(this.wazirHome, { recursive: true });
    fs.writeFileSync(statePath, JSON.stringify(state, null, 2));
  }

  public async discoverAll(options?: { probeInference?: boolean; timeoutMs?: number }): Promise<FleetHost[]> {
    const timeoutMs = options?.timeoutMs ?? (process.env.VITEST ? 500 : DEFAULT_TIMEOUT_MS);
    const probeInference = options?.probeInference || false;

    this.store?.appendEvent('fleet.discovery.started', {
      startedAt: new Date().toISOString(),
      probeInference,
    });

    const allHosts: FleetHost[] = [];

    // 1. Config-based discovery
    const config = await this.readFleetConfig();
    if (config) {
      const configHosts = await this.discoverFromConfig(config, timeoutMs);
      allHosts.push(...configHosts);
    }

    // 2. SSH aliases
    const sshAliases = await this.parseSSHConfig();
    if (sshAliases.size > 0) {
      const sshHosts = await this.discoverFromSSH(sshAliases, timeoutMs);
      allHosts.push(...sshHosts);
    }

    // 3. Tailscale peers
    const tailscalePeers = await this.getTailscalePeers();
    if (tailscalePeers.length > 0) {
      const tsHosts = await this.discoverFromTailscale(tailscalePeers, timeoutMs);
      allHosts.push(...tsHosts);
    }

    // 4. Local host
    const localHosts = await this.discoverLocal(timeoutMs);
    allHosts.push(...localHosts);

    // Deduplicate by address
    const seen = new Set<string>();
    const uniqueHosts = allHosts.filter(h => {
      if (h.address && seen.has(h.address)) return false;
      if (h.address) seen.add(h.address);
      return true;
    });

    // Enrich with inference probing if requested
    await this.enrichWithProbes(uniqueHosts, probeInference, timeoutMs);

    // Write shared state
    await this.writeSharedFleetState(uniqueHosts);

    // Persist into ControlCenterStore if wired (emitting incremental discovery events)
    if (this.store) {
      const now = new Date().toISOString();
      const total = uniqueHosts.length;
      for (let idx = 0; idx < uniqueHosts.length; idx++) {
        const h = uniqueHosts[idx]!;
        const hasLoaded = h.loadedModels.length > 0 || h.installedModels.length > 0;
        const status = h.online ? (hasLoaded ? 'online' : 'degraded') : 'offline';
        const lowerId = h.id.toLowerCase();
        const platform = (lowerId.includes('studio') || lowerId.includes('mac') || lowerId.includes('m5'))
          ? 'darwin'
          : (lowerId.includes('rtx') || lowerId.includes('win'))
            ? 'win32'
            : 'linux';
        const arch = (lowerId.includes('rtx') || lowerId.includes('vps')) ? 'x64' : 'arm64';
        const machineRecord: ControlCenterMachineRecord = {
          id: h.id,
          name: h.name,
          platform,
          arch,
          status,
          address: h.address,
          source: 'fleet-discovery',
          last_seen_at: now,
          metadata_json: JSON.stringify({ latencyMS: h.latencyMS }),
        };
        this.store.upsertMachine(machineRecord);

        const epUrl = h.address?.startsWith('http') ? h.address : `http://${h.address ?? '127.0.0.1'}:11434`;
        let parsedPort = 11434;
        try {
          const u = new URL(epUrl);
          parsedPort = Number(u.port) || (u.protocol === 'https:' ? 443 : 80);
        } catch {}
        const epId = `ep-${h.id}-${parsedPort}`;
        const runtime = parsedPort === 1234 ? 'lmstudio' : parsedPort === 8081 || parsedPort === 8080 ? 'mlx' : 'ollama';
        const endpointRecord: ControlCenterEndpointRecord = {
          id: epId,
          machine_id: h.id,
          runtime,
          url: epUrl,
          port: parsedPort,
          protocol: epUrl.startsWith('https') ? 'https' : 'http',
          auth_required: 0,
          health_level: h.online ? (hasLoaded ? 'inference_ok' : 'service_responding') : 'unreachable',
          reachability_ok: h.online ? 1 : 0,
          service_ok: h.online ? 1 : 0,
          model_available: h.installedModels.length > 0 ? 1 : 0,
          inference_ok: h.online && hasLoaded ? 1 : 0,
          workload_ok: 0,
          latency_ms: h.latencyMS,
          last_checked_at: now,
        };
        this.store.upsertEndpoint(endpointRecord);

        const loadedSet = new Set(h.loadedModels);
        for (const modelId of h.installedModels) {
          this.store.upsertModelInstance({
            id: `${h.id}:${modelId}`,
            model_id: modelId,
            machine_id: h.id,
            runtime,
            endpoint_id: epId,
            state: loadedSet.has(modelId) ? 'loaded' : 'installed',
            compatibility: 'compatible',
            last_seen_at: now,
          });
        }

        this.store.appendEvent('fleet.machine.discovered', {
          machine: machineRecord,
          endpoint: endpointRecord,
          modelCount: h.installedModels.length,
          index: idx + 1,
          total,
        });
      }
    }

    return uniqueHosts;
  }

  public async testEndpoint(endpointId: string, options?: { probeInference?: boolean; timeoutMs?: number }): Promise<{
    endpoint: ControlCenterEndpointRecord;
    models?: ControlCenterModelInstanceRecord[];
  }> {
    const timeoutMs = options?.timeoutMs || DEFAULT_TIMEOUT_MS;
    const probeInference = options?.probeInference || false;
    const now = new Date().toISOString();

    const storedEndpoint = this.store?.getEndpoint(endpointId);
    if (storedEndpoint) {
      const parsed = new URL(storedEndpoint.url);
      const host = parsed.hostname;
      const port = storedEndpoint.port || (parsed.port ? Number(parsed.port) : (parsed.protocol === 'https:' ? 443 : 80));
      const baseUrl = storedEndpoint.url.replace(/\/+$/, '');
      const reachable = await this.probePort(host, port, timeoutMs);

      let serviceOk = false;
      let latencyMs: number | undefined;
      let discoveredModelIds: string[] = [];
      let errorMsg: string | undefined;

      if (reachable) {
        if (storedEndpoint.runtime === 'ollama') {
          const tags = await this.probeOllamaTags(baseUrl, timeoutMs);
          serviceOk = tags.ok;
          latencyMs = tags.latencyMs;
          discoveredModelIds = tags.models ?? [];
          errorMsg = tags.error;
        } else {
          const openai = await this.probeOpenAICompatModels(baseUrl, timeoutMs);
          serviceOk = openai.ok;
          latencyMs = openai.latencyMs;
          discoveredModelIds = openai.models ?? [];
          errorMsg = openai.error;
        }
      } else {
        errorMsg = `TCP port ${port} unreachable on ${host}`;
      }

      let inferenceOk = serviceOk && discoveredModelIds.length > 0 ? 1 : 0;
      if (reachable && serviceOk && probeInference) {
        const infRes = await this.probeInference(baseUrl, storedEndpoint.runtime, timeoutMs);
        inferenceOk = infRes.ok ? 1 : 0;
        if (infRes.latencyMs !== undefined) latencyMs = infRes.latencyMs;
        if (!infRes.ok && infRes.error) errorMsg = infRes.error;
      }

      const updatedEndpoint: ControlCenterEndpointRecord = {
        ...storedEndpoint,
        reachability_ok: reachable ? 1 : 0,
        service_ok: serviceOk ? 1 : 0,
        model_available: discoveredModelIds.length > 0 ? 1 : 0,
        inference_ok: inferenceOk,
        health_level: !reachable ? 'unreachable' : (inferenceOk ? 'inference_ok' : (serviceOk ? 'service_responding' : 'reachable')),
        latency_ms: latencyMs ?? storedEndpoint.latency_ms,
        last_checked_at: now,
        error: errorMsg,
      };
      this.store?.upsertEndpoint(updatedEndpoint);

      const models: ControlCenterModelInstanceRecord[] = discoveredModelIds.map((modelId) => {
        const rec: ControlCenterModelInstanceRecord = {
          id: `${storedEndpoint.machine_id}:${modelId}`,
          model_id: modelId,
          machine_id: storedEndpoint.machine_id,
          runtime: storedEndpoint.runtime,
          endpoint_id: storedEndpoint.id,
          state: inferenceOk ? 'loaded' : 'installed',
          compatibility: 'compatible',
          last_seen_at: now,
        };
        this.store?.upsertModelInstance(rec);
        return rec;
      });

      return { endpoint: updatedEndpoint, models };
    }

    // Fallback for unstored synthetic IDs: "host-{name}-{address}" or "ts-{hostname}" or "ssh-{alias}"
    let address: string | undefined;
    let runtime: 'ollama' | 'openai' | 'unknown' = 'unknown';

    if (endpointId.startsWith('host-')) {
      const parts = endpointId.split('-');
      address = parts.slice(2).join('-');
    } else if (endpointId.startsWith('ts-')) {
      address = endpointId.replace('ts-', '');
    } else if (endpointId.startsWith('ssh-')) {
      address = endpointId.replace('ssh-', '');
    }

    if (!address) {
      const err = new Error(`Endpoint '${endpointId}' not found`) as Error & { code?: string };
      err.code = 'ENDPOINT_NOT_FOUND';
      throw err;
    }

    // Try common ports
    const ports = [11434, 8080, 3000];
    let servicePort = 0;
    let endpointUrl = '';

    for (const port of ports) {
      if (await this.probePort(address, port, timeoutMs)) {
        servicePort = port;
        endpointUrl = `http://${address}:${port}`;
        const ollamaRes = await this.probeOllamaTags(endpointUrl, timeoutMs);
        if (ollamaRes.ok) {
          runtime = 'ollama';
          break;
        }
        const openaiRes = await this.probeOpenAICompatModels(endpointUrl, timeoutMs);
        if (openaiRes.ok) {
          runtime = 'openai';
          break;
        }
      }
    }

    if (servicePort === 0) {
      throw new Error(`No service port found for ${address}`);
    }

    const endpointRecord: ControlCenterEndpointRecord = {
      id: endpointId,
      machine_id: endpointId,
      runtime,
      url: endpointUrl,
      port: servicePort,
      protocol: 'http',
      auth_required: 0,
      health_level: 'healthy',
      reachability_ok: 1,
      service_ok: 1,
      model_available: 1,
      inference_ok: 0,
      workload_ok: 1,
      last_checked_at: new Date().toISOString(),
    };

    let models: ControlCenterModelInstanceRecord[] = [];

    if (runtime === 'ollama') {
      const tagsRes = await this.probeOllamaTags(endpointUrl, timeoutMs);
      if (tagsRes.ok) {
        models = tagsRes.models!.map((modelId, idx) => ({
          id: `model-${idx}-${modelId}`,
          model_id: modelId,
          machine_id: endpointId,
          runtime,
          endpoint_id: endpointId,
          state: 'loaded',
          compatibility: 'ollama',
          last_seen_at: new Date().toISOString(),
        }));
      }
    } else if (runtime === 'openai') {
      const modelsRes = await this.probeOpenAICompatModels(endpointUrl, timeoutMs);
      if (modelsRes.ok) {
        models = modelsRes.models!.map((modelId, idx) => ({
          id: `model-${idx}-${modelId}`,
          model_id: modelId,
          machine_id: endpointId,
          runtime,
          endpoint_id: endpointId,
          state: 'loaded',
          compatibility: 'openai',
          last_seen_at: new Date().toISOString(),
        }));
      }
    }

    if (probeInference && models.length > 0) {
      const inferenceRes = await this.probeInference(endpointUrl, runtime, timeoutMs);
      endpointRecord.inference_ok = inferenceRes.ok ? 1 : 0;
      if (inferenceRes.ok) {
        models.forEach(m => m.state = 'loaded');
      }
    }

    return { endpoint: endpointRecord, models };
  }
}
