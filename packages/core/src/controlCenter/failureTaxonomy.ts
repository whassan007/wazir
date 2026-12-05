/**
 * 15-category runtime failure taxonomy, classifier, recovery strategies,
 * and empty-response diagnostic inspector.
 */

export type RuntimeFailureCategory =
  | 'empty_model_response'
  | 'unsupported_model_architecture'
  | 'missing_model_tensors'
  | 'runtime_incompatibility'
  | 'model_loading_failure'
  | 'insufficient_memory'
  | 'context_overflow'
  | 'network_timeout'
  | 'authentication_failure'
  | 'invalid_structured_output'
  | 'worker_termination'
  | 'endpoint_unavailability'
  | 'tool_invocation_failure'
  | 'process_execution_failure'
  | 'unknown_runtime_failure';

export type RecoveryActionType =
  | 'retry_same_endpoint'
  | 'failover_compatible_endpoint'
  | 'reduce_context_or_max_tokens'
  | 'repair_or_reprompt_structured_output'
  | 'reload_or_rehydrate_model'
  | 'escalate_operator_configuration'
  | 'abort_non_retryable';

export interface RecoveryStrategy {
  category: RuntimeFailureCategory;
  action: RecoveryActionType;
  retryable: boolean;
  shouldTripCircuitBreaker: boolean;
  maxRecommendedRetries: number;
  guidance: string;
}

export interface FailureClassificationMeta {
  httpStatus?: number;
  finishReason?: string;
  promptTokens?: number;
  completionTokens?: number;
  maxTokens?: number;
  contextLimitTokens?: number;
  streamingParseError?: boolean;
  memoryPressureLevel?: 'NORMAL' | 'WARN' | 'HIGH' | 'CRITICAL' | string;
  exitCode?: number | null;
  signal?: string | null;
  timedOut?: boolean;
  isConnectivityError?: boolean;
  endpointId?: string;
  modelId?: string;
  rawBody?: string;
}

export interface EmptyResponseDiagnostics {
  isEmptyResponse: boolean;
  likelyRootCause:
    | 'http_transport_error'
    | 'token_budget_exhausted_or_truncated'
    | 'streaming_parse_failure'
    | 'resource_pressure_abort'
    | 'content_filter_or_stop_reason'
    | 'upstream_empty_payload'
    | 'not_empty';
  httpStatus?: number;
  finishReason?: string;
  tokenLimitReached: boolean;
  streamingParseError: boolean;
  resourcePressureObserved: boolean;
  evidence: string[];
}

export interface RuntimeFailureClassification {
  category: RuntimeFailureCategory;
  confidence: 'high' | 'medium' | 'low';
  reason: string;
  recovery: RecoveryStrategy;
  emptyResponseDiagnostics?: EmptyResponseDiagnostics;
}

