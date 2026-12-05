import { describe, expect, it } from 'vitest';
import {
  classifyRuntimeFailure,
  getRecoveryStrategy,
  inspectEmptyModelResponse,
  type RuntimeFailureCategory,
} from '../src/controlCenter/failureTaxonomy.js';
import { EndpointCircuitBreaker } from '../src/controlCenter/endpointCircuitBreaker.js';
import { analyzeEndpointBottleneck } from '../src/controlCenter/endpointBottleneckService.js';

describe('failureTaxonomy', () => {
  it('classifies all 15 runtime failure categories and provides recovery strategies', () => {
    const cases: Array<[unknown, Record<string, unknown>, RuntimeFailureCategory]> = [
      ['Empty response from upstream', { finishReason: 'length', maxTokens: 1024, completionTokens: 1024 }, 'empty_model_response'],
      ['Unsupported architecture: qwen3_next', {}, 'unsupported_model_architecture'],
      ['Missing tensor model.layers.0.weight', {}, 'missing_model_tensors'],
      ['Runtime incompatibility: CUDA version mismatch', {}, 'runtime_incompatibility'],
      ['Failed to load model weights', {}, 'model_loading_failure'],
      ['CUDA_ERROR_OUT_OF_MEMORY', {}, 'insufficient_memory'],
      ['context_length_exceeded: prompt is too long', {}, 'context_overflow'],
      ['Request timed out (ETIMEDOUT)', { timedOut: true }, 'network_timeout'],
      ['401 Unauthorized: invalid API key', { httpStatus: 401 }, 'authentication_failure'],
      ['Invalid JSON in structured output', {}, 'invalid_structured_output'],
      ['Worker terminated by SIGKILL', { signal: 'SIGKILL' }, 'worker_termination'],
      ['503 Service Unavailable ECONNREFUSED', { httpStatus: 503 }, 'endpoint_unavailability'],
      ['Tool invocation failed for bash', {}, 'tool_invocation_failure'],
      ['Subprocess exited with exit code 2', { exitCode: 2 }, 'process_execution_failure'],
      ['Something totally unexpected happened', {}, 'unknown_runtime_failure'],
    ];

    for (const [err, meta, expected] of cases) {
      const result = classifyRuntimeFailure(err, meta);
      expect(result.category).toBe(expected);
      expect(result.recovery).toEqual(getRecoveryStrategy(expected));
    }
  });

  it('inspects empty model responses across transport, finishReason, token limits, streaming parse, and resource pressure', () => {
    const diag = inspectEmptyModelResponse({
      httpStatus: 200,
      finishReason: 'length',
      maxTokens: 4096,
      completionTokens: 4096,
      streamingParseError: false,
      memoryPressureLevel: 'NORMAL',
    });
    expect(diag.isEmptyResponse).toBe(true);
    expect(diag.tokenLimitReached).toBe(true);
    expect(diag.likelyRootCause).toBe('token_budget_exhausted_or_truncated');

    const streamDiag = inspectEmptyModelResponse({
      httpStatus: 200,
      streamingParseError: true,
    });
    expect(streamDiag.likelyRootCause).toBe('streaming_parse_failure');
  });
});

