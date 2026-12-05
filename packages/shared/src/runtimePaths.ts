import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

export interface ProjectRootResolution {
  resolved: boolean;
  path: string | null;
  reason: string;
}

export interface RuntimeEnvironment {
  node: string | null;
  npm: string | null;
  npx: string | null;
  pnpm: string | null;
  tsc: string | null;
  git: string | null;
  wa: string | null;
  wazirHome: string;
  repoRoot: string | null;
  projectRoot: string | null;
}

/**
 * Resolves the authoritative Wazir home directory, honoring `WAZIR_HOME`.
 */
export function resolveWazirHome(): string {
  const envHome = process.env.WAZIR_HOME?.trim();
  if (envHome) return path.resolve(envHome);
  return path.join(os.homedir(), '.wazir');
}

/**
 * Walks upward from `startDir` (or `WAZIR_REPO_ROOT`) to find the Wazir repository root.
 */
export function resolveRepoRoot(startDir?: string): string | null {
  const envRoot = process.env.WAZIR_REPO_ROOT?.trim();
  if (envRoot && fs.existsSync(path.join(envRoot, 'package.json'))) {
    return path.resolve(envRoot);
  }

  let dir = path.resolve(startDir ?? process.cwd());
  while (true) {
    const pkgPath = path.join(dir, 'package.json');
    if (fs.existsSync(pkgPath)) {
      try {
        const pkg = JSON.parse(fs.readFileSync(pkgPath, 'utf8')) as { name?: string };
        if (pkg.name === 'wazir') return dir;
      } catch {
        // continue walking
      }
    }
    const parent = path.dirname(dir);
    if (parent === dir) break;
    dir = parent;
  }
  return null;
}

