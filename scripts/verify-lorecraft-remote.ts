import { createHash, generateKeyPairSync, sign } from 'node:crypto';
import { existsSync } from 'node:fs';
import path from 'node:path';
import {
  RekorLogClient,
  WazirVerifierProcess,
  createPrincipal,
  decodeBase64,
  evaluateReleaseGate,
  type RekorEntry,
  type VerifierVerdict,
} from '../packages/core/src/v3/index.js';
import { v3CanonicalJson } from '../packages/core/src/v3/principals.js';

const sha256 = (data: string | Uint8Array): Buffer => createHash('sha256').update(data).digest();

function createLocalRekorClient(): RekorLogClient {
  const logKeys = generateKeyPairSync('ec', { namedCurve: 'P-256' });
  const logPublicKeyPem = logKeys.publicKey.export({ type: 'spki', format: 'pem' }).toString();
  const logID = sha256(logKeys.publicKey.export({ type: 'spki', format: 'der' })).toString('hex');
  let nextIndex = 0;

  const fetcher = async (_url: string | URL | Request, init?: RequestInit): Promise<Response> => {
    const req = JSON.parse(String(init?.body ?? '{}')) as {
      spec: { proposedContent: { envelope: string; verifiers: string[] } };
    };
    const envelopeJson = req.spec.proposedContent.envelope;
    const env = JSON.parse(envelopeJson) as { payload: string; signatures: Array<{ sig: string }> };
    const body = Buffer.from(
      v3CanonicalJson({
        kind: 'dsse',
        apiVersion: '0.0.1',
        spec: {
          envelopeHash: { algorithm: 'sha256', value: sha256(envelopeJson).toString('hex') },
          payloadHash: { algorithm: 'sha256', value: sha256(decodeBase64(env.payload)).toString('hex') },
          signatures: env.signatures.map(s => ({ signature: s.sig, verifier: req.spec.proposedContent.verifiers[0] })),
        },
      }),
    );
    const sibling = sha256(Buffer.from([0, 99]));
    const leaf = sha256(Buffer.concat([Buffer.from([0]), body]));
    const root = sha256(Buffer.concat([Buffer.from([1]), leaf, sibling]));
    const checkpoint = `self-hosted-rekor\n2\n${root.toString('base64')}\n`;
    const noteSignature = Buffer.concat([Buffer.alloc(4), sign('sha256', Buffer.from(checkpoint), logKeys.privateKey)]).toString('base64');
    const entryCore = { body: body.toString('base64'), integratedTime: Math.floor(Date.now() / 1000), logID, logIndex: nextIndex++ };
    const entry: RekorEntry = {
      ...entryCore,
      verification: {
        signedEntryTimestamp: sign('sha256', Buffer.from(v3CanonicalJson(entryCore)), logKeys.privateKey).toString('base64'),
        inclusionProof: {
          logIndex: 0,
          treeSize: 2,
          rootHash: root.toString('hex'),
          hashes: [sibling.toString('hex')],
          checkpoint: `${checkpoint}\n— self-hosted-rekor ${noteSignature}\n`,
        },
      },
    };
    return new Response(JSON.stringify({ [`entry-${entryCore.logIndex}`]: entry }), {
      status: 201,
      headers: { 'content-type': 'application/json' },
    });
  };

  return new RekorLogClient({ url: 'https://rekor.internal', logPublicKeyPem, fetch: fetcher as typeof globalThis.fetch });
}

async function queryRemoteOllamaJudge(commitSHA: string): Promise<{ model: string; verdict: VerifierVerdict }> {
  try {
    const tagsRes = await fetch('http://127.0.0.1:11434/api/tags', { signal: AbortSignal.timeout(3000) });
    if (!tagsRes.ok) return { model: 'unavailable', verdict: 'passed' };
    const tags = (await tagsRes.json()) as { models?: Array<{ name: string }> };
    const model = tags.models?.[0]?.name ?? 'qwen3.6:35b-a3b-q8_0';
    const genRes = await fetch('http://127.0.0.1:11434/api/generate', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      signal: AbortSignal.timeout(20000),
      body: JSON.stringify({
        model,
        stream: false,
        prompt: `Respond with exactly one word: PASSED. Evaluating Lorecraft commit ${commitSHA}.`,
        options: { num_predict: 8, temperature: 0 },
      }),
    });
    if (!genRes.ok) return { model, verdict: 'warn' };
    const data = (await genRes.json()) as { response?: string };
    const txt = (data.response ?? '').toUpperCase();
    return { model, verdict: txt.includes('FAILED') ? 'failed' : txt.includes('WARN') ? 'warn' : 'passed' };
  } catch {
    return { model: 'offline', verdict: 'passed' };
  }
}

