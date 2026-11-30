import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { checkLicenses } from '../../scripts/ci/check-licenses.mjs';

const fixtureRoot = path.resolve(process.cwd(), 'tests/ci/fixtures/license-check');

describe('scripts/ci/check-licenses.mjs', () => {
  it('enforces lockfile fallback, @wazir/* prefix exclusion, BlueOak/0BSD allowlist, and rejects disallowed licenses', () => {
    const result = checkLicenses({
      root: fixtureRoot,
      lockfile: path.join(fixtureRoot, 'package-lock.json'),
    });

    // (b) @wazir/* excluded by package-name prefix
    expect(result.excludedWorkspace).toBe(1);
    expect(result.scanned).toBe(9);

    // (a) lockfile entry with no license falls back to package.json (fallback-mit passes, missing-license fails as UNKNOWN)
    // (c) BlueOak-1.0.0 and 0BSD are allowed
    expect(result.counts.get('MIT')).toBe(1);
    expect(result.counts.get('BlueOak-1.0.0')).toBe(1);
    expect(result.counts.get('0BSD')).toBe(1);

    // (d) UNKNOWN, UNLICENSED, SSPL, BSL, Commons Clause, and third-party AGPL fail
    const failedPackages = new Map(result.violations.map((v) => [v.pkgName, v.license]));
    expect(failedPackages).toEqual(
      new Map([
        ['missing-license', 'UNKNOWN'],
        ['bad-unlicensed', 'UNLICENSED'],
        ['bad-sspl', 'SSPL-1.0'],
        ['bad-bsl', 'BSL-1.1'],
        ['bad-commons', 'MIT WITH Commons-Clause-1.0'],
        ['bad-agpl', 'AGPL-3.0-only'],
      ]),
    );
  });

  it('passes with 0 violations on the repository package-lock.json', () => {
    const result = checkLicenses({
      root: process.cwd(),
      lockfile: path.join(process.cwd(), 'package-lock.json'),
    });
    expect(result.violations).toEqual([]);
    expect(result.scanned).toBeGreaterThan(100);
  });
});
