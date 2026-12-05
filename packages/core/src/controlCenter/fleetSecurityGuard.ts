import { spawn } from 'node:child_process';
import fs from 'node:fs';
import { sanitizeUntrustedOutput } from '@wazir/shared';

export class FleetSecurityError extends Error {
  constructor(
    message: string,
    public readonly statusCode = 400,
  ) {
    super(message);
    this.name = 'FleetSecurityError';
  }
}

export interface HardenedCommandResult {
  stdout: string;
  stderr: string;
  exitCode: number;
  timedOut: boolean;
}

export type CommandExecutor = (spec: {
  bin: string;
  args: string[];
  cwd?: string;
  timeoutMs?: number;
  maxOutputBytes?: number;
}) => Promise<HardenedCommandResult>;

const SSH_ALIAS_RE = /^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$/;
const MODEL_NAME_RE = /^[a-zA-Z0-9][a-zA-Z0-9._:/@-]{0,160}$/;
const BLOCKED_HOSTS = new Set([
  '169.254.169.254',
  '169.254.170.2',
  'metadata.google.internal',
  'fd00:ec2::254',
  '0.0.0.0',
  '::',
  '[::]',
]);
const ALLOWED_EXTERNAL_REGISTRIES = new Set([
  'registry.ollama.ai',
  'api.github.com',
  'huggingface.co',
  'pypi.org',
]);

export function validateSshAlias(alias: string, allowedAliases?: ReadonlySet<string>): string {
  const trimmed = (alias || '').trim();
  if (!trimmed || !SSH_ALIAS_RE.test(trimmed)) {
    throw new FleetSecurityError('Invalid SSH target alias', 400);
  }
  if (allowedAliases && !allowedAliases.has(trimmed)) {
    throw new FleetSecurityError('SSH target alias is not registered in fleet inventory', 403);
  }
  return trimmed;
}

export function validateModelName(name: string): string {
  const trimmed = (name || '').trim();
  if (!trimmed || !MODEL_NAME_RE.test(trimmed) || trimmed.includes('..') || trimmed.includes('//')) {
    throw new FleetSecurityError(`Invalid model name: '${name}'`, 400);
  }
  return trimmed;
}

export function validateFleetEndpointUrl(
  rawUrl: string,
  opts?: { allowExternalRegistry?: boolean },
): URL {
  let parsed: URL;
  try {
    parsed = new URL((rawUrl || '').trim());
  } catch {
    throw new FleetSecurityError(`Invalid endpoint URL: '${rawUrl}'`, 400);
  }

  if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
    throw new FleetSecurityError(`Unsupported endpoint protocol: '${parsed.protocol}'`, 400);
  }
  if (parsed.username || parsed.password) {
    throw new FleetSecurityError('Endpoint URLs must not embed credentials', 400);
  }

  const host = parsed.hostname.toLowerCase();
  if (BLOCKED_HOSTS.has(host) || host.startsWith('169.254.')) {
    throw new FleetSecurityError(`Blocked metadata/unsafe host: '${host}'`, 403);
  }

  if (opts?.allowExternalRegistry) {
    if (parsed.protocol !== 'https:' || !ALLOWED_EXTERNAL_REGISTRIES.has(host)) {
      throw new FleetSecurityError(`External registry host not allowlisted: '${host}'`, 403);
    }
  }

  return parsed;
}

export function sanitizeChildEnv(baseEnv: NodeJS.ProcessEnv = process.env): NodeJS.ProcessEnv {
  const env: NodeJS.ProcessEnv = { ...baseEnv };
  for (const key of Object.keys(env)) {
    if (/(TOKEN|SECRET|API_KEY|PASSWORD|PRIVATE_KEY|CREDENTIAL)/i.test(key)) {
      delete env[key];
    }
  }
  return env;
}

export function shellEscapeSingleQuoted(value: string): string {
  return `'${value.replace(/'/g, "'\\''")}'`;
}

export function normalizeEndpointBaseUrl(rawUrl: string, runtime: string): string {
  const cleaned = String(rawUrl || '').trim().replace(/\/+$/, '');
  if (runtime.toLowerCase() === 'ollama') {
    return cleaned.replace(/\/v1$/i, '');
  }
  return cleaned;
}

