#!/usr/bin/env node
import fs from 'node:fs';
import path from 'node:path';

const [, , resultsPath = 'vitest-results.json', knownPath = 'tests/known-failures.json'] = process.argv;
const repoRoot = process.cwd();

function validateEntries(arr, label) {
  if (!Array.isArray(arr)) {
    throw new Error(`${label} in ${knownPath} must be a JSON array`);
  }
  const byId = new Map();
  for (const [idx, entry] of arr.entries()) {
    if (!entry || typeof entry !== 'object') {
      throw new Error(`${label}[${idx}] in ${knownPath} must be an object`);
    }
    for (const field of ['id', 'reason', 'since', 'reviewBy']) {
      if (typeof entry[field] !== 'string' || !entry[field].trim()) {
        throw new Error(`${label}[${idx}].${field} in ${knownPath} must be a non-empty string`);
      }
    }
    if (byId.has(entry.id)) {
      throw new Error(`Duplicate id in ${label} (${knownPath}): ${entry.id}`);
    }
    byId.set(entry.id, entry);
  }
  return byId;
}

function loadConfig(raw) {
  if (Array.isArray(raw)) {
    return {
      knownFailures: validateEntries(raw, 'knownFailures'),
      allowedSkips: new Map(),
    };
  }
  if (raw && typeof raw === 'object') {
    return {
      knownFailures: validateEntries(raw.knownFailures ?? [], 'knownFailures'),
      allowedSkips: validateEntries(raw.allowedSkips ?? [], 'allowedSkips'),
    };
  }
  throw new Error(`${knownPath} must be a JSON object or array`);
}

const knownRaw = JSON.parse(fs.readFileSync(path.resolve(knownPath), 'utf8'));
const { knownFailures, allowedSkips } = loadConfig(knownRaw);
const results = JSON.parse(fs.readFileSync(path.resolve(resultsPath), 'utf8'));
const testSuites = Array.isArray(results.testResults) ? results.testResults : [];

if (testSuites.length === 0) {
  console.error(`No testResults found in ${resultsPath}`);
  process.exit(1);
}

const statusById = new Map();
const unexpectedFailures = [];
const knownMatches = [];
const unexpectedSkips = [];
const allowedSkipMatches = [];
let passedCount = 0;
let failedCount = 0;
let skippedCount = 0;

for (const suite of testSuites) {
  const relFile = path.relative(repoRoot, suite.name ?? '').replace(/\\/g, '/');
  const assertions = Array.isArray(suite.assertionResults) ? suite.assertionResults : [];
  if (suite.status === 'failed' && assertions.length === 0) {
    unexpectedFailures.push({
      id: `${relFile} > <suite load failure>`,
      message: suite.message || 'Suite failed to load',
    });
    continue;
  }
  for (const assertion of assertions) {
    const chain = [...(assertion.ancestorTitles ?? []), assertion.title].filter(Boolean).join(' > ');
    const id = `${relFile} > ${chain}`;
    const status = assertion.status ?? 'unknown';
    statusById.set(id, status);

    if (status === 'passed') {
      passedCount += 1;
    } else if (status === 'failed') {
      failedCount += 1;
      if (knownFailures.has(id)) {
        knownMatches.push(id);
      } else {
        const firstMsg = Array.isArray(assertion.failureMessages) && assertion.failureMessages[0]
          ? String(assertion.failureMessages[0]).split(/\r?\n/)[0].trim()
          : 'Assertion failed';
        unexpectedFailures.push({ id, message: firstMsg });
      }
    } else {
      skippedCount += 1;
      if (allowedSkips.has(id)) {
        allowedSkipMatches.push(id);
      } else {
        unexpectedSkips.push(id);
      }
    }
  }
}

const staleKnownFailures = [];
for (const [id, entry] of knownFailures.entries()) {
  const platforms = Array.isArray(entry.platforms)
    ? entry.platforms
    : typeof entry.platform === 'string' && entry.platform !== 'all'
      ? [entry.platform]
      : null;
  if (platforms && !platforms.includes(process.platform)) {
    continue;
  }
  const observed = statusById.get(id);
  if (observed !== 'failed') {
    staleKnownFailures.push({
      id,
      observed: observed ?? 'missing',
      reason: entry.reason,
    });
  }
}

const parsedTotal = passedCount + failedCount + skippedCount;
const reportedTotal = typeof results.numTotalTests === 'number' ? results.numTotalTests : null;

console.log(
  `Vitest verification summary: ${passedCount} passed, ${knownMatches.length} known failures, ${unexpectedFailures.length} unexpected failures, ${allowedSkipMatches.length} allowed skips, ${unexpectedSkips.length} unexpected skips (parsed=${parsedTotal}, runnerReported=${reportedTotal ?? 'missing'}).`,
);

if (knownMatches.length > 0) {
  console.log('\nAllow-listed known failures observed:');
  console.log('| Test ID | Platform | Issue | Reason |');
  console.log('| --- | --- | --- | --- |');
  for (const id of knownMatches) {
    const entry = knownFailures.get(id);
    const plat = entry?.platform ?? (Array.isArray(entry?.platforms) ? entry.platforms.join(',') : 'all');
    const issue = entry?.issue ?? 'n/a';
    const reason = (entry?.reason ?? '').replace(/\|/g, '\\|');
    console.log(`| ${id} | ${plat} | ${issue} | ${reason} |`);
  }
}

let hasError = false;

if (reportedTotal === null || parsedTotal !== reportedTotal) {
  console.error(`\nCount reconciliation FAILED: parsed=${parsedTotal} (passed=${passedCount}, failed=${failedCount}, skipped=${skippedCount}) != runner reported=${reportedTotal}`);
  hasError = true;
}

if (unexpectedFailures.length > 0) {
  console.error('\nUnexpected test failures:');
  console.error('| Test ID | Failure Summary |');
  console.error('| --- | --- |');
  for (const item of unexpectedFailures) {
    const safeMsg = item.message.replace(/\|/g, '\\|').slice(0, 140);
    console.error(`| ${item.id} | ${safeMsg} |`);
  }
  hasError = true;
}

if (unexpectedSkips.length > 0 && allowedSkips.size > 0) {
  console.error('\nUnexpected skipped tests:');
  console.error('| Test ID |');
  console.error('| --- |');
  for (const id of unexpectedSkips) {
    console.error(`| ${id} |`);
  }
  hasError = true;
}

if (staleKnownFailures.length > 0) {
  console.error('\nStale entries in tests/known-failures.json (must be removed when resolved):');
  console.error('| Test ID | Observed Status | Reason |');
  console.error('| --- | --- | --- |');
  for (const item of staleKnownFailures) {
    console.error(`| ${item.id} | ${item.observed} | ${item.reason} |`);
  }
  hasError = true;
}

if (hasError) {
  process.exit(1);
}
