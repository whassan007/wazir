import { spawn } from 'node:child_process';
import { existsSync, realpathSync } from 'node:fs';
import path from 'node:path';
import { verifyLeaseGrant, type LeaseContext, type LeaseGrant } from './governanceKernel.js';
import type { CallerLeaseProof, GovernanceLeasePort } from './orchestratorProcess.js';
import type { PrincipalIdentity, WazirPrincipal } from './principals.js';

export const PINNED_DEEPSEEK_HARNESS_DESCRIPTOR = Object.freeze({
  name: 'deepseek-harness',
  license: 'MIT',
  channel: 'developer-preview',
  protocol: 'acp',
  trusted: false,
} as const);

export interface AcpRawEvent {
  type: string;
  payload?: Record<string, unknown>;
  path?: string;
  filePath?: string;
  targetPath?: string;
  cwd?: string;
}

export interface AcpSanitizedEvent {
  type: string;
  trusted: false;
  source: 'acp-untrusted-harness';
  harness: typeof PINNED_DEEPSEEK_HARNESS_DESCRIPTOR;
  sessionId: string;
  executionId: string;
  payload: Record<string, unknown>;
}

export interface AcpSessionStartInput {
  executionId: string;
  worktreeRoot: string;
  prompt: string;
  env: Record<string, string>;
}

export interface AcpSessionHandle {
  sessionId: string;
  sendPrompt(prompt: string, onEvent: (event: AcpRawEvent) => void): Promise<void>;
  close?(): Promise<void>;
}

export interface AcpTransport {
  startSession(input: AcpSessionStartInput): Promise<AcpSessionHandle>;
}

export interface AcpHarnessDriverOptions {
  worktreeRoot: string;
  governor: PrincipalIdentity;
  orchestrator: PrincipalIdentity;
  orchestratorPrincipal?: WazirPrincipal;
  governance: GovernanceLeasePort;
  transport: AcpTransport;
  clock?: () => number;
  redactStrings?: readonly string[];
}

export interface AcpPromptRequest {
  context: LeaseContext;
  grant: LeaseGrant;
  prompt: string;
  targetPath?: string;
  onEvent?: (event: AcpSanitizedEvent) => void;
}

export interface AcpPromptResult {
  sessionId: string;
  trusted: false;
  harness: typeof PINNED_DEEPSEEK_HARNESS_DESCRIPTOR;
  events: AcpSanitizedEvent[];
}

const PRIVATE_KEY_PEM_REGEX = /-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----/g;
const PUBLIC_KEY_PEM_REGEX = /-----BEGIN PUBLIC KEY-----[\s\S]*?-----END PUBLIC KEY-----/g;
const SENSITIVE_KEY_NAME = /^(privateKey|publicKeyPem|keyId|subjectKeyId|signingKey|verifierKey|kernelKey|wazir.*key)$/i;

/**
 * Resolves `targetPath` within `worktreeRoot`, rejecting `..` traversal,
 * null bytes, outside-root absolute paths, and symlink escapes.
 */
export function resolveContainedWorktreePath(worktreeRoot: string, targetPath: string): string {
  if (typeof worktreeRoot !== 'string' || !worktreeRoot.trim()) {
    throw new Error('Worktree root is required');
  }
  if (typeof targetPath !== 'string' || !targetPath.trim() || targetPath.includes('\0')) {
    throw new Error('Invalid worktree target path');
  }

  const normalizedSegments = targetPath.split(/[\\/]+/);
  if (normalizedSegments.includes('..')) {
    throw new Error(`Worktree boundary escape rejected: ${targetPath}`);
  }

  const resolvedRoot = path.resolve(worktreeRoot);
  const realRoot = safeRealpath(resolvedRoot);
  const candidate = path.isAbsolute(targetPath)
    ? path.resolve(targetPath)
    : path.resolve(realRoot, targetPath);

  assertWithinRoot(realRoot, candidate, targetPath);

  // Resolve the nearest existing ancestor so `symlink-to-outside/newfile.txt` cannot bypass containment.
  let existing = candidate;
  while (!existsSync(existing)) {
    const parent = path.dirname(existing);
    if (parent === existing) break;
    existing = parent;
  }
  const realExisting = safeRealpath(existing);
  assertWithinRoot(realRoot, realExisting, targetPath);

  const realCandidate = existing === candidate
    ? realExisting
    : path.join(realExisting, path.relative(existing, candidate));
  assertWithinRoot(realRoot, realCandidate, targetPath);

  return realCandidate;
}

