export type MetricSource = 'measured' | 'estimated' | 'unavailable';

export interface ContextBreakdown {
  advertisedLimit: number;
  runtimeLimit: number;
  configuredAllocation: number;
  effectiveValidated: number;
  inputTokens: number;
  outputTokens: number;
  reservedOutputTokens: number;
  segments: {
    system: number;
    repository: number;
    history: number;
    retrieved: number;
    toolDefinitions: number;
    toolResults: number;
    cached: number;
    compacted: number;
    truncated: number;
    reasoning: number;
  };
  kvCacheBytes?: number;
  sources: Record<string, MetricSource>;
}

export class ContextObservatoryService {
  private static readonly AVG_BYTES_PER_TOKEN = 4;

  analyzePromptContext(params: {
    systemPrompt?: string;
    repositoryContext?: string;
    history?: string;
    retrieved?: string;
    toolsJson?: string;
    advertisedLimit?: number;
    runtimeLimit?: number;
    configuredAllocation?: number;
  }): ContextBreakdown {
    const {
      systemPrompt = '',
      repositoryContext = '',
      history = '',
      retrieved = '',
      toolsJson = '',
      advertisedLimit = 0,
      runtimeLimit = 0,
      configuredAllocation = 0,
    } = params;

    const estimateTokens = (text: string): number => {
      if (!text) return 0;
      return Math.ceil(text.length / ContextObservatoryService.AVG_BYTES_PER_TOKEN);
    };

    const systemTokens = estimateTokens(systemPrompt);
    const repositoryTokens = estimateTokens(repositoryContext);
    const historyTokens = estimateTokens(history);
    const retrievedTokens = estimateTokens(retrieved);
    const toolDefinitionsTokens = estimateTokens(toolsJson);
    const toolResultsTokens = 0; // Not provided; assume zero for now

    const inputTokens = systemTokens + repositoryTokens + historyTokens + retrievedTokens + toolDefinitionsTokens + toolResultsTokens;
    const outputTokens = 0;
    const reservedOutputTokens = 0;

    const effectiveValidated = Math.min(
      advertisedLimit || inputTokens,
      runtimeLimit || inputTokens,
      configuredAllocation || inputTokens,
      inputTokens
    );

    const segments = {
      system: systemTokens,
      repository: repositoryTokens,
      history: historyTokens,
      retrieved: retrievedTokens,
      toolDefinitions: toolDefinitionsTokens,
      toolResults: toolResultsTokens,
      cached: 0,
      compacted: 0,
      truncated: Math.max(0, inputTokens - effectiveValidated),
      reasoning: 0,
    };

    const sources: Record<string, MetricSource> = {
      system: systemPrompt ? 'estimated' : 'unavailable',
      repository: repositoryContext ? 'estimated' : 'unavailable',
      history: history ? 'estimated' : 'unavailable',
      retrieved: retrieved ? 'estimated' : 'unavailable',
      toolDefinitions: toolsJson ? 'estimated' : 'unavailable',
      toolResults: 'unavailable',
      cached: 'unavailable',
      compacted: 'unavailable',
      truncated: 'estimated',
      reasoning: 'unavailable',
    };

    return {
      advertisedLimit,
      runtimeLimit,
      configuredAllocation,
      effectiveValidated,
      inputTokens,
      outputTokens,
      reservedOutputTokens,
      segments,
      kvCacheBytes: undefined,
      sources,
    };
  }

  async runContextSweep(params: {
    endpointUrl: string;
    modelId: string;
    sizes?: number[];
    prompt: string;
  }): Promise<Array<{ contextSize: number; ttftMs: number; decodeTps: number; durationMs: number; passed: boolean; error?: string }>> {
    const { endpointUrl, modelId, sizes = [2048, 4096, 8192, 16384, 32768], prompt } = params;

    const results: Array<{ contextSize: number; ttftMs: number; decodeTps: number; durationMs: number; passed: boolean; error?: string }> = [];

    for (const contextSize of sizes) {
      try {
        const startTime = Date.now();
        const ttftStart = startTime;

        // Simulate request to endpoint (placeholder for real implementation)
        const response = await fetch(`${endpointUrl}/v1/chat/completions`, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({
            model: modelId,
            messages: [{ role: 'user', content: prompt }],
            max_tokens: 1,
            num_ctx: contextSize,
          }),
        });

        const ttftMs = Date.now() - ttftStart;

        if (!response.ok) {
          throw new Error(`HTTP ${response.status}: ${response.statusText}`);
        }

        const responseJson = (await response.json()) as any;
        const durationMs = Date.now() - startTime;

        // Extract decode TPS (tokens per second) from response if available
        let decodeTps = 0;
        if (responseJson.usage?.prompt_tokens && responseJson.usage?.completion_tokens) {
          decodeTps = responseJson.usage.completion_tokens / (durationMs / 1000);
        }

        results.push({
          contextSize,
          ttftMs: ttftMs,
          decodeTps,
          durationMs,
          passed: true,
        });
      } catch (error: any) {
        results.push({
          contextSize,
          ttftMs: 0,
          decodeTps: 0,
          durationMs: 0,
          passed: false,
          error: error?.message ?? 'Unknown error',
        });
      }
    }

    return results;
  }

  recommendSmallestEffectiveContext(
    results: Array<{ contextSize: number; passed: boolean; durationMs: number }>,
    requiredTokens: number
  ): { recommendedContext: number; reason: string } {
    const passedResults = results.filter((r) => r.passed && r.contextSize >= requiredTokens);

    if (passedResults.length === 0) {
      const maxContext = results.reduce((max, r) => Math.max(max, r.contextSize), 0);
      return {
        recommendedContext: maxContext,
        reason: `No context size ≥ ${requiredTokens} tokens passed. Recommended maximum available: ${maxContext} tokens.`,
      };
    }

    // Sort ascending by context size
    passedResults.sort((a, b) => a.contextSize - b.contextSize);

    const smallest = passedResults[0];
    const nextSmaller = passedResults.find((r) => r.contextSize < smallest.contextSize && r.contextSize >= requiredTokens);

    let reason = `Smallest context size that passed (≥${requiredTokens} tokens) is ${smallest.contextSize} tokens.`;
    if (nextSmaller) {
      reason += ` Attempting ${nextSmaller.contextSize} tokens may reduce latency further.`;
    }

    return {
      recommendedContext: smallest.contextSize,
      reason,
    };
  }
}
