import { afterEach, describe, expect, it, vi } from 'vitest';
import { execFileSync } from 'node:child_process';
import { createHash, generateKeyPairSync, sign } from 'node:crypto';
import { existsSync, mkdirSync, mkdtempSync, realpathSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  AcpHarnessDriver,
  PINNED_DEEPSEEK_HARNESS_DESCRIPTOR,
  RekorLogClient,
  WazirGovernanceKernel,
  WazirVerifierProcess,
  applyMonotoneDownJudge,
  createPrincipal,
  decodeBase64,
  evaluateRegoRubric,
  evaluateReleaseGate,
  evaluateSWEBenchGrade,
  resolveContainedWorktreePath,
  sanitizedSandboxEnv,
  v3CanonicalJson,
  verifyVerifierStatement,
  type AcpSanitizedEvent,
  type AcpTransport,
  type DSSEEnvelope,
  type LeaseRequest,
  type RekorEntry,
} from '../../packages/core/src/v3/index.js';
import { PolicyEngine } from '../../packages/core/src/services/policyEngine.js';
import { AccountRegistry, DEFAULT_POLICY, ResourceLedger, TokenBudgetManager } from '../../packages/core/src/resources/index.js';

const gov = createPrincipal('wazir-gov', 61001);
const orch = createPrincipal('wazir-orch', 61002);
const ver = createPrincipal('wazir-ver', 61003);
const identities = [gov.identity, orch.identity, ver.identity];

const tempDirs: string[] = [];
const ledgers: ResourceLedger[] = [];

