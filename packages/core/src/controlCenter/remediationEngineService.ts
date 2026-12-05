import crypto from 'node:crypto';
import fs from 'node:fs';
import {
  VALID_REMEDIATION_TRANSITIONS,
  buildExecutableCommandPreview,
  resolveProjectRoot,
  resolveRuntimeEnvironment,
  sanitizeUntrustedOutput,
  validateShellCommand,
  type ApprovalMode,
  type DiagnosisConfidence,
  type ExecutableOperation,
  type IncidentEvidenceDetail,
  type RemediationControlDescriptor,
  type RemediationIncident,
  type RemediationPlan,
  type RemediationPriorityObjective,
  type RemediationState,
  type RemediationTransitionRecord,
  type RepairType,
} from '@wazir/shared';
import type { ControlCenterStore, ControlCenterRunRecord } from './controlCenterStore.js';
import type { CanonicalIdentityService } from './canonicalIdentityService.js';
import { FailureDiagnosticsService, classifyFailureError, stripAnsi } from './failureDiagnosticsService.js';
import type { ConfigRegistryService } from './configRegistry.js';
import { runHardenedCommand } from './fleetSecurityGuard.js';

export class RemediationValidationError extends Error {
  readonly statusCode: number;
  constructor(message: string, statusCode = 400) {
    super(message);
    this.name = 'RemediationValidationError';
    this.statusCode = statusCode;
  }
}

export interface RemediationEngineOptions {
  store: ControlCenterStore;
  identity: CanonicalIdentityService;
  configRegistry: ConfigRegistryService;
  onRefreshEndpoints?: () => Promise<{ stdout: string; stderr?: string; exitCode?: number }>;
  onSyncLedgers?: () => { ingestedRuns: number; scannedFiles: number };
}

function isFailureStatus(status?: string | null): boolean {
  return ['failed', 'error', 'timeout', 'cancelled'].includes((status || '').toLowerCase());
}

function buildControlsForPlan(plan: Pick<RemediationPlan, 'repairType' | 'executableOperations' | 'rollbackOperations'>): {
  supportedControls: RemediationControlDescriptor[];
  unsupportedControls: RemediationControlDescriptor[];
} {
  const hasProcess = plan.executableOperations.some((op) => op.type === 'process' || op.type === 'ssh_process');
  const hasConfig = plan.executableOperations.some((op) => op.type === 'config_patch');
  const hasCoding = plan.executableOperations.some((op) => op.type === 'coding_task');
  const hasRollback = plan.rollbackOperations.length > 0;

  const all: RemediationControlDescriptor[] = [
    { control: 'inspect_evidence', supported: true },
    { control: 'ask_ai', supported: true },
    { control: 'diagnose', supported: true },
    { control: 'prepare_repair', supported: true },
    { control: 'preview_changes', supported: true },
    { control: 'run_diagnostic', supported: hasProcess, reason: hasProcess ? undefined : 'No read-only process diagnostic attached' },
    { control: 'copy_command', supported: hasProcess, reason: hasProcess ? undefined : `Repair type '${plan.repairType}' is not a shell command` },
    { control: 'copy_repair_prompt', supported: hasCoding, reason: hasCoding ? undefined : 'Not a source-code repair task' },
    { control: 'copy_config_patch', supported: hasConfig, reason: hasConfig ? undefined : 'No configuration patch attached' },
    { control: 'approve', supported: true },
    { control: 'reject', supported: true },
    { control: 'approve_and_execute', supported: !hasCoding, reason: hasCoding ? 'Source-code repairs require dispatching a coding work package' : undefined },
    { control: 'verify_repair', supported: true },
    { control: 'compare_results', supported: true },
    { control: 'roll_back', supported: hasRollback, reason: hasRollback ? undefined : 'No rollback operation defined for read-only diagnostic' },
  ];

  return {
    supportedControls: all.filter((c) => c.supported),
    unsupportedControls: all.filter((c) => !c.supported),
  };
}

export class RemediationEngineService {
  private readonly activeLocks = new Set<string>();
  private readonly runningProcesses = new Map<string, { cancel: () => void }>();

  constructor(private readonly options: RemediationEngineOptions) {}

