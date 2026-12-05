export interface AttemptRecord {
  attempt: number;
  timestamp: string;
  outcome: 'passed' | 'failed' | 'blocked';
  summary: string;
}

export interface PreviousRepairAttempt {
  attempt: number;
  strategy: string;
  outcome: 'repaired' | 'failed' | 'rejected_unsafe';
  notes?: string;
}

export interface StructuredGateFailure {
  gateName: string;
  requiredCriterion: string;
  expected: string;
  observed: string;
  failedAssertion?: string;
  missingArtifacts: string[];
  workPackageId: string;
  modelDeployment: string;
  attemptHistory: AttemptRecord[];
  suppliedContext: string[];
  previousRepairAttempts: PreviousRepairAttempt[];
}

export interface StructuredGateFailureInput {
  gateName: string;
  requiredCriterion: string;
  expected: string;
  observed: string;
  failedAssertion?: string;
  missingArtifacts?: string[];
  workPackageId: string;
  modelDeployment: string;
  attemptHistory?: AttemptRecord[];
  suppliedContext?: string[];
  previousRepairAttempts?: PreviousRepairAttempt[];
}

/**
 * Builds a rich StructuredGateFailure replacing generic `acceptance_failed` / `FAILED_GATE` strings.
 */
export function buildStructuredGateFailure(input: StructuredGateFailureInput): StructuredGateFailure {
  if (!input.gateName.trim()) {
    throw new Error('StructuredGateFailure requires a non-empty gateName');
  }
  if (!input.requiredCriterion.trim()) {
    throw new Error('StructuredGateFailure requires a non-empty requiredCriterion');
  }
  return {
    gateName: input.gateName,
    requiredCriterion: input.requiredCriterion,
    expected: input.expected,
    observed: input.observed,
    failedAssertion: input.failedAssertion,
    missingArtifacts: input.missingArtifacts ?? [],
    workPackageId: input.workPackageId,
    modelDeployment: input.modelDeployment,
    attemptHistory: input.attemptHistory ?? [],
    suppliedContext: input.suppliedContext ?? [],
    previousRepairAttempts: input.previousRepairAttempts ?? [],
  };
}

export interface PreDispatchContextInput {
  workPackageId: string;
  acceptanceCriteria: string[];
  relevantTests: string[];
  passingFixtures: string[];
  outputSchema: Record<string, unknown>;
  conventions: string[];
  artifactRequirements: string[];
}

export interface PreDispatchContext {
  workPackageId: string;
  acceptanceCriteria: string[];
  relevantTests: string[];
  passingFixtures: string[];
  outputSchema: Record<string, unknown>;
  conventions: string[];
  artifactRequirements: string[];
}

export interface WorkPackageState {
  id: string;
  status: 'accepted' | 'failed' | 'pending' | 'in_progress';
  artifacts: string[];
}

export class GateContextPackager {
  /**
   * Builds pre-dispatch context injecting explicit acceptance criteria, relevant tests,
   * passing fixtures, output schema, conventions, and artifact requirements.
   */
  buildPreDispatchContext(input: PreDispatchContextInput): PreDispatchContext {
    return {
      workPackageId: input.workPackageId,
      acceptanceCriteria: [...input.acceptanceCriteria],
      relevantTests: [...input.relevantTests],
      passingFixtures: [...input.passingFixtures],
      outputSchema: { ...input.outputSchema },
      conventions: [...input.conventions],
      artifactRequirements: [...input.artifactRequirements],
    };
  }
}

/**
 * Preserves already-accepted work packages when downstream work packages fail,
 * returning only the accepted work packages untouched.
 */
export function preserveAcceptedWorkPackages(
  workPackages: WorkPackageState[],
): WorkPackageState[] {
  return workPackages
    .filter((wp) => wp.status === 'accepted')
    .map((wp) => ({ ...wp, artifacts: [...wp.artifacts] }));
}