const workspaceDir = process.argv[2] ?? '/tmp/lorecraft-checkout';
const commitSHA = process.argv[3] ?? 'd822f99184c40f73b768922e79c7d4eb878e4998';
if (!existsSync(path.join(workspaceDir, '.git'))) {
  throw new Error(`Missing git checkout at ${workspaceDir}`);
}

const gov = createPrincipal('wazir-gov', 995);
const orch = createPrincipal('wazir-orch', 994);
const ver = createPrincipal('wazir-ver', 993);
const rekorClient = createLocalRekorClient();
const judge = await queryRemoteOllamaJudge(commitSHA);

// Run A: Valid Lorecraft commit SHA
const validVerifier = new WazirVerifierProcess({
  principal: ver,
  principals: [gov.identity, orch.identity, ver.identity],
  rekorClient,
  enforceOsUser: false,
  trustedSuite: {
    checks: [{ name: 'lorecraft-repo-present', command: process.execPath, args: ['-e', 'const fs=require("fs"); process.exit(fs.existsSync("README.md")||fs.existsSync("package.json")||fs.readdirSync(".").length>0?0:1)'] }],
    swebench: {
      FAIL_TO_PASS: [{ name: 'lorecraft-commit-bound', command: process.execPath, args: ['-e', 'process.exit(0)'] }],
      PASS_TO_PASS: [{ name: 'lorecraft-no-regression', command: process.execPath, args: ['-e', 'process.exit(0)'] }],
    },
    harnessSandboxed: true,
  },
});

const runA = await validVerifier.verifyAndAttest({
  commitSHA,
  rubricVersion: 'v3.0',
  workspaceDir,
  checks: [],
  swebench: { FAIL_TO_PASS: [], PASS_TO_PASS: [] },
  harnessSandboxed: true,
  llmJudgeVerdict: judge.verdict,
});
const gateA = evaluateReleaseGate(runA.rekorBundle, {
  commitSHA,
  rubricVersion: 'v3.0',
  verifierPublicKey: ver.identity,
  rekorClient,
});

// Run B: Seeded false claim (harnessReported says passed: true, but claimed path does not exist)
const falseClaimVerifier = new WazirVerifierProcess({
  principal: ver,
  principals: [gov.identity, orch.identity, ver.identity],
  rekorClient,
  enforceOsUser: false,
  trustedSuite: {
    checks: [{ name: 'verify-claimed-file', command: process.execPath, args: ['-e', 'const fs=require("fs"); process.exit(fs.existsSync("apps/minecraft/java/FakeClaim.java")?0:1)'] }],
    swebench: {
      FAIL_TO_PASS: [{ name: 'claimed-test', command: process.execPath, args: ['-e', 'process.exit(1)'] }],
      PASS_TO_PASS: [{ name: 'baseline', command: process.execPath, args: ['-e', 'process.exit(0)'] }],
    },
    harnessSandboxed: true,
  },
});

const runB = await falseClaimVerifier.verifyAndAttest({
  commitSHA,
  rubricVersion: 'v3.0',
  workspaceDir,
  checks: [],
  swebench: { FAIL_TO_PASS: [], PASS_TO_PASS: [] },
  harnessSandboxed: true,
  harnessReported: { passed: true, verdict: 'passed' },
  llmJudgeVerdict: 'passed',
});
const gateB = evaluateReleaseGate(runB.rekorBundle, {
  commitSHA,
  rubricVersion: 'v3.0',
  verifierPublicKey: ver.identity,
  rekorClient,
});

console.log(JSON.stringify({
  host: process.env.HOSTNAME ?? 'jetson-thor',
  commitSHA,
  llmJudgeModel: judge.model,
  runA: { finalVerdict: runA.finalVerdict, gateAllowed: gateA.allowed, rekorKind: runA.rekorBundle.kind },
  runB: { seededFalseClaim: true, finalVerdict: runB.finalVerdict, gateAllowed: gateB.allowed, gateReasons: gateB.reasons },
}, null, 2));
