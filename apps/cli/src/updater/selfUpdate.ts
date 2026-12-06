import { execFileSync } from 'node:child_process';
import { copyFileSync, existsSync } from 'node:fs';
import path from 'node:path';
import {
  normalizeUpdateChannel,
  resolveChannelRelease,
  type PublicationLagInfo,
} from './channelResolver.js';
import {
  captureUserStateFingerprint,
  checkUpgradeCompatibility,
  verifyUserStatePreserved,
  type UpgradeCompatibilityResult,
  type UserStateFingerprint,
  type UserStatePreservationResult,
} from './compatibility.js';
import {
  detectInstallation,
  verifyPostUpdateConsistency,
  type InstallChannel,
  type InstallationProfile,
  type PostUpdateConsistencyResult,
} from './detector.js';
import { compareSemver, downloadAndVerifyRelease, fetchReleases } from './releases.js';
import { inspectActiveWork, rollbackUpdate } from './service.js';
import { acquireUpdateLock, loadUpdateConfig, updateDir } from './storage.js';
import { recordUpdateTelemetry } from './telemetry.js';
import type { ActiveWorkSummary, GitHubRelease, UpdateChannel, UpdateRecord } from './types.js';

export interface SelfUpdateOptions {
  check?: boolean;
  version?: string;
  channel?: string;
  dryRun?: boolean;
  force?: boolean;
  rollback?: boolean;
  json?: boolean;
}

export interface SelfUpdateStep {
  label: string;
  ok: boolean;
  detail?: string;
}

export type SelfUpdateStatus =
  | 'updated'
  | 'up_to_date'
  | 'update_available'
  | 'dry_run'
  | 'rolled_back'
  | 'conflict_blocked'
  | 'deferred_busy'
  | 'action_required'
  | 'failed';

export interface SelfUpdateResult {
  ok: boolean;
  status: SelfUpdateStatus;
  installedVersion: string;
  targetVersion?: string;
  verifiedVersion?: string;
  channel: string;
  installMethod: string;
  executablePath: string;
  resolvedPath: string;
  platform: string;
  steps: SelfUpdateStep[];
  conflictDetails?: string[];
  rollbackAttempted?: boolean;
  rollbackVerified?: boolean;
  publicationLag?: PublicationLagInfo | unknown;
  message: string;
  durationMs: number;
}

export interface SelfUpdateDeps {
  detect?: () => InstallationProfile;
  fetchReleases?: (channel: UpdateChannel) => Promise<GitHubRelease[]>;
  download?: (release: GitHubRelease) => Promise<{ path: string; sha256?: string }>;
  runPackageManager?: (
    channel: InstallChannel,
    targetVersion: string,
    profile: InstallationProfile,
    downloadedPath?: string,
  ) => Promise<{ ok: boolean; message?: string }>;
  verifyConsistency?: (expectedVersion: string, profile: InstallationProfile) => PostUpdateConsistencyResult;
  inspectActiveWork?: () => Promise<ActiveWorkSummary>;
  checkCompatibility?: (fromVersion: string, toVersion: string) => UpgradeCompatibilityResult;
  captureState?: () => UserStateFingerprint;
  verifyState?: (before: UserStateFingerprint) => UserStatePreservationResult;
  rollback?: (profile: InstallationProfile) => Promise<{ ok: boolean; verifiedVersion?: string; message?: string }>;
  healthCheck?: (profile: InstallationProfile) => Promise<{ ok: boolean; message?: string }>;
  preActivationShahCheck?: (targetVersion: string, profile: InstallationProfile) => Promise<{ ok: boolean; verdict: 'PASS' | 'FAIL' | 'WARN'; message?: string }>;
  postInstallFilCheck?: (targetVersion: string, profile: InstallationProfile) => Promise<{ ok: boolean; verdict: 'PASS' | 'FAIL' | 'WARN'; message?: string }>;
  now?: () => number;
}

const UNSUPPORTED_SELF_UPDATE_CHANNELS = new Set<InstallChannel>([
  'source-checkout',
  'dev-linked',
  'unknown',
]);

function normalizeVersionTag(version: string): string {
  return version.trim().replace(/^v/, '');
}

function probeBinaryVersion(executablePath: string): string | undefined {
  try {
    const out = execFileSync(executablePath, ['--version'], {
      encoding: 'utf8',
      timeout: 5000,
    }).trim();
    const match = out.match(/v?\d+\.\d+\.\d+(?:[-+][A-Za-z0-9.-]+)?/);
    return match ? match[0].replace(/^v/, '') : undefined;
  } catch {
    return undefined;
  }
}

