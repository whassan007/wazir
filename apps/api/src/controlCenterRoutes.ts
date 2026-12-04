import type { Express, NextFunction, Request, Response } from 'express';
import {
  AdapterObservatoryService,
  AdaptiveOptimizerService,
  AiAnalystService,
  BenchmarkAndAnalyticsService,
  ConfigRegistryService,
  ContextObservatoryService,
  ControlCenterIntelligenceEngine,
  EXECUTION_PATTERNS,
  IntelligenceV7Service,
  MissionControlEngine,
  OptimizationActionsService,
  PATTERN_CATALOG,
  ReportingService,
  SetupDiscoveryService,
  buildTopologyGraph,
  type ControlCenterService,
  type ReportFormat,
  type SankeyLens,
  type TimeRangeFilter,
  type TopologyLens,
} from '@wazir/core';

export interface ControlCenterRouteOptions {
  auth: {
    requireOperator: (req: Request, res: Response, next: NextFunction) => void;
    requireViewerOrOperator?: (req: Request, res: Response, next: NextFunction) => void;
  };
  service: ControlCenterService;
}

export function registerControlCenterRoutes(app: Express, options: ControlCenterRouteOptions): void {
  const requireViewer = options.auth.requireViewerOrOperator ?? options.auth.requireOperator;

  // GET /api/v1/control-center/overview
  app.get('/api/v1/control-center/overview', requireViewer, async (req: Request, res: Response) => {
    try {
      const overview = await options.service.getOverview();
      res.json(overview);
    } catch (error) {
      res.status(500).json({ error: 'Failed to fetch overview' });
    }
  });

  // GET /api/v1/control-center/fleet
  app.get('/api/v1/control-center/fleet', requireViewer, async (req: Request, res: Response) => {
    try {
      const fleet = await options.service.getFleet();
      res.json(fleet);
    } catch (error) {
      res.status(500).json({ error: 'Failed to fetch fleet' });
    }
  });

  // POST /api/v1/control-center/fleet/discover
  app.post('/api/v1/control-center/fleet/discover', options.auth.requireOperator, async (req: Request, res: Response) => {
    try {
      const result = await options.service.discoverFleet(req.body);
      res.json(result);
    } catch (error) {
      res.status(500).json({ error: 'Fleet discovery failed' });
    }
  });

  // GET /api/v1/control-center/machines/:id
  app.get('/api/v1/control-center/machines/:id', requireViewer, async (req: Request, res: Response) => {
    try {
      const machine = await options.service.getMachine(String(req.params.id));
      if (!machine) {
        return res.status(404).json({ error: 'Machine not found' });
      }
      res.json(machine);
    } catch (error) {
      res.status(500).json({ error: 'Failed to fetch machine' });
    }
  });

  // GET /api/v1/control-center/models
  app.get('/api/v1/control-center/models', requireViewer, async (req: Request, res: Response) => {
    try {
      const models = await options.service.listModels();
      res.json({ models });
    } catch (error) {
      res.status(500).json({ error: 'Failed to fetch models' });
    }
  });

  // GET /api/v1/control-center/endpoints
  app.get('/api/v1/control-center/endpoints', requireViewer, async (req: Request, res: Response) => {
    try {
      const endpoints = await options.service.listEndpoints();
      res.json({ endpoints });
    } catch (error) {
      res.status(500).json({ error: 'Failed to fetch endpoints' });
    }
  });

  // POST /api/v1/control-center/endpoints/:id/test
  app.post('/api/v1/control-center/endpoints/:id/test', options.auth.requireOperator, async (req: Request, res: Response) => {
    try {
      const result = await options.service.testEndpoint(String(req.params.id), req.body);
      res.json(result);
    } catch (error) {
      const code = (error as { code?: string } | undefined)?.code;
      const message = error instanceof Error ? error.message : 'Endpoint test failed';
      res.status(code === 'ENDPOINT_NOT_FOUND' ? 404 : 500).json({ error: message });
    }
  });

  // GET /api/v1/control-center/runs
  app.get('/api/v1/control-center/runs', requireViewer, async (req: Request, res: Response) => {
    try {
      const allRuns = await options.service.listRuns();
      const rawLimit = Number(req.query.limit ?? 100);
      const limit = Number.isFinite(rawLimit) && rawLimit > 0 ? Math.min(1000, Math.floor(rawLimit)) : 100;
      res.json({ runs: allRuns.slice(0, limit), total: allRuns.length });
    } catch (error) {
      res.status(500).json({ error: 'Failed to fetch runs' });
    }
  });

  // GET /api/v1/control-center/runs/investigation (must precede /runs/:id)
  app.get('/api/v1/control-center/runs/investigation', requireViewer, (req: Request, res: Response) => {
    const projectId = typeof req.query.projectId === 'string' ? req.query.projectId : undefined;
    const status = typeof req.query.status === 'string' ? req.query.status : undefined;
    const limit = Number(req.query.limit ?? 100) || 100;
    res.json(v7Svc.getRunsInvestigation({ projectId, status, limit }));
  });

  // GET /api/v1/control-center/runs/:id
  app.get('/api/v1/control-center/runs/:id', requireViewer, async (req: Request, res: Response) => {
    try {
      const run = await options.service.getRunWithStages(String(req.params.id));
      if (!run) {
        return res.status(404).json({ error: 'Run not found' });
      }
      res.json(run);
    } catch (error) {
      res.status(500).json({ error: 'Failed to fetch run' });
    }
  });

  // POST /api/v1/control-center/runs
  app.post('/api/v1/control-center/runs', options.auth.requireOperator, async (req: Request, res: Response) => {
    try {
      if (!req.body.objective) {
        return res.status(400).json({ error: 'objective is required' });
      }
      const run = await options.service.executeInferenceRun(req.body);
      res.status(201).json(run);
    } catch (error) {
      res.status(500).json({ error: error instanceof Error ? error.message : 'Run execution failed' });
    }
  });

  // POST /api/v1/control-center/runs/:id/pause
  app.post('/api/v1/control-center/runs/:id/pause', options.auth.requireOperator, async (req: Request, res: Response) => {
    try {
      await options.service.pauseRun(String(req.params.id));
      res.status(200).json({ success: true });
    } catch (error) {
      res.status(500).json({ error: 'Failed to pause run' });
    }
  });

  // POST /api/v1/control-center/runs/:id/resume
  app.post('/api/v1/control-center/runs/:id/resume', options.auth.requireOperator, async (req: Request, res: Response) => {
    try {
      await options.service.resumeRun(String(req.params.id));
      res.status(200).json({ success: true });
    } catch (error) {
      res.status(500).json({ error: 'Failed to resume run' });
    }
  });

  // POST /api/v1/control-center/runs/:id/cancel
  app.post('/api/v1/control-center/runs/:id/cancel', options.auth.requireOperator, async (req: Request, res: Response) => {
    try {
      await options.service.cancelRun(String(req.params.id));
      res.status(200).json({ success: true });
    } catch (error) {
      res.status(500).json({ error: 'Failed to cancel run' });
    }
  });

  // GET /api/v1/control-center/events (SSE)
  app.get('/api/v1/control-center/events', requireViewer, async (req: Request, res: Response) => {
    res.setHeader('Content-Type', 'text/event-stream');
    res.setHeader('Cache-Control', 'no-cache, no-transform');
    res.setHeader('Connection', 'keep-alive');
    res.setHeader('X-Accel-Buffering', 'no');
    res.flushHeaders?.();

    const lastEventId = req.headers['last-event-id'] as string | undefined;
    const afterParam = req.query.after as string | undefined;
    const after = afterParam ?? lastEventId ?? undefined;

    // Get initial events
    let events = [];
    try {
      events = options.service.store.listEventsSince(Number(after) || 0);
    } catch (error) {
      // Ignore; will send empty list
    }

    // Send initial events
    for (const event of events) {
      res.write(`id: ${event.seq}\n`);
      res.write(`event: ${event.event_type}\n`);
      res.write(`retry: 3000\n`);
      res.write(`data: ${event.payload_json}\n\n`);
    }
    res.write(': connected\n\n');

    // Set up heartbeat timer
    const timer = setInterval(() => {
      if (res.writableEnded) {
        clearInterval(timer);
        return;
      }
      res.write(': heartbeat\n\n');
    }, 15000);
    timer.unref();

    let lastSeq = events.length > 0 ? events[events.length - 1]!.seq : (Number(after) || 0);
    const pollTimer = setInterval(() => {
      if (res.writableEnded) {
        clearInterval(pollTimer);
        clearInterval(timer);
        return;
      }
      try {
        for (const event of options.service.store.listEventsSince(lastSeq)) {
          lastSeq = event.seq;
          res.write(`id: ${event.seq}\n`);
          res.write(`event: ${event.event_type}\n`);
          res.write(`retry: 3000\n`);
          res.write(`data: ${event.payload_json}\n\n`);
        }
      } catch {
        // ignore transient read errors
      }
    }, 500);
    pollTimer.unref();

    // Handle client disconnect
    req.on('close', () => {
      clearInterval(timer);
      clearInterval(pollTimer);
    });
  });

  // Phase 2-5 Control Center routes
  const adapterObs = new AdapterObservatoryService();
  const contextObs = new ContextObservatoryService();
  const configRegistry = new ConfigRegistryService();
  const missionEngine = new MissionControlEngine();
  const benchmarkSvc = new BenchmarkAndAnalyticsService(options.service.store);
  const optimizerSvc = new AdaptiveOptimizerService();
  const optimizationActionsSvc = new OptimizationActionsService();
  const analystSvc = new AiAnalystService(options.service.store);
  const reportingSvc = new ReportingService(options.service.store);

  app.get('/api/v1/control-center/topology', requireViewer, (req: Request, res: Response) => {
    const lens = (typeof req.query.lens === 'string' ? req.query.lens : 'physical') as TopologyLens;
    const runId = typeof req.query.runId === 'string' ? req.query.runId : undefined;
    res.json(buildTopologyGraph({
      lens,
      machines: options.service.store.listMachines(),
      endpoints: options.service.store.listEndpoints(),
      models: options.service.store.listModelInstances(),
      runs: options.service.store.listRuns(),
      runId,
    }));
  });

  app.get('/api/v1/control-center/adapters', requireViewer, async (_req: Request, res: Response) => {
    try {
      const adapters = await adapterObs.discoverLocalAdapters('local');
      res.json({ adapters });
    } catch (error) {
      res.status(500).json({ error: error instanceof Error ? error.message : 'Failed to discover adapters' });
    }
  });

  app.post('/api/v1/control-center/context/analyze', requireViewer, (req: Request, res: Response) => {
    res.json(contextObs.analyzePromptContext(req.body ?? {}));
  });

  app.get('/api/v1/control-center/patterns', requireViewer, (_req: Request, res: Response) => {
    res.json({ patterns: EXECUTION_PATTERNS.map((id) => PATTERN_CATALOG[id]) });
  });

  app.get('/api/v1/control-center/configs', requireViewer, (req: Request, res: Response) => {
    const configId = typeof req.query.configId === 'string' ? req.query.configId : 'default';
    res.json({ versions: configRegistry.listVersions(configId) });
  });

  app.post('/api/v1/control-center/configs', options.auth.requireOperator, (req: Request, res: Response) => {
    const body = req.body ?? {};
    const configId = String(body.configId ?? 'default');
    const existing = configRegistry.listVersions(configId);
    const saved = configRegistry.saveVersion({
      configId,
      version: existing.length + 1,
      projectId: String(body.projectId ?? 'default'),
      authority: String(body.authority ?? 'wazir-orch'),
      pattern: String(body.pattern ?? 'sequential'),
      data: (body.data ?? {}) as Record<string, unknown>,
      contentHash: String(body.contentHash ?? ''),
      status: 'active',
      createdAt: new Date().toISOString(),
    });
    res.status(201).json(saved);
  });

  app.post('/api/v1/control-center/mission/recommend', options.auth.requireOperator, (req: Request, res: Response) => {
    const objective = typeof req.body?.objective === 'string' ? req.body.objective.trim() : '';
    if (!objective) {
      res.status(400).json({ error: 'objective is required' });
      return;
    }
    const onlineMachineCount = options.service.store.listMachines().filter((m) => m.status === 'online').length;
    res.json(missionEngine.generateRecommendations({
      objective,
      onlineMachineCount,
      localOnly: Boolean(req.body?.localOnly),
    }));
  });

  app.get('/api/v1/control-center/analytics/history', requireViewer, (req: Request, res: Response) => {
    const range = (typeof req.query.range === 'string' ? req.query.range : 'all') as TimeRangeFilter;
    const records = benchmarkSvc.queryHistory(range);
    res.json({ stats: benchmarkSvc.computeStats(records), records });
  });

  app.post('/api/v1/control-center/benchmarks/run', options.auth.requireOperator, async (req: Request, res: Response) => {
    try {
      const result = await benchmarkSvc.runEndpointBenchmark(req.body ?? {});
      res.json(result);
    } catch (error) {
      res.status(500).json({ error: error instanceof Error ? error.message : 'Benchmark failed' });
    }
  });

  app.get('/api/v1/control-center/optimization/recommendations', requireViewer, (_req: Request, res: Response) => {
    const records = options.service.store.listPerformanceHistory(500);
    res.json({ recommendations: optimizerSvc.analyze(records) });
  });

  app.post('/api/v1/control-center/optimization/analyze', requireViewer, (req: Request, res: Response) => {
    const goal = typeof req.body?.goal === 'string' ? req.body.goal : 'balanced';
    const records = options.service.store.listPerformanceHistory(500);
    const base = optimizerSvc.analyze(records);
    const failureDiagnostics = v7Svc.failureDiagnostics.analyze();
    const failureCandidates = failureDiagnostics.rootCauses.slice(0, 5).map(rc => ({
      id: rc.id,
      title: `Fix: ${rc.title}`,
      category: 'failure',
      severity: rc.severity,
      sampleSize: rc.failureCount,
      evidenceStatus: rc.failureCount >= 5 ? 'measured' : 'experiment_recommended',
      baselineMetric: `${rc.failureCount} failures (${Math.round(rc.shareOfFailures * 100)}% of failures) · ${Math.round(rc.wastedTokens / 1000)}K wasted tok`,
      candidateAction: rc.recommendedFixes[0] || rc.expectedImpact,
      confidence: rc.severity === 'critical' ? 0.92 : 0.85,
      risks: [rc.whyItHappens],
      rollbackProcedure: 'Revert routing/prompt guard to previous policy version',
      fixSnippet: rc.fixSnippet,
      lifecycleState: 'proposed',
    }));
    const baseCandidates = base.map(r => {
      const cfg = r.currentConfig || {};
      const prop = r.proposedConfig || {};
      const baselineStr = Object.entries(cfg).map(([k, v]) => `${k}: ${typeof v === 'number' ? Number(v.toFixed(2)) : v}`).join(' · ');
      const actionStr = Object.entries(prop).map(([k, v]) => `${k}: ${v}`).join(' · ');
      return {
        id: r.id,
        title: r.title,
        category: r.category,
        severity: r.confidence >= 0.9 ? 'critical' : r.confidence >= 0.8 ? 'high' : 'medium',
        sampleSize: r.evidenceCount,
        evidenceStatus: r.evidenceCount >= 10 ? 'measured' : 'experiment_recommended',
        baselineMetric: baselineStr || `${r.evidenceCount} samples`,
        candidateAction: `${actionStr}${r.estimatedImprovement ? ` (${r.estimatedImprovement})` : ''}`,
        confidence: r.confidence,
        risks: r.risks,
        rollbackProcedure: r.rollbackProcedure,
        fixSnippet: '',
        lifecycleState: 'proposed',
      };
    });
    const prioritizeFailures = ['reliability', 'balanced', 'token_efficiency', 'quality'].includes(goal);
    const candidates = (prioritizeFailures
      ? [...failureCandidates, ...baseCandidates]
      : [...baseCandidates, ...failureCandidates]
    ).map(c => {
      const persisted = optimizationActionsSvc.getLifecycle(c.id);
      return persisted ? { ...c, lifecycleState: persisted.state, workflow: persisted.workflow } : c;
    });
    const fleet = v7Svc.identity.getCanonicalFleet();
    const paretoPoints = fleet.machines
      .filter(m => m.totalRuns > 0)
      .map(m => ({
        label: m.name,
        avgLatencyMs: m.avgTps ? Math.round(1000 / Math.max(1, m.avgTps)) : 120,
        successRate: m.successRate ?? 0,
        costUsd: 0,
        isCandidate: false,
      }));
    res.json({
      goal,
      mandatoryGates: ['Security', 'Correctness', 'Policy Compliance', 'Independent Verification'],
      candidates,
      paretoPoints,
      failureDiagnostics,
    });
  });

  app.post('/api/v1/control-center/optimization/action', options.auth.requireOperator, (req: Request, res: Response) => {
    const id = typeof req.body?.id === 'string' ? req.body.id : '';
    const action = typeof req.body?.action === 'string' ? req.body.action : 'approved';
    const title = typeof req.body?.title === 'string' ? req.body.title : id;
    const candidateAction = typeof req.body?.candidateAction === 'string' ? req.body.candidateAction : undefined;
    if (!id) {
      res.status(400).json({ error: 'id is required' });
      return;
    }
    // Approving a candidate generates (and attaches) a concrete fan-out workflow for it,
    // using the same DAG generator as Workflow Studio, instead of only flipping a status flag.
    const workflow = action === 'approved'
      ? v7Svc.generateWorkflowFromPrompt(candidateAction ? `${title}: ${candidateAction}` : title)
      : undefined;
    const entry = optimizationActionsSvc.setLifecycle(id, action, workflow);
    res.json({ id, lifecycleState: entry.state, updatedAt: entry.updatedAt, workflow: entry.workflow });
  });

  app.post('/api/v1/control-center/optimization/fix', options.auth.requireOperator, (req: Request, res: Response) => {
    const id = typeof req.body?.id === 'string' ? req.body.id : '';
    const command = typeof req.body?.command === 'string' ? req.body.command : '';
    if (!id || !command) {
      res.status(400).json({ error: 'id and command are required' });
      return;
    }
    const job = optimizationActionsSvc.startFix(id, command);
    res.json(job);
  });

  app.get('/api/v1/control-center/optimization/fix/:jobId', requireViewer, (req: Request, res: Response) => {
    const job = optimizationActionsSvc.getJob(String(req.params.jobId));
    if (!job) {
      res.status(404).json({ error: 'job not found' });
      return;
    }
    res.json(job);
  });

  app.post('/api/v1/control-center/analyst/ask', requireViewer, (req: Request, res: Response) => {
    const question = typeof req.body?.question === 'string' ? req.body.question.trim() : '';
    if (!question) {
      res.status(400).json({ error: 'question is required' });
      return;
    }
    const mode = typeof req.body?.mode === 'string' ? req.body.mode : undefined;
    const projectId = typeof req.body?.projectId === 'string' ? req.body.projectId : undefined;
    const contextObject = typeof req.body?.contextObject === 'string' ? req.body.contextObject : undefined;
    res.json(analystSvc.answerQuestion(question, { mode: mode as any, projectId, contextObject }));
  });

  app.post('/api/v1/control-center/reports/generate', options.auth.requireOperator, (req: Request, res: Response) => {
    const reportType = typeof req.body?.reportType === 'string' ? req.body.reportType : 'fleet_health';
    const format = (typeof req.body?.format === 'string' ? req.body.format : 'markdown') as ReportFormat;
    const report = reportingSvc.generateReport({ reportType, format });
    if (format === 'pdf' && Buffer.isBuffer(report.content)) {
      res.setHeader('Content-Type', 'application/pdf');
      res.send(report.content);
      return;
    }
    res.json(report);
  });

  const intelligenceEngine = new ControlCenterIntelligenceEngine(options.service.store);
  const v7Svc = new IntelligenceV7Service(options.service.store);

  app.get('/api/v1/control-center/intelligence/executive-overview', requireViewer, (req: Request, res: Response) => {
    const projectId = typeof req.query.projectId === 'string' ? req.query.projectId : undefined;
    const windowHours = Number(req.query.windowHours ?? 0) || 0;
    res.json(v7Svc.getExecutiveOverview({ projectId, windowHours }));
  });

  app.get('/api/v1/control-center/intelligence/canonical-fleet', requireViewer, (_req: Request, res: Response) => {
    res.json(v7Svc.identity.getCanonicalFleet());
  });

  app.get('/api/v1/control-center/intelligence/data-quality', requireViewer, (_req: Request, res: Response) => {
    res.json(v7Svc.identity.getDataQualityReport());
  });

  app.get('/api/v1/control-center/intelligence/model-catalog', requireViewer, (_req: Request, res: Response) => {
    res.json(v7Svc.modelCatalog.buildCatalog());
  });

  app.get('/api/v1/control-center/intelligence/model-fit/:machineId', requireViewer, (req: Request, res: Response) => {
    const { models } = v7Svc.modelCatalog.buildCatalog();
    res.json({ machineId: String(req.params.machineId), results: v7Svc.identity.evaluateModelFit(String(req.params.machineId), models) });
  });

  app.get('/api/v1/control-center/intelligence/endpoint-observatory', requireViewer, (_req: Request, res: Response) => {
    res.json(v7Svc.endpointObservatory.listObservatory());
  });

  app.post('/api/v1/control-center/endpoints/test-all', options.auth.requireOperator, async (_req: Request, res: Response) => {
    try {
      res.json(await v7Svc.endpointObservatory.testAllEndpoints(1500));
    } catch (error) {
      res.status(500).json({ error: error instanceof Error ? error.message : 'Endpoint test-all failed' });
    }
  });

  app.post('/api/v1/control-center/studio/generate', options.auth.requireOperator, (req: Request, res: Response) => {
    const objective = typeof req.body?.objective === 'string' ? req.body.objective : 'Execute distributed workflow';
    const orchestrator = typeof req.body?.orchestrator === 'string' ? req.body.orchestrator : undefined;
    const pattern = typeof req.body?.pattern === 'string' ? req.body.pattern : undefined;
    res.json(v7Svc.generateWorkflowFromPrompt(objective, { orchestrator, pattern }));
  });

  app.get('/api/v1/control-center/analyst/briefing', requireViewer, (req: Request, res: Response) => {
    const projectId = typeof req.query.projectId === 'string' ? req.query.projectId : undefined;
    res.json(analystSvc.getDefaultBriefing(projectId));
  });
  const setupSvc = new SetupDiscoveryService();

  app.get('/api/v1/control-center/setup', requireViewer, (_req: Request, res: Response) => {
    res.json(setupSvc.loadSavedSetup());
  });

  app.post('/api/v1/control-center/setup/extract', options.auth.requireOperator, (req: Request, res: Response) => {
    const controlPlaneUrl = typeof req.body?.controlPlaneUrl === 'string' && req.body.controlPlaneUrl.trim()
      ? req.body.controlPlaneUrl.trim()
      : 'http://127.0.0.1:4800';
    const profile = setupSvc.extractLocalSetup(controlPlaneUrl);
    res.json({ path: setupSvc.setupFilePath, profile });
  });

  app.post('/api/v1/control-center/setup/save', options.auth.requireOperator, (req: Request, res: Response) => {
    const profile = req.body?.profile ?? req.body;
    if (!profile || !Array.isArray(profile.providers)) {
      res.status(400).json({ error: 'Valid setup profile is required' });
      return;
    }
    res.json(setupSvc.saveSetup(profile, options.service.store));
  });

  app.post('/api/v1/control-center/setup/verify', options.auth.requireOperator, async (req: Request, res: Response) => {
    try {
      const profileInput = req.body?.profile ?? (req.body?.providers ? req.body : undefined);
      const profile = await setupSvc.verifySetup(profileInput, 1500);
      res.json({ path: setupSvc.setupFilePath, profile });
    } catch (error) {
      res.status(500).json({ error: error instanceof Error ? error.message : 'Setup verification failed' });
    }
  });

  app.get('/api/v1/control-center/intelligence/sankey', requireViewer, (req: Request, res: Response) => {
    const lens = (typeof req.query.lens === 'string' ? req.query.lens : 'attempts') as any;
    const perspective = (typeof req.query.perspective === 'string' ? req.query.perspective : 'fleet') as any;
    const windowHours = Number(req.query.windowHours ?? 24) || 0;
    const projects = typeof req.query.projects === 'string' && req.query.projects.trim()
      ? req.query.projects.split(',').map(s => s.trim()).filter(Boolean)
      : undefined;
    const maxPerColumn = Number(req.query.maxPerColumn ?? 7) || 7;
    res.json(v7Svc.buildSankeyV7({ perspective, lens, projects, windowHours, maxPerColumn }));
  });

  app.get('/api/v1/control-center/intelligence/accounting', requireViewer, (req: Request, res: Response) => {
    const windowHours = Number(req.query.windowHours ?? 24) || 24;
    res.json(intelligenceEngine.getExecutionAccounting(windowHours));
  });

  app.get('/api/v1/control-center/intelligence/agent-graph', requireViewer, (req: Request, res: Response) => {
    const windowHours = Number(req.query.windowHours ?? 24) || 24;
    res.json(intelligenceEngine.getAgentGraph(windowHours));
  });

  app.get('/api/v1/control-center/runs/:id/replay', requireViewer, (req: Request, res: Response) => {
    const id = String(req.params.id ?? '');
    const replay = intelligenceEngine.getReplayTimeline(id);
    if (!replay.run) {
      res.status(404).json({ error: 'Run not found' });
      return;
    }
    res.json(replay);
  });

  app.post('/api/v1/control-center/studio/validate', requireViewer, (req: Request, res: Response) => {
    res.json(intelligenceEngine.validateStudioGraph(req.body ?? {}));
  });

  app.get('/api/v1/control-center/studio/templates', requireViewer, (_req: Request, res: Response) => {
    res.json({
      templates: [
        {
          id: 'distributed-fanout-verify',
          name: 'Distributed Fanout & Verify',
          description: 'Split prompt into parallel local worker shards, synthesize, and run verification gate.',
          nodes: [
            { id: 'trigger', kind: 'prompt_trigger', label: 'Prompt Trigger' },
            { id: 'router', kind: 'fleet_router', label: 'Fleet Router (GX10/Jetson/Studio)' },
            { id: 'synth', kind: 'aggregator', label: 'Result Synthesizer' },
            { id: 'verify', kind: 'verification_gate', label: 'Verification Gate' },
          ],
          edges: [
            { source: 'trigger', target: 'router' },
            { source: 'router', target: 'synth' },
            { source: 'synth', target: 'verify' },
          ],
        },
        {
          id: 'local-first-cascade',
          name: 'Local-First Model Cascade',
          description: 'Try local MLX/Ollama first, escalate to 35B/70B only on confidence drop.',
          nodes: [
            { id: 'trigger', kind: 'prompt_trigger', label: 'Prompt Trigger' },
            { id: 'fast', kind: 'model_node', label: 'Local Fast (30B)' },
            { id: 'heavy', kind: 'model_node', label: 'Local Heavy (35B-A3B)' },
          ],
          edges: [
            { source: 'trigger', target: 'fast' },
            { source: 'fast', target: 'heavy' },
          ],
        },
      ],
    });
  });
}