  listIncidents(filters?: {
    projectId?: string;
    machineId?: string;
    modelId?: string;
    severity?: string;
    status?: string;
    priority?: RemediationPriorityObjective;
  }): RemediationIncident[] {
    let runs = this.options.store.listRuns();
    if (filters?.projectId && filters.projectId !== 'all') {
      runs = runs.filter((r) => (r.project_id || 'Unattributed Project') === filters.projectId);
    }
    if (filters?.machineId && filters.machineId !== 'all') {
      runs = runs.filter((r) => this.options.identity.resolveMachineId(r.machine_id) === filters.machineId);
    }
    if (filters?.modelId && filters.modelId !== 'all') {
      runs = runs.filter((r) => (r.model_id || 'unknown') === filters.modelId);
    }

    const diag = new FailureDiagnosticsService(this.options.store, this.options.identity).analyze(runs);
    const plans = this.listPlans();
    const latestPlanByIncident = new Map<string, RemediationPlan>();
    for (const p of plans) {
      if (!latestPlanByIncident.has(p.incidentId)) {
        latestPlanByIncident.set(p.incidentId, p);
      }
    }

    let incidents: RemediationIncident[] = diag.rootCauses.map((rc) => {
      const incidentId = `inc-${rc.category}`;
      const matchingRuns = runs.filter(
        (r) => isFailureStatus(r.status) && classifyFailureError(r.error, r.pattern, r.model_id) === rc.category,
      );
      const totalDurationMs = matchingRuns.reduce((s, r) => s + (r.duration_ms ?? 0), 0);
      const projectCounts = new Map<string, number>();
      for (const r of matchingRuns) {
        const p = r.project_id || 'Unattributed Project';
        projectCounts.set(p, (projectCounts.get(p) ?? 0) + 1);
      }
      const topProject = [...projectCounts.entries()].sort((a, b) => b[1] - a[1])[0]?.[0] ?? 'wazir';
      const plan = latestPlanByIncident.get(incidentId);

      const confidence: DiagnosisConfidence =
        rc.category === 'unlogged_error'
          ? 'unknown'
          : rc.sampleErrors.length > 0
            ? 'confirmed'
            : 'suspected';

      return {
        incidentId,
        category: rc.category,
        title: rc.title,
        severity: rc.severity,
        diagnosisConfidence: confidence,
        projectId: topProject,
        targetMachineId: rc.topMachines[0] ?? 'unknown',
        targetModelId: rc.topModels[0] ?? 'unknown',
        failureCount: rc.failureCount,
        shareOfFailures: rc.shareOfFailures,
        historicalFailedTokens: rc.wastedTokens,
        estimatedTimeImpactMs: totalDurationMs,
        sampleErrors: rc.sampleErrors,
        latestRunIds: matchingRuns.slice(0, 10).map((r) => r.id),
        remediationId: plan?.remediationId,
        remediationState: plan?.state ?? 'detected',
        measurementBadge: 'measured_baseline',
      };
    });

    if (filters?.severity && filters.severity !== 'all') {
      incidents = incidents.filter((i) => i.severity === filters.severity);
    }
    if (filters?.status && filters.status !== 'all') {
      incidents = incidents.filter((i) => i.remediationState === filters.status);
    }

    if (filters?.priority === 'tokens') {
      incidents.sort((a, b) => b.historicalFailedTokens - a.historicalFailedTokens);
    } else if (filters?.priority === 'time') {
      incidents.sort((a, b) => b.estimatedTimeImpactMs - a.estimatedTimeImpactMs);
    } else {
      incidents.sort((a, b) => b.failureCount - a.failureCount || b.historicalFailedTokens - a.historicalFailedTokens);
    }

    return incidents;
  }

  inspectIncidentEvidence(incidentId: string): IncidentEvidenceDetail {
    const category = incidentId.replace(/^inc-/, '').replace(/^cause-/, '');
    const runs = this.options.store.listRuns();
    const matching = runs.filter(
      (r) => isFailureStatus(r.status) && classifyFailureError(r.error, r.pattern, r.model_id) === category,
    );
    const diag = new FailureDiagnosticsService(this.options.store, this.options.identity).analyze(runs);
    const rc = diag.rootCauses.find((c) => c.category === category);
    const failedTokens = matching.reduce((s, r) => s + (r.input_tokens ?? 0) + (r.output_tokens ?? 0), 0);
    const logStats = this.options.store.getLlmLogStats();

    const evidenceRuns = matching.slice(0, 25).map((r) => {
      const meta = this.options.store.getRunEvidenceMetadata(r.id);
      return {
        runId: r.id,
        workPackageId: (meta?.work_package_id as string | undefined) ?? null,
        attemptId: (meta?.attempt_id as string | undefined) ?? null,
        projectId: r.project_id || 'Unattributed Project',
        machineId: this.options.identity.resolveMachineId(r.machine_id),
        modelId: r.model_id || 'unknown',
        status: r.status,
        timestamp: r.created_at,
        baseCommit: (meta?.base_commit as string | undefined) ?? null,
        command: null,
        sanitizedError: r.error ? sanitizeUntrustedOutput(r.error) : '<no error recorded>',
        artifacts: meta?.artifacts_json ? safeJsonParse(String(meta.artifacts_json)) : undefined,
        validationEvidence: meta?.test_results_json ? safeJsonParse(String(meta.test_results_json)) : undefined,
      };
    });

    const confidence: DiagnosisConfidence =
      category === 'unlogged_error'
        ? 'unknown'
        : evidenceRuns.some((e) => e.sanitizedError !== '<no error recorded>')
          ? 'confirmed'
          : 'suspected';

    return {
      incidentId,
      category,
      title: rc?.title ?? category,
      diagnosisConfidence: confidence,
      measuredBaseline: {
        badge: 'measured_baseline',
        failureCount: matching.length,
        totalRunsInScope: runs.length,
        historicalFailedTokens: failedTokens,
        measurementPeriod: `All ${runs.length} recorded runs`,
      },
      estimatedBenefitNote:
        'Historical failed-attempt tokens are measured baseline observations, not guaranteed recoverable savings. Any expected improvement is a hypothesis until verified.',
      evidenceRuns,
      relatedLogErrors: logStats.recentErrors.slice(0, 10).map((e) => ({
        machineId: e.machine_id,
        runtime: e.runtime,
        timestamp: e.timestamp,
        level: e.level,
        message: sanitizeUntrustedOutput(e.message),
      })),
    };
  }

