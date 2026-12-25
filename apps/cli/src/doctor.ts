import type { RookEngine } from './engine.js';
import { validateFleetConfig } from './config.js';
import { resolveFleetConfig, classifyPrompt, isLocalTailnetUrl } from './fleetRoute.js';
import { existsSync, accessSync, constants as fsConstants } from 'node:fs';
import { color } from './colors.js';
import { createBlock } from './blocks.js';
import { sandboxStatus } from '@wazir/tools';
import { isExecutableOnPath } from '@wazir/core';
import { collectHealthReport } from './health.js';
import { checkRuntimeDependencies, checkGitAvailability, checkPackageVersion, isNodeSea } from './version.js';

export type DoctorStatus = 'PASS' | 'WARN' | 'FAIL' | 'NOT INSTALLED' | 'UNAVAILABLE';

export interface DoctorCheck {
  name: string;
  status: DoctorStatus;
  message?: string;
  details?: string;
}

export interface DoctorReport {
  checks: DoctorCheck[];
  summary: { pass: number; warn: number; fail: number; notInstalled: number; unavailable: number };
}

function checkConfig(engine: RookEngine): DoctorCheck {
  try {
    const config = engine.config;
    
    if (!config.ollamaUrl && !config.lmstudioUrl && !config.mlxUrl) {
      return {
        name: 'configuration',
        status: 'WARN',
        message: 'no runtimes configured',
        details: [
          'using defaults: Ollama http://localhost:11434, LM Studio http://localhost:1234/v1',
          'set WAZIR_OLLAMA_URL / WAZIR_LMSTUDIO_URL / WAZIR_MLX_URL to point at other endpoints',
        ].join('\n'),
      };
    }
    
    return { name: 'configuration', status: 'PASS', message: 'configuration file valid' };
  } catch (error) {
    return {
      name: 'configuration',
      status: 'FAIL',
      message: 'configuration error',
      details: (error as Error).message,
    };
  }
}

export async function checkFleetRouting(engine: RookEngine): Promise<DoctorCheck[]> {
  const checks: DoctorCheck[] = [];

  // Check 1: fleet routing config
  const validation = validateFleetConfig(engine.config.fleet, { checkExecutable: true });
  const fleetCfg = resolveFleetConfig();
  const dispatchPath = fleetCfg.dispatchPath;
  const dispatchExists = existsSync(dispatchPath);
  const dispatchExecutable = dispatchExists && (process.platform === 'win32' || (() => { try { accessSync(dispatchPath, fsConstants.X_OK); return true; } catch { return false; } })());

  if (validation.errors.length > 0 || (fleetCfg.enabled && (!dispatchExists || !dispatchExecutable))) {
    checks.push({
      name: 'fleet routing config',
      status: 'FAIL',
      message: validation.errors.length > 0 ? `fleet config validation failed` : 'fleet enabled but dispatchPath missing or non-executable',
      details: [
        ...validation.errors,
        ...(fleetCfg.enabled && (!dispatchExists || !dispatchExecutable) ? [`dispatchPath: ${dispatchPath} (${dispatchExists ? 'not executable' : 'missing'})`] : []),
      ].join('\n'),
    });
  } else if (!fleetCfg.enabled && !dispatchExists) {
    checks.push({
      name: 'fleet routing config',
      status: 'WARN',
      message: 'fleet disabled and dispatchPath missing',
      details: `dispatchPath: ${dispatchPath} (not required when fleet is disabled)`,
    });
  } else {
    checks.push({
      name: 'fleet routing config',
      status: 'PASS',
      message: `built-in, ${fleetCfg.enabled ? 'enabled' : 'disabled'}, dispatch: ${fleetCfg.dispatchPath}`,
    });
  }

  // Check 2: fleet router health
  if (!isLocalTailnetUrl(fleetCfg.routerUrl)) {
    checks.push({
      name: 'fleet router health',
      status: 'FAIL',
      message: 'LOCAL_ONLY violation: routerUrl is not a local/tailnet host',
      details: `routerUrl: ${fleetCfg.routerUrl} (must be localhost, 127.0.0.1, ::1, or a known tailnet hostname)`,
    });
  } else {
    try {
      const decision = await classifyPrompt('Fix typo in README.md', { ...fleetCfg, routerTimeoutMs: Math.min(fleetCfg.routerTimeoutMs, 3000) });
      if (decision.source === 'router') {
        checks.push({
          name: 'fleet router health',
          status: 'PASS',
          message: 'router reachable and responding',
          details: `route: ${decision.route}, latency: ${decision.latencyMs} ms`,
        });
      } else {
        checks.push({
          name: 'fleet router health',
          status: 'WARN',
          message: `router unreachable (${decision.detail}); rules fallback active`,
        });
      }
    } catch (err) {
      const detail = err instanceof Error ? err.message : String(err);
      checks.push({
        name: 'fleet router health',
        status: 'WARN',
        message: `router unreachable (${detail}); rules fallback active`,
      });
    }
  }

  return checks;
}

