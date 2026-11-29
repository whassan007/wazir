import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync } from 'node:fs';
import { cp, mkdtemp, rm } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';
import {
  createVerifierStatement,
  RekorLogClient,
  signVerifierStatement,
  verifyVerifierStatement,
  type DSSEEnvelope,
  type InTotoStatementV1,
  type RekorBundle,
} from './attestation.js';
import {
  assertPrincipalSeparation,
  v3CanonicalJson,
  type PrincipalIdentity,
  type WazirPrincipal,
} from './principals.js';

const execFileAsync = promisify(execFile);

export const VERIFIER_VERDICTS = ['failed', 'warn', 'passed'] as const;
export type VerifierVerdict = typeof VERIFIER_VERDICTS[number];

const VERDICT_RANK: Record<VerifierVerdict, number> = {
  failed: 0,
  warn: 1,
  passed: 2,
};

export const WAZIR_V3_RUBRIC_VERSION = 'v3.0';

export interface SandboxCheckCommand {
  name: string;
  command: string;
  args?: readonly string[];
  timeoutMs?: number;
}

export interface SandboxCheckResult {
  name: string;
  passed: boolean;
  exitCode: number;
  stdout: string;
  stderr: string;
  sandboxDir: string;
  bwrapCommand?: string;
}

export type SandboxCommandRunner = (
  check: SandboxCheckCommand,
  context: { sandboxDir: string; env: Record<string, string>; useBubblewrap?: boolean; requireBubblewrap?: boolean },
) => Promise<{ exitCode: number; stdout: string; stderr: string; bwrapCommand?: string }>;

export interface SWEBenchTestCase {
  name: string;
  passed?: boolean;
  command?: string;
  args?: readonly string[];
  timeoutMs?: number;
}

export interface SWEBenchInput {
  FAIL_TO_PASS: readonly SWEBenchTestCase[];
  PASS_TO_PASS: readonly SWEBenchTestCase[];
}

export interface SWEBenchGradeResult {
  passed: boolean;
  failToPassPassed: boolean;
  passToPassPassed: boolean;
  failedTests: string[];
  regressedTests: string[];
}

export interface RegoRubricInput {
  deterministic_passed: boolean;
  swebench_passed: boolean;
  harness_sandboxed: boolean;
  rubric_version: string;
  blocking_violations: readonly string[];
}

export interface RegoRubricResult {
  allow: boolean;
  denyReasons: string[];
  verdict: VerifierVerdict;
}

export interface OpaWasmEvaluator {
  evaluate(input: RegoRubricInput): RegoRubricResult | Promise<RegoRubricResult>;
}

export interface TrustedVerifierSuite {
  checks: readonly SandboxCheckCommand[];
  swebench?: SWEBenchInput;
  harnessSandboxed?: boolean;
  blockingViolations?: readonly string[];
}

export interface VerifierProcessOptions {
  principal: WazirPrincipal;
  principals: readonly PrincipalIdentity[];
  rekorClient?: RekorLogClient;
  opaEvaluator?: OpaWasmEvaluator;
  rubricPath?: string;
  sandboxRunner?: SandboxCommandRunner;
  sandboxBaseDir?: string;
  trustedSuite?: TrustedVerifierSuite;
  /** Wrap Linux sandbox checks in bubblewrap (`bwrap`). Defaults to true when `/usr/bin/bwrap` exists. */
  useBubblewrap?: boolean;
  /** Fail closed if `bwrap` is unavailable. */
  requireBubblewrap?: boolean;
  /** Explicit in-process test harness only. Production defaults to OS identity enforcement. */
  enforceOsUser?: boolean;
}

export interface VerificationRequest {
  commitSHA: string;
  rubricVersion: string;
  workspaceDir?: string;
  checks: readonly SandboxCheckCommand[];
  swebench: SWEBenchInput;
  harnessSandboxed: boolean;
  blockingViolations?: readonly string[];
  llmJudgeVerdict?: VerifierVerdict;
  /** Untrusted harness output: accepted only to prove the verifier ignores it. */
  harnessReported?: {
    passed?: boolean;
    verdict?: VerifierVerdict;
  };
  rekorClient?: RekorLogClient;
  subjectName?: string;
}

