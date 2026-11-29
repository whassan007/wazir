import { createHash, randomUUID } from 'node:crypto';
import type { PolicyEngine } from '../services/policyEngine.js';
import type { PolicyActionRequest } from '../types/policy.js';
import { verifyLeaseFencing } from '../services/executionRecovery.js';
import { AccountRegistry, costUsd, pricingFor } from '../resources/accounts.js';
import { TokenBudgetManager } from '../resources/budgetManager.js';
import type { ResourceLedger } from '../resources/ledger.js';
import type { ResourceAdmissionRequest } from '../resources/types.js';
import { assertPrincipalSeparation, v3CanonicalJson, verifyPrincipalSignature, type PrincipalIdentity, type WazirPrincipal } from './principals.js';

export type LeaseOperation = 'dispatch' | 'checkpoint';
export interface LeaseContext {
  executionId: string;
  stage: string;
  operation: LeaseOperation;
  /** Exact dispatch input or checkpoint content, evaluated by PolicyEngine. */
  action: PolicyActionRequest;
}

export interface LeaseRequest extends LeaseContext {
  ttlMs: number;
  budget: Omit<ResourceAdmissionRequest, 'requestId' | 'taskId'>;
}

/** Lifetime allocation ceilings for this ledger. Zero means zero, never unlimited. */
export interface GovernanceBudgetCeilings {
  tokens: number;
  requests: number;
  costUsd: number;
}

export interface LeaseGrant {
  version: 3;
  issuer: 'wazir-gov';
  subject: 'wazir-orch';
  keyId: string;
  subjectKeyId: string;
  leaseId: string;
  executionId: string;
  stage: string;
  operation: LeaseOperation;
  actionHash: string;
  fencingToken: number;
  issuedAt: number;
  expiresAt: number;
  requestId: string;
  budget: GovernanceBudgetCeilings;
  signature: string;
}

export interface GovernanceKernelOptions {
  principal: WazirPrincipal;
  principals: readonly PrincipalIdentity[];
  policyEngine: Pick<PolicyEngine, 'authorize'>;
  budget: TokenBudgetManager;
  ceilings: GovernanceBudgetCeilings;
  /** Explicit in-process test harness only. Production defaults to OS identity enforcement. */
  enforceOsUser?: boolean;
}

const STATE_KEY = 'v3:governance';
const leaseKey = (id: string) => `v3:lease:${id}`;
interface GovernanceState { keyId: string; ceilings: GovernanceBudgetCeilings; allocated: GovernanceBudgetCeilings }
interface StoredLease { grant: LeaseGrant; consumed: boolean; revoked: boolean }
const hashAction = (action: PolicyActionRequest) => createHash('sha256').update(v3CanonicalJson(action)).digest('hex');
const leaseBytes = (body: Omit<LeaseGrant, 'signature'>) => Buffer.from(`WazirLeaseGrant/v3\n${v3CanonicalJson(body)}`);

function assertCeilings(value: GovernanceBudgetCeilings): void {
  if (!value || !Number.isSafeInteger(value.tokens) || value.tokens < 0 ||
      !Number.isSafeInteger(value.requests) || value.requests < 0 || !Number.isFinite(value.costUsd) || value.costUsd < 0) {
    throw new Error('Invalid hard budget ceilings');
  }
}

function assertContext(context: LeaseContext): void {
  if (!context.executionId || typeof context.executionId !== 'string' || !context.stage || typeof context.stage !== 'string' ||
      !['dispatch', 'checkpoint'].includes(context.operation) || !context.action || typeof context.action.tool !== 'string' ||
      !context.action.tool || !context.action.input || typeof context.action.input !== 'object' || Array.isArray(context.action.input) ||
      context.action.executionId !== context.executionId) throw new Error('Invalid lease context');
  v3CanonicalJson(context.action);
}

/** Cryptographic verification alone cannot detect revocation/replay: also call consumeLease. */
export function verifyLeaseGrant(grant: LeaseGrant, governor: PrincipalIdentity, orchestrator: PrincipalIdentity,
  context: LeaseContext, now = Date.now()): boolean {
  try {
    assertContext(context);
    assertCeilings(grant.budget);
    const { signature, ...body } = grant;
    return governor.principalId === 'wazir-gov' && orchestrator.principalId === 'wazir-orch' &&
      grant.version === 3 && grant.issuer === 'wazir-gov' && grant.subject === 'wazir-orch' &&
      grant.keyId === governor.keyId && grant.subjectKeyId === orchestrator.keyId &&
      typeof grant.leaseId === 'string' && !!grant.leaseId && typeof grant.requestId === 'string' && !!grant.requestId &&
      Number.isSafeInteger(grant.fencingToken) && grant.fencingToken > 0 &&
      Number.isSafeInteger(now) && Number.isSafeInteger(grant.issuedAt) && Number.isSafeInteger(grant.expiresAt) &&
      grant.issuedAt <= now && grant.expiresAt > now && grant.expiresAt > grant.issuedAt &&
      grant.executionId === context.executionId && grant.stage === context.stage && grant.operation === context.operation &&
      grant.actionHash === hashAction(context.action) && verifyPrincipalSignature(governor, leaseBytes(body), signature);
  } catch { return false; }
}

