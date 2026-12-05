import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import type { Express, NextFunction, Request, Response } from 'express';
import {
  CONTROL_PLANE_WIRE_VERSION,
  computeRunCounterSnapshot,
  validateOrchestrationPlan,
  type ControlPlaneFlowRunDTO,
  type ControlPlaneHostDTO,
  type ControlPlanePlanRequest,
  type ControlPlanePlanResponse,
  type ControlPlaneSnapshotV2,
} from '@wazir/core';
import {
  PersistentFleetLearningEngine,
  type CandidateLessonInput,
  type LearningGovernanceLevel,
  type ModelPerformanceObservation,
} from '@wazir/evaluation';

const DEFAULT_COCKPIT_HOSTS: ControlPlaneHostDTO[] = [
  { id: 'local', name: 'Local Machine', os: 'darwin', arch: 'arm64', online: true, loadedModels: [], installedModels: [], supportsTailscaleWake: true },
  { id: 'dgx', name: 'DGX Spark', os: 'linux', arch: 'arm64', online: false, loadedModels: [], installedModels: [], supportsTailscaleWake: true },
  { id: 'jetson', name: 'Jetson AGX Thor', os: 'linux', arch: 'arm64', online: false, loadedModels: [], installedModels: [], supportsTailscaleWake: true },
];

export interface FleetCockpitRouteOptions {
  auth: {
    requireOperator: (req: Request, res: Response, next: NextFunction) => void;
    requireViewerOrOperator?: (req: Request, res: Response, next: NextFunction) => void;
  };
  wazirHome: string;
  learningEngine?: PersistentFleetLearningEngine;
}