function checkPersistence(engine: RookEngine): DoctorCheck {
  try {
    const store = (engine as any).executions?.store ?? engine.store;
    const storePath = store?.path ?? store?.file;
    
    if (!storePath) {
      return { name: 'persistence', status: 'PASS', message: 'in-memory store active' };
    }
    
    return { name: 'persistence', status: 'PASS', message: `persistent storage at ${storePath}` };
  } catch (error) {
    return {
      name: 'persistence',
      status: 'FAIL',
      message: 'persistence error',
      details: (error as Error).message,
    };
  }
}

function checkControlPlane(engine: RookEngine): DoctorCheck {
  try {
    const computers = engine.computers.list();
    
    if (computers.length === 0) {
      return { name: 'control plane', status: 'WARN', message: 'no computers registered' };
    }
    
    const onlineComputers = engine.computers.listOnline();
    
    return {
      name: 'control plane',
      status: onlineComputers.length > 0 ? 'PASS' : 'UNAVAILABLE',
      message: `${onlineComputers.length}/${computers.length} computer(s) online`,
    };
  } catch (error) {
    return {
      name: 'control plane',
      status: 'FAIL',
      message: 'control plane error',
      details: (error as Error).message,
    };
  }
}

function checkWorker(engine: RookEngine): DoctorCheck {
  try {
    const worker = engine.worker;
    
    if (!worker.isRunning) {
      return { name: 'worker', status: 'WARN', message: 'worker not running' };
    }
    
    const status = worker.info.status === 'online' ? 'PASS' : 'UNAVAILABLE';
    
    return {
      name: 'worker',
      status,
      message: `${worker.id} on ${worker.computerId}`,
      details: `runtimes: ${worker.info.runtimes.join(', ')}, models: ${worker.info.models.length}`,
    };
  } catch (error) {
    return {
      name: 'worker',
      status: 'FAIL',
      message: 'worker error',
      details: (error as Error).message,
    };
  }
}

function checkComputerRegistration(engine: RookEngine): DoctorCheck {
  try {
    const computerId = process.env.WAZIR_COMPUTER_ID ?? 'local';
    const computer = engine.computers.get(computerId);
    
    if (!computer) {
      return { name: 'computer registration', status: 'NOT INSTALLED', message: `computer ${computerId} not registered` };
    }
    
    const status = computer.status === 'online' ? 'PASS' : 'UNAVAILABLE';
    
    return {
      name: 'computer registration',
      status,
      message: `${computer.id}: ${computer.name}`,
      details: `${computer.runtimes.length} runtimes, ${computer.models.length} models`,
    };
  } catch (error) {
    return {
      name: 'computer registration',
      status: 'FAIL',
      message: 'registration error',
      details: (error as Error).message,
    };
  }
}

