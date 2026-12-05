import { execFile } from 'node:child_process';
import { constants as fsConstants, promises as fs } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);

export type ProjectPreflightFailureCode =
  | 'MISSING_TOOLCHAIN'
  | 'MISSING_DEPENDENCIES'
  | 'MISSING_TSCONFIG'
  | 'UNWRITABLE_WORKTREE'
  | 'TYPE_ERROR';

export type ProjectPreflightFailureClass = 'environment' | 'toolchain' | 'code';

export interface ProjectPreflightOptions {
  checkDiskSpace?: boolean;
}

export interface ProjectPreflightResult {
  ok: boolean;
  projectRoot: string;
  failureCode?: ProjectPreflightFailureCode;
  failureClass?: ProjectPreflightFailureClass;
  reason?: string;
  gitHead?: string;
  packageManager?: 'pnpm' | 'npm';
  hasNodeModules: boolean;
  hasTsc: boolean;
  hasTsconfig: boolean;
  writable: boolean;
  availableDiskBytes?: number;
  scripts: {
    typecheck?: string;
    build?: string;
    test?: string;
    lint?: string;
  };
  sanitizedEnv: Record<string, string>;
}

const SENSITIVE_ENV_KEY_PATTERN = /(?:API_KEY|SECRET|TOKEN|PASSWORD|PRIVATE_KEY|CREDENTIAL|AUTH)/i;

function sanitizeEnvVars(env: NodeJS.ProcessEnv): Record<string, string> {
  const sanitized: Record<string, string> = {};
  for (const [key, value] of Object.entries(env)) {
    if (typeof value !== 'string') continue;
    if (SENSITIVE_ENV_KEY_PATTERN.test(key)) continue;
    sanitized[key] = value;
  }
  return sanitized;
}

async function detectPackageManager(projectRoot: string): Promise<'pnpm' | 'npm' | undefined> {
  const hasPnpmLock = await fs
    .access(path.join(projectRoot, 'pnpm-lock.yaml'))
    .then(() => true)
    .catch(() => false);

  const candidates: Array<'pnpm' | 'npm'> = hasPnpmLock ? ['pnpm', 'npm'] : ['npm', 'pnpm'];
  for (const candidate of candidates) {
    try {
      await execFileAsync(candidate, ['--version'], { timeout: 3000 });
      return candidate;
    } catch {
      // Try next candidate
    }
  }
  return undefined;
}

/**
 * Runs deterministic project-level preflight checks before typecheck/build/test execution.
 * Classifies environment/toolchain failures separately from code type errors (`TYPE_ERROR`).
 */
