import type {
  ControlCenterEndpointRecord,
  ControlCenterMachineRecord,
  ControlCenterModelInstanceRecord,
  ControlCenterRunRecord,
} from './controlCenterStore.js';

export type TopologyLens = 'physical' | 'models_endpoints' | 'orchestration' | 'bottlenecks' | 'context_flow';

export interface TopologyNode {
  id: string;
  kind: 'machine' | 'runtime' | 'endpoint' | 'model' | 'orchestrator' | 'run';
  label: string;
  status: string;
  metrics: Record<string, unknown>;
}

export interface TopologyEdge {
  id: string;
  source: string;
  target: string;
  kind: 'observed' | 'configured';
  label?: string;
  latencyMs?: number;
}

export interface TopologyGraph {
  lens: TopologyLens;
  nodes: TopologyNode[];
  edges: TopologyEdge[];
  generatedAt: string;
}

export function buildTopologyGraph(params: {
  lens: TopologyLens;
  machines: ControlCenterMachineRecord[];
  endpoints: ControlCenterEndpointRecord[];
  models: ControlCenterModelInstanceRecord[];
  runs: ControlCenterRunRecord[];
  runId?: string;
}): TopologyGraph {
  const nodes: TopologyNode[] = [];
  const edges: TopologyEdge[] = [];

  for (const m of params.machines) {
    nodes.push({
      id: m.id,
      kind: 'machine',
      label: m.name,
      status: m.status,
      metrics: { platform: m.platform, arch: m.arch, ram_gb: m.ram_gb, vram_gb: m.vram_gb, gpu_util: m.gpu_util },
    });
  }

  for (const ep of params.endpoints) {
    nodes.push({
      id: ep.id,
      kind: 'endpoint',
      label: `${ep.runtime}:${ep.port}`,
      status: ep.health_level,
      metrics: { url: ep.url, latency_ms: ep.latency_ms, inference_ok: ep.inference_ok === 1 },
    });
    edges.push({
      id: `${ep.machine_id}->${ep.id}`,
      source: ep.machine_id,
      target: ep.id,
      kind: ep.reachability_ok === 1 ? 'observed' : 'configured',
      latencyMs: ep.latency_ms,
    });
  }

  if (params.lens === 'models_endpoints' || params.lens === 'bottlenecks' || params.lens === 'context_flow') {
    for (const model of params.models.slice(0, 60)) {
      nodes.push({
        id: model.id,
        kind: 'model',
        label: model.model_id,
        status: model.state,
        metrics: { runtime: model.runtime, context_limit: model.context_limit },
      });
      edges.push({
        id: `${model.endpoint_id}->${model.id}`,
        source: model.endpoint_id,
        target: model.id,
        kind: model.state === 'loaded' || model.state === 'executing' ? 'observed' : 'configured',
      });
    }
  }

  const targetRuns = params.runId ? params.runs.filter((r) => r.id === params.runId) : params.runs.slice(0, 20);
  if (params.lens === 'orchestration' || params.lens === 'context_flow' || params.lens === 'bottlenecks') {
    for (const run of targetRuns) {
      nodes.push({
        id: run.id,
        kind: 'run',
        label: run.objective.slice(0, 48),
        status: run.status,
        metrics: { authority: run.authority, pattern: run.pattern, duration_ms: run.duration_ms, tps: run.tps },
      });
      if (run.endpoint_id) {
        edges.push({
          id: `${run.id}->${run.endpoint_id}`,
          source: run.id,
          target: run.endpoint_id,
          kind: 'observed',
          label: run.authority,
          latencyMs: run.ttft_ms,
        });
      }
    }
  }

  return {
    lens: params.lens,
    nodes,
    edges,
    generatedAt: new Date().toISOString(),
  };
}
