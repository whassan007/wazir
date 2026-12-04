export type MissionTier = 'deterministic_query' | 'simple_model' | 'single_agent' | 'distributed_multi_agent';

export interface OrchestrationAlternative {
  id: string;
  label: string;
  authority: 'gemini' | 'deepseek-meta-harness';
  pattern: string;
  locality: 'local' | 'hybrid';
  estimatedDurationMs: number;
  estimatedCostUsd: number;
  predictedPassRate: number;
  confidence: number;
  rejectedReason?: string;
}

export interface MissionRecommendation {
  objective: string;
  tier: MissionTier;
  selected: OrchestrationAlternative;
  alternatives: OrchestrationAlternative[];
  stages: Array<{ id: string; label: string; role: string; authority: string }>;
  generatedAt: string;
}

export class MissionControlEngine {
  private static readonly TIER_CLASSIFICATION_RULES = [
    { pattern: /^who|what|when|where|why|how\s+many/i, tier: 'deterministic_query' as MissionTier },
    { pattern: /^solve|compute|calculate|evaluate/i, tier: 'simple_model' as MissionTier },
    { pattern: /^create|draft|write|generate|design/i, tier: 'single_agent' as MissionTier },
    { pattern: /collaborat|coordina|distribut|multi.*agent|team/i, tier: 'distributed_multi_agent' as MissionTier },
  ];

  private static readonly DEFAULT_STAGES = [
    { id: 'init', label: 'Initialization', role: 'orchestrator', authority: 'gemini' },
    { id: 'plan', label: 'Planning', role: 'planner', authority: 'gemini' },
    { id: 'execute', label: 'Execution', role: 'executor', authority: 'gemini' },
    { id: 'verify', label: 'Verification', role: 'verifier', authority: 'deepseek-meta-harness' },
    { id: 'finalize', label: 'Finalization', role: 'coordinator', authority: 'gemini' },
  ];

  public classifyObjective(objective: string): { tier: MissionTier; complexity: 'low' | 'medium' | 'high' } {
    let tier: MissionTier = 'simple_model';
    let complexity: 'low' | 'medium' | 'high' = 'low';

    // Determine tier by pattern matching
    for (const rule of MissionControlEngine.TIER_CLASSIFICATION_RULES) {
      if (rule.pattern.test(objective)) {
        tier = rule.tier;
        break;
      }
    }

    // Estimate complexity based on objective length and keywords
    const words = objective.trim().split(/\s+/).length;
    const hasComplexityIndicators = /analyze|optimize|design|simulate|plan.*step|multi.*phase/i.test(objective);
    const hasMultiStepIndicator = /first.*then|step.*step|phase.*phase/i.test(objective);

    if (words > 30 || hasComplexityIndicators) {
      complexity = 'high';
    } else if (words > 15 || hasMultiStepIndicator) {
      complexity = 'medium';
    } else {
      complexity = 'low';
    }

    return { tier, complexity };
  }

