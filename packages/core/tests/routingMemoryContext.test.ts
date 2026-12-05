import { describe, expect, it } from 'vitest';
import {
  computeWorkloadEffectiveness,
  createRoutingExperiment,
  evaluateRoutingExperiment,
  validateModelSwitchClaim,
  wilsonInterval,
  type DeploymentIdentity,
  type DeploymentOutcomeRecord,
} from '../src/controlCenter/deploymentEffectivenessService.js';
import { collectDarwinMemoryBreakdown } from '../../workers/src/hardwareDiscovery.js';
import { validateContextEligibility } from '../src/services/healthDiagnostics.js';

function makeIdentity(deploymentId: string): DeploymentIdentity {
  return {
    modelArchitecture: 'qwen2.5',
    modelArtifact: 'qwen2.5-32b-q4_k_m.gguf',
    modelDeploymentId: deploymentId,
    modelAlias: 'coder-large',
    runtimeInstanceId: 'rt-1',
    physicalWorkerId: 'worker-mac-1',
  };
}

describe('deploymentEffectivenessService', () => {
  it('excludes verified infra failures and blocks small-sample zero-failure model switches', () => {
    const baseId = makeIdentity('dep-base');
    const candId = makeIdentity('dep-cand');

    const smallRecords: DeploymentOutcomeRecord[] = [
      ...Array.from({ length: 5 }, () => ({
        identity: baseId,
        workloadType: 'code_edit',
        verifiedCompleted: false,
        verifiedInfraFailure: false,
        tokensUsed: 1000,
        durationMs: 2000,
        costUsd: 0.01,
      })),
      ...Array.from({ length: 5 }, () => ({
        identity: candId,
        workloadType: 'code_edit',
        verifiedCompleted: true,
        verifiedInfraFailure: false,
        tokensUsed: 900,
        durationMs: 1800,
        costUsd: 0.01,
      })),
      {
        identity: candId,
        workloadType: 'code_edit',
        verifiedCompleted: false,
        verifiedInfraFailure: true,
        tokensUsed: 0,
        durationMs: 500,
        costUsd: 0,
      },
    ];

    const baseMetrics = computeWorkloadEffectiveness(
      smallRecords.filter((r) => r.identity.modelDeploymentId === 'dep-base'),
      'code_edit'
    );
    const candMetrics = computeWorkloadEffectiveness(
      smallRecords.filter((r) => r.identity.modelDeploymentId === 'dep-cand'),
      'code_edit'
    );

    expect(candMetrics.excludedInfraFailures).toBe(1);
    expect(candMetrics.evaluatedSamples).toBe(5);
    expect(candMetrics.verifiedCompletionRate).toBe(1);

    const claim = validateModelSwitchClaim(baseMetrics, candMetrics, 10);
    expect(claim.allowed).toBe(false);
    expect(claim.reason).toContain('Insufficient samples');
  });

  it('evaluates routing experiments and supports promotion and rollback', () => {
    const baseId = makeIdentity('dep-base');
    const candId = makeIdentity('dep-cand');
    const exp = createRoutingExperiment('exp-1', 'code_edit', 'dep-base', 'dep-cand');

    const records: DeploymentOutcomeRecord[] = [
      ...Array.from({ length: 12 }, () => ({
        identity: baseId,
        workloadType: 'code_edit',
        verifiedCompleted: true,
        verifiedInfraFailure: false,
        tokensUsed: 1000,
        durationMs: 2000,
        costUsd: 0.01,
      })),
      ...Array.from({ length: 12 }, () => ({
        identity: candId,
        workloadType: 'code_edit',
        verifiedCompleted: false,
        verifiedInfraFailure: false,
        tokensUsed: 1000,
        durationMs: 2000,
        costUsd: 0.01,
      })),
    ];

    const evaluation = evaluateRoutingExperiment(exp, records, 10);
    expect(evaluation.decision).toBe('rollback_to_baseline');
    expect(exp.status).toBe('rolled_back');

    const ci = wilsonInterval(10, 10);
    expect(ci.upper).toBeLessThanOrEqual(1);
    expect(ci.lower).toBeGreaterThan(0.6);
  });
});

describe('collectDarwinMemoryBreakdown', () => {
  it('parses vm_stat, sysctl hw.memsize, sysctl vm.swapusage, and memory_pressure -Q', () => {
    const mockExec = (cmd: string): string => {
      if (cmd.includes('hw.memsize')) return '68719476736\n';
      if (cmd.includes('vm_stat')) {
        return [
          'Mach Virtual Memory Statistics: (page size of 16384 bytes)',
          'Pages free:                               1000.',
          'Pages active:                             2000.',
          'Pages inactive:                           3000.',
          'Pages speculative:                         500.',
          'Pages wired down:                         4000.',
          'Pages purgeable:                           250.',
          'Pages occupied by compressor:             1500.',
        ].join('\n');
      }
      if (cmd.includes('vm.swapusage')) {
        return 'vm.swapusage: total = 2048.00M  used = 512.00M  free = 1536.00M  (encrypted)';
      }
      if (cmd.includes('memory_pressure')) {
        return 'System-wide memory free percentage: 18%';
      }
      return '';
    };

    const breakdown = collectDarwinMemoryBreakdown(mockExec);
    expect(breakdown.physicalMemoryBytes).toBe(68719476736);
    expect(breakdown.freePagesBytes).toBe(1000 * 16384);
    expect(breakdown.inactivePagesBytes).toBe(3000 * 16384);
    expect(breakdown.swapUsedBytes).toBe(512 * 1024 * 1024);
    expect(breakdown.memoryPressureFreePercent).toBe(18);
    expect(breakdown.memoryPressureLevel).toBe('HIGH');
    expect(breakdown.effectiveAvailableBytes).toBe((1000 + 3000 + 500 + 250) * 16384);
  });
});

describe('validateContextEligibility', () => {
  it('blocks 16K work on 4096-allocated deployments', () => {
    const res = validateContextEligibility(16384, {
      modelId: 'llama-3.1-8b',
      contextLimit: 4096,
      contextProfile: {
        advertisedCapacityTokens: 131072,
        configuredRuntimeCapacityTokens: 4096,
        allocatedContextTokens: 4096,
        schedulerEligibleContextTokens: 4096,
      },
    });
    expect(res.eligible).toBe(false);
    expect(res.eligibleTokens).toBe(4096);
    expect(res.reason).toContain('16384');
  });
});