function safeRealpath(target: string): string {
  try {
    return realpathSync(target);
  } catch {
    return path.resolve(target);
  }
}

function assertWithinRoot(root: string, candidate: string, originalTarget: string): void {
  const rel = path.relative(root, candidate);
  if (rel === '..' || rel.startsWith(`..${path.sep}`) || path.isAbsolute(rel)) {
    throw new Error(`Worktree boundary escape rejected: ${originalTarget}`);
  }
}

function sanitizeValue(value: unknown, redactStrings: readonly string[]): unknown {
  if (typeof value === 'string') {
    let out = value
      .replace(PRIVATE_KEY_PEM_REGEX, '[REDACTED_PRIVATE_KEY]')
      .replace(PUBLIC_KEY_PEM_REGEX, '[REDACTED_PUBLIC_KEY]');
    for (const secret of redactStrings) {
      if (secret && out.includes(secret)) {
        out = out.split(secret).join('[REDACTED]');
      }
    }
    return out;
  }
  if (Array.isArray(value)) {
    return value.map(item => sanitizeValue(item, redactStrings));
  }
  if (value && typeof value === 'object') {
    const record: Record<string, unknown> = {};
    for (const [key, val] of Object.entries(value as Record<string, unknown>)) {
      if (SENSITIVE_KEY_NAME.test(key)) {
        record[key] = '[REDACTED]';
      } else {
        record[key] = sanitizeValue(val, redactStrings);
      }
    }
    return record;
  }
  return value;
}

function buildUntrustedHarnessEnv(worktreeRoot: string): Record<string, string> {
  return {
    WAZIR_UNTRUSTED_HARNESS: '1',
    WAZIR_HARNESS_NAME: PINNED_DEEPSEEK_HARNESS_DESCRIPTOR.name,
    WAZIR_WORKTREE_ROOT: worktreeRoot,
  };
}

/**
 * Pinned DeepSeek Harness (MIT, developer preview) ACP untrusted runtime driver.
 * Requires a valid wazir-gov LeaseGrant, enforces worktree boundary containment,
 * treats all harness output as untrusted, and strips/never exposes kernel or verifier keys.
 */
export class AcpHarnessDriver {
  readonly descriptor = PINNED_DEEPSEEK_HARNESS_DESCRIPTOR;
  readonly worktreeRoot: string;
  #governor: PrincipalIdentity;
  #orchestrator: PrincipalIdentity;
  #options: AcpHarnessDriverOptions;

  constructor(options: AcpHarnessDriverOptions) {
    if (!options.governor || options.governor.principalId !== 'wazir-gov') {
      throw new Error('ACP driver requires wazir-gov governor identity');
    }
    if (!options.orchestrator || options.orchestrator.principalId !== 'wazir-orch') {
      throw new Error('ACP driver requires wazir-orch orchestrator identity');
    }
    if (!options.governance) {
      throw new Error('ACP driver requires a GovernanceLeasePort to consume leases');
    }
    this.worktreeRoot = safeRealpath(path.resolve(options.worktreeRoot));
    this.#governor = Object.freeze({ ...options.governor });
    this.#orchestrator = Object.freeze({ ...options.orchestrator });
    this.#options = { ...options };
  }

  async runPrompt(request: AcpPromptRequest): Promise<AcpPromptResult> {
    const context = structuredClone(request.context);
    const grant = structuredClone(request.grant);
    const now = (this.#options.clock ?? Date.now)();

    if (context.operation !== 'dispatch') {
      throw new Error('ACP harness driver requires a dispatch LeaseGrant');
    }
    if (!['acp_harness', 'shell'].includes(context.action.tool)) {
      throw new Error('ACP harness driver requires an acp_harness or shell dispatch LeaseGrant');
    }
    if (typeof context.action.input.prompt === 'string' && context.action.input.prompt !== request.prompt) {
      throw new Error('ACP prompt does not match LeaseGrant action.input.prompt');
    }
    if (typeof context.action.input.targetPath === 'string' && request.targetPath !== context.action.input.targetPath) {
      throw new Error('ACP targetPath does not match LeaseGrant action.input.targetPath');
    }
    if (!verifyLeaseGrant(grant, this.#governor, this.#orchestrator, context, now)) {
      throw new Error('Missing, tampered, or expired wazir-gov LeaseGrant');
    }
    if (request.targetPath !== undefined) {
      resolveContainedWorktreePath(this.worktreeRoot, request.targetPath);
    }
    const callerProof: CallerLeaseProof | undefined = this.#options.orchestratorPrincipal
      ? {
          principalId: 'wazir-orch',
          keyId: this.#orchestrator.keyId,
          signature: this.#options.orchestratorPrincipal.sign(
            Buffer.from(`WazirConsumeLease/v3\n${grant.leaseId}\n${grant.executionId}\n${grant.fencingToken}`),
          ),
        }
      : undefined;
    const consumed = await this.#options.governance.consumeLease(
      structuredClone(grant),
      structuredClone(context),
      callerProof,
    );
    if (consumed !== true) {
      throw new Error('Governance denied lease consumption for ACP session');
    }

    const redactStrings = [
      this.#governor.keyId,
      this.#governor.publicKeyPem,
      this.#orchestrator.keyId,
      this.#orchestrator.publicKeyPem,
      ...(this.#options.redactStrings ?? []),
    ];

    const session = await this.#options.transport.startSession({
      executionId: context.executionId,
      worktreeRoot: this.worktreeRoot,
      prompt: request.prompt,
      env: buildUntrustedHarnessEnv(this.worktreeRoot),
    });