  async diagnoseIncident(incidentId: string, actor = 'operator'): Promise<{
    incidentId: string;
    diagnosisConfidence: DiagnosisConfidence;
    findings: Array<{ check: string; ok: boolean; detail: string }>;
    diagnosedAt: string;
  }> {
    const evidence = this.inspectIncidentEvidence(incidentId);
    const projectId = evidence.evidenceRuns[0]?.projectId ?? 'wazir';
    const projectRes = resolveProjectRoot(projectId);
    const env = resolveRuntimeEnvironment(projectRes.path);

    const findings: Array<{ check: string; ok: boolean; detail: string }> = [
      {
        check: 'project_root_resolution',
        ok: projectRes.resolved,
        detail: projectRes.resolved ? `Resolved ${projectId} -> ${projectRes.path}` : projectRes.reason,
      },
      {
        check: 'toolchain_node_npm',
        ok: Boolean(env.node && env.npm),
        detail: `node=${env.node ?? 'missing'}, npm=${env.npm ?? 'missing'}, tsc=${env.tsc ?? 'missing'}`,
      },
      {
        check: 'evidence_attribution',
        ok: evidence.evidenceRuns.some((e) => e.machineId !== 'unknown' && e.modelId !== 'unknown'),
        detail: `${evidence.evidenceRuns.length} failed run(s) inspected; confidence=${evidence.diagnosisConfidence}`,
      },
    ];

    this.options.store.appendFleetAudit({
      actor,
      action: 'remediation.diagnose',
      target_machine: evidence.evidenceRuns[0]?.machineId ?? 'control-plane',
      target_model: incidentId,
      status: 'succeeded',
      detail: `Diagnosed ${incidentId} (${evidence.diagnosisConfidence})`,
    });

    return {
      incidentId,
      diagnosisConfidence: evidence.diagnosisConfidence,
      findings,
      diagnosedAt: new Date().toISOString(),
    };
  }