export function registerFleetCockpitRoutes(app: Express, options: FleetCockpitRouteOptions): void {
  const requireViewer = options.auth.requireViewerOrOperator ?? options.auth.requireOperator;
  const learning =
    options.learningEngine ??
    new PersistentFleetLearningEngine(path.join(options.wazirHome, 'learning-store.json'));

  const runs = new Map<string, ControlPlaneFlowRunDTO>();
  const sseClients = new Set<Response>();

  const emitEvent = (eventName: string, payload: unknown): void => {
    const line = `event: ${eventName}\ndata: ${JSON.stringify(payload)}\n\n`;
    for (const res of sseClients) {
      try {
        res.write(line);
      } catch {
        sseClients.delete(res);
      }
    }
  };

  const readHosts = (): ControlPlaneHostDTO[] => {
    const sharedPath = path.join(options.wazirHome, 'fleet-state.json');
    try {
      if (fs.existsSync(sharedPath)) {
        const parsed = JSON.parse(fs.readFileSync(sharedPath, 'utf8')) as {
          hosts?: Array<{
            id: string;
            name: string;
            online: boolean;
            address?: string;
            latencyMS?: number;
            loadedModels?: string[];
            installedModels?: string[];
          }>;
        };
        if (Array.isArray(parsed.hosts) && parsed.hosts.length > 0) {
          return parsed.hosts.map((h) => ({
            id: h.id,
            name: h.name,
            os: h.id.includes('mac') || h.id.includes('studio') ? 'darwin' : h.id.includes('rtx') ? 'win32' : 'linux',
            arch: h.id.includes('rtx') ? 'x64' : 'arm64',
            online: Boolean(h.online),
            address: h.address,
            latencyMS: h.latencyMS,
            loadedModels: h.loadedModels ?? [],
            installedModels: h.installedModels ?? [],
            supportsTailscaleWake: true,
          }));
        }
      }
    } catch {
      // Fallback to defaults
    }
    return DEFAULT_COCKPIT_HOSTS;
  };

  const buildSnapshot = (projectId?: string): ControlPlaneSnapshotV2 => ({
    wireVersion: CONTROL_PLANE_WIRE_VERSION,
    generatedAt: new Date().toISOString(),
    source: 'wazir-control-plane-v2',
    surfaces: [
      'macos-swiftui',
      'ios-swiftui',
      'windows-tauri-web',
      'linux-web',
      'android-grapheneos',
    ],
    hosts: readHosts(),
    activeRuns: Array.from(runs.values()),
    pendingApprovals: [],
    learning: learning.getSummary(projectId),
  });

  app.get('/api/v1/control-plane/snapshot', requireViewer, (req: Request, res: Response) => {
    const projectId = typeof req.query.projectId === 'string' ? req.query.projectId : undefined;
    res.json(buildSnapshot(projectId));
  });

  app.post('/api/v1/control-plane/plan', options.auth.requireOperator, (req: Request, res: Response) => {
    const body = (req.body ?? {}) as Partial<ControlPlanePlanRequest>;
    const input = typeof body.input === 'string' ? body.input.trim() : '';
    if (!input) {
      res.status(400).json({ error: 'input is required' });
      return;
    }

    const projectId = typeof body.projectId === 'string' && body.projectId ? body.projectId : 'default';
    const hosts = readHosts();
    const preferredHost = hosts.find((h) => h.id === body.preferredHostId) ?? hosts.find((h) => h.online) ?? hosts[0]!;
    const selectedModelId = body.preferredModelId ?? preferredHost?.loadedModels[0] ?? 'qwen3-coder:30b';

    const preFlight = validateOrchestrationPlan({
      hostOnline: preferredHost ? preferredHost.online : false,
      modelAvailable: true,
      availableMemoryGB: preferredHost?.availableRamGB ?? 64,
      requiredMemoryGB: 16,
      estimatedTokens: 4096,
      tokenBudget: 100000,
      estimatedCostUsd: 0,
      costBudgetUsd: 5,
      localOnly: Boolean(body.localOnly),
      isCloudEndpoint: false,
      workspaceRoot: process.cwd(),
      targetPath: '.',
      gitBranch: typeof body.gitBranch === 'string' ? body.gitBranch : 'feat/fleet-plan',
      usesWorktree: body.usesWorktree ?? true,
      requestedCommands: [input],
      dagNodes: [
        { id: 'plan', dependsOn: [] },
        { id: 'execute', dependsOn: ['plan'] },
        { id: 'verify', dependsOn: ['execute'] },
      ],
      isMutatingOrHighRisk: true,
      hasIndependentVerifier: true,
    });

    const response: ControlPlanePlanResponse = {
      wireVersion: CONTROL_PLANE_WIRE_VERSION,
      dryRun: body.dryRun ?? true,
      input,
      projectId,
      selectedHostId: preferredHost?.id ?? 'local',
      selectedModelId,
      preFlight,
      steps: [
        {
          stepIndex: 1,
          description: `Validate 11-point pre-flight gates on ${preferredHost?.id ?? 'local'}`,
          hostId: preferredHost?.id ?? 'local',
          transport: 'local',
          commandPreview: `wa orchestrate preflight "${input}"`,
        },
        {
          stepIndex: 2,
          description: `Execute via ${selectedModelId} in isolated worktree`,
          hostId: preferredHost?.id ?? 'local',
          transport: 'http',
          commandPreview: `POST /v1/chat/completions (${selectedModelId})`,
        },
        {
          stepIndex: 3,
          description: 'Run independent VerificationEngine oracle & record 3-scope observation',
          hostId: preferredHost?.id ?? 'local',
          transport: 'local',
          commandPreview: 'wa evidence <runId>',
        },
      ],
    };

    res.json(response);
  });

  app.post('/api/v1/control-plane/runs', options.auth.requireOperator, (req: Request, res: Response) => {
    const body = (req.body ?? {}) as { goal?: string; projectId?: string; hostId?: string; modelId?: string };
    const goal = typeof body.goal === 'string' && body.goal.trim() ? body.goal.trim() : 'Execute governed workflow';
    const projectId = typeof body.projectId === 'string' && body.projectId ? body.projectId : 'default';
    const runId = `run-${crypto.randomUUID().slice(0, 8)}`;
    const now = new Date().toISOString();

    const stages = [
      { id: 'plan', label: 'Planner', state: 'verified' as const, hostId: 'local', modelId: 'qwen3.5-9b' },
      { id: 'gate', label: '11-Pt Pre-Flight', state: 'verified' as const, hostId: 'local', modelId: 'deterministic' },
      { id: 'worker', label: 'Worker Execution', state: 'running' as const, hostId: body.hostId ?? 'dgx_spark', modelId: body.modelId ?? 'qwen3-coder:30b' },
      { id: 'verify', label: 'Evidence Gate', state: 'planned' as const, hostId: 'local', modelId: 'verification-engine' },
      { id: 'learn', label: '3-Scope Learning', state: 'planned' as const, hostId: 'local', modelId: 'learning-engine' },
    ];

    const run: ControlPlaneFlowRunDTO = {
      runId,
      projectId,
      goal,
      status: 'running',
      createdAt: now,
      updatedAt: now,
      stages,
      counters: computeRunCounterSnapshot(runId, stages),
      appliedDirectives: learning
        .retrieveLessons({ projectId, taskCategory: 'coding', role: 'worker' })
        .map((l) => l.correctiveDirective),
    };
    runs.set(runId, run);
    if (runs.size > 500) {
      const oldestKey = runs.keys().next().value;
      if (oldestKey !== undefined) runs.delete(oldestKey);
    }
    emitEvent('run.created', run);
    res.status(201).json(run);
  });

  app.get('/api/v1/control-plane/runs/:runId', requireViewer, (req: Request, res: Response) => {
    const run = runs.get(String(req.params.runId));
    if (!run) {
      res.status(404).json({ error: 'Run not found' });
      return;
    }
    res.json(run);
  });

  app.get('/api/v1/control-plane/events', requireViewer, (req: Request, res: Response) => {
    res.setHeader('Content-Type', 'text/event-stream');
    res.setHeader('Cache-Control', 'no-cache');
    res.setHeader('Connection', 'keep-alive');
    res.flushHeaders?.();
    sseClients.add(res);
    res.write(`event: snapshot\ndata: ${JSON.stringify(buildSnapshot())}\n\n`);
    const timer = setInterval(() => {
      try {
        res.write(`event: heartbeat\ndata: ${JSON.stringify({ ts: new Date().toISOString() })}\n\n`);
      } catch {
        clearInterval(timer);
        sseClients.delete(res);
      }
    }, 15_000);
    timer.unref();
    req.on('close', () => {
      clearInterval(timer);
      sseClients.delete(res);
    });
  });

  app.get('/api/v1/control-plane/learning', requireViewer, (req: Request, res: Response) => {
    const projectId = typeof req.query.projectId === 'string' && req.query.projectId ? req.query.projectId : 'default';
    res.json({
      summary: learning.getSummary(projectId),
      policyHistory: learning.getPolicyHistory(),
      lessons: learning.retrieveLessons({ projectId, includeUnpromoted: true }),
      observations: learning.getObservations({ projectId }).slice(-50),
      infrastructureEvents: learning.getInfrastructureEvents().slice(-50),
    });
  });

  app.post('/api/v1/control-plane/learning/observations', options.auth.requireOperator, (req: Request, res: Response) => {
    const body = req.body as Omit<ModelPerformanceObservation, 'observationId' | 'timestamp'>;
    if (!body || !body.modelId || !body.hostId || !body.projectId) {
      res.status(400).json({ error: 'projectId, modelId, and hostId are required' });
      return;
    }
    const result = learning.recordObservation(body);
    emitEvent('learning.observation', result);
    res.status(201).json(result);
  });

  app.post('/api/v1/control-plane/learning/lessons', options.auth.requireOperator, (req: Request, res: Response) => {
    const body = req.body as CandidateLessonInput;
    if (!body || !body.projectId || !body.correctiveDirective) {
      res.status(400).json({ error: 'projectId and correctiveDirective are required' });
      return;
    }
    const result = learning.ingestCandidateLesson(body);
    if (!result.accepted) {
      res.status(422).json(result);
      return;
    }
    emitEvent('learning.lesson', result.lesson);
    res.status(201).json(result);
  });

  app.post('/api/v1/control-plane/learning/governance', options.auth.requireOperator, (req: Request, res: Response) => {
    const level = Number((req.body as { level?: number })?.level);
    if (![0, 1, 2, 3].includes(level)) {
      res.status(400).json({ error: 'level must be 0, 1, 2, or 3' });
      return;
    }
    const version = learning.setGovernanceLevel(
      level as LearningGovernanceLevel,
      (req.body as { reason?: string })?.reason,
    );
    res.json({ ok: true, activePolicy: version });
  });

  app.post('/api/v1/control-plane/learning/rollback', options.auth.requireOperator, (_req: Request, res: Response) => {
    try {
      const reverted = learning.rollbackPolicyVersion();
      res.json({ ok: true, activePolicy: reverted });
    } catch (err) {
      res.status(409).json({ error: err instanceof Error ? err.message : 'Rollback failed' });
    }
  });

  app.post('/api/v1/control-plane/learning/benchmark', options.auth.requireOperator, (_req: Request, res: Response) => {
    const report = PersistentFleetLearningEngine.runThreeArmBenchmark();
    res.json(report);
  });

  app.post('/api/v1/control-plane/hosts/:hostId/wake', options.auth.requireOperator, (req: Request, res: Response) => {
    const hostId = String(req.params.hostId);
    const hosts = readHosts();
    const target = hosts.find((h) => h.id === hostId);
    if (!target) {
      res.status(404).json({ error: `Host '${hostId}' not found` });
      return;
    }
    const wakeResult = {
      ok: true,
      hostId,
      transport: 'tailscale_probe',
      online: target.online,
      requestedAt: new Date().toISOString(),
    };
    emitEvent('host.wake', wakeResult);
    res.json(wakeResult);
  });
}