function checkRuntimeConnectivity(engine: RookEngine): DoctorCheck {
  try {
    const discovered = engine.discovered;
    
    if (discovered.length === 0) {
      return { name: 'runtime connectivity', status: 'NOT INSTALLED', message: 'no runtimes discovered' };
    }
    
    const healthyCount = discovered.filter((r) => r.health === 'healthy').length;
    const totalCount = discovered.length;
    
    if (healthyCount === 0) {
      return {
        name: 'runtime connectivity',
        status: 'UNAVAILABLE',
        message: 'all runtimes unavailable',
        details: [
          ...discovered.map((r) => `  ${r.id}: ${r.health}`),
          'start a local runtime (e.g. `ollama serve`, or the LM Studio server), then re-run `wa doctor`',
        ].join('\n'),
      };
    }
    
    return {
      name: 'runtime connectivity',
      status: healthyCount === totalCount ? 'PASS' : 'WARN',
      message: `${healthyCount}/${totalCount} runtime(s) healthy`,
      details: discovered.map((r) => `  ${r.id}: ${r.health}`).join('\n'),
    };
  } catch (error) {
    return {
      name: 'runtime connectivity',
      status: 'FAIL',
      message: 'connectivity check error',
      details: (error as Error).message,
    };
  }
}

/**
 * The only doctor check that makes a live network call to a hosted provider
 * (via `RuntimeAdapter.healthCheck()`, not `ProviderAuthAdapter.status()` —
 * see hostedProviders.ts's docstring on why `status()` stays network-free
 * everywhere else). Only probes providers that are actually authenticated;
 * an unauthenticated provider is reported as NOT INSTALLED without a wasted
 * network round-trip.
 */
async function checkHostedProviders(engine: RookEngine): Promise<DoctorCheck> {
  try {
    const entries = Array.from(engine.hostedAdapters.entries());
    const authenticated: typeof entries = [];
    for (const entry of entries) {
      const status = await entry[1].status();
      if (status.authenticated) authenticated.push(entry);
    }

    if (authenticated.length === 0) {
      return {
        name: 'hosted providers',
        status: 'NOT INSTALLED',
        message: 'no hosted providers authenticated',
        details: 'run `wa auth login <provider>` or set NVIDIA_API_KEY to enable Anthropic/OpenAI/Google/NVIDIA routing',
      };
    }

    const results = await Promise.all(authenticated.map(async ([id, adapter]) => [id, await adapter.healthCheck()] as const));
    for (const [id, h] of results) {
      engine.runtimes?.update?.(id, { health: h.status });
    }
    const healthy = results.filter(([, h]) => h.status === 'healthy');

    return {
      name: 'hosted providers',
      status: healthy.length === results.length ? 'PASS' : healthy.length > 0 ? 'WARN' : 'UNAVAILABLE',
      message: `${healthy.length}/${results.length} authenticated provider(s) reachable`,
      details: results.map(([id, h]) => `  ${id}: ${h.status}${h.message ? ` (${h.message})` : ''}`).join('\n'),
    };
  } catch (error) {
    return {
      name: 'hosted providers',
      status: 'FAIL',
      message: 'hosted provider check error',
      details: (error as Error).message,
    };
  }
}

function checkModelAvailability(engine: RookEngine): DoctorCheck {
  try {
    if (engine.lifecycle) {
      const readiness = engine.lifecycle.getReadiness();
      if (readiness.installedCount === 0) {
        return { name: 'model availability', status: 'NOT INSTALLED', message: 'no models registered' };
      }
      const regCount = readiness.registeredCount ?? readiness.installedCount;
      const availCount = readiness.availableCount ?? readiness.installedCount;
      const localCount = readiness.localLoadedCount ?? 0;
      const status = availCount > 0 ? 'PASS' : 'WARN';
      return {
        name: 'model availability',
        status,
        message: `${regCount} model(s) registered, ${availCount} available, ${localCount} locally loaded (${readiness.readyCount} ready)`,
        details: `${readiness.readyGenerativeModels.length} ready generative models, ${readiness.unloadedEligibleModels.length} unloaded eligible`,
      };
    }

    const models = engine.models ? engine.models.list() : [];
    if (models.length === 0) {
      return {
        name: 'model availability',
        status: 'NOT INSTALLED',
        message: 'no models registered',
      };
    }

    return {
      name: 'model availability',
      status: 'PASS',
      message: `${models.length} model(s) registered`,
      details: models.map((m) => `  ${m.id} (${m.provider})`).join('\n'),
    };
  } catch (error) {
    return {
      name: 'model availability',
      status: 'FAIL',
      message: 'model availability check error',
      details: (error as Error).message,
    };
  }
}