export interface VerificationOutcome {
  commitSHA: string;
  rubricVersion: string;
  deterministicVerdict: VerifierVerdict;
  regoVerdict: VerifierVerdict;
  llmJudgeVerdict: VerifierVerdict;
  finalVerdict: VerifierVerdict;
  sandboxChecks: SandboxCheckResult[];
  swebench: SWEBenchGradeResult;
  rego: RegoRubricResult;
  statement: InTotoStatementV1;
  envelope: DSSEEnvelope;
  rekorBundle: RekorBundle;
}

export interface ReleaseGateOptions {
  commitSHA: string;
  rubricVersion: string;
  verifierPublicKey: PrincipalIdentity;
  rekorClient: Pick<RekorLogClient, 'verifyInclusion'>;
}

export interface ReleaseGateResult {
  allowed: boolean;
  reasons: string[];
  statement?: InTotoStatementV1;
}

function assertVerdict(verdict: VerifierVerdict): void {
  if (!VERDICT_RANK.hasOwnProperty(verdict)) {
    throw new Error(`Invalid verifier verdict: ${String(verdict)}`);
  }
}

/**
 * Monotone-down LLM judge combination:
 * finalVerdict = min(deterministicVerdict, regoVerdict, llmJudgeVerdict)
 * where failed < warn < passed. The LLM judge can never elevate a failed check.
 */
export function applyMonotoneDownJudge(
  deterministicVerdict: VerifierVerdict,
  regoVerdict: VerifierVerdict,
  llmJudgeVerdict: VerifierVerdict,
): VerifierVerdict {
  assertVerdict(deterministicVerdict);
  assertVerdict(regoVerdict);
  assertVerdict(llmJudgeVerdict);

  const candidates: VerifierVerdict[] = [deterministicVerdict, regoVerdict, llmJudgeVerdict];
  let lowest = candidates[0];
  for (const candidate of candidates) {
    if (VERDICT_RANK[candidate] < VERDICT_RANK[lowest]) {
      lowest = candidate;
    }
  }
  return lowest;
}

/**
 * SWE-bench grading rule: requires all FAIL_TO_PASS tests to pass
 * AND all PASS_TO_PASS tests to pass (zero regressions).
 */
export function evaluateSWEBenchGrade(input: SWEBenchInput): SWEBenchGradeResult {
  if (!input || !Array.isArray(input.FAIL_TO_PASS) || !Array.isArray(input.PASS_TO_PASS)) {
    throw new Error('SWE-bench grading requires FAIL_TO_PASS and PASS_TO_PASS arrays');
  }
  const failedTests = input.FAIL_TO_PASS.filter(t => !t.passed).map(t => t.name);
  const regressedTests = input.PASS_TO_PASS.filter(t => !t.passed).map(t => t.name);
  const failToPassPassed = input.FAIL_TO_PASS.length > 0 && failedTests.length === 0;
  const passToPassPassed = regressedTests.length === 0;
  return {
    passed: failToPassPassed && passToPassPassed,
    failToPassPassed,
    passToPassPassed,
    failedTests,
    regressedTests,
  };
}

/**
 * Deterministic evaluation matching `packages/policies/rego/wazir-v3-rubric.rego`,
 * or delegating to an injected OPA WASM evaluator when provided.
 */
export async function evaluateRegoRubric(
  input: RegoRubricInput,
  options: { opaEvaluator?: OpaWasmEvaluator; rubricPath?: string } = {},
): Promise<RegoRubricResult> {
  if (options.opaEvaluator) {
    const result = await options.opaEvaluator.evaluate(structuredClone(input));
    assertVerdict(result.verdict);
    return {
      allow: result.allow === true,
      denyReasons: [...result.denyReasons],
      verdict: result.allow ? result.verdict : 'failed',
    };
  }

  if (options.rubricPath && !existsSync(options.rubricPath)) {
    throw new Error(`Missing Rego rubric file: ${options.rubricPath}`);
  }

  const denyReasons: string[] = [];
  if (input.deterministic_passed !== true) denyReasons.push('deterministic test failed');
  if (input.swebench_passed !== true) denyReasons.push('swebench test failed');
  if (input.harness_sandboxed !== true) denyReasons.push('harness not sandboxed');
  if (input.rubric_version !== WAZIR_V3_RUBRIC_VERSION) denyReasons.push('rubric version not v3.0');
  if (!Array.isArray(input.blocking_violations) || input.blocking_violations.length !== 0) {
    denyReasons.push('blocking violations present');
  }

  const allow = denyReasons.length === 0;
  return {
    allow,
    denyReasons,
    verdict: allow ? 'passed' : 'failed',
  };
}

