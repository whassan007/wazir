import { execFile } from 'node:child_process';
import { promises as fs } from 'node:fs';
import path from 'node:path';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);

export interface TscDiagnostic {
  file: string;
  line: number;
  column: number;
  code: string;
  message: string;
}

export interface TargetFileContext {
  file: string;
  imports: string[];
  interfaces: string[];
  typeAliases: string[];
}

export interface DiscoveredTypecheckCommand {
  command: string;
  args: string[];
  source: 'package_json_script' | 'local_tsc';
  projectRoot: string;
}

export interface RepairPatchProposal {
  file: string;
  content: string;
}

export type RepairCallback = (context: {
  projectRoot: string;
  diagnostics: TscDiagnostic[];
  fileContexts: TargetFileContext[];
  attempt: number;
}) => Promise<RepairPatchProposal[]>;

export interface TypecheckRepairOptions {
  maxRepairAttempts?: number;
  runCommand?: (
    command: string,
    args: string[],
    cwd: string,
  ) => Promise<{ exitCode: number; stdout: string; stderr: string }>;
}

export interface TypecheckRepairResult {
  status: 'passed' | 'repaired' | 'blocked' | 'escalated';
  projectRoot: string;
  commandUsed: DiscoveredTypecheckCommand;
  attemptsUsed: number;
  maxRepairAttempts: number;
  initialDiagnostics: TscDiagnostic[];
  finalDiagnostics: TscDiagnostic[];
  fileContexts: TargetFileContext[];
  rejectedUnsafeRepair?: boolean;
  reason?: string;
}

const TSC_DIAGNOSTIC_REGEX = /^(.+?)\((\d+),(\d+)\):\s+error\s+(TS\d+):\s+(.+)$/;

const UNSAFE_REPAIR_PATTERNS: Array<{ pattern: RegExp; reason: string }> = [
  { pattern: /@ts-ignore\b/, reason: 'Unsafe @ts-ignore directive is prohibited' },
  { pattern: /@ts-nocheck\b/, reason: 'Unsafe @ts-nocheck directive is prohibited' },
  { pattern: /@ts-expect-error\b/, reason: 'Unsafe @ts-expect-error directive is prohibited' },
  { pattern: /\bas\s+any\b/, reason: 'Unsafe "as any" cast is prohibited' },
  { pattern: /:\s*any\b/, reason: 'Unsafe explicit ": any" annotation is prohibited' },
  { pattern: /"strict"\s*:\s*false/, reason: 'Weakening strict compiler checks is prohibited' },
  { pattern: /"strictNullChecks"\s*:\s*false/, reason: 'Weakening strictNullChecks is prohibited' },
];

/**
 * Parses `tsc --noEmit` output into structured diagnostics.
 */
export function parseTscDiagnostics(output: string): TscDiagnostic[] {
  const diagnostics: TscDiagnostic[] = [];
  for (const rawLine of output.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line) continue;
    const match = TSC_DIAGNOSTIC_REGEX.exec(line);
    if (!match) continue;
    diagnostics.push({
      file: match[1]!.trim(),
      line: Number(match[2]),
      column: Number(match[3]),
      code: match[4]!,
      message: match[5]!.trim(),
    });
  }
  return diagnostics;
}

/**
 * Extracts imports, interfaces, and type aliases from a TypeScript source file for repair context injection.
 */
export function extractTargetFileContext(file: string, source: string): TargetFileContext {
  const imports: string[] = [];
  const interfaces: string[] = [];
  const typeAliases: string[] = [];

  for (const rawLine of source.split(/\r?\n/)) {
    const trimmed = rawLine.trim();
    if (trimmed.startsWith('import ')) {
      imports.push(trimmed);
    } else if (/^(?:export\s+)?interface\s+[A-Za-z0-9_]+/.test(trimmed)) {
      interfaces.push(trimmed);
    } else if (/^(?:export\s+)?type\s+[A-Za-z0-9_]+\s*=/.test(trimmed)) {
      typeAliases.push(trimmed);
    }
  }

  return { file, imports, interfaces, typeAliases };
}

/**
 * Validates that a proposed repair patch does not introduce unsafe casts,
 * suppression directives, or weakened strictness.
 */
export function validateRepairPatchSafety(content: string): { safe: boolean; reason?: string } {
  for (const rule of UNSAFE_REPAIR_PATTERNS) {
    if (rule.pattern.test(content)) {
      return { safe: false, reason: rule.reason };
    }
  }
  return { safe: true };
}

async function defaultRunCommand(
  command: string,
  args: string[],
  cwd: string,
): Promise<{ exitCode: number; stdout: string; stderr: string }> {
  try {
    const { stdout, stderr } = await execFileAsync(command, args, { cwd, timeout: 60_000 });
    return { exitCode: 0, stdout: stdout ?? '', stderr: stderr ?? '' };
  } catch (err: any) {
    return {
      exitCode: typeof err?.code === 'number' ? err.code : 1,
      stdout: (err?.stdout ?? '').toString(),
      stderr: (err?.stderr ?? err?.message ?? '').toString(),
    };
  }
}

export class TypecheckRepairService {
  private readonly maxRepairAttempts: number;
  private readonly runCommand: NonNullable<TypecheckRepairOptions['runCommand']>;

