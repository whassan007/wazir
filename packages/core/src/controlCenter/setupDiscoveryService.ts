import {
  existsSync,
  mkdirSync,
  readFileSync,
  writeFileSync,
  readdirSync,
} from 'node:fs';
import { homedir } from 'node:os';
import { join, dirname } from 'node:path';
import { execFileSync } from 'node:child_process';
import type { ControlCenterStore } from './controlCenterStore.js';

export type SetupProviderId =
  | 'wazir'
  | 'gemini'
  | 'claude'
  | 'codex'
  | 'ollama'
  | 'mlx';

export type SetupVerificationStatus =
  | 'verified'
  | 'configured_offline'
  | 'configured'
  | 'unverified'
  | 'not_found'
  | 'error';

export interface SetupProviderEntry {
  id: SetupProviderId;
  name: string;
  category: 'control_plane' | 'coding_agent' | 'local_runtime';
  enabled: boolean;
  detected: boolean;
  authConfigured: boolean;
  configPaths: string[];
  binaryPath?: string;
  endpointUrl?: string;
  detectedModels: string[];
  notes: string[];
  verificationStatus: SetupVerificationStatus;
  latencyMs?: number;
  lastVerifiedAt?: string;
  error?: string;
}

export interface SetupFleetNodeEntry {
  id: string;
  name: string;
  host?: string;
  endpointUrl: string;
  runtime: string;
  models: string[];
  enabled: boolean;
  verificationStatus: SetupVerificationStatus;
  latencyMs?: number;
}

export interface StudioSetupProfile {
  schemaVersion: 1;
  controlPlaneUrl: string;
  setupCompleted: boolean;
  savedAt: string;
  lastVerifiedAt?: string;
  providers: SetupProviderEntry[];
  fleetNodes: SetupFleetNodeEntry[];
}

export class SetupDiscoveryService {
  private readonly wazirHome: string;
  private readonly homeDir: string;
  private readonly fleetConfigPaths: string[];

  constructor(
    opts: { wazirHome?: string; homeDir?: string; fleetConfigPaths?: string[] } = {}
  ) {
    this.wazirHome =
      opts.wazirHome || join(homedir(), '.wazir');
    this.homeDir = opts.homeDir || homedir();
    this.fleetConfigPaths = opts.fleetConfigPaths || [];
    mkdirSync(this.wazirHome, { recursive: true });
    this.setupFilePath = join(this.wazirHome, 'studio-setup.json');
  }

  public readonly setupFilePath: string;

  loadSavedSetup(): {
    exists: boolean;
    path: string;
    profile: StudioSetupProfile | null;
  } {
    try {
      const content = readFileSync(this.setupFilePath, 'utf-8');
      const parsed = JSON.parse(content);
      return {
        exists: true,
        path: this.setupFilePath,
        profile: parsed as StudioSetupProfile,
      };
    } catch (err) {
      return {
        exists: false,
        path: this.setupFilePath,
        profile: null,
      };
    }
  }