const ALLOWED_SANDBOX_ENV_KEYS = ['PATH', 'LANG', 'LC_ALL', 'TZ', 'TERM'] as const;

export function sanitizedSandboxEnv(sandboxDir: string): Record<string, string> {
  const env: Record<string, string> = {};
  for (const key of ALLOWED_SANDBOX_ENV_KEYS) {
    const value = process.env[key];
    if (typeof value === 'string') {
      env[key] = value;
    }
  }
  env.HOME = sandboxDir;
  env.TMPDIR = sandboxDir;
  env.WAZIR_VERIFIER_SANDBOX = '1';
  return env;
}

const BWRAP_BIN = '/usr/bin/bwrap';

export function buildVerifierBwrapArgs(sandboxDir: string, command: string, args: readonly string[]): string[] {
  return [
    '--ro-bind', '/', '/',
    '--dev', '/dev',
    '--proc', '/proc',
    '--tmpfs', '/tmp',
    '--tmpfs', '/etc/wazir/keys',
    '--bind', sandboxDir, sandboxDir,
    '--chdir', sandboxDir,
    '--unshare-user',
    '--unshare-pid',
    '--unshare-ipc',
    '--unshare-uts',
    '--unshare-net',
    '--disable-userns',
    '--die-with-parent',
    '--new-session',
    '--',
    command,
    ...args,
  ];
}

const defaultSandboxRunner: SandboxCommandRunner = async (check, context) => {
  const allTokens = [check.command, ...(check.args ?? [])];
  for (const token of allTokens) {
    if (token.includes('/etc/wazir/keys') || token.split(/[\\/]+/).includes('..')) {
      return {
        exitCode: 1,
        stdout: '',
        stderr: `Sandbox rejected restricted path or traversal in command: ${token}`,
      };
    }
  }
  const canBwrap = process.platform === 'linux' && context.useBubblewrap !== false && existsSync(BWRAP_BIN);
  if (context.requireBubblewrap && !canBwrap) {
    throw new Error(`bubblewrap (${BWRAP_BIN}) is required for verifier sandbox`);
  }
  const execBin = canBwrap ? BWRAP_BIN : check.command;
  const execArgs = canBwrap
    ? buildVerifierBwrapArgs(context.sandboxDir, check.command, check.args ?? [])
    : [...(check.args ?? [])];
  const bwrapCommand = canBwrap ? `${BWRAP_BIN} ${execArgs.join(' ')}` : undefined;
  try {
    const { stdout, stderr } = await execFileAsync(execBin, execArgs, {
      cwd: context.sandboxDir,
      env: context.env,
      timeout: check.timeoutMs ?? 60_000,
      maxBuffer: 1024 * 1024 * 4,
    });
    return { exitCode: 0, stdout, stderr, bwrapCommand };
  } catch (error: unknown) {
    const err = error as { code?: number | string; stdout?: string; stderr?: string; message?: string };
    const exitCode = typeof err.code === 'number' && err.code !== 0 ? err.code : 1;
    return {
      exitCode,
      stdout: err.stdout ?? '',
      stderr: err.stderr ?? err.message ?? 'Sandbox command failed',
      bwrapCommand,
    };
  }
};

function buildSubjectDigest(commitSHA: string): Record<string, string> {
  const normalized = commitSHA.trim();
  if (/^[a-fA-F0-9]{64}$/.test(normalized)) {
    return { sha256: normalized.toLowerCase() };
  }
  if (/^(?:[a-fA-F0-9]{2})+$/.test(normalized)) {
    return {
      gitCommit: normalized.toLowerCase(),
      sha256: createHash('sha256').update(normalized.toLowerCase()).digest('hex'),
    };
  }
  return {
    sha256: createHash('sha256').update(normalized).digest('hex'),
  };
}

/**
 * Isolated verifier process running as principal `wazir-ver`.
 * Re-runs checks in an isolated sandbox, evaluates Rego + SWE-bench + monotone-down LLM judge,
 * signs a DSSE/in-toto v1 attestation, and submits to Rekor.
 */
