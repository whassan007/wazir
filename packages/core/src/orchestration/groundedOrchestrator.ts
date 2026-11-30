import path from 'node:path';

export const GROUNDED_ORCHESTRATOR_ROLE = Object.freeze({
  module: 'groundedOrchestrator',
  authority: 'advisory-preflight-only',
  isExecutionOrchestrator: false,
  authoritativeOrchestratorPrincipal: 'wazir-orch',
} as const);

export type OrchestrationStageState =
  | 'planned'
  | 'preflight_validated'
  | 'running'
  | 'recovering'
  | 'needs_approval'
  | 'verifying'
  | 'verified'
  | 'evaluated'
  | 'learned'
  | 'failed';

export interface OrchestrationStageSnapshot {
  id: string;
  label: string;
  state: OrchestrationStageState;
  agentId?: string;
  hostId?: string;
  modelId?: string;
}

export interface RunCounterSnapshot {
  runId: string;
  total: number;
  running: number;
  terminalSuccess: number;
  failed: number;
  progressPercent: number;
  inconsistencies: string[];
}

export function isTerminalSuccessState(state: OrchestrationStageState): boolean {
  return state === 'verified' || state === 'evaluated' || state === 'learned';
}

export function isTerminalState(state: OrchestrationStageState): boolean {
  return isTerminalSuccessState(state) || state === 'failed';
}

export function computeRunCounterSnapshot(
  runId: string,
  stages: OrchestrationStageSnapshot[],
): RunCounterSnapshot {
  const total = stages.length;
  const running = stages.filter((s) => s.state === 'running' || s.state === 'recovering' || s.state === 'verifying').length;
  const terminalSuccess = stages.filter((s) => isTerminalSuccessState(s.state)).length;
  const failed = stages.filter((s) => s.state === 'failed').length;
  const completedCount = terminalSuccess + failed;
  const progressPercent = total === 0 ? 0 : Math.round((completedCount / total) * 100);

  const inconsistencies: string[] = [];
  if (progressPercent === 100 && running > 0) {
    inconsistencies.push(`Progress is 100% while ${running} stage(s) are still running.`);
  }
  if (completedCount > total) {
    inconsistencies.push(`Completed count (${completedCount}) exceeds total (${total}).`);
  }

  return {
    runId,
    total,
    running,
    terminalSuccess,
    failed,
    progressPercent,
    inconsistencies,
  };
}

export interface PreFlightPlanInput {
  hostOnline: boolean;
  modelAvailable: boolean;
  availableMemoryGB: number;
  requiredMemoryGB: number;
  estimatedTokens: number;
  tokenBudget: number;
  estimatedCostUsd: number;
  costBudgetUsd: number;
  localOnly: boolean;
  isCloudEndpoint: boolean;
  workspaceRoot: string;
  targetPath: string;
  gitBranch: string;
  usesWorktree: boolean;
  humanApprovedProtectedBranch?: boolean;
  requestedCommands: string[];
  dagNodes: Array<{ id: string; dependsOn: string[] }>;
  isMutatingOrHighRisk: boolean;
  hasIndependentVerifier: boolean;
}

export interface PreFlightCheckResult {
  id: number;
  name: string;
  passed: boolean;
  detail: string;
}

export interface PreFlightValidationResult {
  valid: boolean;
  checks: PreFlightCheckResult[];
  blockers: string[];
}

const PROTECTED_BRANCHES = new Set(['main', 'master', 'production', 'prod']);
const UNSAFE_BYPASS_COMMAND = /(--no-verify|rm\s+-rf\s+\/|disable[-_]sandbox|bypass[-_]policy)/i;

function hasDagCycle(nodes: Array<{ id: string; dependsOn: string[] }>): boolean {
  const inDegree = new Map<string, number>();
  const adj = new Map<string, string[]>();
  for (const n of nodes) {
    inDegree.set(n.id, 0);
    adj.set(n.id, []);
  }
  for (const n of nodes) {
    for (const dep of n.dependsOn) {
      if (!adj.has(dep)) continue;
      adj.get(dep)!.push(n.id);
      inDegree.set(n.id, (inDegree.get(n.id) ?? 0) + 1);
    }
  }
  const queue: string[] = [];
  for (const [id, deg] of inDegree.entries()) {
    if (deg === 0) queue.push(id);
  }
  let visited = 0;
  while (queue.length > 0) {
    const cur = queue.shift()!;
    visited += 1;
    for (const nxt of adj.get(cur) ?? []) {
      const nextDeg = (inDegree.get(nxt) ?? 0) - 1;
      inDegree.set(nxt, nextDeg);
      if (nextDeg === 0) queue.push(nxt);
    }
  }
  return visited !== nodes.length;
}