function checkRequiredPermissions(engine: RookEngine): DoctorCheck {
  try {
    const policy = engine.policy;
    
    if (!policy || !policy.rules) {
      return { name: 'required permissions', status: 'WARN', message: 'no policy rules defined' };
    }
    
    return {
      name: 'required permissions',
      status: 'PASS',
      message: `${policy.rules.length} rule(s) configured`,
    };
  } catch (error) {
    return {
      name: 'required permissions',
      status: 'FAIL',
      message: 'permission check error',
      details: (error as Error).message,
    };
  }
}

function checkSchedulerReadiness(engine: RookEngine): DoctorCheck {
  try {
    const scheduler = engine.scheduler;
    
    if (!scheduler) {
      return { name: 'scheduler readiness', status: 'FAIL', message: 'scheduler not available' };
    }
    
    return {
      name: 'scheduler readiness',
      status: 'PASS',
      message: 'scheduler ready for planning',
    };
  } catch (error) {
    return {
      name: 'scheduler readiness',
      status: 'FAIL',
      message: 'scheduler error',
      details: (error as Error).message,
    };
  }
}

function checkSecurity(engine: RookEngine): DoctorCheck {
  try {
    const allowUnauthenticated = process.env.WAZIR_ALLOW_UNAUTHENTICATED === '1';
    const hasApiToken = Boolean(process.env.WAZIR_API_TOKEN ?? engine.config.apiToken);
    const hasRegToken = Boolean(process.env.WAZIR_REGISTRATION_TOKEN ?? engine.config.registrationToken);
    const childEnv = process.env.WAZIR_CHILD_ENV;

    const details: string[] = [];
    if (childEnv) {
      details.push(`WAZIR_CHILD_ENV: configured (${childEnv.split(',').filter(Boolean).length} additional variable(s) passed to tool processes)`);
    } else {
      details.push('WAZIR_CHILD_ENV: not set (tool processes inherit minimal default environment: PATH, HOME, TMPDIR, USER)');
    }

    if (allowUnauthenticated) {
      return {
        name: 'api security & tokens',
        status: 'WARN',
        message: 'unauthenticated access enabled (WAZIR_ALLOW_UNAUTHENTICATED=1)',
        details: [
          ...details,
          'Warning: cluster accepts unauthenticated requests from loopback/local clients.',
          'For production deployments, unset WAZIR_ALLOW_UNAUTHENTICATED and configure WAZIR_API_TOKEN and WAZIR_REGISTRATION_TOKEN.',
        ].join('\n'),
      };
    }

    if (!hasApiToken && !hasRegToken) {
      return {
        name: 'api security & tokens',
        status: 'WARN',
        message: 'no cluster tokens configured',
        details: [
          ...details,
          'Neither WAZIR_API_TOKEN nor WAZIR_REGISTRATION_TOKEN is set.',
          'API endpoints and worker registrations will reject unauthenticated calls.',
          'Set WAZIR_API_TOKEN (operator), WAZIR_API_VIEWER_TOKEN (viewer), and WAZIR_REGISTRATION_TOKEN in your environment.',
        ].join('\n'),
      };
    }

    return {
      name: 'api security & tokens',
      status: 'PASS',
      message: 'cluster tokens configured',
      details: [
        ...details,
        `API operator token: ${hasApiToken ? 'configured' : 'not set'}`,
        `Registration token: ${hasRegToken ? 'configured' : 'not set'}`,
      ].join('\n'),
    };
  } catch (error) {
    return {
      name: 'api security & tokens',
      status: 'FAIL',
      message: 'security check error',
      details: (error as Error).message,
    };
  }
}

