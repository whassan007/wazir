#!/usr/bin/env node
import { createHash, createPrivateKey, createPublicKey, generateKeyPairSync, sign } from 'node:crypto';
import { appendFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { userInfo } from 'node:os';
import path from 'node:path';

function argValue(flag, fallback) {
  const idx = process.argv.indexOf(flag);
  return idx >= 0 && process.argv[idx + 1] ? process.argv[idx + 1] : fallback;
}

const port = Number(argValue('--port', '3100'));
const host = argValue('--host', '0.0.0.0');
const dataDir = argValue('--data-dir', '/var/lib/wazir-rekor');
const enforceOsUser = process.argv.includes('--enforce-os-user');

if (enforceOsUser) {
  const username = userInfo().username;
  if (username !== 'wazir-rekor') {
    console.error(`Rekor service must run as wazir-rekor, got ${username}`);
    process.exit(1);
  }
}

mkdirSync(dataDir, { recursive: true, mode: 0o700 });
const statePath = path.join(dataDir, 'rekor-state.json');
const checkpointLogPath = path.join(dataDir, 'checkpoint.log');

const sha256 = (data) => createHash('sha256').update(data).digest();

let privatePem;
let leaves = [];
let entries = [];

if (existsSync(statePath)) {
  const saved = JSON.parse(readFileSync(statePath, 'utf8'));
  privatePem = saved.privatePem;
  leaves = saved.leaves ?? [];
  entries = saved.entries ?? [];
} else {
  const generated = generateKeyPairSync('ec', { namedCurve: 'P-256' });
  privatePem = generated.privateKey.export({ type: 'pkcs8', format: 'pem' }).toString();
  writeFileSync(statePath, JSON.stringify({ privatePem, leaves: [], entries: [] }), { mode: 0o600 });
}

const privateKey = createPrivateKey(privatePem);
const publicKey = createPublicKey(privateKey);
const logPublicKeyPem = publicKey.export({ type: 'spki', format: 'pem' }).toString();
const logID = sha256(publicKey.export({ type: 'spki', format: 'der' })).toString('hex');

function buildTree(leafBase64List) {
  const leafHashes = leafBase64List.map((b64) => sha256(Buffer.concat([Buffer.from([0]), Buffer.from(b64, 'base64')])));
  let level = leafHashes;
  const levels = [level];
  while (level.length > 1) {
    const next = [];
    for (let i = 0; i < level.length; i += 2) {
      if (i + 1 < level.length) {
        next.push(sha256(Buffer.concat([Buffer.from([1]), level[i], level[i + 1]])));
      } else {
        next.push(level[i]);
      }
    }
    level = next;
    levels.push(level);
  }
  return { root: levels[levels.length - 1][0], levels };
}

function inclusionHashes(levels, index) {
  const hashes = [];
  let idx = index;
  for (let d = 0; d < levels.length - 1; d++) {
    const lvl = levels[d];
    const sib = idx ^ 1;
    if (sib < lvl.length) {
      hashes.push(lvl[sib].toString('hex'));
    }
    idx = Math.floor(idx / 2);
  }
  return hashes;
}

function persistState() {
  writeFileSync(statePath, JSON.stringify({ privatePem, leaves, entries }), { mode: 0o600 });
}

const server = createServer(async (req, res) => {
  const url = new URL(req.url ?? '/', `http://127.0.0.1:${port}`);
  if (req.method === 'GET' && url.pathname === '/health') {
    const body = JSON.stringify({
      status: 'ok',
      service: 'wazir-rekor',
      osUser: userInfo().username,
      pid: process.pid,
      logID,
      treeSize: leaves.length,
      logPublicKeyPem,
    });
    res.writeHead(200, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) });
    res.end(body);
    return;
  }

  if (req.method === 'GET' && url.pathname === '/api/v1/log/checkpoint') {
    const tree = leaves.length > 0 ? buildTree(leaves) : null;
    const body = JSON.stringify({
      logID,
      treeSize: leaves.length,
      rootHash: tree ? tree.root.toString('hex') : null,
      latestCheckpoint: entries.length > 0 ? entries[entries.length - 1].verification.inclusionProof.checkpoint : null,
    });
    res.writeHead(200, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) });
    res.end(body);
    return;
  }

  if (req.method === 'GET' && url.pathname.startsWith('/api/v1/log/entries/')) {
    const idx = Number(url.pathname.slice('/api/v1/log/entries/'.length));
    if (!Number.isInteger(idx) || idx < 0 || idx >= entries.length) {
      res.writeHead(404, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: 'Entry not found' }));
      return;
    }
    const entry = entries[idx];
    const body = JSON.stringify({ [`entry-${idx}`]: entry });
    res.writeHead(200, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) });
    res.end(body);
    return;
  }

  if (req.method === 'POST' && url.pathname === '/api/v1/log/entries') {
    const chunks = [];
    for await (const c of req) chunks.push(c);
    const bodyJson = JSON.parse(Buffer.concat(chunks).toString('utf8'));
    const envelopeJson = bodyJson.spec.proposedContent.envelope;
    const env = JSON.parse(envelopeJson);
    const entryBody = Buffer.from(JSON.stringify({
      apiVersion: '0.0.1',
      kind: 'dsse',
      spec: {
        envelopeHash: { algorithm: 'sha256', value: sha256(envelopeJson).toString('hex') },
        payloadHash: { algorithm: 'sha256', value: sha256(Buffer.from(env.payload, 'base64')).toString('hex') },
        signatures: env.signatures.map((s) => ({ signature: s.sig, verifier: bodyJson.spec.proposedContent.verifiers[0] })),
      },
    }));

    const logIndex = leaves.length;
    leaves.push(entryBody.toString('base64'));
    const { root, levels } = buildTree(leaves);
    const hashes = inclusionHashes(levels, logIndex);
    const checkpoint = `wazir-rekor\n${leaves.length}\n${root.toString('base64')}\n`;
    const noteSig = Buffer.concat([Buffer.alloc(4), sign('sha256', Buffer.from(checkpoint), privateKey)]).toString('base64');
    const signedCheckpoint = `${checkpoint}\n— wazir-rekor ${noteSig}\n`;

    const entryCore = {
      body: entryBody.toString('base64'),
      integratedTime: Math.floor(Date.now() / 1000),
      logID,
      logIndex,
    };
    const canonical = JSON.stringify({
      body: entryCore.body,
      integratedTime: entryCore.integratedTime,
      logID: entryCore.logID,
      logIndex: entryCore.logIndex,
    });
    const entry = {
      ...entryCore,
      verification: {
        signedEntryTimestamp: sign('sha256', Buffer.from(canonical), privateKey).toString('base64'),
        inclusionProof: {
          logIndex,
          treeSize: leaves.length,
          rootHash: root.toString('hex'),
          hashes,
          checkpoint: signedCheckpoint,
        },
      },
    };

    entries.push(entry);
    persistState();
    appendFileSync(checkpointLogPath, `${new Date().toISOString()} idx=${logIndex} treeSize=${leaves.length} root=${root.toString('hex')}\n`);

    const payload = JSON.stringify({ [`entry-${logIndex}`]: entry });
    res.writeHead(201, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(payload) });
    res.end(payload);
    return;
  }

  res.writeHead(404);
  res.end('Not found');
});

server.listen(port, host, () => {
  console.log(JSON.stringify({ status: 'listening', service: 'wazir-rekor', osUser: userInfo().username, pid: process.pid, port, logID, treeSize: leaves.length }));
});