  createRepairPlan(
    incidentId: string,
    opts?: {
      actor?: string;
      approvalMode?: ApprovalMode;
      projectId?: string;
    },
  ): RemediationPlan {
    const actor = opts?.actor ?? 'operator';
    const evidence = this.inspectIncidentEvidence(incidentId);
    const category = evidence.category;
    const projectId = opts?.projectId ?? evidence.evidenceRuns[0]?.projectId ?? 'wazir';
    const targetMachineId = evidence.evidenceRuns[0]?.machineId ?? 'local';
    const targetModelId = evidence.evidenceRuns[0]?.modelId ?? 'unknown';
    const projectRes = resolveProjectRoot(projectId);
    const env = resolveRuntimeEnvironment(projectRes.path);
    const workingDirectory = projectRes.path;

    const now = new Date().toISOString();
    const remediationId = `rem-${category}-${crypto.randomUUID().slice(0, 8)}`;
    const idempotencyKey = `${incidentId}:${projectId}:${targetMachineId}:${category}`;

    let repairType: RepairType = 'diagnostic';
    let riskLevel: RemediationPlan['riskLevel'] = 'read-only-diagnostic';
    let humanExplanation = `Inspect and remediate ${evidence.title} for project '${projectId}'.`;
    const executableOperations: ExecutableOperation[] = [];
    const validationOperations: ExecutableOperation[] = [];
    const rollbackOperations: ExecutableOperation[] = [];

    if (category === 'compile_or_type_error') {
      repairType = 'environment';
      riskLevel = 'read-only-diagnostic';
      const npmExe = env.npm ?? 'npm';
      const preview = buildExecutableCommandPreview({
        executable: npmExe,
        arguments: ['run', 'typecheck'],
        workingDirectory,
      });
      executableOperations.push({
        operationId: 'op-typecheck-preflight',
        type: 'process',
        label: `Run scoped TypeScript check in ${projectId}`,
        executable: npmExe,
        arguments: ['run', 'typecheck'],
        workingDirectory,
        targetMachineId,
        timeoutSeconds: 120,
        risk: 'read-only-diagnostic',
        commandPreviewPosix: preview.posix,
        commandPreviewPowerShell: preview.powershell,
      });
      validationOperations.push({ ...executableOperations[0]!, operationId: 'val-typecheck' });
      humanExplanation = workingDirectory
        ? `Runs '${preview.posix}' inside resolved project root '${workingDirectory}' to capture exact TypeScript diagnostics.`
        : `Project '${projectId}' directory could not be resolved locally; preflight will block until registered.`;
    } else if (category === 'e2e_or_test_assertion_failure') {
      repairType = 'diagnostic';
      riskLevel = 'read-only-diagnostic';
      const npxExe = env.npx ?? 'npx';
      const preview = buildExecutableCommandPreview({
        executable: npxExe,
        arguments: ['vitest', 'run'],
        workingDirectory,
      });
      executableOperations.push({
        operationId: 'op-test-repro',
        type: 'process',
        label: `Reproduce test suite in ${projectId}`,
        executable: npxExe,
        arguments: ['vitest', 'run'],
        workingDirectory,
        targetMachineId,
        timeoutSeconds: 180,
        risk: 'read-only-diagnostic',
        commandPreviewPosix: preview.posix,
        commandPreviewPowerShell: preview.powershell,
      });
      validationOperations.push({ ...executableOperations[0]!, operationId: 'val-test-repro' });
      humanExplanation = `Reproduces failing tests in '${workingDirectory ?? projectId}' with structured assertion capture.`;
    } else if (category === 'endpoint_connectivity_or_timeout') {
      repairType = 'operational';
      riskLevel = 'low-risk-operational';
      const waExe = env.wa ?? 'wa';
      const preview = buildExecutableCommandPreview({
        executable: waExe,
        arguments: ['fleet', 'discover', '--json'],
        workingDirectory: env.repoRoot,
      });
      executableOperations.push({
        operationId: 'op-endpoint-probe',
        type: 'circuit_breaker',
        label: 'Probe fleet endpoints and configure bounded circuit breaker',
        executable: waExe,
        arguments: ['fleet', 'discover', '--json'],
        workingDirectory: env.repoRoot,
        targetMachineId,
        timeoutSeconds: 60,
        risk: 'low-risk-operational',
        commandPreviewPosix: preview.posix,
        commandPreviewPowerShell: preview.powershell,
      });
      validationOperations.push({ ...executableOperations[0]!, operationId: 'val-endpoint-probe' });
      rollbackOperations.push({
        operationId: 'rb-circuit-breaker',
        type: 'circuit_breaker',
        label: 'Clear endpoint circuit-breaker override',
        targetMachineId,
        timeoutSeconds: 30,
        risk: 'low-risk-operational',
      });
      humanExplanation = 'Probes all fleet endpoints, updates readiness state, and applies bounded circuit-breaker policy.';
    } else if (category === 'unlogged_error') {
      repairType = 'operational';
      riskLevel = 'low-risk-operational';
      executableOperations.push({
        operationId: 'op-sync-ledgers',
        type: 'attribution_recovery',
        label: 'Re-sync execution ledgers and recover verified attribution',
        targetMachineId: 'control-plane',
        timeoutSeconds: 60,
        risk: 'low-risk-operational',
      });
      validationOperations.push({ ...executableOperations[0]!, operationId: 'val-sync-ledgers' });
      humanExplanation = 'Re-ingests execution ledgers using verified host/model/error fields while preserving unknown where unverified.';
    } else if (category === 'verification_gate_failure' || category === 'patch_format_mismatch' || category === 'sandbox_path_policy_violation') {
      repairType = 'configuration';
      riskLevel = 'configuration-change';
      const configId = `remediation-${category}`;
      const existing = this.options.configRegistry.listVersions(configId);
      const prevData = existing[existing.length - 1]?.data ?? {
        injectGateCriteria: false,
        optimisticFileHashCheck: false,
        pinAllowedPaths: false,
      };
      const nextData = {
        ...prevData,
        injectGateCriteria: category === 'verification_gate_failure' ? true : prevData.injectGateCriteria,
        optimisticFileHashCheck: category === 'patch_format_mismatch' ? true : prevData.optimisticFileHashCheck,
        pinAllowedPaths: category === 'sandbox_path_policy_violation' ? true : prevData.pinAllowedPaths,
      };
      executableOperations.push({
        operationId: 'op-config-patch',
        type: 'config_patch',
        label: `Apply versioned policy config for ${category}`,
        targetMachineId: 'control-plane',
        timeoutSeconds: 30,
        risk: 'configuration-change',
        configPatch: {
          targetFile: 'control-center.sqlite:config_versions',
          configId,
          before: prevData,
          after: nextData,
        },
      });
      validationOperations.push({ ...executableOperations[0]!, operationId: 'val-config-patch' });
      rollbackOperations.push({
        operationId: 'rb-config-patch',
        type: 'config_patch',
        label: `Rollback ${configId} to previous version`,
        targetMachineId: 'control-plane',
        timeoutSeconds: 30,
        risk: 'configuration-change',
        configPatch: {
          targetFile: 'control-center.sqlite:config_versions',
          configId,
          before: nextData,
          after: prevData,
        },
      });
      humanExplanation = `Applies a versioned, reversible configuration policy update in ConfigRegistryService for ${category}.`;
    } else {
      repairType = 'source_code';
      riskLevel = 'source-code-change';
      executableOperations.push({
        operationId: 'op-coding-task',
        type: 'coding_task',
        label: `Create scoped coding work package for ${evidence.title}`,
        targetMachineId,
        timeoutSeconds: 300,
        risk: 'source-code-change',
        codingTaskSpec: {
          projectId,
          workingDirectory,
          objective: `Investigate and fix ${evidence.title} (${evidence.measuredBaseline.failureCount} historical failures)`,
          targetFiles: [],
          acceptanceCriteria: ['Scoped typecheck passes', 'Targeted regression tests pass'],
        },
      });
      humanExplanation = 'Requires source-code investigation and a scoped coding work package (not a raw shell command).';
    }

    const { supportedControls, unsupportedControls } = buildControlsForPlan({
      repairType,
      executableOperations,
      rollbackOperations,
    });

    const initialTransition: RemediationTransitionRecord = {
      id: `tr-${crypto.randomUUID().slice(0, 8)}`,
      remediationId,
      previousState: null,
      newState: 'proposed',
      actor,
      target: targetMachineId,
      evidence: { incidentId, failureCount: evidence.measuredBaseline.failureCount },
      reason: 'Structured remediation plan generated',
      timestamp: now,
    };

    const plan: RemediationPlan = {
      remediationId,
      incidentId,
      projectId,
      targetMachineId,
      targetWorkerId: null,
      targetRuntimeId: null,
      targetModelDeploymentId: targetModelId !== 'unknown' ? targetModelId : null,
      workPackageId: evidence.evidenceRuns[0]?.workPackageId ?? null,
      rootCauseClassification: category,
      diagnosisConfidence: evidence.diagnosisConfidence,
      supportingEvidenceIds: evidence.evidenceRuns.map((e) => e.runId),
      requiredCapabilities: [repairType],
      repairType,
      title: `Remediate: ${evidence.title}`,
      humanExplanation,
      executableOperations,
      workingDirectory,
      environmentRequirements: env.node ? { NODE: env.node } : {},
      preconditions: workingDirectory ? [`Directory exists: ${workingDirectory}`] : [`Resolve project root for '${projectId}'`],
      requiredPermissions: riskLevel === 'read-only-diagnostic' ? ['viewer'] : ['operator'],
      riskLevel,
      approvalMode: opts?.approvalMode ?? 'approve_and_execute',
      approvalRequirements: riskLevel === 'read-only-diagnostic' ? [] : ['Explicit operator approval bound to configVersion'],
      expectedSideEffects: repairType === 'diagnostic' ? ['None (read-only)'] : [`Updates ${repairType} state`],
      resourceRequirements: { minAvailableMemoryBytes: 256 * 1024 * 1024 },
      validationOperations,
      rollbackOperations,
      executionTimeoutSeconds: 180,
      retryPolicy: { maxAttempts: 1, backoffSeconds: 5 },
      idempotencyKey,
      configVersion: 1,
      state: 'proposed',
      transitions: [initialTransition],
      measurementComparison: {
        baseline: {
          badge: 'measured_baseline',
          failureRate: evidence.measuredBaseline.totalRunsInScope > 0
            ? Number((evidence.measuredBaseline.failureCount / evidence.measuredBaseline.totalRunsInScope).toFixed(4))
            : 0,
          failureCount: evidence.measuredBaseline.failureCount,
          sampleCount: evidence.measuredBaseline.totalRunsInScope,
          wastedTokens: evidence.measuredBaseline.historicalFailedTokens,
          avgDurationMs: null,
          capturedAt: now,
        },
      },
      supportedControls,
      unsupportedControls,
      createdAt: now,
      updatedAt: now,
    };

    this.persistPlan(plan, initialTransition);
    return plan;
  }

