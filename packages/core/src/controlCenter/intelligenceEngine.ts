import {
  ControlCenterStore,
  ControlCenterRunRecord,
  ControlCenterRunStageRecord,
  ControlCenterEventRecord
} from './controlCenterStore.js';

export type SankeyLens = 'attempts' | 'tokens' | 'latency' | 'cost' | 'failures' | 'context_pressure';

export interface SankeyNode {
  id: string;
  label: string;
  column: number;
  category: 'source' | 'machine' | 'model' | 'outcome';
  value: number;
  successCount: number;
  failureCount: number;
  tokens: number;
}

export interface SankeyLink {
  id: string;
  source: string;
  target: string;
  value: number;
  attempts: number;
  tokens: number;
  avgLatencyMs: number;
  failures: number;
}

export interface SankeyResult {
  lens: SankeyLens;
  windowHours: number;
  windowFallback: boolean;
  summary: {
    totalAttempts: number;
    succeeded: number;
    failed: number;
    totalTokens: number;
    successRate: number;
    efficiencyInsight: string;
  };
  nodes: SankeyNode[];
  links: SankeyLink[];
}

export interface ExecutionAccountingSummary {
  windowHours: number;
  totalRuns: number;
  succeededRuns: number;
  failedRuns: number;
  totalTokens: number;
  promptTokens: number;
  completionTokens: number;
  totalCostUsd: number;
  avgLatencyMs: number;
  successRate: number;
  byMachine: Array<{
    machineId: string;
    runs: number;
    succeeded: number;
    failed: number;
    tokens: number;
    avgLatencyMs: number;
    costUsd: number;
  }>;
  byModel: Array<{
    model: string;
    runs: number;
    succeeded: number;
    failed: number;
    tokens: number;
    avgLatencyMs: number;
  }>;
}

export interface AgentGraphResult {
  nodes: Array<{
    id: string;
    label: string;
    kind: 'agent' | 'machine' | 'model';
    runs: number;
    successRate: number;
    status: string;
  }>;
  edges: Array<{
    id: string;
    source: string;
    target: string;
    weight: number;
    label: string;
  }>;
}

export interface ReplayTimelineResult {
  runId: string;
  run: ControlCenterRunRecord | null;
  stages: ControlCenterRunStageRecord[];
  events: ControlCenterEventRecord[];
  totalDurationMs: number;
}

export interface StudioGraphValidation {
  valid: boolean;
  errors: string[];
  warnings: string[];
  nodeCount: number;
  edgeCount: number;
  topologicalOrder: string[];
}

function isSuccessStatus(status?: string | null): boolean {
  return ['succeeded', 'completed', 'ok', 'passed'].includes((status || '').toLowerCase());
}

function isFailureStatus(status?: string | null): boolean {
  return ['failed', 'error', 'timeout', 'cancelled'].includes((status || '').toLowerCase());
}

export class ControlCenterIntelligenceEngine {
  constructor(private store: ControlCenterStore) {}

