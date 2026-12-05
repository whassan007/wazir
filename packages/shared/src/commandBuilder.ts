import fs from 'node:fs';

/**
 * Verified CLI command prefixes supported by the installed Wazir CLI.
 */
export const SUPPORTED_WA_COMMANDS: ReadonlySet<string> = new Set([
  'wa doctor',
  'wa fleet discover',
  'wa fleet cc-status',
  'wa fleet inspect',
  'wa fleet logs',
  'wa fleet currency',
  'wa fleet sync-ledgers',
  'wa endpoints list',
  'wa endpoints test',
  'wa runs list',
  'wa runs inspect',
  'wa optimize status',
  'wa optimize compare',
  'wa optimize incidents',
  'wa optimize inspect',
  'wa optimize plan',
  'wa optimize preflight',
  'wa optimize approve',
  'wa optimize apply',
  'wa optimize status',
  'wa optimize verify',
  'wa optimize rollback',
  'wa optimize history',
]);

export interface CommandPreviewInput {
  executable: string;
  arguments: string[];
  workingDirectory?: string | null;
}

export interface CommandPreviewResult {
  posix: string;
  powershell: string;
}

export interface CommandValidationResult {
  valid: boolean;
  errors: string[];
}

/**
 * Quotes a single argument safely for POSIX shells (Zsh with NO_INTERACTIVE_COMMENTS and Bash).
 */
export function quotePosixArg(arg: string): string {
  if (/^[a-zA-Z0-9_./:=+-]+$/.test(arg)) {
    return arg;
  }
  return `'${arg.replace(/'/g, `'\\''`)}'`;
}

/**
 * Quotes a single argument safely for PowerShell.
 */
export function quotePowerShellArg(arg: string): string {
  if (/^[a-zA-Z0-9_./:=+-]+$/.test(arg)) {
    return arg;
  }
  return `'${arg.replace(/'/g, `''`)}'`;
}

/**
 * Builds validated, comment-free POSIX and PowerShell command previews from structured arguments.
 */
export function buildExecutableCommandPreview(op: CommandPreviewInput): CommandPreviewResult {
  const exePosix = quotePosixArg(op.executable);
  const argsPosix = op.arguments.map(quotePosixArg);
  const cmdPosix = [exePosix, ...argsPosix].join(' ');

  const exePs = quotePowerShellArg(op.executable);
  const argsPs = op.arguments.map(quotePowerShellArg);
  const cmdPs = `& ${[exePs, ...argsPs].join(' ')}`;

  if (op.workingDirectory && op.workingDirectory.trim()) {
    const dir = op.workingDirectory.trim();
    return {
      posix: `cd ${quotePosixArg(dir)} && ${cmdPosix}`,
      powershell: `Set-Location -LiteralPath ${quotePowerShellArg(dir)}; ${cmdPs}`,
    };
  }

  return {
    posix: cmdPosix,
    powershell: cmdPs,
  };
}

/**
 * Validates that a shell command string is safe, portable, comment-free, and free of prose/markdown/placeholders.
 */
export function validateShellCommand(
  cmd: string,
  options?: {
    checkLocalPaths?: boolean;
    allowedWaCommands?: ReadonlySet<string>;
  },
): CommandValidationResult {
  const errors: string[] = [];
  const trimmed = (cmd ?? '').trim();

  if (!trimmed) {
    return { valid: false, errors: ['Command is empty'] };
  }
  if (/[\r\n]/.test(trimmed)) {
    errors.push('Command must be a single line without raw newlines');
  }
  if (trimmed.includes('\u00A0')) {
    errors.push('Command contains non-breaking space (U+00A0)');
  }
  if (/^\s*#/.test(trimmed) || /(?:^|\s)#(?![0-9a-fA-F]+\b)/.test(trimmed)) {
    errors.push('Command contains shell comment syntax (#)');
  }
  if (/```|^#{1,6}\s|\*\*[^*]+\*\*/.test(trimmed)) {
    errors.push('Command contains Markdown formatting');
  }
  if (/^[$>%]\s+/.test(trimmed)) {
    errors.push('Command contains a terminal prompt prefix');
  }
  if (/<[a-zA-Z0-9_-]+>|\{\{[^}]+\}\}|\$\{[^}]+\}|__[A-Z0-9_]+__/.test(trimmed)) {
    errors.push('Command contains unresolved template placeholders');
  }
  if (/(?:^|[^&])&\s*$/.test(trimmed)) {
    errors.push('Command ends with accidental background execution (&)');
  }

  const allowedWa = options?.allowedWaCommands ?? SUPPORTED_WA_COMMANDS;
  const waMatch = trimmed.match(/(?:^|&&\s*|;\s*)(?:wa|node\s+[^\s]*bin\/wa\.js)\s+([a-z0-9-]+)(?:\s+([a-z0-9-]+))?/i);
  if (waMatch) {
    const prefix2 = waMatch[2] ? `wa ${waMatch[1]} ${waMatch[2]}` : `wa ${waMatch[1]}`;
    const prefix1 = `wa ${waMatch[1]}`;
    if (!allowedWa.has(prefix2) && !allowedWa.has(prefix1)) {
      errors.push(`Unsupported wa command '${prefix2}'`);
    }
  }

  if (options?.checkLocalPaths) {
    const cdMatch = trimmed.match(/^cd\s+(?:'([^']+)'|([^\s&;]+))/);
    const cdPath = cdMatch?.[1] ?? cdMatch?.[2];
    if (cdPath && !fs.existsSync(cdPath)) {
      errors.push(`Working directory does not exist locally: ${cdPath}`);
    }
  }

  return {
    valid: errors.length === 0,
    errors,
  };
}