function checkSandbox(): DoctorCheck {
  try {
    const status = sandboxStatus();
    if (status.mode !== 'none') {
      return {
        name: 'tool sandbox',
        status: 'PASS',
        message: `tool processes run under ${status.mode}${status.mode === 'bwrap' ? (status.seccomp ? ' + seccomp' : ' (seccomp off)') : ''}`,
        details: 'Project directory writable, home directory masked (toolchains only), private /tmp, network per policy.',
      };
    }
    if (status.required) {
      return {
        name: 'tool sandbox',
        status: 'FAIL',
        message: `required (WAZIR_SANDBOX=${status.requested}) but unavailable — tool processes will be refused`,
        details: `${status.reason ?? 'no backend'}. See docs/sandbox.md.`,
      };
    }
    if (status.requested === 'none') {
      return {
        name: 'tool sandbox',
        status: 'WARN',
        message: 'disabled (WAZIR_SANDBOX=none)',
        details: 'Tool processes run directly on the host. Unset WAZIR_SANDBOX to use bwrap/sandbox-exec when available.',
      };
    }
    return {
      name: 'tool sandbox',
      status: 'WARN',
      message: 'unavailable — tool processes run directly on the host',
      details: `${status.reason ?? 'no backend'}. See docs/sandbox.md; set WAZIR_SANDBOX=required to fail closed instead.`,
    };
  } catch (error) {
    return { name: 'tool sandbox', status: 'FAIL', message: 'sandbox probe error', details: (error as Error).message };
  }
}

function checkRuntimeModelHealth(engine: RookEngine): DoctorCheck {
  try {
    const report = collectHealthReport(engine);
    const errors = report.diagnostics.filter((d) => d.severity === 'error');
    const warnings = report.diagnostics.filter((d) => d.severity === 'warning');
    const lines = report.diagnostics.map((d) => `${d.code}: ${d.subject.id} — ${d.reason}`);
    if (report.diagnostics.some((d) => d.code === 'RUNTIME_UNREACHABLE')) {
      lines.push('unreachable runtimes: start them or override their URL with WAZIR_OLLAMA_URL / WAZIR_LMSTUDIO_URL');
    }
    const details = lines.join('\n') || undefined;
    return {
      name: 'runtime & model health',
      status: errors.length ? 'FAIL' : warnings.length ? 'WARN' : 'PASS',
      message: errors.length || warnings.length
        ? `${errors.length} error(s), ${warnings.length} warning(s); run \`wa models health --detail\``
        : report.diagnostics.length
          ? `healthy (${report.diagnostics.length} non-fatal advisory note(s))`
          : 'no problems classified',
      details,
    };
  } catch (error) {
    return { name: 'runtime & model health', status: 'FAIL', message: 'health projection error', details: (error as Error).message };
  }
}

/** External agents, from cached preflight results only: doctor stays fast and spends no quota. */
async function checkExternalAgents(engine: RookEngine): Promise<DoctorCheck> {
  // Like every other check, report a failure instead of throwing: one broken check must not
  // take down the whole doctor report.
  try {
    return await checkExternalAgentsUnsafe(engine);
  } catch (error) {
    return { name: 'external agents', status: 'UNAVAILABLE', message: 'agent registry unavailable', details: (error as Error).message };
  }
}

async function checkExternalAgentsUnsafe(engine: RookEngine): Promise<DoctorCheck> {
  const { externalAgentNames, loadPreflightCache } = await import('./agentPreflight.js');
  const { isPreflightFresh } = await import('@wazir/agents');
  const names = externalAgentNames(engine);
  if (names.length === 0) return { name: 'external agents', status: 'NOT INSTALLED', message: 'no external agent CLIs found' };
  const cache = loadPreflightCache();
  const rows = names.map((n) => ({ n, r: cache[n] && isPreflightFresh(cache[n]) ? cache[n] : undefined }));
  const ready = rows.filter((x) => x.r?.status === 'READY').length;
  const bad = rows.filter((x) => x.r && x.r.status !== 'READY');
  const unchecked = rows.filter((x) => !x.r).map((x) => x.n);
  const details = [
    ...rows.filter((x) => x.r).map((x) => `${x.n}: ${x.r!.status}${x.r!.status === 'READY' ? '' : ` — ${x.r!.detail}`}`),
    ...(unchecked.length ? [`not checked recently: ${unchecked.join(', ')} (run \`wa agents check\`)`] : []),
  ].join('\n');
  return {
    name: 'external agents',
    status: bad.length ? 'WARN' : unchecked.length ? 'WARN' : 'PASS',
    message: `${ready}/${names.length} ready`,
    details,
  };
}