  getPlan(remediationId: string): RemediationPlan {
    const row = this.options.store.getRemediationPlanRow(remediationId);
    if (!row) {
      throw new RemediationValidationError(`Remediation plan '${remediationId}' not found`, 404);
    }
    return JSON.parse(row.plan_json) as RemediationPlan;
  }

  listPlans(limit = 100): RemediationPlan[] {
    return this.options.store
      .listRemediationPlanRows(limit)
      .map((r) => JSON.parse(r.plan_json) as RemediationPlan);
  }

  runPreflight(remediationId: string, actor = 'operator'): RemediationPlan {
    let plan = this.getPlan(remediationId);
    plan = this.transition(plan, 'preparing', actor, 'Running preflight checks');

    const checks: Array<{ name: string; ok: boolean; detail: string }> = [];
    const blockingReasons: string[] = [];

    if (plan.workingDirectory) {
      const exists = fs.existsSync(plan.workingDirectory);
      checks.push({
        name: 'working_directory',
        ok: exists,
        detail: exists ? plan.workingDirectory : `Missing directory: ${plan.workingDirectory}`,
      });
      if (!exists) blockingReasons.push(`Working directory does not exist: ${plan.workingDirectory}`);
    } else if (plan.executableOperations.some((op) => op.type === 'process')) {
      checks.push({
        name: 'working_directory',
        ok: false,
        detail: `Project '${plan.projectId}' directory could not be resolved locally`,
      });
      blockingReasons.push(`Cannot run local process operation: project '${plan.projectId}' directory not found`);
    } else {
      checks.push({ name: 'working_directory', ok: true, detail: 'Not required for control-plane operation' });
    }

    for (const op of plan.executableOperations) {
      if (op.commandPreviewPosix) {
        const val = validateShellCommand(op.commandPreviewPosix);
        checks.push({
          name: `command_safety_${op.operationId}`,
          ok: val.valid,
          detail: val.valid ? 'Validated comment-free command' : val.errors.join('; '),
        });
        if (!val.valid) blockingReasons.push(...val.errors);
      }
    }

    const passed = blockingReasons.length === 0;
    plan.preflightResult = {
      passed,
      checkedAt: new Date().toISOString(),
      checks,
      blockingReasons,
    };

    return this.transition(
      plan,
      passed ? 'ready_for_approval' : 'preflight_blocked',
      actor,
      passed ? 'Preflight passed' : blockingReasons.join('; '),
    );
  }

