import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { sanitizeUntrustedOutput } from '@wazir/shared';
import type { ControlCenterStore, LlmLogRecord } from './controlCenterStore.js';
import type { CanonicalIdentityService } from './canonicalIdentityService.js';
import { classifyFailureError } from './failureDiagnosticsService.js';
import {
  type CommandExecutor,
  readBoundedTail,
  runHardenedSshCommand,
} from './fleetSecurityGuard.js';

export interface LogCollectionMachineStatus {
  machineId: string;
  sshAlias?: string;
  reachable: boolean;
  sourcesFound: number;
  ingestedCount: number;
  error?: string;
}

export interface LogCollectionResult {
  collectedAt: string;
  machinesScanned: number;
  remoteMachinesAttempted: number;
  remoteMachinesSucceeded: number;
  ingestedCount: number;
  sources: string[];
  machineStatuses: LogCollectionMachineStatus[];
  stats: ReturnType<ControlCenterStore['getLlmLogStats']>;
}

const REMOTE_LOG_COLLECTOR_SCRIPT = [
  'sh -c \'',
  'emit() { echo "===WAZIR_LOG:$1:$2==="; tail -n 120 "$3" 2>/dev/null || true; };',
  'if command -v journalctl >/dev/null 2>&1; then',
  '  echo "===WAZIR_LOG:ollama:journalctl:ollama==="; journalctl -u ollama --no-pager -n 120 -o short-iso 2>/dev/null || true;',
  '  echo "===WAZIR_LOG:vllm:journalctl:vllm==="; journalctl -u vllm --no-pager -n 80 -o short-iso 2>/dev/null || true;',
  '  echo "===WAZIR_LOG:llamacpp:journalctl:llama-server==="; journalctl -u llama-server --no-pager -n 80 -o short-iso 2>/dev/null || true;',
  'fi;',
  '[ -f "$HOME/.ollama/logs/server.log" ] && emit ollama "$HOME/.ollama/logs/server.log" "$HOME/.ollama/logs/server.log";',
  '[ -f "/var/log/ollama/server.log" ] && emit ollama "/var/log/ollama/server.log" "/var/log/ollama/server.log";',
  'for d in "$HOME/.lmstudio/server-logs" "$HOME/.cache/lm-studio/server-logs"; do',
  '  if [ -d "$d" ]; then f=$(ls -t "$d"/*.log 2>/dev/null | head -n 1); [ -n "$f" ] && emit lmstudio "$f" "$f"; fi;',
  'done;',
  'for p in /tmp/mlx*.log "$HOME"/mlx*.log "$HOME/Library/Logs"/*mlx*.log /tmp/vllm*.log /tmp/llama*.log; do',
  '  [ -f "$p" ] && case "$p" in *mlx*) emit mlx "$p" "$p";; *vllm*) emit vllm "$p" "$p";; *) emit llamacpp "$p" "$p";; esac;',
  'done;',
  'if [ -d "$HOME/.wazir/logs" ]; then f=$(ls -t "$HOME/.wazir/logs"/*.log 2>/dev/null | head -n 1); [ -n "$f" ] && emit wazir "$f" "$f"; fi',
  '\'',
].join(' ');

const GIN_RE = /^\[GIN\]\s+(\d{4})\/(\d{2})\/(\d{2})\s+-\s+(\d{2}:\d{2}:\d{2})\s+\|\s+(\d{3})\s+\|\s+([\d.]+)\s*(µs|us|ms|s)\s+\|\s+([^|]+)\|\s+(\S+)\s+"([^"]+)"/;
const SLOG_RE = /time=(\S+)\s+level=(\w+)(?:.*?msg="([^"]*)")?/;
const TIMING_RE = /slot\s+print_timing:.*?eval time\s*=\s*([\d.]+)\s*ms\s*\/\s*(\d+)\s+tokens.*?([\d.]+)\s+tokens per second/i;
const ISO_TS_RE = /^(\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:?\d{2})?)/;
const MODEL_MENTION_RE = /\bmodel[=:\s]+["']?([a-zA-Z0-9._:/@-]{3,100})["']?/i;
const HTTP_STATUS_RE = /\bstatus[=:\s]+(\d{3})\b/i;

function toMs(val: number, unit: string): number {
  const u = unit.toLowerCase();
  if (u === 's') return Number((val * 1000).toFixed(2));
  if (u === 'µs' || u === 'us') return Number((val / 1000).toFixed(3));
  return Number(val.toFixed(2));
}

function classifyLogCategory(level: 'info' | 'warn' | 'error', message: string): string | null {
  if (level !== 'error') return null;
  if (/out of memory|cuda out of memory|metal.*oom|\boom\b|alloc.*failed/i.test(message)) {
    return 'gpu_oom';
  }
  if (/model\s+'[^']+'\s+not found|pull model manifest|file does not exist/i.test(message)) {
    return 'model_not_found';
  }
  if (/llama runner process has terminated|segmentation fault|\bSIGKILL\b|exit status/i.test(message)) {
    return 'runner_crash';
  }
  return classifyFailureError(message);
}

