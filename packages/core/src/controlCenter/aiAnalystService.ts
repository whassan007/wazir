import type { ControlCenterStore } from './controlCenterStore.js';

export type ClaimClassification = 'observed_fact' | 'measured_result' | 'statistical_association' | 'prediction' | 'hypothesis' | 'recommendation' | 'missing_evidence';

export interface AnalystClaim {
  text: string;
  classification: ClaimClassification;
  evidenceCount: number;
}

export interface AnalystAnswer {
  question: string;
  summary: string;
  claims: AnalystClaim[];
  generatedAt: string;
}

export class AiAnalystService {
  constructor(private readonly store: ControlCenterStore) {}

  answerQuestion(question: string): AnalystAnswer {
    // Query all required data deterministically
    const machines = this.store.listMachines();
    const endpoints = this.store.listEndpoints();
    const modelInstances = this.store.listModelInstances();
    const runs = this.store.listRuns();
    const performanceHistory = this.store.listPerformanceHistory();

    // Build claims based on the queried data
    const claims: AnalystClaim[] = [];

    // Add observed facts from machines
    if (machines && machines.length > 0) {
      claims.push({
        text: `Found ${machines.length} machines in the system`,
        classification: 'observed_fact',
        evidenceCount: machines.length
      });
    }

    // Add measured results from endpoints
    if (endpoints && endpoints.length > 0) {
      claims.push({
        text: `Found ${endpoints.length} endpoints with performance metrics`,
        classification: 'measured_result',
        evidenceCount: endpoints.length
      });
    }

    // Add statistical associations from model instances
    if (modelInstances && modelInstances.length > 0) {
      claims.push({
        text: `Found ${modelInstances.length} model instances with training data`,
        classification: 'statistical_association',
        evidenceCount: modelInstances.length
      });
    }

    // Add predictions from runs
    if (runs && runs.length > 0) {
      const activeRuns = runs.filter(run => run.status === 'running');
      claims.push({
        text: `Found ${activeRuns.length} active runs with predictive capabilities`,
        classification: 'prediction',
        evidenceCount: activeRuns.length
      });
    }

    // Add performance history observations
    if (performanceHistory && performanceHistory.length > 0) {
      const latestEntry = performanceHistory[0];
      claims.push({
        text: `Latest performance metrics show ${latestEntry.tps ?? 0} tok/s (passed=${latestEntry.passed === 1})`,
        classification: 'observed_fact',
        evidenceCount: 1
      });
    }

    // Generate summary based on claims
    let summary = '';
    if (claims.length === 0) {
      summary = 'No relevant data found to answer the question.';
    } else {
      const claimTexts = claims.map(c => c.text);
      summary = `System analysis: ${claimTexts.join('; ')}.`;
    }

    return {
      question,
      summary,
      claims,
      generatedAt: new Date().toISOString()
    };
  }
}
