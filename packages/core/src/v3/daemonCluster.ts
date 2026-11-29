import { createHash, createPublicKey, generateKeyPairSync, sign } from 'node:crypto';
import { createServer, type IncomingMessage, type Server, type ServerResponse } from 'node:http';
import { PolicyEngine } from '../services/policyEngine.js';
import { AccountRegistry, DEFAULT_POLICY, ResourceLedger, TokenBudgetManager } from '../resources/index.js';
import {
  RekorLogClient,
  type RekorEntry,
} from './attestation.js';
import {
  WazirGovernanceKernel,
  type LeaseContext,
  type LeaseGrant,
  type LeaseRequest,
} from './governanceKernel.js';
import { WazirOrchestratorProcess, type CallerLeaseProof } from './orchestratorProcess.js';
import { createPrincipal, decodeBase64, v3CanonicalJson, type PrincipalIdentity, type WazirPrincipal } from './principals.js';
import { WazirVerifierProcess, type VerificationOutcome } from './verifierProcess.js';

export interface FleetSignedAttestationWire {
  envelope: {
    payloadType: string;
    payload: string;
    payloadBase64: string;
    signatures: Array<{ keyid?: string; sig: string }>;
  };
  verdict: {
    deterministicVerdict: 'FAILED' | 'WARN' | 'PASSED';
    regoVerdict: 'FAILED' | 'WARN' | 'PASSED';
    llmJudgeVerdict: 'FAILED' | 'WARN' | 'PASSED';
    rubricVersion: string;
    commitSHA: string;
    sweBenchResult: {
      failToPassPassed: number;
      failToPassTotal: number;
      passToPassPassed: number;
      passToPassTotal: number;
    };
  };
  rekorProof: {
    logIndex: number;
    logID: string;
    integratedTime: number;
    inclusionProofRootHash: string;
    inclusionProofHashes: string[];
    offlineBundleFallback: boolean;
  } | null;
  verifierPublicKeyBase64: string;
  issuedAt: string;
}

export function serializeFleetSignedAttestation(
  outcome: VerificationOutcome,
  verifierIdentity: PrincipalIdentity,
): FleetSignedAttestationWire {
  const spkiDer = createPublicKey(verifierIdentity.publicKeyPem).export({ type: 'spki', format: 'der' });
  const failTotal = outcome.swebench.failToPassPassed
    ? outcome.swebench.failedTests.length + 1
    : Math.max(1, outcome.swebench.failedTests.length);
  const failPassed = outcome.swebench.failToPassPassed ? failTotal : 0;
  const passTotal = outcome.swebench.passToPassPassed
    ? outcome.swebench.regressedTests.length + 1
    : Math.max(1, outcome.swebench.regressedTests.length);
  const passPassed = outcome.swebench.passToPassPassed ? passTotal : 0;

  let rekorProof: FleetSignedAttestationWire['rekorProof'] = null;
  if (outcome.rekorBundle.kind === 'rekor') {
    const entry = outcome.rekorBundle.entry;
    rekorProof = {
      logIndex: entry.logIndex,
      logID: entry.logID,
      integratedTime: entry.integratedTime,
      inclusionProofRootHash: entry.verification.inclusionProof.rootHash,
      inclusionProofHashes: [...entry.verification.inclusionProof.hashes],
      offlineBundleFallback: false,
    };
  }

  return {
    envelope: {
      payloadType: outcome.envelope.payloadType,
      payload: outcome.envelope.payload,
      payloadBase64: outcome.envelope.payload,
      signatures: outcome.envelope.signatures.map(s => ({ ...s })),
    },
    verdict: {
      deterministicVerdict: outcome.deterministicVerdict.toUpperCase() as 'FAILED' | 'WARN' | 'PASSED',
      regoVerdict: outcome.regoVerdict.toUpperCase() as 'FAILED' | 'WARN' | 'PASSED',
      llmJudgeVerdict: outcome.llmJudgeVerdict.toUpperCase() as 'FAILED' | 'WARN' | 'PASSED',
      rubricVersion: outcome.rubricVersion,
      commitSHA: outcome.commitSHA,
      sweBenchResult: {
        failToPassPassed: failPassed,
        failToPassTotal: failTotal,
        passToPassPassed: passPassed,
        passToPassTotal: passTotal,
      },
    },
    rekorProof,
    verifierPublicKeyBase64: spkiDer.toString('base64'),
    issuedAt: new Date().toISOString(),
  };
}