export function parseLlmLogLines(
  rawText: string,
  ctx: {
    machineId: string;
    runtime: string;
    sourcePath: string;
    sourceKind: 'local_file' | 'remote_ssh';
  },
): LlmLogRecord[] {
  const records: LlmLogRecord[] = [];
  const ingestedAt = new Date().toISOString();
  const lines = rawText.split(/\r?\n/);

  for (const rawLine of lines) {
    const clean = sanitizeUntrustedOutput(rawLine).trim();
    if (!clean) continue;

    let timestamp = ingestedAt;
    let level: 'info' | 'warn' | 'error' = 'info';
    let httpStatus: number | null = null;
    let latencyMs: number | null = null;
    let tokens: number | null = null;
    let tps: number | null = null;
    let modelId: string | null = null;

    const gin = clean.match(GIN_RE);
    if (gin) {
      timestamp = `${gin[1]}-${gin[2]}-${gin[3]}T${gin[4]}Z`;
      httpStatus = Number(gin[5]);
      latencyMs = toMs(Number(gin[6]), gin[7]!);
      if (httpStatus >= 500) level = 'error';
      else if (httpStatus >= 400) level = 'warn';
    } else {
      const slog = clean.match(SLOG_RE);
      if (slog) {
        timestamp = slog[1]!;
        const lvl = slog[2]!.toLowerCase();
        level = lvl === 'error' || lvl === 'fatal' ? 'error' : (lvl === 'warn' || lvl === 'warning' ? 'warn' : 'info');
      } else {
        const tsMatch = clean.match(ISO_TS_RE);
        if (tsMatch) {
          timestamp = tsMatch[1]!.replace(' ', 'T');
        }
        if (/\b(ERROR|CRITICAL|FATAL|Traceback|OOM|OutOfMemory|segmentation fault|exit status)\b/i.test(clean)) {
          level = 'error';
        } else if (/\b(WARN|WARNING)\b/i.test(clean)) {
          level = 'warn';
        }
      }

      const timing = clean.match(TIMING_RE);
      if (timing) {
        latencyMs = Number(timing[1]);
        tokens = Number(timing[2]);
        tps = Number(timing[3]);
      }
    }

    const modelMatch = clean.match(MODEL_MENTION_RE);
    if (modelMatch) {
      modelId = modelMatch[1]!;
    }
    if (httpStatus === null) {
      const statusMatch = clean.match(HTTP_STATUS_RE);
      if (statusMatch) {
        httpStatus = Number(statusMatch[1]);
      }
    }

    const category = classifyLogCategory(level, clean);
    const idSeed = `${ctx.machineId}:${ctx.sourcePath}:${timestamp}:${clean}`;
    const id = `llmlog-${crypto.createHash('sha256').update(idSeed).digest('hex').slice(0, 16)}`;

    records.push({
      id,
      machine_id: ctx.machineId,
      runtime: ctx.runtime,
      source_path: ctx.sourcePath,
      source_kind: ctx.sourceKind,
      level,
      timestamp,
      model_id: modelId,
      http_status: httpStatus,
      latency_ms: latencyMs,
      tokens,
      tps,
      message: clean.slice(0, 1000),
      category,
      ingested_at: ingestedAt,
    });
  }

  return records;
}

export class FleetLogCollectorService {
  private readonly homeDir: string;
  private readonly wazirHome: string;
  private readonly extraLogPaths: string[];
  private readonly sshConfigAliases?: Set<string>;
  private readonly executor?: CommandExecutor;

  constructor(
    private readonly store: ControlCenterStore,
    private readonly identity: CanonicalIdentityService,
    opts: {
      wazirHome?: string;
      homeDir?: string;
      extraLogPaths?: string[];
      sshConfigAliases?: Set<string>;
      executor?: CommandExecutor;
    } = {},
  ) {
    this.homeDir = opts.homeDir || os.homedir();
    this.wazirHome = opts.wazirHome || process.env.WAZIR_HOME || path.join(this.homeDir, '.wazir');
    this.extraLogPaths = opts.extraLogPaths ?? [];
    this.sshConfigAliases = opts.sshConfigAliases;
    this.executor = opts.executor;
  }