    const events: AcpSanitizedEvent[] = [];
    try {
      await session.sendPrompt(request.prompt, (rawEvent: AcpRawEvent) => {
        for (const pathCandidate of [
          rawEvent.path,
          rawEvent.filePath,
          rawEvent.targetPath,
          rawEvent.cwd,
          typeof rawEvent.payload?.path === 'string' ? rawEvent.payload.path : undefined,
          typeof rawEvent.payload?.filePath === 'string' ? rawEvent.payload.filePath : undefined,
        ]) {
          if (typeof pathCandidate === 'string') {
            resolveContainedWorktreePath(this.worktreeRoot, pathCandidate);
          }
        }

        const sanitizedPayload = sanitizeValue(rawEvent.payload ?? {}, redactStrings) as Record<string, unknown>;
        const sanitizedEvent: AcpSanitizedEvent = {
          type: rawEvent.type,
          trusted: false,
          source: 'acp-untrusted-harness',
          harness: PINNED_DEEPSEEK_HARNESS_DESCRIPTOR,
          sessionId: session.sessionId,
          executionId: context.executionId,
          payload: sanitizedPayload,
        };
        events.push(sanitizedEvent);
        request.onEvent?.(sanitizedEvent);
      });
    } finally {
      await session.close?.();
    }

    return {
      sessionId: session.sessionId,
      trusted: false,
      harness: PINNED_DEEPSEEK_HARNESS_DESCRIPTOR,
      events,
    };
  }
}

export interface SubprocessAcpTransportOptions {
  command?: string;
  args?: readonly string[];
  timeoutMs?: number;
  protocol?: 'jsonl-mock' | 'jsonrpc-acp';
  remoteCwd?: string;
  env?: Record<string, string>;
}

/**
 * Spawns an external ACP-compatible harness subprocess (e.g., `qwen --acp` or pinned `deepseek-harness`)
 * inside `worktreeRoot` with sanitized untrusted env and JSON-lines / JSON-RPC 2.0 ACP stdio framing.
 */
export class SubprocessAcpTransport implements AcpTransport {
  #command: string;
  #args: readonly string[];
  #timeoutMs: number;
  #protocol: 'jsonl-mock' | 'jsonrpc-acp';
  #remoteCwd?: string;
  #extraEnv: Record<string, string>;

  constructor(options: SubprocessAcpTransportOptions = {}) {
    this.#command = options.command ?? 'deepseek-harness';
    this.#args = [...(options.args ?? ['--acp'])];
    this.#timeoutMs = options.timeoutMs ?? 30_000;
    this.#protocol = options.protocol ?? (this.#args.includes('--acp') ? 'jsonrpc-acp' : 'jsonl-mock');
    this.#remoteCwd = options.remoteCwd;
    this.#extraEnv = { ...(options.env ?? {}) };
  }