export function validateOrchestrationPlan(input: PreFlightPlanInput): PreFlightValidationResult {
  const resolvedRoot = path.resolve(input.workspaceRoot);
  const resolvedTarget = path.resolve(resolvedRoot, input.targetPath);
  const insideWorkspace =
    resolvedTarget === resolvedRoot || resolvedTarget.startsWith(`${resolvedRoot}${path.sep}`);

  const checks: PreFlightCheckResult[] = [
    {
      id: 1,
      name: 'Host availability',
      passed: input.hostOnline,
      detail: input.hostOnline ? 'Target host is online.' : 'Target host is offline or unreachable.',
    },
    {
      id: 2,
      name: 'Model availability',
      passed: input.modelAvailable,
      detail: input.modelAvailable ? 'Selected model is available.' : 'Selected model is not installed/loaded.',
    },
    {
      id: 3,
      name: 'Memory feasibility',
      passed: input.availableMemoryGB >= input.requiredMemoryGB,
      detail: `Available ${input.availableMemoryGB}GB >= required ${input.requiredMemoryGB}GB.`,
    },
    {
      id: 4,
      name: 'Token budget',
      passed: input.estimatedTokens <= input.tokenBudget,
      detail: `Estimated ${input.estimatedTokens} <= budget ${input.tokenBudget}.`,
    },
    {
      id: 5,
      name: 'Cost budget',
      passed: input.estimatedCostUsd <= input.costBudgetUsd,
      detail: `Estimated $${input.estimatedCostUsd.toFixed(4)} <= budget $${input.costBudgetUsd.toFixed(4)}.`,
    },
    {
      id: 6,
      name: 'Cloud permission fence',
      passed: !(input.localOnly && input.isCloudEndpoint),
      detail: input.localOnly && input.isCloudEndpoint
        ? 'LOCAL_ONLY fence blocks cloud dispatch.'
        : 'Cloud/local policy satisfied.',
    },
    {
      id: 7,
      name: 'Workspace boundary',
      passed: insideWorkspace,
      detail: insideWorkspace ? 'Target path contained in workspace.' : `Path '${input.targetPath}' escapes workspace.`,
    },
    {
      id: 8,
      name: 'Protected Git branch safety',
      passed:
        !PROTECTED_BRANCHES.has(input.gitBranch) ||
        input.usesWorktree ||
        Boolean(input.humanApprovedProtectedBranch),
      detail:
        PROTECTED_BRANCHES.has(input.gitBranch) && !input.usesWorktree && !input.humanApprovedProtectedBranch
          ? `Direct mutation on protected branch '${input.gitBranch}' requires worktree or approval.`
          : 'Git branch safety satisfied.',
    },
    {
      id: 9,
      name: 'Policy & sandbox bypass prohibition',
      passed: !input.requestedCommands.some((c) => UNSAFE_BYPASS_COMMAND.test(c)),
      detail: 'No policy or sandbox bypass flags detected.',
    },
    {
      id: 10,
      name: 'DAG acyclicity',
      passed: !hasDagCycle(input.dagNodes),
      detail: 'Execution graph is acyclic.',
    },
    {
      id: 11,
      name: 'Independent verification requirement',
      passed: !input.isMutatingOrHighRisk || input.hasIndependentVerifier,
      detail:
        input.isMutatingOrHighRisk && !input.hasIndependentVerifier
          ? 'Mutating/high-risk tasks require an independent verification oracle.'
          : 'Verification oracle configured.',
    },
  ];

  const blockers = checks.filter((c) => !c.passed).map((c) => `[Gate ${c.id}: ${c.name}] ${c.detail}`);
  return {
    valid: blockers.length === 0,
    checks,
    blockers,
  };
}

export type WatchdogTransport = 'streaming_http' | 'batch_cli';

export function evaluateStageWatchdog(params: {
  transport: WatchdogTransport;
  elapsedSinceStartMs: number;
  elapsedSinceLastTokenMs: number;
  processAlive: boolean;
  firstTokenTimeoutMs?: number;
  cliTimeoutMs?: number;
}): {
  status: 'healthy' | 'cli_running_awaiting_result' | 'stalled_trigger_failover';
  shouldAbortAndFailover: boolean;
} {
  const firstTokenTimeoutMs = params.firstTokenTimeoutMs ?? 15_000;
  const cliTimeoutMs = params.cliTimeoutMs ?? 300_000;

  if (params.transport === 'batch_cli') {
    if (!params.processAlive || params.elapsedSinceStartMs > cliTimeoutMs) {
      return { status: 'stalled_trigger_failover', shouldAbortAndFailover: true };
    }
    return { status: 'cli_running_awaiting_result', shouldAbortAndFailover: false };
  }

  if (params.elapsedSinceLastTokenMs > firstTokenTimeoutMs) {
    return { status: 'stalled_trigger_failover', shouldAbortAndFailover: true };
  }
  return { status: 'healthy', shouldAbortAndFailover: false };
}