  buildSankey(
    lens: SankeyLens = 'attempts',
    windowHours = 24,
    filters: { machineId?: string; model?: string; status?: string } = {}
  ): SankeyResult {
    const allRuns = this.store.listRuns();
    const cutoffIso = new Date(Date.now() - windowHours * 60 * 60 * 1000).toISOString();
    let runs = allRuns.filter(run => run.created_at >= cutoffIso);
    let windowFallback = false;

    if (runs.length === 0 && allRuns.length > 0) {
      runs = allRuns.slice(0, 500);
      windowFallback = true;
    }

    if (filters.machineId) {
      runs = runs.filter(run => run.machine_id === filters.machineId);
    }
    if (filters.model) {
      runs = runs.filter(run => (run.model_id || 'unknown') === filters.model);
    }
    if (filters.status) {
      runs = runs.filter(run => run.status === filters.status);
    }

    const nodes: Map<string, SankeyNode> = new Map();
    const links: Map<string, SankeyLink> = new Map();

    let totalAttempts = 0;
    let succeeded = 0;
    let failed = 0;
    let totalTokens = 0;

    for (const run of runs) {
      totalAttempts++;
      if (isSuccessStatus(run.status)) succeeded++;
      else failed++;

      const sourceId = `src:${run.pattern || 'orchestrator'}`;
      const machineId = `mach:${run.machine_id}`;
      const modelId = `model:${run.model_id || 'unknown'}`;
      const outcomeId = `out:${run.status}`;

      const value = this.getLensValue(lens, run);
      totalTokens += (run.input_tokens || 0) + (run.output_tokens || 0);

      // Add nodes
      this.addNode(nodes, sourceId, 'source', 0, run.pattern || 'orchestrator', value, isSuccessStatus(run.status) ? 1 : 0, isFailureStatus(run.status) ? 1 : 0, run.input_tokens || 0);
      this.addNode(nodes, machineId, 'machine', 1, run.machine_id, value, isSuccessStatus(run.status) ? 1 : 0, isFailureStatus(run.status) ? 1 : 0, run.input_tokens || 0);
      this.addNode(nodes, modelId, 'model', 2, run.model_id || 'unknown', value, isSuccessStatus(run.status) ? 1 : 0, isFailureStatus(run.status) ? 1 : 0, run.input_tokens || 0);
      this.addNode(nodes, outcomeId, 'outcome', 3, run.status, value, isSuccessStatus(run.status) ? 1 : 0, isFailureStatus(run.status) ? 1 : 0, run.input_tokens || 0);

      // Add links
      const linkKey1 = `${sourceId}->${machineId}`;
      const linkKey2 = `${machineId}->${modelId}`;
      const linkKey3 = `${modelId}->${outcomeId}`;

      this.addLink(links, linkKey1, sourceId, machineId, value, 1, run.input_tokens || 0, run.duration_ms || 0, isFailureStatus(run.status) ? 1 : 0);
      this.addLink(links, linkKey2, machineId, modelId, value, 1, run.input_tokens || 0, run.duration_ms || 0, isFailureStatus(run.status) ? 1 : 0);
      this.addLink(links, linkKey3, modelId, outcomeId, value, 1, run.input_tokens || 0, run.duration_ms || 0, isFailureStatus(run.status) ? 1 : 0);
    }

    const successRate = totalAttempts > 0 ? succeeded / totalAttempts : 0;

    // Determine efficiency insight
    let efficiencyInsight = '';
    const machineSuccesses = new Map<string, number>();
    const modelSuccesses = new Map<string, number>();

    for (const run of runs) {
      if (isSuccessStatus(run.status)) {
        machineSuccesses.set(run.machine_id, (machineSuccesses.get(run.machine_id) || 0) + 1);
        modelSuccesses.set(run.model_id || 'unknown', (modelSuccesses.get(run.model_id || 'unknown') || 0) + 1);
      }
    }

    const topMachine = [...machineSuccesses.entries()].sort((a, b) => b[1] - a[1])[0];
    const topModel = [...modelSuccesses.entries()].sort((a, b) => b[1] - a[1])[0];

    if (topMachine && topModel) {
      efficiencyInsight = `Top performing machine: ${topMachine[0]} (${topMachine[1]} successes), Top performing model: ${topModel[0]} (${topModel[1]} successes)`;
      
      // Check for high-failure machines/models
      const highFailureMachines = [...machineSuccesses.entries()]
        .filter(([_, count]) => {
          const total = runs.filter(r => r.machine_id === _).length;
          return total > 0 && (total - count) / total > 0.5; // More than 50% failures
        })
        .map(([id, _]) => id);

      const highFailureModels = [...modelSuccesses.entries()]
        .filter(([_, count]) => {
          const total = runs.filter(r => (r.model_id || 'unknown') === _).length;
          return total > 0 && (total - count) / total > 0.5; // More than 50% failures
        })
        .map(([id, _]) => id);

      if (highFailureMachines.length > 0 || highFailureModels.length > 0) {
        efficiencyInsight += ` High-failure machines: ${highFailureMachines.join(', ')}, High-failure models: ${highFailureModels.join(', ')}`;
      }
    }

    return {
      lens,
      windowHours,
      windowFallback,
      summary: {
        totalAttempts,
        succeeded,
        failed,
        totalTokens,
        successRate,
        efficiencyInsight
      },
      nodes: Array.from(nodes.values()),
      links: Array.from(links.values())
    };
  }

