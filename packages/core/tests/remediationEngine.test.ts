import { describe, it, expect, beforeEach } from 'vitest';
import {
  CanonicalIdentityService,
  ConfigRegistryService,
  ControlCenterStore,
  RemediationEngineService,
  RemediationValidationError,
} from '../src/controlCenter/index.js';

describe('RemediationEngineService 20-state lifecycle, execution, verification & rollback', () => {
  let store: ControlCenterStore;
  let identity: CanonicalIdentityService;
  let configRegistry: ConfigRegistryService;
  let engine: RemediationEngineService;

  beforeEach(() => {
    store = new ControlCenterStore(':memory:');
    identity = new CanonicalIdentityService(store);
    configRegistry = new ConfigRegistryService(store);

    store.upsertRun({
      id: 'run-gate-1',
      correlation_id: 'corr-1',
      project_id: 'lorecraft',
      objective: 'RPG_01_CORDOBA_MANIFEST',
      authority: 'wazir-orch',
      pattern: 'coding',
      status: 'failed',
      machine_id: 'gx10',
      model_id: 'qwen3-coder:30b',
      input_tokens: 1200,
      output_tokens: 400,
      duration_ms: 4500,
      error: 'FAILED_GATE: missing test artifact',
      created_at: '2026-12-04T00:00:00Z',
      updated_at: '2026-12-04T00:00:05Z',
    });

    engine = new RemediationEngineService({
      store,
      identity,
      configRegistry,
    });
  });

  it('lists incidents, inspects evidence, runs full lifecycle, verifies, and rolls back', async () => {
    const incidents = engine.listIncidents();
    expect(incidents.length).toBeGreaterThan(0);
    const gateInc = incidents.find((i) => i.category === 'verification_gate_failure');
    expect(gateInc).toBeDefined();

    const evidence = engine.inspectIncidentEvidence(gateInc!.incidentId);
    expect(evidence.diagnosisConfidence).toBe('confirmed');
    expect(evidence.evidenceRuns.length).toBe(1);
    expect(evidence.evidenceRuns[0]!.runId).toBe('run-gate-1');

    const plan = engine.createRepairPlan(gateInc!.incidentId);
    expect(plan.state).toBe('proposed');
    expect(plan.repairType).toBe('configuration');

    // Cannot execute before approval
    await expect(engine.executePlan(plan.remediationId)).rejects.toThrow(RemediationValidationError);

    const preflighted = engine.runPreflight(plan.remediationId);
    expect(preflighted.state).toBe('ready_for_approval');

    const approved = engine.approvePlan(plan.remediationId);
    expect(approved.state).toBe('approved');
    // Approval must never mark resolved
    expect(approved.state).not.toBe('resolved');

    const executed = await engine.executePlan(plan.remediationId);
    expect(executed.state).toBe('applied_unverified');
    expect(executed.executionResult?.status).toBe('succeeded');

    // Idempotency: re-executing applied_unverified returns existing plan without duplicate job
    const idempotent = await engine.executePlan(plan.remediationId);
    expect(idempotent.executionResult?.jobId).toBe(executed.executionResult?.jobId);

    const verified = await engine.verifyPlan(plan.remediationId);
    expect(verified.state).toBe('verified');
    expect(verified.verificationResult?.passed).toBe(true);

    const rolledBack = engine.rollbackPlan(plan.remediationId, 'operator', 'Controlled rollback test');
    expect(rolledBack.state).toBe('rolled_back');
    expect(rolledBack.rollbackResult?.rolledBack).toBe(true);
  });
});
