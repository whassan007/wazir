/**
 * Core domain types for the Wazir Autonomous Qualification Engine.
 */

export type QualificationLifecycleState =
  | 'DISCOVERING'
  | 'PLANNING'
  | 'QUEUED'
  | 'RUNNING'
  | 'VERIFYING'
  | 'REPAIRING'
  | 'PAUSED'
  | 'COMPLETED'
  | 'FAILED'
  | 'BLOCKED'
  | 'CANCELLED';

export type QualificationResultClassification =
  | 'PASS'
  | 'FAIL'
  | 'PARTIAL'
  | 'BLOCKED'
  | 'NOT_IMPLEMENTED'
  | 'NOT_APPLICABLE'
  | 'SKIPPED_UNSAFE'
  | 'UNTESTED';

export type QualificationReleaseVerdict =
  | 'VERIFIED_RELEASE'
  | 'CONDITIONALLY_QUALIFIED'
  | 'FAILED_QUALIFICATION'
  | 'INCOMPLETE_QUALIFICATION';

export type QualificationProfile =
  | 'all'
  | 'quick'
  | 'standard'
  | 'exhaustive'
  | 'release'
  | 'continuous'
  | 'commands'
  | 'journeys'
  | 'faults'
  | 'acceptance'
  | 'models'
  | 'fleet'
  | 'performance'
  | 'security'
  | 'interfaces'
  | 'update'
  | 'regressions'
  | `subsystem:${string}`
  | `command:${string}`;

export type QualificationSeverity = 'P0' | 'P1' | 'P2' | 'P3';

export type QualificationSubsystem =
  | 'SHAH'
  | 'WAZIR'
  | 'HISN_Q'
  | 'FARAS'
  | 'FIL'
  | 'BAYDAQ'
  | 'MIDAN'
  | 'SHATRANJ'
  | 'NEMO'
  | 'CLI'
  | 'FLEET'
  | 'SECURITY'
  | 'UPDATE'
  | 'PERFORMANCE';

export type QualificationCategory =
  | 'command'
  | 'journey'
  | 'fault'
  | 'acceptance'
  | 'regression'
  | 'interactive'
  | 'subsystem'
  | 'model'
  | 'fleet'
  | 'security'
  | 'update'
  | 'performance';

export type QualificationVerificationMethod =
  | 'exit_code'
  | 'json_schema'
  | 'stdout_match'
  | 'stderr_match'
  | 'state_assertion'
  | 'evidence_chain'
  | 'latency_sla'
  | 'contract_check'
  | 'manual_or_probe';

export interface QualificationRetryPolicy {
  maxRetries: number;
  backoffMs: number;
  retryOnTransientOnly: boolean;
}

export interface QualificationHistoricalResult {
  runId: string;
  timestamp: string;
  classification: QualificationResultClassification;
  durationMs: number;
  gitCommit?: string;
}

export interface QualificationTestDefinition {
  id: string;
  commandOrCapability: string;
  subsystem: QualificationSubsystem;
  category: QualificationCategory;
  requiredEnvironment: string[];
  requiredPermission: 'none' | 'read' | 'write' | 'execute' | 'network' | 'admin';
  hardwareRequirements: {
    minMemoryGb?: number;
    gpuRequired?: boolean;
    arch?: string[];
  };
  modelRequirements: {
    required: boolean;
    roles?: string[];
    minContextTokens?: number;
  };
  preconditions: string[];
  input: unknown;
  expectedResult: unknown;
  verificationMethod: QualificationVerificationMethod;
  timeoutMs: number;
  retryPolicy: QualificationRetryPolicy;
  cleanupProcedure: string;
  severity: QualificationSeverity;
  dependencies: string[];
  historicalResults: QualificationHistoricalResult[];
}

export interface QualificationResourceUtilization {
  cpuPercent?: number;
  memoryMb?: number;
  diskIoMb?: number;
  tokensUsed?: number;
}

export interface QualificationEvidenceRecord {
  evidenceId: string;
  runId: string;
  testId: string;
  timestamp: string;
  command: string;
  sanitizedInput: unknown;
  sanitizedOutput: string;
  expected: unknown;
  actual: unknown;
  exitCode: number | null;
  machine: string;
  model?: string;
  runtime?: string;
  gitCommit: string;
  cliVersion: string;
  durationMs: number;
  resourceUtilization: QualificationResourceUtilization;
  errorClassification?: string;
  verificationResult: QualificationResultClassification;
  sha256: string;
  prevHash: string;
  logs: string[];
  executionIds: string[];
}

export interface QualificationSubsystemPort {
  name: QualificationSubsystem;
  checkHealth: () => Promise<{ ok: boolean; details?: string }>;
  getContractVersion?: () => Promise<string>;
}

export interface QualificationSubsystemPorts {
  SHAH: QualificationSubsystemPort;
  WAZIR: QualificationSubsystemPort;
  HISN_Q: QualificationSubsystemPort;
  FARAS: QualificationSubsystemPort;
  FIL: QualificationSubsystemPort;
  BAYDAQ: QualificationSubsystemPort;
  MIDAN: QualificationSubsystemPort;
  SHATRANJ: QualificationSubsystemPort;
  NEMO: QualificationSubsystemPort;
}

export interface QualificationOptions {
  localOnly?: boolean;
  distributed?: boolean;
  node?: string;
  model?: string;
  provider?: string;
  parallel?: number;
  timeoutMs?: number;
  budget?: number;
  severity?: QualificationSeverity;
  dryRun?: boolean;
  json?: boolean;
  verbose?: boolean;
  detail?: boolean;
  failFast?: boolean;
  continueOnError?: boolean;
  baseline?: string;
  outputDir?: string;
  maxIterations?: number;
  maxRetries?: number;
}

export interface QualificationRunState {
  runId: string;
  profile: QualificationProfile;
  state: QualificationLifecycleState;
  options: QualificationOptions;
  startedAt: string;
  updatedAt: string;
  completedAt?: string;
  plannedTestIds: string[];
  completedTestIds: string[];
  results: Record<string, QualificationResultClassification>;
  verdict?: QualificationReleaseVerdict;
  lastEvidenceHash: string;
  evidenceCount: number;
  repairIterations: number;
  pauseReason?: string;
  cancelReason?: string;
  error?: string;
}

export interface QualificationHistoryEntry {
  runId: string;
  profile: QualificationProfile;
  state: QualificationLifecycleState;
  verdict?: QualificationReleaseVerdict;
  startedAt: string;
  completedAt?: string;
  totalTests: number;
  passed: number;
  failed: number;
  blocked: number;
}
