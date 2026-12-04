export type OrchestrationAuthority = 'gemini' | 'deepseek-meta-harness';

export interface SpecialistConcurrencyPolicy {
  provider: string;
  defaultMaxConcurrent: number;
  minConcurrent: number;
  maxConcurrent: number;
  dynamic: boolean;
}

export const DEFAULT_SPECIALIST_POLICIES: Record<string, SpecialistConcurrencyPolicy> = {
  claude: {
    provider: 'claude',
    defaultMaxConcurrent: 1,
    minConcurrent: 1,
    maxConcurrent: 1,
    dynamic: false,
  },
  codex: {
    provider: 'codex',
    defaultMaxConcurrent: 1,
    minConcurrent: 1,
    maxConcurrent: 1,
    dynamic: false,
  },
  gemini: {
    provider: 'gemini',
    defaultMaxConcurrent: 4,
    minConcurrent: 1,
    maxConcurrent: 16,
    dynamic: true,
  },
  deepseek: {
    provider: 'deepseek',
    defaultMaxConcurrent: 4,
    minConcurrent: 1,
    maxConcurrent: 16,
    dynamic: true,
  },
  local: {
    provider: 'local',
    defaultMaxConcurrent: 4,
    minConcurrent: 1,
    maxConcurrent: 16,
    dynamic: true,
  },
};

export class OrchestrationAuthorityCoordinator {
  private authorityLeases: Map<string, { authority: OrchestrationAuthority; epoch: number; ownerId: string; acquiredAt: string }> = new Map();

  public acquireAuthority(
    runId: string,
    authority: OrchestrationAuthority,
    ownerId: string
  ): boolean {
    const existing = this.authorityLeases.get(runId);
    
    // If no existing lease, acquire
    if (!existing) {
      this.authorityLeases.set(runId, {
        authority,
        epoch: 1,
        ownerId,
        acquiredAt: new Date().toISOString(),
      });
      return true;
    }

    // If same authority and same owner, allow re-acquisition (e.g., after timeout)
    if (existing.authority === authority && existing.ownerId === ownerId) {
      this.authorityLeases.set(runId, {
        ...existing,
        epoch: existing.epoch + 1,
        acquiredAt: new Date().toISOString(),
      });
      return true;
    }

    // Otherwise, reject (fencing: only one owner at a time)
    return false;
  }

  public handoffAuthority(
    runId: string,
    fromAuthority: OrchestrationAuthority,
    toAuthority: OrchestrationAuthority,
    ownerId: string
  ): boolean {
    const existing = this.authorityLeases.get(runId);
    
    // Must have an active lease
    if (!existing) {
      return false;
    }

    // Verify current authority matches and owner is authorized
    if (existing.authority !== fromAuthority || existing.ownerId !== ownerId) {
      return false;
    }

    // Transfer to new authority with incremented epoch
    this.authorityLeases.set(runId, {
      authority: toAuthority,
      epoch: existing.epoch + 1,
      ownerId,
      acquiredAt: new Date().toISOString(),
    });

    return true;
  }

  public assertAuthority(runId: string, authority: OrchestrationAuthority, epoch: number): boolean {
    const lease = this.authorityLeases.get(runId);
    
    if (!lease) {
      return false;
    }

    // Enforce single-owner fencing and epoch freshness
    return lease.authority === authority && lease.epoch === epoch;
  }

  public releaseAuthority(runId: string): boolean {
    const existing = this.authorityLeases.get(runId);
    if (!existing) {
      return false;
    }

    this.authorityLeases.delete(runId);
    return true;
  }

  public adjustGeminiConcurrency(
    current: number,
    metrics: { latencyMs: number; rateLimited: boolean }
  ): number {
    // Only adjust if dynamic policy is enabled (gemini is dynamic)
    const policy = DEFAULT_SPECIALIST_POLICIES.gemini;
    if (!policy.dynamic) {
      return current;
    }

    let next = current;

    // Multiplicative decrease on rate limiting or high latency (> 500ms)
    if (metrics.rateLimited || metrics.latencyMs > 500) {
      next = Math.floor(current / 2);
    } 
    // Additive increase when healthy (latency <= 200ms and not rate limited)
    else if (metrics.latencyMs <= 200 && !metrics.rateLimited) {
      next = current + 1;
    }

    // Clamp to [minConcurrent, maxConcurrent]
    next = Math.max(policy.minConcurrent, Math.min(policy.maxConcurrent, next));

    return next;
  }
}
