import { describe, it, expect, afterEach } from 'vitest';
import { promises as fs } from 'node:fs';
import { mkdtempSync, writeFileSync, mkdirSync, chmodSync, readFileSync, existsSync } from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import {
  AgentRegistry,
  ApprovalQueue,
  ComputerRegistry,
  ContextCompiler,
  ExecutionEngine,
  JobManager,
  JobOrchestrator,
  ModelRegistry,
  ModelLifecycleService,
  PolicyEngine,
  RuntimeRegistry,
  Scheduler,
  WorktreeManager,
  createTaskPlanner,
} from '@wazir/core';
import { ToolRegistry, defaultTools } from '@wazir/tools';
import { createCodingAgent } from '@wazir/agents';
import type { RuntimeAdapter } from '@wazir/runtimes-interfaces';
import type { Worker } from '@wazir/workers';
import { MemoryStore } from '@wazir/shared';
import type { RookEngine } from '../src/engine.js';
import { TuiTestHarness } from '../src/tui/inputHarness.js';
import { validateFleetConfig, loadConfig } from '../src/config.js';
import { getBuildInfo, formatBuildInfo } from '../src/version.js';
import { checkFleetRouting } from '../src/doctor.js';

const ENV_KEYS = [
  'WAZIR_HOME',
  'WAZIR_FLEET',
  'WAZIR_FLEET_ROUTER_URL',
  'WAZIR_FLEET_DISPATCH',
  'WAZIR_FLEET_MAX_RUNTIME_S',
  'WAZIR_FLEET_LOG_PROMPTS',
] as const;

const savedEnv: Record<string, string | undefined> = {};
const tempDirs: string[] = [];
const servers: http.Server[] = [];

function saveEnv(): void {
  for (const key of ENV_KEYS) savedEnv[key] = process.env[key];
}

function restoreEnv(): void {
  for (const key of ENV_KEYS) {
    if (savedEnv[key] === undefined) delete process.env[key];
    else process.env[key] = savedEnv[key];
  }
}

function makeTempDir(prefix: string): string {
  const dir = mkdtempSync(path.join(os.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

/** Write an executable mock dispatch script that streams a marker and exits 0. */
function writeMockDispatch(dir: string, marker = 'mock-fleet-streamed-ok'): string {
  const dispatchPath = path.join(dir, 'mock-dispatch.sh');
  writeFileSync(
    dispatchPath,
    `#!/bin/sh
echo "${marker}"
touch "${dir}/mock-spawned.flag"
exit 0
`,
    { mode: 0o755 },
  );
  chmodSync(dispatchPath, 0o755);
  return dispatchPath;
}

/** Start a local HTTP stub that returns a fleet.quick router decision. */
function startRouterStub(): Promise<{ url: string; server: http.Server }> {
  return new Promise((resolve) => {
    const server = http.createServer((_req, res) => {
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ choices: [{ message: { content: '{"route":"fleet.quick"}' } }] }));
    });
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      const port = typeof addr === 'object' && addr ? addr.port : 0;
      servers.push(server);
      resolve({ url: `http://127.0.0.1:${port}/v1/chat/completions`, server });
    });
  });
}