  private discoverLocalLogSources(): Array<{ runtime: string; filePath: string }> {
    const found: Array<{ runtime: string; filePath: string }> = [];
    const seen = new Set<string>();
    const addFile = (runtime: string, filePath: string) => {
      if (!filePath || seen.has(filePath)) return;
      try {
        if (fs.existsSync(filePath) && fs.statSync(filePath).isFile()) {
          seen.add(filePath);
          found.push({ runtime, filePath });
        }
      } catch {
        // ignore
      }
    };

    const addNewestInDir = (runtime: string, dirPath: string, filterFn?: (name: string) => boolean) => {
      try {
        if (!fs.existsSync(dirPath)) return;
        const files = fs.readdirSync(dirPath, { withFileTypes: true })
          .filter((e) => e.isFile() && e.name.endsWith('.log') && (!filterFn || filterFn(e.name)))
          .map((e) => {
            const full = path.join(dirPath, e.name);
            return { full, mtime: fs.statSync(full).mtimeMs };
          })
          .sort((a, b) => b.mtime - a.mtime);
        if (files[0]) addFile(runtime, files[0].full);
      } catch {
        // ignore
      }
    };

    // Ollama
    addFile('ollama', path.join(this.homeDir, '.ollama/logs/server.log'));
    addFile('ollama', path.join(this.homeDir, '.ollama/logs/app.log'));
    addFile('ollama', '/var/log/ollama/server.log');
    addFile('ollama', '/var/log/ollama.log');
    if (process.env.LOCALAPPDATA) {
      addFile('ollama', path.join(process.env.LOCALAPPDATA, 'Ollama', 'server.log'));
    }

    // LM Studio
    addNewestInDir('lmstudio', path.join(this.homeDir, '.lmstudio/server-logs'));
    addNewestInDir('lmstudio', path.join(this.homeDir, '.cache/lm-studio/server-logs'));
    addNewestInDir('lmstudio', path.join(this.homeDir, 'Library/Logs/LM Studio'));

    // MLX / vLLM / llama.cpp
    addNewestInDir('mlx', '/tmp', (n) => n.startsWith('mlx'));
    addNewestInDir('mlx', path.join(this.homeDir, 'Library/Logs'), (n) => n.toLowerCase().includes('mlx'));
    addNewestInDir('vllm', '/tmp', (n) => n.startsWith('vllm'));
    addNewestInDir('vllm', '/var/log', (n) => n.startsWith('vllm'));
    addNewestInDir('llamacpp', '/tmp', (n) => n.startsWith('llama'));
    addNewestInDir('llamacpp', '/var/log', (n) => n.startsWith('llama'));

    // Wazir logs
    addNewestInDir('wazir', path.join(this.wazirHome, 'logs'));

    const envPaths = (process.env.WAZIR_LLM_LOG_PATHS ?? '')
      .split(':')
      .map((s) => s.trim())
      .filter(Boolean);
    for (const p of [...envPaths, ...this.extraLogPaths]) {
      const lower = p.toLowerCase();
      const runtime = lower.includes('mlx') ? 'mlx' : lower.includes('lmstudio') || lower.includes('lm-studio') ? 'lmstudio' : lower.includes('vllm') ? 'vllm' : lower.includes('wazir') ? 'wazir' : 'ollama';
      addFile(runtime, p);
    }

    return found;
  }

  private getAllowedSshAliases(fleetMachines: Array<{ sshAlias?: string }>): Set<string> {
    const allowed = new Set<string>(this.sshConfigAliases ?? []);
    for (const m of fleetMachines) {
      if (m.sshAlias) allowed.add(m.sshAlias);
    }
    const sshConfigPath = path.join(this.homeDir, '.ssh', 'config');
    try {
      if (fs.existsSync(sshConfigPath)) {
        const lines = fs.readFileSync(sshConfigPath, 'utf8').split(/\r?\n/);
        for (const line of lines) {
          const trimmed = line.trim();
          if (trimmed.toLowerCase().startsWith('host ')) {
            for (const token of trimmed.slice(5).trim().split(/\s+/)) {
              if (token && !token.includes('*') && !token.includes('?')) {
                allowed.add(token);
              }
            }
          }
        }
      }
    } catch {
      // ignore
    }
    return allowed;
  }