export async function runProjectPreflight(
  projectRoot: string,
  options: ProjectPreflightOptions = {},
): Promise<ProjectPreflightResult> {
  const sanitizedEnv = sanitizeEnvVars(process.env);
  const baseResult: Omit<ProjectPreflightResult, 'ok'> = {
    projectRoot,
    hasNodeModules: false,
    hasTsc: false,
    hasTsconfig: false,
    writable: false,
    scripts: {},
    sanitizedEnv,
  };

  // 1. Repository / worktree existence
  try {
    const stat = await fs.stat(projectRoot);
    if (!stat.isDirectory()) {
      return {
        ...baseResult,
        ok: false,
        failureCode: 'UNWRITABLE_WORKTREE',
        failureClass: 'environment',
        reason: `Project root is not a directory: '${projectRoot}'`,
      };
    }
  } catch (err) {
    return {
      ...baseResult,
      ok: false,
      failureCode: 'UNWRITABLE_WORKTREE',
      failureClass: 'environment',
      reason: `Project root does not exist: '${projectRoot}' (${err instanceof Error ? err.message : String(err)})`,
    };
  }

  // 2. Write permissions
  try {
    await fs.access(projectRoot, fsConstants.R_OK | fsConstants.W_OK);
    const probeFile = path.join(projectRoot, `.wazir_preflight_${Date.now()}_${Math.random().toString(36).slice(2)}.tmp`);
    await fs.writeFile(probeFile, 'ok\n', 'utf8');
    await fs.unlink(probeFile);
    baseResult.writable = true;
  } catch (err) {
    return {
      ...baseResult,
      ok: false,
      failureCode: 'UNWRITABLE_WORKTREE',
      failureClass: 'environment',
      reason: `Project root '${projectRoot}' is not writable: ${err instanceof Error ? err.message : String(err)}`,
    };
  }

  // 3. Available disk space (optional, enabled when checkDiskSpace is true)
  if (options.checkDiskSpace) {
    try {
      if (typeof fs.statfs === 'function') {
        const stats = await fs.statfs(projectRoot);
        baseResult.availableDiskBytes = Number(stats.bavail) * Number(stats.bsize);
      }
    } catch {
      // Ignore statfs errors on unsupported filesystems
    }
  }

  // 4. Git HEAD commit (best-effort)
  try {
    const { stdout } = await execFileAsync('git', ['rev-parse', 'HEAD'], { cwd: projectRoot, timeout: 3000 });
    const head = stdout.trim();
    if (head) {
      baseResult.gitHead = head;
    }
  } catch {
    // Not a git repo or no commits yet
  }

  // 5. Package manager (npm / pnpm)
  const packageManager = await detectPackageManager(projectRoot);
  if (!packageManager) {
    return {
      ...baseResult,
      ok: false,
      failureCode: 'MISSING_TOOLCHAIN',
      failureClass: 'toolchain',
      reason: 'Neither npm nor pnpm is available on PATH.',
    };
  }
  baseResult.packageManager = packageManager;

  // 6. Discover package.json scripts
  try {
    const pkgRaw = await fs.readFile(path.join(projectRoot, 'package.json'), 'utf8');
    const pkg = JSON.parse(pkgRaw) as { scripts?: Record<string, string> };
    const scripts = pkg.scripts ?? {};
    baseResult.scripts = {
      ...(typeof scripts.typecheck === 'string' ? { typecheck: scripts.typecheck } : {}),
      ...(typeof scripts.build === 'string' ? { build: scripts.build } : {}),
      ...(typeof scripts.test === 'string' ? { test: scripts.test } : {}),
      ...(typeof scripts.lint === 'string' ? { lint: scripts.lint } : {}),
    };
  } catch {
    // package.json missing or invalid
  }

  // 7. node_modules
  const nodeModulesPath = path.join(projectRoot, 'node_modules');
  baseResult.hasNodeModules = await fs
    .stat(nodeModulesPath)
    .then((s) => s.isDirectory())
    .catch(() => false);
  if (!baseResult.hasNodeModules) {
    return {
      ...baseResult,
      ok: false,
      failureCode: 'MISSING_DEPENDENCIES',
      failureClass: 'environment',
      reason: `Missing node_modules directory at '${nodeModulesPath}'.`,
    };
  }

  // 8. node_modules/.bin/tsc
  const tscBinName = process.platform === 'win32' ? 'tsc.cmd' : 'tsc';
  const tscPath = path.join(nodeModulesPath, '.bin', tscBinName);
  baseResult.hasTsc = await fs
    .access(tscPath, fsConstants.F_OK)
    .then(() => true)
    .catch(() => false);
  if (!baseResult.hasTsc) {
    return {
      ...baseResult,
      ok: false,
      failureCode: 'MISSING_TOOLCHAIN',
      failureClass: 'toolchain',
      reason: `Missing TypeScript compiler binary at '${tscPath}'.`,
    };
  }

  // 9. tsconfig.json
  const tsconfigPath = path.join(projectRoot, 'tsconfig.json');
  baseResult.hasTsconfig = await fs
    .access(tsconfigPath, fsConstants.F_OK)
    .then(() => true)
    .catch(() => false);
  if (!baseResult.hasTsconfig) {
    return {
      ...baseResult,
      ok: false,
      failureCode: 'MISSING_TSCONFIG',
      failureClass: 'environment',
      reason: `Missing tsconfig.json at '${tsconfigPath}'.`,
    };
  }

  return {
    ...baseResult,
    ok: true,
  };
}

export type PreflightErrorCode =
  | 'WORKSPACE_NOT_FOUND'
  | 'WORKSPACE_PERMISSION_DENIED'
  | 'TEMP_DIRECTORY_UNWRITABLE'
  | 'SHELL_UNAVAILABLE'
  | 'COMPILER_UNAVAILABLE'
  | 'COMPILER_PROBE_FAILED'
  | 'ENVIRONMENT_DEGRADED';

export interface PreflightCheckResult {
  ok: boolean;
  code?: PreflightErrorCode;
  failureClass: 'infrastructure';
  reason?: string;
  tmpDir?: string;
  compilerAvailable?: boolean;
  details?: Record<string, unknown>;
}

export interface PreflightOptions {
  workspace: string;
  taskPrompt?: string;
  capabilities?: string[];
  requiredTools?: string[];
  /** Skip compiler probe execution if true (e.g. for non-code tasks). */
  skipCompilerProbe?: boolean;
}

/**
 * Worker Preflight Service
 *
 * Runs deterministic infrastructure validation BEFORE handing control to any model.
 * Verifies:
 * 1. Workspace directory exists and is readable/writable.
 * 2. .wazir/tmp temp directory is established and writable.
 * 3. System shell is available.
 * 4. Compiler probe (for C++ / compiled tasks) actually compiles a minimal program.
 *
 * If any check fails, execution fails immediately with an infrastructure error
 * rather than asking the LLM to meta-debug broken host infrastructure.
 */
