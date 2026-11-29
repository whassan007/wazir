import { afterEach, describe, expect, it } from 'vitest';
import { mkdtempSync, rmSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  AcpHarnessDriver,
  SubprocessAcpTransport,
  WazirGovernanceKernel,
  createPrincipal,
  startWazirV3Cluster,
  type LeaseRequest,
} from '../../packages/core/src/v3/index.js';
import { PolicyEngine } from '../../packages/core/src/services/policyEngine.js';
import { AccountRegistry, DEFAULT_POLICY, ResourceLedger, TokenBudgetManager } from '../../packages/core/src/resources/index.js';
import { probeNvidiaFleetEndpoints } from '../../integrations/nvidia/nvidiaStackAdapter.js';

const tempDirs: string[] = [];
const ledgers: ResourceLedger[] = [];

function makeTempDir(prefix = 'wazir-v3-cluster-'): string {
  const dir = mkdtempSync(path.join(os.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

afterEach(() => {
  for (const ledger of ledgers.splice(0)) ledger.close();
  for (const dir of tempDirs.splice(0)) rmSync(dir, { recursive: true, force: true });
});

describe('Wazir V3 Daemon Cluster, Subprocess ACP, and NVIDIA Fleet Probe', () => {
  it('starts the 3-daemon HTTP cluster, serves /health, grants/dispatches leases, and attests commits', async () => {
    const cluster = await startWazirV3Cluster({ govPort: 0, orchPort: 0, verPort: 0 });
    try {
      for (const [url, expectedPrincipal] of [
        [cluster.govUrl, 'wazir-gov'],
        [cluster.orchUrl, 'wazir-orch'],
        [cluster.verUrl, 'wazir-ver'],
      ] as const) {
        const res = await fetch(`${url}/health`);
        expect(res.status).toBe(200);
        const json = (await res.json()) as { status: string; principal: string };
        expect(json.status).toBe('ok');
        expect(json.principal).toBe(expectedPrincipal);
      }

      const verifyRes = await fetch(`${cluster.verUrl}/v3/verify`, {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ commitSHA: 'deadbeef1234', rubricVersion: 'v3.0' }),
      });
      expect(verifyRes.status).toBe(200);
      const wire = (await verifyRes.json()) as {
        envelope: { payloadType: string; payload: string; payloadBase64: string; signatures: Array<{ keyid?: string; sig: string }> };
        verdict: { commitSHA: string; rubricVersion: string; deterministicVerdict: string; regoVerdict: string; llmJudgeVerdict: string };
        rekorProof: { logIndex: number; offlineBundleFallback: boolean } | null;
        verifierPublicKeyBase64: string;
      };
      expect(wire.verdict.commitSHA).toBe('deadbeef1234');
      expect(wire.verdict.deterministicVerdict).toBe('PASSED');
      expect(wire.rekorProof?.offlineBundleFallback).toBe(false);
      expect(wire.verifierPublicKeyBase64.length).toBeGreaterThan(32);

      const fetchRes = await fetch(`${cluster.verUrl}/v3/attestations/deadbeef1234`);
      expect(fetchRes.status).toBe(200);
    } finally {
      await cluster.close();
    }
  });

  it('runs SubprocessAcpTransport inside an isolated worktree under a governance lease', async () => {
    const root = makeTempDir('wazir-acp-subproc-');
    const gov = createPrincipal('wazir-gov', 61001);
    const orch = createPrincipal('wazir-orch', 61002);
    const ver = createPrincipal('wazir-ver', 61003);
    const ledger = new ResourceLedger(path.join(root, 'ledger.sqlite'));
    ledgers.push(ledger);

    const budget = new TokenBudgetManager(
      ledger,
      new AccountRegistry([{ id: 'local', provider: 'lmstudio', kind: 'local', integration: 'local-endpoint' }]),
      { ...DEFAULT_POLICY, enforce: true, leaseMs: 30_000 },
    );
    const kernel = new WazirGovernanceKernel({
      principal: gov,
      principals: [gov.identity, orch.identity, ver.identity],
      policyEngine: new PolicyEngine({ projectRoot: root, allowCommands: ['echo'] }),
      budget,
      ceilings: { tokens: 10_000, requests: 10, costUsd: 5 },
      enforceOsUser: false,
      requireCallerProof: true,
    });

    const script = [
      "let d='';",
      "process.stdin.on('data',c=>d+=c);",
      "process.stdin.on('end',()=>{const p=JSON.parse(d);process.stdout.write(JSON.stringify({type:'message',path:'src/app.ts',payload:{echo:p.prompt,sandbox:process.env.WAZIR_UNTRUSTED_HARNESS}})+'\\n');});",
    ].join('');

    const driver = new AcpHarnessDriver({
      worktreeRoot: root,
      governor: gov.identity,
      orchestrator: orch.identity,
      orchestratorPrincipal: orch,
      governance: kernel,
      transport: new SubprocessAcpTransport({ command: process.execPath, args: ['-e', script] }),
    });

    const req: LeaseRequest = {
      executionId: 'exec-subproc-1',
      stage: 'implement',
      operation: 'dispatch',
      action: { tool: 'shell', input: { command: 'echo ok', prompt: 'hello-acp' }, executionId: 'exec-subproc-1' },
      ttlMs: 10_000,
      budget: { accountId: 'local', modelId: 'qwen3', workload: 'routine', estimatedInputTokens: 10, estimatedOutputTokens: 10, requests: 1 },
    };
    const grant = await kernel.grantLease(req);
    const res = await driver.runPrompt({ context: req, grant, prompt: 'hello-acp' });
    expect(res.trusted).toBe(false);
    expect(res.events).toHaveLength(1);
    expect(res.events[0].payload.echo).toBe('hello-acp');
    expect(res.events[0].payload.sandbox).toBe('1');
  });

  it('probes NVIDIA fleet endpoints and falls back to gemini_fallback when offline', async () => {
    const offline = await probeNvidiaFleetEndpoints(
      [{ nodeId: 'dgx-spark', url: 'http://127.0.0.1:1/health' }],
      {
        fetch: async () => {
          throw new Error('ECONNREFUSED');
        },
      },
    );
    expect(offline.recommendedExecutor).toBe('gemini_fallback');
    expect(offline.nodes[0].online).toBe(false);

    const online = await probeNvidiaFleetEndpoints(
      [{ nodeId: 'dgx-spark', url: 'http://dgx.local:11434/api/tags' }],
      {
        fetch: async () => new Response('{"models":[]}', { status: 200 }),
      },
    );
    expect(online.recommendedExecutor).toBe('nvidia_fleet');
    expect(online.nodes[0].online).toBe(true);
  });
});
