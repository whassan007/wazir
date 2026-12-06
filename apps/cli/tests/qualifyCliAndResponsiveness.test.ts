import { describe, it, expect, afterEach } from 'vitest';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import type { AddressInfo } from 'node:net';
import type { Server } from 'node:http';
import { promises as fs } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  AgentRegistry,
  ApprovalQueue,
  ComputerRegistry,
  ContextCompiler,
  ExecutionEngine,
  JobManager,
  JobOrchestrator,
  ModelRegistry,
  PolicyEngine,
  RuntimeRegistry,
  Scheduler,
  WorktreeManager,
} from '@wazir/core';
import { ToolRegistry, defaultTools } from '@wazir/tools';
import { createCodingAgent } from '@wazir/agents';
import { MemoryStore } from '@wazir/shared';
import type { RookEngine } from '../src/engine.js';
import { startDashboardServer } from '../src/dashboardServer.js';

const execFileAsync = promisify(execFile);
const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '../../..');
const waBin = path.join(repoRoot, 'bin', 'wa.js');
const ptyDriver = path.join(__dirname, 'ptyDriver.py');

interface PtyResult {
  exitCode: number | null;
  signalName: string | null;
  killed: boolean;
  steps: Array<{ op: string; ok: boolean; detail?: string }>;
  outputTail: string;
  error?: string;
}

async function runWa(args: string[], homeDir: string, cwd = repoRoot) {
  try {
    const res = await execFileAsync(process.execPath, [waBin, '--home', homeDir, ...args], {
      cwd,
      env: {
        ...process.env,
        WA_HOME: homeDir,
        NO_COLOR: '1',
        FORCE_COLOR: '0',
      },
      maxBuffer: 16 * 1024 * 1024,
    });
    return { stdout: res.stdout, stderr: res.stderr, code: 0 };
  } catch (err: any) {
    return {
      stdout: String(err?.stdout ?? ''),
      stderr: String(err?.stderr ?? ''),
      code: typeof err?.code === 'number' ? err.code : 1,
    };
  }
}

async function runPtyChat(
  script: Record<string, unknown>,
  env: NodeJS.ProcessEnv,
  cwd: string,
): Promise<PtyResult> {
  await fs.access(ptyDriver);
  const full = {
    ...script,
    env,
    cols: 160,
    rows: 40,
    stepTimeout: 5,
  };
  const { stdout } = await execFileAsync(
    'python3',
    [ptyDriver, '--json', JSON.stringify(full), '--', process.execPath, waBin, '--home', String(env.WA_HOME), 'chat'],
    { cwd, env: { ...process.env, ...env }, maxBuffer: 8 * 1024 * 1024 },
  ).catch((err: { stdout?: string; stderr?: string; message?: string }) => {
    const out = (err?.stdout ?? '').trim();
    if (out) {
      return { stdout: out, stderr: err?.stderr ?? '' };
    }
    throw new Error(`ptyDriver failed: ${err?.stderr ?? err?.message ?? 'unknown error'}`);
  });
  const jsonLine = stdout.trim().split('\n').pop() ?? '{}';
  const parsed = JSON.parse(jsonLine) as PtyResult;
  if (parsed.error) throw new Error(`ptyDriver: ${parsed.error}`);
  return parsed;
}

async function buildDashboardTestEngine(projectRoot: string): Promise<RookEngine> {
  const computers = new ComputerRegistry();
  const runtimes = new RuntimeRegistry();
  const models = new ModelRegistry();
  const agents = new AgentRegistry();
  const tools = new ToolRegistry(defaultTools);
  const compiler = new ContextCompiler();
  const executions = new ExecutionEngine();
  const approvalQueue = new ApprovalQueue();
  const jobManager = new JobManager();
  const worktrees = new WorktreeManager(projectRoot);

  computers.register({
    id: 'local',
    name: 'test-computer',
    type: 'workstation',
    local: true,
    os: { platform: os.platform(), architecture: os.arch(), version: os.release() },
    hardware: { cpu: 'test-cpu', cpuCores: 4, memoryGB: 16 },
    capabilities: { canRunLocalModels: true, canExecuteShell: true, hasGpu: false },
    status: 'online',
  });

  const policy = new PolicyEngine({
    autoApproveReadOnly: true,
    requireApprovalForWrite: false,
    requireApprovalForShell: false,
    requireApprovalForNetwork: false,
    requireApprovalForDelete: false,
    allowOutboundNetwork: false,
    blockedPaths: [],
    allowedPaths: [projectRoot],
    maxCostPerExecution: 5,
    maxTokensPerExecution: 100000,
    maxConcurrentExecutions: 4,
  });

  const memory = new MemoryStore();
  const scheduler = new Scheduler(jobManager);
  const orchestrator = new JobOrchestrator({
    jobManager,
    scheduler,
    executionEngine: executions,
    policyEngine: policy,
    approvalQueue,
    worktreeManager: worktrees,
    projectRoot,
  });

  agents.register(createCodingAgent());

  return {
    config: {
      homeDir: projectRoot,
      projectRoot,
      defaultModel: 'test-model',
      defaultProvider: 'ollama',
    },
    computers,
    runtimes,
    models,
    agents,
    tools,
    compiler,
    executions,
    approvalQueue,
    jobManager,
    worktrees,
    policy,
    memory,
    scheduler,
    orchestrator,
    providers: new Map(),
    shutdown: async () => {},
  } as unknown as RookEngine;
}