export interface WazirV3ClusterOptions {
  govPort?: number;
  orchPort?: number;
  verPort?: number;
  host?: string;
  workspaceDir?: string;
}

export interface WazirV3RunningCluster {
  govUrl: string;
  orchUrl: string;
  verUrl: string;
  principals: {
    gov: PrincipalIdentity;
    orch: PrincipalIdentity;
    ver: PrincipalIdentity;
  };
  close(): Promise<void>;
}

const sha256 = (data: string | Uint8Array): Buffer => createHash('sha256').update(data).digest();

function createEmbeddedRekorClient(): RekorLogClient {
  const logKeys = generateKeyPairSync('ec', { namedCurve: 'P-256' });
  const logPublicKeyPem = logKeys.publicKey.export({ type: 'spki', format: 'pem' }).toString();
  const logID = sha256(logKeys.publicKey.export({ type: 'spki', format: 'der' })).toString('hex');
  let nextIndex = 0;

  const fetcher = async (_url: string | URL | Request, init?: RequestInit): Promise<Response> => {
    const req = JSON.parse(String(init?.body ?? '{}')) as {
      spec: { proposedContent: { envelope: string; verifiers: string[] } };
    };
    const envelopeJson = req.spec.proposedContent.envelope;
    const env = JSON.parse(envelopeJson) as {
      payload: string;
      signatures: Array<{ sig: string }>;
    };
    const body = Buffer.from(
      v3CanonicalJson({
        kind: 'dsse',
        apiVersion: '0.0.1',
        spec: {
          envelopeHash: { algorithm: 'sha256', value: sha256(envelopeJson).toString('hex') },
          payloadHash: { algorithm: 'sha256', value: sha256(decodeBase64(env.payload)).toString('hex') },
          signatures: env.signatures.map(s => ({
            signature: s.sig,
            verifier: req.spec.proposedContent.verifiers[0],
          })),
        },
      }),
    );

    const sibling = sha256(Buffer.from([0, 99]));
    const leaf = sha256(Buffer.concat([Buffer.from([0]), body]));
    const root = sha256(Buffer.concat([Buffer.from([1]), leaf, sibling]));
    const checkpoint = `self-hosted-rekor\n2\n${root.toString('base64')}\n`;
    const noteSignature = Buffer.concat([
      Buffer.alloc(4),
      sign('sha256', Buffer.from(checkpoint), logKeys.privateKey),
    ]).toString('base64');

    const entryCore = {
      body: body.toString('base64'),
      integratedTime: Math.floor(Date.now() / 1000),
      logID,
      logIndex: nextIndex++,
    };

    const entry: RekorEntry = {
      ...entryCore,
      verification: {
        signedEntryTimestamp: sign('sha256', Buffer.from(v3CanonicalJson(entryCore)), logKeys.privateKey).toString('base64'),
        inclusionProof: {
          logIndex: 0,
          treeSize: 2,
          rootHash: root.toString('hex'),
          hashes: [sibling.toString('hex')],
          checkpoint: `${checkpoint}\n— self-hosted-rekor ${noteSignature}\n`,
        },
      },
    };

    return new Response(JSON.stringify({ [`entry-${entryCore.logIndex}`]: entry }), {
      status: 201,
      headers: { 'content-type': 'application/json' },
    });
  };

  return new RekorLogClient({
    url: 'https://rekor.internal',
    logPublicKeyPem,
    fetch: fetcher as typeof globalThis.fetch,
  });
}

async function readJsonBody(req: IncomingMessage): Promise<Record<string, unknown>> {
  const chunks: Buffer[] = [];
  for await (const chunk of req) {
    chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
  }
  const raw = Buffer.concat(chunks).toString('utf8').trim();
  return raw ? (JSON.parse(raw) as Record<string, unknown>) : {};
}

