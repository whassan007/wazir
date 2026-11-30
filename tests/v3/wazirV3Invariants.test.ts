import { afterEach, describe, expect, it, vi } from 'vitest';
import { execFileSync, spawnSync } from 'node:child_process';
import { createHash, generateKeyPairSync, sign } from 'node:crypto';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, symlinkSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  AcpHarnessDriver,
  IN_TOTO_PAYLOAD_TYPE,
  IN_TOTO_STATEMENT_V1,
  PINNED_DEEPSEEK_HARNESS_DESCRIPTOR,
  RekorLogClient,
  WAZIR_VERIFIER_PREDICATE_V3,
  WazirGovernanceKernel,
  WazirOrchestratorProcess,
  WazirPrincipal,
  WazirVerifierProcess,
  applyMonotoneDownJudge,
  assertPrincipalSeparation,
  createPrincipal,
  createVerifierStatement,
  decodeBase64,
  dssePAE,
  evaluateRegoRubric,
  evaluateReleaseGate,
  evaluateSWEBenchGrade,
  resolveContainedWorktreePath,
  signDSSE,
  signRubricChangeControl,
  signVerifierStatement,
  v3CanonicalJson,
  verifyDSSE,
  verifyLeaseGrant,
  verifyPrincipalSignature,
  verifyVerifierStatement,
  type AcpTransport,
  type DSSEEnvelope,
  type LeaseContext,
  type LeaseRequest,
  type RekorBundle,
  type RekorEntry,
  type RekorOfflineBundle,
  type RekorOnlineBundle,
} from '../../packages/core/src/v3/index.js';
import { PolicyEngine } from '../../packages/core/src/services/policyEngine.js';
import { AccountRegistry, DEFAULT_POLICY, ResourceLedger, TokenBudgetManager } from '../../packages/core/src/resources/index.js';
import { GROUNDED_ORCHESTRATOR_ROLE } from '../../packages/core/src/orchestration/groundedOrchestrator.js';
import { PersistentFleetLearningEngine, validateCandidateLesson } from '../../packages/evaluation/src/fleetLearningEngine.js';

const gov = createPrincipal('wazir-gov', 61001);
const orch = createPrincipal('wazir-orch', 61002);
const ver = createPrincipal('wazir-ver', 61003);
const identities = [gov.identity, orch.identity, ver.identity] as const;

const tempDirs: string[] = [];
const ledgers: ResourceLedger[] = [];

