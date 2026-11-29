import { createHash, randomUUID } from 'node:crypto';
import type { PolicyEngine } from '../services/policyEngine.js';
import type { PolicyActionRequest } from '../types/policy.js';
import { verifyLeaseFencing } from '../services/executionRecovery.js';
import { AccountRegistry, costUsd, pricingFor } from '../resources/accounts.js';
import { TokenBudgetManager } from '../resources/budgetManager.js';
import type { ResourceLedger } from '../resources/ledger.js';
import type { ResourceAdmissionRequest } from '../resources/types.js';
import { verifyVerifierStatement, type DSSEEnvelope, type RekorLogClient, type RekorOnlineBundle } from './attestation.js';
import { assertPrincipalSeparation, v3CanonicalJson, verifyOperatorBearerToken, verifyPrincipalSignature, type PrincipalIdentity, type WazirPrincipal } from './principals.js';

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
  accountId: string;
  modelId: string;
  fencingToken: number;
  issuedAt: number;
  expiresAt: number;
  requestId: string;
  budget: GovernanceBudgetCeilings;
  signature: string;
}

export interface StagePolicySpec {
  operations: readonly LeaseOperation[];
  allowedTools: readonly string[];
}

export const DEFAULT_STAGE_POLICIES: Record<string, StagePolicySpec> = {
  plan: { operations: ['dispatch', 'checkpoint'], allowedTools: ['shell', 'read', 'search'] },
  implement: { operations: ['dispatch', 'checkpoint'], allowedTools: ['shell', 'acp_harness', 'edit', 'write', 'read'] },
  review: { operations: ['dispatch', 'checkpoint'], allowedTools: ['shell', 'read', 'search'] },
  test: { operations: ['dispatch', 'checkpoint'], allowedTools: ['shell', 'read'] },
  verified: { operations: ['checkpoint'], allowedTools: ['shell', 'verifier'] },
  checkpoint: { operations: ['checkpoint'], allowedTools: ['shell', 'git'] },
};

export interface ProjectRubricCheck {
  name: string;
  command: string;
  args?: readonly string[];
  timeoutMs?: number;
}

export interface ProjectRubricSweTestCase {
  name: string;
  passed?: boolean;
  command?: string;
  args?: readonly string[];
  timeoutMs?: number;
}

export interface ProjectRubric {
  projectId: string;
  rubricVersion: string;
  repoPath: string;
  checks: readonly ProjectRubricCheck[];
  swebench: {
    FAIL_TO_PASS: readonly ProjectRubricSweTestCase[];
    PASS_TO_PASS: readonly ProjectRubricSweTestCase[];
  };
  harnessSandboxed?: boolean;
  blockingViolations?: readonly string[];
}

export interface SignedProjectRubric {
  rubric: ProjectRubric;
  ticketId: string;
  governorKeyId: string;
  signature: string;
}

export interface VerdictAttestationRecordRequest {
  executionId: string;
  projectId?: string;
  commitSHA: string;
  rubricVersion: string;
  finalVerdict: 'failed' | 'warn' | 'passed';
  verifierKeyId: string;
  envelope: DSSEEnvelope;
  rekorBundle: RekorOnlineBundle;
}

export interface GovernanceKernelOptions {
  principal: WazirPrincipal;
  principals: readonly PrincipalIdentity[];
  policyEngine: Pick<PolicyEngine, 'authorize'>;
  budget: TokenBudgetManager;
  ceilings: GovernanceBudgetCeilings;
  /** Kernel-owned project root passed to PolicyEngine; caller-supplied projectRoot is rejected. */
  projectRoot?: string;
  /** Optional custom trusted stage-to-tool matrix. */
  stagePolicies?: Record<string, StagePolicySpec>;
  /** When true, consumeLease requires a valid wazir-orch caller signature. */
  requireCallerProof?: boolean;
  /** Optional Rekor client used to verify inclusion proofs in recordVerdictAttestation. */
  rekorClient?: Pick<RekorLogClient, 'verifyInclusion'>;
  /** Initial kernel-owned versioned rubrics seeded per projectId. */
  initialRubrics?: readonly ProjectRubric[];
  /** Operator token required to authorize rubric change-control updates. */
  operatorToken?: string;
  /** Explicit in-process test harness only. Production defaults to OS identity enforcement. */
  enforceOsUser?: boolean;
}

