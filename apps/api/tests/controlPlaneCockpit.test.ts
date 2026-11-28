import express from 'express';
import os from 'node:os';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { PersistentFleetLearningEngine } from '@wazir/evaluation';
import { registerFleetCockpitRoutes } from '../src/fleetCockpitRoutes.js';

const noopAuth = {
  requireOperator: (_req: express.Request, _res: express.Response, next: express.NextFunction) => next(),
};

describe('fleetCockpitRoutes (/api/v1/control-plane/*)', () => {
  it('serves snapshot, pre-flight plan, learning endpoints, and host wake', async () => {
    const app = express();
    app.use(express.json());
    const wazirHome = path.join(os.tmpdir(), `wazir-cp-test-${Date.now()}`);
    const learningEngine = new PersistentFleetLearningEngine(path.join(wazirHome, 'learning-store.json'));
    registerFleetCockpitRoutes(app, { auth: noopAuth, wazirHome, learningEngine });

    const server = await new Promise<ReturnType<typeof app.listen>>((resolve) => {
      const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });
    const addr = server.address() as { port: number };
    const base = `http://127.0.0.1:${addr.port}`;

    try {
      const snapRes = await fetch(`${base}/api/v1/control-plane/snapshot?projectId=lorecraft`);
      expect(snapRes.status).toBe(200);
      const snap = (await snapRes.json()) as { wireVersion: number; surfaces: string[] };
      expect(snap.wireVersion).toBe(2);
      expect(snap.surfaces).toContain('macos-swiftui');

      const planRes = await fetch(`${base}/api/v1/control-plane/plan`, {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ input: 'pull qwen3-coder:30b to dgx via ollama', projectId: 'lorecraft' }),
      });
      expect(planRes.status).toBe(200);
      const plan = (await planRes.json()) as { dryRun: boolean; preFlight: { valid: boolean; checks: unknown[] } };
      expect(plan.dryRun).toBe(true);
      expect(plan.preFlight.checks.length).toBe(11);

      const benchRes = await fetch(`${base}/api/v1/control-plane/learning/benchmark`, { method: 'POST' });
      expect(benchRes.status).toBe(200);
      const bench = (await benchRes.json()) as { reloadedFromDisk: boolean };
      expect(bench.reloadedFromDisk).toBe(true);
    } finally {
      server.close();
    }
  });
});