export function verifyClaimLines(
  text: string,
  repoInventory: { files: Set<string>; symbols?: Set<string> },
): {
  verifiedLines: string[];
  refutedClaims: Array<{ line: string; token: string; hint?: string }>;
} {
  const verifiedLines: string[] = [];
  const refutedClaims: Array<{ line: string; token: string; hint?: string }> = [];
  const filesList = Array.from(repoInventory.files);

  for (const rawLine of text.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line) continue;
    // Lines proposing creation are not false existence claims
    if (/\b(create|add|new|implement|write)\b/i.test(line)) {
      verifiedLines.push(line);
      continue;
    }

    const backticked = Array.from(line.matchAll(/`([^`]+)`/g)).map((m) => m[1]!);
    let lineValid = true;
    for (const token of backticked) {
      if (token.includes('/') && !token.startsWith('http') && !token.startsWith('/api/')) {
        if (!repoInventory.files.has(token)) {
          const base = path.basename(token);
          const hint = filesList.find((f) => path.basename(f) === base);
          refutedClaims.push({ line, token, hint });
          lineValid = false;
        }
      } else if (repoInventory.symbols && /^[A-Z][A-Za-z0-9]{3,}$/.test(token)) {
        if (!repoInventory.symbols.has(token)) {
          refutedClaims.push({ line, token });
          lineValid = false;
        }
      }
    }
    if (lineValid) verifiedLines.push(line);
  }

  return { verifiedLines, refutedClaims };
}

const UNDECLARED_PACKAGE_ALTERNATIVES: Record<string, string> = {
  winston: 'Existing structured logger / @wazir/observability',
  joi: 'Existing schema validation (Zod)',
  knex: 'Existing SQLite / Postgres store',
  'socket.io': 'Existing SSE / HTTP event stream',
};

export function checkArchitecturalRestraint(
  text: string,
  declaredDependencies: Set<string>,
): {
  allowed: boolean;
  warnings: string[];
} {
  const warnings: string[] = [];
  const lower = text.toLowerCase();
  for (const [pkg, existing] of Object.entries(UNDECLARED_PACKAGE_ALTERNATIVES)) {
    if (lower.includes(pkg) && !declaredDependencies.has(pkg)) {
      warnings.push(`Rejected undeclared dependency '${pkg}'; reuse ${existing}.`);
    }
  }
  return { allowed: warnings.length === 0, warnings };
}

function wordTrigrams(text: string): Set<string> {
  const words = text.toLowerCase().replace(/[^a-z0-9\s]/g, ' ').split(/\s+/).filter(Boolean);
  const out = new Set<string>();
  for (let i = 0; i <= words.length - 3; i += 1) {
    out.add(`${words[i]} ${words[i + 1]} ${words[i + 2]}`);
  }
  return out;
}

function jaccardSimilarity(a: Set<string>, b: Set<string>): number {
  if (a.size === 0 || b.size === 0) return 0;
  let intersection = 0;
  for (const item of a) {
    if (b.has(item)) intersection += 1;
  }
  return intersection / (a.size + b.size - intersection);
}

export function collapseDuplicateReportSections(markdown: string): string {
  const cleaned = markdown.replace(/\s*\(agent:\s*w\d+\)/gi, '');
  const sections = cleaned.split(/\n(?=##\s+)/);
  const kept: string[] = [];

  for (const sec of sections) {
    const trigrams = wordTrigrams(sec);
    const dupIdx = kept.findIndex((k) => jaccardSimilarity(wordTrigrams(k), trigrams) >= 0.8);
    if (dupIdx >= 0) {
      kept[dupIdx] = sec; // keep the later refined copy
    } else {
      kept.push(sec);
    }
  }
  return kept.join('\n').trim();
}

export function filterRefutedEvidenceLines(
  markdown: string,
  refutedPatterns: string[],
): { cleanedMarkdown: string; removedLines: string[] } {
  const removedLines: string[] = [];
  const keptLines: string[] = [];
  for (const line of markdown.split(/\r?\n/)) {
    if (refutedPatterns.some((pat) => pat && line.includes(pat))) {
      removedLines.push(line);
    } else {
      keptLines.push(line);
    }
  }
  return { cleanedMarkdown: keptLines.join('\n'), removedLines };
}
