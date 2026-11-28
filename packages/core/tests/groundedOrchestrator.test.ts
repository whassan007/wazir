import { describe, expect, it } from 'vitest';
import {
  checkArchitecturalRestraint,
  collapseDuplicateReportSections,
  computeRunCounterSnapshot,
  evaluateStageWatchdog,
  filterRefutedEvidenceLines,
  isTerminalSuccessState,
  validateOrchestrationPlan,
  verifyClaimLines,
} from '../src/orchestration/groundedOrchestrator.js';

describe('groundedOrchestrator', () => {
  it('treats verified, evaluated, and learned as terminal success states', () => {
    expect(isTerminalSuccessState('verified')).toBe(true);
    expect(isTerminalSuccessState('evaluated')).toBe(true);
    expect(isTerminalSuccessState('learned')).toBe(true);
    expect(isTerminalSuccessState('running')).toBe(false);

    const snap = computeRunCounterSnapshot('run-1', [
      { id: '1', label: 'Plan', state: 'verified' },
      { id: '2', label: 'Worker', state: 'evaluated' },
      { id: '3', label: 'Learn', state: 'learned' },
    ]);
    expect(snap.terminalSuccess).toBe(3);
    expect(snap.progressPercent).toBe(100);
    expect(snap.inconsistencies).toEqual([]);
  });

  it('enforces 11-point pre-flight validation', () => {
    const blocked = validateOrchestrationPlan({
      hostOnline: true,
      modelAvailable: true,
      availableMemoryGB: 64,
      requiredMemoryGB: 16,
      estimatedTokens: 1000,
      tokenBudget: 50000,
      estimatedCostUsd: 0,
      costBudgetUsd: 5,
      localOnly: true,
      isCloudEndpoint: true,
      workspaceRoot: '/tmp/ws',
      targetPath: 'src/index.ts',
      gitBranch: 'main',
      usesWorktree: false,
      requestedCommands: ['git commit --no-verify'],
      dagNodes: [
        { id: 'a', dependsOn: ['b'] },
        { id: 'b', dependsOn: ['a'] },
      ],
      isMutatingOrHighRisk: true,
      hasIndependentVerifier: false,
    });
    expect(blocked.valid).toBe(false);
    expect(blocked.blockers.length).toBeGreaterThanOrEqual(4);
  });

  it('distinguishes batch_cli from streaming_http in watchdog and enforces output integrity', () => {
    const cli = evaluateStageWatchdog({
      transport: 'batch_cli',
      elapsedSinceStartMs: 45_000,
      elapsedSinceLastTokenMs: 45_000,
      processAlive: true,
    });
    expect(cli.status).toBe('cli_running_awaiting_result');
    expect(cli.shouldAbortAndFailover).toBe(false);

    const claims = verifyClaimLines('Checked `src/real.ts`.\nChecked `src/fake.ts`.', {
      files: new Set(['src/real.ts']),
    });
    expect(claims.verifiedLines.length).toBe(1);
    expect(claims.refutedClaims[0]?.token).toBe('src/fake.ts');

    const restraint = checkArchitecturalRestraint('Recommend adding winston for logging.', new Set(['zod']));
    expect(restraint.allowed).toBe(false);

    const collapsed = collapseDuplicateReportSections(
      '## Summary (agent: w1)\nAll unit tests passed on the local branch.\n## Summary\nAll unit tests passed on the local branch.',
    );
    expect(collapsed.match(/## Summary/g)?.length).toBe(1);
    expect(collapsed).not.toContain('agent: w1');

    const filtered = filterRefutedEvidenceLines('Line A\nRefuted src/fake.ts\nLine B', ['src/fake.ts']);
    expect(filtered.removedLines).toEqual(['Refuted src/fake.ts']);
  });
});
