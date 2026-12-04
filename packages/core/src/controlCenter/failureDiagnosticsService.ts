import type { ControlCenterStore, ControlCenterRunRecord } from './controlCenterStore.js';
import type { CanonicalIdentityService } from './canonicalIdentityService.js';
import { normalizeTaskType, shortenModelName } from './modelCatalogService.js';

export interface FailureRootCause {
  id: string;
  category: string;
  title: string;
  severity: 'critical' | 'high' | 'medium';
  failureCount: number;
  shareOfFailures: number;
  wastedTokens: number;
  topModels: string[];
  topTasks: string[];
  topMachines: string[];
  sampleErrors: string[];
  whyItHappens: string;
  recommendedFixes: string[];
  fixSnippet: string;
  expectedImpact: string;
}

export interface FailureHotspot {
  id: string;
  model: string;
  shortModel: string;
  taskType: string;
  attempts: number;
  failed: number;
  failureRate: number;
  wastedTokens: number;
  dominantCause: string;
  betterAlternative: string | null;
  suggestedAction: string;
}

export interface FailureDiagnosticsReport {
  totalRuns: number;
  totalFailed: number;
  overallFailureRate: number;
  totalTokens: number;
  totalWastedTokens: number;
  wastedTokenShare: number;
  rootCauses: FailureRootCause[];
  hotspots: FailureHotspot[];
  modelTopCause: Record<string, string>;
}

const NON_LLM_RUNNER_RE = /^(unknown|shell|playwright[-_].*|vite-vitest-.*|node-audit-generator|pipeline-web-sync)$/i;

function isSuccess(status?: string | null): boolean {
  return ['succeeded', 'completed', 'ok', 'passed'].includes((status || '').toLowerCase());
}