export class WazirVerifierProcess {
  readonly identity: PrincipalIdentity;
  #principal: WazirPrincipal;
  #options: VerifierProcessOptions;

  constructor(options: VerifierProcessOptions) {
    assertPrincipalSeparation(options.principals);
    this.#principal = options.principal;
    this.identity = options.principal.identity;
    if (
      this.identity.principalId !== 'wazir-ver' ||
      !options.principals.some(p => v3CanonicalJson(p) === v3CanonicalJson(this.identity))
    ) {
      throw new Error('Verifier process requires wazir-ver');
    }
    if (options.enforceOsUser !== false) {
      options.principal.assertCurrentProcess();
    }
    this.#options = { ...options };
  }

  async verifyAndAttest(request: VerificationRequest): Promise<VerificationOutcome> {
    if (!request.commitSHA || typeof request.commitSHA !== 'string') {
      throw new Error('Verification requires commitSHA');
    }
    if (!request.rubricVersion || typeof request.rubricVersion !== 'string') {
      throw new Error('Verification requires rubricVersion');
    }
    const checksToRun = this.#options.trustedSuite?.checks ?? request.checks;
    if (!Array.isArray(checksToRun) || checksToRun.length === 0) {
      throw new Error('Verification requires at least one deterministic check');
    }
    const rekorClient = request.rekorClient ?? this.#options.rekorClient;
    if (!rekorClient) {
      throw new Error('Verification requires a RekorLogClient');
    }

    if (request.workspaceDir && existsSync(path.join(request.workspaceDir, '.git'))) {
      const { stdout } = await execFileAsync('git', ['-C', request.workspaceDir, 'rev-parse', 'HEAD'], {
        timeout: 10_000,
      });
      const resolvedHead = stdout.trim().toLowerCase();
      const expectedSha = request.commitSHA.trim().toLowerCase();
      if (!resolvedHead || !resolvedHead.startsWith(expectedSha)) {
        throw new Error(`Workspace HEAD (${resolvedHead}) does not match commitSHA (${request.commitSHA})`);
      }
    }

    const sandboxBase = this.#options.sandboxBaseDir ?? os.tmpdir();
    const sandboxDir = await mkdtemp(path.join(sandboxBase, 'wazir-ver-sandbox-'));
    const runner = this.#options.sandboxRunner ?? defaultSandboxRunner;
    const env = sanitizedSandboxEnv(sandboxDir);

    const sourceSweBench = this.#options.trustedSuite?.swebench ?? request.swebench;
    const evaluateSweCase = async (tc: SWEBenchTestCase): Promise<SWEBenchTestCase> => {
      if (tc.command) {
        const res = await runner(
          { name: tc.name, command: tc.command, args: tc.args, timeoutMs: tc.timeoutMs },
          { sandboxDir, env, useBubblewrap: this.#options.useBubblewrap, requireBubblewrap: this.#options.requireBubblewrap },
        );
        return { ...tc, passed: res.exitCode === 0 };
      }
      return { ...tc, passed: tc.passed === true };
    };

    let sandboxChecks: SandboxCheckResult[] = [];
    let executedSweBench: SWEBenchInput;
    try {
      if (request.workspaceDir) {
        await cp(request.workspaceDir, sandboxDir, { recursive: true, verbatimSymlinks: true });
      }
      for (const check of checksToRun) {
        const res = await runner(check, {
          sandboxDir,
          env,
          useBubblewrap: this.#options.useBubblewrap,
          requireBubblewrap: this.#options.requireBubblewrap,
        });
        sandboxChecks.push({
          name: check.name,
          passed: res.exitCode === 0,
          exitCode: res.exitCode,
          stdout: res.stdout,
          stderr: res.stderr,
          sandboxDir,
          bwrapCommand: res.bwrapCommand,
        });
      }
      const failToPass = await Promise.all(sourceSweBench.FAIL_TO_PASS.map(evaluateSweCase));
      const passToPass = await Promise.all(sourceSweBench.PASS_TO_PASS.map(evaluateSweCase));
      executedSweBench = { FAIL_TO_PASS: failToPass, PASS_TO_PASS: passToPass };
    } finally {
      await rm(sandboxDir, { recursive: true, force: true });
    }

    const deterministicPassed = sandboxChecks.length > 0 && sandboxChecks.every(c => c.passed);
    const deterministicVerdict: VerifierVerdict = deterministicPassed ? 'passed' : 'failed';

    const swebench = evaluateSWEBenchGrade(executedSweBench);
    const mergedBlocking = [
      ...(this.#options.trustedSuite?.blockingViolations ?? []),
      ...(request.blockingViolations ?? []),
    ];
    const harnessSandboxed = this.#options.trustedSuite?.harnessSandboxed ?? (request.harnessSandboxed === true);

    const rego = await evaluateRegoRubric(
      {
        deterministic_passed: deterministicPassed,
        swebench_passed: swebench.passed,
        harness_sandboxed: harnessSandboxed,
        rubric_version: request.rubricVersion,
        blocking_violations: mergedBlocking,
      },
      {
        opaEvaluator: this.#options.opaEvaluator,
        rubricPath: this.#options.rubricPath,
      },
    );
    const regoVerdict = rego.verdict;

    const llmJudgeVerdict: VerifierVerdict = request.llmJudgeVerdict ?? 'passed';
    const finalVerdict = applyMonotoneDownJudge(deterministicVerdict, regoVerdict, llmJudgeVerdict);

    const statement = createVerifierStatement(
      [{ name: request.subjectName ?? `commit:${request.commitSHA}`, digest: buildSubjectDigest(request.commitSHA) }],
      {
        commitSHA: request.commitSHA,
        rubricVersion: request.rubricVersion,
        verdict: finalVerdict.toUpperCase(),
        finalVerdict,
        deterministicVerdict,
        regoVerdict,
        llmJudgeVerdict,
        swebench,
        rego,
        checks: sandboxChecks.map(c => ({ name: c.name, passed: c.passed, exitCode: c.exitCode })),
      },
    );

    const envelope = signVerifierStatement(statement, this.#principal, {
      enforceOsUser: this.#options.enforceOsUser,
    });
    const rekorBundle = await rekorClient.submit(envelope, this.identity);

    return {
      commitSHA: request.commitSHA,
      rubricVersion: request.rubricVersion,
      deterministicVerdict,
      regoVerdict,
      llmJudgeVerdict,
      finalVerdict,
      sandboxChecks,
      swebench,
      rego,
      statement,
      envelope,
      rekorBundle,
    };
  }
}

/**
 * Release gate: requires a valid `wazir-ver` DSSE `PASSED` attestation
 * logged in Rekor matching `commitSHA` and `rubricVersion`.
 */
export function evaluateReleaseGate(
  attestation: RekorBundle | undefined | null,
  options: ReleaseGateOptions,
): ReleaseGateResult {
  const reasons: string[] = [];
  if (!attestation || attestation.kind !== 'rekor') {
    return { allowed: false, reasons: ['Attestation must be logged in Rekor (offline or missing bundles are rejected)'] };
  }
  if (!options.verifierPublicKey || options.verifierPublicKey.principalId !== 'wazir-ver') {
    return { allowed: false, reasons: ['Verifier public key must belong to wazir-ver'] };
  }
  if (!options.rekorClient.verifyInclusion(attestation, options.verifierPublicKey)) {
    return { allowed: false, reasons: ['Rekor inclusion proof or DSSE signature verification failed'] };
  }

  let statement: InTotoStatementV1;
  try {
    statement = verifyVerifierStatement(attestation.envelope, options.verifierPublicKey);
  } catch (error: unknown) {
    return {
      allowed: false,
      reasons: [error instanceof Error ? error.message : 'Invalid verifier DSSE statement'],
    };
  }

  const predicate = statement.predicate;
  if (predicate.commitSHA !== options.commitSHA) {
    reasons.push(`Commit SHA mismatch: expected ${options.commitSHA}, got ${String(predicate.commitSHA)}`);
  }
  if (predicate.rubricVersion !== options.rubricVersion) {
    reasons.push(`Rubric version mismatch: expected ${options.rubricVersion}, got ${String(predicate.rubricVersion)}`);
  }
  if (predicate.verdict !== 'PASSED' || predicate.finalVerdict !== 'passed') {
    reasons.push(`Verifier verdict is not PASSED (got ${String(predicate.verdict)})`);
  }

  return {
    allowed: reasons.length === 0,
    reasons,
    statement,
  };
}