const STATE_KEY = 'v3:governance';
const leaseKey = (id: string) => `v3:lease:${id}`;
const rubricKey = (projectId: string) => `v3:rubric:${projectId}`;
interface GovernanceState { keyId: string; ceilings: GovernanceBudgetCeilings; allocated: GovernanceBudgetCeilings }
interface SignedGovernanceState { state: GovernanceState; signature: string }
interface StoredLease { grant: LeaseGrant; consumed: boolean; revoked: boolean }
interface SignedStoredLease { lease: StoredLease; signature: string }
const hashAction = (action: PolicyActionRequest) => createHash('sha256').update(v3CanonicalJson(action)).digest('hex');
const leaseBytes = (body: Omit<LeaseGrant, 'signature'>) => Buffer.from(`WazirLeaseGrant/v3\n${v3CanonicalJson(body)}`);
const stateBytes = (state: GovernanceState) => Buffer.from(`WazirGovernanceState/v3\n${v3CanonicalJson(state)}`);
const storedLeaseBytes = (lease: StoredLease) => Buffer.from(`WazirStoredLease/v3\n${v3CanonicalJson(lease)}`);
const consumeBytes = (grant: LeaseGrant) => Buffer.from(`WazirConsumeLease/v3\n${grant.leaseId}\n${grant.executionId}\n${grant.fencingToken}`);
const rubricChangeControlBytes = (ticketId: string, rubric: ProjectRubric) =>
  Buffer.from(`WazirRubricChangeControl/v3\n${ticketId}\n${v3CanonicalJson(rubric)}`);

export function signRubricChangeControl(principal: WazirPrincipal, ticketId: string, rubric: ProjectRubric): string {
  if (principal.identity.principalId !== 'wazir-gov') {
    throw new Error('Only wazir-gov can sign rubric change-control updates');
  }
  return principal.sign(rubricChangeControlBytes(ticketId, rubric));
}

export function verifySignedProjectRubric(signed: SignedProjectRubric, governor: PrincipalIdentity): ProjectRubric {
  if (!signed?.rubric || !signed.ticketId || signed.governorKeyId !== governor.keyId ||
      !verifyPrincipalSignature(governor, rubricChangeControlBytes(signed.ticketId, signed.rubric), signed.signature)) {
    throw new Error('Invalid or tampered signed project rubric');
  }
  return structuredClone(signed.rubric);
}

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
  if ('projectRoot' in context.action || 'effectiveIsolation' in context.action || 'parentExecutionId' in context.action) {
    throw new Error('Caller cannot supply kernel policy scope fields');
  }
  v3CanonicalJson(context.action);
}