async function defaultRunPackageManager(
  channel: InstallChannel,
  targetVersion: string,
  profile: InstallationProfile,
  downloadedPath?: string,
): Promise<{ ok: boolean; message?: string }> {
  try {
    if (channel === 'homebrew') {
      execFileSync('brew', ['upgrade', 'wazir'], { encoding: 'utf8', timeout: 120_000 });
      return { ok: true, message: 'brew upgrade wazir completed' };
    }
    if (channel === 'npm-global') {
      execFileSync('npm', ['install', '-g', `@wazir/cli@${targetVersion}`], {
        encoding: 'utf8',
        timeout: 120_000,
      });
      return { ok: true, message: `npm install -g @wazir/cli@${targetVersion} completed` };
    }
    if (channel === 'pnpm-global') {
      execFileSync('pnpm', ['add', '-g', `@wazir/cli@${targetVersion}`], {
        encoding: 'utf8',
        timeout: 120_000,
      });
      return { ok: true, message: `pnpm add -g @wazir/cli@${targetVersion} completed` };
    }
    if (channel === 'standalone-binary' || channel === 'install-script') {
      if (!downloadedPath || !existsSync(downloadedPath)) {
        return { ok: false, message: 'Downloaded release artifact is missing.' };
      }
      copyFileSync(downloadedPath, profile.resolvedPath);
      return { ok: true, message: `Replaced binary at ${profile.resolvedPath}` };
    }
    return { ok: false, message: `Unsupported install channel: ${channel}` };
  } catch (error) {
    return { ok: false, message: error instanceof Error ? error.message : String(error) };
  }
}

async function defaultRollback(
  profile: InstallationProfile,
): Promise<{ ok: boolean; verifiedVersion?: string; message?: string }> {
  const record: UpdateRecord = await rollbackUpdate({ force: true });
  const verifiedVersion = probeBinaryVersion(profile.executablePath);
  const ok = record.phase === 'ROLLED_BACK' && Boolean(verifiedVersion);
  return {
    ok,
    verifiedVersion,
    message: ok
      ? `Rolled back and verified v${verifiedVersion}`
      : record.message ?? 'Rollback did not pass --version verification.',
  };
}

async function defaultHealthCheck(profile: InstallationProfile): Promise<{ ok: boolean; message?: string }> {
  const version = probeBinaryVersion(profile.executablePath);
  return version
    ? { ok: true, message: `CLI responded with v${version}` }
    : { ok: false, message: 'Updated binary failed lightweight --version health check.' };
}

function resolveConfigDirPath(): string {
  return path.dirname(updateDir());
}

function recordTelemetrySafe(
  profile: InstallationProfile,
  status: SelfUpdateStatus,
  fromVersion: string,
  toVersion?: string,
  durationMs?: number,
  errorCode?: string,
): void {
  try {
    recordUpdateTelemetry({
      os: profile.platform,
      arch: profile.arch,
      previousVersion: fromVersion,
      targetVersion: toVersion ?? fromVersion,
      verifiedVersion: status === 'updated' ? toVersion : undefined,
      installChannel: profile.channel,
      durationMs: durationMs ?? 0,
      errorClassification: errorCode,
      finalStatus:
        status === 'updated'
          ? 'completed'
          : status === 'rolled_back'
            ? 'rolled_back'
            : status === 'action_required'
              ? 'action_required'
              : 'failed',
    });
  } catch {
    // Telemetry is best-effort and must never break self-update.
  }
}