const RECOVERY_STRATEGIES: Record<RuntimeFailureCategory, RecoveryStrategy> = {
  empty_model_response: {
    category: 'empty_model_response',
    action: 'retry_same_endpoint',
    retryable: true,
    shouldTripCircuitBreaker: false,
    maxRecommendedRetries: 2,
    guidance: 'Inspect HTTP status, finishReason, token limits, streaming parse, and resource pressure before retrying or failing over.',
  },
  unsupported_model_architecture: {
    category: 'unsupported_model_architecture',
    action: 'failover_compatible_endpoint',
    retryable: true,
    shouldTripCircuitBreaker: false,
    maxRecommendedRetries: 1,
    guidance: 'Route to a runtime that supports the model architecture or update the runtime.',
  },
  missing_model_tensors: {
    category: 'missing_model_tensors',
    action: 'escalate_operator_configuration',
    retryable: false,
    shouldTripCircuitBreaker: false,
    maxRecommendedRetries: 0,
    guidance: 'Model artifact is incomplete or corrupted; re-pull or verify tensor files.',
  },
  runtime_incompatibility: {
    category: 'runtime_incompatibility',
    action: 'failover_compatible_endpoint',
    retryable: true,
    shouldTripCircuitBreaker: false,
    maxRecommendedRetries: 1,
    guidance: 'Runtime version/ABI is incompatible with the requested model or parameters.',
  },
  model_loading_failure: {
    category: 'model_loading_failure',
    action: 'reload_or_rehydrate_model',
    retryable: true,
    shouldTripCircuitBreaker: true,
    maxRecommendedRetries: 1,
    guidance: 'Attempt model reload or fail over to another healthy endpoint.',
  },
  insufficient_memory: {
    category: 'insufficient_memory',
    action: 'failover_compatible_endpoint',
    retryable: true,
    shouldTripCircuitBreaker: true,
    maxRecommendedRetries: 1,
    guidance: 'Free memory, reduce context/batch size, or route to a higher-memory worker.',
  },
  context_overflow: {
    category: 'context_overflow',
    action: 'reduce_context_or_max_tokens',
    retryable: true,
    shouldTripCircuitBreaker: false,
    maxRecommendedRetries: 1,
    guidance: 'Trim prompt/context or route to a deployment with larger allocatedContextTokens.',
  },
  network_timeout: {
    category: 'network_timeout',
    action: 'failover_compatible_endpoint',
    retryable: true,
    shouldTripCircuitBreaker: true,
    maxRecommendedRetries: 2,
    guidance: 'Retry with backoff or fail over to a reachable endpoint.',
  },
  authentication_failure: {
    category: 'authentication_failure',
    action: 'escalate_operator_configuration',
    retryable: false,
    shouldTripCircuitBreaker: false,
    maxRecommendedRetries: 0,
    guidance: 'Verify API key, token, or credential configuration.',
  },
  invalid_structured_output: {
    category: 'invalid_structured_output',
    action: 'repair_or_reprompt_structured_output',
    retryable: true,
    shouldTripCircuitBreaker: false,
    maxRecommendedRetries: 2,
    guidance: 'Repair JSON/schema output or re-prompt with explicit schema constraints.',
  },
  worker_termination: {
    category: 'worker_termination',
    action: 'failover_compatible_endpoint',
    retryable: true,
    shouldTripCircuitBreaker: true,
    maxRecommendedRetries: 1,
    guidance: 'Worker process terminated unexpectedly; fail over to another worker.',
  },
  endpoint_unavailability: {
    category: 'endpoint_unavailability',
    action: 'failover_compatible_endpoint',
    retryable: true,
    shouldTripCircuitBreaker: true,
    maxRecommendedRetries: 2,
    guidance: 'Endpoint is unreachable or returning 502/503/504; fail over to compatible capacity.',
  },
  tool_invocation_failure: {
    category: 'tool_invocation_failure',
    action: 'retry_same_endpoint',
    retryable: true,
    shouldTripCircuitBreaker: false,
    maxRecommendedRetries: 1,
    guidance: 'Inspect tool arguments/permissions and retry tool execution.',
  },
  process_execution_failure: {
    category: 'process_execution_failure',
    action: 'abort_non_retryable',
    retryable: false,
    shouldTripCircuitBreaker: false,
    maxRecommendedRetries: 0,
    guidance: 'Subprocess exited with non-zero status; inspect command stderr and exit code.',
  },
  unknown_runtime_failure: {
    category: 'unknown_runtime_failure',
    action: 'abort_non_retryable',
    retryable: false,
    shouldTripCircuitBreaker: false,
    maxRecommendedRetries: 0,
    guidance: 'Unclassified runtime failure; preserve raw error and metadata for inspection.',
  },
};

export function getRecoveryStrategy(category: RuntimeFailureCategory): RecoveryStrategy {
  return RECOVERY_STRATEGIES[category];
}

/**
 * Inspects an empty model response across transport, finish reason, token limits,
 * streaming parse, and resource pressure — never blindly blaming model reasoning.
 */
export function inspectEmptyModelResponse(meta: FailureClassificationMeta = {}): EmptyResponseDiagnostics {
  const evidence: string[] = [];
  const httpStatus = meta.httpStatus;
  const finishReason = meta.finishReason?.toLowerCase();
  const tokenLimitReached =
    finishReason === 'length' ||
    finishReason === 'max_tokens' ||
    (typeof meta.maxTokens === 'number' &&
      typeof meta.completionTokens === 'number' &&
      meta.maxTokens > 0 &&
      meta.completionTokens >= meta.maxTokens);
  const streamingParseError = Boolean(meta.streamingParseError);
  const resourcePressureObserved =
    meta.memoryPressureLevel === 'HIGH' || meta.memoryPressureLevel === 'CRITICAL';

  if (typeof httpStatus === 'number' && httpStatus >= 400) {
    evidence.push(`HTTP status ${httpStatus}`);
  }
  if (finishReason) {
    evidence.push(`finishReason=${finishReason}`);
  }
  if (tokenLimitReached) {
    evidence.push('token limit reached');
  }
  if (streamingParseError) {
    evidence.push('streaming parse error');
  }
  if (resourcePressureObserved) {
    evidence.push(`memoryPressure=${meta.memoryPressureLevel}`);
  }

  let likelyRootCause: EmptyResponseDiagnostics['likelyRootCause'] = 'upstream_empty_payload';
  if (typeof httpStatus === 'number' && httpStatus >= 400) {
    likelyRootCause = 'http_transport_error';
  } else if (streamingParseError) {
    likelyRootCause = 'streaming_parse_failure';
  } else if (resourcePressureObserved) {
    likelyRootCause = 'resource_pressure_abort';
  } else if (tokenLimitReached) {
    likelyRootCause = 'token_budget_exhausted_or_truncated';
  } else if (finishReason === 'content_filter' || finishReason === 'safety') {
    likelyRootCause = 'content_filter_or_stop_reason';
  }

  return {
    isEmptyResponse: true,
    likelyRootCause,
    httpStatus,
    finishReason: meta.finishReason,
    tokenLimitReached,
    streamingParseError,
    resourcePressureObserved,
    evidence,
  };
}

