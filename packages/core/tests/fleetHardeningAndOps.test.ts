import { describe, it, expect, afterEach } from 'vitest';
import http from 'node:http';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import type { AddressInfo } from 'node:net';
import {
  CanonicalIdentityService,
  ControlCenterStore,
  FleetCurrencyService,
  FleetDiscoveryService,
  FleetLogCollectorService,
  FleetSecurityError,
  OptimizationActionsService,
  ProtectedModelError,
  RemoteModelManagerService,
  compareSemver,
  parseLlmLogLines,
  readBoundedTail,
  sanitizeChildEnv,
  validateFleetEndpointUrl,
  validateModelName,
  validateSshAlias,
} from '../src/controlCenter/index.js';

describe('Fleet Hardening, Multi-Machine Logs, Currency & Remote Lifecycle', () => {
  const stores: ControlCenterStore[] = [];
  const servers: http.Server[] = [];
  const tempDirs: string[] = [];

  function makeStore(dbPath = ':memory:'): ControlCenterStore {
    const s = new ControlCenterStore(dbPath);
    stores.push(s);
    return s;
  }

  function makeTempDir(): string {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'wazir-hardening-'));
    tempDirs.push(dir);
    return dir;
  }

  afterEach(async () => {
    for (const s of stores.splice(0)) {
      try { s.close(); } catch {}
    }
    for (const srv of servers.splice(0)) {
      await new Promise<void>((resolve) => srv.close(() => resolve()));
    }
    for (const dir of tempDirs.splice(0)) {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });

  it('fleetSecurityGuard validates SSH aliases, model names, SSRF URLs, env sanitization, and bounded tail', () => {
    expect(() => validateSshAlias('-oProxyCommand=evil')).toThrow(FleetSecurityError);
    expect(() => validateSshAlias('dgx;rm -rf /')).toThrow(FleetSecurityError);
    expect(() => validateSshAlias('unknown-host', new Set(['dgx', 'jetson']))).toThrow(FleetSecurityError);
    expect(validateSshAlias('dgx', new Set(['dgx', 'jetson']))).toBe('dgx');

    expect(() => validateModelName('../etc/passwd')).toThrow(FleetSecurityError);
    expect(() => validateModelName('model;id')).toThrow(FleetSecurityError);
    expect(validateModelName('qwen3-coder:30b')).toBe('qwen3-coder:30b');

    expect(() => validateFleetEndpointUrl('http://169.254.169.254/latest/meta-data')).toThrow(FleetSecurityError);
    expect(() => validateFleetEndpointUrl('file:///etc/passwd')).toThrow(FleetSecurityError);
    expect(() => validateFleetEndpointUrl('https://evil.example.com/v1', { allowExternalRegistry: true })).toThrow(FleetSecurityError);
    expect(validateFleetEndpointUrl('https://api.github.com/repos/ollama/ollama/releases/latest', { allowExternalRegistry: true }).hostname).toBe('api.github.com');

    const env = sanitizeChildEnv({ PATH: '/usr/bin', WAZIR_API_TOKEN: 'secret', MY_SECRET: '123', HOME: '/tmp' });
    expect(env.PATH).toBe('/usr/bin');
    expect(env.WAZIR_API_TOKEN).toBeUndefined();
    expect(env.MY_SECRET).toBeUndefined();

    const dir = makeTempDir();
    const logFile = path.join(dir, 'big.log');
    fs.writeFileSync(logFile, 'line1\nline2\nline3\nline4\nline5\n');
    expect(readBoundedTail(logFile, 1024, 2)).toBe('line4\nline5\n'.trimEnd());
  });

  it('ControlCenterStore rejects SQL injection in updateRun and persists optimization lifecycle across restarts', () => {
    const dir = makeTempDir();
    const dbPath = path.join(dir, 'cc.sqlite');
    const store1 = makeStore(dbPath);
    const now = new Date().toISOString();
    store1.createRun({
      id: 'r1',
      correlation_id: 'c1',
      project_id: 'p1',
      objective: 'test',
      authority: 'op',
      pattern: 'coding',
      status: 'running',
      created_at: now,
      updated_at: now,
    });
    expect(() => store1.updateRun('r1', { ['status = "hacked" --' as any]: 'x' })).toThrow();

    const svc1 = new OptimizationActionsService({ store: store1 });
    svc1.setLifecycle('cause-compile_or_type_error', 'approved', { pattern: 'fan_out_fan_in' });
    store1.close();

    const store2 = makeStore(dbPath);
    const svc2 = new OptimizationActionsService({ store: store2 });
    const loaded = svc2.getLifecycle('cause-compile_or_type_error');
    expect(loaded?.state).toBe('approved');
    expect((loaded?.workflow as any)?.pattern).toBe('fan_out_fan_in');
  });

  it('FleetLogCollectorService parses Ollama GIN/slog/timing logs, redacts secrets, and collects local + remote SSH logs', async () => {
    const raw = [
      '[GIN] 2026/12/03 - 23:56:52 | 500 |  24.79ms |       127.0.0.1 | POST     "/api/chat"',
      'time=2026-12-03T23:57:00Z level=ERROR source=runner.go:123 msg="llama runner process has terminated: CUDA out of memory" model="qwen3-coder:30b" token=sk-1234567890abcdef1234567890',
      'slot print_timing:        eval time =      15.76 ms /     4 tokens (    3.94 ms per token,   253.84 tokens per second)',
    ].join('\n');

    const parsed = parseLlmLogLines(raw, {
      machineId: 'dgx',
      runtime: 'ollama',
      sourcePath: '/var/log/ollama.log',
      sourceKind: 'remote_ssh',
    });
    expect(parsed).toHaveLength(3);
    expect(parsed[0]?.http_status).toBe(500);
    expect(parsed[0]?.level).toBe('error');
    expect(parsed[1]?.category).toBe('gpu_oom');
    expect(parsed[1]?.model_id).toBe('qwen3-coder:30b');
    expect(parsed[1]?.message).not.toContain('sk-1234567890abcdef');
    expect(parsed[2]?.tps).toBe(253.84);

    const dir = makeTempDir();
    const localLog = path.join(dir, 'local-ollama.log');
    fs.writeFileSync(localLog, '[GIN] 2026/12/03 - 23:56:52 | 200 |  10.0ms | 127.0.0.1 | GET "/api/tags"\n');

    const store = makeStore();
    const identity = new CanonicalIdentityService(store);
    const collector = new FleetLogCollectorService(store, identity, {
      homeDir: dir,
      extraLogPaths: [localLog],
      sshConfigAliases: new Set(['dgx', 'jetson']),
      executor: async (spec) => {
        const alias = spec.args[spec.args.length - 2];
        if (alias === 'dgx') {
          return {
            stdout: '===WAZIR_LOG:ollama:/var/log/ollama.log===\ntime=2026-12-03T23:58:00Z level=ERROR msg="CUDA out of memory"\n',
            stderr: '',
            exitCode: 0,
            timedOut: false,
          };
        }
        return { stdout: '', stderr: 'Connection timed out', exitCode: 255, timedOut: false };
      },
    });

    const result = await collector.collectLogs({ includeRemote: true });
    expect(result.ingestedCount).toBeGreaterThanOrEqual(2);
    expect(result.stats.byLevel.error).toBeGreaterThanOrEqual(1);
    const queried = collector.queryLogs({ level: 'error' });
    expect(queried.logs.length).toBeGreaterThanOrEqual(1);
  });

  it('FleetCurrencyService & FleetDiscoveryService detect outdated Ollama server, superseded models, and fit-checked suggestions', async () => {
    const server = http.createServer((req, res) => {
      if (req.url === '/api/version') {
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ version: '0.6.2' }));
        return;
      }
      if (req.url === '/api/tags') {
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({
          models: [
            { name: 'qwen2.5-coder:7b', digest: 'old-digest', size: 4_000_000_000, modified_at: new Date().toISOString() },
          ],
        }));
        return;
      }
      res.writeHead(404);
      res.end();
    });
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    servers.push(server);
    const port = (server.address() as AddressInfo).port;

    const store = makeStore();
    const now = new Date().toISOString();
    store.upsertMachine({
      id: 'm5pro',
      name: 'm5pro',
      platform: 'darwin',
      arch: 'arm64',
      status: 'online',
      address: '127.0.0.1',
      ram_gb: 24,
      source: 'test',
      last_seen_at: now,
      metadata_json: '{}',
    });
    store.upsertEndpoint({
      id: 'ep-local',
      machine_id: 'm5pro',
      runtime: 'ollama',
      url: `http://127.0.0.1:${port}/v1`,
      port,
      protocol: 'http',
      auth_required: 0,
      health_level: 'service_responding',
      reachability_ok: 1,
      service_ok: 1,
      model_available: 1,
      inference_ok: 1,
      workload_ok: 1,
      last_checked_at: now,
    });

    const discovery = new FleetDiscoveryService(store);
    const epTest = await discovery.testEndpoint('ep-local');
    expect(epTest.models?.some((m) => m.model_id === 'qwen2.5-coder:7b')).toBe(true);

    expect(compareSemver('0.6.2', '0.13.5')).toBe(-1);

    const identity = new CanonicalIdentityService(store);
    const currencySvc = new FleetCurrencyService(store, identity, {
      latestVersionsOverride: { ollama: '0.13.5' },
    });
    const report = await currencySvc.checkFleetCurrency({ machineId: 'm5pro', online: false });
    expect(report.summary.outdatedServers).toBe(1);
    expect(report.servers[0]?.status).toBe('outdated');
    expect(report.models.some((m) => m.modelName === 'qwen2.5-coder:7b' && m.status === 'superseded')).toBe(true);
    expect(report.suggestions.length).toBeGreaterThan(0);
  });

  it('RemoteModelManagerService handles pull, protected remove 409, atomic upgrade rollback safety, and dry-run server upgrade', async () => {
    let installed = new Set(['qwen2.5-coder:7b', 'lfm3:1.7b-q8_0']);
    let failPull = false;

    const server = http.createServer(async (req, res) => {
      const chunks: Buffer[] = [];
      for await (const c of req) chunks.push(c as Buffer);
      const bodyStr = Buffer.concat(chunks).toString('utf8');

      if (req.url === '/api/tags' && req.method === 'GET') {
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ models: [...installed].map((name) => ({ name })) }));
        return;
      }
      if (req.url === '/api/pull' && req.method === 'POST') {
        const parsed = JSON.parse(bodyStr) as { name: string };
        if (failPull) {
          res.writeHead(500);
          res.end('pull failed');
          return;
        }
        installed.add(parsed.name);
        res.writeHead(200, { 'Content-Type': 'application/x-ndjson' });
        res.end(JSON.stringify({ status: 'pulling manifest' }) + '\n' + JSON.stringify({ status: 'success', completed: 100, total: 100 }) + '\n');
        return;
      }
      if (req.url === '/api/delete' && req.method === 'DELETE') {
        const parsed = JSON.parse(bodyStr) as { name: string };
        installed.delete(parsed.name);
        res.writeHead(200);
        res.end('{}');
        return;
      }
      res.writeHead(404);
      res.end();
    });
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    servers.push(server);
    const port = (server.address() as AddressInfo).port;

    const store = makeStore();
    const now = new Date().toISOString();
    store.upsertMachine({
      id: 'm5pro',
      name: 'm5pro',
      platform: 'darwin',
      arch: 'arm64',
      status: 'online',
      address: '127.0.0.1',
      ram_gb: 24,
      source: 'test',
      last_seen_at: now,
      metadata_json: '{}',
    });
    store.upsertEndpoint({
      id: 'ep-local',
      machine_id: 'm5pro',
      runtime: 'ollama',
      url: `http://127.0.0.1:${port}`,
      port,
      protocol: 'http',
      auth_required: 0,
      health_level: 'service_responding',
      reachability_ok: 1,
      service_ok: 1,
      model_available: 1,
      inference_ok: 1,
      workload_ok: 1,
      last_checked_at: now,
    });

    const identity = new CanonicalIdentityService(store);
    const mgr = new RemoteModelManagerService(store, identity);

    // Protected model check
    expect(() => mgr.startModelOperation({ action: 'remove', machineId: 'm5pro', modelName: 'lfm3:1.7b-q8_0' })).toThrow(ProtectedModelError);

    // Failed upgrade leaves old model intact
    failPull = true;
    const failedJob = mgr.startModelOperation({
      action: 'upgrade',
      machineId: 'm5pro',
      modelName: 'qwen2.5-coder:7b',
      targetModelName: 'qwen3-coder:30b',
      removeOld: true,
    });
    await new Promise((r) => setTimeout(r, 40));
    expect(mgr.getJob(failedJob.jobId)?.status).toBe('failed');
    expect(installed.has('qwen2.5-coder:7b')).toBe(true);

    // Successful atomic upgrade pulls new, verifies, and removes old
    failPull = false;
    const okJob = mgr.startModelOperation({
      action: 'upgrade',
      machineId: 'm5pro',
      modelName: 'qwen2.5-coder:7b',
      targetModelName: 'qwen3-coder:30b',
      removeOld: true,
    });
    await new Promise((r) => setTimeout(r, 40));
    expect(mgr.getJob(okJob.jobId)?.status).toBe('succeeded');
    expect(installed.has('qwen3-coder:30b')).toBe(true);
    expect(installed.has('qwen2.5-coder:7b')).toBe(false);

    // Dry-run server upgrade
    const srvDry = mgr.startServerUpgrade({ machineId: 'm5pro', runtime: 'ollama', dryRun: true });
    expect(srvDry.status).toBe('succeeded');
    expect(srvDry.dryRun).toBe(true);
    expect(store.listFleetAudit(10).length).toBeGreaterThanOrEqual(2);
  });
});