  private getLensValue(lens: SankeyLens, run: ControlCenterRunRecord): number {
    switch (lens) {
      case 'attempts': return 1;
      case 'tokens': return Math.max(1, (run.input_tokens || 0) + (run.output_tokens || 0));
      case 'latency': return Math.max(1, run.duration_ms ?? 1);
      case 'cost': return Math.max(0.0001, run.cost_usd ?? 0.0001);
      case 'failures': return isFailureStatus(run.status) ? 1 : 0.05;
      case 'context_pressure': return Math.max(1, run.input_tokens ?? 1);
      default: return 1;
    }
  }

  private addNode(
    nodes: Map<string, SankeyNode>,
    id: string,
    category: 'source' | 'machine' | 'model' | 'outcome',
    column: number,
    label: string,
    value: number,
    successCount: number,
    failureCount: number,
    tokens: number
  ) {
    if (!nodes.has(id)) {
      nodes.set(id, {
        id,
        label,
        column,
        category,
        value: 0,
        successCount: 0,
        failureCount: 0,
        tokens: 0
      });
    }

    const node = nodes.get(id)!;
    node.value += value;
    node.successCount += successCount;
    node.failureCount += failureCount;
    node.tokens += tokens;
  }

  private addLink(
    links: Map<string, SankeyLink>,
    id: string,
    source: string,
    target: string,
    value: number,
    attempts: number,
    tokens: number,
    avgLatencyMs: number,
    failures: number
  ) {
    if (!links.has(id)) {
      links.set(id, {
        id,
        source,
        target,
        value: 0,
        attempts: 0,
        tokens: 0,
        avgLatencyMs: 0,
        failures: 0
      });
    }

    const link = links.get(id)!;
    link.value += value;
    link.attempts += attempts;
    link.tokens += tokens;
    link.avgLatencyMs = (link.avgLatencyMs * (link.attempts - attempts) + avgLatencyMs * attempts) / link.attempts;
    link.failures += failures;
  }

