#!/usr/bin/env node
import { createHash, createPrivateKey, createPublicKey } from 'node:crypto';
import { execFileSync as spawnExecFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createServer, type IncomingMessage, type ServerResponse } from 'node:http';
import { userInfo } from 'node:os';
import path from 'node:path';
import {
  AcpHarnessDriver,
  RekorLogClient,
  SubprocessAcpTransport,
  WazirGovernanceKernel,
  WazirPrincipal,
  WazirVerifierProcess,
  assertAllowedBindHost,
  assertNoCallerRubricFields,
  assertValidCommitSha,
  authenticateDaemonRequest,
  evaluateReleaseGate,
  signPrincipalHttpRequest,
  type PrincipalIdentity,
  type WazirPrincipalId,
  type LeaseContext,
  type LeaseGrant,
  type LeaseRequest,
  type ProjectRubric,
  type SignedProjectRubric,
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
const host = assertAllowedBindHost(argValue('--host', '127.0.0.1'));
const govUrl = argValue('--gov-url', 'http://127.0.0.1:4801');
const verUrl = argValue('--ver-url', 'http://127.0.0.1:4802');
const rekorUrl = argValue('--rekor-url', 'http://127.0.0.1:3100');
const rekorPubFile = argValue('--rekor-pub-file', '/etc/wazir/keys/pub/rekor.pub.pem');
const ledgerPath = argValue('--ledger', '/var/lib/wazir-gov/ledger.db');
const rubricsFile = argValue('--rubrics-file', '/var/lib/wazir-gov/rubrics.json');
const operatorTokenFile = argValue('--operator-token-file', '/etc/wazir/operator.token');
const workspaceRoot = argValue('--workspace', '/var/lib/wazir-ver/repos/lorecraft');
const remoteWorkspaceRoot = argValue('--remote-workspace', '/home/wael/lorecraft-workspace');
const remoteHarnessHost = argValue('--remote-harness-host', '100.113.62.112');
const remoteHarnessUser = argValue('--remote-harness-user', 'wael');
const remoteQwenBin = argValue('--remote-qwen-bin', `/home/${remoteHarnessUser}/.local/bin/qwen`);
const remoteModel = argValue('--remote-model', 'qwen3-coder:30b');
const remoteOpenAiBaseUrl = argValue('--remote-openai-base-url', 'http://127.0.0.1:11434/v1');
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

const operatorToken = process.env.WAZIR_OPERATOR_TOKEN
  ?? (existsSync(operatorTokenFile) ? readFileSync(operatorTokenFile, 'utf8').trim() : '');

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

async function readRawBody(req: IncomingMessage): Promise<string> {
  const chunks: Buffer[] = [];
  for await (const c of req) chunks.push(Buffer.isBuffer(c) ? c : Buffer.from(c));
  return Buffer.concat(chunks).toString('utf8');
}

function parseJson(raw: string): Record<string, unknown> {
  const trimmed = raw.trim();
  return trimmed ? (JSON.parse(trimmed) as Record<string, unknown>) : {};
}

function sendJson(res: ServerResponse, status: number, body: unknown): void {
  const json = JSON.stringify(body);
  res.writeHead(status, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(json) });
  res.end(json);
}

async function signedFetch(targetUrl: string, method: string, bodyObj?: unknown): Promise<Response> {
  const u = new URL(targetUrl);
  const pathWithQuery = `${u.pathname}${u.search}`;
  const rawBody = bodyObj === undefined ? '' : JSON.stringify(bodyObj);
  const authHeaders = signPrincipalHttpRequest(principal, method, pathWithQuery, rawBody);
  return fetch(targetUrl, {
    method,
    headers: {
      ...authHeaders,
      ...(bodyObj !== undefined ? { 'content-type': 'application/json' } : {}),
    },
    ...(bodyObj !== undefined ? { body: rawBody } : {}),
  });
}

async function loadRekorClient(): Promise<RekorLogClient> {
  if (existsSync(rekorPubFile)) {
    return new RekorLogClient({ url: rekorUrl, logPublicKeyPem: readFileSync(rekorPubFile, 'utf8') });
  }
  const health = await (await fetch(`${rekorUrl}/health`)).json() as { logPublicKeyPem: string };
  return new RekorLogClient({ url: rekorUrl, logPublicKeyPem: health.logPublicKeyPem });
}

let handler: (req: IncomingMessage, res: ServerResponse) => Promise<void> | void;