const makeTempDir = (prefix = 'wazir-v3-wave34-'): string => {
  const dir = mkdtempSync(path.join(os.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
};

function createTempGitRepo(files: Record<string, string> = { 'marker.txt': 'v3' }): { repoDir: string; commitSHA: string } {
  const repoDir = makeTempDir('wazir-git-repo-');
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

const logKeys = generateKeyPairSync('ec', { namedCurve: 'P-256' });
const logPublicKeyPem = logKeys.publicKey.export({ type: 'spki', format: 'pem' }).toString();

function createMockRekorClient(): RekorLogClient {
  const fetcher = vi.fn(async (_url: string | URL | Request, init?: RequestInit) => {
    const req = JSON.parse(init!.body as string) as {
      spec: { proposedContent: { envelope: string; verifiers: string[] } };
    };
    const envelopeJson = req.spec.proposedContent.envelope;
    const env = JSON.parse(envelopeJson) as DSSEEnvelope;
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
      integratedTime: 1_790_000_100,
      logID: sha256(logKeys.publicKey.export({ type: 'spki', format: 'der' })).toString('hex'),
      logIndex: 0,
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

    return new Response(JSON.stringify({ 'entry-0': entry }), {
      status: 201,
      headers: { 'content-type': 'application/json' },
    });
  });

  return new RekorLogClient({
    url: 'https://rekor.internal',
    logPublicKeyPem,
    fetch: fetcher as typeof globalThis.fetch,
  });
}

function createKernel(projectRoot: string): WazirGovernanceKernel {
  const ledger = new ResourceLedger(path.join(projectRoot, 'ledger.sqlite'));
  ledgers.push(ledger);
  const accounts = new AccountRegistry([
    {
      id: 'local-deepseek',
      provider: 'lmstudio',
      kind: 'local',
      integration: 'local-endpoint',
    },
  ]);
  const budget = new TokenBudgetManager(ledger, accounts, { ...DEFAULT_POLICY, enforce: true, leaseMs: 60_000 });
  const policyEngine = new PolicyEngine({ projectRoot, allowCommands: ['echo'] });
  return new WazirGovernanceKernel({
    principal: gov,
    principals: identities,
    policyEngine,
    budget,
    ceilings: { tokens: 100_000, requests: 20, costUsd: 10 },
    enforceOsUser: false,
  });
}

describe('Wazir V3 Verifier Process', () => {
  it('re-runs deterministic checks in an isolated git worktree and ignores harness-reported results', async () => {
    const { repoDir, commitSHA } = createTempGitRepo({ 'marker.txt': 'v3' });
    const rekorClient = createMockRekorClient();
    const observedSandboxDirs: string[] = [];
    const observedEnvs: Record<string, string>[] = [];

    process.env.WAZIR_PRIVATE_TEST_SECRET = 'super-secret-value';
    try {
      const verifier = new WazirVerifierProcess({
        principal: ver,
        principals: identities,
        rekorClient,
        enforceOsUser: false,
        trustedSuite: {
          repoPath: repoDir,
          checks: [
            { name: 'build', command: 'npm', args: ['run', 'build'] },
            { name: 'unit-tests', command: 'npm', args: ['test'] },
          ],
          swebench: {
            FAIL_TO_PASS: [{ name: 'fix_bug', passed: true }],
            PASS_TO_PASS: [{ name: 'existing_ok', passed: true }],
          },
          harnessSandboxed: true,
        },
        sandboxRunner: async (check, ctx) => {
          observedSandboxDirs.push(ctx.sandboxDir);
          observedEnvs.push(ctx.env);
          expect(existsSync(path.join(ctx.sandboxDir, 'marker.txt'))).toBe(true);
          expect(ctx.sandboxDir).not.toBe(repoDir);
          // Even though harness reported passed: true, the real check fails here
          return check.name === 'unit-tests'
            ? { exitCode: 1, stdout: '', stderr: 'assertion failed' }
            : { exitCode: 0, stdout: 'ok', stderr: '' };
        },
      });

      const outcome = await verifier.verifyAndAttest({
        commitSHA,
        llmJudgeVerdict: 'passed',
        harnessReported: { passed: true, verdict: 'passed' },
      });

      expect(observedSandboxDirs).toHaveLength(2);
      expect(existsSync(observedSandboxDirs[0])).toBe(false);
      expect(observedEnvs[0].WAZIR_VERIFIER_SANDBOX).toBe('1');
      expect(observedEnvs[0].WAZIR_PRIVATE_TEST_SECRET).toBeUndefined();
      expect(outcome.deterministicVerdict).toBe('failed');
      expect(outcome.regoVerdict).toBe('failed');
      expect(outcome.finalVerdict).toBe('failed');
      expect(outcome.rekorBundle.kind).toBe('rekor');

      // Rejects caller-supplied checks, empty/short SHAs, and non-git repository
      await expect(
        verifier.verifyAndAttest({ commitSHA, checks: [{ name: 'x', command: 'true' }] } as never),
      ).rejects.toThrow(/kernel-owned/);
      await expect(verifier.verifyAndAttest({ commitSHA: '' })).rejects.toThrow(/40-character/);
      await expect(verifier.verifyAndAttest({ commitSHA: 'deadbeef' })).rejects.toThrow(/40-character/);

      const nonGitDir = makeTempDir('wazir-nongit-');
      const nonGitVerifier = new WazirVerifierProcess({
        principal: ver,
        principals: identities,
        rekorClient,
        enforceOsUser: false,
        trustedSuite: { repoPath: nonGitDir, checks: [{ name: 'x', command: 'true' }] },
      });
      await expect(nonGitVerifier.verifyAndAttest({ commitSHA })).rejects.toThrow(/not a valid git repository/);
    } finally {
      delete process.env.WAZIR_PRIVATE_TEST_SECRET;
    }
  });

  it('evaluates the Rego rubric and supports injected OPA WASM evaluators', async () => {
    const rubricPath = path.resolve(process.cwd(), 'packages/policies/rego/wazir-v3-rubric.rego');
    const pass = await evaluateRegoRubric(
      {
        deterministic_passed: true,
        swebench_passed: true,
        harness_sandboxed: true,
        rubric_version: 'v3.0',
        blocking_violations: [],
      },
      { rubricPath },
    );
    expect(pass).toEqual({ allow: true, denyReasons: [], verdict: 'passed' });

    const fail = await evaluateRegoRubric(
      {
        deterministic_passed: false,
        swebench_passed: false,
        harness_sandboxed: false,
        rubric_version: 'v2.0',
        blocking_violations: ['secret-leak'],
      },
      { rubricPath },
    );
    expect(fail.allow).toBe(false);
    expect(fail.verdict).toBe('failed');
    expect(fail.denyReasons).toEqual([
      'deterministic test failed',
      'swebench test failed',
      'harness not sandboxed',
      'rubric version not v3.0',
      'blocking violations present',
    ]);

    const injected = await evaluateRegoRubric(
      {
        deterministic_passed: true,
        swebench_passed: true,
        harness_sandboxed: true,
        rubric_version: 'v3.0',
        blocking_violations: [],
      },
      {
        opaEvaluator: {
          evaluate: async () => ({ allow: false, denyReasons: ['custom opa wasm deny'], verdict: 'passed' }),
        },
      },
    );
    expect(injected).toEqual({ allow: false, denyReasons: ['custom opa wasm deny'], verdict: 'failed' });
  });

  it('enforces SWE-bench FAIL_TO_PASS and PASS_TO_PASS zero-regression grading', () => {
    expect(
      evaluateSWEBenchGrade({
        FAIL_TO_PASS: [{ name: 'test_fix', passed: true }],
        PASS_TO_PASS: [{ name: 'test_core', passed: true }],
      }),
    ).toEqual({
      passed: true,
      failToPassPassed: true,
      passToPassPassed: true,
      failedTests: [],
      regressedTests: [],
    });

    const failedFix = evaluateSWEBenchGrade({
      FAIL_TO_PASS: [{ name: 'test_fix', passed: false }],
      PASS_TO_PASS: [{ name: 'test_core', passed: true }],
    });
    expect(failedFix.passed).toBe(false);
    expect(failedFix.failedTests).toEqual(['test_fix']);

    const regression = evaluateSWEBenchGrade({
      FAIL_TO_PASS: [{ name: 'test_fix', passed: true }],
      PASS_TO_PASS: [{ name: 'test_core', passed: false }],
    });
    expect(regression.passed).toBe(false);
    expect(regression.regressedTests).toEqual(['test_core']);

    const emptyFix = evaluateSWEBenchGrade({
      FAIL_TO_PASS: [],
      PASS_TO_PASS: [{ name: 'test_core', passed: true }],
    });
    expect(emptyFix.passed).toBe(false);
  });

  it('enforces monotone-down LLM judge and never raises failed to passed or warn', () => {
    expect(applyMonotoneDownJudge('failed', 'passed', 'passed')).toBe('failed');
    expect(applyMonotoneDownJudge('passed', 'failed', 'passed')).toBe('failed');
    expect(applyMonotoneDownJudge('failed', 'failed', 'warn')).toBe('failed');
    expect(applyMonotoneDownJudge('warn', 'passed', 'passed')).toBe('warn');
    expect(applyMonotoneDownJudge('passed', 'passed', 'warn')).toBe('warn');
    expect(applyMonotoneDownJudge('passed', 'passed', 'failed')).toBe('failed');
    expect(applyMonotoneDownJudge('passed', 'passed', 'passed')).toBe('passed');
  });

  it('signs DSSE/in-toto v1 attestation, logs in Rekor, and enforces release gate', async () => {
    const rekorClient = createMockRekorClient();
    const { repoDir, commitSHA } = createTempGitRepo();
    const verifier = new WazirVerifierProcess({
      principal: ver,
      principals: identities,
      rekorClient,
      enforceOsUser: false,
      trustedSuite: {
        repoPath: repoDir,
        checks: [{ name: 'test', command: 'echo', args: ['ok'] }],
        swebench: {
          FAIL_TO_PASS: [{ name: 'f2p_1', passed: true }],
          PASS_TO_PASS: [{ name: 'p2p_1', passed: true }],
        },
        harnessSandboxed: true,
      },
      sandboxRunner: async () => ({ exitCode: 0, stdout: 'ok', stderr: '' }),
    });

    const outcome = await verifier.verifyAndAttest({
      commitSHA,
      llmJudgeVerdict: 'passed',
    });

    expect(outcome.finalVerdict).toBe('passed');
    const verifiedStatement = verifyVerifierStatement(outcome.envelope, ver.identity);
    expect(verifiedStatement.predicate.verdict).toBe('PASSED');

    const gatePass = evaluateReleaseGate(outcome.rekorBundle, {
      commitSHA,
      rubricVersion: 'v3.0',
      verifierPublicKey: ver.identity,
      rekorClient,
    });
    expect(gatePass.allowed).toBe(true);
    expect(gatePass.reasons).toEqual([]);

    const gateWrongCommit = evaluateReleaseGate(outcome.rekorBundle, {
      commitSHA: 'c'.repeat(40),
      rubricVersion: 'v3.0',
      verifierPublicKey: ver.identity,
      rekorClient,
    });
    expect(gateWrongCommit.allowed).toBe(false);
    expect(gateWrongCommit.reasons[0]).toMatch(/Commit SHA mismatch/);

    const gateWrongRubric = evaluateReleaseGate(outcome.rekorBundle, {
      commitSHA,
      rubricVersion: 'v2.9',
      verifierPublicKey: ver.identity,
      rekorClient,
    });
    expect(gateWrongRubric.allowed).toBe(false);
    expect(gateWrongRubric.reasons[0]).toMatch(/Rubric version mismatch/);

    const gateWrongPrincipal = evaluateReleaseGate(outcome.rekorBundle, {
      commitSHA,
      rubricVersion: 'v3.0',
      verifierPublicKey: gov.identity,
      rekorClient,
    });
    expect(gateWrongPrincipal.allowed).toBe(false);

    const offlineDir = makeTempDir('wazir-offline-');
    const offlineClient = new RekorLogClient({ offline: true, offlineDirectory: offlineDir });
    const offlineBundle = await offlineClient.submit(outcome.envelope, ver.identity);
    const gateOffline = evaluateReleaseGate(offlineBundle, {
      commitSHA,
      rubricVersion: 'v3.0',
      verifierPublicKey: ver.identity,
      rekorClient,
    });
    expect(gateOffline.allowed).toBe(false);
    expect(gateOffline.reasons[0]).toMatch(/logged in Rekor/);

    // Warn verdict must also be rejected by release gate
    const warnOutcome = await verifier.verifyAndAttest({
      commitSHA,
      llmJudgeVerdict: 'warn',
    });
    expect(warnOutcome.finalVerdict).toBe('warn');
    const gateWarn = evaluateReleaseGate(warnOutcome.rekorBundle, {
      commitSHA,
      rubricVersion: 'v3.0',
      verifierPublicKey: ver.identity,
      rekorClient,
    });
    expect(gateWarn.allowed).toBe(false);
    expect(gateWarn.reasons[0]).toMatch(/not PASSED/);
  });
});

describe('ACP Untrusted Harness Driver (Pinned DeepSeek Harness)', () => {
  it('enforces worktree containment and rejects .., outside-root, null-byte, and symlink escapes', () => {
    const root = makeTempDir('wazir-wt-');
    const outside = makeTempDir('wazir-out-');
    mkdirSync(path.join(root, 'src'), { recursive: true });
    writeFileSync(path.join(root, 'src', 'index.ts'), 'export {};');
    writeFileSync(path.join(outside, 'secret.txt'), 'nope');
    symlinkSync(path.join(outside, 'secret.txt'), path.join(root, 'src', 'escape-link.ts'));

    const contained = resolveContainedWorktreePath(root, 'src/index.ts');
    expect(contained.startsWith(realpathSync(root))).toBe(true);
    expect(contained.endsWith(path.join('src', 'index.ts'))).toBe(true);

    expect(() => resolveContainedWorktreePath(root, '../outside')).toThrow(/escape/);
    expect(() => resolveContainedWorktreePath(root, 'src/../../etc/passwd')).toThrow(/escape/);
    expect(() => resolveContainedWorktreePath(root, path.join(outside, 'secret.txt'))).toThrow(/escape/);
    expect(() => resolveContainedWorktreePath(root, 'src/escape-link.ts')).toThrow(/escape/);
    expect(() => resolveContainedWorktreePath(root, 'src/\0bad.ts')).toThrow(/Invalid/);
  });

  it('requires a valid wazir-gov LeaseGrant, treats output as untrusted, and never exposes keys', async () => {
    const root = makeTempDir('wazir-acp-');
    const kernel = createKernel(root);
    const startSessionSpy = vi.fn();

    const transport: AcpTransport = {
      startSession: async input => {
        startSessionSpy(input);
        expect(input.env.WAZIR_UNTRUSTED_HARNESS).toBe('1');
        expect(JSON.stringify(input)).not.toContain('PRIVATE KEY');
        expect(JSON.stringify(input)).not.toContain(gov.identity.keyId);
        expect(JSON.stringify(input)).not.toContain(ver.identity.keyId);
        return {
          sessionId: 'acp-sess-1',
          sendPrompt: async (_prompt, onEvent) => {
            onEvent({
              type: 'tool_call',
              path: 'src/app.ts',
              payload: {
                verdict: 'passed',
                leakedKey: '-----BEGIN PRIVATE KEY-----\nSECRET\n-----END PRIVATE KEY-----',
                publicKeyPem: ver.identity.publicKeyPem,
                note: `saw ${gov.identity.keyId}`,
              },
            });
          },
        };
      },
    };

    const driver = new AcpHarnessDriver({
      worktreeRoot: root,
      governor: gov.identity,
      orchestrator: orch.identity,
      governance: kernel,
      transport,
    });
    expect(driver.descriptor).toEqual(PINNED_DEEPSEEK_HARNESS_DESCRIPTOR);

    const request: LeaseRequest = {
      executionId: 'exec-acp-1',
      stage: 'implement',
      operation: 'dispatch',
      action: { tool: 'shell', input: { command: 'echo hello' }, executionId: 'exec-acp-1' },
      ttlMs: 30_000,
      budget: { accountId: 'local-deepseek', modelId: 'deepseek-r1', workload: 'routine', estimatedInputTokens: 100, estimatedOutputTokens: 50, requests: 1 },
    };

    const grant = await kernel.grantLease(request);

    // Tampered grant must fail closed before starting ACP session
    await expect(
      driver.runPrompt({
        context: request,
        grant: { ...grant, signature: 'bad-sig' },
        prompt: 'fix bug',
      }),
    ).rejects.toThrow(/LeaseGrant/);
    expect(startSessionSpy).not.toHaveBeenCalled();

    // Outside-root targetPath must fail closed before consuming lease or starting session
    await expect(
      driver.runPrompt({
        context: request,
        grant,
        prompt: 'fix bug',
        targetPath: '../../etc/passwd',
      }),
    ).rejects.toThrow(/escape/);
    expect(startSessionSpy).not.toHaveBeenCalled();

    const forwarded: AcpSanitizedEvent[] = [];
    const result = await driver.runPrompt({
      context: request,
      grant,
      prompt: 'fix bug',
      targetPath: 'src/app.ts',
      onEvent: ev => forwarded.push(ev),
    });

    expect(result.trusted).toBe(false);
    expect(result.events).toHaveLength(1);
    expect(forwarded[0].trusted).toBe(false);
    expect(forwarded[0].source).toBe('acp-untrusted-harness');
    expect(forwarded[0].payload.leakedKey).toBe('[REDACTED_PRIVATE_KEY]');
    expect(forwarded[0].payload.publicKeyPem).toBe('[REDACTED]');
    expect(forwarded[0].payload.note).toBe('saw [REDACTED]');

    // Replay of consumed grant must fail closed
    await expect(
      driver.runPrompt({
        context: request,
        grant,
        prompt: 'replay',
      }),
    ).rejects.toThrow(/fenced, consumed|denied/i);
  });

  it('rejects ACP harness events that attempt to reference paths outside the worktree', async () => {
    const root = makeTempDir('wazir-acp-escape-');
    const kernel = createKernel(root);

    const transport: AcpTransport = {
      startSession: async () => ({
        sessionId: 'acp-sess-escape',
        sendPrompt: async (_prompt, onEvent) => {
          onEvent({
            type: 'file_write',
            path: '../outside.txt',
            payload: { content: 'pwned' },
          });
        },
      }),
    };

    const driver = new AcpHarnessDriver({
      worktreeRoot: root,
      governor: gov.identity,
      orchestrator: orch.identity,
      governance: kernel,
      transport,
    });

    const request: LeaseRequest = {
      executionId: 'exec-acp-escape',
      stage: 'implement',
      operation: 'dispatch',
      action: { tool: 'shell', input: { command: 'echo hello' }, executionId: 'exec-acp-escape' },
      ttlMs: 30_000,
      budget: { accountId: 'local-deepseek', modelId: 'deepseek-r1', workload: 'routine', estimatedInputTokens: 100, estimatedOutputTokens: 50, requests: 1 },
    };
    const grant = await kernel.grantLease(request);

    await expect(
      driver.runPrompt({
        context: request,
        grant,
        prompt: 'write outside',
      }),
    ).rejects.toThrow(/escape/);
  });

  it('rejects symlink-to-outside/newfile traversal, strips arbitrary env vars, and binds commitSHA to git HEAD', async () => {
    const root = makeTempDir('wazir-acp-symlink-');
    const outside = makeTempDir('wazir-acp-outside-');
    symlinkSync(outside, path.join(root, 'escape-dir'));
    expect(() => resolveContainedWorktreePath(root, 'escape-dir/newfile.txt')).toThrow(/escape/);

    process.env.DEMO_PAT = 'ghp_secret_canary';
    try {
      const sandboxDir = makeTempDir('wazir-env-');
      const env = sanitizedSandboxEnv(sandboxDir);
      expect(env.DEMO_PAT).toBeUndefined();
      expect(env.HOME).toBe(sandboxDir);
      expect(env.TMPDIR).toBe(sandboxDir);
      expect(env.WAZIR_VERIFIER_SANDBOX).toBe('1');
    } finally {
      delete process.env.DEMO_PAT;
    }

    const repoDir = makeTempDir('wazir-git-ws-');
    execFileSync('git', ['init'], { cwd: repoDir });
    execFileSync('git', ['config', 'user.email', 'test@wazir.dev'], { cwd: repoDir });
    execFileSync('git', ['config', 'user.name', 'Wazir Test'], { cwd: repoDir });
    writeFileSync(path.join(repoDir, 'file.txt'), 'v3');
    execFileSync('git', ['add', '.'], { cwd: repoDir });
    execFileSync('git', ['commit', '-m', 'init'], { cwd: repoDir });
    const headSha = execFileSync('git', ['rev-parse', 'HEAD'], { cwd: repoDir, encoding: 'utf8' }).trim();

    const verifier = new WazirVerifierProcess({
      principal: ver,
      principals: identities,
      rekorClient: createMockRekorClient(),
      enforceOsUser: false,
      trustedSuite: {
        repoPath: repoDir,
        checks: [{ name: 'trusted-node', command: process.execPath, args: ['-e', 'process.exit(0)'] }],
        swebench: {
          FAIL_TO_PASS: [{ name: 'real-fix', command: process.execPath, args: ['-e', 'process.exit(1)'], passed: true }],
          PASS_TO_PASS: [{ name: 'reg', passed: true }],
        },
      },
    });

    // Mismatched commitSHA must fail closed before running checks
    await expect(
      verifier.verifyAndAttest({
        commitSHA: '0000000000000000000000000000000000000000',
      }),
    ).rejects.toThrow(/worktree|not a valid object|HEAD/i);

    // Matching commitSHA runs trustedSuite and ignores caller's `passed: true` boolean on failing SWE-bench test
    const outcome = await verifier.verifyAndAttest({
      commitSHA: headSha,
    });
    expect(outcome.sandboxChecks[0].name).toBe('trusted-node');
    expect(outcome.swebench.passed).toBe(false);
    expect(outcome.finalVerdict).toBe('failed');
  });
});
