#!/usr/bin/env node
import { createHash, createPrivateKey, createPublicKey } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync } from 'node:fs';
import { createServer, type IncomingMessage, type ServerResponse } from 'node:http';
import { userInfo } from 'node:os';
import path from 'node:path';
import {
  AcpHarnessDriver,
  RekorLogClient,
  SubprocessAcpTransport,
  WazirGovernanceKernel,
  WazirOrchestratorProcess,
  WazirPrincipal,
  WazirVerifierProcess,
  evaluateReleaseGate,
  type PrincipalIdentity,
  type WazirPrincipalId,
  type LeaseContext,
  type LeaseGrant,
  type LeaseRequest,
  type SandboxCheckCommand,
  type SWEBenchInput,
} from '../packages/core/src/v3/index.js';
import type { CallerLeaseProof } from '../packages/core/src/v3/orchestratorProcess.js';
import { PolicyEngine } from '../packages/core/src/services/policyEngine.js';
import { AccountRegistry, DEFAULT_POLICY, ResourceLedger, TokenBudgetManager } from '../packages/core/src/resources/index.js';

function argValue(flag: string, fallback: string): string {
  const idx = process.argv.indexOf(flag);
  return idx >= 0 && process.argv[idx + 1] ? process.argv[idx + 1] : fallback;
}

const role = argValue('--role', '') as WazirPrincipalId;
const keyPath = argValue('--key', '');
const pubDir = argValue('--pub-dir', '/etc/wazir/keys/pub');
const port = Number(argValue('--port', '0'));
const host = argValue('--host', '0.0.0.0');
const govUrl = argValue('--gov-url', 'http://127.0.0.1:4801');
const verUrl = argValue('--ver-url', 'http://127.0.0.1:4802');
const rekorUrl = argValue('--rekor-url', 'http://127.0.0.1:3100');
const ledgerPath = argValue('--ledger', '/var/lib/wazir-gov/ledger.db');
const workspaceRoot = argValue('--workspace', '/tmp/lorecraft-checkout');
const remoteHarnessHost = argValue('--remote-harness-host', '100.113.62.112');
const remoteHarnessUser = argValue('--remote-harness-user', 'wael');
const enforceOsUser = !process.argv.includes('--no-enforce-os-user');

if (!['wazir-gov', 'wazir-orch', 'wazir-ver'].includes(role)) {
  console.error(`Invalid --role: ${role}`);
  process.exit(1);
}

const uid = typeof process.getuid === 'function' ? process.getuid() : -1;
if (uid <= 0) {
  console.error(`Refusing to run daemon as root (uid=${uid})`);
  process.exit(1);
}

function loadPublicIdentity(principalId: WazirPrincipalId, expectedUid: number): PrincipalIdentity {
  const short = principalId.replace('wazir-', '');
  const pubPath = path.join(pubDir, `${short}.pub.pem`);
  const publicKeyPem = readFileSync(pubPath, 'utf8');
  const pubKey = createPublicKey(publicKeyPem);
  const keyId = `sha256:${createHash('sha256').update(pubKey.export({ type: 'spki', format: 'der' })).digest('hex')}`;
  return Object.freeze({ principalId, osUser: principalId, uid: expectedUid, keyId, publicKeyPem });
}

const privateKey = createPrivateKey(readFileSync(keyPath, 'utf8'));
const principal = new WazirPrincipal(role, uid, privateKey);
if (enforceOsUser) {
  principal.assertCurrentProcess();
}

const govUid = role === 'wazir-gov' ? uid : Number(argValue('--gov-uid', '995'));
const orchUid = role === 'wazir-orch' ? uid : Number(argValue('--orch-uid', '994'));
const verUid = role === 'wazir-ver' ? uid : Number(argValue('--ver-uid', '993'));

const principals: readonly PrincipalIdentity[] = [
  role === 'wazir-gov' ? principal.identity : loadPublicIdentity('wazir-gov', govUid),
  role === 'wazir-orch' ? principal.identity : loadPublicIdentity('wazir-orch', orchUid),
  role === 'wazir-ver' ? principal.identity : loadPublicIdentity('wazir-ver', verUid),
];

