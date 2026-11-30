#!/usr/bin/env node
import fs from 'node:fs';
import path from 'node:path';

export const ALLOWED_LICENSES = new Set([
  'MIT',
  'Apache-2.0',
  'BSD-2-Clause',
  'BSD-3-Clause',
  '0BSD',
  'ISC',
  'BlueOak-1.0.0',
]);

function parseArgs(argv) {
  let root = process.cwd();
  let lockfile = '';
  for (let i = 2; i < argv.length; i += 1) {
    if (argv[i] === '--root' && argv[i + 1]) {
      root = path.resolve(argv[i + 1]);
      i += 1;
    } else if (argv[i] === '--lockfile' && argv[i + 1]) {
      lockfile = path.resolve(argv[i + 1]);
      i += 1;
    }
  }
  if (!lockfile) {
    lockfile = path.join(root, 'package-lock.json');
  }
  return { root, lockfile };
}

function packageNameFromLockKey(pkgKey) {
  const marker = 'node_modules/';
  const idx = pkgKey.lastIndexOf(marker);
  return idx >= 0 ? pkgKey.slice(idx + marker.length) : pkgKey;
}

export function isAllowedLicenseExpression(expr) {
  if (!expr || typeof expr !== 'string') return false;
  const trimmed = expr.trim();
  if (!trimmed || /^UNLICENSED$/i.test(trimmed)) return false;
  // Any WITH exception (e.g. "MIT WITH Commons-Clause-1.0") or Commons Clause text is rejected.
  if (/\bWITH\b/i.test(trimmed) || /commons[- ]clause/i.test(trimmed)) return false;
  // Reject SSPL / BSL / AGPL variants explicitly.
  if (/\b(?:SSPL|BSL|AGPL)(?:[- ]?\d+(?:\.\d+)*)?(?:-only|-or-later)?\b/i.test(trimmed)) {
    return false;
  }

  const tokens = trimmed
    .replace(/[()]/g, ' ')
    .split(/\s+(?:OR|AND)\s+/i)
    .map((s) => s.trim())
    .filter(Boolean);

  if (tokens.length === 0) return false;
  if (/\s+OR\s+/i.test(trimmed) && !/\s+AND\s+/i.test(trimmed)) {
    return tokens.some((t) => ALLOWED_LICENSES.has(t));
  }
  return tokens.every((t) => ALLOWED_LICENSES.has(t));
}

function resolveLicenseFromPackageJson(root, pkgKey, meta) {
  const candidates = [path.join(root, pkgKey, 'package.json')];
  if (typeof meta?.resolved === 'string' && !meta.resolved.startsWith('http')) {
    candidates.push(path.resolve(root, meta.resolved, 'package.json'));
  }
  for (const pkgPath of candidates) {
    try {
      if (!fs.existsSync(pkgPath)) continue;
      const pkgJson = JSON.parse(fs.readFileSync(pkgPath, 'utf8'));
      if (typeof pkgJson.license === 'string' && pkgJson.license.trim()) {
        return pkgJson.license.trim();
      }
      if (pkgJson.license && typeof pkgJson.license === 'object' && typeof pkgJson.license.type === 'string') {
        return pkgJson.license.type.trim();
      }
      if (Array.isArray(pkgJson.licenses) && pkgJson.licenses.length > 0) {
        return pkgJson.licenses.map((l) => (typeof l === 'string' ? l : l?.type || '')).filter(Boolean).join(' OR ');
      }
    } catch {
      // Try next candidate
    }
  }
  return '';
}

export function checkLicenses({ root, lockfile }) {
  const lock = JSON.parse(fs.readFileSync(lockfile, 'utf8'));
  const packages = lock.packages ?? {};

  let scanned = 0;
  let excludedWorkspace = 0;
  const violations = [];
  const counts = new Map();

  for (const [pkgKey, meta] of Object.entries(packages)) {
    if (!pkgKey.startsWith('node_modules/')) continue;
    const pkgName = packageNameFromLockKey(pkgKey);
    if (pkgName.startsWith('@wazir/')) {
      excludedWorkspace += 1;
      continue;
    }

    scanned += 1;
    let license = typeof meta?.license === 'string' ? meta.license.trim() : '';
    if (!license) {
      license = resolveLicenseFromPackageJson(root, pkgKey, meta);
    }
    const normalized = license || 'UNKNOWN';
    counts.set(normalized, (counts.get(normalized) ?? 0) + 1);
    if (!isAllowedLicenseExpression(normalized)) {
      violations.push({ package: pkgKey, pkgName, license: normalized });
    }
  }

  return { scanned, excludedWorkspace, counts, violations };
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === path.resolve(new URL(import.meta.url).pathname);
if (isMain) {
  const opts = parseArgs(process.argv);
  const { scanned, excludedWorkspace, counts, violations } = checkLicenses(opts);
  console.log(`License check scanned ${scanned} third-party dependencies (excluded ${excludedWorkspace} @wazir/* workspace packages).`);
  for (const [lic, count] of [...counts.entries()].sort((a, b) => a[0].localeCompare(b[0]))) {
    console.log(`  - ${lic}: ${count}`);
  }
  if (violations.length > 0) {
    console.error('\nDisallowed or unknown dependency licenses:');
    for (const v of violations) {
      console.error(`  - ${v.package}: ${v.license}`);
    }
    process.exit(1);
  }
}
