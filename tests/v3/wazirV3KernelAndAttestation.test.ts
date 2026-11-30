import { afterEach, describe, expect, it, vi } from 'vitest';
import { createHash, createPublicKey, generateKeyPairSync, sign } from 'node:crypto';
import { mkdtempSync, readFileSync, readdirSync, rmSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  assertAllowedBindHost, assertPrincipalSeparation, computeRekorConsistencyProofHashes, computeRekorMerkleRoot,
  createPrincipal, decodeBase64, dssePAE, signDSSE, signPrincipalHttpRequest, verifyDSSE,
  createVerifierStatement, signVerifierStatement, verifyVerifierStatement, v3CanonicalJson,
  verifyOperatorBearerToken, verifyPrincipalHttpRequest, verifyPrincipalSignature, verifyLeaseGrant,
  verifyRekorConsistencyProof, verifyRekorInclusionProof, RekorLogClient,
  WazirPrincipal, WazirGovernanceKernel, WazirOrchestratorProcess, IN_TOTO_PAYLOAD_TYPE,
  type DSSEEnvelope, type LeaseGrant, type LeaseRequest, type RekorOnlineBundle, type RekorInclusionProof,
} from '../../packages/core/src/v3/index.js';
import { PolicyEngine } from '../../packages/core/src/services/policyEngine.js';
import { AccountRegistry, DEFAULT_POLICY, ResourceLedger, TokenBudgetManager } from '../../packages/core/src/resources/index.js';
import { NVIDIA_STACK_POLICY, validateNvidiaStackSelection } from '../../integrations/nvidia/nvidiaStackAdapter.js';

const gov = createPrincipal('wazir-gov', 61001);
const orch = createPrincipal('wazir-orch', 61002);
const ver = createPrincipal('wazir-ver', 61003);
const identities = [gov.identity, orch.identity, ver.identity];
const tempDirs: string[] = [];
const ledgers: ResourceLedger[] = [];
const tmp = () => { const dir = mkdtempSync(path.join(os.tmpdir(), 'wazir-v3-')); tempDirs.push(dir); return dir; };
afterEach(() => { for (const ledger of ledgers.splice(0)) ledger.close(); for (const dir of tempDirs.splice(0)) rmSync(dir, { recursive: true, force: true }); });
const hash = (data: string | Uint8Array) => createHash('sha256').update(data).digest();
const statement = () => createVerifierStatement([{ name: 'artifact', digest: { sha256: hash('artifact').toString('hex') } }], { passed: true, checks: ['unit'] });
const envelope = () => signVerifierStatement(statement(), ver, { enforceOsUser: false });

