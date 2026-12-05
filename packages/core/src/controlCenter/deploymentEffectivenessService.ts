/**
 * Deployment effectiveness tracking across 6 identity layers, Wilson 95% CI,
 * verified infrastructure failure exclusion, cost/token/time per verified outcome,
 * small-sample claim guard, and routing experiment evaluation with rollback.
 */

export interface DeploymentIdentity {
  modelArchitecture: string;
  modelArtifact: string;
  modelDeploymentId: string;
  modelAlias: string;
  runtimeInstanceId: string;
  physicalWorkerId: string;
}

export interface DeploymentOutcomeRecord {
  identity: DeploymentIdentity;
  workloadType: string;
  verifiedCompleted: boolean;
  verifiedInfraFailure: boolean;
  tokensUsed: number;
  durationMs: number;
  costUsd: number;
}

export interface WilsonInterval {
  lower: number;
  upper: number;
  center: number;
  n: number;
}

export interface WorkloadEffectivenessMetrics {
  workloadType: string;
  totalAttempts: number;
  excludedInfraFailures: number;
  evaluatedSamples: number;
  verifiedCompletions: number;
  verifiedCompletionRate: number;
  wilson95: WilsonInterval;
  tokensPerVerifiedOutcome: number | null;
  durationMsPerVerifiedOutcome: number | null;
  costUsdPerVerifiedOutcome: number | null;
}

export interface ModelSwitchValidationResult {
  allowed: boolean;
  reason: string;
  baselineCi: WilsonInterval;
  candidateCi: WilsonInterval;
}

export interface RoutingExperiment {
  experimentId: string;
  workloadType: string;
  baselineDeploymentId: string;
  candidateDeploymentId: string;
  status: 'active' | 'promoted' | 'rolled_back';
  rollbackReason?: string;
  createdAtIso: string;
}

export interface RoutingExperimentEvaluation {
  experimentId: string;
  decision: 'promote_candidate' | 'rollback_to_baseline' | 'continue_collecting';
  reason: string;
  baseline: WorkloadEffectivenessMetrics;
  candidate: WorkloadEffectivenessMetrics;
}

/**
 * Computes the Wilson score 95% confidence interval (z = 1.96) for a binomial proportion.
 */
export function wilsonInterval(successes: number, total: number, z = 1.96): WilsonInterval {
  if (total <= 0) {
    return { lower: 0, upper: 0, center: 0, n: 0 };
  }
  const p = Math.max(0, Math.min(1, successes / total));
  const z2 = z * z;
  const denom = 1 + z2 / total;
  const center = (p + z2 / (2 * total)) / denom;
  const margin = (z * Math.sqrt((p * (1 - p) + z2 / (4 * total)) / total)) / denom;
  return {
    lower: Math.max(0, center - margin),
    upper: Math.min(1, center + margin),
    center,
    n: total,
  };
}

export function computeWorkloadEffectiveness(
  records: DeploymentOutcomeRecord[],
  workloadType: string
): WorkloadEffectivenessMetrics {
  const matching = records.filter((r) => r.workloadType === workloadType);
  const excludedInfraFailures = matching.filter((r) => r.verifiedInfraFailure).length;
  const evaluated = matching.filter((r) => !r.verifiedInfraFailure);
  const verifiedCompletions = evaluated.filter((r) => r.verifiedCompleted).length;
  const evaluatedSamples = evaluated.length;
  const verifiedCompletionRate = evaluatedSamples > 0 ? verifiedCompletions / evaluatedSamples : 0;

  const totalTokens = evaluated.reduce((sum, r) => sum + r.tokensUsed, 0);
  const totalDurationMs = evaluated.reduce((sum, r) => sum + r.durationMs, 0);
  const totalCostUsd = evaluated.reduce((sum, r) => sum + r.costUsd, 0);

  return {
    workloadType,
    totalAttempts: matching.length,
    excludedInfraFailures,
    evaluatedSamples,
    verifiedCompletions,
    verifiedCompletionRate,
    wilson95: wilsonInterval(verifiedCompletions, evaluatedSamples),
    tokensPerVerifiedOutcome: verifiedCompletions > 0 ? totalTokens / verifiedCompletions : null,
    durationMsPerVerifiedOutcome: verifiedCompletions > 0 ? totalDurationMs / verifiedCompletions : null,
    costUsdPerVerifiedOutcome: verifiedCompletions > 0 ? totalCostUsd / verifiedCompletions : null,
  };
}

