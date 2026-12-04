import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import { mkdtempSync, rmSync, writeFileSync, mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { SetupDiscoveryService } from '../src/controlCenter/index.js';

describe('SetupDiscoveryService', () => {
  let homeDir: string;
  let wazirHome: string;
  let svc: SetupDiscoveryService;

  beforeEach(() => {
    homeDir = mkdtempSync(join(tmpdir(), 'wazir-setup-home-'));
    wazirHome = join(homeDir, '.wazir');
    mkdirSync(wazirHome, { recursive: true });
    mkdirSync(join(homeDir, '.gemini', 'antigravity-cli'), { recursive: true });
    mkdirSync(join(homeDir, '.claude'), { recursive: true });
    mkdirSync(join(homeDir, '.codex'), { recursive: true });
    mkdirSync(join(homeDir, '.ollama'), { recursive: true });

    writeFileSync(join(wazirHome, 'local-operator.token'), 'DO_NOT_LEAK_WAZIR_TOKEN');
    writeFileSync(join(homeDir, '.gemini', 'antigravity-cli', 'settings.json'), JSON.stringify({ theme: 'dark' }));
    writeFileSync(join(homeDir, '.gemini', 'antigravity-cli', 'antigravity-oauth-token'), 'DO_NOT_LEAK_SECRET');
    writeFileSync(join(homeDir, '.claude', 'settings.json'), JSON.stringify({ theme: 'auto' }));
    writeFileSync(join(homeDir, '.codex', 'config.toml'), '[projects."/tmp/demo"]\ntrust_level = "trusted"\n');
    writeFileSync(join(homeDir, '.codex', 'models_cache.json'), JSON.stringify({ models: [{ slug: 'gpt-5-codex' }] }));
    writeFileSync(join(homeDir, '.ollama', 'config.json'), JSON.stringify({ last_model: 'qwen3-coder:30b' }));

    const fleetPath = join(homeDir, 'llm-fleet.json');
    writeFileSync(fleetPath, JSON.stringify({
      nodes: {
        studio: { name: 'Mac Studio', host: '100.1.1.2', runtime: 'mlx', endpoint: 'http://127.0.0.1:59991', models: ['qwen3-30b-mlx'] },
        gx10: { name: 'GX10', host: '100.1.1.3', runtime: 'ollama', endpoint: 'http://127.0.0.1:59992', models: ['qwen3-coder:30b'] },
      },
    }));

    svc = new SetupDiscoveryService({ wazirHome, homeDir, fleetConfigPaths: [fleetPath] });
  });

  afterEach(() => {
    rmSync(homeDir, { recursive: true, force: true });
  });

  it('extracts all 6 providers and fleet nodes without leaking secrets', () => {
    const profile = svc.extractLocalSetup('http://127.0.0.1:4800');
    expect(profile.providers.length).toBe(6);
    expect(profile.fleetNodes.length).toBe(2);
    const gemini = profile.providers.find(p => p.id === 'gemini');
    expect(gemini?.detected).toBe(true);
    expect(gemini?.authConfigured).toBe(true);

    const serialized = JSON.stringify(profile);
    expect(serialized).not.toContain('DO_NOT_LEAK_SECRET');
    expect(serialized).not.toContain('DO_NOT_LEAK_WAZIR_TOKEN');
  });

  it('saves and reloads studio-setup.json', () => {
    const profile = svc.extractLocalSetup();
    const saved = svc.saveSetup(profile);
    expect(saved.profile.setupCompleted).toBe(true);

    const loaded = svc.loadSavedSetup();
    expect(loaded.exists).toBe(true);
    expect(loaded.profile?.providers.length).toBe(6);
  });

  it('verifies offline endpoints within bounded timeout without hanging', async () => {
    const profile = svc.extractLocalSetup('http://127.0.0.1:59999');
    const verified = await svc.verifySetup(profile, 300);
    expect(verified.lastVerifiedAt).toBeTruthy();
    expect(verified.fleetNodes.every(n => n.verificationStatus === 'configured_offline' || n.verificationStatus === 'error')).toBe(true);
  });
});