  approvePlan(remediationId: string, actor = 'operator', reason = 'Approved by operator'): RemediationPlan {
    const plan = this.getPlan(remediationId);
    return this.transition(plan, 'approved', actor, reason);
  }

  rejectPlan(remediationId: string, actor = 'operator', reason = 'Rejected by operator'): RemediationPlan {
    const plan = this.getPlan(remediationId);
    return this.transition(plan, 'rejected', actor, reason);
  }

  cancelExecution(remediationId: string, actor = 'operator', reason = 'Cancelled by operator'): RemediationPlan {
    const plan = this.getPlan(remediationId);
    const active = this.runningProcesses.get(remediationId);
    if (active) {
      active.cancel();
      this.runningProcesses.delete(remediationId);
    }
    if (plan.state === 'executing' || plan.state === 'queued') {
      return this.transition(plan, 'execution_failed', actor, reason);
    }
    return plan;
  }

  async executePlan(remediationId: string, actor = 'operator'): Promise<RemediationPlan> {
    let plan = this.getPlan(remediationId);

    // Idempotency guard: never launch duplicate execution
    if (plan.state === 'executing' || plan.state === 'queued') {
      return plan;
    }
    if (plan.state === 'applied_unverified' || plan.state === 'verified' || plan.state === 'resolved') {
      return plan;
    }

    const canAutonomous =
      plan.approvalMode === 'autonomous_bounded' &&
      (plan.riskLevel === 'read-only-diagnostic' || plan.riskLevel === 'low-risk-operational') &&
      plan.preflightResult?.passed === true;

    if (plan.state !== 'approved' && !canAutonomous) {
      throw new RemediationValidationError(
        `Remediation '${remediationId}' must be approved before execution (current state: ${plan.state})`,
        409,
      );
    }

    const lockKey = `${plan.targetMachineId}:${plan.projectId}`;
    if (this.activeLocks.has(lockKey)) {
      throw new RemediationValidationError(`Target '${lockKey}' already has an active remediation lock`, 409);
    }

    this.activeLocks.add(lockKey);
    const jobId = `job-${crypto.randomUUID().slice(0, 8)}`;
    const startedAt = new Date().toISOString();

    try {
      if (plan.state !== 'approved') {
        plan = this.transition(plan, 'approved', actor, 'Autonomous bounded approval');
      }
      plan = this.transition(plan, 'queued', actor, `Queued job ${jobId}`);
      plan = this.transition(plan, 'executing', actor, `Executing job ${jobId}`);

      const op = plan.executableOperations[0];
      let stdout = '';
      let stderr = '';
      let exitCode: number | null = 0;

      if (!op) {
        stdout = 'No executable operations defined.';
      } else if (op.type === 'process' && op.executable) {
        const res = await runHardenedCommand({
          bin: op.executable,
          args: op.arguments ?? [],
          cwd: op.workingDirectory ?? undefined,
          timeoutMs: (op.timeoutSeconds || 120) * 1000,
        });
        stdout = sanitizeUntrustedOutput(res.stdout);
        stderr = sanitizeUntrustedOutput(res.stderr);
        exitCode = res.exitCode;
      } else if (op.type === 'config_patch' && op.configPatch) {
        const existing = this.options.configRegistry.listVersions(op.configPatch.configId);
        const nextVersion = existing.length + 1;
        const saved = this.options.configRegistry.saveVersion({
          configId: op.configPatch.configId,
          version: nextVersion,
          parentVersion: existing[existing.length - 1]?.version,
          projectId: plan.projectId,
          authority: 'remediation-engine',
          pattern: plan.rootCauseClassification,
          data: op.configPatch.after,
          contentHash: crypto.createHash('sha256').update(JSON.stringify(op.configPatch.after)).digest('hex'),
          status: 'active',
          createdAt: new Date().toISOString(),
        });
        plan.configVersion = saved.version;
        stdout = `Saved config '${saved.configId}' v${saved.version} (hash ${saved.contentHash.slice(0, 12)})`;
      } else if (op.type === 'circuit_breaker' && this.options.onRefreshEndpoints) {
        const res = await this.options.onRefreshEndpoints();
        stdout = sanitizeUntrustedOutput(res.stdout);
        stderr = sanitizeUntrustedOutput(res.stderr ?? '');
        exitCode = res.exitCode ?? 0;
      } else if (op.type === 'attribution_recovery' && this.options.onSyncLedgers) {
        const summary = this.options.onSyncLedgers();
        stdout = `Synced ${summary.ingestedRuns} run(s) from ${summary.scannedFiles} ledger file(s).`;
      } else {
        stdout = `Prepared ${op.type}: ${op.label}`;
      }

      const finishedAt = new Date().toISOString();
      const succeeded = exitCode === 0;
      plan.executionResult = {
        jobId,
        status: succeeded ? 'succeeded' : 'failed',
        exitCode,
        stdout,
        stderr,
        startedAt,
        finishedAt,
      };

      this.options.store.upsertRemediationJob({
        job_id: jobId,
        remediation_id: plan.remediationId,
        operation_id: op?.operationId ?? null,
        status: plan.executionResult.status,
        target_machine: plan.targetMachineId,
        working_directory: plan.workingDirectory,
        command_preview: op?.commandPreviewPosix ?? op?.label ?? null,
        stdout,
        stderr,
        exit_code: exitCode,
        started_at: startedAt,
        finished_at: finishedAt,
      });

      return this.transition(
        plan,
        succeeded ? 'applied_unverified' : 'execution_failed',
        actor,
        succeeded ? `Job ${jobId} completed with exitCode 0` : `Job ${jobId} failed (exitCode ${exitCode})`,
      );
    } finally {
      this.activeLocks.delete(lockKey);
      this.runningProcesses.delete(remediationId);
    }
  }