  constructor(options: TypecheckRepairOptions = {}) {
    // Enforce at most 1 bounded repair attempt
    const requested = options.maxRepairAttempts ?? 1;
    this.maxRepairAttempts = Math.min(Math.max(requested, 0), 1);
    this.runCommand = options.runCommand ?? defaultRunCommand;
  }

  /**
   * Discovers the target repository's own typecheck command.
   * Never falls back to Wazir's own root or scripts when targeting another project.
   */
  async discoverTypecheckCommand(projectRoot: string): Promise<DiscoveredTypecheckCommand> {
    const resolvedRoot = path.resolve(projectRoot);
    const pkgPath = path.join(resolvedRoot, 'package.json');

    try {
      const pkgRaw = await fs.readFile(pkgPath, 'utf8');
      const pkg = JSON.parse(pkgRaw) as { scripts?: Record<string, string> };
      if (typeof pkg.scripts?.typecheck === 'string' && pkg.scripts.typecheck.trim().length > 0) {
        const hasPnpmLock = await fs
          .access(path.join(resolvedRoot, 'pnpm-lock.yaml'))
          .then(() => true)
          .catch(() => false);
        const pm = hasPnpmLock ? 'pnpm' : 'npm';
        return {
          command: pm,
          args: ['run', 'typecheck'],
          source: 'package_json_script',
          projectRoot: resolvedRoot,
        };
      }
    } catch {
      // Fall through to local tsc binary in the target project
    }

    const tscBin = path.join(
      resolvedRoot,
      'node_modules',
      '.bin',
      process.platform === 'win32' ? 'tsc.cmd' : 'tsc',
    );
    return {
      command: tscBin,
      args: ['--noEmit'],
      source: 'local_tsc',
      projectRoot: resolvedRoot,
    };
  }

  async runAndRepair(
    projectRoot: string,
    repairCallback?: RepairCallback,
  ): Promise<TypecheckRepairResult> {
    const resolvedRoot = path.resolve(projectRoot);
    const commandUsed = await this.discoverTypecheckCommand(resolvedRoot);

    const initialRun = await this.runCommand(commandUsed.command, commandUsed.args, resolvedRoot);
    const initialDiagnostics = parseTscDiagnostics(`${initialRun.stdout}\n${initialRun.stderr}`);

    if (initialRun.exitCode === 0 && initialDiagnostics.length === 0) {
      return {
        status: 'passed',
        projectRoot: resolvedRoot,
        commandUsed,
        attemptsUsed: 0,
        maxRepairAttempts: this.maxRepairAttempts,
        initialDiagnostics: [],
        finalDiagnostics: [],
        fileContexts: [],
      };
    }

    const uniqueFiles = Array.from(new Set(initialDiagnostics.map((d) => d.file)));
    const fileContexts: TargetFileContext[] = [];
    for (const relOrAbsFile of uniqueFiles) {
      const absFile = path.isAbsolute(relOrAbsFile)
        ? relOrAbsFile
        : path.join(resolvedRoot, relOrAbsFile);
      try {
        const content = await fs.readFile(absFile, 'utf8');
        fileContexts.push(extractTargetFileContext(relOrAbsFile, content));
      } catch {
        fileContexts.push({ file: relOrAbsFile, imports: [], interfaces: [], typeAliases: [] });
      }
    }

    if (this.maxRepairAttempts === 0 || !repairCallback) {
      return {
        status: 'escalated',
        projectRoot: resolvedRoot,
        commandUsed,
        attemptsUsed: 0,
        maxRepairAttempts: this.maxRepairAttempts,
        initialDiagnostics,
        finalDiagnostics: initialDiagnostics,
        fileContexts,
        reason: 'Typecheck failed and no bounded repair attempt was executed.',
      };
    }

    const patches = await repairCallback({
      projectRoot: resolvedRoot,
      diagnostics: initialDiagnostics,
      fileContexts,
      attempt: 1,
    });

    for (const patch of patches) {
      const safety = validateRepairPatchSafety(patch.content);
      if (!safety.safe) {
        return {
          status: 'blocked',
          projectRoot: resolvedRoot,
          commandUsed,
          attemptsUsed: 1,
          maxRepairAttempts: this.maxRepairAttempts,
          initialDiagnostics,
          finalDiagnostics: initialDiagnostics,
          fileContexts,
          rejectedUnsafeRepair: true,
          reason: safety.reason,
        };
      }
    }

    for (const patch of patches) {
      const targetPath = path.isAbsolute(patch.file)
        ? patch.file
        : path.join(resolvedRoot, patch.file);
      await fs.writeFile(targetPath, patch.content, 'utf8');
    }

    const rerun = await this.runCommand(commandUsed.command, commandUsed.args, resolvedRoot);
    const finalDiagnostics = parseTscDiagnostics(`${rerun.stdout}\n${rerun.stderr}`);

    if (rerun.exitCode === 0 && finalDiagnostics.length === 0) {
      return {
        status: 'repaired',
        projectRoot: resolvedRoot,
        commandUsed,
        attemptsUsed: 1,
        maxRepairAttempts: this.maxRepairAttempts,
        initialDiagnostics,
        finalDiagnostics: [],
        fileContexts,
      };
    }

    return {
      status: 'escalated',
      projectRoot: resolvedRoot,
      commandUsed,
      attemptsUsed: 1,
      maxRepairAttempts: this.maxRepairAttempts,
      initialDiagnostics,
      finalDiagnostics,
      fileContexts,
      reason: 'Typecheck errors persisted after bounded repair attempt.',
    };
  }
}
