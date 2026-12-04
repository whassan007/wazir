import type { ControlCenterStore } from './controlCenterStore.js';

export type ClaimClassification = 
  | 'failure'
  | 'latency'
  | 'cost'
  | 'fleet'
  | 'model'
  | 'overview';

export interface AnalystClaim {
  id: string;
  text: string;
  classification: ClaimClassification;
  evidenceCount: number;
}

export interface AnalystAnswer {
  claims: AnalystClaim[];
  summary: string;
  chartSpec?: {
    type: 'bar' | 'sankey';
    title: string;
    items: Array<{ label: string; value: number }>;
  };
}

export class AiAnalystService {
  constructor(private store: ControlCenterStore) {}

  async answerQuestion(question: string): Promise<AnalystAnswer> {
    const lowerQuestion = question.toLowerCase();
    
    // Determine topic from question
    let topic: ClaimClassification | null = null;
    if (lowerQuestion.includes('failure') || lowerQuestion.includes('error')) {
      topic = 'failure';
    } else if (lowerQuestion.includes('latency') || lowerQuestion.includes('slow')) {
      topic = 'latency';
    } else if (lowerQuestion.includes('token') || lowerQuestion.includes('cost')) {
      topic = 'cost';
    } else if (lowerQuestion.includes('machine') || lowerQuestion.includes('fleet')) {
      topic = 'fleet';
    } else if (lowerQuestion.includes('model')) {
      topic = 'model';
    } else {
      topic = 'overview';
    }

    // Fetch all data
    const [machines, endpoints, modelInstances, runs, performanceHistory] = 
      await Promise.all([
        this.store.listMachines(),
        this.store.listEndpoints(),
        this.store.listModelInstances(),
        this.store.listRuns(),
        this.store.listPerformanceHistory(500)
      ]);

    // Build claims based on topic
    const claims: AnalystClaim[] = [];
    
    if (topic === 'failure' || topic === 'overview') {
      const failureCountByModel = new Map<string, number>();
      performanceHistory.forEach(item => {
        if (item.passed === 0) {
          const modelId = item.model_id || 'unknown';
          failureCountByModel.set(modelId, (failureCountByModel.get(modelId) || 0) + 1);
        }
      });
      
      if (failureCountByModel.size > 0) {
        claims.push({
          id: 'failures-by-model',
          text: `Detected ${Array.from(failureCountByModel.values()).reduce((a, b) => a + b, 0)} failures across models`,
          classification: 'failure',
          evidenceCount: failureCountByModel.size
        });
      }
    }

    if (topic === 'latency' || topic === 'overview') {
      const avgLatencyByMachine = new Map<string, number>();
      performanceHistory.forEach(item => {
        if (item.duration_ms && item.machine_id) {
          const current = avgLatencyByMachine.get(item.machine_id) || 0;
          const count = avgLatencyByMachine.get(item.machine_id + '_count') || 0;
          avgLatencyByMachine.set(item.machine_id, (current * count + item.duration_ms) / (count + 1));
          avgLatencyByMachine.set(item.machine_id + '_count', count + 1);
        }
      });
      
      if (avgLatencyByMachine.size > 0) {
        claims.push({
          id: 'latency-by-machine',
          text: `Average latency varies across machines`,
          classification: 'latency',
          evidenceCount: avgLatencyByMachine.size
        });
      }
    }

    if (topic === 'cost' || topic === 'overview') {
      const totalCost = performanceHistory.reduce((sum, item) => sum + (item.cost_usd || 0), 0);
      if (totalCost > 0) {
        claims.push({
          id: 'cost-overview',
          text: `Total estimated cost: $${totalCost.toFixed(2)}`,
          classification: 'cost',
          evidenceCount: performanceHistory.length
        });
      }
    }

    if (topic === 'fleet' || topic === 'overview') {
      if (machines.length > 0) {
        claims.push({
          id: 'machine-count',
          text: `Currently managing ${machines.length} machines`,
          classification: 'fleet',
          evidenceCount: machines.length
        });
      }
    }

    if (topic === 'model' || topic === 'overview') {
      if (modelInstances.length > 0) {
        claims.push({
          id: 'model-count',
          text: `Currently managing ${modelInstances.length} model instances`,
          classification: 'model',
          evidenceCount: modelInstances.length
        });
      }
    }

    // Generate summary
    let summary = '';
    if (claims.length === 0) {
      summary = 'No specific issues detected in the current data.';
    } else if (claims.length === 1) {
      summary = claims[0].text;
    } else {
      const classifications = Array.from(new Set(claims.map(c => c.classification)));
      summary = `Analysis shows ${claims.length} key areas: ${classifications.join(', ')}.`;
    }

    // Build chart spec if relevant data exists
    let chartSpec: AnalystAnswer['chartSpec'] = undefined;
    
    if (topic === 'failure' || topic === 'overview') {
      const failureCountByModel = new Map<string, number>();
      performanceHistory.forEach(item => {
        if (item.passed === 0) {
          const modelId = item.model_id || 'unknown';
          failureCountByModel.set(modelId, (failureCountByModel.get(modelId) || 0) + 1);
        }
      });
      
      if (failureCountByModel.size > 0) {
        chartSpec = {
          type: 'bar',
          title: 'Failures by Model',
          items: Array.from(failureCountByModel.entries()).map(([modelId, count]) => ({
            label: modelId,
            value: count
          }))
        };
      }
    } else {
      const runCountByMachine = new Map<string, number>();
      runs.forEach(run => {
        const machineId = run.machine_id || 'unknown';
        runCountByMachine.set(machineId, (runCountByMachine.get(machineId) || 0) + 1);
      });
      
      if (runCountByMachine.size > 0) {
        chartSpec = {
          type: 'bar',
          title: 'Runs by Machine',
          items: Array.from(runCountByMachine.entries()).map(([machineId, count]) => ({
            label: machineId,
            value: count
          }))
        };
      }
    }

    return {
      claims,
      summary,
      chartSpec
    };
  }
}
