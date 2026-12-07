import { execFile } from 'node:child_process';
import { access, constants, stat } from 'node:fs/promises';
import path from 'node:path';
import { promisify } from 'node:util';
import type { QualificationTestCase } from './runner.js';

const runFile = promisify(execFile);
export const DESKTOP_SUITE_PROFILE = 'desktop-suite';

export const DESKTOP_SUITE_APPS = [
  { name: 'SHAH.app', bundleId: 'bot.wael.aios.shah', scheme: 'shah' },
  { name: 'MIDAN.app', bundleId: 'bot.wael.aios.midan', scheme: 'midan' },
  { name: 'HISN Q.app', bundleId: 'bot.wael.aios.hisn-q', scheme: 'hisnq' },
  { name: 'HIWAR.app', bundleId: 'bot.wael.aios.hiwar', scheme: 'hiwar' },
] as const;

export function desktopSuiteChecks(): QualificationTestCase[] {
  const directory = process.env.WAZIR_DESKTOP_SUITE_DIR || '/Applications';
  return DESKTOP_SUITE_APPS.flatMap(({ name, bundleId, scheme }) => {
    const bundle = path.join(path.resolve(directory), name);
    const plist = path.join(bundle, 'Contents', 'Info.plist');
    const checks: Array<{ gate: string; label: string; suffix?: string; verify: (timeout: number) => Promise<void> }> = [
      {
        gate: 'SHAH',
        label: 'code signature',
        verify: async (timeout: number) => {
          await runFile('/usr/bin/codesign', ['--verify', '--deep', '--strict', bundle], { timeout });
        },
      },
      {
        gate: 'FIL',
        label: 'bundle identity, URL scheme, and executable',
        verify: async (timeout: number) => {
          const { stdout } = await runFile('/usr/bin/plutil', ['-convert', 'json', '-o', '-', plist], { timeout });
          const info = JSON.parse(stdout);
          if (info.CFBundleIdentifier !== bundleId ||
              !info.CFBundleURLTypes?.some((type: { CFBundleURLSchemes?: string[] }) => type.CFBundleURLSchemes?.includes(scheme))) {
            throw new Error(`Expected bundle identifier ${bundleId} and URL scheme ${scheme}`);
          }
          const executable = info.CFBundleExecutable;
          if (typeof executable !== 'string' || !executable || executable === '.' ||
              executable === '..' || path.basename(executable) !== executable) {
            throw new Error('Invalid CFBundleExecutable');
          }
          const executablePath = path.join(bundle, 'Contents', 'MacOS', executable);
          if (!(await stat(executablePath)).isFile()) throw new Error('Bundle executable is not a file');
          await access(executablePath, constants.X_OK);
        },
      },
    ];
    if (scheme === 'hisnq') {
      checks.push({
        gate: 'FIL',
        suffix: '-RUNTIME',
        label: 'bundled backend runtime and emergency access runbook',
        verify: async (timeout: number) => {
          const resources = path.join(bundle, 'Contents', 'Resources');
          const backend = path.join(resources, 'backend');
          const python = path.join(resources, 'backend-runtime', 'bin', 'python3.12');
          const runbook = path.join(backend, 'docs', 'runbooks', 'emergency-access.md');
          if (!(await stat(runbook)).isFile()) throw new Error(`Runbook is not a file: ${runbook}`);
          await runFile(python, ['-B', '-P', '-s', '-c', 'import z3, assurance.engine, cryptography'], {
            env: { ...process.env, PYTHONPATH: backend },
            timeout,
          });
        },
      });
    }
    return checks.map(({ gate, label, suffix = '', verify }): QualificationTestCase => ({
      id: `Q-DESKTOP-${gate}-${scheme.toUpperCase()}${suffix}`,
      name: `${name} ${label}`,
      scope: DESKTOP_SUITE_PROFILE,
      subsystem: 'DESKTOP_SUITE',
      severity: 'P0',
      mandatory: true,
      execute: async ({ timeoutMs }) => {
        const start = Date.now();
        await verify(timeoutMs);
        return { passed: true, durationMs: Date.now() - start, message: bundle };
      },
    }));
  });
}
