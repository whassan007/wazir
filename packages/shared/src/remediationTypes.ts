export const REMEDIATION_STATES = [
  'detected',
  'diagnosing',
  'diagnosed',
  'proposed',
  'preparing',
  'preflight_blocked',
  'ready_for_approval',
  'approved',
  'queued',
  'executing',
  'execution_failed',
  'applied_unverified',
  'verifying',
  'verification_failed',
  'verified',
  'monitoring',
  'resolved',
  'rejected',
  'rolling_back',
  'rolled_back',
] as const;

export type RemediationState = (typeof REMEDIATION_STATES)[number];

export const VALID_REMEDIATION_TRANSITIONS: Record<RemediationState, readonly RemediationState[]> = {
  detected: ['diagnosing', 'proposed', 'rejected'],
  diagnosing: ['diagnosed', 'proposed', 'rejected'],
  diagnosed: ['proposed', 'preparing', 'rejected'],
  proposed: ['preparing', 'ready_for_approval', 'approved', 'rejected'],
  preparing: ['preflight_blocked', 'ready_for_approval', 'rejected'],
  preflight_blocked: ['preparing', 'proposed', 'rejected'],
  ready_for_approval: ['approved', 'rejected', 'preparing'],
  approved: ['queued', 'executing', 'rejected'],
  queued: ['executing', 'execution_failed', 'rejected'],
  executing: ['applied_unverified', 'execution_failed', 'rolling_back'],
  execution_failed: ['preparing', 'approved', 'rolling_back', 'rejected'],
  applied_unverified: ['verifying', 'rolling_back', 'verification_failed'],
  verifying: ['verified', 'verification_failed'],
  verification_failed: ['preparing', 'rolling_back', 'rejected'],
  verified: ['monitoring', 'resolved', 'rolling_back'],
  monitoring: ['resolved', 'rolling_back', 'detected'],
  resolved: ['detected'],
  rejected: ['proposed'],
  rolling_back: ['rolled_back', 'execution_failed'],
  rolled_back: ['proposed', 'preparing'],
};

export type RepairType =
  | 'diagnostic'
  | 'configuration'
  | 'source_code'
  | 'environment'
  | 'operational'
  | 'experiment';

export type ApprovalMode =
  | 'diagnose_only'
  | 'guided_repair'
  | 'approve_and_execute'
  | 'autonomous_bounded';

export type DiagnosisConfidence = 'confirmed' | 'suspected' | 'unknown';

export type MeasurementBadge =
  | 'measured_baseline'
  | 'hypothesis'
  | 'experiment_required'
  | 'measured_candidate'
  | 'independently_verified';

export type RemediationPriorityObjective =
  | 'time'
  | 'tokens'
  | 'completion'
  | 'cost'
  | 'reliability'
  | 'retries';

export type RemediationRiskLevel =
  | 'read-only-diagnostic'
  | 'low-risk-operational'
  | 'configuration-change'
  | 'source-code-change'
  | 'high-risk';

export interface ExecutableOperation {
  operationId: string;
  type: 'process' | 'ssh_process' | 'config_patch' | 'coding_task' | 'circuit_breaker' | 'attribution_recovery' | 'experiment';
  label: string;
  executable?: string;
  arguments?: string[];
  workingDirectory?: string | null;
  targetMachineId: string;
  timeoutSeconds: number;
  risk: RemediationRiskLevel;
  commandPreviewPosix?: string;
  commandPreviewPowerShell?: string;
  configPatch?: {
    targetFile: string;
    configId: string;
    before: Record<string, unknown>;
    after: Record<string, unknown>;
  };
  codingTaskSpec?: {
    projectId: string;
    workingDirectory: string | null;
    objective: string;
    targetFiles: string[];
    acceptanceCriteria: string[];
  };
}

export interface RemediationTransitionRecord {
  id: string;
  remediationId: string;
  previousState: RemediationState | null;
  newState: RemediationState;
  actor: string;
  target: string;
  configRevision?: string;
  evidence: Record<string, unknown>;
  reason?: string;
  timestamp: string;
}

export interface RemediationMeasurementComparison {
  baseline: {
    badge: MeasurementBadge;
    failureRate: number;
    failureCount: number;
    sampleCount: number;
    wastedTokens: number;
    avgDurationMs: number | null;
    capturedAt: string;
  };
  candidate?: {
    badge: MeasurementBadge;
    failureRate: number;
    sampleCount: number;
    avgDurationMs: number | null;
    capturedAt: string;
  };
  verifiedResult?: {
    badge: MeasurementBadge;
    passed: boolean;
    deltaFailureRate: number | null;
    summary: string;
    verifiedAt: string;
  };
}