async function readJson(req: IncomingMessage): Promise<Record<string, unknown>> {
  const chunks: Buffer[] = [];
  for await (const c of req) chunks.push(Buffer.isBuffer(c) ? c : Buffer.from(c));
  const raw = Buffer.concat(chunks).toString('utf8').trim();
  return raw ? (JSON.parse(raw) as Record<string, unknown>) : {};
}

function sendJson(res: ServerResponse, status: number, body: unknown): void {
  const json = JSON.stringify(body);
  res.writeHead(status, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(json) });
  res.end(json);
}

let handler: (req: IncomingMessage, res: ServerResponse) => Promise<void> | void;

if (role === 'wazir-gov') {
  mkdirSync(path.dirname(ledgerPath), { recursive: true, mode: 0o700 });
  const ledger = new ResourceLedger(ledgerPath);
  const budget = new TokenBudgetManager(
    ledger,
    new AccountRegistry([
      { id: 'dgx-harness', provider: 'lmstudio', kind: 'local', integration: 'local-endpoint' },
    ]),
    { ...DEFAULT_POLICY, enforce: true, leaseMs: 120_000 },
  );
  const kernel = new WazirGovernanceKernel({
    principal,
    principals,
    policyEngine: new PolicyEngine({ projectRoot: workspaceRoot, allowCommands: ['node', 'ssh'] }),
    budget,
    ceilings: { tokens: 10_000_000, requests: 10_000, costUsd: 1000 },
    enforceOsUser,
    requireCallerProof: true,
  });

  handler = async (req, res) => {
    try {
      const url = new URL(req.url ?? '/', `http://127.0.0.1:${port}`);
      if (req.method === 'GET' && url.pathname === '/health') {
        return sendJson(res, 200, { status: 'ok', principal: role, osUser: userInfo().username, uid, pid: process.pid, keyId: principal.identity.keyId });
      }
      if (req.method === 'POST' && url.pathname === '/v3/leases/grant') {
        const body = await readJson(req);
        const grant = await kernel.grantLease(body as unknown as LeaseRequest);
        return sendJson(res, 200, grant);
      }
      if (req.method === 'POST' && url.pathname === '/v3/leases/consume') {
        const body = await readJson(req);
        const ok = kernel.consumeLease(body.grant as LeaseGrant, body.context as LeaseContext, body.callerProof as CallerLeaseProof | undefined);
        return sendJson(res, 200, { consumed: ok });
      }
      if (req.method === 'POST' && url.pathname === '/v3/ledger/verdict') {
        const body = await readJson(req);
        const event = kernel.recordVerdictAttestation(body as Parameters<WazirGovernanceKernel['recordVerdictAttestation']>[0]);
        return sendJson(res, 200, { recorded: true, event });
      }
      if (req.method === 'GET' && url.pathname === '/v3/ledger/events') {
        const kind = url.searchParams.get('kind') ?? undefined;
        const limit = Number(url.searchParams.get('limit') ?? '50');
        return sendJson(res, 200, { events: ledger.events({ kind, limit }) });
      }
      return sendJson(res, 404, { error: 'Not found' });
    } catch (error: unknown) {
      return sendJson(res, 400, { error: error instanceof Error ? error.message : String(error) });
    }
  };
} else if (role === 'wazir-orch') {
  const govPub = principals.find(p => p.principalId === 'wazir-gov')!;
  const governancePort = {
    async consumeLease(grant: LeaseGrant, context: LeaseContext, callerProof?: CallerLeaseProof): Promise<boolean> {
      const resp = await fetch(`${govUrl}/v3/leases/consume`, {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ grant, context, callerProof }),
      });
      if (!resp.ok) {
        const err = await resp.json().catch(() => ({})) as { error?: string };
        throw new Error(err.error ?? `Governance consume HTTP ${resp.status}`);
      }
      const data = await resp.json() as { consumed: boolean };
      return data.consumed === true;
    },
  };

  const activeRemoteCancel = new Map<string, () => Promise<void>>();

  handler = async (req, res) => {
    try {
      const url = new URL(req.url ?? '/', `http://127.0.0.1:${port}`);
      if (req.method === 'GET' && url.pathname === '/health') {
        return sendJson(res, 200, { status: 'ok', principal: role, osUser: userInfo().username, uid, pid: process.pid, keyId: principal.identity.keyId });
      }
      if (req.method === 'POST' && url.pathname.startsWith('/v3/cancel/')) {
        const executionId = decodeURIComponent(url.pathname.slice('/v3/cancel/'.length));
        const cancelFn = activeRemoteCancel.get(executionId);
        if (cancelFn) await cancelFn();
        return sendJson(res, 200, { cancelled: true, executionId });
      }
      if (req.method === 'POST' && url.pathname === '/v3/run') {
        const body = await readJson(req);
        const executionId = String(body.executionId ?? `v3-exec-${Date.now()}`);
        const commitSHA = String(body.commitSHA ?? '');
        const rubricVersion = String(body.rubricVersion ?? 'v3.0');
        const prompt = String(body.prompt ?? 'Verify Lorecraft build and tests');
        const wsDir = String(body.workspaceDir ?? workspaceRoot);
        const checks = (body.checks ?? []) as SandboxCheckCommand[];
        const swebench = (body.swebench ?? { FAIL_TO_PASS: [], PASS_TO_PASS: [] }) as SWEBenchInput;
        const harnessReported = body.harnessReported as { passed?: boolean; verdict?: string } | undefined;

        const leaseReq: LeaseRequest = {
          executionId,
          stage: 'implement',
          operation: 'dispatch',
          action: { tool: 'acp_harness', input: { prompt, commitSHA, targetPath: 'tools/phoenicia/compile.mjs' }, executionId },
          ttlMs: 90_000,
          budget: { accountId: 'dgx-harness', modelId: 'qwen3-coder-next', workload: 'coding', estimatedInputTokens: 500, estimatedOutputTokens: 500, requests: 1 },
        };

        const grantResp = await fetch(`${govUrl}/v3/leases/grant`, {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify(leaseReq),
        });
        if (!grantResp.ok) {
          const err = await grantResp.json().catch(() => ({})) as { error?: string };
          return sendJson(res, 403, { error: err.error ?? `Lease grant failed: HTTP ${grantResp.status}` });
        }
        const grant = await grantResp.json() as LeaseGrant;

        // Dispatch real ACP harness subprocess over SSH to DGX Spark (separate host from Verifier on Thor)
        const sshArgs = [
          '-o', 'BatchMode=yes',
          `${remoteHarnessUser}@${remoteHarnessHost}`,
          `cd ${wsDir} && /home/${remoteHarnessUser}/.local/bin/node /home/${remoteHarnessUser}/.local/wazir/acp-harness-worker.mjs`,
        ];
        const transport = new SubprocessAcpTransport({
          command: 'ssh',
          args: sshArgs,
          timeoutMs: 60_000,
        });
        const driver = new AcpHarnessDriver({
          worktreeRoot: wsDir,
          governor: govPub,
          orchestrator: principal.identity,
          orchestratorPrincipal: principal,
          governance: governancePort,
          transport,
        });

        activeRemoteCancel.set(executionId, async () => {
          const { execFileSync } = await import('node:child_process');
          execFileSync('ssh', ['-o', 'BatchMode=yes', `${remoteHarnessUser}@${remoteHarnessHost}`, 'pkill -f "[a]cp-harness-worker.mjs" || true']);
        });

        let acpResult;
        try {
          acpResult = await driver.runPrompt({
            context: leaseReq,
            grant,
            prompt,
            targetPath: 'tools/phoenicia/compile.mjs',
          });
        } finally {
          activeRemoteCancel.delete(executionId);
        }

        // Now ask wazir-ver (:4802) to independently verify in bubblewrap & attest to Rekor
        const verifyResp = await fetch(`${verUrl}/v3/verify`, {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify({
            executionId,
            commitSHA,
            rubricVersion,
            workspaceDir: wsDir,
            checks,
            swebench,
            harnessSandboxed: true,
            harnessReported,
          }),
        });
        const verifyData = await verifyResp.json();
        return sendJson(res, verifyResp.status, { executionId, acpResult, verification: verifyData });
      }
      return sendJson(res, 404, { error: 'Not found' });
    } catch (error: unknown) {
      return sendJson(res, 500, { error: error instanceof Error ? error.message : String(error) });
    }
  };
} else {
  // wazir-ver (:4802)
  let cachedRekorClient: RekorLogClient | undefined;
  const getRekorClient = async (): Promise<RekorLogClient> => {
    if (cachedRekorClient) return cachedRekorClient;
    const health = await (await fetch(`${rekorUrl}/health`)).json() as { logPublicKeyPem: string };
    cachedRekorClient = new RekorLogClient({ url: rekorUrl, logPublicKeyPem: health.logPublicKeyPem });
    return cachedRekorClient;
  };

  handler = async (req, res) => {
    try {
      const url = new URL(req.url ?? '/', `http://127.0.0.1:${port}`);
      if (req.method === 'GET' && url.pathname === '/health') {
        return sendJson(res, 200, { status: 'ok', principal: role, osUser: userInfo().username, uid, pid: process.pid, keyId: principal.identity.keyId });
      }
      if (req.method === 'POST' && url.pathname === '/v3/verify') {
        const body = await readJson(req);
        const executionId = String(body.executionId ?? `ver-${Date.now()}`);
        const commitSHA = String(body.commitSHA ?? '');
        const rubricVersion = String(body.rubricVersion ?? 'v3.0');
        const wsDir = typeof body.workspaceDir === 'string' ? body.workspaceDir : workspaceRoot;
        const checks = (body.checks ?? []) as SandboxCheckCommand[];
        const swebench = (body.swebench ?? { FAIL_TO_PASS: [], PASS_TO_PASS: [] }) as SWEBenchInput;
        const harnessReported = body.harnessReported as { passed?: boolean } | undefined;

        const rekorClient = await getRekorClient();
        const verifier = new WazirVerifierProcess({
          principal,
          principals,
          rekorClient,
          useBubblewrap: true,
          requireBubblewrap: process.platform === 'linux',
          enforceOsUser,
        });

        const outcome = await verifier.verifyAndAttest({
          commitSHA,
          rubricVersion,
          workspaceDir: wsDir,
          checks,
          swebench,
          harnessSandboxed: true,
          harnessReported,
        });

        const gate = evaluateReleaseGate(outcome.rekorBundle, {
          commitSHA,
          rubricVersion,
          verifierPublicKey: principal.identity,
          rekorClient,
        });

        const ledgerResp = await fetch(`${govUrl}/v3/ledger/verdict`, {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify({
            executionId,
            commitSHA,
            rubricVersion,
            finalVerdict: outcome.finalVerdict,
            verifierKeyId: principal.identity.keyId,
            rekorLogIndex: outcome.rekorBundle.kind === 'rekor' ? outcome.rekorBundle.entry.logIndex : null,
            dsseSignature: outcome.envelope.signatures[0]?.sig ?? '',
          }),
        });
        const ledgerRecorded = await ledgerResp.json();

        return sendJson(res, 200, {
          commitSHA,
          rubricVersion,
          verifierKeyId: principal.identity.keyId,
          finalVerdict: outcome.finalVerdict,
          gateAllowed: gate.allowed,
          gateReasons: gate.reasons,
          sandboxChecks: outcome.sandboxChecks,
          swebench: outcome.swebench,
          envelope: outcome.envelope,
          rekorBundle: outcome.rekorBundle,
          ledgerRecorded,
        });
      }
      return sendJson(res, 404, { error: 'Not found' });
    } catch (error: unknown) {
      return sendJson(res, 400, { error: error instanceof Error ? error.message : String(error) });
    }
  };
}

const server = createServer((req, res) => {
  void handler(req, res);
});

server.listen(port, host, () => {
  console.log(JSON.stringify({ status: 'listening', role, osUser: userInfo().username, uid, pid: process.pid, port, keyId: principal.identity.keyId }));
});