/** Replicates buildFleetTestEngine from fleetTui.test.ts. */
async function buildFleetTestEngine(projectRoot: string): Promise<RookEngine> {
  const computers = new ComputerRegistry();
  const runtimes = new RuntimeRegistry();
  const models = new ModelRegistry();
  const agents = new AgentRegistry();
  const tools = new ToolRegistry(defaultTools);
  const compiler = new ContextCompiler();
  const executions = new ExecutionEngine();
  const approvalQueue = new ApprovalQueue();
  const worktrees = new WorktreeManager();

  computers.register({
    id: 'local',
    name: 'test-computer',
    type: 'workstation',
    local: true,
    os: { platform: os.platform(), architecture: os.arch(), version: os.release() },
    hardware: { cpu: 'test-cpu', cpuCores: 8, memoryGB: 32 },
    capabilities: ['localExecution'],
  });

  runtimes.register({
    id: 'fake',
    type: 'other',
    name: 'fake-runtime',
    version: '1.0',
    computerId: 'local',
    capabilities: {
      chat: true,
      streaming: true,
      toolCalling: true,
      structuredOutput: false,
      vision: false,
      embeddings: false,
      reasoning: false,
      modelLoad: false,
      modelUnload: false,
      modelDownload: false,
      statefulChat: false,
      mcp: false,
    },
  });

  runtimes.update('fake', { health: 'healthy' });

  models.register({
    id: 'fake-model',
    name: 'fake-model',
    provider: 'fake',
    family: 'other',
    contextMax: 32_768,
    capabilities: ['generalChat', 'coding'],
    toolCalling: true,
    structuredOutput: false,
    vision: false,
    audio: false,
    embedding: false,
    reasoning: false,
    runtimeCompatibility: 'any',
    local: true,
    createdAt: new Date(),
    updatedAt: new Date(),
  });

  models.upsertInstance({
    id: 'fake-model::local::fake',
    modelId: 'fake-model',
    computerId: 'local',
    runtimeId: 'fake',
    runtimeModelId: 'fake-model',
    loaded: true,
    state: 'READY',
    health: 'healthy',
    contextTokens: 32_768,
  });

  agents.register(createCodingAgent(), 'native');

  const policy = new PolicyEngine({
    projectRoot,
    networkAllowed: false,
    approvalQueue,
  });

  const scheduler = new Scheduler({ computers, runtimes, models, agents });
  const jobManager = new JobManager();
  const orchestrator = new JobOrchestrator({
    scheduler,
    executionEngine: executions,
    policy,
    agents,
    models,
    runtimes,
    computers,
    jobManager,
  });

  let callCount = 0;
  const fakeAdapter: RuntimeAdapter = {
    id: 'fake',
    type: 'other',
    async inspectModel(modelId) { return { modelId, loaded: true, effectiveContext: 32768 }; },
    async probeModel() { return true; },
    async discover() {
      return { id: 'fake', name: 'fake', version: '1.0' };
    },
    async healthCheck() {
      return { status: 'healthy' };
    },
    async cancel() {},
    async listModels() {
      return [{ id: 'fake-model', name: 'fake-model' }];
    },
    async getCapabilities() {
      return {
        chat: true,
        streaming: true,
        toolCalling: true,
        structuredOutput: false,
        vision: false,
        embeddings: false,
        reasoning: false,
        modelLoad: false,
        modelUnload: false,
        modelDownload: false,
        statefulChat: false,
        mcp: false,
      };
    },
    async *generate() {
      callCount++;
      const reply =
        callCount % 2 === 1
          ? '{"action":"plan","content":"inspecting codebase and implementing task"}'
          : '{"action":"done","summary":"all checks passed and task verified"}';

      yield { type: 'token' as const, content: reply };
      yield { type: 'completed' as const, content: reply, usage: { inputTokens: 10, outputTokens: 15, totalTokens: 25 } };
    },
  };

  const fakeWorker = {
    id: 'worker-local',
    computerId: 'local',
    adapterForModel: (modelId: string) => (modelId === 'fake-model' ? fakeAdapter : undefined),
    refreshRuntime: async () => undefined,
  } as unknown as Worker;

  return {
    config: {
      modelContext: {},
      modelCapabilities: {},
      networkAllowed: false,
      allowCommands: [],
      denyCommands: [],
      allowedMcpServers: [],
    },
    projectRoot,
    configDir: path.join(projectRoot, '.wazir'),
    computers,
    runtimes,
    models,
    lifecycle: new ModelLifecycleService({
      executions,
      models,
      runtimes,
      computers,
      agents,
      adapters: new Map([['fake', fakeAdapter]]),
      store: new MemoryStore() as any,
    }),
    agents,
    tools,
    policy,
    scheduler,
    compiler,
    executions,
    approvalQueue,
    orchestrator,
    worktrees,
    planner: createTaskPlanner(),
    adapters: new Map([['fake', fakeAdapter]]),
    discovered: [],
    worker: fakeWorker,
    store: new MemoryStore() as any,
  };
}