describe('V3 principals and attestation', () => {
  it('separates role IDs, OS accounts, key IDs and private signing authority', () => {
    assertPrincipalSeparation(identities);
    expect(new Set(identities.map(p => p.principalId)).size).toBe(3);
    expect(new Set(identities.map(p => p.keyId)).size).toBe(3);
    const data = Buffer.from('governance');
    for (const signer of [gov, orch, ver]) {
      for (const identity of identities) expect(verifyPrincipalSignature(identity, data, signer.sign(data))).toBe(identity === signer.identity);
    }
    expect(JSON.stringify(gov)).not.toMatch(/PRIVATE KEY/);
    expect(() => assertPrincipalSeparation([gov.identity, { ...orch.identity, uid: gov.identity.uid }, ver.identity])).toThrow(/distinct/);
    expect(() => assertPrincipalSeparation([gov.identity, { ...orch.identity, keyId: gov.identity.keyId, publicKeyPem: gov.identity.publicKeyPem }, ver.identity])).toThrow(/distinct/);
    expect(() => createPrincipal('wazir-gov', 0)).toThrow(/non-root/);
    expect(() => new WazirPrincipal('wazir-gov', 61001, generateKeyPairSync('ec', { namedCurve: 'P-256' }).privateKey)).toThrow(/Ed25519/);
    expect(() => gov.assertCurrentProcess()).toThrow(/OS user/);
  });

  it('implements the published DSSE PAE vector and counts UTF-8 bytes', () => {
    expect(dssePAE('http://example.com/HelloWorld', Buffer.from('hello world')).toString()).toBe('DSSEv1 29 http://example.com/HelloWorld 11 hello world');
    expect(dssePAE('é', Buffer.from('☃')).toString()).toBe('DSSEv1 2 é 3 ☃');
    const signed = signDSSE('é', Buffer.from('☃'), ver);
    expect(verifyDSSE(signed, ver.identity, 'é')).toBe(true);
    expect(verifyDSSE({ ...signed, payloadType: 'e' }, ver.identity, 'e')).toBe(false);
    expect(verifyDSSE({ ...signed, payload: '!!!!' }, ver.identity, 'é')).toBe(false);
    expect(decodeBase64(Buffer.from([251, 255]).toString('base64url'))).toEqual(Buffer.from([251, 255]));
  });

  it('signs in-toto v1 with the V3 predicate and rejects wrong signers, payloads and schemas', () => {
    const env = envelope();
    expect(verifyVerifierStatement(env, ver.identity)).toEqual(statement());
    expect(statement()._type).toBe('https://in-toto.io/Statement/v1');
    expect(statement().predicateType).toBe('https://wazir.dev/attestation/verifier/v3');
    expect(() => signVerifierStatement(statement(), gov)).toThrow(/wazir-ver/);
    expect(() => signVerifierStatement(statement(), ver)).toThrow(/OS user/);
    expect(() => verifyVerifierStatement(env, gov.identity)).toThrow();
    expect(() => verifyVerifierStatement({ ...env, payload: Buffer.from('{}').toString('base64') }, ver.identity)).toThrow();
    const bad = signDSSE(IN_TOTO_PAYLOAD_TYPE, Buffer.from(JSON.stringify({ ...statement(), _type: 'v0' })), ver);
    expect(() => verifyVerifierStatement(bad, ver.identity)).toThrow(/Statement/);
    expect(() => createVerifierStatement([{ digest: {} }], {})).toThrow(/digest/);
    expect(() => createVerifierStatement([], {})).toThrow();
    const alias = { ...env, signatures: env.signatures.map(s => ({ ...s, keyid: gov.identity.keyId })) };
    expect(verifyDSSE(alias, ver.identity, IN_TOTO_PAYLOAD_TYPE)).toBe(false);
  });
});

const logKeys = generateKeyPairSync('ec', { namedCurve: 'P-256' });
const logPublicKeyPem = logKeys.publicKey.export({ type: 'spki', format: 'pem' }).toString();
function logged(env: DSSEEnvelope, envelopeJson = v3CanonicalJson(env)): RekorOnlineBundle {
  const body = Buffer.from(v3CanonicalJson({ kind: 'dsse', apiVersion: '0.0.1', spec: {
    envelopeHash: { algorithm: 'sha256', value: hash(envelopeJson).toString('hex') },
    payloadHash: { algorithm: 'sha256', value: hash(decodeBase64(env.payload)).toString('hex') },
    signatures: env.signatures.map(s => ({ signature: s.sig, verifier: Buffer.from(ver.identity.publicKeyPem).toString('base64') })),
  } }));
  const sibling = hash(Buffer.from([0, 42]));
  const root = hash(Buffer.concat([Buffer.from([1]), hash(Buffer.concat([Buffer.from([0]), body])), sibling]));
  const checkpoint = `self-hosted-rekor\n2\n${root.toString('base64')}\n`;
  const noteSignature = Buffer.concat([Buffer.alloc(4), sign('sha256', Buffer.from(checkpoint), logKeys.privateKey)]).toString('base64');
  const entry = { body: body.toString('base64'), integratedTime: 1_790_000_000,
    logID: hash(logKeys.publicKey.export({ type: 'spki', format: 'der' })).toString('hex'), logIndex: 0 };
  return { kind: 'rekor', envelope: env, envelopeJson, entry: { ...entry, verification: {
    signedEntryTimestamp: sign('sha256', Buffer.from(v3CanonicalJson(entry)), logKeys.privateKey).toString('base64'),
    inclusionProof: { logIndex: 0, treeSize: 2, rootHash: root.toString('hex'), hashes: [sibling.toString('hex')],
      checkpoint: `${checkpoint}\n— self-hosted-rekor ${noteSignature}\n` },
  } } };
}

