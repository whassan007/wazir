/**
 * Endpoint circuit breaker with CLOSED | OPEN | HALF_OPEN states,
 * controlled half-open probing, max retry budget, compatible-capability
 * fallback selection, and NO_COMPATIBLE_FALLBACK_CAPACITY guard.
 */

export type CircuitState = 'CLOSED' | 'OPEN' | 'HALF_OPEN';

export interface CircuitBreakerConfig {
  failureThreshold: number;
  observationWindowMs: number;
  cooldownMs: number;
  maxHalfOpenProbes: number;
  maxRetryBudget: number;
}

export interface EndpointCapability {
  endpointId: string;
  machineId: string;
  capabilities: string[];
  maxContextTokens?: number;
  healthy?: boolean;
}

export interface FailureEventInput {
  endpointId: string;
  machineId?: string;
  isConnectivityOrInfraError: boolean;
  isCodeOrTestError?: boolean;
  timestampMs?: number;
  eligibleEndpointsCount?: number;
}

export interface FallbackSelectionResult {
  selected: EndpointCapability | null;
  errorCode?: 'NO_COMPATIBLE_FALLBACK_CAPACITY';
  reason?: string;
}

interface EndpointBreakerRecord {
  state: CircuitState;
  failureTimestamps: number[];
  openedAtMs: number | null;
  halfOpenProbesInFlight: number;
  lastErrorReason?: string;
}

const DEFAULT_CONFIG: CircuitBreakerConfig = {
  failureThreshold: 3,
  observationWindowMs: 60_000,
  cooldownMs: 30_000,
  maxHalfOpenProbes: 1,
  maxRetryBudget: 2,
};

export class EndpointCircuitBreaker {
  private readonly config: CircuitBreakerConfig;
  private readonly records = new Map<string, EndpointBreakerRecord>();
  private retryCount = 0;

  constructor(config: Partial<CircuitBreakerConfig> = {}) {
    this.config = { ...DEFAULT_CONFIG, ...config };
  }

  private getOrCreate(endpointId: string): EndpointBreakerRecord {
    let rec = this.records.get(endpointId);
    if (!rec) {
      rec = {
        state: 'CLOSED',
        failureTimestamps: [],
        openedAtMs: null,
        halfOpenProbesInFlight: 0,
      };
      this.records.set(endpointId, rec);
    }
    return rec;
  }

  getState(endpointId: string, nowMs = Date.now()): CircuitState {
    const rec = this.getOrCreate(endpointId);
    if (rec.state === 'OPEN' && rec.openedAtMs !== null) {
      if (nowMs - rec.openedAtMs >= this.config.cooldownMs) {
        rec.state = 'HALF_OPEN';
        rec.halfOpenProbesInFlight = 0;
      }
    }
    return rec.state;
  }

  canExecute(endpointId: string, nowMs = Date.now()): boolean {
    const state = this.getState(endpointId, nowMs);
    const rec = this.getOrCreate(endpointId);
    if (state === 'CLOSED') return true;
    if (state === 'OPEN') return false;
    if (rec.halfOpenProbesInFlight < this.config.maxHalfOpenProbes) {
      rec.halfOpenProbesInFlight += 1;
      return true;
    }
    return false;
  }

  recordSuccess(endpointId: string): void {
    const rec = this.getOrCreate(endpointId);
    rec.state = 'CLOSED';
    rec.failureTimestamps = [];
    rec.openedAtMs = null;
    rec.halfOpenProbesInFlight = 0;
    rec.lastErrorReason = undefined;
  }

  /**
   * Records a failure. Never opens on `unknown` machine, non-connectivity code/test errors,
   * or when doing so would silently quarantine the last eligible worker.
   */
  recordFailure(event: FailureEventInput): {
    state: CircuitState;
    tripped: boolean;
    suppressedReason?: string;
  } {
    const nowMs = event.timestampMs ?? Date.now();
    const rec = this.getOrCreate(event.endpointId);

    if (event.machineId === 'unknown') {
      return {
        state: this.getState(event.endpointId, nowMs),
        tripped: false,
        suppressedReason: 'unknown_machine_id',
      };
    }

    if (event.isCodeOrTestError || !event.isConnectivityOrInfraError) {
      return {
        state: this.getState(event.endpointId, nowMs),
        tripped: false,
        suppressedReason: 'non_connectivity_or_code_error',
      };
    }

    const windowStart = nowMs - this.config.observationWindowMs;
    rec.failureTimestamps = rec.failureTimestamps.filter((ts) => ts >= windowStart);
    rec.failureTimestamps.push(nowMs);

    if (rec.state === 'HALF_OPEN') {
      if (event.eligibleEndpointsCount !== undefined && event.eligibleEndpointsCount <= 1) {
        return {
          state: rec.state,
          tripped: false,
          suppressedReason: 'last_eligible_worker_guard',
        };
      }
      rec.state = 'OPEN';
      rec.openedAtMs = nowMs;
      rec.halfOpenProbesInFlight = 0;
      return { state: 'OPEN', tripped: true };
    }

    if (rec.failureTimestamps.length >= this.config.failureThreshold) {
      if (event.eligibleEndpointsCount !== undefined && event.eligibleEndpointsCount <= 1) {
        return {
          state: rec.state,
          tripped: false,
          suppressedReason: 'last_eligible_worker_guard',
        };
      }
      rec.state = 'OPEN';
      rec.openedAtMs = nowMs;
      rec.halfOpenProbesInFlight = 0;
      return { state: 'OPEN', tripped: true };
    }

    return { state: rec.state, tripped: false };
  }

  consumeRetryBudget(): boolean {
    if (this.retryCount >= this.config.maxRetryBudget) {
      return false;
    }
    this.retryCount += 1;
    return true;
  }

  resetRetryBudget(): void {
    this.retryCount = 0;
  }

  getRemainingRetryBudget(): number {
    return Math.max(0, this.config.maxRetryBudget - this.retryCount);
  }

  /**
   * Selects a compatible fallback endpoint whose circuit is not OPEN.
   * Returns explicit NO_COMPATIBLE_FALLBACK_CAPACITY when none is available.
   */
  selectCompatibleFallback(
    candidates: EndpointCapability[],
    requiredCapabilities: string[],
    requiredContextTokens = 0,
    excludeEndpointId?: string,
    nowMs = Date.now()
  ): FallbackSelectionResult {
    const eligible = candidates.filter((candidate) => {
      if (excludeEndpointId && candidate.endpointId === excludeEndpointId) return false;
      if (candidate.healthy === false) return false;
      if (requiredContextTokens > 0 && (candidate.maxContextTokens ?? 0) < requiredContextTokens) {
        return false;
      }
      const hasAllCaps = requiredCapabilities.every((cap) => candidate.capabilities.includes(cap));
      if (!hasAllCaps) return false;
      return this.canExecute(candidate.endpointId, nowMs);
    });

    if (eligible.length === 0) {
      return {
        selected: null,
        errorCode: 'NO_COMPATIBLE_FALLBACK_CAPACITY',
        reason: 'No compatible endpoint with available circuit capacity',
      };
    }

    return { selected: eligible[0] };
  }
}
