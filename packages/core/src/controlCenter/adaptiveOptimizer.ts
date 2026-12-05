import type { PerformanceHistoryRecord } from './controlCenterStore.js';

export interface OptimizationRecommendation {
  id: string;
  category: 'context' | 'endpoint' | 'failure' | 'cost' | 'hardware';
  title: string;
  currentConfig: Record<string, any>;
  proposedConfig: Record<string, any>;
  evidenceCount: number;
  estimatedImprovement: string;
  confidence: number;
  risks: string[];
  rollbackProcedure: string;
}

export class AdaptiveOptimizerService {
  analyze(records: PerformanceHistoryRecord[]): OptimizationRecommendation[] {
    return AdaptiveOptimizerService.analyze(records);
  }

  static analyze(records: PerformanceHistoryRecord[]): OptimizationRecommendation[] {
    const recommendations: OptimizationRecommendation[] = [];
    
    // 1. Detect Oversized Contexts
    recommendations.push(...this.detectOversizedContexts(records));
    
    // 2. Detect Slow Endpoints
    recommendations.push(...this.detectSlowEndpoints(records));
    
    // 3. Detect High Failure Rates
    recommendations.push(...this.detectHighFailureRates(records));
    
    // 4. Detect Unnecessary Hosted Spend
    recommendations.push(...this.detectUnnecessaryHostedSpend(records));
    
    // 5. Detect Underutilized Hardware
    recommendations.push(...this.detectUnderutilizedHardware(records));
    
    return recommendations;
  }

  private static detectOversizedContexts(records: PerformanceHistoryRecord[]): OptimizationRecommendation[] {
    const modelGroups = records.reduce((acc, record) => {
      if (!acc[record.model_id]) acc[record.model_id] = [];
      acc[record.model_id].push(record);
      return acc;
    }, {} as Record<string, PerformanceHistoryRecord[]>);

    const recommendations: OptimizationRecommendation[] = [];

    for (const [modelId, modelRecords] of Object.entries(modelGroups)) {
      if (modelRecords.length < 2) continue;

      const avgInputTokens = modelRecords.reduce((sum, r) => sum + (r.input_tokens ?? 0), 0) / modelRecords.length;
      const passRate = modelRecords.filter(r => r.passed).length / modelRecords.length;

      if (avgInputTokens > 8000 && passRate < 0.8) {
        recommendations.push({
          id: `context-${modelId}`,
          category: 'context',
          title: 'Context Size Optimization Recommended',
          currentConfig: { 
            modelId, 
            avgInputTokens,
            passRate 
          },
          proposedConfig: { 
            contextCompaction: true,
            chunkingStrategy: 'token-based'
          },
          evidenceCount: modelRecords.length,
          estimatedImprovement: 'Hypothesis: context compaction may reduce overflow; requires verification',
          confidence: Math.min(0.85, Number((modelRecords.length / (modelRecords.length + 10)).toFixed(2))),
          risks: ['Potential loss of context information', 'Model accuracy degradation'],
          rollbackProcedure: 'Revert to original context size and disable chunking'
        });
      }
    }

    return recommendations;
  }

  private static detectSlowEndpoints(records: PerformanceHistoryRecord[]): OptimizationRecommendation[] {
    const endpointGroups = new Map<string, { machineId: string; modelId: string; records: PerformanceHistoryRecord[] }>();
    for (const record of records) {
      const key = `${record.machine_id}\0${record.model_id}`;
      let group = endpointGroups.get(key);
      if (!group) {
        group = { machineId: record.machine_id, modelId: record.model_id, records: [] };
        endpointGroups.set(key, group);
      }
      group.records.push(record);
    }

    const recommendations: OptimizationRecommendation[] = [];

    for (const { machineId, modelId, records: endpointRecords } of endpointGroups.values()) {
      if (endpointRecords.length < 2) continue;

      const avgDuration = endpointRecords.reduce((sum, r) => sum + (r.duration_ms ?? 0), 0) / endpointRecords.length;
      const avgTTFT = endpointRecords.reduce((sum, r) => sum + (r.ttft_ms ?? 0), 0) / endpointRecords.length;

      if (avgDuration > 15000 || avgTTFT > 3000) {
        recommendations.push({
          id: `endpoint-${machineId}:${modelId}`,
          category: 'endpoint',
          title: 'Endpoint Performance Bottleneck Detected',
          currentConfig: { 
            machineId, 
            modelId,
            avgDuration,
            avgTTFT
          },
          proposedConfig: { 
            routingStrategy: 'local-faster',
            endpointPriority: 'local-first'
          },
          evidenceCount: endpointRecords.length,
          estimatedImprovement: 'Experiment required: measure network RTT, queue wait, prefill, and generation separately',
          confidence: Math.min(0.85, Number((endpointRecords.length / (endpointRecords.length + 10)).toFixed(2))),
          risks: ['Potential routing complexity', 'Increased local load'],
          rollbackProcedure: 'Revert to original routing strategy and disable local priority'
        });
      }
    }

    return recommendations;
  }

