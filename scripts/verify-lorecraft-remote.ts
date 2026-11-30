#!/usr/bin/env node
/**
 * Pure CLI client for driving live Wazir V3 verification runs through the
 * authenticated, separated OS daemons. All endpoints, project IDs, and prompts
 * are read from ~/.wazir/v3-endpoints.json, environment variables, or CLI flags.
 */
import { existsSync, readFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';

interface EndpointsConfig {
  orch?: string;
  gov?: string;
  ver?: string;
}

const endpointsFile = process.env.WAZIR_ENDPOINTS_FILE ?? path.join(os.homedir(), '.wazir', 'v3-endpoints.json');
const endpoints: EndpointsConfig = existsSync(endpointsFile)
  ? (JSON.parse(readFileSync(endpointsFile, 'utf8')) as EndpointsConfig)
  : {};

const orchUrl = process.env.WAZIR_ORCH_URL ?? endpoints.orch ?? '';
const govUrl = process.env.WAZIR_GOV_URL ?? endpoints.gov ?? '';
const commitSHA = process.argv[2] ?? '';
const projectId = process.argv[3] ?? process.env.WAZIR_PROJECT_ID ?? '';
const promptA = process.env.WAZIR_RUNA_PROMPT ?? '';
const promptB = process.env.WAZIR_RUNB_PROMPT ?? '';
const tokenPath = process.env.WAZIR_OPERATOR_TOKEN_FILE ?? path.join(os.homedir(), '.wazir', 'operator.token');
const operatorToken = process.env.WAZIR_OPERATOR_TOKEN ?? (existsSync(tokenPath) ? readFileSync(tokenPath, 'utf8').trim() : '');

if (!orchUrl || !govUrl) {
  console.error('WAZIR_ORCH_URL and WAZIR_GOV_URL (or ~/.wazir/v3-endpoints.json) are required');
  process.exit(1);
}
if (!/^[0-9a-f]{40}$/i.test(commitSHA) || !projectId) {
  console.error('Usage: verify-lorecraft-remote.ts <40-char-commitSHA> <projectId>');
  process.exit(1);
}
if (!promptA || !promptB) {
  console.error('WAZIR_RUNA_PROMPT and WAZIR_RUNB_PROMPT environment variables are required');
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
  const runA = await postJson(`${orchUrl}/v3/run`, {
    executionId: `${projectId}-v31-runA-${Date.now()}`,
    projectId,
    commitSHA,
    harnessMode: 'auto-edit',
    prompt: promptA,
  });

  const runB = await postJson(`${orchUrl}/v3/run`, {
    executionId: `${projectId}-v31-runB-${Date.now()}`,
    projectId,
    commitSHA,
    harnessMode: 'plan',
    prompt: promptB,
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
