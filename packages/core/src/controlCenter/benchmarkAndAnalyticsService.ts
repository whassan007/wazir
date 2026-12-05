import type { ControlCenterStore, PerformanceHistoryRecord } from './controlCenterStore.js';

export type TimeRangeFilter = '1h' | '24h' | '7d' | '30d' | '90d' | 'all';

export interface BenchmarkStats {
  count: number;
  medianMs: number;
  p95Ms: number;
  minMs: number;
  maxMs: number;
  passRate: number;
  avgTps: number;
}

export class BenchmarkAndAnalyticsService {
  constructor(private readonly store: ControlCenterStore) {}

  queryHistory(range: TimeRangeFilter = 'all'): PerformanceHistoryRecord[] {
    const records = this.store.listPerformanceHistory(1000);
    if (range === 'all') {
      return records;
    }

    const now = Date.now();
    const cutoffs: Record<Exclude<TimeRangeFilter, 'all'>, number> = {
      '1h': 60 * 60 * 1000,
      '24h': 24 * 60 * 60 * 1000,
      '7d': 7 * 24 * 60 * 60 * 1000,
      '30d': 30 * 24 * 60 * 60 * 1000,
      '90d': 90 * 24 * 60 * 60 * 1000,
    };

    const cutoffMs = cutoffs[range];
    if (cutoffMs === undefined) {
      return records;
    }
    return records.filter(record => now - Date.parse(record.created_at) <= cutoffMs);
  }

  computeStats(records: PerformanceHistoryRecord[]): BenchmarkStats {
    if (records.length === 0) {
      return {
        count: 0,
        medianMs: 0,
        p95Ms: 0,
        minMs: 0,
        maxMs: 0,
        passRate: 0,
        avgTps: 0,
      };
    }

    const successfulRecords = records.filter(record => record.passed === 1);
    const durations = successfulRecords.map(record => record.duration_ms ?? 0).sort((a, b) => a - b);
    const totalDuration = durations.reduce((sum, d) => sum + d, 0);
    const totalTokens = successfulRecords.reduce((sum, record) => sum + (record.output_tokens ?? 0), 0);
    const totalInputTokens = successfulRecords.reduce((sum, record) => sum + (record.input_tokens ?? 0), 0);
    const totalTokensProcessed = totalTokens + totalInputTokens;

    const count = records.length;
    const successCount = successfulRecords.length;
    const passRate = count > 0 ? successCount / count : 0;

    const medianIndex = Math.floor(durations.length / 2);
    const medianMs = durations.length > 0
      ? durations.length % 2 === 0
        ? (durations[medianIndex - 1] + durations[medianIndex]) / 2
        : durations[medianIndex]
      : 0;

    const p95Index = Math.ceil(durations.length * 0.95) - 1;
    const p95Ms = durations.length > 0 ? durations[Math.max(0, p95Index)] : 0;

    const minMs = durations.length > 0 ? durations[0] : 0;
    const maxMs = durations.length > 0 ? durations[durations.length - 1] : 0;

    const avgTps = totalDuration > 0
      ? (totalTokensProcessed / (totalDuration / 1000))
      : 0;

    return {
      count,
      medianMs,
      p95Ms,
      minMs,
      maxMs,
      passRate,
      avgTps,
    };
  }

  async runEndpointBenchmark(params: {
    endpointUrl: string;
    modelId: string;
    machineId: string;
    runtime: string;
    prompt: string;
    repeats?: number;
  }): Promise<{ stats: BenchmarkStats; samples: PerformanceHistoryRecord[] }> {
    let parsedUrl: URL;
    try {
      parsedUrl = new URL(params.endpointUrl);
    } catch {
      throw new Error('Valid http/https endpointUrl is required');
    }
    if (parsedUrl.protocol !== 'http:' && parsedUrl.protocol !== 'https:') {
      throw new Error('Valid http/https endpointUrl is required');
    }
    if (typeof params.modelId !== 'string' || !params.modelId.trim()) {
      throw new Error('modelId is required');
    }

    const repeats = Math.max(1, Math.min(20, Math.floor(Number(params.repeats ?? 5) || 5)));
    const samples: PerformanceHistoryRecord[] = [];

    for (let i = 0; i < repeats; i++) {
      const startTime = Date.now();
      let success = false;
      let durationMs = 0;
      let outputTokens = 0;
      let inputTokens = 0;
      let error: string | undefined;

      try {
        const response = await fetch(params.endpointUrl, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({
            model: params.modelId,
            messages: [{ role: 'user', content: params.prompt }],
            max_tokens: 100,
            stream: false,
          }),
          signal: AbortSignal.timeout(30_000),
        });

        if (!response.ok) {
          throw new Error(`HTTP ${response.status}: ${response.statusText}`);
        }

        const data = (await response.json()) as any;
        outputTokens = data.usage?.completion_tokens ?? 0;
        inputTokens = data.usage?.prompt_tokens ?? 0;
        success = true;
      } catch (err) {
        error = err instanceof Error ? err.message : String(err);
      } finally {
        durationMs = Date.now() - startTime;
      }

      const record: PerformanceHistoryRecord = {
        id: `bench-${Date.now()}-${i}`,
        created_at: new Date().toISOString(),
        model_id: params.modelId,
        machine_id: params.machineId,
        runtime: params.runtime,
        workload: 'benchmark',
        duration_ms: durationMs,
        passed: success ? 1 : 0,
        cold_start: i === 0 ? 1 : 0,
        output_tokens: outputTokens,
        input_tokens: inputTokens,
        tps: durationMs > 0 && outputTokens > 0 ? Number(((outputTokens / durationMs) * 1000).toFixed(2)) : 0,
        cost_usd: 0,
      };

      samples.push(record);
      await this.store.recordPerformance(record);
    }

    const stats = this.computeStats(samples);
    return { stats, samples };
  }
}
