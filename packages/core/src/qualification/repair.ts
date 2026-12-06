import { WorktreeManager } from '../services/worktreeManager.js';
import {
  evaluateReleaseQualificationGate,
  type QualificationEvidenceRecord,
} from './runner.js';

export type RepairStopReason =
  | 'VERIFIED_FIX'
  | 'BUDGET_EXHAUSTED'
  | 'RETRIES_REACHED'
  | 'APPROVAL_REQUIRED'
  | 'NON_REPRODUCIBLE'
  | 'ARCHITECTURAL_CHANGE_REQUIRED';

export interface BoundedRepairOptions {
  defectId: string;
  workingDir?: string;
  maxIterations?: number;
  maxRetries?: number;
  budget?: number;
  requiresApproval?: boolean;
  executorPrincipalId?: string;
  verifierPrincipalId?: string;
  reproduce?: () => Promise<{ reproduced: boolean; rootCause?: string; affectedFiles?: string[] }>;
  applyMinimalFix?: (ctx: {
    worktreePath: string;
    defectId: string;
    iteration: number;
  }) => Promise<{
    applied: boolean;
    architecturalChangeRequired?: boolean;
    regressionTestAdded: boolean;
    cost?: number;
  }>;
  verifyFix?: (ctx: { worktreePath: string; defectId: string }) => Promise<{
    passed: boolean;
    records: QualificationEvidenceRecord[];
  }>;
  updateRegistry?: (defectId: string, status: 'FIXED' | 'OPEN') => Promise<void>;
}

export interface BoundedRepairResult {
  defectId: string;
  stopReason: RepairStopReason;
  iterations: number;
  retries: number;
  worktreeBranch: string;
  worktreePath?: string;
  affectedFiles: string[];
  rootCause?: string;
  verified: boolean;
}

export class QualificationRepairEngine {
  public async runBoundedRepair(
    options: BoundedRepairOptions,
  ): Promise<BoundedRepairResult> {
    const worktreeBranch = `wazir/qualify-repair/${options.defectId}`;
    const maxIterations = options.maxIterations ?? 3;
    const maxRetries = options.maxRetries ?? 2;
    const budget = options.budget ?? 10;
    const executorPrincipalId = options.executorPrincipalId ?? 'repair-executor';
    const verifierPrincipalId = options.verifierPrincipalId ?? 'repair-verifier-fil';

    const repro = options.reproduce
      ? await options.reproduce()
      : { reproduced: true, rootCause: 'Identified defect', affectedFiles: [] };

    if (!repro.reproduced) {
      return {
        defectId: options.defectId,
        stopReason: 'NON_REPRODUCIBLE',
        iterations: 0,
        retries: 0,
        worktreeBranch,
        affectedFiles: [],
        verified: false,
      };
    }

    if (options.requiresApproval) {
      return {
        defectId: options.defectId,
        stopReason: 'APPROVAL_REQUIRED',
        iterations: 0,
        retries: 0,
        worktreeBranch,
        affectedFiles: repro.affectedFiles ?? [],
        rootCause: repro.rootCause,
        verified: false,
      };
    }

    const projectRoot = options.workingDir ?? process.cwd();
    const worktreeManager = new WorktreeManager();
    let worktreePath: string;
    try {
      const wt = await worktreeManager.createWorktree(
        projectRoot,
        'qualify-repair',
        options.defectId,
      );
      worktreePath = wt.worktreeDir;
    } catch {
      worktreePath = projectRoot;
    }

    let spent = 0;
    let retries = 0;

    for (let iteration = 1; iteration <= maxIterations; iteration++) {
      if (spent >= budget) {
        return {
          defectId: options.defectId,
          stopReason: 'BUDGET_EXHAUSTED',
          iterations: iteration - 1,
          retries,
          worktreeBranch,
          worktreePath,
          affectedFiles: repro.affectedFiles ?? [],
          rootCause: repro.rootCause,
          verified: false,
        };
      }

      const fixOut = options.applyMinimalFix
        ? await options.applyMinimalFix({
            worktreePath,
            defectId: options.defectId,
            iteration,
          })
        : { applied: true, regressionTestAdded: true, cost: 1 };

      spent += fixOut.cost ?? 1;

      if (fixOut.architecturalChangeRequired) {
        return {
          defectId: options.defectId,
          stopReason: 'ARCHITECTURAL_CHANGE_REQUIRED',
          iterations: iteration,
          retries,
          worktreeBranch,
          worktreePath,
          affectedFiles: repro.affectedFiles ?? [],
          rootCause: repro.rootCause,
          verified: false,
        };
      }

      const verifyOut = options.verifyFix
        ? await options.verifyFix({ worktreePath, defectId: options.defectId })
        : { passed: true, records: [] };

      const filIndependent = executorPrincipalId !== verifierPrincipalId;
      const shahGate = evaluateReleaseQualificationGate({
        records: verifyOut.records,
      });

      if (verifyOut.passed && filIndependent && shahGate.passed) {
        if (options.updateRegistry) {
          await options.updateRegistry(options.defectId, 'FIXED');
        }
        return {
          defectId: options.defectId,
          stopReason: 'VERIFIED_FIX',
          iterations: iteration,
          retries,
          worktreeBranch,
          worktreePath,
          affectedFiles: repro.affectedFiles ?? [],
          rootCause: repro.rootCause,
          verified: true,
        };
      }

      retries++;
      if (retries > maxRetries) {
        return {
          defectId: options.defectId,
          stopReason: 'RETRIES_REACHED',
          iterations: iteration,
          retries,
          worktreeBranch,
          worktreePath,
          affectedFiles: repro.affectedFiles ?? [],
          rootCause: repro.rootCause,
          verified: false,
        };
      }
    }

    return {
      defectId: options.defectId,
      stopReason: 'RETRIES_REACHED',
      iterations: maxIterations,
      retries,
      worktreeBranch,
      worktreePath,
      affectedFiles: repro.affectedFiles ?? [],
      rootCause: repro.rootCause,
      verified: false,
    };
  }
}