/** Cryptographic verification alone cannot detect revocation/replay: also call consumeLease. */
export function verifyLeaseGrant(grant: LeaseGrant, governor: PrincipalIdentity, orchestrator: PrincipalIdentity,
  context: LeaseContext, now = Date.now()): boolean {
  try {
    assertContext(context);
    assertCeilings(grant.budget);
    const { signature, ...body } = grant;
    const budgetContext = 'budget' in context && context.budget && typeof context.budget === 'object'
      ? (context.budget as { accountId?: unknown; modelId?: unknown })
      : undefined;
    return governor.principalId === 'wazir-gov' && orchestrator.principalId === 'wazir-orch' &&
      grant.version === 3 && grant.issuer === 'wazir-gov' && grant.subject === 'wazir-orch' &&
      grant.keyId === governor.keyId && grant.subjectKeyId === orchestrator.keyId &&
      typeof grant.leaseId === 'string' && !!grant.leaseId && typeof grant.requestId === 'string' && !!grant.requestId &&
      typeof grant.accountId === 'string' && !!grant.accountId && typeof grant.modelId === 'string' && !!grant.modelId &&
      (!budgetContext?.accountId || grant.accountId === budgetContext.accountId) &&
      (!budgetContext?.modelId || grant.modelId === budgetContext.modelId) &&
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
  #verifier: PrincipalIdentity;
  #policy: Pick<PolicyEngine, 'authorize'>;
  #budget: TokenBudgetManager;
  #ledger: ResourceLedger;
  #ceilings: GovernanceBudgetCeilings;
  #projectRoot?: string;
  #stagePolicies: Record<string, StagePolicySpec>;
  #requireCallerProof: boolean;
  #rekorClient?: Pick<RekorLogClient, 'verifyInclusion'>;
  #operatorToken?: string;

  constructor(options: GovernanceKernelOptions) {
    assertPrincipalSeparation(options.principals);
    this.#principal = options.principal;
    this.identity = options.principal.identity;
    if (this.identity.principalId !== 'wazir-gov' ||
        !options.principals.some(p => v3CanonicalJson(p) === v3CanonicalJson(this.identity))) throw new Error('Kernel requires wazir-gov');
    if (options.enforceOsUser !== false) options.principal.assertCurrentProcess();
    this.#orchestrator = Object.freeze({ ...options.principals.find(p => p.principalId === 'wazir-orch')! });
    this.#verifier = Object.freeze({ ...options.principals.find(p => p.principalId === 'wazir-ver')! });
    this.#policy = options.policyEngine;
    this.#ledger = options.budget.ledger;
    // V3 always enforces admission even when the legacy caller configured advisory mode.
    this.#budget = new TokenBudgetManager(this.#ledger, new AccountRegistry(structuredClone(options.budget.accounts.list())),
      { ...structuredClone(options.budget.policy), enforce: true });
    assertCeilings(options.ceilings);
    this.#ceilings = { ...options.ceilings };
    this.#projectRoot = options.projectRoot;
    this.#stagePolicies = options.stagePolicies ?? DEFAULT_STAGE_POLICIES;
    this.#requireCallerProof = options.requireCallerProof ?? false;
    this.#rekorClient = options.rekorClient;
    this.#operatorToken = options.operatorToken;
    this.#ledger.transaction(() => {
      const stored = this.#ledger.getMeta(STATE_KEY);
      if (stored) {
        const state = this.readSignedState(stored);
        if (state.keyId !== this.identity.keyId || v3CanonicalJson(state.ceilings) !== v3CanonicalJson(this.#ceilings)) {
          throw new Error('Existing governance ledger has different key or hard ceilings');
        }
      } else {
        this.writeSignedState({ keyId: this.identity.keyId, ceilings: this.#ceilings,
          allocated: { tokens: 0, requests: 0, costUsd: 0 } });
      }
      for (const rubric of options.initialRubrics ?? []) {
        if (!this.#ledger.getMeta(rubricKey(rubric.projectId))) {
          const ticketId = 'init-seed';
          const signed: SignedProjectRubric = {
            rubric: structuredClone(rubric),
            ticketId,
            governorKeyId: this.identity.keyId,
            signature: this.#principal.sign(rubricChangeControlBytes(ticketId, rubric)),
          };
          this.#ledger.setMeta(rubricKey(rubric.projectId), v3CanonicalJson(signed));
        }
      }
    });
  }

  private readSignedState(raw: string): GovernanceState {
    const parsed = JSON.parse(raw) as SignedGovernanceState;
    if (!parsed?.state || typeof parsed.signature !== 'string' ||
        !verifyPrincipalSignature(this.identity, stateBytes(parsed.state), parsed.signature)) {
      throw new Error('Tampered or unsigned governance ledger state');
    }
    return parsed.state;
  }

  private writeSignedState(state: GovernanceState): void {
    const signed: SignedGovernanceState = { state, signature: this.#principal.sign(stateBytes(state)) };
    this.#ledger.setMeta(STATE_KEY, v3CanonicalJson(signed));
  }

  private readSignedLease(raw: string): StoredLease {
    const parsed = JSON.parse(raw) as SignedStoredLease;
    if (!parsed?.lease || typeof parsed.signature !== 'string' ||
        !verifyPrincipalSignature(this.identity, storedLeaseBytes(parsed.lease), parsed.signature)) {
      throw new Error('Tampered or unsigned governance lease record');
    }
    return parsed.lease;
  }

  private writeSignedLease(executionId: string, lease: StoredLease): void {
    const signed: SignedStoredLease = { lease, signature: this.#principal.sign(storedLeaseBytes(lease)) };
    this.#ledger.setMeta(leaseKey(executionId), v3CanonicalJson(signed));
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
    const stagePolicy = this.#stagePolicies[req.stage];
    if (!stagePolicy || !stagePolicy.operations.includes(req.operation) || !stagePolicy.allowedTools.includes(req.action.tool)) {
      this.#ledger.appendEvent('v3_lease_denied', {}, { executionId: req.executionId, rule: 'v3_stage_tool_binding' });
      throw new Error(`Governance policy denied lease: tool "${req.action.tool}" not permitted for stage "${req.stage}" (${req.operation})`);
    }
    const policyRequest: PolicyActionRequest = {
      tool: req.action.tool,
      input: structuredClone(req.action.input),
      executionId: req.executionId,
      ...(this.#projectRoot ? { projectRoot: this.#projectRoot } : {}),
    };
    const decision = await this.#policy.authorize(policyRequest);
    if (decision.decision !== 'allow') {
      this.#ledger.appendEvent('v3_lease_denied', {}, { executionId: req.executionId, decision });
      throw new Error(`Governance policy denied lease: ${decision.rule}`);
    }
    const requestId = randomUUID();
    const admitted = this.#budget.admit({ ...req.budget, requestId, taskId: req.executionId });
    if (admitted.outcome !== 'admitted') throw new Error(`Governance budget denied lease: ${admitted.reasons.join('; ')}`);
    try {
      return this.#ledger.transaction(() => {
        const state = this.readSignedState(this.#ledger.getMeta(STATE_KEY)!);
        assertCeilings(state.allocated);
        const allocated = { tokens: state.allocated.tokens + allocation.tokens,
          requests: state.allocated.requests + allocation.requests, costUsd: state.allocated.costUsd + allocation.costUsd };
        assertCeilings(allocated);
        if (Object.keys(allocated).some(k => allocated[k as keyof GovernanceBudgetCeilings] > this.#ceilings[k as keyof GovernanceBudgetCeilings])) {
          throw new Error('Hard budget ceiling exceeded');
        }
        const previous = this.#ledger.getMeta(leaseKey(req.executionId));
        const epoch = previous ? this.readSignedLease(previous).grant.fencingToken + 1 : 1;
        const now = this.#ledger.now();
        if (!Number.isSafeInteger(epoch) || !Number.isSafeInteger(now) || !Number.isSafeInteger(now + req.ttlMs)) throw new Error('Invalid lease clock or epoch');
        const body: Omit<LeaseGrant, 'signature'> = { version: 3, issuer: 'wazir-gov', subject: 'wazir-orch',
          keyId: this.identity.keyId, subjectKeyId: this.#orchestrator.keyId, leaseId: randomUUID(),
          executionId: req.executionId, stage: req.stage, operation: req.operation, actionHash: hashAction(req.action),
          accountId: req.budget.accountId, modelId: req.budget.modelId,
          fencingToken: epoch, issuedAt: now, expiresAt: now + req.ttlMs, requestId, budget: allocation };
        const grant: LeaseGrant = { ...body, signature: this.#principal.sign(leaseBytes(body)) };
        this.writeSignedState({ ...state, allocated });
        this.writeSignedLease(req.executionId, { grant, consumed: false, revoked: false });
        this.#ledger.appendEvent('v3_lease_granted', { requestId }, { grant });
        return grant;
      });
    } catch (error) {
      this.#ledger.release(requestId, 'Governance grant was not issued');
      throw error;
    }
  }

  /** Verify current fencing state and atomically consume a grant before any side effect. */
  consumeLease(grant: LeaseGrant, context: LeaseContext, callerProof?: { principalId: 'wazir-orch'; keyId: string; signature: string }): true {
    if (this.#requireCallerProof && !callerProof) {
      throw new Error('Authenticated wazir-orch caller proof is required');
    }
    if (callerProof) {
      if (callerProof.principalId !== 'wazir-orch' || callerProof.keyId !== this.#orchestrator.keyId ||
          !verifyPrincipalSignature(this.#orchestrator, consumeBytes(grant), callerProof.signature)) {
        throw new Error('Invalid wazir-orch caller proof');
      }
    }
    return this.#ledger.transaction(() => {
      if (!verifyLeaseGrant(grant, this.identity, this.#orchestrator, context, this.#ledger.now())) throw new Error('Invalid or expired governance lease');
      const raw = this.#ledger.getMeta(leaseKey(context.executionId));
      if (!raw) throw new Error('Missing governance lease');
      const stored = this.readSignedLease(raw);
      const current = stored.grant;
      const fenced = verifyLeaseFencing({ executionId: current.executionId, leaseId: current.leaseId,
        workerId: current.subject, epoch: current.fencingToken, released: stored.revoked || stored.consumed,
        expiresAt: new Date(current.expiresAt) },
      { workerId: grant.subject, epoch: grant.fencingToken, leaseId: grant.leaseId, now: new Date(this.#ledger.now()) });
      const reservation = this.#ledger.getReservation(grant.requestId);
      if (!fenced.allowed || v3CanonicalJson(current) !== v3CanonicalJson(grant) ||
          reservation?.status !== 'active' || reservation.leaseExpiresAt <= this.#ledger.now()) throw new Error('Lease fenced, consumed, or budget reservation inactive');
      this.writeSignedLease(context.executionId, { ...stored, consumed: true });
      this.#ledger.appendEvent('v3_lease_consumed', { requestId: grant.requestId }, { leaseId: grant.leaseId, operation: grant.operation });
      return true as const;
    });
  }

  revokeLease(executionId: string): void {
    this.#ledger.transaction(() => {
      const raw = this.#ledger.getMeta(leaseKey(executionId));
      if (!raw) return;
      const stored = this.readSignedLease(raw);
      this.writeSignedLease(executionId, { ...stored, revoked: true });
      this.#ledger.appendEvent('v3_lease_revoked', { requestId: stored.grant.requestId }, { executionId });
    });
  }

  getProjectRubric(projectId: string, expectedVersion?: string): SignedProjectRubric {
    const raw = this.#ledger.getMeta(rubricKey(projectId));
    if (!raw) {
      throw new Error(`No kernel rubric configured for project "${projectId}"`);
    }
    const parsed = JSON.parse(raw) as SignedProjectRubric;
    const rubric = verifySignedProjectRubric(parsed, this.identity);
    if (expectedVersion && rubric.rubricVersion !== expectedVersion) {
      throw new Error(`Project "${projectId}" rubric version mismatch: expected ${expectedVersion}, got ${rubric.rubricVersion}`);
    }
    return parsed;
  }

  updateProjectRubric(
    rubric: ProjectRubric,
    changeControl: { ticketId: string; signature: string; callerSource?: string; operatorApprovalToken?: string },
  ): SignedProjectRubric {
    const hasOperatorApproval = this.#operatorToken
      ? Boolean(
          changeControl?.operatorApprovalToken &&
          verifyOperatorBearerToken({ authorization: `Bearer ${changeControl.operatorApprovalToken}` }, this.#operatorToken),
        )
      : Boolean(changeControl?.operatorApprovalToken);
    if (
      !changeControl ||
      changeControl.callerSource === 'learning' ||
      !hasOperatorApproval ||
      !changeControl.ticketId ||
      typeof changeControl.signature !== 'string' ||
      !verifyPrincipalSignature(this.identity, rubricChangeControlBytes(changeControl.ticketId, rubric), changeControl.signature)
    ) {
      this.#ledger.appendEvent('v3_rubric_update_denied', {}, {
        projectId: rubric?.projectId,
        callerSource: changeControl?.callerSource ?? 'unknown',
      });
      throw new Error('Rubric modification requires wazir-gov change-control signature and operator approval; learning and external writes are forbidden');
    }
    const signed: SignedProjectRubric = {
      rubric: structuredClone(rubric),
      ticketId: changeControl.ticketId,
      governorKeyId: this.identity.keyId,
      signature: changeControl.signature,
    };
    this.#ledger.setMeta(rubricKey(rubric.projectId), v3CanonicalJson(signed));
    this.#ledger.appendEvent('v3_rubric_updated', {}, {
      projectId: rubric.projectId,
      rubricVersion: rubric.rubricVersion,
      ticketId: changeControl.ticketId,
    });
    return signed;
  }

  /** Record a verifier-signed verdict attestation into the immutable governance ledger (I12). */
  recordVerdictAttestation(attestation: VerdictAttestationRecordRequest) {
    if (!attestation || attestation.verifierKeyId !== this.#verifier.keyId) {
      throw new Error(`Untrusted verifier keyId: ${String(attestation?.verifierKeyId)}`);
    }
    if (!/^[0-9a-f]{40}$/i.test(String(attestation.commitSHA ?? ''))) {
      throw new Error('Invalid commitSHA: requires full 40-character hexadecimal git SHA');
    }
    const statement = verifyVerifierStatement(attestation.envelope, this.#verifier);
    const predCommit = String(statement.predicate.commitSHA ?? '').toLowerCase();
    if (predCommit !== attestation.commitSHA.toLowerCase()) {
      throw new Error(`Attestation commitSHA mismatch: ${predCommit} !== ${attestation.commitSHA}`);
    }
    if (statement.predicate.rubricVersion !== attestation.rubricVersion) {
      throw new Error('Attestation rubricVersion mismatch');
    }
    if (statement.predicate.finalVerdict !== attestation.finalVerdict) {
      throw new Error('Attestation finalVerdict mismatch');
    }
    if (attestation.projectId && this.#ledger.getMeta(rubricKey(attestation.projectId))) {
      const expected = this.getProjectRubric(attestation.projectId);
      if (expected.rubric.rubricVersion !== attestation.rubricVersion) {
        throw new Error(`Rubric version ${attestation.rubricVersion} does not match kernel rubric ${expected.rubric.rubricVersion}`);
      }
    }
    if (!this.#rekorClient) {
      throw new Error('Kernel requires a RekorLogClient to verify verdict inclusion proofs');
    }
    if (!attestation.rekorBundle || attestation.rekorBundle.kind !== 'rekor') {
      throw new Error('Verdict recording requires an online Rekor inclusion bundle');
    }
    if (v3CanonicalJson(attestation.rekorBundle.envelope) !== v3CanonicalJson(attestation.envelope)) {
      throw new Error('Rekor bundle envelope does not match verdict DSSE envelope');
    }
    if (!this.#rekorClient.verifyInclusion(attestation.rekorBundle, this.#verifier)) {
      throw new Error('Invalid Rekor inclusion proof for verdict attestation');
    }
    const summary = {
      executionId: attestation.executionId,
      ...(attestation.projectId ? { projectId: attestation.projectId } : {}),
      commitSHA: attestation.commitSHA.toLowerCase(),
      rubricVersion: attestation.rubricVersion,
      finalVerdict: attestation.finalVerdict,
      verifierKeyId: attestation.verifierKeyId,
      rekorLogIndex: attestation.rekorBundle.entry.logIndex,
      dsseSignature: attestation.envelope.signatures[0]?.sig ?? '',
    };
    this.#ledger.appendEvent(
      'v3_verdict_attested',
      { taskId: attestation.executionId },
      summary,
    );
    return { kind: 'v3_verdict_attested' as const, ...summary };
  }
}
