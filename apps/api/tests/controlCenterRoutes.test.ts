import { describe, it, expect, afterEach } from 'vitest';
import type { AddressInfo } from 'node:net';
import type { Server } from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { MemoryStore } from '@wazir/shared';
import { createApiState, createApp } from '../src/server.js';

const OP = 'op-secret-token';

describe('Control Center Routes & Web UI Hygiene', () => {
  const servers: Server[] = [];

  afterEach(async () => {
    for (const server of servers.splice(0)) {
      server.closeAllConnections?.();
      await new Promise<void>((resolve) => server.close(() => resolve()));
    }
  });

  async function startApp() {
    const store = new MemoryStore();
    const state = await createApiState({
      store,
      auth: { operatorToken: OP, viewerToken: 'view-token', registrationToken: 'reg-token', allowUnauthenticated: false, store },
    });
    const app = createApp(state);
    const server = app.listen(0);
    await new Promise<void>((resolve) => server.once('listening', resolve));
    servers.push(server);
    const baseUrl = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
    return { baseUrl };
  }

  it('validates optimization/fix, optimization/action, reports/generate, and benchmarks/run', async () => {
    const { baseUrl } = await startApp();
    const headers = { 'Content-Type': 'application/json', Authorization: `Bearer ${OP}` };

    const badCmd = await fetch(`${baseUrl}/api/v1/control-center/optimization/fix`, {
      method: 'POST',
      headers,
      body: JSON.stringify({ id: 'cause-compile_or_type_error', command: 'echo pwned' }),
    });
    expect(badCmd.status).toBe(400);

    const badId = await fetch(`${baseUrl}/api/v1/control-center/optimization/fix`, {
      method: 'POST',
      headers,
      body: JSON.stringify({ id: 'nonexistent-cause' }),
    });
    expect(badId.status).toBe(400);

    const skipped = await fetch(`${baseUrl}/api/v1/control-center/optimization/fix`, {
      method: 'POST',
      headers,
      body: JSON.stringify({ id: 'cause-verification_gate_failure' }),
    });
    expect(skipped.status).toBe(200);
    const skippedJson = await skipped.json() as { status: string };
    expect(skippedJson.status).toBe('skipped');

    const missingJob = await fetch(`${baseUrl}/api/v1/control-center/optimization/fix/does-not-exist`, {
      headers: { Authorization: `Bearer ${OP}` },
    });
    expect(missingJob.status).toBe(404);

    const badAction = await fetch(`${baseUrl}/api/v1/control-center/optimization/action`, {
      method: 'POST',
      headers,
      body: JSON.stringify({ id: 'cause-compile_or_type_error', action: 'invalid-state' }),
    });
    expect(badAction.status).toBe(400);

    const approve = await fetch(`${baseUrl}/api/v1/control-center/optimization/action`, {
      method: 'POST',
      headers,
      body: JSON.stringify({ id: 'cause-compile_or_type_error', action: 'approved' }),
    });
    expect(approve.status).toBe(200);
    const approveJson = await approve.json() as { lifecycleState: string; workflow?: { nodes?: unknown[] } };
    expect(approveJson.lifecycleState).toBe('approved');
    expect(approveJson.workflow?.nodes?.length).toBeGreaterThan(0);

    const badReport = await fetch(`${baseUrl}/api/v1/control-center/reports/generate`, {
      method: 'POST',
      headers,
      body: JSON.stringify({ format: 'xml' }),
    });
    expect(badReport.status).toBe(400);

    const badBench = await fetch(`${baseUrl}/api/v1/control-center/benchmarks/run`, {
      method: 'POST',
      headers,
      body: JSON.stringify({ endpointUrl: 'ftp://invalid', modelId: '' }),
    });
    expect(badBench.status).toBe(400);

    const logsResp = await fetch(`${baseUrl}/api/v1/control-center/fleet/logs`, {
      headers: { Authorization: `Bearer ${OP}` },
    });
    expect(logsResp.status).toBe(200);

    const collectResp = await fetch(`${baseUrl}/api/v1/control-center/fleet/logs/collect`, {
      method: 'POST',
      headers,
      body: JSON.stringify({ includeRemote: false, syncLedgers: false }),
    });
    expect(collectResp.status).toBe(200);

    const currencyResp = await fetch(`${baseUrl}/api/v1/control-center/fleet/currency`, {
      headers: { Authorization: `Bearer ${OP}` },
    });
    expect(currencyResp.status).toBe(200);

    const suggestResp = await fetch(`${baseUrl}/api/v1/control-center/fleet/models/suggestions`, {
      headers: { Authorization: `Bearer ${OP}` },
    });
    expect(suggestResp.status).toBe(200);

    const badManage = await fetch(`${baseUrl}/api/v1/control-center/fleet/models/manage`, {
      method: 'POST',
      headers,
      body: JSON.stringify({ action: 'pull', machineId: 'm5pro', modelName: '../bad' }),
    });
    expect(badManage.status).toBe(400);

    const srvDry = await fetch(`${baseUrl}/api/v1/control-center/fleet/server/upgrade`, {
      method: 'POST',
      headers,
      body: JSON.stringify({ machineId: 'm5pro', runtime: 'ollama', dryRun: true }),
    });
    expect(srvDry.status).toBe(200);

    const opsResp = await fetch(`${baseUrl}/api/v1/control-center/fleet/operations`, {
      headers: { Authorization: `Bearer ${OP}` },
    });
    expect(opsResp.status).toBe(200);

    const auditResp = await fetch(`${baseUrl}/api/v1/control-center/audit`, {
      headers: { Authorization: `Bearer ${OP}` },
    });
    expect(auditResp.status).toBe(200);
  });

  it('Control Center web UI JS modules have valid syntax and no inline onclick handlers', () => {
    const dir = path.resolve(process.cwd(), 'apps/web/public/control-center');
    const files = fs.readdirSync(dir).filter((f) => f.endsWith('.js'));
    expect(files.length).toBeGreaterThan(0);
    const activeModules = new Set([
      'app.js',
      'orchestrator-export.js',
      'views-fleet-ops.js',
      'views-observatories.js',
      'views-operations.js',
      'views-studio.js',
      'viz-charts.js',
      'viz-sankey.js',
      'viz-universe.js',
    ]);
    for (const f of files) {
      const full = path.join(dir, f);
      execFileSync(process.execPath, ['--check', full]);
      if (activeModules.has(f)) {
        const content = fs.readFileSync(full, 'utf8');
        expect(content).not.toMatch(/\bonclick\s*=/i);
      }
    }
  });
});
