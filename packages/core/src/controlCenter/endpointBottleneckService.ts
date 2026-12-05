/**
 * Phase-decomposed latency analysis for model endpoints.
 * Normalizes prefill/generation phases by prompt/output tokens and recommends
 * only evidence-backed interventions without fabricated improvement percentages.
 */

export interface EndpointLatencySample {
  endpointId: string;
  networkRttMs: number;
  queueWaitMs: number;
  modelLoadMs: number;
  contextPrefillMs: number;
  ttftMs: number;
  generationMs: number;
  toolExecutionMs: number;
  validationMs: number;
  totalDurationMs: number;
  promptTokens: number;
  outputTokens: number;
}

export type BottleneckPhase =
  | 'networkRttMs'
  | 'queueWaitMs'
  | 'modelLoadMs'
  | 'contextPrefillMs'
  | 'generationMs'
  | 'toolExecutionMs'
  | 'validationMs';

export interface BottleneckAnalysisResult {
  endpointId: string;
  dominantPhase: BottleneckPhase;
  dominantPhaseShare: number;
  normalizedMetrics: {
    prefillMsPer1kPromptTokens: number | null;
    generationMsPerOutputToken: number | null;
    outputTokensPerSecond: number | null;
  };
  evidenceBackedIntervention: string;
  evidence: string[];
}

const INTERVENTION_BY_PHASE: Record<BottleneckPhase, string> = {
  networkRttMs: 'Co-locate client and endpoint or route to a lower-RTT network region.',
  queueWaitMs: 'Increase worker concurrency or add replica capacity to reduce queue wait.',
  modelLoadMs: 'Keep the model warm/pinned in memory to avoid cold-load overhead.',
  contextPrefillMs: 'Reduce prompt size, enable prompt/KV caching, or route to faster prefill hardware.',
  generationMs: 'Use a faster quantization/runtime or reduce max output tokens if appropriate.',
  toolExecutionMs: 'Optimize or parallelize downstream tool execution.',
  validationMs: 'Streamline schema/output validation or reduce validation round-trips.',
};

export function analyzeEndpointBottleneck(sample: EndpointLatencySample): BottleneckAnalysisResult {
  const total = sample.totalDurationMs > 0
    ? sample.totalDurationMs
    : sample.networkRttMs +
      sample.queueWaitMs +
      sample.modelLoadMs +
      sample.contextPrefillMs +
      sample.generationMs +
      sample.toolExecutionMs +
      sample.validationMs;

  const phases: Array<{ phase: BottleneckPhase; ms: number }> = [
    { phase: 'networkRttMs', ms: Math.max(0, sample.networkRttMs) },
    { phase: 'queueWaitMs', ms: Math.max(0, sample.queueWaitMs) },
    { phase: 'modelLoadMs', ms: Math.max(0, sample.modelLoadMs) },
    { phase: 'contextPrefillMs', ms: Math.max(0, sample.contextPrefillMs) },
    { phase: 'generationMs', ms: Math.max(0, sample.generationMs) },
    { phase: 'toolExecutionMs', ms: Math.max(0, sample.toolExecutionMs) },
    { phase: 'validationMs', ms: Math.max(0, sample.validationMs) },
  ];

  phases.sort((a, b) => b.ms - a.ms);
  const dominant = phases[0];
  const dominantPhaseShare = total > 0 ? dominant.ms / total : 0;

  const prefillMsPer1kPromptTokens =
    sample.promptTokens > 0 ? (sample.contextPrefillMs / sample.promptTokens) * 1000 : null;
  const generationMsPerOutputToken =
    sample.outputTokens > 0 ? sample.generationMs / sample.outputTokens : null;
  const outputTokensPerSecond =
    sample.outputTokens > 0 && sample.generationMs > 0
      ? (sample.outputTokens / sample.generationMs) * 1000
      : null;

  const evidence: string[] = [
    `${dominant.phase}=${dominant.ms}ms (${(dominantPhaseShare * 100).toFixed(1)}% of ${total}ms total)`,
  ];
  if (prefillMsPer1kPromptTokens !== null) {
    evidence.push(`prefill=${prefillMsPer1kPromptTokens.toFixed(1)}ms/1k prompt tokens`);
  }
  if (generationMsPerOutputToken !== null) {
    evidence.push(`generation=${generationMsPerOutputToken.toFixed(2)}ms/output token`);
  }

  return {
    endpointId: sample.endpointId,
    dominantPhase: dominant.phase,
    dominantPhaseShare,
    normalizedMetrics: {
      prefillMsPer1kPromptTokens,
      generationMsPerOutputToken,
      outputTokensPerSecond,
    },
    evidenceBackedIntervention: INTERVENTION_BY_PHASE[dominant.phase],
    evidence,
  };
}
