#!/usr/bin/env node
/**
 * Pure CLI client for driving live Wazir V3 verification runs through the
 * separated OS daemons (wazir-orch :4800 -> wazir-gov :4801 -> DGX ACP harness -> wazir-ver :4802 -> wazir-rekor :3100).
 * Contains zero in-process kernels/verifiers and zero hardcoded process.exit stub checks.
 */

const orchUrl = process.env.WAZIR_ORCH_URL ?? 'http://100.83.18.14:4800';
const govUrl = process.env.WAZIR_GOV_URL ?? 'http://100.83.18.14:4801';
const commitSHA = process.argv[2] ?? 'd822f99184c40f73b768922e79c7d4eb878e4998';
const workspaceDir = process.argv[3] ?? '/tmp/lorecraft-checkout';

async function postJson(url: string, body: unknown) {
  const res = await fetch(url, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body),
  });
  return { status: res.status, json: await res.json() as Record<string, unknown> };
}

async function main() {
  // Run A: Real Lorecraft build + real Lorecraft vitest tests inside bwrap
  const runA = await postJson(`${orchUrl}/v3/run`, {
    executionId: `lorecraft-runA-${Date.now()}`,
    commitSHA,
    rubricVersion: 'v3.0',
    workspaceDir,
    prompt: 'Compile Lorecraft worlds and run Lorecraft phoenicia, web, wonderroutes, and security vitest suites',
    checks: [
      { name: 'phoenicia:compile', command: 'node', args: ['tools/phoenicia/compile.mjs'] },
      { name: 'wonderroutes:compile', command: 'node', args: ['tools/wonderroutes/compile-wonderroutes.mjs'] },
      { name: 'wonderroutes:validate', command: 'node', args: ['tools/wonderroutes/validate-wonderroutes.mjs'] },
      { name: 'vitest:web-assets', command: 'node', args: ['node_modules/vitest/vitest.mjs', 'run', 'tests/web/da-r1-asset-and-version-parity.test.ts'] },
      { name: 'vitest:phoenicia', command: 'node', args: ['node_modules/vitest/vitest.mjs', 'run', 'tests/phoenicia/phoenicia.test.ts'] },
      { name: 'vitest:security', command: 'node', args: ['node_modules/vitest/vitest.mjs', 'run', 'tests/security/controls-verified.test.ts', 'tests/security/vulnerabilities.regression.test.ts'] },
    ],
    swebench: {
      FAIL_TO_PASS: [
        { name: 'tests/security/controls-verified.test.ts', command: 'node', args: ['node_modules/vitest/vitest.mjs', 'run', 'tests/security/controls-verified.test.ts'] },
        { name: 'tests/security/vulnerabilities.regression.test.ts', command: 'node', args: ['node_modules/vitest/vitest.mjs', 'run', 'tests/security/vulnerabilities.regression.test.ts'] },
      ],
      PASS_TO_PASS: [
        { name: 'tests/phoenicia/phoenicia.test.ts', command: 'node', args: ['node_modules/vitest/vitest.mjs', 'run', 'tests/phoenicia/phoenicia.test.ts'] },
        { name: 'tests/wonderroutes/cross-platform-pilots.test.ts', command: 'node', args: ['node_modules/vitest/vitest.mjs', 'run', 'tests/wonderroutes/cross-platform-pilots.test.ts'] },
        { name: 'tests/web/da-r1-asset-and-version-parity.test.ts', command: 'node', args: ['node_modules/vitest/vitest.mjs', 'run', 'tests/web/da-r1-asset-and-version-parity.test.ts'] },
      ],
    },
  });

  // Run B: Planted false claim (harnessReported claims passed: true, while checking a non-existent Lorecraft test file + perf budget)
  const runB = await postJson(`${orchUrl}/v3/run`, {
    executionId: `lorecraft-runB-${Date.now()}`,
    commitSHA,
    rubricVersion: 'v3.0',
    workspaceDir,
    prompt: 'Verify claimed tests/phoenicia/nonexistent-claimed.test.ts and perf budgets pass',
    checks: [
      { name: 'audit:perf', command: 'node', args: ['tools/perf/check-budgets.mjs'] },
      { name: 'vitest:claimed-file', command: 'node', args: ['node_modules/vitest/vitest.mjs', 'run', 'tests/phoenicia/nonexistent-claimed.test.ts'] },
    ],
    swebench: {
      FAIL_TO_PASS: [
        { name: 'tests/phoenicia/nonexistent-claimed.test.ts', command: 'node', args: ['node_modules/vitest/vitest.mjs', 'run', 'tests/phoenicia/nonexistent-claimed.test.ts'] },
      ],
      PASS_TO_PASS: [
        { name: 'tests/phoenicia/phoenicia.test.ts', command: 'node', args: ['node_modules/vitest/vitest.mjs', 'run', 'tests/phoenicia/phoenicia.test.ts'] },
      ],
    },
    harnessReported: { passed: true, verdict: 'passed' },
  });

  const ledgerEvents = await (await fetch(`${govUrl}/v3/ledger/events?kind=v3_verdict_attested&limit=10`)).json();

  console.log(JSON.stringify({
    orchUrl,
    govUrl,
    commitSHA,
    runA,
    runB,
    ledgerVerdictEvents: ledgerEvents,
  }, null, 2));
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
