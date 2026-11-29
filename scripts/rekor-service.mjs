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
const host = argValue('--host', '127.0.0.1');
const dataDir = argValue('--data-dir', '/var/lib/wazir-rekor');
const keyFile = argValue('--key-file', '/etc/wazir/keys/rekor/ecdsa.key');
const enforceOsUser = process.argv.includes('--enforce-os-user');

function isTailscaleIpv4(ip) {
  const parts = String(ip).split('.');
  if (parts.length !== 4) return false;
  const nums = parts.map((p) => (/^\d+$/.test(p) ? Number(p) : -1));
  if (nums.some((n) => n < 0 || n > 255)) return false;
  return nums[0] === 100 && nums[1] >= 64 && nums[1] <= 127;
}

if (host !== '127.0.0.1' && host !== 'localhost' && !isTailscaleIpv4(host)) {
  console.error(`Refusing to bind wazir-rekor to non-loopback/non-Tailscale host: ${host}`);
  process.exit(1);
}

const resolvedDataDir = path.resolve(dataDir);
const resolvedKeyFile = path.resolve(keyFile);
if (resolvedKeyFile === resolvedDataDir || resolvedKeyFile.startsWith(`${resolvedDataDir}${path.sep}`)) {
  console.error(`Refusing to store Rekor signing key (${resolvedKeyFile}) inside log data directory (${resolvedDataDir})`);
  process.exit(1);
}

if (enforceOsUser) {
  const username = userInfo().username;
  if (username !== 'wazir-rekor') {
    console.error(`Rekor service must run as wazir-rekor, got ${username}`);
    process.exit(1);
  }
}

mkdirSync(resolvedDataDir, { recursive: true, mode: 0o700 });
mkdirSync(path.dirname(resolvedKeyFile), { recursive: true, mode: 0o700 });
const statePath = path.join(resolvedDataDir, 'rekor-state.json');
const checkpointLogPath = path.join(resolvedDataDir, 'checkpoint.log');

const sha256 = (data) => createHash('sha256').update(data).digest();

let leaves = [];
let entries = [];
let privatePem;

if (existsSync(statePath)) {
  const saved = JSON.parse(readFileSync(statePath, 'utf8'));
  leaves = saved.leaves ?? [];
  entries = saved.entries ?? [];
  if (!existsSync(resolvedKeyFile) && saved.privatePem) {
    privatePem = saved.privatePem;
    writeFileSync(resolvedKeyFile, privatePem, { mode: 0o600 });
    writeFileSync(statePath, JSON.stringify({ leaves, entries }), { mode: 0o600 });
  }
}

if (existsSync(resolvedKeyFile)) {
  privatePem = readFileSync(resolvedKeyFile, 'utf8');
} else {
  const generated = generateKeyPairSync('ec', { namedCurve: 'P-256' });
  privatePem = generated.privateKey.export({ type: 'pkcs8', format: 'pem' }).toString();
  writeFileSync(resolvedKeyFile, privatePem, { mode: 0o600 });
}

if (!existsSync(statePath)) {
  writeFileSync(statePath, JSON.stringify({ leaves, entries }), { mode: 0o600 });
}

const privateKey = createPrivateKey(privatePem);
const publicKey = createPublicKey(privateKey);
const logPublicKeyPem = publicKey.export({ type: 'spki', format: 'pem' }).toString();
const logID = sha256(publicKey.export({ type: 'spki', format: 'der' })).toString('hex');

const rfcLeafHash = (b64) => sha256(Buffer.concat([Buffer.from([0]), Buffer.from(b64, 'base64')]));
const rfcNodeHash = (l, r) => sha256(Buffer.concat([Buffer.from([1]), l, r]));
const largestPow2LessThan = (n) => 2 ** Math.floor(Math.log2(n - 1));

function merkleRoot(leafSlice) {
  if (leafSlice.length === 1) return rfcLeafHash(leafSlice[0]);
  const k = largestPow2LessThan(leafSlice.length);
  return rfcNodeHash(merkleRoot(leafSlice.slice(0, k)), merkleRoot(leafSlice.slice(k)));
}

function inclusionHashesRfc(leafSlice, index) {
  if (leafSlice.length === 1) return [];
  const k = largestPow2LessThan(leafSlice.length);
  if (index < k) {
    return [...inclusionHashesRfc(leafSlice.slice(0, k), index), merkleRoot(leafSlice.slice(k)).toString('hex')];
  }
  return [...inclusionHashesRfc(leafSlice.slice(k), index - k), merkleRoot(leafSlice.slice(0, k)).toString('hex')];
}

function consistencySubproof(m, leafSlice, startFromM) {
  const n = leafSlice.length;
  if (m === n) {
    return startFromM ? [] : [merkleRoot(leafSlice)];
  }
  const k = largestPow2LessThan(n);
  if (m <= k) {
    return [...consistencySubproof(m, leafSlice.slice(0, k), startFromM), merkleRoot(leafSlice.slice(k))];
  }
  return [...consistencySubproof(m - k, leafSlice.slice(k), false), merkleRoot(leafSlice.slice(0, k))];
}

function consistencyHashesRfc(leafSlice, firstSize, secondSize) {
  if (firstSize === secondSize) return [];
  return consistencySubproof(firstSize, leafSlice.slice(0, secondSize), true).map((b) => b.toString('hex'));
}

function persistState() {
  writeFileSync(statePath, JSON.stringify({ leaves, entries }), { mode: 0o600 });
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
    const root = leaves.length > 0 ? merkleRoot(leaves) : null;
    const body = JSON.stringify({
      logID,
      treeSize: leaves.length,
      rootHash: root ? root.toString('hex') : null,
      latestCheckpoint: entries.length > 0 ? entries[entries.length - 1].verification.inclusionProof.checkpoint : null,
    });
    res.writeHead(200, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) });
    res.end(body);
    return;
  }

  if (req.method === 'GET' && url.pathname === '/api/v1/log/proof') {
    const firstSize = Number(url.searchParams.get('firstSize') ?? '0');
    const lastSize = Number(url.searchParams.get('lastSize') ?? String(leaves.length));
    if (!Number.isInteger(firstSize) || !Number.isInteger(lastSize) || firstSize <= 0 || firstSize > lastSize || lastSize > leaves.length) {
      res.writeHead(400, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: 'Invalid firstSize or lastSize for consistency proof' }));
      return;
    }
    const firstRootHash = merkleRoot(leaves.slice(0, firstSize)).toString('hex');
    const secondRootHash = merkleRoot(leaves.slice(0, lastSize)).toString('hex');
    const hashes = consistencyHashesRfc(leaves, firstSize, lastSize);
    const body = JSON.stringify({
      logID,
      firstSize,
      secondSize: lastSize,
      firstRootHash,
      secondRootHash,
      hashes,
      firstCheckpoint: entries[firstSize - 1]?.verification?.inclusionProof?.checkpoint,
      secondCheckpoint: entries[lastSize - 1]?.verification?.inclusionProof?.checkpoint,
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
    const root = merkleRoot(leaves);
    const hashes = inclusionHashesRfc(leaves, logIndex);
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