describe('Rekor submission and verification', () => {
  it('posts the DSSE schema to the configured self-hosted log and verifies its signed proof', async () => {
    const fetcher = vi.fn(async (url: string | URL | Request, init?: RequestInit) => {
      expect(url).toBe('https://rekor.internal/api/v1/log/entries');
      expect(init?.method).toBe('POST');
      const request = JSON.parse(init!.body as string);
      expect(request.kind).toBe('dsse');
      expect(request.apiVersion).toBe('0.0.1');
      expect(Buffer.from(request.spec.proposedContent.verifiers[0], 'base64').toString()).toBe(ver.identity.publicKeyPem);
      const text = request.spec.proposedContent.envelope;
      return new Response(JSON.stringify({ uuid: logged(JSON.parse(text), text).entry }), { status: 201 });
    });
    const client = new RekorLogClient({ url: 'https://rekor.internal', logPublicKeyPem, fetch: fetcher });
    const bundle = await client.submit(envelope(), ver.identity);
    expect(client.verifyInclusion(bundle, ver.identity)).toBe(true);
    expect(fetcher).toHaveBeenCalledOnce();
  });

  it('rejects tampered leaves, roots, signatures, indices, checkpoints and envelope substitution', () => {
    const client = new RekorLogClient({ url: 'https://rekor.internal', logPublicKeyPem });
    const original = logged(envelope());
    const mutations: Array<(b: RekorOnlineBundle) => void> = [
      b => { b.entry.body = Buffer.from('{}').toString('base64'); },
      b => { b.entry.verification.inclusionProof.rootHash = '0'.repeat(64); },
      b => { b.entry.verification.inclusionProof.hashes[0] = '1'.repeat(64); },
      b => { b.entry.verification.signedEntryTimestamp = Buffer.alloc(64).toString('base64'); },
      b => { b.entry.verification.inclusionProof.checkpoint = b.entry.verification.inclusionProof.checkpoint.replace('self-hosted-rekor', 'attacker'); },
      b => { b.entry.logIndex = 1; },
      b => { b.entry.verification.inclusionProof.treeSize = 3; },
      b => { b.entry.logID = '0'.repeat(64); },
      b => { b.envelope = signVerifierStatement(createVerifierStatement(statement().subject, { passed: false }), ver, { enforceOsUser: false }); },
    ];
    for (const mutate of mutations) {
      const bundle = structuredClone(original); mutate(bundle);
      expect(client.verifyInclusion(bundle, ver.identity)).toBe(false);
    }
    const wrongKey = createPublicKey(gov.identity.publicKeyPem).export({ type: 'spki', format: 'pem' }).toString();
    expect(new RekorLogClient({ url: 'https://rekor.internal', logPublicKeyPem: wrongKey }).verifyInclusion(original, ver.identity)).toBe(false);
  });

  it('checks RFC 6962 paths for every leaf of balanced and unbalanced trees', () => {
    const leaf = (b: Buffer) => hash(Buffer.concat([Buffer.from([0]), b]));
    const root = (items: Buffer[]): Buffer => {
      if (items.length === 1) return leaf(items[0]);
      const split = 2 ** Math.floor(Math.log2(items.length - 1));
      return hash(Buffer.concat([Buffer.from([1]), root(items.slice(0, split)), root(items.slice(split))]));
    };
    const audit = (items: Buffer[], index: number): string[] => {
      if (items.length === 1) return [];
      const split = 2 ** Math.floor(Math.log2(items.length - 1));
      return index < split ? [...audit(items.slice(0, split), index), root(items.slice(split)).toString('hex')]
        : [...audit(items.slice(split), index - split), root(items.slice(0, split)).toString('hex')];
    };
    for (let size = 1; size <= 17; size++) {
      const items = Array.from({ length: size }, (_, i) => Buffer.from(String(i)));
      for (let i = 0; i < size; i++) {
        const proof: RekorInclusionProof = { logIndex: i, treeSize: size, hashes: audit(items, i), rootHash: root(items).toString('hex'), checkpoint: '' };
        expect(verifyRekorInclusionProof(items[i], proof)).toBe(true);
        expect(verifyRekorInclusionProof(items[i], { ...proof, hashes: [...proof.hashes, '0'.repeat(64)] })).toBe(false);
        expect(verifyRekorInclusionProof(items[i], { ...proof, logIndex: size })).toBe(false);
      }
    }
  });

  it('persists offline bundle evidence without claiming log inclusion', async () => {
    const directory = tmp();
    const fetcher = vi.fn();
    const client = new RekorLogClient({ offline: true, offlineDirectory: directory, fetch: fetcher });
    const bundle = await client.submit(envelope(), ver.identity);
    expect(bundle.kind).toBe('offline');
    if (bundle.kind !== 'offline') throw new Error('Expected offline');
    expect(client.verifyOfflineBundle(bundle, ver.identity)).toBe(true);
    expect(client.verifyInclusion(bundle, ver.identity)).toBe(false);
    expect(JSON.parse(readFileSync(path.join(directory, readdirSync(directory)[0]), 'utf8'))).toEqual(bundle);
    expect(client.verifyOfflineBundle({ ...bundle, envelopeSha256: '0'.repeat(64) }, ver.identity)).toBe(false);
    expect(fetcher).not.toHaveBeenCalled();
  });

  it('falls back only on transport failure, never invalid log proofs or HTTP rejection', async () => {
    const options = { url: 'https://rekor.internal', logPublicKeyPem, offlineDirectory: tmp() };
    const offline = new RekorLogClient({ ...options, fetch: vi.fn().mockRejectedValue(new TypeError('offline')) });
    expect((await offline.submit(envelope(), ver.identity)).kind).toBe('offline');
    const httpError = new RekorLogClient({ ...options, fetch: vi.fn().mockResolvedValue(new Response('{}', { status: 403 })) });
    await expect(httpError.submit(envelope(), ver.identity)).rejects.toThrow(/HTTP 403/);
    const invalid = logged(envelope()); invalid.entry.verification.inclusionProof.hashes = [];
    const badProof = new RekorLogClient({ ...options, fetch: vi.fn().mockResolvedValue(new Response(JSON.stringify({ uuid: invalid.entry }))) });
    await expect(badProof.submit(invalid.envelope, ver.identity)).rejects.toThrow(/inclusion proof/);
    expect(readdirSync(options.offlineDirectory)).toHaveLength(1);
  });
});