  extractLocalSetup(controlPlaneUrl = 'http://127.0.0.1:4800'): StudioSetupProfile {
    const providers: SetupProviderEntry[] = [];
    const fleetNodes: SetupFleetNodeEntry[] = [];

    // Wazir
    const wazirConfigPaths = [
      join(this.wazirHome, 'wazir.json'),
      join(this.wazirHome, 'hosts.json'),
      join(this.wazirHome, 'fleet-state.json'),
      join(this.wazirHome, 'control-center.sqlite'),
    ];
    const wazirDetected = wazirConfigPaths.some(p => existsSync(p));
    const wazirAuthConfigured = existsSync(join(this.wazirHome, 'local-operator.token')) ||
                               existsSync(join(this.wazirHome, 'local-viewer.token'));
    providers.push({
      id: 'wazir',
      name: 'Wazir',
      category: 'control_plane',
      enabled: wazirDetected,
      detected: wazirDetected,
      authConfigured: wazirAuthConfigured,
      configPaths: wazirConfigPaths,
      endpointUrl: controlPlaneUrl,
      detectedModels: [],
      notes: [],
      verificationStatus: wazirDetected ? 'configured' : 'not_found',
    });

    // Gemini
    const geminiConfigPaths = [
      join(this.homeDir, '.gemini/config/config.json'),
      join(this.homeDir, '.gemini/config/mcp_config.json'),
      join(this.homeDir, '.gemini/antigravity-cli/settings.json'),
    ];
    const geminiDetected = geminiConfigPaths.some(p => existsSync(p));
    const geminiAuthConfigured = existsSync(join(this.homeDir, '.gemini/antigravity-cli/antigravity-oauth-token'));
    let geminiBinaryPath: string | undefined;
    try {
      geminiBinaryPath = execFileSync('which', ['gemini'], { encoding: 'utf-8' }).trim();
    } catch (err) {
      // ignore
    }
    try {
      if (!geminiBinaryPath) {
        geminiBinaryPath = execFileSync('which', ['agy'], { encoding: 'utf-8' }).trim();
      }
    } catch (err) {
      // ignore
    }
    providers.push({
      id: 'gemini',
      name: 'Gemini',
      category: 'coding_agent',
      enabled: geminiDetected,
      detected: geminiDetected,
      authConfigured: geminiAuthConfigured,
      configPaths: geminiConfigPaths,
      binaryPath: geminiBinaryPath,
      detectedModels: [],
      notes: [],
      verificationStatus: geminiDetected ? 'configured' : 'not_found',
    });

    // Claude
    const claudeConfigPaths = [
      join(this.homeDir, '.claude/settings.json'),
    ];
    const claudeDetected = claudeConfigPaths.some(p => existsSync(p));
    let claudeBinaryPath: string | undefined;
    try {
      claudeBinaryPath = execFileSync('which', ['claude'], { encoding: 'utf-8' }).trim();
    } catch (err) {
      // ignore
    }
    providers.push({
      id: 'claude',
      name: 'Claude',
      category: 'coding_agent',
      enabled: claudeDetected,
      detected: claudeDetected,
      authConfigured: false,
      configPaths: claudeConfigPaths,
      binaryPath: claudeBinaryPath,
      detectedModels: [],
      notes: [],
      verificationStatus: claudeDetected ? 'configured' : 'not_found',
    });

    // Codex
    const codexConfigPaths = [
      join(this.homeDir, '.codex/config.toml'),
      join(this.homeDir, '.codex/models_cache.json'),
      join(this.homeDir, '.codex/version.json'),
    ];
    const codexDetected = codexConfigPaths.some(p => existsSync(p));
    const codexAuthConfigured = existsSync(join(this.homeDir, '.codex/auth.json'));
    let codexBinaryPath: string | undefined;
    try {
      codexBinaryPath = execFileSync('which', ['codex'], { encoding: 'utf-8' }).trim();
    } catch (err) {
      // ignore
    }
    providers.push({
      id: 'codex',
      name: 'Codex',
      category: 'coding_agent',
      enabled: codexDetected,
      detected: codexDetected,
      authConfigured: codexAuthConfigured,
      configPaths: codexConfigPaths,
      binaryPath: codexBinaryPath,
      detectedModels: [],
      notes: [],
      verificationStatus: codexDetected ? 'configured' : 'not_found',
    });

    // Ollama
    const ollamaConfigPaths = [
      join(this.homeDir, '.ollama/config.json'),
    ];
    const ollamaDetected = ollamaConfigPaths.some(p => existsSync(p));
    let ollamaBinaryPath: string | undefined;
    try {
      ollamaBinaryPath = execFileSync('which', ['ollama'], { encoding: 'utf-8' }).trim();
    } catch (err) {
      // ignore
    }
    providers.push({
      id: 'ollama',
      name: 'Ollama',
      category: 'local_runtime',
      enabled: ollamaDetected,
      detected: ollamaDetected,
      authConfigured: false,
      configPaths: ollamaConfigPaths,
      binaryPath: ollamaBinaryPath,
      endpointUrl: 'http://127.0.0.1:11434',
      detectedModels: [],
      notes: [],
      verificationStatus: ollamaDetected ? 'configured' : 'not_found',
    });

    // MLX
    const mlxConfigPaths = [
      join(this.homeDir, 'Code/llm-fleet.json'),
    ].concat(this.fleetConfigPaths);
    let mlxDetected = false;
    for (const path of mlxConfigPaths) {
      if (existsSync(path)) {
        mlxDetected = true;
        try {
          const content = readFileSync(path, 'utf-8');
          const json = JSON.parse(content);
          const rawNodes: Array<Record<string, unknown>> = [];
          if (json.orchestrator && typeof json.orchestrator === 'object') {
            rawNodes.push({ id: json.orchestrator.node || 'm5pro', name: `Local Orchestrator (${json.orchestrator.node || 'm5pro'})`, ...json.orchestrator });
          }
          if (json.worker_farm && typeof json.worker_farm === 'object') {
            for (const [id, v] of Object.entries<any>(json.worker_farm)) {
              rawNodes.push({ id, ...v });
            }
          }
          if (json.cpu_workers && typeof json.cpu_workers === 'object') {
            for (const [id, v] of Object.entries<any>(json.cpu_workers)) {
              rawNodes.push({ id, runtime: 'ssh', endpointUrl: `ssh://${v.host || id}`, ...v });
            }
          }
          if (Array.isArray(json.nodes)) {
            rawNodes.push(...json.nodes);
          } else if (json.nodes && typeof json.nodes === 'object') {
            for (const [id, v] of Object.entries<any>(json.nodes)) {
              rawNodes.push({ id, ...v });
            }
          }
          for (const node of rawNodes) {
            const ep = (node.endpointUrl || node.endpoint || node.openai_base_url || '') as string;
            if (!ep) continue;
            fleetNodes.push({
              id: String(node.id || node.name || 'node'),
              name: String(node.name || node.id || 'node'),
              host: typeof node.ip === 'string' ? node.ip : (typeof node.host === 'string' ? node.host : undefined),
              endpointUrl: ep,
              runtime: String(node.runtime || (String(node.ram_class || '').includes('MLX') || String(node.hardware || '').includes('MLX') ? 'mlx' : 'ollama')),
              models: Array.isArray(node.models) ? node.models.map(String) : (typeof node.default_model === 'string' ? [node.default_model] : []),
              enabled: true,
              verificationStatus: 'unverified',
            });
          }
        } catch (err) {
          // ignore
        }
      }
    }

    providers.push({
      id: 'mlx',
      name: 'MLX',
      category: 'local_runtime',
      enabled: mlxDetected,
      detected: mlxDetected,
      authConfigured: false,
      configPaths: mlxConfigPaths,
      detectedModels: [],
      notes: [],
      verificationStatus: mlxDetected ? 'configured' : 'not_found',
    });

    return {
      schemaVersion: 1,
      controlPlaneUrl,
      setupCompleted: false,
      savedAt: new Date().toISOString(),
      providers,
      fleetNodes,
    };
  }