if (role === 'wazir-gov') {
  mkdirSync(path.dirname(ledgerPath), { recursive: true, mode: 0o700 });
  const ledger = new ResourceLedger(ledgerPath);
  const budget = new TokenBudgetManager(
    ledger,
    new AccountRegistry([
      { id: 'dgx-harness', provider: 'ollama', kind: 'local', integration: 'local-endpoint' },
    ]),
    { ...DEFAULT_POLICY, enforce: true, leaseMs: 180_000 },
  );
  const initialRubrics: ProjectRubric[] = existsSync(rubricsFile)
    ? (JSON.parse(readFileSync(rubricsFile, 'utf8')) as ProjectRubric[])
    : [];
  const rekorClient = await loadRekorClient();
  const kernel = new WazirGovernanceKernel({
    principal,
    principals,
    policyEngine: new PolicyEngine({ projectRoot: workspaceRoot, allowCommands: ['node', 'ssh'] }),
    budget,
    ceilings: { tokens: 10_000_000, requests: 10_000, costUsd: 1000 },
    rekorClient,
    initialRubrics,
    enforceOsUser,
    requireCallerProof: true,
  });

  handler = async (req, res) => {
    const rawBody = await readRawBody(req);
    const url = new URL(req.url ?? '/', `http://${host}:${port}`);
    const pathWithQuery = `${url.pathname}${url.search}`;
    try {
      if (req.method === 'GET' && url.pathname === '/health') {
        authenticateDaemonRequest({
          method: req.method, pathWithQuery, rawBody, headers: req.headers, principals,
          allowedPrincipals: ['wazir-gov', 'wazir-orch', 'wazir-ver'],
          allowOperatorToken: true, operatorToken,
        });
        return sendJson(res, 200, { status: 'ok', principal: role, osUser: userInfo().username, uid, pid: process.pid, keyId: principal.identity.keyId });
      }
      if (req.method === 'POST' && url.pathname === '/v3/leases/grant') {
        authenticateDaemonRequest({
          method: req.method, pathWithQuery, rawBody, headers: req.headers, principals,
          allowedPrincipals: ['wazir-orch'],
        });
        const body = parseJson(rawBody);
        const grant = await kernel.grantLease(body as unknown as LeaseRequest);
        return sendJson(res, 200, grant);
      }
      if (req.method === 'POST' && url.pathname === '/v3/leases/consume') {
        authenticateDaemonRequest({
          method: req.method, pathWithQuery, rawBody, headers: req.headers, principals,
          allowedPrincipals: ['wazir-orch'],
        });
        const body = parseJson(rawBody);
        const ok = kernel.consumeLease(body.grant as LeaseGrant, body.context as LeaseContext, body.callerProof as CallerLeaseProof | undefined);
        return sendJson(res, 200, { consumed: ok });
      }
      if (req.method === 'GET' && url.pathname.startsWith('/v3/rubrics/')) {
        authenticateDaemonRequest({
          method: req.method, pathWithQuery, rawBody, headers: req.headers, principals,
          allowedPrincipals: ['wazir-ver', 'wazir-orch', 'wazir-gov'],
          allowOperatorToken: true, operatorToken,
        });
        const projectId = decodeURIComponent(url.pathname.slice('/v3/rubrics/'.length)) || 'lorecraft';
        return sendJson(res, 200, kernel.getProjectRubric(projectId));
      }
      if (req.method === 'POST' && url.pathname === '/v3/rubrics') {
        authenticateDaemonRequest({
          method: req.method, pathWithQuery, rawBody, headers: req.headers, principals,
          allowedPrincipals: ['wazir-gov'],
        });
        const body = parseJson(rawBody);
        const updated = kernel.updateProjectRubric(
          body.rubric as ProjectRubric,
          body.changeControl as { ticketId: string; signature: string; callerSource?: string },
        );
        return sendJson(res, 200, updated);
      }
      if (req.method === 'POST' && url.pathname === '/v3/ledger/verdict') {
        authenticateDaemonRequest({
          method: req.method, pathWithQuery, rawBody, headers: req.headers, principals,
          allowedPrincipals: ['wazir-ver'],
        });
        const body = parseJson(rawBody);
        const event = kernel.recordVerdictAttestation(body as Parameters<WazirGovernanceKernel['recordVerdictAttestation']>[0]);
        return sendJson(res, 200, { recorded: true, event });
      }
      if (req.method === 'GET' && url.pathname === '/v3/ledger/events') {
        authenticateDaemonRequest({
          method: req.method, pathWithQuery, rawBody, headers: req.headers, principals,
          allowedPrincipals: ['wazir-gov', 'wazir-orch', 'wazir-ver'],
          allowOperatorToken: true, operatorToken,
        });
        const kind = url.searchParams.get('kind') ?? undefined;
        const limit = Number(url.searchParams.get('limit') ?? '50');
        return sendJson(res, 200, { events: ledger.events({ kind, limit }) });
      }
      return sendJson(res, 404, { error: 'Not found' });
    } catch (error: unknown) {
      const msg = error instanceof Error ? error.message : String(error);
      return sendJson(res, msg.includes('Unauthorized') ? 401 : 400, { error: msg });
    }
  };
} else if (role === 'wazir-orch') {
  const govPub = principals.find(p => p.principalId === 'wazir-gov')!;
  const governancePort = {
    async consumeLease(grant: LeaseGrant, context: LeaseContext, callerProof?: CallerLeaseProof): Promise<boolean> {
      const resp = await signedFetch(`${govUrl}/v3/leases/consume`, 'POST', { grant, context, callerProof });
      if (!resp.ok) {
        const err = await resp.json().catch(() => ({})) as { error?: string };
        throw new Error(err.error ?? `Governance consume HTTP ${resp.status}`);
      }
      const data = await resp.json() as { consumed: boolean };
      return data.consumed === true;
    },
  };

  const activeRemoteCancel = new Map<string, () => Promise<void>>();
  const commitBundles = new Map<string, Buffer>();

  handler = async (req, res) => {
    const rawBody = await readRawBody(req);
    const url = new URL(req.url ?? '/', `http://${host}:${port}`);
    const pathWithQuery = `${url.pathname}${url.search}`;
    try {
      if (req.method === 'GET' && url.pathname.startsWith('/v3/bundles/')) {
        authenticateDaemonRequest({
          method: req.method, pathWithQuery, rawBody, headers: req.headers, principals,
          allowedPrincipals: ['wazir-ver', 'wazir-orch', 'wazir-gov'],
        });
        const executionId = decodeURIComponent(url.pathname.slice('/v3/bundles/'.length));
        const bundle = commitBundles.get(executionId);
        if (!bundle) return sendJson(res, 404, { error: 'Bundle not found' });
        res.writeHead(200, { 'content-type': 'application/octet-stream', 'content-length': bundle.length });
        res.end(bundle);
        return;
      }

      authenticateDaemonRequest({
        method: req.method ?? 'GET', pathWithQuery, rawBody, headers: req.headers, principals,
        allowedPrincipals: ['wazir-orch', 'wazir-gov'],
        allowOperatorToken: true, operatorToken,
      });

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
        const body = parseJson(rawBody);
        assertNoCallerRubricFields(body, '/v3/run');
        const executionId = String(body.executionId ?? `v3-exec-${Date.now()}`);
        const projectId = String(body.projectId ?? 'lorecraft');
        const commitSHA = assertValidCommitSha(body.commitSHA);
        const prompt = String(body.prompt ?? 'Fix failing canary test in Lorecraft');
        const approvalMode = body.harnessMode === 'plan' ? 'plan' : 'yolo';
        const harnessReported = body.harnessReported as { passed?: boolean; verdict?: string } | undefined;

        const leaseReq: LeaseRequest = {
          executionId,
          stage: 'implement',
          operation: 'dispatch',
          action: { tool: 'acp_harness', input: { prompt, commitSHA, targetPath: 'tests/phoenicia/v31-canary.ts' }, executionId },
          ttlMs: 150_000,
          budget: { accountId: 'dgx-harness', modelId: remoteModel, workload: 'coding', estimatedInputTokens: 2000, estimatedOutputTokens: 1000, requests: 1 },
        };

        const grantResp = await signedFetch(`${govUrl}/v3/leases/grant`, 'POST', leaseReq);
        if (!grantResp.ok) {
          const err = await grantResp.json().catch(() => ({})) as { error?: string };
          return sendJson(res, 403, { error: err.error ?? `Lease grant failed: HTTP ${grantResp.status}` });
        }
        const grant = await grantResp.json() as LeaseGrant;

        // Reset remote DGX Spark workspace cleanly to the base commitSHA before dispatching qwen --acp
        spawnExecFileSync('ssh', [
          '-o', 'BatchMode=yes',
          `${remoteHarnessUser}@${remoteHarnessHost}`,
          `git -C ${remoteWorkspaceRoot} checkout -f --detach ${commitSHA} && git -C ${remoteWorkspaceRoot} clean -fd`,
        ], { encoding: 'utf8' });

        const qwenCmd = [
          `cd ${remoteWorkspaceRoot} &&`,
          remoteQwenBin,
          '--bare',
          '--approval-mode', approvalMode,
          '--auth-type', 'openai',
          '--openai-base-url', remoteOpenAiBaseUrl,
          '--openai-api-key', 'ollama',
          '-m', remoteModel,
          '--acp',
        ].join(' ');

        const transport = new SubprocessAcpTransport({
          command: 'ssh',
          args: ['-o', 'BatchMode=yes', `${remoteHarnessUser}@${remoteHarnessHost}`, qwenCmd],
          timeoutMs: 120_000,
          protocol: 'jsonrpc-acp',
          remoteCwd: remoteWorkspaceRoot,
        });
        const driver = new AcpHarnessDriver({
          worktreeRoot: workspaceRoot,
          governor: govPub,
          orchestrator: principal.identity,
          orchestratorPrincipal: principal,
          governance: governancePort,
          transport,
        });

        activeRemoteCancel.set(executionId, async () => {
          spawnExecFileSync('ssh', ['-o', 'BatchMode=yes', `${remoteHarnessUser}@${remoteHarnessHost}`, 'pkill -f "[q]wen.*--acp" || true']);
        });

        let acpResult;
        try {
          acpResult = await driver.runPrompt({
            context: leaseReq,
            grant,
            prompt,
            targetPath: 'tests/phoenicia/v31-canary.ts',
          });
        } finally {
          activeRemoteCancel.delete(executionId);
        }

        // Check if the real ACP harness produced changes on DGX Spark; if so, commit and bundle them for wazir-ver
        const statusOut = spawnExecFileSync('ssh', [
          '-o', 'BatchMode=yes',
          `${remoteHarnessUser}@${remoteHarnessHost}`,
          `git -C ${remoteWorkspaceRoot} status --porcelain`,
        ], { encoding: 'utf8' }).trim();

        let producedCommitSHA = commitSHA;
        let bundleUrl: string | undefined;
        if (statusOut.length > 0) {
          producedCommitSHA = spawnExecFileSync('ssh', [
            '-o', 'BatchMode=yes',
            `${remoteHarnessUser}@${remoteHarnessHost}`,
            `git -C ${remoteWorkspaceRoot} add -A && git -C ${remoteWorkspaceRoot} commit -m "acp(${executionId}): apply fix" >/dev/null && git -C ${remoteWorkspaceRoot} rev-parse HEAD`,
          ], { encoding: 'utf8' }).trim();
          const bundleBytes = spawnExecFileSync('ssh', [
            '-o', 'BatchMode=yes',
            `${remoteHarnessUser}@${remoteHarnessHost}`,
            `git -C ${remoteWorkspaceRoot} bundle create - HEAD -1`,
          ]);
          commitBundles.set(executionId, bundleBytes);
          bundleUrl = `http://${host}:${port}/v3/bundles/${encodeURIComponent(executionId)}`;
        }

        // Ask wazir-ver (:4802) to verify using the kernel-owned rubric in a fresh git worktree + bwrap
        const verifyResp = await signedFetch(`${verUrl}/v3/verify`, 'POST', {
          executionId,
          projectId,
          commitSHA: producedCommitSHA,
          ...(bundleUrl ? { bundleUrl } : {}),
          harnessReported,
        });
        const verifyData = await verifyResp.json();
        commitBundles.delete(executionId);
        return sendJson(res, verifyResp.status, { executionId, projectId, baseCommitSHA: commitSHA, producedCommitSHA, acpResult, verification: verifyData });
      }
      return sendJson(res, 404, { error: 'Not found' });
    } catch (error: unknown) {
      const msg = error instanceof Error ? error.message : String(error);
      return sendJson(res, msg.includes('Unauthorized') ? 401 : 400, { error: msg });
    }
  };
} else {
  // wazir-ver (:4802)
  let cachedRekorClient: RekorLogClient | undefined;
  const getRekorClient = async (): Promise<RekorLogClient> => {
    if (cachedRekorClient) return cachedRekorClient;
    cachedRekorClient = await loadRekorClient();
    return cachedRekorClient;
  };
  const govPub = principals.find(p => p.principalId === 'wazir-gov')!;

  handler = async (req, res) => {
    const rawBody = await readRawBody(req);
    const url = new URL(req.url ?? '/', `http://${host}:${port}`);
    const pathWithQuery = `${url.pathname}${url.search}`;
    try {
      if (req.method === 'GET' && url.pathname === '/health') {
        authenticateDaemonRequest({
          method: req.method, pathWithQuery, rawBody, headers: req.headers, principals,
          allowedPrincipals: ['wazir-gov', 'wazir-orch', 'wazir-ver'],
          allowOperatorToken: true, operatorToken,
        });
        return sendJson(res, 200, { status: 'ok', principal: role, osUser: userInfo().username, uid, pid: process.pid, keyId: principal.identity.keyId });
      }
      if (req.method === 'POST' && url.pathname === '/v3/verify') {
        authenticateDaemonRequest({
          method: req.method, pathWithQuery, rawBody, headers: req.headers, principals,
          allowedPrincipals: ['wazir-orch', 'wazir-gov'],
        });
        const body = parseJson(rawBody);
        assertNoCallerRubricFields(body, '/v3/verify');
        const executionId = String(body.executionId ?? `ver-${Date.now()}`);
        const projectId = String(body.projectId ?? 'lorecraft');
        const commitSHA = assertValidCommitSha(body.commitSHA);
        const harnessReported = body.harnessReported as { passed?: boolean } | undefined;

        const rubricResp = await signedFetch(`${govUrl}/v3/rubrics/${encodeURIComponent(projectId)}`, 'GET');
        if (!rubricResp.ok) {
          const err = await rubricResp.json().catch(() => ({})) as { error?: string };
          throw new Error(err.error ?? `Failed to fetch kernel rubric for ${projectId}`);
        }
        const signedRubric = await rubricResp.json() as SignedProjectRubric;

        // If orchestrator produced a new commit on the remote worker, fetch its git bundle into the verifier's repo
        if (typeof body.bundleUrl === 'string' && body.bundleUrl) {
          const bResp = await signedFetch(body.bundleUrl, 'GET');
          if (!bResp.ok) throw new Error(`Failed to fetch commit bundle: HTTP ${bResp.status}`);
          const bundleBuf = Buffer.from(await bResp.arrayBuffer());
          const tmpBundle = `/tmp/wazir-ver-bundle-${executionId}.bundle`;
          writeFileSync(tmpBundle, bundleBuf, { mode: 0o600 });
          try {
            spawnExecFileSync('git', ['-C', signedRubric.rubric.repoPath, 'fetch', tmpBundle, `HEAD:refs/heads/v31-verify-${executionId}`]);
          } finally {
            spawnExecFileSync('rm', ['-f', tmpBundle]);
          }
        }

        const rekorClient = await getRekorClient();
        const verifier = new WazirVerifierProcess({
          principal,
          principals,
          governor: govPub,
          rekorClient,
          rubricProvider: () => signedRubric,
          useBubblewrap: true,
          requireBubblewrap: process.platform === 'linux',
          enforceOsUser,
        });

        const outcome = await verifier.verifyAndAttest({
          commitSHA,
          projectId,
          harnessReported,
        });

        const gate = evaluateReleaseGate(outcome.rekorBundle, {
          commitSHA,
          rubricVersion: outcome.rubricVersion,
          verifierPublicKey: principal.identity,
          rekorClient,
        });

        const ledgerResp = await signedFetch(`${govUrl}/v3/ledger/verdict`, 'POST', {
          executionId,
          projectId,
          commitSHA,
          rubricVersion: outcome.rubricVersion,
          finalVerdict: outcome.finalVerdict,
          verifierKeyId: principal.identity.keyId,
          envelope: outcome.envelope,
          rekorBundle: outcome.rekorBundle,
        });
        const ledgerRecorded = await ledgerResp.json();

        return sendJson(res, 200, {
          commitSHA,
          rubricVersion: outcome.rubricVersion,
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
      const msg = error instanceof Error ? error.message : String(error);
      return sendJson(res, msg.includes('Unauthorized') ? 401 : 400, { error: msg });
    }
  };
}

const server = createServer((req, res) => {
  void handler(req, res);
});

server.listen(port, host, () => {
  console.log(JSON.stringify({ status: 'listening', role, host, osUser: userInfo().username, uid, pid: process.pid, port, keyId: principal.identity.keyId }));
});