  async startSession(input: AcpSessionStartInput): Promise<AcpSessionHandle> {
    const child = spawn(this.#command, [...this.#args], {
      cwd: input.worktreeRoot,
      env: { ...input.env, ...this.#extraEnv, PATH: process.env.PATH ?? '/usr/bin:/bin' },
      stdio: ['pipe', 'pipe', 'pipe'],
    });
    const sessionId = `acp-proc-${child.pid ?? 'unknown'}-${input.executionId}`;

    return {
      sessionId,
      sendPrompt: (prompt, onEvent) =>
        new Promise<void>((resolve, reject) => {
          let buffer = '';
          let stderr = '';
          let acpSessionId = sessionId;
          let stage: 'init' | 'new_session' | 'prompt' | 'done' = this.#protocol === 'jsonrpc-acp' ? 'init' : 'prompt';
          const timer = setTimeout(() => {
            child.kill('SIGKILL');
            reject(new Error(`ACP subprocess timed out after ${this.#timeoutMs}ms`));
          }, this.#timeoutMs);

          const cleanup = () => {
            clearTimeout(timer);
            child.stdout?.removeAllListeners();
            child.stderr?.removeAllListeners();
            child.removeAllListeners();
          };

          const writeRpc = (msg: Record<string, unknown>) => {
            child.stdin?.write(`${JSON.stringify(msg)}\n`);
          };

          const handleLine = (trimmed: string) => {
            if (!trimmed || !trimmed.startsWith('{')) return;
            const parsed = JSON.parse(trimmed) as Record<string, unknown>;
            if (this.#protocol === 'jsonl-mock') {
              onEvent(parsed as unknown as AcpRawEvent);
              return;
            }
            if (parsed.error) {
              throw new Error(`ACP JSON-RPC error: ${JSON.stringify(parsed.error)}`);
            }
            if (typeof parsed.method === 'string' && parsed.id !== undefined) {
              writeRpc({
                jsonrpc: '2.0',
                id: parsed.id,
                result: { prompts: [], messages: [], outcome: { outcome: 'cancelled' } },
              });
              return;
            }
            if (parsed.id === 1 && stage === 'init') {
              stage = 'new_session';
              writeRpc({
                jsonrpc: '2.0',
                id: 2,
                method: 'session/new',
                params: { cwd: this.#remoteCwd ?? input.worktreeRoot, mcpServers: [] },
              });
              return;
            }
            if (parsed.id === 2 && stage === 'new_session') {
              const res = (parsed.result ?? {}) as { sessionId?: string };
              acpSessionId = res.sessionId ?? sessionId;
              stage = 'prompt';
              writeRpc({
                jsonrpc: '2.0',
                id: 3,
                method: 'session/prompt',
                params: { sessionId: acpSessionId, prompt: [{ type: 'text', text: prompt }] },
              });
              return;
            }
            if (parsed.method === 'session/update') {
              const params = (parsed.params ?? {}) as { update?: Record<string, unknown> };
              const update = params.update ?? {};
              onEvent({
                type: String(update.sessionUpdate ?? 'session_update'),
                payload: update,
              });
              return;
            }
            if (parsed.id === 3 && stage === 'prompt') {
              stage = 'done';
              onEvent({
                type: 'result',
                payload: (parsed.result ?? {}) as Record<string, unknown>,
              });
              child.stdin?.end();
              if (!child.killed) child.kill('SIGTERM');
              cleanup();
              resolve();
            }
          };

          child.stdout?.on('data', (chunk: Buffer | string) => {
            buffer += chunk.toString();
            const lines = buffer.split('\n');
            buffer = lines.pop() ?? '';
            for (const line of lines) {
              try {
                handleLine(line.trim());
              } catch (err) {
                cleanup();
                reject(err instanceof Error ? err : new Error(String(err)));
                return;
              }
            }
          });

          child.stderr?.on('data', (chunk: Buffer | string) => {
            stderr += chunk.toString();
          });

          child.once('error', err => {
            cleanup();
            reject(err);
          });

          child.once('close', code => {
            if (stage === 'done') return;
            cleanup();
            if (buffer.trim()) {
              try {
                handleLine(buffer.trim());
              } catch (err) {
                reject(err instanceof Error ? err : new Error(String(err)));
                return;
              }
            }
            if (this.#protocol === 'jsonrpc-acp') {
              reject(new Error(`ACP subprocess closed before completing prompt (code=${code}, stage=${stage}): ${stderr.trim()}`));
              return;
            }
            if (code === 0) {
              resolve();
            } else {
              reject(new Error(`ACP subprocess exited with code ${code}: ${stderr.trim()}`));
            }
          });

          if (this.#protocol === 'jsonrpc-acp') {
            writeRpc({
              jsonrpc: '2.0',
              id: 1,
              method: 'initialize',
              params: { protocolVersion: 1, clientCapabilities: {} },
            });
          } else {
            child.stdin?.write(`${JSON.stringify({ type: 'prompt', prompt })}\n`);
            child.stdin?.end();
          }
        }),
      close: async () => {
        if (!child.killed) {
          child.kill('SIGTERM');
        }
      },
    };
  }
}
