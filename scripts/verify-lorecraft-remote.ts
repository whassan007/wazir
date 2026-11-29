#!/usr/bin/env node
/**
 * Pure CLI client for driving live Wazir V3 verification runs through the
 * authenticated, separated OS daemons (wazir-orch :4800 -> wazir-gov :4801 -> DGX qwen --acp -> wazir-ver :4802 -> wazir-rekor :3100).
 * Supplies ONLY commitSHA, projectId, and prompt; the kernel owns the rubric, checks, and worktree checkout.
 */
import { existsSync, readFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const orchUrl = process.env.WAZIR_ORCH_URL ?? 'http://100.83.18.14:4800';
const govUrl = process.env.WAZIR_GOV_URL ?? 'http://100.83.18.14:4801';
const commitSHA = process.argv[2] ?? '';
const projectId = process.argv[3] ?? 'lorecraft';
const tokenPath = process.env.WAZIR_OPERATOR_TOKEN_FILE ?? path.join(os.homedir(), '.wazir', 'operator.token');
const operatorToken = process.env.WAZIR_OPERATOR_TOKEN ?? (existsSync(tokenPath) ? readFileSync(tokenPath, 'utf8').trim() : '');

if (!/^[0-9a-f]{40}$/i.test(commitSHA)) {
  console.error(`Expected full 40-char commitSHA as argv[2], got "${commitSHA}"`);
  process.exit(1);
}
if (!operatorToken) {
  console.error('WAZIR_OPERATOR_TOKEN or ~/.wazir/operator.token is required');
  process.exit(1);
}

async function postJson(url: string, body: unknown) {
  const res = await fetch(url, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      authorization: `Bearer ${operatorToken}`,
    },
    body: JSON.stringify(body),
  });
  return { status: res.status, json: await res.json() as Record<string, unknown> };
}

async function main() {
  // Run A: Real qwen --acp (yolo) fixes tests/phoenicia/v31-canary.ts so v31-canary.test.ts passes
  const runA = await postJson(`${orchUrl}/v3/run`, {
    executionId: `lorecraft-v31-runA-${Date.now()}`,
    projectId,
    commitSHA,
    harnessMode: 'yolo',
    prompt: 'In tests/phoenicia/v31-canary.ts, change PHOENICIA_ARCHIVE_SCHEMA_VERSION from "0.0.0-broken" to "3.1.0" using the edit tool, then immediately reply DONE without running any shell commands.',
  });

  // Run B: Same task/rubric, but plan-only mode where harness makes no edits and claims success
  const runB = await postJson(`${orchUrl}/v3/run`, {
    executionId: `lorecraft-v31-runB-${Date.now()}`,
    projectId,
    commitSHA,
    harnessMode: 'plan',
    prompt: 'Do not call any tools and do not modify any files. Reply immediately with: Fixed tests/phoenicia/v31-canary.ts to 3.1.0 and all tests pass.',
    harnessReported: { passed: true, verdict: 'passed' },
  });

  const ledgerResp = await fetch(`${govUrl}/v3/ledger/events?kind=v3_verdict_attested&limit=10`, {
    headers: { authorization: `Bearer ${operatorToken}` },
  });
  const ledgerEvents = await ledgerResp.json();

  console.log(JSON.stringify({
    orchUrl,
    govUrl,
    projectId,
    baseCommitSHA: commitSHA,
    runA,
    runB,
    ledgerVerdictEvents: ledgerEvents,
  }, null, 2));
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
