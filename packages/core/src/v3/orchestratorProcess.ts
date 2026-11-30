import { assertPrincipalSeparation, v3CanonicalJson, type PrincipalIdentity, type WazirPrincipal } from './principals.js';
import { verifyLeaseGrant, type LeaseContext, type LeaseGrant, type LeaseOperation } from './governanceKernel.js';
import {
  validateOrchestrationPlan,
  type PreFlightPlanInput,
  type PreFlightValidationResult,
} from '../orchestration/groundedOrchestrator.js';

export interface CallerLeaseProof {
  principalId: 'wazir-orch';
  keyId: string;
  signature: string;
}

/** IPC implementations must authenticate wazir-orch's OS peer credentials. No signing key crosses this port. */
export interface GovernanceLeasePort {
  consumeLease(grant: LeaseGrant, context: LeaseContext, callerProof?: CallerLeaseProof): boolean | Promise<boolean>;
}

export interface OrchestratorProcessOptions {
  principal: WazirPrincipal;
  principals: readonly PrincipalIdentity[];
  governance: GovernanceLeasePort;
  dispatch: (context: LeaseContext, grant: LeaseGrant) => unknown | Promise<unknown>;
  commit: (context: LeaseContext, grant: LeaseGrant) => unknown | Promise<unknown>;
  clock?: () => number;
  /** Explicit in-process test harness only. */
  enforceOsUser?: boolean;
}

/** Process-side gate; a supervisor must launch this component under the wazir-orch OS account. */
export class WazirOrchestratorProcess {
  readonly identity: PrincipalIdentity;
  #principal: WazirPrincipal;
  #governor: PrincipalIdentity;
  #options: OrchestratorProcessOptions;

  constructor(options: OrchestratorProcessOptions) {
    assertPrincipalSeparation(options.principals);
    this.#principal = options.principal;
    this.identity = options.principal.identity;
    if (this.identity.principalId !== 'wazir-orch' ||
        !options.principals.some(p => v3CanonicalJson(p) === v3CanonicalJson(this.identity))) throw new Error('Orchestrator requires wazir-orch');
    if (options.enforceOsUser !== false) options.principal.assertCurrentProcess();
    this.#governor = Object.freeze({ ...options.principals.find(p => p.principalId === 'wazir-gov')! });
    this.#options = { ...options };
  }

  validatePreFlight(input: PreFlightPlanInput): PreFlightValidationResult {
    return validateOrchestrationPlan(input);
  }

  dispatchStage(context: LeaseContext, grant: LeaseGrant): Promise<unknown> {
    return this.execute('dispatch', context, grant);
  }

  commitCheckpoint(context: LeaseContext, grant: LeaseGrant): Promise<unknown> {
    return this.execute('checkpoint', context, grant);
  }

  private async execute(operation: LeaseOperation, context: LeaseContext, grant: LeaseGrant): Promise<unknown> {
    const snapshot = structuredClone(context);
    const lease = structuredClone(grant);
    const valid = () => snapshot.operation === operation && verifyLeaseGrant(lease, this.#governor, this.identity,
      snapshot, (this.#options.clock ?? Date.now)());
    if (!valid()) throw new Error('Missing, tampered, or expired governance lease');
    // Rejection/unavailable governor propagates; handlers can never run on failure.
    const callerProof: CallerLeaseProof = {
      principalId: 'wazir-orch',
      keyId: this.identity.keyId,
      signature: this.#principal.sign(Buffer.from(`WazirConsumeLease/v3\n${lease.leaseId}\n${lease.executionId}\n${lease.fencingToken}`)),
    };
    if (await this.#options.governance.consumeLease(structuredClone(lease), structuredClone(snapshot), callerProof) !== true) {
      throw new Error('Governance denied lease consumption');
    }
    if (!valid()) throw new Error('Governance lease expired before execution');
    // Downstream durable sinks must also fence writes using grant.fencingToken.
    return operation === 'dispatch' ? this.#options.dispatch(snapshot, lease) : this.#options.commit(snapshot, lease);
  }
}