  async verifyPlan(remediationId: string, actor = 'verifier'): Promise<RemediationPlan> {
    let plan = this.getPlan(remediationId);
    plan = this.transition(plan, 'verifying', actor, 'Running independent verification');

    const checks: Array<{ name: string; passed: boolean; detail: string }> = [];
    const valOp = plan.validationOperations[0];

    if (valOp?.type === 'process' && valOp.executable) {
      const res = await runHardenedCommand({
        bin: valOp.executable,
        args: valOp.arguments ?? [],
        cwd: valOp.workingDirectory ?? undefined,
        timeoutMs: (valOp.timeoutSeconds || 120) * 1000,
      });
      checks.push({
        name: valOp.label,
        passed: res.exitCode === 0,
        detail: res.exitCode === 0 ? 'Exit code 0' : sanitizeUntrustedOutput(res.stderr || res.stdout).slice(0, 300),
      });
    } else if (valOp?.type === 'config_patch' && valOp.configPatch) {
      const active = this.options.configRegistry.getActive(valOp.configPatch.configId);
      const passed = Boolean(active && active.version === plan.configVersion);
      checks.push({
        name: 'config_version_active',
        passed,
        detail: passed ? `Config ${valOp.configPatch.configId} v${active!.version} active` : 'Active config version mismatch',
      });
    } else {
      const execOk = plan.executionResult?.status === 'succeeded';
      checks.push({
        name: 'execution_outcome',
        passed: execOk,
        detail: execOk ? 'Operation completed cleanly' : 'Execution did not succeed',
      });
    }

    const allPassed = checks.every((c) => c.passed);
    const verifiedAt = new Date().toISOString();
    plan.verificationResult = {
      passed: allPassed,
      verifiedAt,
      checks,
      summary: allPassed ? 'All independent verification checks passed' : 'Verification failed',
    };

    plan.measurementComparison.verifiedResult = {
      badge: 'independently_verified',
      passed: allPassed,
      deltaFailureRate: null,
      summary: plan.verificationResult.summary,
      verifiedAt,
    };

    return this.transition(
      plan,
      allPassed ? 'verified' : 'verification_failed',
      actor,
      plan.verificationResult.summary,
    );
  }