/**
 * Run only in wazir-gov, with its private key and owner-only ResourceLedger.
 * Admission allocates the full requested maximum permanently against lifetime ceilings;
 * expiry, revocation and crashes never refund possibly spent allocations. Provider usage
 * still reconciles through TokenBudgetManager. Dispatch adapters must enforce the granted
 * token/request maximum, since estimates cannot cap external provider billing.
 */
export class WazirGovernanceKernel {
  readonly identity: PrincipalIdentity;
  #principal: WazirPrincipal;
  #orchestrator: PrincipalIdentity;
  #policy: Pick<PolicyEngine, 'authorize'>;
  #budget: TokenBudgetManager;
  #ledger: ResourceLedger;
  #ceilings: GovernanceBudgetCeilings;

  constructor(options: GovernanceKernelOptions) {
    assertPrincipalSeparation(options.principals);
    this.#principal = options.principal;
    this.identity = options.principal.identity;
    if (this.identity.principalId !== 'wazir-gov' ||
        !options.principals.some(p => v3CanonicalJson(p) === v3CanonicalJson(this.identity))) throw new Error('Kernel requires wazir-gov');
    if (options.enforceOsUser !== false) options.principal.assertCurrentProcess();
    this.#orchestrator = Object.freeze({ ...options.principals.find(p => p.principalId === 'wazir-orch')! });
    this.#policy = options.policyEngine;
    this.#ledger = options.budget.ledger;
    // V3 always enforces admission even when the legacy caller configured advisory mode.
    this.#budget = new TokenBudgetManager(this.#ledger, new AccountRegistry(structuredClone(options.budget.accounts.list())),
      { ...structuredClone(options.budget.policy), enforce: true });
    assertCeilings(options.ceilings);
    this.#ceilings = { ...options.ceilings };
    this.#ledger.transaction(() => {
      const stored = this.#ledger.getMeta(STATE_KEY);
      if (stored) {
        const state = JSON.parse(stored) as GovernanceState;
        if (state.keyId !== this.identity.keyId || v3CanonicalJson(state.ceilings) !== v3CanonicalJson(this.#ceilings)) {
          throw new Error('Existing governance ledger has different key or hard ceilings');
        }
      } else {
        this.#ledger.setMeta(STATE_KEY, v3CanonicalJson({ keyId: this.identity.keyId, ceilings: this.#ceilings,
          allocated: { tokens: 0, requests: 0, costUsd: 0 } }));
      }
    });
  }

  async grantLease(request: LeaseRequest): Promise<LeaseGrant> {
    // Snapshot before awaiting human/policy decisions to prevent input substitution.
    v3CanonicalJson(request);
    const req = structuredClone(request);
    assertContext(req);
    if (!Number.isSafeInteger(req.ttlMs) || req.ttlMs <= 0 || req.ttlMs > this.#budget.policy.leaseMs) {
      throw new Error('Invalid lease TTL');
    }
    const input = req.budget.estimatedInputTokens;
    const output = req.budget.estimatedOutputTokens;
    const requests = req.budget.requests ?? 1;
    if (![input, output, input + output, requests].every(Number.isSafeInteger) || input < 0 || output < 0 || requests <= 0) {
      throw new Error('Invalid lease budget');
    }
    const account = this.#budget.accounts.get(req.budget.accountId);
    if (!account) throw new Error('Unknown budget account');
    const pricing = pricingFor(account, req.budget.modelId);
    if (account.kind === 'api' && (!pricing || ![pricing.inputPerMTok, pricing.outputPerMTok].every(n => Number.isFinite(n) && n >= 0))) {
      throw new Error('Hard cost ceiling requires known nonnegative API pricing');
    }
    const allocation = { tokens: input + output, requests, costUsd: costUsd(pricing, input, output) };
    assertCeilings(allocation);
    const decision = await this.#policy.authorize(structuredClone(req.action));
    if (decision.decision !== 'allow') {
      this.#ledger.appendEvent('v3_lease_denied', {}, { executionId: req.executionId, decision });
      throw new Error(`Governance policy denied lease: ${decision.rule}`);
    }
    const requestId = randomUUID();
    const admitted = this.#budget.admit({ ...req.budget, requestId, taskId: req.executionId });
    if (admitted.outcome !== 'admitted') throw new Error(`Governance budget denied lease: ${admitted.reasons.join('; ')}`);
    try {
      return this.#ledger.transaction(() => {
        const state = JSON.parse(this.#ledger.getMeta(STATE_KEY)!) as GovernanceState;
        assertCeilings(state.allocated);
        const allocated = { tokens: state.allocated.tokens + allocation.tokens,
          requests: state.allocated.requests + allocation.requests, costUsd: state.allocated.costUsd + allocation.costUsd };
        assertCeilings(allocated);
        if (Object.keys(allocated).some(k => allocated[k as keyof GovernanceBudgetCeilings] > this.#ceilings[k as keyof GovernanceBudgetCeilings])) {
          throw new Error('Hard budget ceiling exceeded');
        }
        const previous = this.#ledger.getMeta(leaseKey(req.executionId));
        const epoch = previous ? (JSON.parse(previous) as StoredLease).grant.fencingToken + 1 : 1;
        const now = this.#ledger.now();
        if (!Number.isSafeInteger(epoch) || !Number.isSafeInteger(now) || !Number.isSafeInteger(now + req.ttlMs)) throw new Error('Invalid lease clock or epoch');
        const body: Omit<LeaseGrant, 'signature'> = { version: 3, issuer: 'wazir-gov', subject: 'wazir-orch',
          keyId: this.identity.keyId, subjectKeyId: this.#orchestrator.keyId, leaseId: randomUUID(),
          executionId: req.executionId, stage: req.stage, operation: req.operation, actionHash: hashAction(req.action),
          fencingToken: epoch, issuedAt: now, expiresAt: now + req.ttlMs, requestId, budget: allocation };
        const grant: LeaseGrant = { ...body, signature: this.#principal.sign(leaseBytes(body)) };
        this.#ledger.setMeta(STATE_KEY, v3CanonicalJson({ ...state, allocated }));
        this.#ledger.setMeta(leaseKey(req.executionId), v3CanonicalJson({ grant, consumed: false, revoked: false }));
        this.#ledger.appendEvent('v3_lease_granted', { requestId }, { grant });
        return grant;
      });
    } catch (error) {
      this.#ledger.release(requestId, 'Governance grant was not issued');
      throw error;
    }
  }

  /** Verify current fencing state and atomically consume a grant before any side effect. */
  consumeLease(grant: LeaseGrant, context: LeaseContext): true {
    return this.#ledger.transaction(() => {
      if (!verifyLeaseGrant(grant, this.identity, this.#orchestrator, context, this.#ledger.now())) throw new Error('Invalid or expired governance lease');
      const raw = this.#ledger.getMeta(leaseKey(context.executionId));
      if (!raw) throw new Error('Missing governance lease');
      const stored = JSON.parse(raw) as StoredLease;
      const current = stored.grant;
      const fenced = verifyLeaseFencing({ executionId: current.executionId, leaseId: current.leaseId,
        workerId: current.subject, epoch: current.fencingToken, released: stored.revoked || stored.consumed,
        expiresAt: new Date(current.expiresAt) },
      { workerId: grant.subject, epoch: grant.fencingToken, leaseId: grant.leaseId, now: new Date(this.#ledger.now()) });
      const reservation = this.#ledger.getReservation(grant.requestId);
      if (!fenced.allowed || v3CanonicalJson(current) !== v3CanonicalJson(grant) ||
          reservation?.status !== 'active' || reservation.leaseExpiresAt <= this.#ledger.now()) throw new Error('Lease fenced, consumed, or budget reservation inactive');
      this.#ledger.setMeta(leaseKey(context.executionId), v3CanonicalJson({ ...stored, consumed: true }));
      this.#ledger.appendEvent('v3_lease_consumed', { requestId: grant.requestId }, { leaseId: grant.leaseId, operation: grant.operation });
      return true as const;
    });
  }

  revokeLease(executionId: string): void {
    this.#ledger.transaction(() => {
      const raw = this.#ledger.getMeta(leaseKey(executionId));
      if (!raw) return;
      const stored = JSON.parse(raw) as StoredLease;
      this.#ledger.setMeta(leaseKey(executionId), v3CanonicalJson({ ...stored, revoked: true }));
      this.#ledger.appendEvent('v3_lease_revoked', { requestId: stored.grant.requestId }, { executionId });
    });
  }
}