export function stripAnsi(text: string): string {
  return text
    .replace(/\u001b\[[0-9;]*[a-zA-Z]/g, '')
    .replace(/[\r\n\t]+/g, ' ')
    .replace(/\s{2,}/g, ' ')
    .trim()
    .slice(0, 160);
}

interface CauseMeta {
  category: string;
  title: string;
  whyItHappens: string;
  recommendedFixes: string[];
  fixSnippet: string;
  expectedImpact: string;
}

const CAUSE_META: Record<string, CauseMeta> = {
  compile_or_type_error: {
    category: 'compile_or_type_error',
    title: 'TypeScript / Compile & Missing Toolchain Errors',
    whyItHappens: 'Generated patches reference missing or mismatched types/imports, or remote workers lack tsc/dependencies in PATH.',
    recommendedFixes: [
      'Inject exact target file type definitions and imports into model context before generating edits.',
      'Verify node_modules/.bin/tsc and workspace dependencies during worker preflight before dispatching build/coding shards.',
      'Enable a single automatic tsc --noEmit repair turn with compiler diagnostics before marking a run failed.',
    ],
    fixSnippet: 'wa doctor --json && npm run typecheck  # Preflight tsc on workers; inject target file interfaces & enable 1-turn tsc --noEmit auto-repair',
    expectedImpact: 'Eliminates ~25% of coding failures and prevents wasted multi-turn retries.',
  },
  verification_gate_failure: {
    category: 'verification_gate_failure',
    title: 'Verification & Acceptance Gate Rejections',
    whyItHappens: 'Model outputs completed generation but failed post-run quality, test, or acceptance gates—heavily burning tokens on repeated test_generation and coding retries.',
    recommendedFixes: [
      'Route high-failure tasks (e.g. test_generation, complex coding) away from models with <35% pass rate on that task type.',
      'Include a working repo test/fixture exemplar and exact gate assertions in the prompt.',
      'Log the specific failing gate assertion into cc_runs.error instead of generic FAILED_GATE.',
    ],
    fixSnippet: '# In ~/Code/llm-fleet.json: route test_generation/coding to higher-pass models (e.g. qwen3-coder-next) & include a passing fixture example in prompt',
    expectedImpact: 'Reclaims up to 1.0M+ wasted tokens from blind gate retries.',
  },
  patch_format_mismatch: {
    category: 'patch_format_mismatch',
    title: 'Patch Format & Stale SEARCH-Block Mismatches',
    whyItHappens: 'Local coder models emit verbatim SEARCH blocks that do not match current file contents, match ambiguously, or omit patch blocks entirely.',
    recommendedFixes: [
      'Re-read the exact target file slice immediately before patch generation so context is never stale.',
      'Prefer line-numbered or scoped edit formats over brittle verbatim SEARCH/REPLACE blocks for 30B local models.',
      'Auto-retry once on INVALID_PATCH by feeding back the exact surrounding lines from disk.',
    ],
    fixSnippet: '# Re-read target file slice immediately before edit; prefer line-numbered edits over verbatim SEARCH/REPLACE for 30B local models',
    expectedImpact: 'Recovers malformed-patch runs in 1 targeted turn instead of failing.',
  },
  e2e_or_test_assertion_failure: {
    category: 'e2e_or_test_assertion_failure',
    title: 'E2E Browser & Unit Test Assertion Failures',
    whyItHappens: 'Playwright cross-browser shards (WebKit/Firefox/Chromium) and Vitest suites fail on UI timing, selectors, or domain assertions rather than LLM inference errors.',
    recommendedFixes: [
      'Separate deterministic browser/test runner failures from LLM model reliability scoring.',
      'Quarantine flaky WebKit/Firefox specs with 1 bounded retry and artifact trace capture.',
      'Strip ANSI escape codes when ingesting test stderr into the control plane ledger.',
    ],
    fixSnippet: 'npx playwright test --retries=1 --trace=on-first-retry  # Quarantine flaky WebKit/Firefox specs separately from LLM scoring',
    expectedImpact: 'Prevents deterministic test flakiness from skewing LLM model reliability metrics.',
  },
  endpoint_connectivity_or_timeout: {
    category: 'endpoint_connectivity_or_timeout',
    title: 'Worker Endpoint Connectivity & Timeout Failures',
    whyItHappens: 'Jobs were dispatched to offline, restarting, or saturated inference endpoints that refused connections or exceeded timeout budgets.',
    recommendedFixes: [
      'Enable pre-dispatch health probes and a 60s circuit breaker that automatically fails over to healthy online nodes.',
      'Align request timeout budgets with cold-load latency for 30B+ models or keep primary models preloaded.',
    ],
    fixSnippet: 'wa fleet discover && curl -sf http://<worker>:11434/api/tags  # Enable 60s circuit breaker & failover to online nodes',
    expectedImpact: 'Near-zero connection-refused failures when any healthy node is online.',
  },
  routing_or_escalation_policy: {
    category: 'routing_or_escalation_policy',
    title: 'Routing Qualification & Escalation Guard Blocks',
    whyItHappens: 'Scheduler rejected runs because no local candidate satisfied constraints and cloud escalation reason was missing/invalid.',
    recommendedFixes: [
      'Configure bounded local queueing with backoff when qualified workers are temporarily busy instead of immediate hard failure.',
      'Pass an explicit valid escalation reason enum whenever policy permits fallback escalation.',
    ],
    fixSnippet: '# Enable local queue backoff when workers are busy, or pass explicit escalation_reason enum',
    expectedImpact: 'Eliminates policy-guard rejections during transient worker saturation.',
  },
  sandbox_path_policy_violation: {
    category: 'sandbox_path_policy_violation',
    title: 'Sandbox & Allowed-Path Policy Violations',
    whyItHappens: 'Model attempted to create or modify files outside the task allowed_paths allowlist.',
    recommendedFixes: [
      'List allowed_paths prominently at the top of the prompt and reject invalid target paths before applying edits.',
      'Verify directory vs file glob conventions in task contracts (e.g. directory prefix vs exact file path).',
    ],
    fixSnippet: '# Pin allowed_paths at top of system prompt and pre-validate edit target paths before write',
    expectedImpact: 'Stops avoidable sandbox rejections on scoped file tasks.',
  },
  empty_model_output: {
    category: 'empty_model_output',
    title: 'Empty Model Completions',
    whyItHappens: 'Small or mismatched models returned zero completion content, wasting scheduling slots.',
    recommendedFixes: [
      'Demote or exclude models with 100% empty-output / failure rates (e.g. tiny models) from coding pools.',
      'Add a stop-token / max-tokens sanity check and fallback to a verified coder model on empty response.',
    ],
    fixSnippet: '# Exclude 0%-pass / empty-output models (e.g. inkling-2-mini) from coding pools in ~/Code/llm-fleet.json',
    expectedImpact: 'Removes zero-output runs from critical coding pipelines.',
  },
  unlogged_error: {
    category: 'unlogged_error',
    title: 'Unlogged / Silent Failures & Unattributed Runs',
    whyItHappens: 'Worker or orchestrator runs failed without capturing stderr/error details (often with unknown machine_id or model_id).',
    recommendedFixes: [
      'Wrap all worker runners so exit code + tail of stderr is always written to cc_runs.error.',
      'Require canonical machine_id and model_id attribution on every ledger ingestion event.',
    ],
    fixSnippet: '# Wrap worker executors to capture exit code + tail -n 30 stderr into cc_runs.error and require canonical machine_id/model_id',
    expectedImpact: 'Gives 100% root-cause visibility across all future failed runs.',
  },
  other_execution_error: {
    category: 'other_execution_error',
    title: 'Other Execution & Runtime Errors',
    whyItHappens: 'Miscellaneous runtime exceptions or non-standard worker errors.',
    recommendedFixes: [
      'Inspect sample error traces in the Runs & Replay tab and add explicit preflight guards for recurring signatures.',
    ],
    fixSnippet: '# Inspect failing run traces in Runs & Replay and add preflight guards for recurring signatures',
    expectedImpact: 'Reduces long-tail runtime exceptions.',
  },
};

export function getFailureCauseMeta(category: string): CauseMeta {
  return CAUSE_META[category] ?? CAUSE_META.other_execution_error;
}

export function classifyFailureError(error?: string | null, _pattern?: string | null, modelId?: string | null): string {
  const err = (error || '').trim();
  if (!err) return 'unlogged_error';
  if (/FAILED_GATE|acceptance_failed/i.test(err)) return 'verification_gate_failure';
  if (/INVALID_PATCH|FALSE_SUCCESS_NO_PATCH_BLOCK|SEARCH block/i.test(err)) return 'patch_format_mismatch';
  if (/error TS\d+|tsc:|tsc: not found|TypeError|SyntaxError|ModuleLoader|esm\/resolve|cannot find module|can't be used to index type|esbuild/i.test(err)) {
    return 'compile_or_type_error';
  }
  if (/Connection refused|timed out|ETIMEDOUT|ECONNREFUSED|urlopen error|socket hang up|EHOSTUNREACH/i.test(err)) {
    return 'endpoint_connectivity_or_timeout';
  }
  if (/NO_QUALIFIED_LOCAL_CANDIDATE|escalation/i.test(err)) return 'routing_or_escalation_policy';
  if (/POLICY_VIOLATION|outside allowed_paths/i.test(err)) return 'sandbox_path_policy_violation';
  if (/EMPTY_OUTPUT|empty completion/i.test(err)) return 'empty_model_output';
  if (/test-results|playwright|expect\(|toBe\(|spec\.ts|\.test\.ts|1 failed/i.test(err) || /^(playwright|vite-vitest)/i.test(modelId || '')) {
    return 'e2e_or_test_assertion_failure';
  }
  return 'other_execution_error';
}

export class FailureDiagnosticsService {
  constructor(
    private readonly store: ControlCenterStore,
    private readonly identity: CanonicalIdentityService
  ) {}

  analyze(runsInput?: ControlCenterRunRecord[]): FailureDiagnosticsReport {
    const runs = runsInput ?? this.store.listRuns();
    const totalRuns = runs.length;
    let totalFailed = 0;
    let totalTokens = 0;
    let totalWastedTokens = 0;

    const causeAcc = new Map<string, {
      count: number;
      wastedTokens: number;
      models: Map<string, number>;
      tasks: Map<string, number>;
      machines: Map<string, number>;
      samples: string[];
    }>();

    const modelCauseCounts = new Map<string, Map<string, number>>();
    const pairAcc = new Map<string, {
      model: string;
      taskType: string;
      attempts: number;
      failed: number;
      wastedTokens: number;
      causes: Map<string, number>;
    }>();

    for (const run of runs) {
      const tok = (run.input_tokens ?? 0) + (run.output_tokens ?? 0);
      totalTokens += tok;

      const model = run.model_id || 'unknown';
      const taskType = normalizeTaskType(run.pattern);
      const isLlm = !NON_LLM_RUNNER_RE.test(model.trim());

      if (isLlm) {
        const pk = `${model}::${taskType}`;
        let pa = pairAcc.get(pk);
        if (!pa) {
          pa = { model, taskType, attempts: 0, failed: 0, wastedTokens: 0, causes: new Map() };
          pairAcc.set(pk, pa);
        }
        pa.attempts += 1;
        if (!isSuccess(run.status)) {
          pa.failed += 1;
          pa.wastedTokens += tok;
        }
      }

      if (isSuccess(run.status)) continue;

      totalFailed += 1;
      totalWastedTokens += tok;

      const cat = classifyFailureError(run.error, run.pattern, model);
      let ca = causeAcc.get(cat);
      if (!ca) {
        ca = { count: 0, wastedTokens: 0, models: new Map(), tasks: new Map(), machines: new Map(), samples: [] };
        causeAcc.set(cat, ca);
      }
      ca.count += 1;
      ca.wastedTokens += tok;
      ca.models.set(model, (ca.models.get(model) ?? 0) + 1);
      ca.tasks.set(taskType, (ca.tasks.get(taskType) ?? 0) + 1);
      const mach = this.identity.resolveMachineId(run.machine_id);
      ca.machines.set(mach, (ca.machines.get(mach) ?? 0) + 1);
      if (run.error && ca.samples.length < 3) {
        const cleaned = stripAnsi(run.error);
        if (cleaned && !ca.samples.includes(cleaned)) {
          ca.samples.push(cleaned);
        }
      }

      let mc = modelCauseCounts.get(model);
      if (!mc) {
        mc = new Map();
        modelCauseCounts.set(model, mc);
      }
      mc.set(cat, (mc.get(cat) ?? 0) + 1);

      if (isLlm) {
        const pk = `${model}::${taskType}`;
        const pa = pairAcc.get(pk);
        if (pa) {
          pa.causes.set(cat, (pa.causes.get(cat) ?? 0) + 1);
        }
      }
    }

    const topKeys = (m: Map<string, number>, limit = 3): string[] =>
      Array.from(m.entries()).sort((a, b) => b[1] - a[1]).slice(0, limit).map(([k]) => k);

    const rootCauses: FailureRootCause[] = Array.from(causeAcc.entries())
      .map(([cat, ca]): FailureRootCause => {
        const meta = CAUSE_META[cat] ?? CAUSE_META.other_execution_error;
        const share = totalFailed > 0 ? ca.count / totalFailed : 0;
        const severity: 'critical' | 'high' | 'medium' =
          share >= 0.15 || ca.wastedTokens >= 250_000 ? 'critical'
          : (share >= 0.05 || ca.wastedTokens >= 50_000 ? 'high' : 'medium');
        return {
          id: `cause-${cat}`,
          category: cat,
          title: meta.title,
          severity,
          failureCount: ca.count,
          shareOfFailures: Number(share.toFixed(3)),
          wastedTokens: ca.wastedTokens,
          topModels: topKeys(ca.models, 3),
          topTasks: topKeys(ca.tasks, 3),
          topMachines: topKeys(ca.machines, 3),
          sampleErrors: ca.samples,
          whyItHappens: meta.whyItHappens,
          recommendedFixes: meta.recommendedFixes,
          fixSnippet: meta.fixSnippet,
          expectedImpact: meta.expectedImpact,
        };
      })
      .sort((a, b) => b.failureCount - a.failureCount || b.wastedTokens - a.wastedTokens);

    // Build peer alternatives per taskType
    const byTask = new Map<string, Array<{ model: string; attempts: number; failRate: number }>>();
    for (const pa of pairAcc.values()) {
      if (pa.attempts < 5) continue;
      const arr = byTask.get(pa.taskType) ?? [];
      arr.push({ model: pa.model, attempts: pa.attempts, failRate: pa.failed / pa.attempts });
      byTask.set(pa.taskType, arr);
    }

    const hotspots: FailureHotspot[] = [];
    for (const pa of pairAcc.values()) {
      if (pa.attempts < 5) continue;
      const failureRate = pa.failed / pa.attempts;
      if (failureRate < 0.40) continue;
      const domCat = Array.from(pa.causes.entries()).sort((a, b) => b[1] - a[1])[0]?.[0] ?? 'other_execution_error';
      const domMeta = CAUSE_META[domCat] ?? CAUSE_META.other_execution_error;
      const peers = (byTask.get(pa.taskType) ?? []).filter(p => p.model !== pa.model).sort((a, b) => a.failRate - b.failRate);
      const bestPeer = peers[0] && peers[0].failRate + 0.10 < failureRate ? peers[0] : null;
      const betterAlternative = bestPeer
        ? `${shortenModelName(bestPeer.model)} (${Math.round(bestPeer.failRate * 100)}% fail vs ${Math.round(failureRate * 100)}%)`
        : null;
      const suggestedAction = bestPeer
        ? `Route ${pa.taskType} from ${shortenModelName(pa.model)} to ${shortenModelName(bestPeer.model)}; ${domMeta.recommendedFixes[0]}`
        : domMeta.recommendedFixes[0];
      hotspots.push({
        id: `hotspot-${pa.model}-${pa.taskType}`,
        model: pa.model,
        shortModel: shortenModelName(pa.model),
        taskType: pa.taskType,
        attempts: pa.attempts,
        failed: pa.failed,
        failureRate: Number(failureRate.toFixed(3)),
        wastedTokens: pa.wastedTokens,
        dominantCause: domMeta.title,
        betterAlternative,
        suggestedAction,
      });
    }
    hotspots.sort((a, b) => (b.failed * 1000 + b.wastedTokens / 1000) - (a.failed * 1000 + a.wastedTokens / 1000));

    const modelTopCause: Record<string, string> = {};
    for (const [model, counts] of modelCauseCounts.entries()) {
      const topCat = Array.from(counts.entries()).sort((a, b) => b[1] - a[1])[0]?.[0];
      if (topCat) {
        modelTopCause[model] = (CAUSE_META[topCat] ?? CAUSE_META.other_execution_error).title;
      }
    }

    return {
      totalRuns,
      totalFailed,
      overallFailureRate: totalRuns > 0 ? Number((totalFailed / totalRuns).toFixed(3)) : 0,
      totalTokens,
      totalWastedTokens,
      wastedTokenShare: totalTokens > 0 ? Number((totalWastedTokens / totalTokens).toFixed(3)) : 0,
      rootCauses,
      hotspots: hotspots.slice(0, 10),
      modelTopCause,
    };
  }
}