/**
 * Blocks small-sample zero-failure model-switch claims:
 * requires minSamples >= 10 on both sides and non-overlapping Wilson 95% CIs.
 */
export function validateModelSwitchClaim(
  baseline: WorkloadEffectivenessMetrics,
  candidate: WorkloadEffectivenessMetrics,
  minSamples = 10
): ModelSwitchValidationResult {
  if (baseline.evaluatedSamples < minSamples || candidate.evaluatedSamples < minSamples) {
    return {
      allowed: false,
      reason: `Insufficient samples: baseline=${baseline.evaluatedSamples}, candidate=${candidate.evaluatedSamples}, required=${minSamples}`,
      baselineCi: baseline.wilson95,
      candidateCi: candidate.wilson95,
    };
  }

  const nonOverlapping = candidate.wilson95.lower > baseline.wilson95.upper;
  if (!nonOverlapping) {
    return {
      allowed: false,
      reason: 'Wilson 95% confidence intervals overlap; improvement is not statistically separated',
      baselineCi: baseline.wilson95,
      candidateCi: candidate.wilson95,
    };
  }

  return {
    allowed: true,
    reason: 'Candidate demonstrates statistically separated higher verified completion rate',
    baselineCi: baseline.wilson95,
    candidateCi: candidate.wilson95,
  };
}

export function createRoutingExperiment(
  experimentId: string,
  workloadType: string,
  baselineDeploymentId: string,
  candidateDeploymentId: string
): RoutingExperiment {
  return {
    experimentId,
    workloadType,
    baselineDeploymentId,
    candidateDeploymentId,
    status: 'active',
    createdAtIso: new Date().toISOString(),
  };
}

export function evaluateRoutingExperiment(
  experiment: RoutingExperiment,
  records: DeploymentOutcomeRecord[],
  minSamples = 10
): RoutingExperimentEvaluation {
  const baselineRecords = records.filter(
    (r) => r.identity.modelDeploymentId === experiment.baselineDeploymentId
  );
  const candidateRecords = records.filter(
    (r) => r.identity.modelDeploymentId === experiment.candidateDeploymentId
  );

  const baseline = computeWorkloadEffectiveness(baselineRecords, experiment.workloadType);
  const candidate = computeWorkloadEffectiveness(candidateRecords, experiment.workloadType);

  if (
    baseline.evaluatedSamples >= minSamples &&
    candidate.evaluatedSamples >= minSamples &&
    candidate.wilson95.upper < baseline.wilson95.lower
  ) {
    experiment.status = 'rolled_back';
    experiment.rollbackReason = 'Candidate underperformed baseline with non-overlapping Wilson 95% CI';
    return {
      experimentId: experiment.experimentId,
      decision: 'rollback_to_baseline',
      reason: experiment.rollbackReason,
      baseline,
      candidate,
    };
  }

  const switchCheck = validateModelSwitchClaim(baseline, candidate, minSamples);
  if (switchCheck.allowed) {
    experiment.status = 'promoted';
    return {
      experimentId: experiment.experimentId,
      decision: 'promote_candidate',
      reason: switchCheck.reason,
      baseline,
      candidate,
    };
  }

  return {
    experimentId: experiment.experimentId,
    decision: 'continue_collecting',
    reason: switchCheck.reason,
    baseline,
    candidate,
  };
}