  getExecutionAccounting(windowHours = 24): ExecutionAccountingSummary {
    const allRuns = this.store.listRuns();
    const cutoffIso = new Date(Date.now() - windowHours * 60 * 60 * 1000).toISOString();
    let runs = allRuns.filter(run => run.created_at >= cutoffIso);
    let windowFallback = false;

    if (runs.length === 0 && allRuns.length > 0) {
      runs = allRuns.slice(0, 500);
      windowFallback = true;
    }

    const summary: ExecutionAccountingSummary = {
      windowHours,
      totalRuns: runs.length,
      succeededRuns: runs.filter(r => isSuccessStatus(r.status)).length,
      failedRuns: runs.filter(r => isFailureStatus(r.status)).length,
      totalTokens: 0,
      promptTokens: 0,
      completionTokens: 0,
      totalCostUsd: 0,
      avgLatencyMs: 0,
      successRate: 0,
      byMachine: [],
      byModel: []
    };

    if (runs.length > 0) {
      summary.successRate = (summary.succeededRuns / summary.totalRuns) * 100;
      
      const machineTotals = new Map<string, { runs: number; succeeded: number; failed: number; tokens: number; latencySum: number; costSum: number }>();
      const modelTotals = new Map<string, { runs: number; succeeded: number; failed: number; tokens: number; latencySum: number }>();

      for (const run of runs) {
        summary.totalTokens += (run.input_tokens || 0) + (run.output_tokens || 0);
        summary.promptTokens += run.input_tokens || 0;
        summary.completionTokens += run.output_tokens || 0;
        summary.totalCostUsd += run.cost_usd || 0;

        const machineId = run.machine_id;
        if (!machineTotals.has(machineId)) {
          machineTotals.set(machineId, { runs: 0, succeeded: 0, failed: 0, tokens: 0, latencySum: 0, costSum: 0 });
        }
        const machine = machineTotals.get(machineId)!;
        machine.runs++;
        if (isSuccessStatus(run.status)) machine.succeeded++;
        else machine.failed++;
        machine.tokens += (run.input_tokens || 0) + (run.output_tokens || 0);
        machine.latencySum += run.duration_ms || 0;
        machine.costSum += run.cost_usd || 0;

        const model = run.model_id || 'unknown';
        if (!modelTotals.has(model)) {
          modelTotals.set(model, { runs: 0, succeeded: 0, failed: 0, tokens: 0, latencySum: 0 });
        }
        const modelTotal = modelTotals.get(model)!;
        modelTotal.runs++;
        if (isSuccessStatus(run.status)) modelTotal.succeeded++;
        else modelTotal.failed++;
        modelTotal.tokens += (run.input_tokens || 0) + (run.output_tokens || 0);
        modelTotal.latencySum += run.duration_ms || 0;
      }

      summary.avgLatencyMs = runs.reduce((sum, r) => sum + (r.duration_ms || 0), 0) / runs.length;

      summary.byMachine = Array.from(machineTotals.entries()).map(([machineId, data]) => ({
        machineId,
        runs: data.runs,
        succeeded: data.succeeded,
        failed: data.failed,
        tokens: data.tokens,
        avgLatencyMs: data.latencySum / data.runs,
        costUsd: data.costSum
      }));

      summary.byModel = Array.from(modelTotals.entries()).map(([model, data]) => ({
        model,
        runs: data.runs,
        succeeded: data.succeeded,
        failed: data.failed,
        tokens: data.tokens,
        avgLatencyMs: data.latencySum / data.runs
      }));
    }

    return summary;
  }

  getAgentGraph(windowHours = 24): AgentGraphResult {
    const allRuns = this.store.listRuns();
    const cutoffIso = new Date(Date.now() - windowHours * 60 * 60 * 1000).toISOString();
    let runs = allRuns.filter(run => run.created_at >= cutoffIso);
    let windowFallback = false;

    if (runs.length === 0 && allRuns.length > 0) {
      runs = allRuns.slice(0, 500);
      windowFallback = true;
    }

    const nodes: Map<string, { id: string; label: string; kind: 'agent' | 'machine' | 'model'; runs: number; successRate: number; status: string }> = new Map();
    const edges: Map<string, { id: string; source: string; target: string; weight: number; label: string }> = new Map();

    for (const run of runs) {
      // Add nodes
      const agentId = `agent:${run.pattern || 'orchestrator'}`;
      const machineId = `machine:${run.machine_id}`;
      const modelId = `model:${run.model_id || 'unknown'}`;

      if (!nodes.has(agentId)) {
        nodes.set(agentId, { id: agentId, label: run.pattern || 'orchestrator', kind: 'agent', runs: 0, successRate: 0, status: '' });
      }
      const agentNode = nodes.get(agentId)!;
      agentNode.runs++;
      if (isSuccessStatus(run.status)) agentNode.successRate += 1;
      agentNode.status = run.status;

      if (!nodes.has(machineId)) {
        nodes.set(machineId, { id: machineId, label: run.machine_id, kind: 'machine', runs: 0, successRate: 0, status: '' });
      }
      const machineNode = nodes.get(machineId)!;
      machineNode.runs++;
      if (isSuccessStatus(run.status)) machineNode.successRate += 1;
      machineNode.status = run.status;

      if (!nodes.has(modelId)) {
        nodes.set(modelId, { id: modelId, label: run.model_id || 'unknown', kind: 'model', runs: 0, successRate: 0, status: '' });
      }
      const modelNode = nodes.get(modelId)!;
      modelNode.runs++;
      if (isSuccessStatus(run.status)) modelNode.successRate += 1;
      modelNode.status = run.status;

      // Add edges
      const edgeKey = `${agentId}->${machineId}`;
      if (!edges.has(edgeKey)) {
        edges.set(edgeKey, { id: edgeKey, source: agentId, target: machineId, weight: 0, label: '' });
      }
      const edge = edges.get(edgeKey)!;
      edge.weight++;

      const edgeKey2 = `${machineId}->${modelId}`;
      if (!edges.has(edgeKey2)) {
        edges.set(edgeKey2, { id: edgeKey2, source: machineId, target: modelId, weight: 0, label: '' });
      }
      const edge2 = edges.get(edgeKey2)!;
      edge2.weight++;
    }

    // Normalize success rates
    for (const node of nodes.values()) {
      if (node.runs > 0) {
        node.successRate = (node.successRate / node.runs) * 100;
      }
    }

    return {
      nodes: Array.from(nodes.values()),
      edges: Array.from(edges.values())
    };
  }