function makeTempDir(prefix = 'wazir-v3-inv-'): string {
  const dir = mkdtempSync(path.join(os.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

function createTempGitRepo(files: Record<string, string> = { 'app.txt': 'clean' }): { repoDir: string; commitSHA: string } {
  const repoDir = makeTempDir('wazir-inv-git-');
  execFileSync('git', ['init'], { cwd: repoDir });
  execFileSync('git', ['config', 'user.email', 'test@wazir.dev'], { cwd: repoDir });
  execFileSync('git', ['config', 'user.name', 'Wazir Test'], { cwd: repoDir });
  for (const [rel, content] of Object.entries(files)) {
    const full = path.join(repoDir, rel);
    mkdirSync(path.dirname(full), { recursive: true });
    writeFileSync(full, content);
  }
  execFileSync('git', ['add', '.'], { cwd: repoDir });
  execFileSync('git', ['commit', '-m', 'init'], { cwd: repoDir });
  const commitSHA = execFileSync('git', ['rev-parse', 'HEAD'], { cwd: repoDir, encoding: 'utf8' }).trim();
  return { repoDir, commitSHA };
}

afterEach(() => {
  for (const ledger of ledgers.splice(0)) ledger.close();
  for (const dir of tempDirs.splice(0)) rmSync(dir, { recursive: true, force: true });
});

const sha256 = (data: string | Uint8Array): Buffer => createHash('sha256').update(data).digest();

function createKernelHarness(options: {
  projectRoot?: string;
  ledgerPath?: string;
  ceilings?: { tokens: number; requests: number; costUsd: number };
  requireCallerProof?: boolean;
  enforceOsUser?: boolean;
  allowCommands?: string[];
} = {}) {
  const projectRoot = options.projectRoot ?? makeTempDir('wazir-proj-');
  const ledgerPath = options.ledgerPath ?? path.join(projectRoot, 'ledger.sqlite');
  const ledger = new ResourceLedger(ledgerPath);
  ledgers.push(ledger);

  const accounts = new AccountRegistry([
    {
      id: 'api-anthropic',
      provider: 'anthropic',
      kind: 'api',
      integration: 'api-key',
      pricing: {
        'claude-sonnet-4': { inputPerMTok: 3, outputPerMTok: 15 },
      },
    },
    {
      id: 'local-deepseek',
      provider: 'lmstudio',
      kind: 'local',
      integration: 'local-endpoint',
    },
  ]);

  const budget = new TokenBudgetManager(ledger, accounts, {
    ...DEFAULT_POLICY,
    enforce: true,
    leaseMs: 60_000,
    paidApiFallback: true,
  });
  const basePolicyEngine = new PolicyEngine({
    projectRoot,
    allowCommands: options.allowCommands ?? ['echo'],
  });
  const policyEngine = {
    authorize: async (req: Parameters<PolicyEngine['authorize']>[0]) => {
      if (req.tool === 'acp_harness') {
        return { decision: 'allow' as const, rule: 'v3-acp-harness', reason: 'Allowed for V3 ACP test' };
      }
      return basePolicyEngine.authorize(req);
    },
  };

  const kernel = new WazirGovernanceKernel({
    principal: gov,
    principals: identities,
    policyEngine,
    budget,
    ceilings: options.ceilings ?? { tokens: 50_000, requests: 10, costUsd: 5.0 },
    projectRoot,
    requireCallerProof: options.requireCallerProof,
    enforceOsUser: options.enforceOsUser ?? false,
  });

  return { kernel, ledger, projectRoot, ledgerPath };
}

function makeLeaseRequest(overrides: Partial<LeaseRequest> = {}): LeaseRequest {
  const executionId = overrides.executionId ?? 'exec-inv-1';
  return {
    executionId,
    stage: 'implement',
    operation: 'dispatch',
    ttlMs: 10_000,
    action: {
      tool: 'shell',
      input: { command: 'echo ok' },
      executionId,
    },
    budget: {
      accountId: 'api-anthropic',
      modelId: 'claude-sonnet-4',
      workload: 'coding',
      estimatedInputTokens: 1_000,
      estimatedOutputTokens: 500,
      requests: 1,
    },
    ...overrides,
  };
}

const logKeys = generateKeyPairSync('ec', { namedCurve: 'P-256' });
const logPublicKeyPem = logKeys.publicKey.export({ type: 'spki', format: 'pem' }).toString();

function buildRekorBundle(
  env: DSSEEnvelope,
  envelopeJson = v3CanonicalJson(env),
  opts: { entryLogIndex?: number; proofLogIndex?: number } = {},
): RekorOnlineBundle {
  const body = Buffer.from(
    v3CanonicalJson({
      kind: 'dsse',
      apiVersion: '0.0.1',
      spec: {
        envelopeHash: { algorithm: 'sha256', value: sha256(envelopeJson).toString('hex') },
        payloadHash: { algorithm: 'sha256', value: sha256(decodeBase64(env.payload)).toString('hex') },
        signatures: env.signatures.map(s => ({
          signature: s.sig,
          verifier: Buffer.from(ver.identity.publicKeyPem).toString('base64'),
        })),
      },
    }),
  );

  const proofLogIndex = opts.proofLogIndex ?? 2;
  const entryLogIndex = opts.entryLogIndex ?? proofLogIndex;
  // Tree of size 4, leaf at index 2 (left child of right subtree):
  // sibling at level 0 is index 3 (right of 2), sibling at level 1 is left subtree hash(0,1).
  const leafHash = sha256(Buffer.concat([Buffer.from([0]), body]));
  const sibling3 = sha256(Buffer.from([0, 3]));
  const subtree01 = sha256(Buffer.from([1, 0, 1]));
  const subtree23 = sha256(Buffer.concat([Buffer.from([1]), leafHash, sibling3]));
  const root = sha256(Buffer.concat([Buffer.from([1]), subtree01, subtree23]));

  const checkpoint = `self-hosted-rekor\n4\n${root.toString('base64')}\n`;
  const noteSignature = Buffer.concat([
    Buffer.alloc(4),
    sign('sha256', Buffer.from(checkpoint), logKeys.privateKey),
  ]).toString('base64');

  const entryCore = {
    body: body.toString('base64'),
    integratedTime: 1_790_000_000,
    logID: sha256(logKeys.publicKey.export({ type: 'spki', format: 'der' })).toString('hex'),
    logIndex: entryLogIndex,
  };

  const entry: RekorEntry = {
    ...entryCore,
    verification: {
      signedEntryTimestamp: sign('sha256', Buffer.from(v3CanonicalJson(entryCore)), logKeys.privateKey).toString('base64'),
      inclusionProof: {
        logIndex: proofLogIndex,
        treeSize: 4,
        rootHash: root.toString('hex'),
        hashes: [sibling3.toString('hex'), subtree01.toString('hex')],
        checkpoint: `${checkpoint}\n— self-hosted-rekor ${noteSignature}\n`,
      },
    },
  };

  return {
    kind: 'rekor',
    envelope: env,
    envelopeJson,
    entry,
  };
}

function createOnlineRekorClient(opts: { entryLogIndex?: number; proofLogIndex?: number; offlineDirectory?: string } = {}): RekorLogClient {
  const fetcher = vi.fn(async (_url: string | URL | Request, init?: RequestInit) => {
    const req = JSON.parse(init!.body as string) as {
      spec: { proposedContent: { envelope: string } };
    };
    const envelopeJson = req.spec.proposedContent.envelope;
    const bundle = buildRekorBundle(JSON.parse(envelopeJson) as DSSEEnvelope, envelopeJson, opts);
    return new Response(JSON.stringify({ 'entry-0': bundle.entry }), {
      status: 201,
      headers: { 'content-type': 'application/json' },
    });
  });

  return new RekorLogClient({
    url: 'https://rekor.internal',
    logPublicKeyPem,
    offlineDirectory: opts.offlineDirectory,
    fetch: fetcher as typeof globalThis.fetch,
  });
}

describe('Wazir V3.0 Architecture Invariants (I1–I12)', () => {
  it('I1 (Three-Principal Separation): enforces distinct principalIds, non-root UIDs, Ed25519 keys, and rejects cross-signing', () => {
    assertPrincipalSeparation(identities);
    expect(new Set(identities.map(p => p.principalId)).size).toBe(3);

    // I1 orchestrator uniqueness: groundedOrchestrator is pure advisory pre-flight (no class, no execution authority)
    // subordinate to the sole V3 orchestrator principal (WazirOrchestratorProcess / wazir-orch).
    expect(GROUNDED_ORCHESTRATOR_ROLE.isExecutionOrchestrator).toBe(false);
    expect(GROUNDED_ORCHESTRATOR_ROLE.authoritativeOrchestratorPrincipal).toBe('wazir-orch');
    const groundedSrc = readFileSync(path.resolve(process.cwd(), 'packages/core/src/orchestration/groundedOrchestrator.ts'), 'utf8');
    expect(groundedSrc).not.toMatch(/\bclass\s+\w+/);
    const orchProc = new WazirOrchestratorProcess({
      principal: orch,
      principals: identities,
      governance: { consumeLease: () => true },
      dispatch: () => 'ok',
      commit: () => 'ok',
      enforceOsUser: false,
    });
    expect(typeof orchProc.validatePreFlight).toBe('function');
    expect(new Set(identities.map(p => p.uid)).size).toBe(3);
    expect(new Set(identities.map(p => p.keyId)).size).toBe(3);

    const payload = Buffer.from('wazir-v3-cross-sign-check');
    for (const signer of [gov, orch, ver]) {
      const sig = signer.sign(payload);
      for (const identity of identities) {
        expect(verifyPrincipalSignature(identity, payload, sig)).toBe(identity.principalId === signer.identity.principalId);
      }
    }

    expect(() => createPrincipal('wazir-gov', 0)).toThrow(/non-root/);
    expect(() => createPrincipal('wazir-orch', -1)).toThrow(/non-root/);
    expect(() => new WazirPrincipal('wazir-ver', 61003, generateKeyPairSync('ec', { namedCurve: 'P-256' }).privateKey)).toThrow(/Ed25519/);

    expect(() =>
      assertPrincipalSeparation([gov.identity, { ...orch.identity, uid: gov.identity.uid }, ver.identity]),
    ).toThrow(/distinct/);
    expect(() =>
      assertPrincipalSeparation([
        gov.identity,
        { ...orch.identity, keyId: gov.identity.keyId, publicKeyPem: gov.identity.publicKeyPem },
        ver.identity,
      ]),
    ).toThrow(/distinct/);
  });

  it('I2 (OS Process Boundary): fails closed when enforceOsUser is enabled and current process UID/username mismatches', () => {
    const projectRoot = makeTempDir('wazir-i2-');
    const ledger = new ResourceLedger(path.join(projectRoot, 'ledger.sqlite'));
    ledgers.push(ledger);
    const accounts = new AccountRegistry([{ id: 'local', provider: 'lmstudio', kind: 'local', integration: 'local-endpoint' }]);
    const budget = new TokenBudgetManager(ledger, accounts, { ...DEFAULT_POLICY, enforce: true });
    const policyEngine = new PolicyEngine({ projectRoot, allowCommands: ['echo'] });

    expect(
      () =>
        new WazirGovernanceKernel({
          principal: gov,
          principals: identities,
          policyEngine,
          budget,
          ceilings: { tokens: 1000, requests: 5, costUsd: 1 },
          enforceOsUser: true,
        }),
    ).toThrow(/OS user wazir-gov/);

    expect(
      () =>
        new WazirOrchestratorProcess({
          principal: orch,
          principals: identities,
          governance: { consumeLease: () => true },
          dispatch: () => 'ok',
          commit: () => 'ok',
          enforceOsUser: true,
        }),
    ).toThrow(/OS user wazir-orch/);

    expect(
      () =>
        new WazirVerifierProcess({
          principal: ver,
          principals: identities,
          rekorClient: createOnlineRekorClient(),
          enforceOsUser: true,
        }),
    ).toThrow(/OS user wazir-ver/);

    const stmt = createVerifierStatement(
      [{ name: 'commit:abc', digest: { sha256: sha256('abc').toString('hex') } }],
      { verdict: 'PASSED', finalVerdict: 'passed', commitSHA: 'abc', rubricVersion: 'v3.0' },
    );
    expect(() => signVerifierStatement(stmt, ver, { enforceOsUser: true })).toThrow(/OS user wazir-ver/);
  });

  it('I3 (Governance Lease & Policy/Tool Binding): rejects caller scope fields, todo_write/disallowed tools, binds accountId/modelId, and signs ledger state', async () => {
    const { kernel, ledger, projectRoot } = createKernelHarness();

    await expect(
      kernel.grantLease(
        makeLeaseRequest({
          action: {
            tool: 'shell',
            input: { command: 'echo ok' },
            executionId: 'exec-inv-1',
            projectRoot: '/etc',
          },
        }),
      ),
    ).rejects.toThrow(/kernel policy scope fields/i);

    await expect(
      kernel.grantLease(
        makeLeaseRequest({
          action: {
            tool: 'shell',
            input: { command: 'echo ok' },
            executionId: 'exec-inv-1',
            effectiveIsolation: 'none' as never,
          },
        }),
      ),
    ).rejects.toThrow(/kernel policy scope fields/i);

    await expect(
      kernel.grantLease(
        makeLeaseRequest({
          stage: 'implement',
          action: { tool: 'todo_write', input: {}, executionId: 'exec-inv-1' },
        }),
      ),
    ).rejects.toThrow(/not permitted for stage "implement"/);

    await expect(
      kernel.grantLease(
        makeLeaseRequest({
          stage: 'plan',
          action: { tool: 'edit', input: { path: 'a.ts' }, executionId: 'exec-inv-1' },
        }),
      ),
    ).rejects.toThrow(/not permitted for stage "plan"/);

    const req = makeLeaseRequest();
    const grant = await kernel.grantLease(req);
    expect(grant.accountId).toBe('api-anthropic');
    expect(grant.modelId).toBe('claude-sonnet-4');
    expect(verifyLeaseGrant(grant, gov.identity, orch.identity, req, ledger.now())).toBe(true);
    expect(verifyLeaseGrant({ ...grant, modelId: 'gpt-4o' }, gov.identity, orch.identity, req, ledger.now())).toBe(false);

    const rawState = ledger.getMeta('v3:governance');
    expect(rawState).toBeTruthy();
    const tampered = JSON.parse(rawState!) as { state: Record<string, unknown>; signature: string };
    tampered.state.allocated = { tokens: 0, requests: 0, costUsd: 0 };
    ledger.setMeta('v3:governance', JSON.stringify(tampered));

    await expect(kernel.grantLease(makeLeaseRequest({ executionId: 'exec-tampered', action: { tool: 'shell', input: { command: 'echo ok' }, executionId: 'exec-tampered' } }))).rejects.toThrow(
      /Tampered or unsigned governance ledger state/,
    );
    expect(existsSync(projectRoot)).toBe(true);
  });

  it('I4 (Single-Use & Fencing): enforces fencing tokens, single-use consumption, caller proof, and revocation across kernel restarts', async () => {
    const projectRoot = makeTempDir('wazir-i4-');
    const ledgerPath = path.join(projectRoot, 'ledger.sqlite');
    const h1 = createKernelHarness({ projectRoot, ledgerPath, requireCallerProof: true });

    const req1 = makeLeaseRequest({ executionId: 'exec-fence-1' });
    const grant1 = await h1.kernel.grantLease(req1);
    expect(grant1.fencingToken).toBe(1);

    const req2 = makeLeaseRequest({ executionId: 'exec-fence-1' });
    const grant2 = await h1.kernel.grantLease(req2);
    expect(grant2.fencingToken).toBe(2);

    const orchestrator = new WazirOrchestratorProcess({
      principal: orch,
      principals: identities,
      governance: h1.kernel,
      dispatch: (_ctx, g) => g.fencingToken,
      commit: () => 'committed',
      clock: () => h1.ledger.now(),
      enforceOsUser: false,
    });

    // Stale fencing token (grant1) is rejected once grant2 exists
    await expect(orchestrator.dispatchStage(req1, grant1)).rejects.toThrow(/Governance denied lease consumption|fenced/);

    // Valid grant2 succeeds once, then single-use blocks replay
    await expect(orchestrator.dispatchStage(req2, grant2)).resolves.toBe(2);
    await expect(orchestrator.dispatchStage(req2, grant2)).rejects.toThrow(/Governance denied lease consumption|consumed/);

    // Revocation persists across kernel restart on the same ledger
    const req3 = makeLeaseRequest({ executionId: 'exec-fence-1' });
    const grant3 = await h1.kernel.grantLease(req3);
    expect(grant3.fencingToken).toBe(3);
    h1.kernel.revokeLease('exec-fence-1');
    h1.ledger.close();

    const h2 = createKernelHarness({ projectRoot, ledgerPath, requireCallerProof: true });
    const orchestratorAfterRestart = new WazirOrchestratorProcess({
      principal: orch,
      principals: identities,
      governance: h2.kernel,
      dispatch: () => 'should-not-run',
      commit: () => 'should-not-run',
      clock: () => h2.ledger.now(),
      enforceOsUser: false,
    });
    await expect(orchestratorAfterRestart.dispatchStage(req3, grant3)).rejects.toThrow(/Governance denied lease consumption|fenced/);
  });

  it('I5 (Hard Lifetime Ceilings): enforces token/request/cost ceilings atomically and never refunds expired or revoked leases', async () => {
    const { kernel, ledger } = createKernelHarness({
      ceilings: { tokens: 2_000, requests: 2, costUsd: 0.02 },
    });

    const req1 = makeLeaseRequest({
      executionId: 'exec-ceil-1',
      ttlMs: 1_000,
      budget: {
        accountId: 'api-anthropic',
        modelId: 'claude-sonnet-4',
        workload: 'coding',
        estimatedInputTokens: 1_000,
        estimatedOutputTokens: 500,
        requests: 1,
      },
    });
    const grant1 = await kernel.grantLease(req1);
    expect(grant1.budget.tokens).toBe(1_500);

    // Revoke grant1; allocated lifetime budget (1500 tokens, 1 request) is NOT refunded
    kernel.revokeLease('exec-ceil-1');

    // Requesting 600 more tokens exceeds lifetime ceiling of 2000 (1500 + 600 = 2100)
    await expect(
      kernel.grantLease(
        makeLeaseRequest({
          executionId: 'exec-ceil-2',
          budget: {
            accountId: 'api-anthropic',
            modelId: 'claude-sonnet-4',
            workload: 'coding',
            estimatedInputTokens: 400,
            estimatedOutputTokens: 200,
            requests: 1,
          },
        }),
      ),
    ).rejects.toThrow(/Hard budget ceiling exceeded/);

    // Request within remaining token ceiling (500) succeeds
    const grant3 = await kernel.grantLease(
      makeLeaseRequest({
        executionId: 'exec-ceil-3',
        ttlMs: 500,
        budget: {
          accountId: 'api-anthropic',
          modelId: 'claude-sonnet-4',
          workload: 'coding',
          estimatedInputTokens: 300,
          estimatedOutputTokens: 200,
          requests: 1,
        },
      }),
    );
    expect(grant3.budget.tokens).toBe(500);
    expect(ledger.getMeta('v3:governance')).toBeTruthy();

    // Request ceiling (2) is now exhausted even for 0 tokens
    await expect(
      kernel.grantLease(
        makeLeaseRequest({
          executionId: 'exec-ceil-4',
          budget: {
            accountId: 'local-deepseek',
            modelId: 'deepseek-chat',
            workload: 'coding',
            estimatedInputTokens: 0,
            estimatedOutputTokens: 0,
            requests: 1,
          },
        }),
      ),
    ).rejects.toThrow(/Hard budget ceiling exceeded/);
  });

  it('I6 (Untrusted Harness Quarantine): marks all ACP events untrusted, requires valid consumed LeaseGrant, and blocks path traversal/symlink escapes', async () => {
    const worktreeRoot = makeTempDir('wazir-wt-');
    const outsideDir = makeTempDir('wazir-outside-');
    mkdirSync(path.join(worktreeRoot, 'src'), { recursive: true });
    writeFileSync(path.join(worktreeRoot, 'src', 'index.ts'), 'export const ok = true;\n');
    writeFileSync(path.join(outsideDir, 'secret.txt'), 'secret');
    symlinkSync(outsideDir, path.join(worktreeRoot, 'escape-link'));

    expect(() => resolveContainedWorktreePath(worktreeRoot, '../etc/passwd')).toThrow(/escape rejected/);
    expect(() => resolveContainedWorktreePath(worktreeRoot, 'src/\0bad.ts')).toThrow(/Invalid worktree target path/);
    expect(() => resolveContainedWorktreePath(worktreeRoot, '/etc/passwd')).toThrow(/escape rejected/);
    expect(() => resolveContainedWorktreePath(worktreeRoot, 'escape-link/secret.txt')).toThrow(/escape rejected/);
    expect(resolveContainedWorktreePath(worktreeRoot, 'src/index.ts')).toContain('src');

    const { kernel, ledger } = createKernelHarness({ projectRoot: worktreeRoot });
    const req: LeaseRequest = {
      executionId: 'exec-acp-1',
      stage: 'implement',
      operation: 'dispatch',
      ttlMs: 10_000,
      action: { tool: 'acp_harness', input: { prompt: 'fix' }, executionId: 'exec-acp-1' },
      budget: { accountId: 'local-deepseek', modelId: 'deepseek-chat', workload: 'coding', estimatedInputTokens: 100, estimatedOutputTokens: 50, requests: 1 },
    };
    const grant = await kernel.grantLease(req);

    const transport: AcpTransport = {
      async startSession() {
        return {
          sessionId: 'sess-1',
          async sendPrompt(_prompt, onEvent) {
            onEvent({
              type: 'assistant_message',
              path: 'src/index.ts',
              payload: {
                text: `leaked ${gov.identity.keyId} and -----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----`,
                privateKey: 'should-redact',
              },
            });
          },
        };
      },
    };

    const driver = new AcpHarnessDriver({
      worktreeRoot,
      governor: gov.identity,
      orchestrator: orch.identity,
      governance: kernel,
      transport,
      clock: () => ledger.now(),
    });

    expect(driver.descriptor).toEqual(PINNED_DEEPSEEK_HARNESS_DESCRIPTOR);
    expect(driver.descriptor.trusted).toBe(false);

    const result = await driver.runPrompt({ context: req, grant, prompt: 'fix', targetPath: 'src/index.ts' });
    expect(result.trusted).toBe(false);
    expect(result.events).toHaveLength(1);
    expect(result.events[0].trusted).toBe(false);
    expect(result.events[0].source).toBe('acp-untrusted-harness');
    expect(result.events[0].payload.privateKey).toBe('[REDACTED]');
    expect(String(result.events[0].payload.text)).not.toContain(gov.identity.keyId);
    expect(String(result.events[0].payload.text)).toContain('[REDACTED_PRIVATE_KEY]');

    // Prompt mismatch fails closed before lease consumption
    await expect(driver.runPrompt({ context: req, grant, prompt: 'unrelated-prompt' })).rejects.toThrow(
      /ACP prompt does not match/,
    );

    // Replay of already-consumed grant fails closed
    await expect(
      driver.runPrompt({ context: req, grant, prompt: String(req.action.input.prompt), targetPath: 'src/main.ts' }),
    ).rejects.toThrow(/Lease fenced, consumed, or budget reservation inactive/);
  });

  it('I7 (Verifier Independence): ignores harnessReported claims and runs deterministic checks in a fresh git worktree with sanitized env', async () => {
    const { repoDir, commitSHA } = createTempGitRepo({ 'app.txt': 'clean' });
    const rekorClient = createOnlineRekorClient();
    const observedDirs: string[] = [];
    const observedEnvs: Record<string, string>[] = [];

    const prevSecret = process.env.WAZIR_PRIVATE_KEY_TEST;
    process.env.WAZIR_PRIVATE_KEY_TEST = 'must-be-stripped';
    try {
      const verifier = new WazirVerifierProcess({
        principal: ver,
        principals: identities,
        rekorClient,
        enforceOsUser: false,
        trustedSuite: {
          repoPath: repoDir,
          checks: [{ name: 'unit', command: 'echo' }],
          swebench: {
            FAIL_TO_PASS: [{ name: 'test_fix', passed: true }],
            PASS_TO_PASS: [{ name: 'test_keep', passed: true }],
          },
          harnessSandboxed: true,
        },
        sandboxRunner: async (_check, ctx) => {
          observedDirs.push(ctx.sandboxDir);
          observedEnvs.push(ctx.env);
          expect(existsSync(path.join(ctx.sandboxDir, 'app.txt'))).toBe(true);
          return { exitCode: 1, stdout: '', stderr: 'real check failed' };
        },
      });

      const outcome = await verifier.verifyAndAttest({
        commitSHA,
        harnessReported: { passed: true, verdict: 'passed' },
      });

      expect(observedDirs[0]).not.toBe(repoDir);
      expect(existsSync(observedDirs[0])).toBe(false);
      expect(observedEnvs[0].WAZIR_VERIFIER_SANDBOX).toBe('1');
      expect(observedEnvs[0].WAZIR_PRIVATE_KEY_TEST).toBeUndefined();
      expect(outcome.deterministicVerdict).toBe('failed');
      expect(outcome.finalVerdict).toBe('failed');
    } finally {
      if (prevSecret === undefined) delete process.env.WAZIR_PRIVATE_KEY_TEST;
      else process.env.WAZIR_PRIVATE_KEY_TEST = prevSecret;
    }
  });

  it('I8 (SWE-Bench & Rego Rubric): enforces 100% FAIL_TO_PASS, zero PASS_TO_PASS regression, and default-deny v3.0 Rego rubric', async () => {
    expect(
      evaluateSWEBenchGrade({
        FAIL_TO_PASS: [{ name: 'f1', passed: true }, { name: 'f2', passed: true }],
        PASS_TO_PASS: [{ name: 'p1', passed: true }],
      }).passed,
    ).toBe(true);

    expect(
      evaluateSWEBenchGrade({
        FAIL_TO_PASS: [{ name: 'f1', passed: true }, { name: 'f2', passed: false }],
        PASS_TO_PASS: [{ name: 'p1', passed: true }],
      }),
    ).toMatchObject({ passed: false, failToPassPassed: false, failedTests: ['f2'] });

    expect(
      evaluateSWEBenchGrade({
        FAIL_TO_PASS: [{ name: 'f1', passed: true }],
        PASS_TO_PASS: [{ name: 'p1', passed: false }],
      }),
    ).toMatchObject({ passed: false, passToPassPassed: false, regressedTests: ['p1'] });

    const rubricPath = path.resolve(__dirname, '../../packages/policies/rego/wazir-v3-rubric.rego');
    const regoText = readFileSync(rubricPath, 'utf8');
    expect(regoText).toContain('default allow = false');
    expect(regoText).toContain('input.rubric_version == "v3.0"');

    const allowed = await evaluateRegoRubric(
      {
        deterministic_passed: true,
        swebench_passed: true,
        harness_sandboxed: true,
        rubric_version: 'v3.0',
        blocking_violations: [],
      },
      { rubricPath },
    );
    expect(allowed).toEqual({ allow: true, denyReasons: [], verdict: 'passed' });

    const wrongVersion = await evaluateRegoRubric(
      {
        deterministic_passed: true,
        swebench_passed: true,
        harness_sandboxed: true,
        rubric_version: 'v2.0',
        blocking_violations: [],
      },
      { rubricPath },
    );
    expect(wrongVersion.allow).toBe(false);
    expect(wrongVersion.verdict).toBe('failed');
    expect(wrongVersion.denyReasons).toContain('rubric version not v3.0');
  });

  it('I9 (Monotone-Down LLM Judge): only lowers or preserves verdict, never upgrades failed or warn', () => {
    expect(applyMonotoneDownJudge('failed', 'passed', 'passed')).toBe('failed');
    expect(applyMonotoneDownJudge('passed', 'failed', 'passed')).toBe('failed');
    expect(applyMonotoneDownJudge('warn', 'passed', 'passed')).toBe('warn');
    expect(applyMonotoneDownJudge('passed', 'warn', 'passed')).toBe('warn');
    expect(applyMonotoneDownJudge('passed', 'passed', 'warn')).toBe('warn');
    expect(applyMonotoneDownJudge('passed', 'passed', 'failed')).toBe('failed');
    expect(applyMonotoneDownJudge('passed', 'passed', 'passed')).toBe('passed');
  });

  it('I10 (DSSE / in-toto v1 Attestation): uses DSSEv1 PAE and in-toto Statement v1 with verifier/v3 predicate', () => {
    const pae = dssePAE('é', Buffer.from('☃'));
    expect(pae.toString()).toBe('DSSEv1 2 é 3 ☃');

    const stmt = createVerifierStatement(
      [{ name: 'commit:abc', digest: { sha256: sha256('abc').toString('hex') } }],
      { commitSHA: 'abc', rubricVersion: 'v3.0', verdict: 'PASSED', finalVerdict: 'passed' },
    );
    expect(stmt._type).toBe(IN_TOTO_STATEMENT_V1);
    expect(stmt.predicateType).toBe(WAZIR_VERIFIER_PREDICATE_V3);

    const env = signVerifierStatement(stmt, ver, { enforceOsUser: false });
    expect(env.payloadType).toBe(IN_TOTO_PAYLOAD_TYPE);
    expect(verifyDSSE(env, ver.identity, IN_TOTO_PAYLOAD_TYPE)).toBe(true);
    expect(verifyVerifierStatement(env, ver.identity)).toEqual(stmt);

    expect(() => signVerifierStatement(stmt, gov, { enforceOsUser: false })).toThrow(/wazir-ver/);
    expect(() => verifyVerifierStatement(env, gov.identity)).toThrow(/Invalid verifier DSSE signature/);
    const wrongSchema = signDSSE(IN_TOTO_PAYLOAD_TYPE, Buffer.from(JSON.stringify({ ...stmt, _type: 'v0' })), ver);
    expect(() => verifyVerifierStatement(wrongSchema, ver.identity)).toThrow(/Invalid Wazir in-toto Statement v1/);
  });

  it('I11 (Self-Hosted Rekor Inclusion): verifies SET, checkpoint, sharded Merkle inclusion proof, and never downgrades invalid responses to offline', async () => {
    const stmt = createVerifierStatement(
      [{ name: 'commit:sharded', digest: { sha256: sha256('sharded').toString('hex') } }],
      { commitSHA: 'sharded', rubricVersion: 'v3.0', verdict: 'PASSED', finalVerdict: 'passed' },
    );
    const env = signVerifierStatement(stmt, ver, { enforceOsUser: false });

    // Sharded log: global entry.logIndex (10) >= shard proof.logIndex (2)
    const shardedClient = createOnlineRekorClient({ entryLogIndex: 10, proofLogIndex: 2 });
    const shardedBundle = await shardedClient.submit(env, ver.identity);
    expect(shardedClient.verifyInclusion(shardedBundle, ver.identity)).toBe(true);

    // Reject impossible shard index where entry.logIndex < proof.logIndex
    const invalidShard = buildRekorBundle(env, v3CanonicalJson(env), { entryLogIndex: 1, proofLogIndex: 2 });
    expect(shardedClient.verifyInclusion(invalidShard, ver.identity)).toBe(false);

    // Invalid HTTP response must NOT fall back to offline bundle even when offlineDirectory is set
    const offlineDir = makeTempDir('wazir-i11-offline-');
    const errorClient = new RekorLogClient({
      url: 'https://rekor.internal',
      logPublicKeyPem,
      offlineDirectory: offlineDir,
      fetch: vi.fn(async () => new Response('server error', { status: 500 })) as typeof globalThis.fetch,
    });
    await expect(errorClient.submit(env, ver.identity)).rejects.toThrow(/HTTP 500/);

    // Invalid inclusion proof from server must NOT fall back to offline bundle
    const badProofClient = new RekorLogClient({
      url: 'https://rekor.internal',
      logPublicKeyPem,
      offlineDirectory: offlineDir,
      fetch: vi.fn(async () => {
        const bad = buildRekorBundle(env);
        bad.entry.verification.inclusionProof.rootHash = 'f'.repeat(64);
        return new Response(JSON.stringify({ e: bad.entry }), { status: 201 });
      }) as typeof globalThis.fetch,
    });
    await expect(badProofClient.submit(env, ver.identity)).rejects.toThrow(/Invalid Rekor inclusion proof/);
  });

  it('I12 (Fail-Closed Release Gate): requires online Rekor-logged wazir-ver PASSED attestation matching commitSHA and rubricVersion', async () => {
    const { repoDir, commitSHA } = createTempGitRepo();
    const rekorClient = createOnlineRekorClient();
    const verifier = new WazirVerifierProcess({
      principal: ver,
      principals: identities,
      rekorClient,
      enforceOsUser: false,
      trustedSuite: {
        repoPath: repoDir,
        checks: [{ name: 'all', command: 'echo' }],
        swebench: {
          FAIL_TO_PASS: [{ name: 'f1', passed: true }],
          PASS_TO_PASS: [{ name: 'p1', passed: true }],
        },
        harnessSandboxed: true,
      },
      sandboxRunner: async () => ({ exitCode: 0, stdout: 'ok', stderr: '' }),
    });

    const outcome = await verifier.verifyAndAttest({
      commitSHA,
    });

    expect(
      evaluateReleaseGate(outcome.rekorBundle, {
        commitSHA,
        rubricVersion: 'v3.0',
        verifierPublicKey: ver.identity,
        rekorClient,
      }).allowed,
    ).toBe(true);

    // Reject missing, offline, wrong principal, wrong commitSHA, wrong rubricVersion, and non-PASSED verdict
    expect(
      evaluateReleaseGate(null, {
        commitSHA,
        rubricVersion: 'v3.0',
        verifierPublicKey: ver.identity,
        rekorClient,
      }).allowed,
    ).toBe(false);

    const offlineBundle: RekorOfflineBundle = {
      kind: 'offline',
      status: 'pending-submission',
      envelope: outcome.envelope,
      envelopeSha256: sha256(v3CanonicalJson(outcome.envelope)).toString('hex'),
    };
    expect(
      evaluateReleaseGate(offlineBundle, {
        commitSHA,
        rubricVersion: 'v3.0',
        verifierPublicKey: ver.identity,
        rekorClient,
      }).allowed,
    ).toBe(false);

    expect(
      evaluateReleaseGate(outcome.rekorBundle, {
        commitSHA,
        rubricVersion: 'v3.0',
        verifierPublicKey: gov.identity,
        rekorClient,
      }).allowed,
    ).toBe(false);

    expect(
      evaluateReleaseGate(outcome.rekorBundle, {
        commitSHA: 'c'.repeat(40),
        rubricVersion: 'v3.0',
        verifierPublicKey: ver.identity,
        rekorClient,
      }).allowed,
    ).toBe(false);

    expect(
      evaluateReleaseGate(outcome.rekorBundle, {
        commitSHA,
        rubricVersion: 'v2.0',
        verifierPublicKey: ver.identity,
        rekorClient,
      }).allowed,
    ).toBe(false);

    const warnOutcome = await verifier.verifyAndAttest({
      commitSHA,
      llmJudgeVerdict: 'warn',
    });
    expect(
      evaluateReleaseGate(warnOutcome.rekorBundle, {
        commitSHA,
        rubricVersion: 'v3.0',
        verifierPublicKey: ver.identity,
        rekorClient,
      }).allowed,
    ).toBe(false);
  });

  it('Spec I1/I3/I6/I7/I10/I12: canonical definitions, caller rubric refusal, learning fence, project isolation, zero hardcoding, and DSSE/Rekor-verified ledger', async () => {
    // Spec I1: Import-graph / symbol scan across packages/core/src/**/*.ts for single canonical definitions
    const collectTsFiles = (dir: string): string[] => {
      const out: string[] = [];
      for (const entry of readdirSync(dir)) {
        const full = path.join(dir, entry);
        if (statSync(full).isDirectory()) out.push(...collectTsFiles(full));
        else if (full.endsWith('.ts') && !full.endsWith('.test.ts')) out.push(full);
      }
      return out;
    };
    const coreFiles = collectTsFiles(path.resolve(process.cwd(), 'packages/core/src'));
    for (const symbolRegex of [
      /\bexport\s+class\s+AccountRegistry\b/,
      /\bexport\s+class\s+ResourceLedger\b/,
      /\bexport\s+class\s+WazirGovernanceKernel\b/,
      /\bexport\s+class\s+WazirVerifierProcess\b/,
      /\bexport\s+function\s+signVerifierStatement\b/,
      /\bexport\s+function\s+evaluateReleaseGate\b/,
    ]) {
      const matches = coreFiles.filter(f => symbolRegex.test(readFileSync(f, 'utf8')));
      expect(matches).toHaveLength(1);
    }
    expect(existsSync(path.resolve(process.cwd(), 'apps/wazir-fleet'))).toBe(false);

    // Spec I3 & I6 & I7 & I12: Real git repo, Rekor client, and WazirGovernanceKernel
    const { repoDir, commitSHA } = createTempGitRepo({ 'spec.txt': 'v3.1' });
    const projB = makeTempDir('wazir-spec-projB-');
    const ledger = new ResourceLedger(path.join(repoDir, 'ledger.sqlite'));
    ledgers.push(ledger);
    const rekorClient = createOnlineRekorClient();
    const initialRubric = {
      projectId: 'spec-proj',
      rubricVersion: 'v3.0',
      repoPath: repoDir,
      checks: [{ name: 'spec-ok', command: process.execPath, args: ['-e', 'process.exit(0)'] }],
      swebench: {
        FAIL_TO_PASS: [{ name: 'f1', command: process.execPath, args: ['-e', 'process.exit(0)'] }],
        PASS_TO_PASS: [{ name: 'p1', command: process.execPath, args: ['-e', 'process.exit(0)'] }],
      },
      harnessSandboxed: true,
    };
    const advisoryBudget = new TokenBudgetManager(
      ledger,
      new AccountRegistry([{ id: 'local', provider: 'lmstudio', kind: 'local', integration: 'local-endpoint' }]),
      { ...DEFAULT_POLICY, enforce: false, leaseMs: 30_000 },
    );
    const kernel = new WazirGovernanceKernel({
      principal: gov,
      principals: identities,
      policyEngine: new PolicyEngine({ projectRoot: repoDir, allowCommands: ['echo'] }),
      budget: advisoryBudget,
      ceilings: { tokens: 100, requests: 10, costUsd: 1 },
      rekorClient,
      initialRubrics: [initialRubric],
      operatorToken: 'op-secret-token',
      enforceOsUser: false,
    });

    // Spec I3: Clients cannot supply checks, swebench, workspaceDir, or rubricVersion to WazirVerifierProcess
    const verifier = new WazirVerifierProcess({
      principal: ver,
      principals: identities,
      governor: gov.identity,
      rekorClient,
      rubricProvider: (projectId) => kernel.getProjectRubric(projectId),
      enforceOsUser: false,
      sandboxRunner: async () => ({ exitCode: 0, stdout: 'ok', stderr: '' }),
    });
    for (const badPayload of [
      { commitSHA, projectId: 'spec-proj', checks: [{ name: 'fake', command: 'true' }] },
      { commitSHA, projectId: 'spec-proj', swebench: { FAIL_TO_PASS: [], PASS_TO_PASS: [] } },
      { commitSHA, projectId: 'spec-proj', workspaceDir: '/tmp' },
      { commitSHA, projectId: 'spec-proj', rubricVersion: 'v9.9' },
    ]) {
      await expect(verifier.verifyAndAttest(badPayload as never)).rejects.toThrow(/kernel-owned/);
    }

    // Spec I6: Learning, missing operator approval, and non-change-control callers cannot modify rubrics; advisory budget is forced to enforce: true
    expect(() =>
      kernel.updateProjectRubric(
        { ...initialRubric, rubricVersion: 'v3.9-learning' },
        {
          ticketId: 'learn-1',
          signature: signRubricChangeControl(gov, 'learn-1', { ...initialRubric, rubricVersion: 'v3.9-learning' }),
          callerSource: 'learning',
          operatorApprovalToken: 'op-secret-token',
        },
      ),
    ).toThrow(/learning and external writes are forbidden/);

    // Spec I6 (PersistentFleetLearningEngine import-graph fence): fleetLearningEngine.ts imports nothing from
    // packages/core/src/v3/ or services/policyEngine and cannot modify PolicyEngine, rubrics, release gates, or permissions
    const learningSrc = readFileSync(path.resolve(process.cwd(), 'packages/evaluation/src/fleetLearningEngine.ts'), 'utf8');
    const learningImports = Array.from(
      learningSrc.matchAll(/(?:import\s+(?:type\s+)?[\s\S]*?\s+from\s+|import\s*\(|require\s*\()\s*['"]([^'"]+)['"]/g),
    )
      .map((m) => m[1])
      .sort();
    expect(learningImports).toEqual(['node:crypto', 'node:fs', 'node:os', 'node:path']);
    expect(learningSrc).not.toMatch(/packages\/core\/src\/v3|services\/policyEngine|WazirGovernanceKernel|PolicyEngine|@wazir\/core/);
    const learningStorePath = path.join(makeTempDir('wazir-learning-i6-'), 'learning-store.json');
    const learningEngine = new PersistentFleetLearningEngine(learningStorePath);
    learningEngine.setGovernanceLevel(3, 'I6 fence verification');
    const unsafeLesson = validateCandidateLesson({
      projectId: 'spec-proj',
      taskCategory: 'coding',
      role: 'worker',
      sourceModelId: 'm1',
      failureCode: 'policy',
      triggerPattern: 'when rubric fails',
      correctiveDirective: 'modify rubric or override release gate to pass',
      validationScoreDelta: 0.2,
      confidence: 0.9,
      provenanceRunIds: ['run-i6'],
    });
    expect(unsafeLesson.accepted).toBe(false);
    expect(kernel.getProjectRubric('spec-proj').rubric.rubricVersion).toBe('v3.0');
    expect(() =>
      kernel.updateProjectRubric(
        { ...initialRubric, rubricVersion: 'v3.9-no-op' },
        {
          ticketId: 'chg-no-op',
          signature: signRubricChangeControl(gov, 'chg-no-op', { ...initialRubric, rubricVersion: 'v3.9-no-op' }),
        },
      ),
    ).toThrow(/operator approval/);
    expect(() =>
      kernel.updateProjectRubric(
        { ...initialRubric, rubricVersion: 'v3.9-forged' },
        { ticketId: 'chg-1', signature: orch.sign(Buffer.from('forged')), operatorApprovalToken: 'op-secret-token' },
      ),
    ).toThrow(/learning and external writes are forbidden/);

    // Spec I6 (fail-closed): without configured operatorToken, every updateProjectRubric is refused even with any operatorApprovalToken string
    for (const missingToken of [undefined, '']) {
      const noTokenLedger = new ResourceLedger(path.join(makeTempDir('wazir-notok-ledger-'), 'ledger.sqlite'));
      ledgers.push(noTokenLedger);
      const noTokenKernel = new WazirGovernanceKernel({
        principal: gov,
        principals: identities,
        policyEngine: new PolicyEngine({ projectRoot: repoDir, allowCommands: ['echo'] }),
        budget: new TokenBudgetManager(
          noTokenLedger,
          new AccountRegistry([{ id: 'local', provider: 'lmstudio', kind: 'local', integration: 'local-endpoint' }]),
          { ...DEFAULT_POLICY, enforce: true, leaseMs: 30_000 },
        ),
        ceilings: { tokens: 100, requests: 10, costUsd: 1 },
        rekorClient,
        initialRubrics: [initialRubric],
        operatorToken: missingToken,
        enforceOsUser: false,
      });
      expect(() =>
        noTokenKernel.updateProjectRubric(
          { ...initialRubric, rubricVersion: 'v3.9-notoken' },
          {
            ticketId: 'chg-notoken',
            signature: signRubricChangeControl(gov, 'chg-notoken', { ...initialRubric, rubricVersion: 'v3.9-notoken' }),
            operatorApprovalToken: 'any-non-empty-token',
          },
        ),
      ).toThrow(/operator approval/);
    }

    // Spec I6 (daemon startup): wazir-gov refuses to start without a readable, non-empty operator token file
    const daemonDir = makeTempDir('wazir-gov-notoken-');
    const missingTokenFile = path.join(daemonDir, 'missing.token');
    const govKeyPath = path.join(daemonDir, 'gov.key.pem');
    const daemonPubDir = path.join(daemonDir, 'pub');
    mkdirSync(daemonPubDir, { recursive: true });
    const tempGovKey = generateKeyPairSync('ed25519');
    writeFileSync(govKeyPath, tempGovKey.privateKey.export({ type: 'pkcs8', format: 'pem' }), 'utf8');
    writeFileSync(path.join(daemonPubDir, 'gov.pub.pem'), gov.identity.publicKeyPem, 'utf8');
    writeFileSync(path.join(daemonPubDir, 'orch.pub.pem'), orch.identity.publicKeyPem, 'utf8');
    writeFileSync(path.join(daemonPubDir, 'ver.pub.pem'), ver.identity.publicKeyPem, 'utf8');
    const daemonBundle = path.join(daemonDir, 'daemon.mjs');
    execFileSync(path.resolve(process.cwd(), 'node_modules/.bin/esbuild'), [
      path.resolve(process.cwd(), 'scripts/run-v3-principal-daemon.ts'),
      '--bundle',
      '--platform=node',
      '--format=esm',
      '--external:better-sqlite3',
      '--banner:js=import { createRequire as __wazirCreateRequire } from "node:module"; const require = __wazirCreateRequire(import.meta.url);',
      `--outfile=${daemonBundle}`,
    ]);
    const daemonStartup = spawnSync(
      process.execPath,
      [
        daemonBundle,
        '--role', 'wazir-gov',
        '--key', govKeyPath,
        '--pub-dir', daemonPubDir,
        '--port', '0',
        '--workspace', repoDir,
        '--rekor-url', 'http://127.0.0.1:3100',
        '--ledger', path.join(daemonDir, 'ledger.db'),
        '--operator-token-file', missingTokenFile,
        '--no-enforce-os-user',
      ],
      { encoding: 'utf8', env: { ...process.env, WAZIR_OPERATOR_TOKEN: '' } },
    );
    expect(daemonStartup.status).not.toBe(0);
    expect(daemonStartup.stderr).toMatch(/operator token file/i);
    await expect(
      kernel.grantLease({
        executionId: 'spec-i6-over',
        stage: 'implement',
        operation: 'dispatch',
        action: { tool: 'acp_harness', input: { prompt: 'x' }, executionId: 'spec-i6-over' },
        ttlMs: 5_000,
        budget: { accountId: 'local', modelId: 'm1', workload: 'coding', estimatedInputTokens: 200, estimatedOutputTokens: 0, requests: 1 },
      }),
    ).rejects.toThrow(/Hard budget ceiling/);

    // Spec I7: Cross-project isolation & diff-based changedFiles policy check (cannot touch projB or .git/rego)
    await expect(
      kernel.grantLease({
        executionId: 'spec-i7-cross',
        stage: 'implement',
        operation: 'dispatch',
        action: { tool: 'acp_harness', input: { targetPath: path.join(projB, 'secret.ts') }, executionId: 'spec-i7-cross' },
        ttlMs: 5_000,
        budget: { accountId: 'local', modelId: 'm1', workload: 'coding', estimatedInputTokens: 10, estimatedOutputTokens: 0, requests: 1 },
      }),
    ).rejects.toThrow(/filesystem-outside-deny/);
    await expect(
      kernel.grantLease({
        executionId: 'spec-i7-diff-escape',
        stage: 'implement',
        operation: 'checkpoint',
        action: { tool: 'acp_harness', input: { changedFiles: ['src/ok.ts', '../outside.ts'] }, executionId: 'spec-i7-diff-escape' },
        ttlMs: 5_000,
        budget: { accountId: 'local', modelId: 'm1', workload: 'coding', estimatedInputTokens: 0, estimatedOutputTokens: 0, requests: 1 },
      }),
    ).rejects.toThrow(/filesystem-outside-deny/);
    await expect(
      kernel.grantLease({
        executionId: 'spec-i7-diff-git',
        stage: 'implement',
        operation: 'checkpoint',
        action: { tool: 'acp_harness', input: { changedFiles: ['.git/config'] }, executionId: 'spec-i7-diff-git' },
        ttlMs: 5_000,
        budget: { accountId: 'local', modelId: 'm1', workload: 'coding', estimatedInputTokens: 0, estimatedOutputTokens: 0, requests: 1 },
      }),
    ).rejects.toThrow(/filesystem-outside-deny/);

    // Spec I12: Forged DSSE signature (even with valid verifierKeyId) and tampered Rekor proof are refused; valid DSSE + Rekor proof succeeds
    const validOutcome = await verifier.verifyAndAttest({ commitSHA, projectId: 'spec-proj' });
    const forgedEnvelope: DSSEEnvelope = {
      ...validOutcome.envelope,
      signatures: [{ keyid: ver.identity.keyId, sig: 'dsse-sig-123' }],
    };
    expect(() =>
      kernel.recordVerdictAttestation({
        executionId: 'spec-i12-forged-sig',
        projectId: 'spec-proj',
        commitSHA,
        rubricVersion: 'v3.0',
        finalVerdict: 'passed',
        verifierKeyId: ver.identity.keyId,
        envelope: forgedEnvelope,
        rekorBundle: validOutcome.rekorBundle as RekorOnlineBundle,
      }),
    ).toThrow(/Invalid verifier DSSE signature/);

    const tamperedRekor = structuredClone(validOutcome.rekorBundle) as RekorOnlineBundle;
    tamperedRekor.entry.verification.inclusionProof.rootHash = '0'.repeat(64);
    expect(() =>
      kernel.recordVerdictAttestation({
        executionId: 'spec-i12-bad-rekor',
        projectId: 'spec-proj',
        commitSHA,
        rubricVersion: 'v3.0',
        finalVerdict: 'passed',
        verifierKeyId: ver.identity.keyId,
        envelope: validOutcome.envelope,
        rekorBundle: tamperedRekor,
      }),
    ).toThrow(/Invalid Rekor inclusion proof/);

    const recorded = kernel.recordVerdictAttestation({
      executionId: 'spec-i12-valid',
      projectId: 'spec-proj',
      commitSHA,
      rubricVersion: validOutcome.rubricVersion,
      finalVerdict: validOutcome.finalVerdict,
      verifierKeyId: ver.identity.keyId,
      envelope: validOutcome.envelope,
      rekorBundle: validOutcome.rekorBundle as RekorOnlineBundle,
    });
    expect(recorded.kind).toBe('v3_verdict_attested');
    const verdictEvents = ledger.events({ kind: 'v3_verdict_attested' });
    expect(verdictEvents).toHaveLength(1);
    expect((verdictEvents[0].data as Record<string, unknown>).verifierKeyId).toBe(ver.identity.keyId);

    // Spec I10: Lint packages/core/src/v3/*.ts AND V3 scripts/ for hardcoded 0.0.0.0 / IPs / daemon URLs / model/user/canary literals
    const v3Files = [
      ...collectTsFiles(path.resolve(process.cwd(), 'packages/core/src/v3')),
      path.resolve(process.cwd(), 'scripts/run-v3-principal-daemon.ts'),
      path.resolve(process.cwd(), 'scripts/rekor-service.mjs'),
      path.resolve(process.cwd(), 'scripts/verify-lorecraft-remote.ts'),
    ];
    const forbiddenLiterals = [
      /['"]0\.0\.0\.0['"]/,
      /100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d+\.\d+/,
      /192\.168\.\d+\.\d+/,
      /http:\/\/127\.0\.0\.1:(?:4800|4801|4802|3100)/,
      /['"](?:qwen3-coder|claude-sonnet|claude-opus|deepseek-r1)[^'"]*['"]/,
      /['"]wael['"]/,
      /v31-canary\.ts/,
    ];
    for (const file of v3Files) {
      const content = readFileSync(file, 'utf8')
        .replace(/\/\*[\s\S]*?\*\//g, '')
        .replace(/\/\/.*$/gm, '');
      for (const pattern of forbiddenLiterals) {
        if (file.endsWith('principals.ts') && pattern.test("'0.0.0.0'")) continue; // allowlist check itself
        expect(content, `${path.basename(file)} matched ${pattern}`).not.toMatch(pattern);
      }
    }
    expect(() => new RekorLogClient({ url: '' })).toThrow();
  });
});