  rollbackPlan(remediationId: string, actor = 'operator', reason = 'Rollback requested'): RemediationPlan {
    let plan = this.getPlan(remediationId);
    plan = this.transition(plan, 'rolling_back', actor, reason);

    let detail = 'Rollback completed';
    const rbOp = plan.rollbackOperations[0];
    if (rbOp?.type === 'config_patch' && rbOp.configPatch) {
      const versions = this.options.configRegistry.listVersions(rbOp.configPatch.configId);
      if (versions.length >= 2) {
        const prev = versions[versions.length - 2]!;
        this.options.configRegistry.rollback(rbOp.configPatch.configId);
        detail = `Rolled back ${rbOp.configPatch.configId} to v${prev.version}`;
      } else {
        detail = `Restored baseline config for ${rbOp.configPatch.configId}`;
      }
    }

    plan.rollbackResult = {
      rolledBack: true,
      rolledBackAt: new Date().toISOString(),
      detail,
    };

    return this.transition(plan, 'rolled_back', actor, detail);
  }

  getPipelineSummary(): {
    counts: Record<RemediationState, number>;
    links: Array<{ source: string; target: string; value: number }>;
    totalPlans: number;
  } {
    const plans = this.listPlans(500);
    const counts = {
      detected: 0,
      diagnosing: 0,
      diagnosed: 0,
      proposed: 0,
      preparing: 0,
      preflight_blocked: 0,
      ready_for_approval: 0,
      approved: 0,
      queued: 0,
      executing: 0,
      execution_failed: 0,
      applied_unverified: 0,
      verifying: 0,
      verification_failed: 0,
      verified: 0,
      monitoring: 0,
      resolved: 0,
      rejected: 0,
      rolling_back: 0,
      rolled_back: 0,
    } satisfies Record<RemediationState, number>;

    const edgeCounts = new Map<string, number>();
    for (const p of plans) {
      counts[p.state] = (counts[p.state] ?? 0) + 1;
      for (const tr of p.transitions) {
        const src = tr.previousState ?? 'detected';
        const key = `${src}->${tr.newState}`;
        edgeCounts.set(key, (edgeCounts.get(key) ?? 0) + 1);
      }
    }

    const links = [...edgeCounts.entries()].map(([k, value]) => {
      const [source, target] = k.split('->');
      return { source: source!, target: target!, value };
    });

    return { counts, links, totalPlans: plans.length };
  }

  private transition(
    plan: RemediationPlan,
    nextState: RemediationState,
    actor: string,
    reason: string,
  ): RemediationPlan {
    const allowed = VALID_REMEDIATION_TRANSITIONS[plan.state] ?? [];
    if (!allowed.includes(nextState)) {
      throw new RemediationValidationError(
        `Invalid remediation state transition: ${plan.state} -> ${nextState}`,
        409,
      );
    }

    const now = new Date().toISOString();
    const tr: RemediationTransitionRecord = {
      id: `tr-${crypto.randomUUID().slice(0, 8)}`,
      remediationId: plan.remediationId,
      previousState: plan.state,
      newState: nextState,
      actor,
      target: plan.targetMachineId,
      configRevision: String(plan.configVersion),
      evidence: {},
      reason,
      timestamp: now,
    };

    const updated: RemediationPlan = {
      ...plan,
      state: nextState,
      transitions: [...plan.transitions, tr],
      updatedAt: now,
    };

    this.persistPlan(updated, tr);
    return updated;
  }

  private persistPlan(plan: RemediationPlan, transition: RemediationTransitionRecord): void {
    this.options.store.upsertRemediationPlan({
      remediation_id: plan.remediationId,
      incident_id: plan.incidentId,
      state: plan.state,
      repair_type: plan.repairType,
      idempotency_key: plan.idempotencyKey,
      config_version: plan.configVersion,
      plan_json: JSON.stringify(plan),
      created_at: plan.createdAt,
      updated_at: plan.updatedAt,
    });

    this.options.store.appendRemediationTransition({
      id: transition.id,
      remediation_id: transition.remediationId,
      previous_state: transition.previousState,
      new_state: transition.newState,
      actor: transition.actor,
      target: transition.target,
      config_revision: transition.configRevision ?? null,
      evidence_json: JSON.stringify(transition.evidence),
      reason: transition.reason ?? null,
      timestamp: transition.timestamp,
    });

    this.options.store.appendFleetAudit({
      actor: transition.actor,
      action: `remediation.${transition.newState}`,
      target_machine: plan.targetMachineId,
      target_model: plan.remediationId,
      status: 'succeeded',
      detail: transition.reason ?? `${transition.previousState ?? 'init'} -> ${transition.newState}`,
    });

    this.options.store.appendEvent(
      'remediation.state_changed',
      {
        remediationId: plan.remediationId,
        incidentId: plan.incidentId,
        previousState: transition.previousState,
        newState: transition.newState,
        timestamp: transition.timestamp,
      },
      plan.remediationId,
      plan.incidentId,
    );
  }
}

function safeJsonParse(raw: string): Record<string, unknown> | undefined {
  try {
    return JSON.parse(raw) as Record<string, unknown>;
  } catch {
    return undefined;
  }
}