export interface RemediationControlDescriptor {
  control:
    | 'inspect_evidence'
    | 'ask_ai'
    | 'diagnose'
    | 'prepare_repair'
    | 'preview_changes'
    | 'run_diagnostic'
    | 'copy_command'
    | 'copy_repair_prompt'
    | 'copy_config_patch'
    | 'approve'
    | 'reject'
    | 'approve_and_execute'
    | 'verify_repair'
    | 'compare_results'
    | 'roll_back';
  supported: boolean;
  reason?: string;
}

export interface RemediationPlan {
  remediationId: string;
  incidentId: string;
  projectId: string;
  targetMachineId: string;
  targetWorkerId: string | null;
  targetRuntimeId: string | null;
  targetModelDeploymentId: string | null;
  workPackageId: string | null;
  rootCauseClassification: string;
  diagnosisConfidence: DiagnosisConfidence;
  supportingEvidenceIds: string[];
  requiredCapabilities: string[];
  repairType: RepairType;
  title: string;
  humanExplanation: string;
  executableOperations: ExecutableOperation[];
  workingDirectory: string | null;
  environmentRequirements: Record<string, string>;
  preconditions: string[];
  requiredPermissions: string[];
  riskLevel: RemediationRiskLevel;
  approvalMode: ApprovalMode;
  approvalRequirements: string[];
  expectedSideEffects: string[];
  resourceRequirements: {
    minAvailableMemoryBytes?: number;
    minContextTokens?: number;
  };
  validationOperations: ExecutableOperation[];
  rollbackOperations: ExecutableOperation[];
  executionTimeoutSeconds: number;
  retryPolicy: { maxAttempts: number; backoffSeconds: number };
  idempotencyKey: string;
  configVersion: number;
  state: RemediationState;
  transitions: RemediationTransitionRecord[];
  preflightResult?: {
    passed: boolean;
    checkedAt: string;
    checks: Array<{ name: string; ok: boolean; detail: string }>;
    blockingReasons: string[];
  };
  executionResult?: {
    jobId: string;
    status: 'running' | 'succeeded' | 'failed' | 'cancelled';
    exitCode: number | null;
    stdout: string;
    stderr: string;
    startedAt: string;
    finishedAt?: string;
  };
  verificationResult?: {
    passed: boolean;
    verifiedAt: string;
    checks: Array<{ name: string; passed: boolean; detail: string }>;
    summary: string;
  };
  rollbackResult?: {
    rolledBack: boolean;
    rolledBackAt: string;
    detail: string;
  };
  measurementComparison: RemediationMeasurementComparison;
  supportedControls: RemediationControlDescriptor[];
  unsupportedControls: RemediationControlDescriptor[];
  createdAt: string;
  updatedAt: string;
}

export interface RemediationIncident {
  incidentId: string;
  category: string;
  title: string;
  severity: 'critical' | 'high' | 'medium';
  diagnosisConfidence: DiagnosisConfidence;
  projectId: string;
  targetMachineId: string;
  targetModelId: string;
  failureCount: number;
  shareOfFailures: number;
  historicalFailedTokens: number;
  estimatedTimeImpactMs: number;
  sampleErrors: string[];
  latestRunIds: string[];
  remediationId?: string;
  remediationState: RemediationState;
  measurementBadge: MeasurementBadge;
}

export interface IncidentEvidenceDetail {
  incidentId: string;
  category: string;
  title: string;
  diagnosisConfidence: DiagnosisConfidence;
  measuredBaseline: {
    badge: MeasurementBadge;
    failureCount: number;
    totalRunsInScope: number;
    historicalFailedTokens: number;
    measurementPeriod: string;
  };
  estimatedBenefitNote: string;
  evidenceRuns: Array<{
    runId: string;
    workPackageId?: string | null;
    attemptId?: string | null;
    projectId: string;
    machineId: string;
    modelId: string;
    status: string;
    timestamp: string;
    baseCommit?: string | null;
    command?: string | null;
    sanitizedError: string;
    artifacts?: Record<string, unknown>;
    validationEvidence?: Record<string, unknown>;
  }>;
  relatedLogErrors: Array<{
    machineId: string;
    runtime: string;
    timestamp: string;
    level: string;
    message: string;
  }>;
}