export async function runSelfUpdate(
  options: SelfUpdateOptions = {},
  deps: SelfUpdateDeps = {},
): Promise<SelfUpdateResult> {
  const now = deps.now ?? (() => Date.now());
  const startedAt = now();
  const steps: SelfUpdateStep[] = [];

  // Step 1: Detect installation
  const detect = deps.detect ?? (() => detectInstallation({ releaseChannel: loadUpdateConfig().channel }));
  const profile = detect();
  const channel = options.channel ? normalizeUpdateChannel(options.channel) : profile.releaseChannel;
  steps.push({
    label: 'Detect installation',
    ok: true,
    detail: `${profile.channel} (${profile.installedVersion}) at ${profile.executablePath}`,
  });

  const baseResult = (
    partial: Omit<
      SelfUpdateResult,
      'installedVersion' | 'channel' | 'installMethod' | 'executablePath' | 'resolvedPath' | 'platform' | 'steps' | 'durationMs'
    >,
  ): SelfUpdateResult => ({
    ...partial,
    installedVersion: profile.installedVersion,
    channel,
    installMethod: profile.channel,
    executablePath: profile.executablePath,
    resolvedPath: profile.resolvedPath,
    platform: `${profile.platform}/${profile.arch}`,
    steps,
    durationMs: Math.max(0, now() - startedAt),
  });

  // Step 2: Handle --rollback
  if (options.rollback) {
    const doRollback = deps.rollback ?? defaultRollback;
    const rb = await doRollback(profile);
    steps.push({
      label: 'Rollback installation',
      ok: rb.ok,
      detail: rb.message,
    });
    if (!rb.ok || !rb.verifiedVersion) {
      recordTelemetrySafe(profile, 'failed', profile.installedVersion, undefined, now() - startedAt, 'ROLLBACK_FAILED');
      return baseResult({
        ok: false,
        status: 'failed',
        rollbackAttempted: true,
        rollbackVerified: false,
        message: rb.message ?? 'Rollback failed verification.',
      });
    }
    recordTelemetrySafe(profile, 'rolled_back', profile.installedVersion, rb.verifiedVersion, now() - startedAt);
    return baseResult({
      ok: true,
      status: 'rolled_back',
      verifiedVersion: rb.verifiedVersion,
      rollbackAttempted: true,
      rollbackVerified: true,
      message: `Rolled back and verified v${rb.verifiedVersion}.`,
    });
  }

  // Step 3: Unsupported / dev-linked / source-checkout guard
  if (UNSUPPORTED_SELF_UPDATE_CHANNELS.has(profile.channel)) {
    steps.push({
      label: 'Validate install channel',
      ok: false,
      detail: `Channel ${profile.channel} cannot be self-updated.`,
    });
    return baseResult({
      ok: false,
      status: 'action_required',
      message: `Self-update is not supported for ${profile.channel} installations. Update via git/package workspace.`,
    });
  }

  // Step 4: PATH conflict guard (unless --force)
  if (profile.conflictingInstallations.length > 0 && !options.force) {
    steps.push({
      label: 'Check PATH conflicts',
      ok: false,
      detail: `${profile.conflictingInstallations.length} conflicting installation(s) detected`,
    });
    return baseResult({
      ok: false,
      status: 'conflict_blocked',
      conflictDetails: profile.conflictDetails,
      message: 'Multiple Wazir installations found on PATH. Resolve conflicts or pass --force.',
    });
  }
  steps.push({ label: 'Check PATH conflicts', ok: true, detail: 'No blocking conflicts' });

  // Step 5: Fetch releases
  const doFetch = deps.fetchReleases ?? ((ch: UpdateChannel) => fetchReleases(ch));
  let releases: GitHubRelease[];
  try {
    releases = await doFetch(channel);
    steps.push({ label: 'Fetch releases', ok: true, detail: `${releases.length} release(s) found` });
  } catch (error) {
    const msg = error instanceof Error ? error.message : String(error);
    steps.push({ label: 'Fetch releases', ok: false, detail: msg });
    return baseResult({
      ok: false,
      status: 'failed',
      message: `Failed to fetch releases: ${msg}`,
    });
  }

  // Step 6: Resolve channel release
  const resolved = await resolveChannelRelease({
    releases,
    installChannel: profile.channel,
    updateChannel: channel,
    requestedVersion: options.version,
    platform: profile.platform,
    arch: profile.arch,
  });
  const targetRelease = resolved.release;
  if (!targetRelease) {
    steps.push({ label: 'Resolve target release', ok: false, detail: 'No matching release found' });
    return baseResult({
      ok: false,
      status: 'failed',
      publicationLag: resolved.publicationLag,
      message: options.version
        ? `Requested version ${options.version} was not found on channel ${channel}.`
        : `No eligible release found for channel ${channel}.`,
    });
  }

  const targetVersion = normalizeVersionTag(targetRelease.tag_name);
  const installedClean = normalizeVersionTag(profile.installedVersion);
  steps.push({
    label: 'Resolve target release',
    ok: true,
    detail: `v${targetVersion} (${channel})`,
  });

  // Step 7: Semver comparison (never auto-downgrade when installed > latest stable unless explicit --version --force)
  const cmp = compareSemver(installedClean, targetVersion);
  if (cmp >= 0 && !(options.version && options.force)) {
    steps.push({
      label: 'Compare versions',
      ok: true,
      detail: cmp === 0 ? `Already on v${installedClean}` : `Installed v${installedClean} is newer than v${targetVersion}`,
    });
    return baseResult({
      ok: true,
      status: 'up_to_date',
      targetVersion,
      publicationLag: resolved.publicationLag,
      message:
        cmp === 0
          ? `Wazir is already up to date (v${installedClean}).`
          : `Installed version v${installedClean} is ahead of ${channel} (v${targetVersion}).`,
    });
  }
  steps.push({
    label: 'Compare versions',
    ok: true,
    detail: `v${installedClean} → v${targetVersion}`,
  });

  // Step 8: --check exits cleanly without modifying anything
  if (options.check) {
    return baseResult({
      ok: true,
      status: 'update_available',
      targetVersion,
      publicationLag: resolved.publicationLag,
      message: `Update available: v${installedClean} → v${targetVersion}`,
    });
  }

  // Step 9: Active fleet jobs guard (unless --force)
  const checkActive = deps.inspectActiveWork ?? (() => inspectActiveWork());
  const activeWork = await checkActive();
  if (activeWork.busy && !options.force) {
    steps.push({
      label: 'Check active work',
      ok: false,
      detail: activeWork.reasons.join('; ') || 'Active Wazir jobs running',
    });
    return baseResult({
      ok: false,
      status: 'deferred_busy',
      targetVersion,
      message: 'Update deferred because Wazir jobs are currently running. Pass --force to override.',
    });
  }
  steps.push({ label: 'Check active work', ok: true, detail: 'No blocking jobs' });

  // Step 10: Compatibility check
  const checkCompat =
    deps.checkCompatibility ??
    ((fromVersion: string, toVersion: string) =>
      checkUpgradeCompatibility({
        configDirPath: resolveConfigDirPath(),
        currentVersion: fromVersion,
        targetVersion: toVersion,
      }));
  const compat = checkCompat(installedClean, targetVersion);
  if (!compat.compatible) {
    steps.push({
      label: 'Check compatibility',
      ok: false,
      detail: compat.reasons.join('; '),
    });
    return baseResult({
      ok: false,
      status: 'action_required',
      targetVersion,
      message: `Upgrade blocked by compatibility check: ${compat.reasons.join('; ')}`,
    });
  }
  steps.push({ label: 'Check compatibility', ok: true, detail: 'Compatible' });

  // Step 11: --dry-run (zero mutations)
  if (options.dryRun) {
    steps.push({
      label: 'Dry run plan',
      ok: true,
      detail: `Would update ${profile.channel} from v${installedClean} to v${targetVersion}`,
    });
    return baseResult({
      ok: true,
      status: 'dry_run',
      targetVersion,
      publicationLag: resolved.publicationLag,
      message: `Dry run: would update v${installedClean} → v${targetVersion} via ${profile.channel}.`,
    });
  }

  // Step 12: Acquire update lock
  const releaseLock = acquireUpdateLock();
  if (!releaseLock) {
    steps.push({ label: 'Acquire update lock', ok: false, detail: 'Another update is in progress' });
    return baseResult({
      ok: false,
      status: 'deferred_busy',
      targetVersion,
      message: 'Another Wazir update is currently in progress.',
    });
  }
  steps.push({ label: 'Acquire update lock', ok: true });

  try {
    // Step 13: Capture user state fingerprint
    const doCapture = deps.captureState ?? (() => captureUserStateFingerprint(resolveConfigDirPath()));
    const stateBefore = doCapture();
    steps.push({ label: 'Snapshot user config', ok: true });

    // Download artifact for binary/script channels
    let downloadedPath: string | undefined;
    if (profile.channel === 'standalone-binary' || profile.channel === 'install-script') {
      const doDownload = deps.download ?? ((rel: GitHubRelease) => downloadAndVerifyRelease(rel));
      const dl = await doDownload(targetRelease);
      downloadedPath = dl.path;
      steps.push({ label: 'Download & verify artifact', ok: true, detail: dl.path });
    }

    // Step 14: Execute channel-specific install
    const doInstall = deps.runPackageManager ?? defaultRunPackageManager;
    const installRes = await doInstall(profile.channel, targetVersion, profile, downloadedPath);
    if (!installRes.ok) {
      steps.push({ label: 'Install update', ok: false, detail: installRes.message });
      recordTelemetrySafe(profile, 'failed', installedClean, targetVersion, now() - startedAt, 'INSTALL_FAILED');
      return baseResult({
        ok: false,
        status: 'failed',
        targetVersion,
        message: installRes.message ?? 'Update installation failed.',
      });
    }
    steps.push({ label: 'Install update', ok: true, detail: installRes.message });

    // Step 15: Post-install verification (consistency + health check + config preservation)
    const doVerifyConsistency =
      deps.verifyConsistency ??
      ((expectedVersion: string, prof: InstallationProfile) =>
        verifyPostUpdateConsistency({
          expectedVersion,
          expectedExecutablePath: prof.executablePath,
          platform: prof.platform,
        }));
    const consistency = doVerifyConsistency(targetVersion, profile);
    const doHealthCheck = deps.healthCheck ?? defaultHealthCheck;
    const health = await doHealthCheck(profile);

    if (!consistency.ok || !health.ok) {
      const reason = !consistency.ok
        ? consistency.issues.join('; ')
        : health.message ?? 'Health check failed';
      steps.push({ label: 'Verify updated binary', ok: false, detail: reason });

      const doRollback = deps.rollback ?? defaultRollback;
      const rb = await doRollback(profile);
      steps.push({ label: 'Automatic rollback', ok: rb.ok, detail: rb.message });
      recordTelemetrySafe(
        profile,
        rb.ok ? 'rolled_back' : 'failed',
        installedClean,
        targetVersion,
        now() - startedAt,
        'POST_UPDATE_VERIFY_FAILED',
      );
      return baseResult({
        ok: false,
        status: rb.ok ? 'rolled_back' : 'failed',
        targetVersion,
        verifiedVersion: rb.verifiedVersion,
        rollbackAttempted: true,
        rollbackVerified: rb.ok,
        message: rb.ok
          ? `Post-update verification failed (${reason}); rolled back to v${rb.verifiedVersion}.`
          : `Post-update verification failed (${reason}) and rollback could not be verified.`,
      });
    }
    steps.push({ label: 'Verify updated binary', ok: true, detail: `v${targetVersion} verified` });

    const doVerifyState =
      deps.verifyState ?? ((before: UserStateFingerprint) => verifyUserStatePreserved(before, resolveConfigDirPath()));
    const stateCheck = doVerifyState(stateBefore);
    steps.push({
      label: 'Verify config preservation',
      ok: stateCheck.preserved,
      detail: stateCheck.preserved
        ? 'All user config preserved'
        : [...stateCheck.missingFiles, ...stateCheck.modifiedFiles].join('; '),
    });

    recordTelemetrySafe(profile, 'updated', installedClean, targetVersion, now() - startedAt);
    return baseResult({
      ok: true,
      status: 'updated',
      targetVersion,
      verifiedVersion: targetVersion,
      publicationLag: resolved.publicationLag,
      message: `Wazir updated: v${installedClean} → v${targetVersion}`,
    });
  } finally {
    releaseLock();
  }
}

