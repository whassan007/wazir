import { describe, expect, it } from 'vitest';
import {
  buildStructuredGateFailure,
  GateContextPackager,
  preserveAcceptedWorkPackages,
} from '../src/services/gateContextPackager.js';

describe('Verification Gate Intelligence (GateContextPackager)', () => {
  it('builds StructuredGateFailure with rich diagnostic fields', () => {
    const failure = buildStructuredGateFailure({
      gateName: 'typecheck_gate',
      requiredCriterion: 'Zero tsc --noEmit errors',
      expected: 'exitCode === 0',
      observed: 'exitCode === 2 (1 error)',
      failedAssertion: 'TS2322 at src/index.ts:12:5',
      missingArtifacts: ['dist/index.js'],
      workPackageId: 'WP04',
      modelDeployment: 'gpt-5',
      attemptHistory: [{ attempt: 1, timestamp: '2026-12-04T00:00:00Z', outcome: 'failed', summary: 'TS2322' }],
      suppliedContext: ['src/index.ts'],
      previousRepairAttempts: [{ attempt: 1, strategy: 'narrow_type', outcome: 'failed' }],
    });

    expect(failure.gateName).toBe('typecheck_gate');
    expect(failure.workPackageId).toBe('WP04');
    expect(failure.missingArtifacts).toEqual(['dist/index.js']);
    expect(failure.previousRepairAttempts).toHaveLength(1);
  });

  it('builds pre-dispatch context with acceptance criteria, tests, fixtures, schema, conventions, artifacts', () => {
    const packager = new GateContextPackager();
    const ctx = packager.buildPreDispatchContext({
      workPackageId: 'WP06',
      acceptanceCriteria: ['All 9 failure categories classified'],
      relevantTests: ['tests/testFailureDiagnostics.test.ts'],
      passingFixtures: ['fixtures/vitest-pass.txt'],
      outputSchema: { type: 'object', required: ['category'] },
      conventions: ['ESM .js imports'],
      artifactRequirements: ['coverage.json'],
    });

    expect(ctx.workPackageId).toBe('WP06');
    expect(ctx.acceptanceCriteria).toEqual(['All 9 failure categories classified']);
    expect(ctx.relevantTests).toEqual(['tests/testFailureDiagnostics.test.ts']);
    expect(ctx.passingFixtures).toEqual(['fixtures/vitest-pass.txt']);
    expect(ctx.conventions).toEqual(['ESM .js imports']);
    expect(ctx.artifactRequirements).toEqual(['coverage.json']);
  });

  it('preserves accepted work packages when downstream work packages fail', () => {
    const preserved = preserveAcceptedWorkPackages([
      { id: 'WP01', status: 'accepted', artifacts: ['a.ts'] },
      { id: 'WP02', status: 'failed', artifacts: ['b.ts'] },
      { id: 'WP03', status: 'accepted', artifacts: ['c.ts'] },
    ]);

    expect(preserved.map((w) => w.id)).toEqual(['WP01', 'WP03']);
  });
});