function isExecutableFile(filePath: string): boolean {
  try {
    const stat = fs.statSync(filePath);
    if (!stat.isFile()) return false;
    if (process.platform === 'win32') return true;
    fs.accessSync(filePath, fs.constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

/**
 * Dynamically resolves an executable from `searchDirs`, local `node_modules/.bin`, and `PATH`.
 * Never throws when an optional tool (such as `pnpm`) is absent.
 */
export function resolveExecutable(name: string, searchDirs: string[] = []): string | null {
  if (!name || !name.trim()) return null;
  const trimmed = name.trim();
  if (path.isAbsolute(trimmed)) {
    return isExecutableFile(trimmed) ? trimmed : null;
  }

  const candidates = process.platform === 'win32'
    ? [trimmed, `${trimmed}.cmd`, `${trimmed}.exe`, `${trimmed}.bat`]
    : [trimmed];

  const dirs = [
    ...searchDirs.filter(Boolean),
    ...(process.env.PATH ? process.env.PATH.split(path.delimiter).filter(Boolean) : []),
  ];

  for (const dir of dirs) {
    for (const candidate of candidates) {
      const full = path.join(dir, candidate);
      if (isExecutableFile(full)) return full;
    }
  }
  return null;
}

function parseProjectRootsEnv(): Record<string, string> {
  const raw = process.env.WAZIR_PROJECT_ROOTS?.trim();
  if (!raw) return {};
  if (raw.startsWith('{')) {
    try {
      const parsed = JSON.parse(raw) as Record<string, unknown>;
      const out: Record<string, string> = {};
      for (const [k, v] of Object.entries(parsed)) {
        if (typeof v === 'string' && v.trim()) out[k] = path.resolve(v.trim());
      }
      return out;
    } catch {
      return {};
    }
  }
  const out: Record<string, string> = {};
  for (const entry of raw.split(path.delimiter)) {
    const idx = entry.indexOf('=');
    if (idx > 0) {
      const k = entry.slice(0, idx).trim();
      const v = entry.slice(idx + 1).trim();
      if (k && v) out[k] = path.resolve(v);
    }
  }
  return out;
}

/**
 * Resolves the real local filesystem root for a project ID without hardcoding user directories.
 */
export function resolveProjectRoot(
  projectId: string,
  hints?: { registeredPaths?: Record<string, string>; repoRoot?: string | null },
): ProjectRootResolution {
  const id = (projectId || '').trim();
  const repoRoot = hints?.repoRoot !== undefined ? hints.repoRoot : resolveRepoRoot();
  if (!id || id === 'unknown' || id === 'Unattributed Project') {
    return { resolved: false, path: null, reason: `Cannot resolve project root for '${id || 'empty'}'` };
  }

  const registered = hints?.registeredPaths?.[id];
  if (registered && fs.existsSync(registered)) {
    return { resolved: true, path: path.resolve(registered), reason: 'registered_project_path' };
  }

  const envMap = parseProjectRootsEnv();
  if (envMap[id] && fs.existsSync(envMap[id]!)) {
    return { resolved: true, path: envMap[id]!, reason: 'WAZIR_PROJECT_ROOTS' };
  }

  if (
    repoRoot &&
    (id === 'wazir' || id === 'wazir-control-center' || id === 'wazir-smoke' || id === path.basename(repoRoot))
  ) {
    return { resolved: true, path: repoRoot, reason: 'wazir_repo_root' };
  }

  if (repoRoot) {
    const sibling = path.join(path.dirname(repoRoot), id);
    if (fs.existsSync(sibling) && fs.statSync(sibling).isDirectory()) {
      return { resolved: true, path: sibling, reason: 'sibling_workspace_directory' };
    }
  }

  return {
    resolved: false,
    path: null,
    reason: `Project '${id}' directory not found; register it or set WAZIR_PROJECT_ROOTS`,
  };
}

/**
 * Resolves `llm-fleet.json` or `fleet-hosts.json` dynamically without assuming `~/Code`.
 */
export function resolveFleetConfigPath(wazirHome?: string, repoRoot?: string | null): string | null {
  const home = wazirHome || resolveWazirHome();
  const root = repoRoot !== undefined ? repoRoot : resolveRepoRoot();
  const candidates = [
    process.env.WAZIR_FLEET_CONFIG?.trim(),
    path.join(home, 'fleet-hosts.json'),
    root ? path.join(path.dirname(root), 'llm-fleet.json') : undefined,
    root ? path.join(root, 'llm-fleet.json') : undefined,
  ].filter((p): p is string => Boolean(p));

  for (const p of candidates) {
    if (fs.existsSync(p)) return path.resolve(p);
  }
  return null;
}

/**
 * Resolves all core runtime executables and directories dynamically.
 */
export function resolveRuntimeEnvironment(projectRoot?: string | null): RuntimeEnvironment {
  const wazirHome = resolveWazirHome();
  const repoRoot = resolveRepoRoot();
  const effectiveProject = projectRoot ?? repoRoot;
  const binSearchDirs: string[] = [];
  if (effectiveProject) binSearchDirs.push(path.join(effectiveProject, 'node_modules', '.bin'));
  if (repoRoot && repoRoot !== effectiveProject) binSearchDirs.push(path.join(repoRoot, 'node_modules', '.bin'));
  if (repoRoot) binSearchDirs.push(path.join(repoRoot, 'bin'));

  const localWa = repoRoot ? path.join(repoRoot, 'bin', 'wa.js') : null;
  return {
    node: process.execPath || resolveExecutable('node', binSearchDirs),
    npm: resolveExecutable('npm', binSearchDirs),
    npx: resolveExecutable('npx', binSearchDirs),
    pnpm: resolveExecutable('pnpm', binSearchDirs),
    tsc: resolveExecutable('tsc', binSearchDirs),
    git: resolveExecutable('git', binSearchDirs),
    wa: resolveExecutable('wa', binSearchDirs) ?? (localWa && fs.existsSync(localWa) ? localWa : null),
    wazirHome,
    repoRoot,
    projectRoot: effectiveProject,
  };
}