  async collectLogs(opts: {
    machineId?: string;
    includeRemote?: boolean;
    tailLines?: number;
    timeoutMs?: number;
  } = {}): Promise<LogCollectionResult> {
    const tailLines = Math.max(10, Math.min(1000, Math.floor(Number(opts.tailLines ?? 200) || 200)));
    const includeRemote = opts.includeRemote ?? false;
    const { machines } = this.identity.getCanonicalFleet();
    const sources: string[] = [];
    const machineStatuses: LogCollectionMachineStatus[] = [];
    let ingestedCount = 0;
    let remoteMachinesAttempted = 0;
    let remoteMachinesSucceeded = 0;

    // 1. Local machine logs
    const localMachineId = machines.find((m) => m.id === 'm5pro' || m.address === '127.0.0.1')?.id ?? 'local';
    if (!opts.machineId || opts.machineId === 'all' || opts.machineId === localMachineId) {
      const localSources = this.discoverLocalLogSources();
      let localIngested = 0;
      for (const src of localSources) {
        try {
          const tail = readBoundedTail(src.filePath, 256 * 1024, tailLines);
          if (!tail) continue;
          const records = parseLlmLogLines(tail, {
            machineId: localMachineId,
            runtime: src.runtime,
            sourcePath: src.filePath,
            sourceKind: 'local_file',
          });
          if (records.length > 0) {
            localIngested += this.store.upsertLlmLogs(records);
            sources.push(`${localMachineId}:${src.filePath}`);
          }
        } catch {
          // ignore unreadable log
        }
      }
      ingestedCount += localIngested;
      machineStatuses.push({
        machineId: localMachineId,
        reachable: true,
        sourcesFound: localSources.length,
        ingestedCount: localIngested,
      });
    }

    // 2. Remote machines via hardened SSH
    if (includeRemote) {
      const allowedAliases = this.getAllowedSshAliases(machines);
      const targets = machines.filter((m) => {
        if (!m.sshAlias) return false;
        if (m.address === '127.0.0.1' || m.id === 'm5pro') return false;
        if (opts.machineId && opts.machineId !== 'all' && m.id !== opts.machineId) return false;
        return true;
      });

      const remoteResults = await Promise.all(
        targets.map(async (m): Promise<LogCollectionMachineStatus> => {
          remoteMachinesAttempted += 1;
          try {
            const res = await runHardenedSshCommand(m.sshAlias!, REMOTE_LOG_COLLECTOR_SCRIPT, {
              allowedAliases,
              timeoutMs: opts.timeoutMs ?? 8000,
              executor: this.executor,
            });
            if (res.exitCode !== 0 && !res.stdout.trim()) {
              return {
                machineId: m.id,
                sshAlias: m.sshAlias,
                reachable: false,
                sourcesFound: 0,
                ingestedCount: 0,
                error: res.stderr || `SSH exited with code ${res.exitCode}`,
              };
            }

            const sections = res.stdout.split(/^===WAZIR_LOG:([^:]+):(.+)===$/m);
            let machineSources = 0;
            let machineIngested = 0;
            for (let i = 1; i + 2 < sections.length; i += 3) {
              const runtime = sections[i]!.trim();
              const sourcePath = sections[i + 1]!.trim();
              const body = sections[i + 2] ?? '';
              if (!body.trim()) continue;
              machineSources += 1;
              const records = parseLlmLogLines(body, {
                machineId: m.id,
                runtime,
                sourcePath,
                sourceKind: 'remote_ssh',
              });
              if (records.length > 0) {
                machineIngested += this.store.upsertLlmLogs(records);
                sources.push(`${m.id}:${sourcePath}`);
              }
            }
            remoteMachinesSucceeded += 1;
            ingestedCount += machineIngested;
            return {
              machineId: m.id,
              sshAlias: m.sshAlias,
              reachable: true,
              sourcesFound: machineSources,
              ingestedCount: machineIngested,
            };
          } catch (err) {
            return {
              machineId: m.id,
              sshAlias: m.sshAlias,
              reachable: false,
              sourcesFound: 0,
              ingestedCount: 0,
              error: err instanceof Error ? err.message : String(err),
            };
          }
        }),
      );
      machineStatuses.push(...remoteResults);
    }

    this.store.appendFleetAudit({
      actor: 'operator',
      action: 'fleet.logs.collect',
      target_machine: opts.machineId || 'all',
      status: 'succeeded',
      detail: `Collected ${ingestedCount} log entries across ${machineStatuses.length} machine(s)`,
    });

    return {
      collectedAt: new Date().toISOString(),
      machinesScanned: machineStatuses.length,
      remoteMachinesAttempted,
      remoteMachinesSucceeded,
      ingestedCount,
      sources,
      machineStatuses,
      stats: this.store.getLlmLogStats(),
    };
  }

  queryLogs(opts?: {
    machineId?: string;
    runtime?: string;
    level?: string;
    search?: string;
    limit?: number;
  }) {
    const logs = this.store.queryLlmLogs(opts);
    const stats = this.store.getLlmLogStats();
    return { logs, stats };
  }
}