describe('WAEL AI OS Qualification CLI, PTY Responsiveness & Studio APIs', () => {
  let tmpDir: string | undefined;
  let server: Server | undefined;

  afterEach(async () => {
    if (server) {
      await new Promise<void>((resolve) => server!.close(() => resolve()));
      server = undefined;
    }
    if (tmpDir) {
      await fs.rm(tmpDir, { recursive: true, force: true }).catch(() => {});
      tmpDir = undefined;
    }
  });

  it('1. wa qualify --help and JSON subcommands (inventory, quick, journeys, faults, acceptance)', async () => {
    tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'wazir-qualify-cli-'));

    const helpRes = await runWa(['qualify', '--help'], tmpDir);
    expect(helpRes.stdout).toContain('Usage: wa qualify');
    expect(helpRes.stdout).toContain('inventory');
    expect(helpRes.stdout).toContain('quick');
    expect(helpRes.stdout).toContain('journeys');
    expect(helpRes.stdout).toContain('faults');
    expect(helpRes.stdout).toContain('acceptance');

    const inventoryRes = await runWa(['qualify', 'inventory', '--json'], tmpDir);
    expect(inventoryRes.stdout.trim().length).toBeGreaterThan(0);

    const quickRes = await runWa(['qualify', 'quick', '--json'], tmpDir);
    expect(quickRes.stdout).toContain('Qualification Run:');

    const journeysRes = await runWa(['qualify', 'journeys', '--json'], tmpDir);
    expect(journeysRes.stdout.trim().length).toBeGreaterThan(0);

    const faultsRes = await runWa(['qualify', 'faults', '--json'], tmpDir);
    expect(faultsRes.stdout.trim().length).toBeGreaterThan(0);

    const acceptanceRes = await runWa(['qualify', 'acceptance', '--json'], tmpDir);
    expect(acceptanceRes.stdout.trim().length).toBeGreaterThan(0);
  }, 60000);

  it('2. Real PTY responsiveness on wa chat (pwd, cd <subdir>, ls -la, !ls -la, echo READY, ?hello, /exit)', async () => {
    tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'wazir-qualify-pty-'));
    const workDir = path.join(tmpDir, 'workspace');
    const subDir = path.join(workDir, 'subdir');
    await fs.mkdir(subDir, { recursive: true });
    await fs.writeFile(path.join(subDir, 'marker.txt'), 'ok', 'utf8');

    const result = await runPtyChat(
      {
        steps: [
          { op: 'sleep', seconds: 2 },
          { op: 'send', data: 'pwd\r' },
          { op: 'wait', text: 'workspace' },
          { op: 'send', data: 'cd subdir\r' },
          { op: 'sleep', seconds: 0.3 },
          { op: 'send', data: 'pwd\r' },
          { op: 'wait', text: 'subdir' },
          { op: 'send', data: 'ls -la\r' },
          { op: 'wait', text: 'marker.txt' },
          { op: 'send', data: '!ls -la\r' },
          { op: 'wait', text: 'marker.txt' },
          { op: 'send', data: 'echo READY\r' },
          { op: 'wait', text: 'READY' },
          { op: 'send', data: '?hello\r' },
          { op: 'wait', text: 'hello' },
          { op: 'send', data: '/exit\r' },
          { op: 'exit' },
        ],
      },
      {
        WA_HOME: tmpDir,
        HOME: tmpDir,
        NO_COLOR: '1',
        TERM: 'xterm-256color',
      },
      workDir,
    );

    expect(result.killed).toBe(false);
    expect(result.steps.filter((s) => !s.ok)).toEqual([]);
    expect(result.exitCode).toBe(0);
  }, 60000);

  it('3. Studio Qualification Center API endpoints via startDashboardServer', async () => {
    tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'wazir-qualify-studio-'));
    const engine = await buildDashboardTestEngine(tmpDir);

    server = await startDashboardServer(engine, { port: 0, host: '127.0.0.1' });
    const port = (server.address() as AddressInfo).port;
    const baseUrl = `http://127.0.0.1:${port}`;

    const summaryRes = await fetch(`${baseUrl}/api/v1/qualification/summary`);
    expect(summaryRes.status).toBe(200);
    expect(await summaryRes.json()).toBeTruthy();

    const shahRes = await fetch(`${baseUrl}/api/v1/qualification/shah`);
    expect(shahRes.status).toBe(200);
    expect(await shahRes.json()).toBeTruthy();

    const filRes = await fetch(`${baseUrl}/api/v1/qualification/fil`);
    expect(filRes.status).toBe(200);
    expect(await filRes.json()).toBeTruthy();

    const runsRes = await fetch(`${baseUrl}/api/v1/qualification/runs`);
    expect(runsRes.status).toBe(200);
    expect(await runsRes.json()).toBeTruthy();

    const viewRes = await fetch(`${baseUrl}/control-center/views-qualification.js`);
    expect(viewRes.status).toBe(200);
    const viewJs = await viewRes.text();
    expect(viewJs.length).toBeGreaterThan(0);
  }, 30000);
});