export function formatSelfUpdateTerminal(result: SelfUpdateResult): string {
  const lines: string[] = ['WAZIR UPDATE', ''];
  lines.push(`Channel:   ${result.channel} (${result.installMethod})`);
  lines.push(`Binary:    ${result.executablePath}`);
  lines.push('');

  for (const step of result.steps) {
    const symbol = step.ok ? '✓' : '✗';
    lines.push(`  ${symbol} ${step.label}${step.detail ? ` — ${step.detail}` : ''}`);
  }
  lines.push('');

  if (result.status === 'updated') {
    lines.push(`Wazir updated: v${result.installedVersion} → v${result.verifiedVersion ?? result.targetVersion}`);
  } else if (result.status === 'up_to_date') {
    lines.push(`Wazir is up to date (v${result.installedVersion}).`);
  } else if (result.status === 'update_available') {
    lines.push(`Update available: v${result.installedVersion} → v${result.targetVersion}`);
  } else if (result.status === 'dry_run') {
    lines.push(`Dry-run plan: v${result.installedVersion} → v${result.targetVersion} (${result.installMethod})`);
  } else if (result.status === 'conflict_blocked') {
    lines.push('WARNING: Conflicting Wazir installations detected on PATH:');
    for (const detail of result.conflictDetails ?? []) {
      lines.push(`  - ${detail}`);
    }
    lines.push('Resolve conflicts or re-run with --force.');
  } else if (result.status === 'rolled_back') {
    lines.push(`Rolled back: ${result.message}`);
  } else {
    lines.push(`Error (${result.status}): ${result.message}`);
  }

  return lines.join('\n');
}
