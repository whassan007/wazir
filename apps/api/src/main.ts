import http from 'node:http';
import https from 'node:https';
import { randomBytes } from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { JsonFileStore, MemoryStore } from '@wazir/shared';
import { createApiState, createApp, startDispatchRecovery } from './server.js';
import { isLoopbackHost } from './auth.js';
import { listenOrFail } from './listenOrFail.js';

const port = Number(process.env.PORT ?? 4800);
const host = process.env.WAZIR_HOST ?? '127.0.0.1';

function ensureLoopbackOperatorToken(wazirHome: string, bindHost: string): void {
  if (!isLoopbackHost(bindHost) || process.env.WAZIR_ALLOW_UNAUTHENTICATED === '1') {
    return;
  }
  const tokenPath = path.join(wazirHome, 'local-operator.token');
  try {
    fs.mkdirSync(wazirHome, { recursive: true });
    let token = process.env.WAZIR_API_TOKEN?.trim();
    if (!token && fs.existsSync(tokenPath)) {
      const existing = fs.readFileSync(tokenPath, 'utf8').trim();
      if (existing.length >= 16) {
        token = existing;
      }
    }
    if (!token) {
      token = randomBytes(32).toString('hex');
    }
    process.env.WAZIR_API_TOKEN = token;
    fs.writeFileSync(tokenPath, `${token}\n`, { mode: 0o600 });
  } catch {
    // Non-fatal if filesystem is read-only
  }
}

function loadLocalTokenFiles(wazirHome: string): void {
  const tokenMappings: Array<{ envKey: string; fileName: string }> = [
    { envKey: 'WAZIR_API_VIEWER_TOKEN', fileName: 'local-viewer.token' },
    { envKey: 'WAZIR_REGISTRATION_TOKEN', fileName: 'registration.token' },
  ];
  for (const { envKey, fileName } of tokenMappings) {
    if (process.env[envKey]?.trim()) continue;
    const tokenPath = path.join(wazirHome, fileName);
    try {
      if (fs.existsSync(tokenPath)) {
        const existing = fs.readFileSync(tokenPath, 'utf8').trim();
        if (existing.length >= 16) {
          process.env[envKey] = existing;
        }
      }
    } catch {
      // Non-fatal if token file cannot be read
    }
  }
}

async function main(): Promise<void> {
  const wazirHome = process.env.WAZIR_HOME ?? path.join(os.homedir(), '.wazir');
  ensureLoopbackOperatorToken(wazirHome, host);
  loadLocalTokenFiles(wazirHome);
  const store = process.env.WAZIR_DATABASE_URL
    ? await (async () => {
        const { createPool, runKvMigration, PostgresStore } = await import('@wazir/database');
        const pool = createPool({ connectionString: process.env.WAZIR_DATABASE_URL });
        await runKvMigration(pool);
        return new PostgresStore(pool);
      })()
    : process.env.WAZIR_IN_MEMORY === '1'
      ? new MemoryStore()
      : new JsonFileStore(path.join(wazirHome, 'wazir.json'));
  const configPath = path.join(wazirHome, 'config.json');
  const config = fs.existsSync(configPath) ? JSON.parse(fs.readFileSync(configPath, 'utf8')) : {};
  const state = await createApiState({ store, modelStartup: config.models?.startup });
  // Binding beyond loopback without an operator token exposes dispatch and
  // history to the whole network segment; make that an explicit choice.
  if (!isLoopbackHost(host) && !process.env.WAZIR_API_TOKEN?.trim()) {
    if (process.env.WAZIR_ALLOW_UNAUTHENTICATED !== '1') {
      console.error(`wazir-api: refusing to bind ${host}:${port} without WAZIR_API_TOKEN (set it, or WAZIR_ALLOW_UNAUTHENTICATED=1 to override)`);
      process.exit(2);
    }
    console.warn(`wazir-api: WARNING — listening on ${host}:${port} with no operator token; anyone on the network can dispatch work`);
  }
  if (!isLoopbackHost(host) && !state.auth.registrationToken && process.env.WAZIR_ALLOW_UNAUTHENTICATED !== '1') {
    console.error(`wazir-api: refusing to bind ${host}:${port} without WAZIR_REGISTRATION_TOKEN (set it, or WAZIR_ALLOW_UNAUTHENTICATED=1 to override)`);
    process.exit(2);
  }
  if (!state.auth.registrationToken) {
    console.warn('wazir-api: WAZIR_REGISTRATION_TOKEN not set; any client may register new computers');
  }
  const app = createApp(state);
  const tlsCert = process.env.WAZIR_TLS_CERT;
  const tlsKey = process.env.WAZIR_TLS_KEY;
  const isTls = Boolean(tlsCert && tlsKey);

  const server = isTls
    ? https.createServer({
        cert: fs.readFileSync(tlsCert!),
        key: fs.readFileSync(tlsKey!),
      }, app)
    : http.createServer(app);

  await listenOrFail(server, port, host, 'wazir-api');
  const stopRecovery = startDispatchRecovery(state);
  const scheme = isTls ? 'https' : 'http';
  console.log(`wazir-api listening${isTls ? ' securely' : ''} on ${scheme}://${host}:${port}`);
  console.log(`  health: ${scheme}://${host}:${port}/health`);
  console.log(`  api:    ${scheme}://${host}:${port}/api/v1/overview`);

  const shutdown = () => {
    stopRecovery();
    server.close(() => process.exit(0));
  };
  process.on('SIGINT', shutdown);
  process.on('SIGTERM', shutdown);
}

main().catch((error) => {
  if (!(error as { alreadyReported?: boolean })?.alreadyReported) {
    console.error(error instanceof Error ? error.message : error);
  }
  process.exit(1);
});
