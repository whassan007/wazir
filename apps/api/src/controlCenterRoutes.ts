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
  MissionControlEngine,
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

  app.post('/api/v1/control-center/analyst/ask', requireViewer, (req: Request, res: Response) => {
    const question = typeof req.body?.question === 'string' ? req.body.question.trim() : '';
    if (!question) {
      res.status(400).json({ error: 'question is required' });
      return;
    }
    res.json(analystSvc.answerQuestion(question));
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
    const lens = (typeof req.query.lens === 'string' ? req.query.lens : 'attempts') as SankeyLens;
    const windowHours = Number(req.query.windowHours ?? 24) || 24;
    const machineId = typeof req.query.machineId === 'string' ? req.query.machineId : undefined;
    const model = typeof req.query.model === 'string' ? req.query.model : undefined;
    const status = typeof req.query.status === 'string' ? req.query.status : undefined;
    res.json(intelligenceEngine.buildSankey(lens, windowHours, { machineId, model, status }));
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