  saveSetup(
    profileInput: StudioSetupProfile,
    store?: ControlCenterStore
  ): {
    path: string;
    profile: StudioSetupProfile;
    syncedMachines: number;
    syncedEndpoints: number;
  } {
    const profile: StudioSetupProfile = {
      ...profileInput,
      setupCompleted: true,
      savedAt: new Date().toISOString(),
    };
    writeFileSync(this.setupFilePath, JSON.stringify(profile, null, 2), {
      mode: 0o600,
    });

    let syncedMachines = 0;
    let syncedEndpoints = 0;

    if (store) {
      for (const node of profile.fleetNodes) {
        if (node.enabled) {
          try {
            store.upsertMachine({
              id: node.id,
              name: node.name,
              platform: 'linux',
              arch: 'arm64',
              status: node.verificationStatus === 'verified' ? 'online' : 'degraded',
              address: node.host,
              source: 'setup',
              last_seen_at: new Date().toISOString(),
              metadata_json: '{}',
            });
            syncedMachines++;
          } catch (err) {
            // ignore
          }

          try {
            let parsedPort = 11434;
            try { parsedPort = Number(new URL(node.endpointUrl).port) || 80; } catch {}
            store.upsertEndpoint({
              id: `ep-${node.id}`,
              machine_id: node.id,
              runtime: node.runtime,
              url: node.endpointUrl,
              port: parsedPort,
              protocol: node.endpointUrl.startsWith('https') ? 'https' : 'http',
              auth_required: 0,
              reachability_ok: node.verificationStatus === 'verified' ? 1 : 0,
              service_ok: node.verificationStatus === 'verified' ? 1 : 0,
              model_available: (node.models?.length ?? 0) > 0 ? 1 : 0,
              inference_ok: 0,
              workload_ok: 0,
              health_level: node.verificationStatus === 'verified' ? 'healthy' : 'unknown',
              latency_ms: node.latencyMs,
              last_checked_at: new Date().toISOString(),
            });
            syncedEndpoints++;
          } catch (err) {
            // ignore
          }
        }
      }
    }

    return {
      path: this.setupFilePath,
      profile,
      syncedMachines,
      syncedEndpoints,
    };
  }