describe('EndpointCircuitBreaker', () => {
  it('transitions CLOSED -> OPEN -> HALF_OPEN -> CLOSED and enforces retry budget', () => {
    const breaker = new EndpointCircuitBreaker({
      failureThreshold: 2,
      observationWindowMs: 10_000,
      cooldownMs: 5_000,
      maxHalfOpenProbes: 1,
      maxRetryBudget: 2,
    });

    expect(breaker.getState('ep-1', 1000)).toBe('CLOSED');
    breaker.recordFailure({ endpointId: 'ep-1', machineId: 'm-1', isConnectivityOrInfraError: true, timestampMs: 1000, eligibleEndpointsCount: 2 });
    expect(breaker.getState('ep-1', 1500)).toBe('CLOSED');

    const trip = breaker.recordFailure({ endpointId: 'ep-1', machineId: 'm-1', isConnectivityOrInfraError: true, timestampMs: 2000, eligibleEndpointsCount: 2 });
    expect(trip.tripped).toBe(true);
    expect(breaker.getState('ep-1', 2000)).toBe('OPEN');
    expect(breaker.canExecute('ep-1', 3000)).toBe(false);

    expect(breaker.getState('ep-1', 7500)).toBe('HALF_OPEN');
    expect(breaker.canExecute('ep-1', 7500)).toBe(true);
    expect(breaker.canExecute('ep-1', 7500)).toBe(false);

    breaker.recordSuccess('ep-1');
    expect(breaker.getState('ep-1', 7600)).toBe('CLOSED');

    expect(breaker.consumeRetryBudget()).toBe(true);
    expect(breaker.consumeRetryBudget()).toBe(true);
    expect(breaker.consumeRetryBudget()).toBe(false);
  });

  it('never opens on unknown machine, non-connectivity code/test errors, or last eligible worker', () => {
    const breaker = new EndpointCircuitBreaker({ failureThreshold: 1 });

    const unknownRes = breaker.recordFailure({
      endpointId: 'ep-u',
      machineId: 'unknown',
      isConnectivityOrInfraError: true,
      eligibleEndpointsCount: 3,
    });
    expect(unknownRes.tripped).toBe(false);
    expect(unknownRes.suppressedReason).toBe('unknown_machine_id');

    const codeErrRes = breaker.recordFailure({
      endpointId: 'ep-c',
      machineId: 'm-1',
      isConnectivityOrInfraError: false,
      isCodeOrTestError: true,
      eligibleEndpointsCount: 3,
    });
    expect(codeErrRes.tripped).toBe(false);
    expect(codeErrRes.suppressedReason).toBe('non_connectivity_or_code_error');

    const lastWorkerRes = breaker.recordFailure({
      endpointId: 'ep-last',
      machineId: 'm-1',
      isConnectivityOrInfraError: true,
      eligibleEndpointsCount: 1,
    });
    expect(lastWorkerRes.tripped).toBe(false);
    expect(lastWorkerRes.suppressedReason).toBe('last_eligible_worker_guard');
  });

  it('returns NO_COMPATIBLE_FALLBACK_CAPACITY when no compatible endpoint is available', () => {
    const breaker = new EndpointCircuitBreaker({ failureThreshold: 1 });
    breaker.recordFailure({
      endpointId: 'ep-1',
      machineId: 'm-1',
      isConnectivityOrInfraError: true,
      eligibleEndpointsCount: 2,
    });

    const res = breaker.selectCompatibleFallback(
      [{ endpointId: 'ep-1', machineId: 'm-1', capabilities: ['chat'], maxContextTokens: 32768 }],
      ['chat'],
      16384
    );
    expect(res.selected).toBeNull();
    expect(res.errorCode).toBe('NO_COMPATIBLE_FALLBACK_CAPACITY');
  });
});

describe('endpointBottleneckService', () => {
  it('identifies dominant phase, normalizes by tokens, and gives evidence-backed intervention', () => {
    const analysis = analyzeEndpointBottleneck({
      endpointId: 'ep-1',
      networkRttMs: 20,
      queueWaitMs: 50,
      modelLoadMs: 0,
      contextPrefillMs: 1200,
      ttftMs: 1270,
      generationMs: 400,
      toolExecutionMs: 30,
      validationMs: 10,
      totalDurationMs: 1710,
      promptTokens: 4000,
      outputTokens: 100,
    });

    expect(analysis.dominantPhase).toBe('contextPrefillMs');
    expect(analysis.normalizedMetrics.prefillMsPer1kPromptTokens).toBeCloseTo(300, 1);
    expect(analysis.normalizedMetrics.generationMsPerOutputToken).toBeCloseTo(4, 1);
    expect(analysis.evidenceBackedIntervention).toContain('prefill');
  });
});