  private static detectHighFailureRates(records: PerformanceHistoryRecord[]): OptimizationRecommendation[] {
    const endpointGroups = new Map<string, { machineId: string; modelId: string; records: PerformanceHistoryRecord[] }>();
    for (const record of records) {
      const key = `${record.machine_id}\0${record.model_id}`;
      let group = endpointGroups.get(key);
      if (!group) {
        group = { machineId: record.machine_id, modelId: record.model_id, records: [] };
        endpointGroups.set(key, group);
      }
      group.records.push(record);
    }

    const recommendations: OptimizationRecommendation[] = [];

    for (const { machineId, modelId, records: endpointRecords } of endpointGroups.values()) {
      // Do not recommend circuit breakers for unknown machines or small samples
      if (machineId === 'unknown' || endpointRecords.length < 5) continue;

      const failureRate = endpointRecords.filter(r => !r.passed).length / endpointRecords.length;

      if (failureRate > 0.25) {
        recommendations.push({
          id: `failure-${machineId}:${modelId}`,
          category: 'failure',
          title: 'Elevated Failure Rate Detected - Diagnostic & Bounded Failover Review',
          currentConfig: { 
            machineId, 
            modelId,
            failureRate,
            totalSamples: endpointRecords.length
          },
          proposedConfig: { 
            diagnosticRequired: true,
            boundedCircuitBreakerForConnectivityOnly: true
          },
          evidenceCount: endpointRecords.length,
          estimatedImprovement: 'Experiment required: isolate connectivity vs code/test failures before enabling failover',
          confidence: Math.min(0.85, Number((endpointRecords.length / (endpointRecords.length + 10)).toFixed(2))),
          risks: ['Potential service unavailability', 'Increased latency during fallback'],
          rollbackProcedure: 'Disable circuit breaker and revert to normal routing'
        });
      }
    }

    return recommendations;
  }

  private static detectUnnecessaryHostedSpend(records: PerformanceHistoryRecord[]): OptimizationRecommendation[] {
    const totalCost = records.reduce((sum, r) => sum + (r.cost_usd ?? 0), 0);
    const localRecords = records.filter(r => (r.cost_usd ?? 0) === 0);

    if (totalCost > 0 && localRecords.length > 0) {
      return [{
        id: 'cost-spend-shift',
        category: 'cost',
        title: 'Unnecessary Hosted Spend Detected',
        currentConfig: { 
          totalCost,
          localWorkloads: localRecords.length
        },
        proposedConfig: { 
          workloadShiftStrategy: 'local-first',
          costOptimization: true
        },
        evidenceCount: records.length,
        estimatedImprovement: 'Experiment required: compare local vs hosted cost per verified outcome',
        confidence: Math.min(0.85, Number((records.length / (records.length + 10)).toFixed(2))),
        risks: ['Potential performance degradation', 'Resource allocation issues'],
        rollbackProcedure: 'Revert to original workload distribution strategy'
      }];
    }

    return [];
  }

  private static detectUnderutilizedHardware(records: PerformanceHistoryRecord[]): OptimizationRecommendation[] {
    const machineGroups = records.reduce((acc, record) => {
      if (!acc[record.machine_id]) acc[record.machine_id] = [];
      acc[record.machine_id].push(record);
      return acc;
    }, {} as Record<string, PerformanceHistoryRecord[]>);

    const machineRunCounts = Object.entries(machineGroups).map(([machineId, machineRecords]) => ({
      machineId,
      count: machineRecords.length
    }));

    if (machineRunCounts.length < 2) return [];

    const totalRuns = machineRunCounts.reduce((sum, m) => sum + m.count, 0);
    machineRunCounts.sort((a, b) => b.count - a.count);

    const topMachine = machineRunCounts[0];
    const bottomMachine = machineRunCounts[machineRunCounts.length - 1];

    if (topMachine.count / totalRuns > 0.7 && 
        bottomMachine.count / totalRuns < 0.15 && 
        totalRuns >= 5) {
      return [{
        id: 'hardware-rebalance',
        category: 'hardware',
        title: 'Hardware Underutilization Detected',
        currentConfig: { 
          topMachineId: topMachine.machineId,
          topMachineCount: topMachine.count,
          bottomMachineId: bottomMachine.machineId,
          bottomMachineCount: bottomMachine.count
        },
        proposedConfig: { 
          rebalancingStrategy: 'load-distribution',
          workloadRedistribution: true
        },
        evidenceCount: totalRuns,
        estimatedImprovement: 'Experiment required: measure throughput after bounded workload rebalancing',
        confidence: Math.min(0.85, Number((totalRuns / (totalRuns + 10)).toFixed(2))),
        risks: ['Potential migration complexity', 'Temporary performance impact'],
        rollbackProcedure: 'Revert to original workload distribution and disable rebalancing'
      }];
    }

    return [];
  }
}