  async verifySetup(
    profileInput?: StudioSetupProfile,
    timeoutMs = 1500
  ): Promise<StudioSetupProfile> {
    const profile = profileInput || (await this.loadSavedSetup()).profile;
    if (!profile) return profile;

    const promises: Array<Promise<void>> = [];

    for (const provider of profile.providers) {
      if (provider.id === 'wazir' && provider.endpointUrl) {
        promises.push(
          new Promise((resolve, reject) => {
            const controller = new AbortController();
            const timeoutId = setTimeout(() => controller.abort(), timeoutMs);
            fetch(provider.endpointUrl + '/health', {
              signal: controller.signal,
            })
              .then(res => {
                clearTimeout(timeoutId);
                if (res.ok) {
                  provider.verificationStatus = 'verified';
                } else {
                  provider.verificationStatus = 'error';
                }
                resolve();
              })
              .catch(err => {
                clearTimeout(timeoutId);
                provider.verificationStatus = 'error';
                resolve();
              });
          })
        );
      } else if (provider.id === 'ollama' && provider.endpointUrl) {
        promises.push(
          new Promise((resolve, reject) => {
            const controller = new AbortController();
            const timeoutId = setTimeout(() => controller.abort(), timeoutMs);
            fetch(provider.endpointUrl + '/api/tags', {
              signal: controller.signal,
            })
              .then(res => {
                clearTimeout(timeoutId);
                if (res.ok) {
                  provider.verificationStatus = 'verified';
                } else {
                  provider.verificationStatus = 'error';
                }
                resolve();
              })
              .catch(err => {
                clearTimeout(timeoutId);
                provider.verificationStatus = 'error';
                resolve();
              });
          })
        );
      } else if (provider.id === 'mlx') {
        // MLX is handled via fleet nodes
        promises.push(
          new Promise((resolve, reject) => {
            provider.verificationStatus = 'configured_offline';
            resolve();
          })
        );
      }
    }

    for (const node of profile.fleetNodes) {
      if (!node.enabled) continue;
      promises.push(
        new Promise((resolve, reject) => {
          const controller = new AbortController();
          const timeoutId = setTimeout(() => controller.abort(), timeoutMs);
          fetch(node.endpointUrl + '/v1/models', {
            signal: controller.signal,
          })
            .then(res => {
              clearTimeout(timeoutId);
              if (res.ok) {
                node.verificationStatus = 'verified';
              } else {
                node.verificationStatus = 'error';
              }
              resolve();
            })
            .catch(err => {
              clearTimeout(timeoutId);
              node.verificationStatus = 'error';
              resolve();
            });
        })
      );
    }

    await Promise.all(promises);

    profile.lastVerifiedAt = new Date().toISOString();

    return profile;
  }
}