  getReplayTimeline(runId: string): ReplayTimelineResult {
    const run = this.store.getRun(runId) ?? null;
    const stages = run ? this.store.listRunStages(runId) : [];
    const events = run ? this.store.listEventsSince(0, 500).filter(e => e.run_id === runId) : [];
    return {
      runId,
      run,
      stages,
      events,
      totalDurationMs: run?.duration_ms ?? 0,
    };
  }

  validateStudioGraph(graph: {
    nodes?: Array<{ id: string; kind?: string }>;
    edges?: Array<{ source: string; target: string }>;
  }): StudioGraphValidation {
    const nodes = Array.isArray(graph.nodes) ? graph.nodes : [];
    const edges = Array.isArray(graph.edges) ? graph.edges : [];
    const errors: string[] = [];
    const warnings: string[] = [];

    const nodeIds = new Set<string>();
    for (const n of nodes) {
      if (!n.id) {
        errors.push('Node missing id');
        continue;
      }
      if (nodeIds.has(n.id)) {
        errors.push(`Duplicate node id: ${n.id}`);
      }
      nodeIds.add(n.id);
    }

    const inDegree = new Map<string, number>();
    const adj = new Map<string, string[]>();
    for (const id of nodeIds) {
      inDegree.set(id, 0);
      adj.set(id, []);
    }

    for (const e of edges) {
      if (!nodeIds.has(e.source)) {
        errors.push(`Dangling edge source: ${e.source}`);
        continue;
      }
      if (!nodeIds.has(e.target)) {
        errors.push(`Dangling edge target: ${e.target}`);
        continue;
      }
      adj.get(e.source)!.push(e.target);
      inDegree.set(e.target, (inDegree.get(e.target) ?? 0) + 1);
    }

    const queue: string[] = [];
    for (const [id, deg] of inDegree.entries()) {
      if (deg === 0) queue.push(id);
    }

    const topologicalOrder: string[] = [];
    while (queue.length > 0) {
      const curr = queue.shift()!;
      topologicalOrder.push(curr);
      for (const nxt of adj.get(curr) ?? []) {
        const d = (inDegree.get(nxt) ?? 0) - 1;
        inDegree.set(nxt, d);
        if (d === 0) queue.push(nxt);
      }
    }

    if (topologicalOrder.length !== nodeIds.size) {
      errors.push('Cycle detected in workflow graph');
    }
    if (nodes.length === 0) {
      warnings.push('Workflow graph has no nodes');
    }

    return {
      valid: errors.length === 0,
      errors,
      warnings,
      nodeCount: nodes.length,
      edgeCount: edges.length,
      topologicalOrder,
    };
  }
}