function setup(tokens = 100, file = ':memory:') {
  let now = 1_790_000_000_000;
  const ledger = new ResourceLedger(file, () => now); ledgers.push(ledger);
  const budget = new TokenBudgetManager(ledger, new AccountRegistry([
    { id: 'local', provider: 'lmstudio', kind: 'local', integration: 'local-endpoint' },
  ]), { ...DEFAULT_POLICY, enforce: false });
  const options = { principal: gov, principals: identities, policyEngine: new PolicyEngine({ projectRoot: process.cwd() }),
    budget, ceilings: { tokens, requests: 10, costUsd: 1 }, enforceOsUser: false };
  const kernel = new WazirGovernanceKernel(options);
  const dispatch = vi.fn(() => 'dispatched');
  const commit = vi.fn(() => 'committed');
  const processOptions = { principal: orch, principals: identities, governance: kernel, dispatch, commit, clock: () => now, enforceOsUser: false };
  const orchestrator = new WazirOrchestratorProcess(processOptions);
  const request = (executionId = 'exec', estimatedInputTokens = 10): LeaseRequest => ({ executionId, stage: 'implement', operation: 'dispatch',
    action: { tool: 'shell', input: { command: 'pwd' }, executionId }, ttlMs: 1000,
    budget: { accountId: 'local', modelId: 'test', workload: 'routine', estimatedInputTokens, estimatedOutputTokens: 0 } });
  return { ledger, budget, options, kernel, orchestrator, dispatch, commit, request, processOptions, advance: (ms: number) => { now += ms; } };
}