  public generateRecommendations(params: {
    objective: string;
    onlineMachineCount: number;
    localOnly?: boolean;
  }): MissionRecommendation {
    const { objective, onlineMachineCount, localOnly = false } = params;
    const { tier, complexity } = this.classifyObjective(objective);

    // Define candidate alternatives
    const candidates: OrchestrationAlternative[] = [
      {
        id: 'gemini-local',
        label: 'Gemini Local',
        authority: 'gemini',
        pattern: 'single',
        locality: 'local',
        estimatedDurationMs: 1500,
        estimatedCostUsd: 0.001,
        predictedPassRate: 0.85,
        confidence: 0.92,
      },
      {
        id: 'deepseek-local',
        label: 'DeepSeek Local',
        authority: 'deepseek-meta-harness',
        pattern: 'single',
        locality: 'local',
        estimatedDurationMs: 1200,
        estimatedCostUsd: 0.0008,
        predictedPassRate: 0.82,
        confidence: 0.89,
      },
      {
        id: 'gemini-hybrid',
        label: 'Gemini Hybrid',
        authority: 'gemini',
        pattern: 'multi',
        locality: 'hybrid',
        estimatedDurationMs: 800,
        estimatedCostUsd: 0.003,
        predictedPassRate: 0.92,
        confidence: 0.95,
      },
      {
        id: 'deepseek-hybrid',
        label: 'DeepSeek Hybrid',
        authority: 'deepseek-meta-harness',
        pattern: 'multi',
        locality: 'hybrid',
        estimatedDurationMs: 700,
        estimatedCostUsd: 0.0025,
        predictedPassRate: 0.90,
        confidence: 0.93,
      },
      {
        id: 'min-latency',
        label: 'Min-Latency',
        authority: 'deepseek-meta-harness',
        pattern: 'single',
        locality: 'local',
        estimatedDurationMs: 600,
        estimatedCostUsd: 0.0012,
        predictedPassRate: 0.78,
        confidence: 0.86,
      },
      {
        id: 'min-cost',
        label: 'Min-Cost',
        authority: 'deepseek-meta-harness',
        pattern: 'single',
        locality: 'local',
        estimatedDurationMs: 1800,
        estimatedCostUsd: 0.0005,
        predictedPassRate: 0.75,
        confidence: 0.84,
      },
      {
        id: 'max-quality',
        label: 'Max-Quality',
        authority: 'gemini',
        pattern: 'multi',
        locality: 'hybrid',
        estimatedDurationMs: 1200,
        estimatedCostUsd: 0.005,
        predictedPassRate: 0.96,
        confidence: 0.97,
      },
      {
        id: 'max-locality',
        label: 'Max-Locality',
        authority: 'gemini',
        pattern: 'single',
        locality: 'local',
        estimatedDurationMs: 2000,
        estimatedCostUsd: 0.0015,
        predictedPassRate: 0.80,
        confidence: 0.88,
      },
    ];

    // Filter out hybrid alternatives if localOnly is true
    const filteredCandidates = localOnly
      ? candidates.filter(c => c.locality === 'local')
      : candidates;

    // Apply complexity-based constraints (e.g., high complexity may require hybrid)
    const minLocality = complexity === 'high' ? 'hybrid' : 'local';
    const constrainedCandidates = filteredCandidates.map(c => {
      if (c.locality === 'local' && minLocality === 'hybrid') {
        return { ...c, rejectedReason: 'Insufficient locality for high-complexity task' };
      }
      return c;
    }).filter(c => !c.rejectedReason);

    // Rank alternatives using weighted scoring
    const scoredAlternatives = constrainedCandidates.map(c => {
      const normalizedDuration = c.estimatedDurationMs / 2000; // Normalize to [0,1]
      const normalizedCost = c.estimatedCostUsd / 0.005;
      const normalizedPassRate = c.predictedPassRate;
      const normalizedConfidence = c.confidence;

      // Weights: prioritize pass rate and confidence, penalize duration and cost
      const score =
        0.4 * normalizedPassRate +
        0.3 * normalizedConfidence -
        0.15 * normalizedDuration -
        0.15 * normalizedCost;

      return { ...c, score };
    }).sort((a, b) => b.score - a.score);

    // Select top alternative
    const selected = scoredAlternatives[0];

    // Generate stages based on selected authority and locality
    const stages = MissionControlEngine.DEFAULT_STAGES.map(stage => ({
      ...stage,
      authority: stage.authority === 'gemini' ? selected.authority : stage.authority,
    }));

    return {
      objective,
      tier,
      selected: {
        ...selected,
        score: undefined, // Remove internal score field
      } as OrchestrationAlternative,
      alternatives: scoredAlternatives.map(({ score, ...rest }) => rest),
      stages,
      generatedAt: new Date().toISOString(),
    };
  }
}