export async function runWorkerPreflight(options: PreflightOptions): Promise<PreflightCheckResult> {
  const { workspace } = options;

  // 1. Workspace existence and permissions
  try {
    const stat = await fs.stat(workspace);
    if (!stat.isDirectory()) {
      return {
        ok: false,
        failureClass: 'infrastructure',
        code: 'WORKSPACE_NOT_FOUND',
        reason: `Workspace path is not a directory: '${workspace}'`,
      };
    }
  } catch (err: any) {
    return {
      ok: false,
      failureClass: 'infrastructure',
      code: 'WORKSPACE_NOT_FOUND',
      reason: `Workspace path does not exist: '${workspace}' (${err?.message ?? String(err)})`,
    };
  }

  try {
    await fs.access(workspace, fsConstants.R_OK | fsConstants.W_OK);
  } catch (err) {
    return {
      ok: false,
      failureClass: 'infrastructure',
      code: 'WORKSPACE_PERMISSION_DENIED',
      reason: `Execution workspace '${workspace}' is not readable and writable: ${err instanceof Error ? err.message : String(err)}`,
    };
  }

  // 2. Normalized temp directory (.wazir/tmp, .wazir/home, .wazir/cache)
  const tmpDir = path.join(workspace, '.wazir', 'tmp');
  const homeDir = path.join(workspace, '.wazir', 'home');
  const cacheDir = path.join(workspace, '.wazir', 'cache');

  try {
    await fs.mkdir(tmpDir, { recursive: true });
    await fs.mkdir(homeDir, { recursive: true });
    await fs.mkdir(cacheDir, { recursive: true });

    // Probe writability by writing and unlinking a temporary file
    const probeFile = path.join(tmpDir, `.preflight_probe_${Date.now()}_${Math.random().toString(36).slice(2)}.tmp`);
    await fs.writeFile(probeFile, 'wazir_preflight_ok\n', 'utf8');
    await fs.unlink(probeFile);
  } catch (err) {
    return {
      ok: false,
      failureClass: 'infrastructure',
      code: 'TEMP_DIRECTORY_UNWRITABLE',
      reason: `Workspace temp directory '${tmpDir}' is not writable: ${err instanceof Error ? err.message : String(err)}`,
    };
  }

  // 3. Shell availability
  const isWindows = process.platform === 'win32';
  if (!isWindows) {
    const shellPath = process.env.SHELL || '/bin/sh';
    try {
      await fs.access(shellPath, fsConstants.X_OK);
    } catch {
      try {
        await fs.access('/bin/sh', fsConstants.X_OK);
      } catch {
        return {
          ok: false,
          failureClass: 'infrastructure',
          code: 'SHELL_UNAVAILABLE',
          reason: `System shell '${shellPath}' is not executable.`,
        };
      }
    }
  }

  // 4. Toolchain & Compiler Probes
  let compilerAvailable = false;
  if (!options.skipCompilerProbe) {
    const lowerPrompt = (options.taskPrompt ?? '').toLowerCase();
    const isCpp =
      options.capabilities?.some((c) => c.toLowerCase().includes('cpp') || c.toLowerCase().includes('c++')) ||
      /\b(c\+\+|cpp|g\+\+|clang\+\+|quick_sort|quicksort|sort.*array)\b/i.test(lowerPrompt);

    if (isCpp) {
      // Find compiler: try g++ then clang++
      let compiler: string | undefined;
      for (const candidate of ['g++', 'clang++']) {
        try {
          await execFileAsync(candidate, ['--version'], { timeout: 3000 });
          compiler = candidate;
          break;
        } catch {
          // not found or error, try next
        }
      }

      if (!compiler) {
        return {
          ok: false,
          failureClass: 'infrastructure',
          code: 'COMPILER_UNAVAILABLE',
          reason: 'C++ compiler (neither g++ nor clang++) is available on PATH.',
        };
      }
      compilerAvailable = true;

      // Run live compile probe
      const probeSrc = path.join(tmpDir, `.cpp_probe_${Date.now()}.cpp`);
      const probeBin = path.join(tmpDir, `.cpp_probe_${Date.now()}`);

      try {
        await fs.writeFile(probeSrc, 'int main(){return 0;}\n', 'utf8');
        await execFileAsync(compiler, [probeSrc, '-o', probeBin], {
          cwd: workspace,
          env: {
            ...process.env,
            TMPDIR: tmpDir,
            HOME: homeDir,
            XDG_CACHE_HOME: cacheDir,
          },
          timeout: 5000,
        });
      } catch (err: any) {
        const stderr = (err?.stderr ?? err?.message ?? '').toString();
        const isTempFailure = /unable to make temporary file|permission denied|read-only file system/i.test(stderr);
        return {
          ok: false,
          failureClass: 'infrastructure',
          code: isTempFailure ? 'TEMP_DIRECTORY_UNWRITABLE' : 'COMPILER_PROBE_FAILED',
          reason: isTempFailure
            ? `C++ compiler probe failed because temporary directory is unwritable under the current environment/sandbox:\n${stderr}`
            : `C++ compiler probe failed to compile minimal program:\n${stderr}`,
        };
      } finally {
        await fs.unlink(probeSrc).catch(() => {});
        await fs.unlink(probeBin).catch(() => {});
      }
    }
  }

  return {
    ok: true,
    failureClass: 'infrastructure',
    tmpDir,
    compilerAvailable,
  };
}