export function readBoundedTail(
  filePath: string,
  maxBytes = 256 * 1024,
  maxLines = 200,
): string {
  const stat = fs.statSync(filePath);
  if (!stat.isFile() || stat.size === 0) return '';

  const bytesToRead = Math.min(stat.size, Math.max(1, maxBytes));
  const startOffset = stat.size - bytesToRead;
  const buf = Buffer.alloc(bytesToRead);
  const fd = fs.openSync(filePath, 'r');
  try {
    fs.readSync(fd, buf, 0, bytesToRead, startOffset);
  } finally {
    fs.closeSync(fd);
  }

  const text = buf.toString('utf8');
  const lines = text.split(/\r?\n/);
  if (lines.length > 0 && lines[lines.length - 1] === '') {
    lines.pop();
  }
  if (lines.length > maxLines) {
    return lines.slice(-maxLines).join('\n');
  }
  return lines.join('\n');
}

export const runHardenedCommand: CommandExecutor = async (spec) => {
  const timeoutMs = spec.timeoutMs ?? 15_000;
  const maxOutputBytes = spec.maxOutputBytes ?? 256 * 1024;
  const env = sanitizeChildEnv();

  return new Promise<HardenedCommandResult>((resolve) => {
    let stdout = '';
    let stderr = '';
    let settled = false;
    let timedOut = false;
    let sigkillTimer: NodeJS.Timeout | undefined;

    const finish = (exitCode: number) => {
      if (settled) return;
      settled = true;
      clearTimeout(killTimer);
      if (sigkillTimer) clearTimeout(sigkillTimer);
      resolve({
        stdout: sanitizeUntrustedOutput(stdout),
        stderr: sanitizeUntrustedOutput(stderr),
        exitCode,
        timedOut,
      });
    };

    let child;
    try {
      child = spawn(spec.bin, spec.args, {
        cwd: spec.cwd || process.cwd(),
        env,
        shell: false,
        detached: process.platform !== 'win32',
      });
    } catch (err) {
      stderr = err instanceof Error ? err.message : String(err);
      finish(-1);
      return;
    }

    const killTimer = setTimeout(() => {
      if (settled) return;
      timedOut = true;
      stderr = `${stderr}\n[timed out after ${Math.round(timeoutMs / 1000)}s]`.slice(-maxOutputBytes);
      try {
        if (process.platform !== 'win32' && child.pid) {
          process.kill(-child.pid, 'SIGTERM');
        } else {
          child.kill('SIGTERM');
        }
      } catch {
        try {
          child.kill('SIGTERM');
        } catch {
          // ignore
        }
      }
      sigkillTimer = setTimeout(() => {
        if (settled) return;
        try {
          if (process.platform !== 'win32' && child.pid) {
            process.kill(-child.pid, 'SIGKILL');
          } else {
            child.kill('SIGKILL');
          }
        } catch {
          // ignore
        }
      }, 3000);
      sigkillTimer.unref();
    }, timeoutMs);
    killTimer.unref();

    child.stdout?.on('data', (chunk) => {
      if (stdout.length < maxOutputBytes) {
        stdout = (stdout + chunk.toString('utf8')).slice(-maxOutputBytes);
      }
    });

    child.stderr?.on('data', (chunk) => {
      if (stderr.length < maxOutputBytes) {
        stderr = (stderr + chunk.toString('utf8')).slice(-maxOutputBytes);
      }
    });

    child.on('close', (code) => {
      finish(code ?? (timedOut ? 124 : -1));
    });

    child.on('error', (err) => {
      stderr = `${stderr}\n${err.message}`.trim().slice(-maxOutputBytes);
      finish(-1);
    });
  });
};

export async function runHardenedSshCommand(
  alias: string,
  remoteCommand: string,
  opts?: {
    allowedAliases?: ReadonlySet<string>;
    timeoutMs?: number;
    maxOutputBytes?: number;
    executor?: CommandExecutor;
  },
): Promise<HardenedCommandResult> {
  const validatedAlias = validateSshAlias(alias, opts?.allowedAliases);
  const executor = opts?.executor ?? runHardenedCommand;
  return executor({
    bin: 'ssh',
    args: [
      '-o', 'BatchMode=yes',
      '-o', 'ConnectTimeout=5',
      '-o', 'ServerAliveInterval=5',
      '-o', 'ServerAliveCountMax=2',
      '-o', 'StrictHostKeyChecking=accept-new',
      '-o', 'ClearAllForwardings=yes',
      '-o', 'ForwardAgent=no',
      '-o', 'ForwardX11=no',
      '--',
      validatedAlias,
      remoteCommand,
    ],
    timeoutMs: opts?.timeoutMs ?? 15_000,
    maxOutputBytes: opts?.maxOutputBytes ?? 256 * 1024,
  });
}