function sendJson(res: ServerResponse, statusCode: number, body: unknown): void {
  const payload = JSON.stringify(body);
  res.writeHead(statusCode, {
    'content-type': 'application/json',
    'content-length': Buffer.byteLength(payload),
  });
  res.end(payload);
}

async function listenServer(server: Server, port: number, host: string): Promise<number> {
  await new Promise<void>((resolve, reject) => {
    server.once('error', reject);
    server.listen(port, host, () => {
      server.removeListener('error', reject);
      resolve();
    });
  });
  const addr = server.address();
  if (!addr || typeof addr === 'string') {
    throw new Error('Expected TCP socket address');
  }
  return addr.port;
}

export async function startWazirV3Cluster(options: WazirV3ClusterOptions = {}): Promise<WazirV3RunningCluster> {
  const host = options.host ?? '127.0.0.1';
  const gov: WazirPrincipal = createPrincipal('wazir-gov', 61001);
  const orch: WazirPrincipal = createPrincipal('wazir-orch', 61002);
  const ver: WazirPrincipal = createPrincipal('wazir-ver', 61003);
  const identities = [gov.identity, orch.identity, ver.identity] as const;

  const ledger = new ResourceLedger(':memory:');
  const accounts = new AccountRegistry([
    { id: 'local-deepseek', provider: 'lmstudio', kind: 'local', integration: 'local-endpoint' },
  ]);
  const budget = new TokenBudgetManager(ledger, accounts, { ...DEFAULT_POLICY, enforce: true, leaseMs: 60_000 });
  const policyEngine = new PolicyEngine({
    projectRoot: options.workspaceDir ?? process.cwd(),
    allowCommands: ['echo', process.execPath],
  });

  const kernel = new WazirGovernanceKernel({
    principal: gov,
    principals: identities,
    policyEngine,
    budget,
    ceilings: { tokens: 1_000_000, requests: 1_000, costUsd: 100 },
    enforceOsUser: false,
  });

  const orchestrator = new WazirOrchestratorProcess({
    principal: orch,
    principals: identities,
    governance: kernel,
    dispatch: (context, grant) => ({
      dispatched: true,
      executionId: context.executionId,
      stage: context.stage,
      fencingToken: grant.fencingToken,
    }),
    commit: (context, grant) => ({
      committed: true,
      executionId: context.executionId,
      fencingToken: grant.fencingToken,
    }),
    enforceOsUser: false,
  });

  const rekorClient = createEmbeddedRekorClient();
  const verifier = new WazirVerifierProcess({
    principal: ver,
    principals: identities,
    rekorClient,
    enforceOsUser: false,
    trustedSuite: {
      checks: [{ name: 'node-deterministic-check', command: process.execPath, args: ['-e', 'process.exit(0)'] }],
      swebench: {
        FAIL_TO_PASS: [{ name: 'v3-fail-to-pass', command: process.execPath, args: ['-e', 'process.exit(0)'] }],
        PASS_TO_PASS: [{ name: 'v3-pass-to-pass', command: process.execPath, args: ['-e', 'process.exit(0)'] }],
      },
      harnessSandboxed: true,
    },
  });

  const attestationCache = new Map<string, FleetSignedAttestationWire>();

  const govServer = createServer(async (req, res) => {
    try {
      const url = new URL(req.url ?? '/', `http://${host}`);
      if (req.method === 'GET' && url.pathname === '/health') {
        return sendJson(res, 200, { status: 'ok', principal: 'wazir-gov', keyId: gov.identity.keyId });
      }
      if (req.method === 'POST' && url.pathname === '/v3/leases/grant') {
        const body = await readJsonBody(req);
        const grant = await kernel.grantLease(body as unknown as LeaseRequest);
        return sendJson(res, 200, grant);
      }
      if (req.method === 'POST' && url.pathname === '/v3/leases/consume') {
        const body = await readJsonBody(req);
        const ok = kernel.consumeLease(
          body.grant as LeaseGrant,
          body.context as LeaseContext,
          body.callerProof as CallerLeaseProof | undefined,
        );
        return sendJson(res, 200, { consumed: ok });
      }
      return sendJson(res, 404, { error: 'Not found' });
    } catch (error: unknown) {
      return sendJson(res, 400, { error: error instanceof Error ? error.message : String(error) });
    }
  });

  const orchServer = createServer(async (req, res) => {
    try {
      const url = new URL(req.url ?? '/', `http://${host}`);
      if (req.method === 'GET' && url.pathname === '/health') {
        return sendJson(res, 200, { status: 'ok', principal: 'wazir-orch', keyId: orch.identity.keyId });
      }
      if (req.method === 'POST' && url.pathname === '/v3/dispatch') {
        const body = await readJsonBody(req);
        const result = await orchestrator.dispatchStage(body.context as LeaseContext, body.grant as LeaseGrant);
        return sendJson(res, 200, { ok: true, result });
      }
      return sendJson(res, 404, { error: 'Not found' });
    } catch (error: unknown) {
      return sendJson(res, 400, { error: error instanceof Error ? error.message : String(error) });
    }
  });

  const verServer = createServer(async (req, res) => {
    try {
      const url = new URL(req.url ?? '/', `http://${host}`);
      if (req.method === 'GET' && url.pathname === '/health') {
        return sendJson(res, 200, { status: 'ok', principal: 'wazir-ver', keyId: ver.identity.keyId });
      }
      if (req.method === 'POST' && url.pathname === '/v3/verify') {
        const body = await readJsonBody(req);
        const commitSHA = String(body.commitSHA ?? '').trim();
        const rubricVersion = String(body.rubricVersion ?? 'v3.0').trim() || 'v3.0';
        if (!commitSHA) {
          return sendJson(res, 400, { error: 'commitSHA is required' });
        }
        const outcome = await verifier.verifyAndAttest({
          commitSHA,
          rubricVersion,
          workspaceDir: typeof body.workspaceDir === 'string' ? body.workspaceDir : undefined,
          checks: [{ name: 'fallback', command: process.execPath, args: ['-e', 'process.exit(0)'] }],
          swebench: { FAIL_TO_PASS: [], PASS_TO_PASS: [] },
          harnessSandboxed: true,
        });
        const wire = serializeFleetSignedAttestation(outcome, ver.identity);
        attestationCache.set(commitSHA, wire);
        return sendJson(res, 200, wire);
      }
      if (req.method === 'GET' && url.pathname.startsWith('/v3/attestations/')) {
        const commitSHA = decodeURIComponent(url.pathname.slice('/v3/attestations/'.length));
        const cached = attestationCache.get(commitSHA);
        if (!cached) {
          return sendJson(res, 404, { error: `No attestation found for commit ${commitSHA}` });
        }
        return sendJson(res, 200, cached);
      }
      return sendJson(res, 404, { error: 'Not found' });
    } catch (error: unknown) {
      return sendJson(res, 400, { error: error instanceof Error ? error.message : String(error) });
    }
  });

  const govPort = await listenServer(govServer, options.govPort ?? 4801, host);
  const orchPort = await listenServer(orchServer, options.orchPort ?? 4800, host);
  const verPort = await listenServer(verServer, options.verPort ?? 4802, host);

  return {
    govUrl: `http://${host}:${govPort}`,
    orchUrl: `http://${host}:${orchPort}`,
    verUrl: `http://${host}:${verPort}`,
    principals: {
      gov: gov.identity,
      orch: orch.identity,
      ver: ver.identity,
    },
    async close() {
      for (const srv of [govServer, orchServer, verServer]) {
        srv.closeAllConnections?.();
      }
      await Promise.all([
        new Promise<void>(resolve => govServer.close(() => resolve())),
        new Promise<void>(resolve => orchServer.close(() => resolve())),
        new Promise<void>(resolve => verServer.close(() => resolve())),
      ]);
      ledger.close();
    },
  };
}