function checkLocalContextWindow(engine: RookEngine): DoctorCheck {
  try {
    const models = engine.models?.list?.() ?? [];
    const localModels = models.filter(
      (m) => !m.embedding && (m.local === true || m.provider === 'mlx' || m.provider === 'ollama' || m.provider === 'lmstudio'),
    );
    if (localModels.length === 0) {
      return {
        name: 'local context window',
        status: 'PASS',
        message: 'no local coding models subject to 16k floor',
      };
    }
    const MIN_RECOMMENDED_CTX = 16_384;
    const instances = engine.models?.listInstances?.() ?? [];
    const instanceByModel = new Map<string, number>();
    for (const inst of instances) {
      if (typeof inst.contextTokens === 'number' && inst.contextTokens > 0) {
        const prev = instanceByModel.get(inst.modelId);
        if (prev === undefined || inst.contextTokens < prev) {
          instanceByModel.set(inst.modelId, inst.contextTokens);
        }
      }
    }
    const undersized = localModels
      .map((m) => {
        const effective = instanceByModel.get(m.id) ?? m.configuredContext ?? m.contextMax;
        return { model: m, effective, advertised: m.contextMax };
      })
      .filter((entry) => typeof entry.effective === 'number' && entry.effective > 0 && entry.effective < MIN_RECOMMENDED_CTX);
    if (undersized.length > 0) {
      return {
        name: 'local context window',
        status: 'WARN',
        message: `${undersized.length} local model(s) below 16k effective context floor (risk of multi-tool truncation)`,
        details: [
          ...undersized.map((u) => `${u.model.id} (${u.model.provider}): allocated=${u.effective}, advertised=${u.advertised ?? 'unknown'} (< ${MIN_RECOMMENDED_CTX})`),
          'Fix (Ollama): create a Modelfile with `PARAMETER num_ctx 32768` or set `OLLAMA_CONTEXT_LENGTH=32768`.',
          'Fix (LM Studio): set Context Length >= 32768 in model load settings.',
        ].join('\n'),
      };
    }
    return {
      name: 'local context window',
      status: 'PASS',
      message: `${localModels.length} local model(s) meet >= 16k context window floor`,
    };
  } catch (error) {
    return {
      name: 'local context window',
      status: 'WARN',
      message: 'unable to inspect model context windows',
      details: (error as Error).message,
    };
  }
}

function checkOptionalCapabilities(engine: RookEngine): DoctorCheck {
  try {
    const sea = isNodeSea();
    const secretBackend = engine.secretBroker?.backendName ?? (sea ? 'encrypted-file' : 'unknown');
    let nodePtyAvailable = false;
    if (!sea) {
      try {
        require.resolve('node-pty');
        nodePtyAvailable = true;
      } catch {
        nodePtyAvailable = false;
      }
    }
    const ptyStatus = nodePtyAvailable ? 'node-pty (native)' : 'pipe/python-pty fallback';
    const packagingMode = sea ? 'standalone-sea' : 'node-runtime';
    const rgFound = isExecutableOnPath('rg');
    const qwenFound = isExecutableOnPath('qwen');
    return {
      name: 'optional native capabilities',
      status: 'PASS',
      message: `secrets=${secretBackend}, pty=${ptyStatus}, rg=${rgFound ? 'installed' : 'fallback'}, qwen-acp=${qwenFound ? 'available' : 'optional'}`,
      details: [
        `Secret storage backend: ${secretBackend} (@napi-rs/keyring optional native addon ${secretBackend === 'os-keychain' ? 'active' : 'gracefully degraded to AES-256-GCM encrypted file store'})`,
        `PTY backend: ${ptyStatus}`,
        `Fast search (ripgrep): ${rgFound ? 'rg found on PATH' : 'Node recursive search fallback active'}`,
        `Qwen ACP harness: ${qwenFound ? 'qwen binary detected (`qwen --acp` delegation available)' : 'not installed (native WazirQwenAgent active across all 6 runtimes)'}`,
        `Executable packaging: ${packagingMode} (launched via wa / wazir)`,
      ].join('\n'),
    };
  } catch (error) {
    return {
      name: 'optional native capabilities',
      status: 'WARN',
      message: 'capability probe degraded',
      details: (error as Error).message,
    };
  }
}

