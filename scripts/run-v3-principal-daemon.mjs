#!/usr/bin/env node
import { createHash, createPrivateKey, createPublicKey, sign } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { userInfo } from 'node:os';

function argValue(flag, fallback) {
  const idx = process.argv.indexOf(flag);
  return idx >= 0 && process.argv[idx + 1] ? process.argv[idx + 1] : fallback;
}

const role = argValue('--role', '');
const keyPath = argValue('--key', '');
const port = Number(argValue('--port', '0'));
const host = argValue('--host', '0.0.0.0');

if (!['wazir-gov', 'wazir-orch', 'wazir-ver'].includes(role)) {
  console.error(`Invalid --role: ${role}`);
  process.exit(1);
}
const currentUser = userInfo().username;
const currentUid = typeof process.getuid === 'function' ? process.getuid() : -1;
if (currentUser !== role) {
  console.error(`OS user mismatch: expected ${role}, got ${currentUser} (uid=${currentUid})`);
  process.exit(1);
}
if (!keyPath || !Number.isInteger(port) || port <= 0) {
  console.error('Usage: run-v3-principal-daemon.mjs --role <role> --key <pemPath> --port <port>');
  process.exit(1);
}

const privatePem = readFileSync(keyPath, 'utf8');
const privateKey = createPrivateKey(privatePem);
const publicKey = createPublicKey(privateKey);
const spkiDer = publicKey.export({ type: 'spki', format: 'der' });
const keyId = `sha256:${createHash('sha256').update(spkiDer).digest('hex')}`;

const server = createServer((req, res) => {
  const url = new URL(req.url ?? '/', `http://127.0.0.1:${port}`);
  if (req.method === 'GET' && url.pathname === '/health') {
    const body = JSON.stringify({
      status: 'ok',
      principal: role,
      osUser: currentUser,
      uid: currentUid,
      pid: process.pid,
      keyId,
    });
    res.writeHead(200, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) });
    res.end(body);
    return;
  }
  if (req.method === 'POST' && url.pathname === '/sign-health') {
    const payload = Buffer.from(`${role}:${currentUid}:${process.pid}`);
    const sig = sign(null, payload, privateKey).toString('base64');
    const body = JSON.stringify({ principal: role, keyId, sig });
    res.writeHead(200, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) });
    res.end(body);
    return;
  }
  const err = JSON.stringify({ error: 'Not found', principal: role });
  res.writeHead(404, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(err) });
  res.end(err);
});

server.listen(port, host, () => {
  console.log(JSON.stringify({ status: 'listening', role, osUser: currentUser, uid: currentUid, pid: process.pid, port, keyId }));
});
