import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import {
  CONTROL_CENTER_API_SCHEMA_VERSION,
  CONTROL_CENTER_PROTOCOL_VERSION,
  buildExecutableCommandPreview,
  resolveDynamicExecutable,
  resolveRepoRoot,
  type ComponentCompatibilityReport,
  type ComponentVersionEntry,
} from '@wazir/shared';
import type { ControlCenterStore } from './controlCenterStore.js';

function readPackageVersion(pkgPath: string): string | null {
  try {
    if (!fs.existsSync(pkgPath)) return null;
    const parsed = JSON.parse(fs.readFileSync(pkgPath, 'utf8')) as { version?: string };
    return typeof parsed.version === 'string' ? parsed.version : null;
  } catch {
    return null;
  }
}

function readMacAppPlist(appPath: string): { version?: string; buildId?: string; commit?: string } | null {
  const plistPath = path.join(appPath, 'Contents', 'Info.plist');
  if (!fs.existsSync(plistPath)) return null;
  try {
    const raw = execFileSync('plutil', ['-convert', 'json', '-o', '-', plistPath], { encoding: 'utf8', timeout: 2000 });
    const parsed = JSON.parse(raw) as Record<string, unknown>;
    return {
      version: typeof parsed.CFBundleShortVersionString === 'string' ? parsed.CFBundleShortVersionString : undefined,
      buildId: typeof parsed.WazirBuildIdentifier === 'string' ? parsed.WazirBuildIdentifier : undefined,
      commit: typeof parsed.WazirGitCommit === 'string' ? parsed.WazirGitCommit : undefined,
    };
  } catch {
    return null;
  }
}

export class ControlCenterCompatibilityService {
  constructor(
    private readonly store?: ControlCenterStore,
    private readonly apiVersion?: string,
  ) {}

  checkCompatibility(): ComponentCompatibilityReport {
    const repoRoot = resolveRepoRoot();
    const canonicalVersion =
      (repoRoot ? readPackageVersion(path.join(repoRoot, 'package.json')) : null) ??
      this.apiVersion ??
      '0.7.2';

    const components: ComponentVersionEntry[] = [];
    const mismatches: string[] = [];
    const upgradeActions: ComponentCompatibilityReport['upgradeActions'] = [];

    const apiVer = this.apiVersion ?? canonicalVersion;
    components.push({
      component: 'api_daemon',
      version: apiVer,
      source: 'wazir-api',
      status: apiVer === canonicalVersion ? 'ok' : 'mismatch',
    });
    if (apiVer !== canonicalVersion) {
      mismatches.push(`API daemon (${apiVer}) != canonical (${canonicalVersion})`);
    }

    const cliVer = (repoRoot ? readPackageVersion(path.join(repoRoot, 'apps/cli/package.json')) : null) ?? canonicalVersion;
    const waPath = resolveDynamicExecutable('wa');
    components.push({
      component: 'cli',
      version: cliVer,
      source: waPath ?? 'apps/cli/package.json',
      status: cliVer === canonicalVersion ? 'ok' : 'mismatch',
    });

    const webVer = (repoRoot ? readPackageVersion(path.join(repoRoot, 'apps/web/package.json')) : null) ?? canonicalVersion;
    components.push({
      component: 'web_dashboard',
      version: webVer,
      source: 'apps/web/package.json',
      status: webVer === canonicalVersion ? 'ok' : 'mismatch',
    });

    const macBundlePath = repoRoot
      ? path.join(repoRoot, 'dist', 'Wazir Control Center.app')
      : '/Applications/Wazir Control Center.app';
    const plist = readMacAppPlist(macBundlePath) ?? readMacAppPlist('/Applications/Wazir Control Center.app');
    if (plist?.version) {
      const headSha = repoRoot
        ? (() => {
            try {
              return execFileSync('git', ['-C', repoRoot, 'rev-parse', '--short', 'HEAD'], { encoding: 'utf8', timeout: 1500 }).trim();
            } catch {
              return undefined;
            }
          })()
        : undefined;
      const commitMismatch = Boolean(headSha && plist.commit && !headSha.startsWith(plist.commit) && !plist.commit.startsWith(headSha));
      const verMismatch = plist.version !== canonicalVersion;
      components.push({
        component: 'macos_app',
        version: plist.version,
        buildId: plist.buildId,
        commit: plist.commit,
        source: macBundlePath,
        status: verMismatch || commitMismatch ? 'mismatch' : 'ok',
        detail: commitMismatch ? `Bundle commit ${plist.commit} != HEAD ${headSha}` : undefined,
      });
      if (verMismatch || commitMismatch) {
        mismatches.push(`macOS app (${plist.buildId ?? plist.version}) behind HEAD (${headSha ?? canonicalVersion})`);
        if (repoRoot) {
          upgradeActions.push({
            component: 'macos_app',
            reason: 'Rebuild Wazir Control Center.app to match current source and API schema',
            command: buildExecutableCommandPreview({
              executable: 'bash',
              arguments: ['scripts/build-control-center-macos.sh'],
              workingDirectory: repoRoot,
            }).posix,
            workingDirectory: repoRoot,
          });
        }
      }
    } else {
      components.push({
        component: 'macos_app',
        version: 'unavailable',
        source: macBundlePath,
        status: 'unavailable',
      });
    }

    const machines = this.store?.listMachines() ?? [];
    const onlineWorkers = machines.filter((m) => m.status === 'online').length;
    components.push({
      component: 'workers',
      version: canonicalVersion,
      source: 'control-center-store',
      status: 'ok',
      detail: `${onlineWorkers}/${machines.length} machine(s) online`,
    });

    components.push({
      component: 'api_schema',
      version: CONTROL_CENTER_API_SCHEMA_VERSION,
      source: '@wazir/shared',
      status: 'ok',
    });
    components.push({
      component: 'execution_protocol',
      version: CONTROL_CENTER_PROTOCOL_VERSION,
      source: '@wazir/shared',
      status: 'ok',
    });
    components.push({
      component: 'database_schema',
      version: 'sqlite-v7-remediation-1',
      source: 'ControlCenterStore',
      status: 'ok',
    });

    return {
      compatible: mismatches.length === 0,
      checkedAt: new Date().toISOString(),
      canonicalVersion,
      apiSchemaVersion: CONTROL_CENTER_API_SCHEMA_VERSION,
      protocolVersion: CONTROL_CENTER_PROTOCOL_VERSION,
      components,
      mismatches,
      upgradeActions,
    };
  }
}