export async function doctor(engine: RookEngine): Promise<DoctorReport> {
  const checks: DoctorCheck[] = [
    checkPackageVersion(),
    ...(await checkFleetRouting(engine)),
    checkRuntimeDependencies(),
    checkGitAvailability(),
    checkConfig(engine),
    checkPersistence(engine),
    checkControlPlane(engine),
    checkWorker(engine),
    checkComputerRegistration(engine),
    checkRuntimeConnectivity(engine),
    await checkHostedProviders(engine),
    checkModelAvailability(engine),
    checkLocalContextWindow(engine),
    checkRuntimeModelHealth(engine),
    checkRequiredPermissions(engine),
    checkSchedulerReadiness(engine),
    checkSecurity(engine),
    checkSandbox(),
    checkOptionalCapabilities(engine),
    await checkExternalAgents(engine),
  ];
  
  const summary = {
    pass: checks.filter((c) => c.status === 'PASS').length,
    warn: checks.filter((c) => c.status === 'WARN').length,
    fail: checks.filter((c) => c.status === 'FAIL').length,
    notInstalled: checks.filter((c) => c.status === 'NOT INSTALLED').length,
    unavailable: checks.filter((c) => c.status === 'UNAVAILABLE').length,
  };
  
  return { checks, summary };
}

export function doctorCommand(options: { json?: boolean } = {}): Promise<{ code: number; output: string }> {
  return new Promise(async (resolve) => {
    let finish: Awaited<ReturnType<typeof createBlock>>['finish'] | undefined;
    try {
      const { createEngine } = require('./engine.js');
      const engine = await createEngine();

      ({ finish } = await createBlock(engine, 'doctor', []));

      const report = await doctor(engine);
      if (options.json) {
        const hasFailures = report.summary.fail > 0;
        const output = JSON.stringify({ ...report, health: collectHealthReport(engine) }, null, 2);
        await finish?.(hasFailures ? 'failed' : 'success', { stdout: output, exitCode: hasFailures ? 1 : 0 });
        resolve({ code: hasFailures ? 1 : 0, output });
        return;
      }
    
    const lines: string[] = [];
    lines.push(color.bold('Wazir Doctor'));
    lines.push('');
    
    for (const check of report.checks) {
      const statusSymbol =
        check.status === 'PASS' ? color.green('✓') :
        check.status === 'WARN' ? color.yellow('⚠') :
        check.status === 'FAIL' ? color.red('✗') :
        check.status === 'NOT INSTALLED' ? color.blue('○') :
        color.gray('•');
      
      lines.push(`${statusSymbol} ${check.name}`);
      
      if (check.message) {
        const msgColor =
          check.status === 'PASS' ? color.green :
          check.status === 'WARN' ? color.yellow :
          check.status === 'FAIL' ? color.red :
          check.status === 'NOT INSTALLED' ? color.blue :
          color.gray;
        
        lines.push(`  ${msgColor(check.message)}`);
      }
      
      if (check.details && typeof check.details === 'string') {
        for (const detail of check.details.split('\n')) {
          lines.push(color.gray(`    ${detail}`));
        }
      }
    }
    
    lines.push('');
    lines.push(color.bold('Summary:'));
    lines.push(`  ${color.green(`✓ ${report.summary.pass} passed`)}`);
    
    if (report.summary.warn > 0) {
      lines.push(`  ${color.yellow(`⚠ ${report.summary.warn} warnings`)}`);
    }
    
    if (report.summary.fail > 0) {
      lines.push(`  ${color.red(`✗ ${report.summary.fail} failures`)}`);
    }
    
    if (report.summary.notInstalled > 0) {
      lines.push(`  ${color.blue(`○ ${report.summary.notInstalled} not installed`)}`);
    }
    
    if (report.summary.unavailable > 0) {
      lines.push(`  ${color.gray(`• ${report.summary.unavailable} unavailable`)}`);
    }
    
    const hasFailures = report.summary.fail > 0;
    
    await finish?.(hasFailures ? 'failed' : 'success', { stdout: lines.join('\n'), exitCode: hasFailures ? 1 : 0 });
    resolve({ code: hasFailures ? 1 : 0, output: lines.join('\n') });
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    await finish?.('failed', { stdout: color.red(`doctor failed: ${message}`), exitCode: 2 });
    resolve({ code: 2, output: color.red(`doctor failed: ${message}`) });
  }
});
}