describe('fail-closed governance and orchestration', () => {
  it('requires the correct OS process and role by default', () => {
    const s = setup();
    expect(() => new WazirGovernanceKernel({ ...s.options, enforceOsUser: true })).toThrow(/OS user/);
    expect(() => new WazirOrchestratorProcess({ ...s.processOptions, enforceOsUser: true })).toThrow(/OS user/);
    expect(() => new WazirGovernanceKernel({ ...s.options, principal: orch })).toThrow(/wazir-gov/);
  });

  it('signs exact action grants and permits dispatch and checkpoint once each', async () => {
    const s = setup(); const req = s.request();
    const lease = await s.kernel.grantLease(req);
    expect(verifyLeaseGrant(lease, gov.identity, orch.identity, req, lease.issuedAt)).toBe(true);
    await expect(s.orchestrator.dispatchStage(req, lease)).resolves.toBe('dispatched');
    await expect(s.orchestrator.dispatchStage(req, lease)).rejects.toThrow(/consumed/);
    await expect(s.orchestrator.commitCheckpoint(req, lease)).rejects.toThrow();
    const checkpoint: LeaseRequest = { ...s.request(), operation: 'checkpoint', stage: 'verified',
      action: { tool: 'shell', input: { command: 'pwd', checkpoint: { revision: 'abc123' } }, executionId: 'exec' } };
    const checkpointLease = await s.kernel.grantLease(checkpoint);
    await expect(s.orchestrator.commitCheckpoint(checkpoint, checkpointLease)).resolves.toBe('committed');
    expect(s.dispatch).toHaveBeenCalledOnce(); expect(s.commit).toHaveBeenCalledOnce();
    expect(s.ledger.events({ kind: 'v3_lease_consumed' })).toHaveLength(2);
  });

  it('rejects missing, forged, expired, cross-execution and mutated grants before any effects', async () => {
    const s = setup(); const req = s.request(); const lease = await s.kernel.grantLease(req);
    const mutations: Array<Partial<LeaseGrant>> = [{ signature: orch.sign(Buffer.from('forged')) }, { expiresAt: lease.expiresAt + 1 },
      { fencingToken: 99 }, { keyId: orch.identity.keyId }, { subjectKeyId: ver.identity.keyId }, { budget: { tokens: 999, requests: 1, costUsd: 0 } }];
    await expect(s.orchestrator.dispatchStage(req, undefined as unknown as LeaseGrant)).rejects.toThrow();
    for (const mutation of mutations) {
      await expect(s.orchestrator.dispatchStage(req, { ...lease, ...mutation })).rejects.toThrow();
      expect(() => s.kernel.consumeLease({ ...lease, ...mutation }, req)).toThrow();
    }
    await expect(s.orchestrator.dispatchStage(s.request('other'), lease)).rejects.toThrow();
    await expect(s.orchestrator.dispatchStage({ ...req, action: { ...req.action, input: { command: 'sudo rm -rf /' } } }, lease)).rejects.toThrow();
    s.advance(1000);
    await expect(s.orchestrator.dispatchStage(req, lease)).rejects.toThrow(/expired/);
    expect(() => s.kernel.consumeLease(lease, req)).toThrow(/expired/);
    expect(s.dispatch).not.toHaveBeenCalled(); expect(s.commit).not.toHaveBeenCalled();
  });

  it('fences superseded and revoked grants, including after kernel restart', async () => {
    const s = setup(); const req = s.request(); const first = await s.kernel.grantLease(req);
    const second = await s.kernel.grantLease(req);
    expect(second.fencingToken).toBe(first.fencingToken + 1);
    expect(() => s.kernel.consumeLease(first, req)).toThrow(/fenced/);
    const restarted = new WazirGovernanceKernel(s.options);
    restarted.revokeLease(req.executionId);
    await expect(s.orchestrator.dispatchStage(req, second)).rejects.toThrow(/fenced/);
    expect(s.dispatch).not.toHaveBeenCalled();
  });

  it('rejects policy denies and unresolved approval requests without allocating a lease', async () => {
    const s = setup();
    for (const command of ['sudo whoami', 'unknown-command']) {
      const req = s.request(); req.action.input.command = command;
      await expect(s.kernel.grantLease(req)).rejects.toThrow(/policy denied/);
    }
    expect(s.ledger.events({ kind: 'v3_lease_granted' })).toHaveLength(0);
    expect(s.ledger.reservedNow('local', 'tokens')).toBe(0);
  });

  it('enforces hard ceilings atomically across concurrent requests and never refunds expiry', async () => {
    const s = setup(10);
    const outcomes = await Promise.allSettled([s.kernel.grantLease(s.request('a', 6)), s.kernel.grantLease(s.request('b', 6))]);
    expect(outcomes.filter(r => r.status === 'fulfilled')).toHaveLength(1);
    expect(s.ledger.reservedNow('local', 'tokens')).toBe(6);
    s.advance(DEFAULT_POLICY.leaseMs + 1);
    await expect(s.kernel.grantLease(s.request('c', 5))).rejects.toThrow(/Hard budget/);
    await expect(s.kernel.grantLease(s.request('d', 4))).resolves.toMatchObject({ budget: { tokens: 4 } });
    await expect(s.kernel.grantLease(s.request('e', 1))).rejects.toThrow(/Hard budget/);
    expect(() => new WazirGovernanceKernel({ ...s.options, ceilings: { ...s.options.ceilings, tokens: 1000 } })).toThrow(/different/);
  });

  it('preserves allocations and fencing after closing and reopening the ledger', async () => {
    const file = path.join(tmp(), 'ledger.db');
    const first = setup(10, file); const req = first.request(); const lease = await first.kernel.grantLease(req);
    first.kernel.consumeLease(lease, req); first.ledger.close();
    const second = setup(10, file);
    expect(() => second.kernel.consumeLease(lease, req)).toThrow(/consumed/);
    await expect(second.kernel.grantLease(second.request('next', 1))).rejects.toThrow(/Hard budget/);
  });

  it('rejects invalid numeric budgets and TTLs', async () => {
    const s = setup();
    for (const n of [-1, NaN, Infinity, 1.5, Number.MAX_SAFE_INTEGER + 1]) {
      await expect(s.kernel.grantLease(s.request('exec', n))).rejects.toThrow();
    }
    for (const ttlMs of [0, -1, NaN, DEFAULT_POLICY.leaseMs + 1]) await expect(s.kernel.grantLease({ ...s.request(), ttlMs })).rejects.toThrow();
    const zero = setup(0); await expect(zero.kernel.grantLease(zero.request())).rejects.toThrow(/Hard budget/);
  });

  it('forces legacy budget enforcement and rejects inactive reservations', async () => {
    const s = setup();
    s.budget.ledger.setHealth('local', 'auth_blocked', undefined, 'test');
    await expect(s.kernel.grantLease(s.request())).rejects.toThrow(/budget denied/);
    s.budget.ledger.setHealth('local', 'ok', undefined, 'reset');
    const req = s.request(); const grant = await s.kernel.grantLease(req);
    s.ledger.release(grant.requestId, 'not sent');
    await expect(s.orchestrator.dispatchStage(req, grant)).rejects.toThrow(/inactive/);
    expect(s.dispatch).not.toHaveBeenCalled();
  });

  it('fails closed on governor denial, outage and expiry during IPC', async () => {
    const s = setup(); const req = s.request(); const grant = await s.kernel.grantLease(req);
    for (const consumeLease of [vi.fn().mockResolvedValue(false), vi.fn().mockRejectedValue(new Error('offline')),
      vi.fn(async () => { s.advance(1000); return true; })]) {
      const runner = new WazirOrchestratorProcess({ ...s.processOptions, governance: { consumeLease } });
      await expect(runner.dispatchStage(req, grant)).rejects.toThrow();
    }
    expect(s.dispatch).not.toHaveBeenCalled();
  });

  it('enforces request ceilings even for zero-token operations', async () => {
    const s = setup();
    for (let i = 0; i < 10; i++) await s.kernel.grantLease(s.request(`exec-${i}`, 0));
    await expect(s.kernel.grantLease(s.request('overflow', 0))).rejects.toThrow(/Hard budget/);
    expect(s.ledger.reservedNow('local', 'requests')).toBe(10);
  });

  it('computes costs from trusted account pricing and fails closed when pricing is unknown', async () => {
    const ledger = new ResourceLedger(':memory:'); ledgers.push(ledger);
    const budget = new TokenBudgetManager(ledger, new AccountRegistry([
      { id: 'paid', provider: 'openai', kind: 'api', integration: 'api-key', allowPaid: true,
        pricing: { inputPerMTok: 1_000_000, outputPerMTok: 1_000_000 } },
      { id: 'unknown', provider: 'openai', kind: 'api', integration: 'api-key', allowPaid: true },
    ]), { ...DEFAULT_POLICY });
    const s = setup();
    const kernel = new WazirGovernanceKernel({ ...s.options, budget, ceilings: { tokens: 100, requests: 10, costUsd: 1 } });
    const req = s.request('paid', 1); req.budget.accountId = 'paid';
    await expect(kernel.grantLease(req)).resolves.toMatchObject({ budget: { costUsd: 1 } });
    await expect(kernel.grantLease(req)).rejects.toThrow(/Hard budget/);
    req.budget.accountId = 'unknown';
    await expect(kernel.grantLease(req)).rejects.toThrow(/known nonnegative API pricing/);
  });

  it('snapshots action input while waiting for authorization', async () => {
    const s = setup(); let approve!: (decision: { decision: 'allow'; rule: string; reasons: string[] }) => void;
    const kernel = new WazirGovernanceKernel({ ...s.options, policyEngine: { authorize: () => new Promise(resolve => { approve = resolve; }) } });
    const req = s.request(); const pending = kernel.grantLease(req);
    req.action.input.command = 'sudo whoami';
    approve({ decision: 'allow', rule: 'test', reasons: [] });
    const grant = await pending;
    expect(verifyLeaseGrant(grant, gov.identity, orch.identity, req, grant.issuedAt)).toBe(false);
    expect(verifyLeaseGrant(grant, gov.identity, orch.identity, s.request(), grant.issuedAt)).toBe(true);
  });

  it('rejects caller policy-scope overrides, stage/tool mismatches, and unsigned/tampered ledger state', async () => {
    const s = setup();
    const scopeOverride = s.request('scope');
    scopeOverride.action.projectRoot = '/etc';
    await expect(s.kernel.grantLease(scopeOverride)).rejects.toThrow(/policy scope/);

    const todoBypass = s.request('bypass');
    todoBypass.action = { tool: 'todo_write', input: {}, executionId: 'bypass' };
    await expect(s.kernel.grantLease(todoBypass)).rejects.toThrow(/not permitted for stage/);

    const validReq = s.request('bound');
    const grant = await s.kernel.grantLease(validReq);
    expect(grant.accountId).toBe('local');
    expect(grant.modelId).toBe('test');
    expect(verifyLeaseGrant({ ...grant, modelId: 'opus' }, gov.identity, orch.identity, validReq, grant.issuedAt)).toBe(false);

    // Tampering with persisted governance state in SQLite is detected immediately.
    s.ledger.setMeta('v3:governance', JSON.stringify({ state: { keyId: gov.identity.keyId, ceilings: { tokens: 9999, requests: 9999, costUsd: 9999 }, allocated: { tokens: 0, requests: 0, costUsd: 0 } }, signature: 'forged' }));
    await expect(s.kernel.grantLease(s.request('after-tamper'))).rejects.toThrow(/Tampered/);
  });

  it('requires authenticated wazir-orch caller proof when configured and accepts sharded Rekor logIndex', async () => {
    const s = setup();
    const strictKernel = new WazirGovernanceKernel({ ...s.options, requireCallerProof: true });
    const req = s.request('strict');
    const grant = await strictKernel.grantLease(req);
    expect(() => strictKernel.consumeLease(grant, req)).toThrow(/caller proof/);
    const strictOrch = new WazirOrchestratorProcess({ ...s.processOptions, governance: strictKernel });
    await expect(strictOrch.dispatchStage(req, grant)).resolves.toBe('dispatched');

    const bundle = logged(envelope());
    const sharded: RekorOnlineBundle = {
      ...bundle,
      entry: {
        ...bundle.entry,
        logIndex: 100,
        verification: {
          ...bundle.entry.verification,
          signedEntryTimestamp: sign('sha256', Buffer.from(v3CanonicalJson({
            body: bundle.entry.body,
            integratedTime: bundle.entry.integratedTime,
            logID: bundle.entry.logID,
            logIndex: 100,
          })), logKeys.privateKey).toString('base64'),
        },
      },
    };
    const verifierClient = new RekorLogClient({ url: 'https://rekor.internal', logPublicKeyPem });
    expect(verifierClient.verifyInclusion(sharded, ver.identity)).toBe(true);
  });

  it('enforces NVIDIA V3 stack adoption/rejection policy', () => {
    expect(NVIDIA_STACK_POLICY).toContain('dynamo');
    expect(validateNvidiaStackSelection('dynamo').allowed).toBe(true);
    expect(validateNvidiaStackSelection('dcgm').allowed).toBe(true);
    expect(validateNvidiaStackSelection('helix')).toEqual({ allowed: false, reason: expect.stringContaining('competing control plane') });
    expect(validateNvidiaStackSelection('evaluator')).toEqual({ allowed: false, reason: expect.stringContaining('deprecated') });
  });

  it('verifies RFC 6962 consistency proofs, bind-host allowlist, and signed principal HTTP auth', () => {
    const leaves = Array.from({ length: 7 }, (_, i) => Buffer.from(`leaf-${i}`));
    for (let m = 1; m <= leaves.length; m++) {
      for (let n = m; n <= leaves.length; n++) {
        const firstRootHash = computeRekorMerkleRoot(leaves.slice(0, m)).toString('hex');
        const secondRootHash = computeRekorMerkleRoot(leaves.slice(0, n)).toString('hex');
        const hashes = computeRekorConsistencyProofHashes(leaves, m, n);
        expect(verifyRekorConsistencyProof({ firstSize: m, firstRootHash, secondSize: n, secondRootHash, hashes })).toBe(true);
        expect(verifyRekorConsistencyProof({ firstSize: m, firstRootHash: '0'.repeat(64), secondSize: n, secondRootHash, hashes })).toBe(false);
      }
    }

    expect(assertAllowedBindHost('127.0.0.1')).toBe('127.0.0.1');
    expect(assertAllowedBindHost(['100','83','18','14'].join('.'))).toBe(['100','83','18','14'].join('.'));
    expect(() => assertAllowedBindHost('0.0.0.0')).toThrow(/non-loopback/);
    expect(() => assertAllowedBindHost(['192','168','1','10'].join('.'))).toThrow(/non-loopback/);

    const body = JSON.stringify({ commitSHA: 'a'.repeat(40) });
    const headers = signPrincipalHttpRequest(orch, 'POST', '/v3/verify', body, 1_790_000_000_000, 'nonce-1');
    const verified = verifyPrincipalHttpRequest({
      method: 'POST',
      pathWithQuery: '/v3/verify',
      rawBody: body,
      headers,
      principals: identities,
      allowedCallers: ['wazir-orch'],
      now: 1_790_000_000_000,
    });
    expect(verified.principalId).toBe('wazir-orch');
    expect(() =>
      verifyPrincipalHttpRequest({
        method: 'POST',
        pathWithQuery: '/v3/verify',
        rawBody: `${body}tampered`,
        headers,
        principals: identities,
        now: 1_790_000_000_000,
      }),
    ).toThrow(/Unauthorized/);

    expect(verifyOperatorBearerToken({ authorization: 'Bearer secret-op-token' }, 'secret-op-token')).toBe(true);
    expect(verifyOperatorBearerToken({ authorization: 'Bearer wrong' }, 'secret-op-token')).toBe(false);
  });
});