function extractErrorMessage(error: unknown): string {
  if (typeof error === 'string') return error;
  if (error instanceof Error) return error.message;
  if (error && typeof error === 'object' && 'message' in error) {
    return String((error as { message?: unknown }).message ?? '');
  }
  return String(error ?? '');
}

/**
 * Classifies a runtime failure into one of the 15 taxonomy categories.
 */
export function classifyRuntimeFailure(
  error: unknown,
  meta: FailureClassificationMeta = {}
): RuntimeFailureClassification {
  const msg = extractErrorMessage(error).toLowerCase();
  const status = meta.httpStatus;

  if (status === 401 || status === 403 || /\b(unauthorized|forbidden|invalid api key|authentication failed|auth)\b/.test(msg)) {
    return buildResult('authentication_failure', 'high', 'Authentication/authorization failure', meta);
  }

  if (
    meta.timedOut ||
    /\b(etimedout|timed out|timeout|deadline exceeded|abortError)\b/i.test(msg) ||
    status === 408 ||
    status === 504
  ) {
    return buildResult('network_timeout', 'high', 'Network or request timeout', meta);
  }

  if (
    status === 502 ||
    status === 503 ||
    /\b(econnrefused|econnreset|enotfound|ehostunreach|service unavailable|bad gateway|endpoint unavailable)\b/.test(msg)
  ) {
    return buildResult('endpoint_unavailability', 'high', 'Endpoint unreachable or unavailable', meta);
  }

  if (
    /\b(context length|context_length_exceeded|maximum context|context overflow|too many tokens|prompt is too long)\b/.test(msg) ||
    (typeof meta.promptTokens === 'number' &&
      typeof meta.contextLimitTokens === 'number' &&
      meta.contextLimitTokens > 0 &&
      meta.promptTokens > meta.contextLimitTokens)
  ) {
    return buildResult('context_overflow', 'high', 'Prompt/context exceeded model context limit', meta);
  }

  if (
    /\b(out of memory|insufficient memory|oom|cuda_error_out_of_memory|metal.*memory|cannot allocate memory)\b/.test(msg) ||
    meta.memoryPressureLevel === 'CRITICAL'
  ) {
    return buildResult('insufficient_memory', 'high', 'Insufficient memory / OOM condition', meta);
  }

  if (/\b(unsupported architecture|unknown model architecture|architecture .* not supported)\b/.test(msg)) {
    return buildResult('unsupported_model_architecture', 'high', 'Unsupported model architecture', meta);
  }

  if (/\b(missing tensor|missing.*weights|safetensors|gguf.*corrupt|missing key)\b/.test(msg)) {
    return buildResult('missing_model_tensors', 'high', 'Missing or corrupted model tensors', meta);
  }

  if (/\b(runtime incompatib|abi mismatch|cuda version|unsupported gguf version|mlx version)\b/.test(msg)) {
    return buildResult('runtime_incompatibility', 'high', 'Runtime incompatibility with model or environment', meta);
  }

  if (/\b(failed to load model|model load|unable to load|load_model)\b/.test(msg)) {
    return buildResult('model_loading_failure', 'high', 'Model failed to load', meta);
  }

  if (
    meta.signal ||
    /\b(sigkill|sigterm|worker terminated|worker exited|killed|segfault|sigsegv)\b/.test(msg)
  ) {
    return buildResult('worker_termination', 'high', 'Worker process terminated', meta);
  }

  if (/\b(invalid json|schema validation|structured output|json parse|unexpected token.*json)\b/.test(msg)) {
    return buildResult('invalid_structured_output', 'high', 'Invalid structured output / schema mismatch', meta);
  }

  if (/\b(tool invocation|tool_call|tool execution failed|unknown tool)\b/.test(msg)) {
    return buildResult('tool_invocation_failure', 'high', 'Tool invocation failure', meta);
  }

  if (
    (typeof meta.exitCode === 'number' && meta.exitCode !== 0) ||
    /\b(exit code|subprocess failed|process exited|spawn .* enoent)\b/.test(msg)
  ) {
    return buildResult('process_execution_failure', 'high', 'Subprocess execution failure', meta);
  }

  if (
    /\b(empty response|empty model response|no completion|empty content|0 tokens)\b/.test(msg) ||
    meta.streamingParseError
  ) {
    const emptyDiag = inspectEmptyModelResponse(meta);
    return {
      category: 'empty_model_response',
      confidence: 'high',
      reason: `Empty model response (${emptyDiag.likelyRootCause})`,
      recovery: getRecoveryStrategy('empty_model_response'),
      emptyResponseDiagnostics: emptyDiag,
    };
  }

  return buildResult('unknown_runtime_failure', 'low', 'Unclassified runtime failure', meta);
}

function buildResult(
  category: RuntimeFailureCategory,
  confidence: 'high' | 'medium' | 'low',
  reason: string,
  _meta: FailureClassificationMeta
): RuntimeFailureClassification {
  return {
    category,
    confidence,
    reason,
    recovery: getRecoveryStrategy(category),
  };
}