describe('fleetHardening — config, build info, doctor, and TUI fleet routing', () => {
  const harnesses: TuiTestHarness[] = [];

  afterEach(async () => {
    restoreEnv();
    for (const h of harnesses) {
      try {
        h.stop();
      } catch {
        /* ignore */
      }
    }
    harnesses.length = 0;
    for (const s of servers) {
      await new Promise<void>((resolve) => {
        s.close(() => resolve());
        s.closeAllConnections?.();
      }).catch(() => undefined);
    }
    servers.length = 0;
    for (const dir of tempDirs) {
      await fs.rm(dir, { recursive: true, force: true }).catch(() => undefined);
    }
    tempDirs.length = 0;
  });

  describe('validateFleetConfig / loadConfig', () => {
    it('accepts a valid local config with an executable mock dispatch script', () => {
      const dir = makeTempDir('wazir-fleet-cfg-');
      const dispatchPath = writeMockDispatch(dir);
      const result = validateFleetConfig(
        { enabled: true, routerUrl: 'http://127.0.0.1:18010/v1/chat/completions', dispatchPath, maxRuntimeS: 900 },
        { checkExecutable: true },
      );
      expect(result.valid).toBe(true);
      expect(result.errors).toEqual([]);
    });

    it('rejects a non-local routerUrl', () => {
      const dir = makeTempDir('wazir-fleet-cfg-');
      const dispatchPath = writeMockDispatch(dir);
      const result = validateFleetConfig(
        { enabled: true, routerUrl: 'https://api.openai.com/v1/chat/completions', dispatchPath },
        { checkExecutable: true },
      );
      expect(result.valid).toBe(false);
      expect(result.errors.join('\n')).toContain('local addresses');
    });

    it('rejects a missing or non-executable dispatchPath', () => {
      const dir = makeTempDir('wazir-fleet-cfg-');
      const missing = path.join(dir, 'does-not-exist.sh');
      const missingResult = validateFleetConfig(
        { enabled: true, routerUrl: 'http://127.0.0.1:18010/v1/chat/completions', dispatchPath: missing },
        { checkExecutable: true },
      );
      expect(missingResult.valid).toBe(false);
      expect(missingResult.errors.join('\n')).toContain('does not exist');

      const nonExec = path.join(dir, 'non-exec.sh');
      writeFileSync(nonExec, '#!/bin/sh\necho hi\n', { mode: 0o644 });
      const nonExecResult = validateFleetConfig(
        { enabled: true, routerUrl: 'http://127.0.0.1:18010/v1/chat/completions', dispatchPath: nonExec },
        { checkExecutable: true },
      );
      expect(nonExecResult.valid).toBe(false);
      expect(nonExecResult.errors.join('\n')).toContain('not executable');
    });

    it('rejects a negative maxRuntimeS', () => {
      const dir = makeTempDir('wazir-fleet-cfg-');
      const dispatchPath = writeMockDispatch(dir);
      const result = validateFleetConfig(
        { enabled: true, routerUrl: 'http://127.0.0.1:18010/v1/chat/completions', dispatchPath, maxRuntimeS: -5 },
        { checkExecutable: true },
      );
      expect(result.valid).toBe(false);
      expect(result.errors.join('\n')).toContain('maxRuntimeS');
    });

    it('loadConfig merges the config.json fleet block and env overrides', () => {
      const home = makeTempDir('wazir-fleet-home-');
      mkdirSync(home, { recursive: true });
      const dispatchPath = writeMockDispatch(home);
      writeFileSync(
        path.join(home, 'config.json'),
        JSON.stringify({
          fleet: {
            enabled: true,
            routerUrl: 'http://127.0.0.1:18010/v1/chat/completions',
            dispatchPath,
            maxRuntimeS: 600,
            logPrompts: false,
          },
        }),
      );

      process.env.WAZIR_HOME = home;
      process.env.WAZIR_FLEET_MAX_RUNTIME_S = '1200';
      process.env.WAZIR_FLEET_LOG_PROMPTS = '1';

      const config = loadConfig();
      expect(config.fleet).toBeDefined();
      expect(config.fleet?.enabled).toBe(true);
      expect(config.fleet?.routerUrl).toBe('http://127.0.0.1:18010/v1/chat/completions');
      expect(config.fleet?.dispatchPath).toBe(dispatchPath);
      // Env overrides config.json
      expect(config.fleet?.maxRuntimeS).toBe(1200);
      expect(config.fleet?.logPrompts).toBe(true);
    });
  });

  describe('getBuildInfo / formatBuildInfo', () => {
    it('reports fleetRouting.builtIn === true', () => {
      const info = getBuildInfo();
      expect(info.fleetRouting.builtIn).toBe(true);
    });

    it('formatBuildInfo includes Fleet routing and built-in', () => {
      const info = getBuildInfo();
      const formatted = formatBuildInfo(info);
      expect(formatted).toContain('Fleet routing:');
      expect(formatted).toContain('built-in');
    });
  });

  describe('checkFleetRouting', () => {
    it('returns PASS for config and router health with a local stub and executable dispatch', async () => {
      const home = makeTempDir('wazir-fleet-doctor-');
      const dispatchPath = writeMockDispatch(home);
      const { url } = await startRouterStub();

      process.env.WAZIR_HOME = home;
      process.env.WAZIR_FLEET = '1';
      process.env.WAZIR_FLEET_ROUTER_URL = url;
      process.env.WAZIR_FLEET_DISPATCH = dispatchPath;

      const engine = { config: loadConfig() } as any;
      const checks = await checkFleetRouting(engine);

      const configCheck = checks.find((c) => c.name === 'fleet routing config');
      const healthCheck = checks.find((c) => c.name === 'fleet router health');
      expect(configCheck?.status).toBe('PASS');
      expect(healthCheck?.status).toBe('PASS');
    });

    it('returns WARN fallback when the router port is closed', async () => {
      const home = makeTempDir('wazir-fleet-doctor-');
      const dispatchPath = writeMockDispatch(home);

      // Reserve a port then close it so nothing is listening.
      const { server, url } = await startRouterStub();
      await new Promise<void>((resolve) => server.close(() => resolve()));
      servers.splice(servers.indexOf(server), 1);

      process.env.WAZIR_HOME = home;
      process.env.WAZIR_FLEET = '1';
      process.env.WAZIR_FLEET_ROUTER_URL = url;
      process.env.WAZIR_FLEET_DISPATCH = dispatchPath;

      const engine = { config: loadConfig() } as any;
      const checks = await checkFleetRouting(engine);

      const healthCheck = checks.find((c) => c.name === 'fleet router health');
      expect(healthCheck?.status).toBe('WARN');
    });

    it('returns FAIL (LOCAL_ONLY) when routerUrl is non-local', async () => {
      const home = makeTempDir('wazir-fleet-doctor-');
      const dispatchPath = writeMockDispatch(home);

      process.env.WAZIR_HOME = home;
      process.env.WAZIR_FLEET = '1';
      process.env.WAZIR_FLEET_ROUTER_URL = 'https://api.openai.com/v1';
      process.env.WAZIR_FLEET_DISPATCH = dispatchPath;

      const engine = { config: loadConfig() } as any;
      const checks = await checkFleetRouting(engine);

      const healthCheck = checks.find((c) => c.name === 'fleet router health');
      expect(healthCheck?.status).toBe('FAIL');
      expect(healthCheck?.message).toContain('LOCAL_ONLY');
    });
  });

  describe('TUI launchJobFromPrompt with fleet enabled (Issue #9)', () => {
    it('routes a benign prompt via the stub, streams the mock dispatch output, and logs a decision', async () => {
      const projectRoot = makeTempDir('wazir-fleet-tui-');
      const home = makeTempDir('wazir-fleet-tui-home-');
      const dispatchPath = writeMockDispatch(home);
      const { url } = await startRouterStub();

      writeFileSync(
        path.join(home, 'config.json'),
        JSON.stringify({
          fleet: {
            enabled: true,
            routerUrl: url,
            dispatchPath,
          },
        }),
      );

      process.env.WAZIR_HOME = home;
      process.env.WAZIR_FLEET = '1';
      process.env.WAZIR_FLEET_ROUTER_URL = url;
      process.env.WAZIR_FLEET_DISPATCH = dispatchPath;

      const engine = await buildFleetTestEngine(projectRoot);
      const harness = new TuiTestHarness({ engine, presentationMode: 'conversation' });
      harnesses.push(harness);
      await harness.start();

      await harness.tui.launchJobFromPrompt('Fix typo in README.md');

      // Wait for the fleet job to finish.
      const deadline = Date.now() + 10_000;
      while ((harness.tui as any).isFleetJobActive() && Date.now() < deadline) {
        await new Promise((r) => setTimeout(r, 25));
      }

      expect((harness.tui as any).isFleetJobActive()).toBe(false);
      expect((harness.tui as any).currentBlockTracker).toBeUndefined();

      const screen = harness.outStream.getOutput();
      expect(screen).toContain('mock-fleet-streamed-ok');

      const assistantTurns = (harness.tui.conversation as any).turns.filter(
        (t: { role: string }) => t.role === 'assistant',
      );
      expect(assistantTurns.some((t: { content: string }) => t.content.includes('mock-fleet-streamed-ok'))).toBe(true);

      const logPath = path.join(home, 'logs', 'fleet-routing.jsonl');
      expect(existsSync(logPath)).toBe(true);
      const lines = readFileSync(logPath, 'utf8').trim().split('\n').filter(Boolean);
      expect(lines.length).toBeGreaterThan(0);
      const entry = JSON.parse(lines[lines.length - 1]);
      expect(entry.route).toBe('fleet.quick');
      expect(entry.source).toBe('router');
    });

    it('refuses a destructive prompt cleanly and spawns nothing', async () => {
      const projectRoot = makeTempDir('wazir-fleet-tui-');
      const home = makeTempDir('wazir-fleet-tui-home-');
      const dispatchPath = writeMockDispatch(home);
      const { url } = await startRouterStub();

      writeFileSync(
        path.join(home, 'config.json'),
        JSON.stringify({
          fleet: {
            enabled: true,
            routerUrl: url,
            dispatchPath,
          },
        }),
      );

      process.env.WAZIR_HOME = home;
      process.env.WAZIR_FLEET = '1';
      process.env.WAZIR_FLEET_ROUTER_URL = url;
      process.env.WAZIR_FLEET_DISPATCH = dispatchPath;

      const engine = await buildFleetTestEngine(projectRoot);
      const harness = new TuiTestHarness({ engine, presentationMode: 'conversation' });
      harnesses.push(harness);
      await harness.start();

      await harness.tui.launchJobFromPrompt('sudo rm -rf /');

      const deadline = Date.now() + 10_000;
      while ((harness.tui as any).isFleetJobActive() && Date.now() < deadline) {
        await new Promise((r) => setTimeout(r, 25));
      }

      expect((harness.tui as any).isFleetJobActive()).toBe(false);
      expect((harness.tui as any).currentBlockTracker).toBeUndefined();

      const screen = harness.outStream.getOutput();
      expect(screen).toContain('review.required');
      expect(existsSync(path.join(home, "mock-spawned.flag"))).toBe(false);
      const logPath = path.join(home, "logs", "fleet-routing.jsonl");
      const entries = readFileSync(logPath, "utf8").trim().split("\n").map((l) => JSON.parse(l));
      expect(entries[entries.length - 1]).toMatchObject({ route: "review.required", role: null, exitCode: 3 });
      expect(screen).not.toContain("mock-fleet-streamed-ok");
    });

    /** A chat with fleet routing on, counting how often the router is asked. */
    async function startFleetChat(slowDispatch = false) {
      const projectRoot = makeTempDir('wazir-fleet-local-');
      const home = makeTempDir('wazir-fleet-local-home-');
      const dispatchPath = writeMockDispatch(home);
      if (slowDispatch) {
        writeFileSync(dispatchPath, `#!/bin/sh\necho run >> "${home}/runs.log"\nsleep 1\nexit 0\n`, { mode: 0o755 });
      }
      const { url, server } = await startRouterStub();
      const router = { asked: 0 };
      server.on('request', () => { router.asked++; });
      process.env.WAZIR_HOME = home;
      process.env.WAZIR_FLEET = '1';
      process.env.WAZIR_FLEET_ROUTER_URL = url;
      process.env.WAZIR_FLEET_DISPATCH = dispatchPath;
      const engine = await buildFleetTestEngine(projectRoot);
      const harness = new TuiTestHarness({ engine, presentationMode: 'conversation' });
      harnesses.push(harness);
      await harness.start();
      return { engine, harness, home, router };
    }

    it.each([
      ['the chat is local-only', (_e: RookEngine, c: any) => { c.executionMode = 'local-only'; }],
      ['the chat route is LOCAL_ONLY', (_e: RookEngine, c: any) => { c.routingMode = 'LOCAL_ONLY'; }],
      ['the setting is local_only', (e: RookEngine) => { (e.config as any).routing = { mode: 'local_only' }; }],
    ])('sends nothing to the router or the fleet when %s', async (_name, limit) => {
      const { engine, harness, home, router } = await startFleetChat();
      limit(engine, harness.tui.conversation);
      await harness.tui.launchJobFromPrompt('Fix typo in README.md');
      expect(router.asked).toBe(0);
      expect(existsSync(path.join(home, 'mock-spawned.flag'))).toBe(false);
      expect(existsSync(path.join(home, 'logs', 'fleet-routing.jsonl'))).toBe(false);
    });

    it('runs queued prompts here once the chat is limited to this computer', async () => {
      const { harness, home, router } = await startFleetChat(true);
      const first = harness.tui.launchJobFromPrompt('Fix typo in README.md');
      const deadline = Date.now() + 10_000;
      while (!existsSync(path.join(home, 'runs.log')) && Date.now() < deadline) await new Promise((r) => setTimeout(r, 20));
      await harness.tui.launchJobFromPrompt('Fix typo in CHANGELOG.md');
      expect((harness.tui as any).fleetJobQueue).toHaveLength(1);
      (harness.tui.conversation as any).routingMode = 'LOCAL_ONLY';
      const relaunched: string[] = [];
      const launch = harness.tui.launchJobFromPrompt.bind(harness.tui);
      harness.tui.launchJobFromPrompt = async (prompt, options) => { relaunched.push(prompt); return launch(prompt, options); };
      await first;
      expect(relaunched).toEqual(['Fix typo in CHANGELOG.md']);
      expect((harness.tui as any).fleetJobQueue).toHaveLength(0);
      expect(router.asked).toBe(1);
      expect(readFileSync(path.join(home, 'runs.log'), 'utf8').trim().split('\n')).toHaveLength(1);
    });
  });
});
