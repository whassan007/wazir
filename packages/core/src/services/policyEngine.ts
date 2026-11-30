import path from 'node:path';
import { existsSync, lstatSync, readlinkSync, realpathSync } from 'node:fs';
import { parse as parseShell } from 'shell-quote';
import type { ParseEntry } from 'shell-quote';
import type {
  PolicyActionRequest,
  PolicyDecision,
  PolicyEffect,
  PolicyEngineOptions,
  PolicyRule,
} from '../types/policy.js';
import type { PolicyRequirements, Task } from '../types/task.js';
import { appendAuditEvent } from '@wazir/shared';

declare module '../types/policy.js' {
  interface PolicyActionRequest {
    effectiveIsolation?: 'bwrap' | 'sandbox-exec' | 'seatbelt' | 'container' | 'none' | string;
    requiredIsolation?: 'os' | 'container' | 'bwrap' | 'sandbox-exec' | 'seatbelt' | 'none' | string;
  }
  interface PolicyEngineOptions {
    requiredIsolation?: 'os' | 'container' | 'bwrap' | 'sandbox-exec' | 'seatbelt' | 'none' | string;
    /**
     * Repository-relative directories holding formal specifications (default
     * `['specs']`). Writes into them are denied (`spec-write-fence-deny`) for
     * every execution whose trusted role is not `spec-author` (WFA §1.5).
     */
    specDirs?: string[];
    /**
     * Trusted lookup of the persisted task role for an execution. Consulted
     * when no role was registered via `registerSpecFence`. Never fed from
     * agent-supplied input.
     */
    resolveTaskRole?: (executionId: string) => string | undefined;
  }
}

declare module '../types/task.js' {
  interface Task {
    /**
     * Formal-assurance role, assigned by the planner and persisted with the
     * task. Only `spec-author` may change `specs/`; missing means fenced.
     */
    role?: TaskRole;
  }
}

/** Formal-assurance task roles (WFA §1.5). Anything else is treated as fenced. */
export type TaskRole = 'spec-author' | 'implementation' | 'repair' | 'verification';
export const SPEC_AUTHOR_ROLE = 'spec-author' as const;
export const SPEC_WRITE_FENCE_RULE = 'spec-write-fence-deny' as const;
export const SPEC_APPROVAL_FENCE_RULE = 'spec-approval-human-only-deny' as const;
export const SPEC_WRITE_FENCE_BLOCKER = 'SPEC_WRITE_FENCE' as const;
export const DEFAULT_SPEC_DIRS: readonly string[] = ['specs'];
/** Statuses an agent (even a spec-author) may leave a spec in. `approved`/`retired` need a human. */
export const AGENT_WRITABLE_SPEC_STATUSES: readonly string[] = ['draft', 'reviewed'];

export interface SpecFenceRegistration {
  role?: string;
  /** Sandbox isolation the fenced execution must run under (Layer A prevention). */
  requiredIsolation?: string;
}

// `env`/`printenv` are deliberately absent: they dump the operator's whole
// environment (API keys, database URLs) into an execution record that is
// persisted and can be shipped to a control plane (security review F-13).
const SAFE_SHELL_COMMANDS = new Set([
  'ls', 'pwd', 'cat', 'head', 'tail', 'wc', 'file', 'stat', 'du', 'df',
  'which', 'whoami', 'uname', 'date', 'echo', 'printf', 'true', 'false', 'exit',
  'ps', 'tree', 'rg', 'grep', 'find', 'sort', 'uniq', 'cut', 'column',
  // Compilers: unlike interpreters/package managers (ASK_SHELL_COMMANDS), a plain
  // compile invocation doesn't execute arbitrary model-supplied code — it only turns
  // source into an artifact. That artifact's own execution (`./a.out`, `java Foo`) is a
  // separate, still-ask-gated command. Without these, every single compile step in a
  // coding task requires a human to click Approve, which made basic "write and compile
  // a program" workflows unusable unattended. Their output path is still containment-
  // checked below (OUTPUT_FLAGS) exactly like sort/tree's `-o`, so this doesn't allow
  // writing outside the project.
  'gcc', 'g++', 'cc', 'c++', 'clang', 'clang++', 'rustc', 'javac',
]);

// Safe commands that open the files named by their arguments. Their path
// arguments get the same project containment as the `read` tool, otherwise
// `cat /etc/passwd` is a zero-approval host read (F-5).
const PATH_READING_COMMANDS = new Set([
  'ls', 'cat', 'head', 'tail', 'wc', 'file', 'stat', 'du', 'df',
  'tree', 'rg', 'grep', 'find', 'sort', 'uniq', 'cut', 'column',
]);

// Flags that make an otherwise read-only binary execute another program.
// Matched exactly or as `flag=value` (F-6).
const EXEC_FLAGS: Record<string, string[]> = {
  rg: ['--pre', '--pre-glob', '--hostname-bin'],
  sort: ['--compress-program'],
  find: ['-exec', '-execdir', '-ok', '-okdir'],
};

// Flags that write to the file named by their value; the value must stay
// inside the project like a `>` redirect would (F-8).
const OUTPUT_FLAGS: Record<string, string[]> = {
  sort: ['-o', '--output', '-T', '--temporary-directory'],
  find: ['-fprint', '-fprint0', '-fprintf', '-fls'],
  tree: ['-o'],
  gcc: ['-o'],
  'g++': ['-o'],
  cc: ['-o'],
  'c++': ['-o'],
  clang: ['-o'],
  'clang++': ['-o'],
  rustc: ['-o', '--out-dir'],
  javac: ['-d'],
};

// Native compilers whose output is a directly-executable file (unlike javac, whose
// output is run via `java <ClassName>`, not `./<path>` — so it's excluded here even
// though it's in SAFE_SHELL_COMMANDS/OUTPUT_FLAGS for the compile step itself). Used to
// track "this task just compiled this exact binary" so a later attempt to run it can be
// auto-approved too — see trackCompiledOutput/isTrackedCompiledOutput.
const NATIVE_COMPILER_COMMANDS = new Set(['gcc', 'g++', 'cc', 'c++', 'clang', 'clang++', 'rustc']);

// Narrow, principled counterpart to BUILD_TOOLS/classifyBuildWorkspace below: an
// autonomous repair task must be able to verify its own fix the same way it's already
// trusted to compile and run its own build output — by running the project's test file.
// Unlike `node -e "..."` or `npm test` (which can execute arbitrary inline code or
// package.json lifecycle scripts), classifyTestWorkspace only ever allows
// `<interpreter> <single existing test-named file>`: no eval/inline-code flags, no extra
// arguments, the file must already exist, resolve inside the project root, and not be a
// protected path. Anything outside that exact shape still falls through to the normal
// ASK_SHELL_COMMANDS handling for interpreters.
const TEST_FILE_INTERPRETERS = new Set(['node', 'python', 'python3', 'ruby', 'php']);
const TEST_FILE_NAME_PATTERN = /(\.(test|spec)\.[^./]+$)|(_test\.[^./]+$)|(^test_[^./]+\.[^./]+$)/i;

// Per-execution memory of binaries an already-approved compile step just produced, so
// running one to verify it works isn't a second, unrelated "arbitrary command" decision
// — it's the natural next step of a compile we already scrutinized. Capped so a very
// long-running session can't grow this unboundedly.
const MAX_TRACKED_EXECUTIONS = 200;

// Flags whose following argument is a value that is *not* a path (a pattern,
// a count, a delimiter) and must not be containment-checked.
const NON_PATH_VALUE_FLAGS: Record<string, string[]> = {
  grep: ['-e', '--regexp', '-m', '--max-count', '-A', '-B', '-C', '--after-context', '--before-context', '--context', '--include', '--exclude', '--exclude-dir', '--label', '-d', '-D'],
  rg: ['-e', '--regexp', '-g', '--glob', '--iglob', '-t', '--type', '-T', '--type-not', '--type-add', '-m', '--max-count', '-A', '-B', '-C', '--after-context', '--before-context', '--context', '-M', '--max-columns', '-j', '--threads', '--max-depth', '--max-filesize', '--color', '--colors', '--sort', '--sortr', '-r', '--replace', '--context-separator', '--field-context-separator', '--field-match-separator', '--path-separator', '--dfa-size-limit', '--regex-size-limit', '--engine'],
  find: ['-name', '-iname', '-path', '-ipath', '-regex', '-iregex', '-wholename', '-iwholename', '-lname', '-ilname', '-maxdepth', '-mindepth', '-mtime', '-mmin', '-atime', '-amin', '-ctime', '-cmin', '-size', '-type', '-user', '-group', '-perm', '-printf', '-newermt', '-newerat', '-newerct', '-links', '-inum', '-uid', '-gid', '-regextype', '-fstype', '-used', '-xtype', '-context'],
  cut: ['-d', '--delimiter', '-f', '--fields', '-c', '--characters', '-b', '--bytes', '--output-delimiter'],
  head: ['-n', '-c', '--lines', '--bytes'],
  tail: ['-n', '-c', '--lines', '--bytes', '-s', '--sleep-interval', '--pid'],
  sort: ['-k', '--key', '-t', '--field-separator', '-S', '--buffer-size', '--parallel'],
  uniq: ['-f', '--skip-fields', '-s', '--skip-chars', '-w', '--check-chars'],
  column: ['-s', '-c', '-o', '-N', '-R', '-T', '-H', '-W', '-E', '-l', '-O'],
  ls: ['-w', '--width', '-I', '--ignore', '--hide', '--time-style', '--format', '--color', '--sort', '--time', '--indicator-style', '--quoting-style', '-T', '--tabsize', '--block-size'],
  tree: ['-L', '-P', '-I', '-H', '-T', '--charset', '--filelimit', '--timefmt', '--sort'],
  du: ['-d', '--max-depth', '-B', '--block-size', '-t', '--threshold', '--exclude', '--time-style'],
  df: ['-B', '--block-size', '-t', '--type', '-x', '--exclude-type', '--output'],
  stat: ['-c', '--format', '--printf'],
  wc: [],
  file: ['-e', '--exclude', '-m', '--magic-file', '-F', '--separator', '-P', '--parameter'],
};

// Commands whose first positional argument is a pattern rather than a file.
const PATTERN_FIRST_COMMANDS = new Set(['grep', 'rg']);

// Paths a write to which can change what runs on the operator's machine
// (git hooks, Wazir's own state, npm scripts and lifecycle hooks, package
// resolution). Still project-local, but a model may not touch them without
// a human seeing it (F-10, F-11).
const PROTECTED_DIRS = new Set(['.git', '.wazir', '.rook', '.husky', '.githooks', 'node_modules', '.github', '.vscode', '.idea']);
const PROTECTED_FILES = new Set([
  'package.json', 'package-lock.json', 'npm-shrinkwrap.json', 'pnpm-lock.yaml', 'yarn.lock', 'bun.lockb',
  '.npmrc', '.yarnrc', '.yarnrc.yml', '.pnpmfile.cjs', 'pnpm-workspace.yaml', '.envrc', '.env', '.gitmodules',
]);

const DENY_SHELL_COMMANDS = new Set([
  'sudo', 'su', 'mkfs', 'dd', 'fdisk', 'partprobe', 'shutdown', 'reboot',
  'halt', 'poweroff', 'iptables', 'ip6tables', 'mount', 'umount', 'kill',
  'killall', 'pkill', 'systemctl', 'launchctl', 'eval', 'exec',
  // Privilege / namespace escalation helpers with the same blast radius as
  // sudo; before, they fell through to a plain "ask" (governance hardening G-7).
  'doas', 'pkexec', 'runuser', 'sudoedit', 'chroot', 'nsenter', 'insmod', 'rmmod', 'modprobe',
]);

// Interpreters and package managers can run arbitrary code (node -e, npm scripts),
// so they are never auto-allowed.
const ASK_SHELL_COMMANDS = new Set([
  'rm', 'mv', 'cp', 'chmod', 'chown', 'ln', 'touch', 'mkdir', 'rmdir',
  'git', 'docker', 'kubectl', 'brew', 'apt', 'apt-get', 'yum',
  'dnf', 'pacman', 'pip', 'pip3', 'gem', 'cargo', 'make', 'cmake',
  'node', 'npm', 'npx', 'yarn', 'pnpm', 'bun',
]);

const NETWORK_COMMANDS = new Set([
  'curl', 'wget', 'nc', 'ncat', 'ssh', 'scp', 'sftp', 'ping',
  'traceroute', 'nslookup', 'dig', 'telnet',
  // Further transfer / exfiltration helpers: with network disabled these are
  // denied like curl instead of merely asking (governance hardening G-7).
  'netcat', 'socat', 'rsync', 'ftp', 'lftp', 'tftp', 'aria2c', 'axel', 'http', 'https', 'xh', 'httpie',
  'nmap', 'whois', 'host', 'mail', 'mailx', 'sendmail', 'mutt', 'smbclient', 'mosh',
  'gh', 'aws', 'gcloud', 'gsutil', 'az',
]);

// Commands that execute their trailing arguments as another command.
// `setsid curl ...` / `busybox wget ...` used to hide the real command behind
// an unknown name, downgrading a network deny to an ask (G-7).
const WRAPPER_COMMANDS = new Set([
  'env', 'nice', 'nohup', 'time', 'timeout', 'xargs', 'command', 'builtin', 'stdbuf', 'ionice',
  'setsid', 'chrt', 'taskset', 'caffeinate', 'arch', 'unbuffer', 'busybox', 'toybox',
]);
// Wrappers whose first positional argument is a value, not the command.
const WRAPPER_POSITIONAL_VALUE = new Set(['timeout', 'chrt', 'taskset']);

// Shells whose `-c <string>` argument is parsed and classified recursively.
const SHELL_INTERPRETERS = new Set(['sh', 'bash', 'dash', 'zsh', 'ksh', 'mksh']);
// Anything that executes code read from stdin or a fetched file. Piping a
// network fetch into one of these is remote code execution (G-8).
const CODE_INTERPRETERS = new Set([...SHELL_INTERPRETERS, 'python', 'python3', 'python2', 'node', 'perl', 'ruby', 'php', 'deno', 'bun', 'lua', 'source', '.', 'osascript', 'pwsh', 'powershell']);

// Environment assignments that change which program runs or inject code into
// the one that does (`LD_PRELOAD=/tmp/x.so ls`, `NODE_OPTIONS=--require=...`,
// `PATH=/tmp/evil ls`). They were silently stripped before classification, so
// a safe-listed command could execute arbitrary code unattended (G-2).
const DANGEROUS_ENV_ASSIGNMENT = new RegExp(
  '^(?:PATH|LD_[A-Z0-9_]+|DYLD_[A-Z0-9_]+|NODE_OPTIONS|NODE_PATH|NODE_REPL_EXTERNAL_MODULE|BASH_ENV|ENV|BASH_FUNC_[^=]*|SHELLOPTS|BASHOPTS|IFS|PS4|PROMPT_COMMAND|ZDOTDIR' +
    '|PYTHON[A-Z0-9_]*|PERL5?[A-Z0-9_]*|RUBY(?:OPT|LIB)|GEM_[A-Z0-9_]+|GIT_[A-Z0-9_]+|HOME|XDG_CONFIG_HOME|TMPDIR|SHELL' +
    '|JAVA_TOOL_OPTIONS|_JAVA_OPTIONS|JDK_JAVA_OPTIONS|CLASSPATH|GCC_EXEC_PREFIX|COMPILER_PATH|LIBRARY_PATH|CPATH' +
    '|RUSTC_WRAPPER|RUSTC|RUSTFLAGS|RUSTDOCFLAGS|CARGO_[A-Z0-9_]+|CC|CXX|LD|AR|MAKEFLAGS|MAKEFILES|MFLAGS|GOFLAGS|GOTOOLCHAIN|CGO_[A-Z0-9_]+' +
    '|NPM_CONFIG_[A-Z0-9_]+|YARN_[A-Z0-9_]+|EDITOR|VISUAL|PAGER|MANPAGER|GIT_PAGER|LESSOPEN|LESSCLOSE|BROWSER|SSH_ASKPASS|SUDO_ASKPASS)=',
  'i',
);

// Compiler options that load or execute another program: a plugin, a
// wrapper around every sub-tool, an alternate tool directory or linker, a
// spec file (which can run commands) or a response file that may contain any
// of them (governance hardening G-5).
function compilerExecOption(name: string, args: string[], i: number): boolean {
  const arg = args[i];
  if (arg.startsWith('@')) return true;
  if (name === 'rustc') {
    if (/^-C\s*(?:linker|link-arg|link-args|linker-flavor)=/.test(arg) || /^-Z/.test(arg)) return true;
    if (arg === '-C' && /^(?:linker|link-arg|link-args|linker-flavor)=/.test(args[i + 1] ?? '')) return true;
    if (/^--codegen=(?:linker|link-arg|link-args)=/.test(arg)) return true;
    return false;
  }
  if (arg === '-wrapper' || arg === '-Xclang' || arg === '-Xlinker' || arg === '-Xfrontend' || arg === '-load') return true;
  if (/^-B/.test(arg) || /^-f(?:plugin|pass-plugin)/.test(arg) || /^--?specs(?:=|$)/.test(arg)) return true;
  if (/^--ld-path=/.test(arg) || /^-fuse-ld=.*[/\\]/.test(arg)) return true;
  if (/^-Wl,.*(?:^|,)-?-plugin/.test(arg)) return true;
  if (/^-(?:load-plugin-library|load-plugin-executable|plugin-path)/.test(arg)) return true;
  return false;
}
const JAVAC_EXEC_OPTIONS = ['-processor', '-processorpath', '--processor-path', '--processor-module-path', '-Xplugin', '--plugin'];

/** Physical location of `p`: symlinks (including dangling ones) resolved, missing tail kept. */
function physicalPath(p: string): string {
  let current = path.resolve(p);
  const rest: string[] = [];
  for (let hops = 0; hops < 64; hops++) {
    try {
      const real = realpathSync.native(current);
      return rest.length ? path.join(real, ...[...rest].reverse()) : real;
    } catch {
      try {
        if (lstatSync(current).isSymbolicLink()) {
          // Dangling link: a write would create its target, so follow it.
          current = path.resolve(path.dirname(current), readlinkSync(current));
          continue;
        }
      } catch {
        // component does not exist; walk up
      }
      const parent = path.dirname(current);
      if (parent === current) return path.resolve(p);
      rest.push(path.basename(current));
      current = parent;
    }
  }
  return path.resolve(p);
}

const WRAPPER_VALUE_FLAGS = new Set(['-n', '--adjustment', '-c', '--class', '-p', '-s', '--signal', '-k', '--kill-after', '-o', '-e', '-i', '-P', '--max-procs', '-L', '-I', '-d', '--delimiter', '-a', '--arg-file']);

const COMMAND_BOUNDARY_OPS = new Set(['&&', '||', ';', ';;', '|', '|&', '&', '(', ')', '<(']);
const REDIRECT_OPS = new Set(['>', '>>', '>&', '<', '<&', '<<<']);

const EFFECT_RANK: Record<PolicyEffect, number> = { allow: 0, ask: 1, deny: 2 };

interface ShellSegment {
  words: string[];
  redirects: Array<{ op: string; target: string }>;
  /** Segments sharing an id are connected by `|`, `|&` or process substitution. */
  pipeline?: number;
}

function basename(word: string): string {
  return word.split('/').pop() ?? word;
}

function isAssignment(word: string): boolean {
  return /^[A-Za-z_][A-Za-z0-9_]*=/.test(word);
}

function stripAssignments(words: string[]): string[] {
  let i = 0;
  while (i < words.length && isAssignment(words[i])) i += 1;
  return words.slice(i);
}

/** Splits a parsed command line into independent simple commands. */
function splitSegments(entries: ParseEntry[]): ShellSegment[] {
  const segments: ShellSegment[] = [];
  let pipeline = 0;
  let current: ShellSegment = { words: [], redirects: [], pipeline };
  const flush = (op?: string) => {
    if (current.words.length > 0 || current.redirects.length > 0) segments.push(current);
    if (op !== '|' && op !== '|&' && op !== '<(' && op !== '>(' && op !== ')') pipeline += 1;
    current = { words: [], redirects: [], pipeline };
  };

  for (let i = 0; i < entries.length; i++) {
    const entry = entries[i];
    if (typeof entry === 'string') {
      // `$` immediately before `(` is command substitution, not an argument
      if (entry !== '$') current.words.push(entry);
      continue;
    }
    if ('comment' in entry) continue;
    if (entry.op === 'glob') {
      current.words.push(entry.pattern);
      continue;
    }
    if (REDIRECT_OPS.has(entry.op)) {
      const next = entries[i + 1];
      const target = typeof next === 'string' ? next : '';
      if (typeof next === 'string') i += 1;
      current.redirects.push({ op: entry.op, target });
      continue;
    }
    if (COMMAND_BOUNDARY_OPS.has(entry.op)) {
      flush(entry.op);
      continue;
    }
    flush(entry.op);
  }
  flush();
  return segments;
}

/** Unwraps env/nice/xargs/... to find the command that will actually run. */
function resolveCommand(words: string[]): { name: string; args: string[] } {
  let rest = stripAssignments(words);
  for (let depth = 0; depth < 5 && rest.length > 0; depth++) {
    const name = basename(rest[0]);
    if (!WRAPPER_COMMANDS.has(name)) return { name, args: rest.slice(1) };
    let j = 1;
    while (j < rest.length && rest[j].startsWith('-')) {
      // `nice -n 5`, `ionice -c 2 -n 7`, `timeout -s KILL`: the value is a separate word.
      if (WRAPPER_VALUE_FLAGS.has(rest[j])) j += 1;
      j += 1;
    }
    if (WRAPPER_POSITIONAL_VALUE.has(name)) j += 1;
    const inner = stripAssignments(rest.slice(j));
    if (inner.length === 0) return { name, args: rest.slice(1) };
    rest = inner;
  }
  return rest.length > 0 ? { name: basename(rest[0]), args: rest.slice(1) } : { name: '', args: [] };
}

/**
 * Every `NAME=value` word that precedes the command `resolveCommand` finds,
 * including ones passed to `env` and other wrappers.
 */
function leadingAssignments(words: string[], name: string): string[] {
  const out: string[] = [];
  for (const word of words) {
    if (!isAssignment(word) && basename(word) === name) break;
    if (isAssignment(word)) out.push(word);
  }
  return out;
}

/** `env -S "cmd args"` / `env --split-string=...`: the string env re-splits into a command. */
function envSplitString(words: string[]): string | undefined {
  const rest = stripAssignments(words);
  if (basename(rest[0] ?? '') !== 'env') return undefined;
  for (let i = 1; i < rest.length; i++) {
    const w = rest[i];
    if (w === '-S' || w === '--split-string') return rest.slice(i + 1).join(' ');
    if (w.startsWith('--split-string=')) return [w.slice('--split-string='.length), ...rest.slice(i + 1)].join(' ');
    if (/^-[a-zA-Z]*S/.test(w) && !w.startsWith('--')) {
      const attached = w.slice(w.indexOf('S') + 1);
      return [attached, ...rest.slice(i + 1)].filter(Boolean).join(' ');
    }
    if (!w.startsWith('-')) return undefined;
  }
  return undefined;
}

function mostRestrictive(decisions: PolicyDecision[]): PolicyDecision {
  let winner = decisions[0];
  for (const d of decisions) {
    if (EFFECT_RANK[d.decision] > EFFECT_RANK[winner.decision]) winner = d;
  }
  const reasons = Array.from(new Set(decisions.flatMap((d) => d.reasons)));
  return { decision: winner.decision, rule: winner.rule, reasons };
}

// Verbs that only read repository state. `branch`, `remote` and `config`
// are read-only for some argument shapes and writes for others, so they are
// classified by `classifyGitConditionalVerb` instead of appearing here (F-7).
const GIT_ALLOW = new Set([
  'status', 'diff', 'log', 'show', 'ls-files', 'ls-tree', 'rev-parse', 'describe', 'shortlog', 'blame',
  'cat-file', 'rev-list', 'for-each-ref', 'show-ref', 'diff-tree', 'diff-files', 'diff-index', 'name-rev',
  'count-objects', 'check-ignore', 'check-attr', 'merge-base', 'ls-remote', 'reflog', 'var', 'version', 'help',
]);
const GIT_CONDITIONAL = new Set(['branch', 'remote', 'config']);
const GIT_ASK = new Set(['add', 'commit', 'checkout', 'switch', 'restore', 'merge', 'rebase', 'stash', 'reset', 'cherry-pick', 'tag', 'am']);
const GIT_DENY = new Set(['push', 'clean', 'gc', 'filter-branch', 'update-ref']);

// Global options (before the verb) that redirect git at another repository,
// inject configuration (`-c core.fsmonitor=...` runs a command on `status`)
// or change which binaries git executes.
const GIT_GLOBAL_DENY_FLAGS = ['-c', '-C', '--git-dir', '--work-tree', '--exec-path', '--namespace', '--config-env', '--super-prefix', '--bare'];
// Options on read verbs that write a file or run an external program.
// `--no-index` turns `git diff` into a host-wide file reader; `help -w`
// launches a browser via xdg-open (second-pass S-3/S-5).
const GIT_READ_VERB_DENY_FLAGS = ['--output', '--ext-diff', '--textconv', '--exec', '--no-index', '--web', '-w', '--open-files-in-pager', '-O', '--upload-pack', '--receive-pack'];
// Read-only verbs that contact a remote: allowed only when network access is on (S-4).
const GIT_NETWORK_READ_VERBS = new Set(['ls-remote']);
// Options that turn `branch`/`remote`/`config` into writes.
const GIT_BRANCH_READ_FLAGS = new Set(['-a', '-r', '-v', '-vv', '-l', '--list', '--all', '--remotes', '--verbose', '--show-current', '--contains', '--no-contains', '--merged', '--no-merged', '--points-at', '--sort', '--format', '--color', '--no-color', '--column', '--no-column', '-i', '--ignore-case', '--abbrev', '--no-abbrev']);
const GIT_REMOTE_READ_SUBCOMMANDS = new Set(['show', 'get-url']);
const GIT_CONFIG_GET_FLAGS = new Set(['--get', '--get-all', '--get-regexp', '--get-urlmatch', '--list', '-l', '--show-origin', '--show-scope', '--type', '--bool', '--int', '--path', '--null', '-z', '--name-only', '--global', '--system', '--local', '--worktree', '--includes', '--no-includes', '--default']);
const GIT_CONFIG_WRITE_FLAGS = ['--edit', '-e', '--unset', '--unset-all', '--add', '--replace-all', '--rename-section', '--remove-section', '--file', '-f', '--blob'];

const FILE_TOOLS_READ = new Set(['read', 'search', 'glob']);
const FILE_TOOLS_WRITE = new Set(['write', 'edit', 'multi_edit', 'patchfile', 'patch_file']);

function isInsideLexical(root: string, target: string): boolean {
  const resolvedRoot = path.resolve(root);
  const resolvedTarget = path.resolve(target);
  const rel = path.relative(resolvedRoot, resolvedTarget);
  return rel === '' || (rel !== '..' && !rel.startsWith(`..${path.sep}`) && !path.isAbsolute(rel));
}

function isRealpathInsideProject(projectRoot: string, absolute: string): boolean {
  if (!isInside(projectRoot, absolute)) return false;
  return isInside(realpathNearest(projectRoot), realpathNearest(absolute));
}

/**
 * Containment on both the lexical path and its physical (symlink-resolved)
 * location: `etc-link/passwd` with `etc-link -> /etc` is lexically inside the
 * project but reads the host file (governance hardening G-3).
 */
function isInside(root: string, target: string): boolean {
  if (!isInsideLexical(root, target)) return false;
  return isInsideLexical(physicalPath(root), physicalPath(target));
}

/**
 * Why a project-local path is protected (git internals, Wazir state, npm
 * manifests/lockfiles...), or null when it is an ordinary project file.
 * Callers pass an absolute path already known to be inside `projectRoot`.
 */
export function protectedPathReason(projectRoot: string, absolute: string): string | null {
  const lexical = lexicalProtectedPathReason(projectRoot, absolute);
  if (lexical) return lexical;
  // `hooks-link/pre-commit` with `hooks-link -> .git/hooks` lands in a
  // protected directory under another name (G-3).
  return lexicalProtectedPathReason(physicalPath(projectRoot), physicalPath(absolute));
}

function lexicalProtectedPathReason(projectRoot: string, absolute: string): string | null {
  const relative = path.relative(path.resolve(projectRoot), path.resolve(absolute));
  if (!relative || relative === '..' || relative.startsWith(`..${path.sep}`)) return null;
  const segments = relative.split(path.sep);
  if (PROTECTED_DIRS.has(segments[0])) {
    return `'${segments[0]}/' holds hooks, tooling or Wazir state that can change what runs on this machine`;
  }
  const base = segments[segments.length - 1];
  if (PROTECTED_FILES.has(base) || (base.startsWith('.env.') && base !== '.env.example')) {
    return `'${base}' controls package scripts, lifecycle hooks or dependency resolution`;
  }
  return null;
}

function flagMatches(arg: string, flag: string): boolean {
  return arg === flag || arg.startsWith(`${flag}=`);
}

/** The value carried by `--flag=value` / `-fvalue`, if any. */
function attachedValue(arg: string, flag: string): string | undefined {
  if (arg.startsWith(`${flag}=`)) return arg.slice(flag.length + 1);
  if (!flag.startsWith('--') && flag.length === 2 && arg.length > 2 && arg.startsWith(flag)) return arg.slice(2);
  return undefined;
}

// ---------------------------------------------------------------------------
// Spec write fence (WFA §1.5, DESIGN_REVIEW findings 2–3)
//
// Formal specifications live under `specs/`. Only a task whose *persisted*
// role is `spec-author` may change them; every other role — including a
// missing or unknown one — is fenced. Layer A (this engine) denies tool
// calls, shell commands and redirects that target a spec path; Layer B
// (VerifiedIntegrationCoordinator) rejects any candidate branch whose git
// history touches `specs/**`. Shell inspection is best effort: interpreter
// writes with computed paths are not visible here, which is why the merge
// fence and the read-only worktree mount exist independently.
// ---------------------------------------------------------------------------

/** Commands that can only read the files they name (for spec-fence purposes). */
const SPEC_READ_ONLY_COMMANDS = new Set([
  'ls', 'cat', 'head', 'tail', 'wc', 'file', 'stat', 'du', 'tree', 'rg', 'grep', 'egrep', 'fgrep',
  'sort', 'cut', 'column', 'diff', 'cmp', 'sha1sum', 'sha256sum', 'sha512sum', 'shasum', 'md5sum', 'md5', 'b2sum',
  'less', 'more', 'echo', 'printf', 'true', 'false', 'pwd', 'realpath', 'readlink', 'basename', 'dirname',
  'test', '[', 'find', 'nl', 'od', 'xxd', 'hexdump', 'strings',
]);
// Flags that make an otherwise read-only command write a file or run a program.
const SPEC_READ_ONLY_DENY_FLAGS: Record<string, string[]> = {
  sort: ['-o', '--output', '--compress-program'],
  tree: ['-o'],
  rg: ['--pre', '--hostname-bin'],
  find: ['-exec', '-execdir', '-ok', '-okdir', '-delete', '-fprint', '-fprint0', '-fprintf', '-fls'],
  xxd: ['-r', '-revert'],
};
// Tools that never write files; every other tool's string inputs are scanned for spec paths.
const SPEC_FENCE_NON_WRITING_TOOLS = new Set([
  'read', 'read_many_files', 'todo_write', 'search', 'glob', 'compact_memory', 'recall_facts', 'remember_fact', 'web_search', 'web_fetch',
]);
const MAX_SPEC_SYMLINK_HOPS = 40;

function escapeRegExp(text: string): string {
  return text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

/** Repository-relative, forward-slash, lower-case spec directories. */
export function normalizeSpecDirs(dirs: readonly string[] = DEFAULT_SPEC_DIRS): string[] {
  return dirs
    .map((dir) => dir.replaceAll('\\', '/').replace(/^(\.\/)+/, '').replace(/\/+$/, '').toLowerCase())
    .filter((dir) => dir.length > 0 && dir !== '.' && !dir.startsWith('../') && !dir.startsWith('/'));
}

/** Only the persisted `spec-author` role passes the fence; anything else (incl. missing) is fenced. */
export function isSpecAuthorRole(role: unknown): boolean {
  return role === SPEC_AUTHOR_ROLE;
}

/**
 * True when a repository-relative path lies in a spec directory. Compared
 * case-insensitively, because `Specs/x` is `specs/x` on APFS and NTFS.
 */
export function isSpecRelativePath(relativePath: string, dirs: readonly string[] = DEFAULT_SPEC_DIRS): boolean {
  const normalized = path.posix.normalize(relativePath.replaceAll('\\', '/')).replace(/^(\.\/)+/, '').replace(/\/+$/, '');
  if (normalized === '..' || normalized.startsWith('../') || path.posix.isAbsolute(normalized)) return false;
  const lower = normalized.toLowerCase();
  return normalizeSpecDirs(dirs).some((dir) => lower === dir || lower.startsWith(`${dir}/`));
}

/**
 * Resolves symlinks through the deepest existing ancestor (following
 * dangling links too); a not-yet-existing tail is appended unchanged, so a
 * file about to be created through a symlinked directory is still located.
 */
function realpathNearest(target: string): string {
  let current = path.resolve(target);
  const tail: string[] = [];
  for (let hops = 0; hops < MAX_SPEC_SYMLINK_HOPS * 4; hops++) {
    try {
      return path.join(realpathSync(current), ...[...tail].reverse());
    } catch {
      // Not resolvable yet: either missing or a dangling symlink.
    }
    try {
      const stat = lstatSync(current);
      if (stat.isSymbolicLink()) {
        current = path.resolve(path.dirname(current), readlinkSync(current));
        continue;
      }
    } catch {
      // Missing: walk up.
    }
    const parent = path.dirname(current);
    if (parent === current) break;
    tail.push(path.basename(current));
    current = parent;
  }
  return path.join(current, ...[...tail].reverse());
}

function isWithin(root: string, target: string): boolean {
  const rel = path.relative(root, target);
  return rel === '' || (!rel.startsWith('..') && !path.isAbsolute(rel));
}

/**
 * True when `target` (absolute, or relative to `projectRoot`) is inside a
 * spec directory — lexically, after symlink resolution of the target, or
 * through a spec directory that is itself a symlink elsewhere.
 */
export function isSpecPath(projectRoot: string, target: string, dirs: readonly string[] = DEFAULT_SPEC_DIRS): boolean {
  const specDirs = normalizeSpecDirs(dirs);
  if (specDirs.length === 0) return false;
  const root = path.resolve(projectRoot);
  const absolute = path.resolve(root, target);
  if (isSpecRelativePath(path.relative(root, absolute), specDirs)) return true;
  const realRoot = realpathNearest(root);
  const realTarget = realpathNearest(absolute);
  if (isSpecRelativePath(path.relative(realRoot, realTarget), specDirs)) return true;
  return specDirs.some((dir) => isWithin(realpathNearest(path.join(root, dir)), realTarget));
}

/** True when a glob pattern's first project-relative segment could match a spec directory. */
function globCouldMatchSpecDir(projectRoot: string, pattern: string, dirs: string[]): boolean {
  if (!/[*?[]/.test(pattern)) return false;
  const rel = path.relative(path.resolve(projectRoot), path.resolve(projectRoot, pattern)).replaceAll('\\', '/');
  if (rel.startsWith('../')) return false;
  const first = rel.split('/')[0] ?? '';
  if (!/[*?[]/.test(first)) return false;
  const source = first.replace(/[.+^${}()|\\]/g, '\\$&').replace(/\*+/g, '.*').replace(/\?/g, '.');
  let matcher: RegExp;
  try {
    matcher = new RegExp(`^${source}$`, 'i');
  } catch {
    return true; // Unparseable bracket expression: assume it could match.
  }
  return dirs.some((dir) => matcher.test(dir.split('/')[0] ?? dir));
}

/**
 * True when a command-line word names a spec path: as a path (with symlink
 * resolution), as a glob that could expand to one, or embedded in a larger
 * string such as `--out=specs/x`, `D=specs` or `open('specs/x','w')`.
 */
function wordMentionsSpec(projectRoot: string, word: string, dirs: string[]): boolean {
  if (!word) return false;
  for (const dir of dirs) {
    const embedded = new RegExp(`(^|[^A-Za-z0-9_.-])${escapeRegExp(dir)}($|[^A-Za-z0-9_-])`, 'i');
    if (embedded.test(word)) return true;
  }
  const candidates = [word];
  const eq = word.indexOf('=');
  if (eq >= 0) candidates.push(word.slice(eq + 1));
  for (const candidate of candidates) {
    if (!candidate || candidate.includes('$') || candidate.startsWith('~')) continue;
    if (globCouldMatchSpecDir(projectRoot, candidate, dirs)) return true;
    if (!candidate.startsWith('-') && isSpecPath(projectRoot, candidate, dirs)) return true;
  }
  return false;
}

/** Collects every string value nested in a tool input, excluding the keys given. */
function collectStrings(value: unknown, out: string[], skipKeys: Set<string> = new Set(), depth = 0): string[] {
  if (depth > 8) return out;
  if (typeof value === 'string') out.push(value);
  else if (Array.isArray(value)) for (const item of value) collectStrings(item, out, skipKeys, depth + 1);
  else if (value && typeof value === 'object') {
    for (const [key, item] of Object.entries(value)) if (!skipKeys.has(key)) collectStrings(item, out, skipKeys, depth + 1);
  }
  return out;
}

const SPEC_MANIFEST_FILE = /(^|[\\/])manifest\.(ya?ml|json)$/i;
const AGENT_FORBIDDEN_STATUS = /(^|[\n{,])\s*["']?status["']?\s*:\s*["']?(approved|retired)\b/i;

/** Whether a repository-relative path names a spec manifest file. */
export function isSpecManifestPath(relativePath: string): boolean {
  return SPEC_MANIFEST_FILE.test(relativePath);
}

/**
 * Reads the top-level `status` of a spec manifest (YAML or JSON). Returns
 * undefined when it cannot be determined unambiguously, which callers treat
 * as a fence violation (fail closed).
 */
export function parseSpecManifestStatus(text: string, file = 'manifest.yaml'): string | undefined {
  if (/\.json$/i.test(file)) {
    try {
      const parsed = JSON.parse(text) as { status?: unknown };
      return typeof parsed?.status === 'string' ? parsed.status : undefined;
    } catch {
      return undefined;
    }
  }
  const matches = [...text.matchAll(/^status\s*:\s*(?:"([^"\n]*)"|'([^'\n]*)'|([^\s#'"]+))\s*(?:#.*)?$/gm)];
  if (matches.length !== 1) return undefined;
  const match = matches[0]!;
  return match[1] ?? match[2] ?? match[3];
}

/** Repository paths (incl. rename sources) in a change list that lie under a spec directory. */
export function specFenceTouchedPaths(
  changes: ReadonlyArray<{ path: string; previousPath?: string }>,
  dirs: readonly string[] = DEFAULT_SPEC_DIRS,
): string[] {
  const touched = new Set<string>();
  for (const change of changes) {
    for (const file of [change.previousPath, change.path]) if (file && isSpecRelativePath(file, dirs)) touched.add(file);
  }
  return [...touched].sort();
}

/**
 * Merge-fence verdict for one task's changes. `role` must come from the
 * persisted task record, never from an agent-supplied manifest.
 */
export function specWriteFenceBlocker(taskId: string, role: string | undefined, touchedSpecPaths: readonly string[]): string | null {
  if (touchedSpecPaths.length === 0 || isSpecAuthorRole(role)) return null;
  return `${SPEC_WRITE_FENCE_BLOCKER}: task ${taskId} (role ${role || 'missing'}) modified ${touchedSpecPaths.join(', ')}; only a persisted spec-author task may change specifications`;
}

/** Whether a command (already unwrapped from env/xargs/...) only reads the files it names. */
function isSpecReadOnlyCommand(name: string, args: string[]): boolean {
  if (name === 'git') {
    const verbIndex = args.findIndex((a) => !a.startsWith('-'));
    if (verbIndex !== 0) return false; // Global options can redirect or reconfigure git.
    return isSpecReadOnlyGit(args);
  }
  if (!SPEC_READ_ONLY_COMMANDS.has(name)) return false;
  const deny = SPEC_READ_ONLY_DENY_FLAGS[name] ?? [];
  return !args.some((arg) => deny.some((flag) => flagMatches(arg, flag) || (flag.length === 2 && !flag.startsWith('--') && arg.startsWith(flag))));
}

function isSpecReadOnlyGit(args: string[]): boolean {
  const verbIndex = args.findIndex((a) => !a.startsWith('-'));
  if (verbIndex !== 0) return false;
  const verb = args[0]!;
  if (!GIT_ALLOW.has(verb)) return false;
  return !args.slice(1).some((arg) => GIT_READ_VERB_DENY_FLAGS.some((flag) => flagMatches(arg, flag)));
}

export class PolicyEngine {
  webPolicy(): Readonly<import('../types/web.js').WebPolicy> { return structuredClone(this.options.web ?? {}); }
  readonly options: PolicyEngineOptions;
  readonly rules: PolicyRule[];
  private readonly compiledOutputsByExecution = new Map<string, Set<string>>();

  constructor(options: PolicyEngineOptions = { projectRoot: process.cwd() }) {
    this.options = options ?? { projectRoot: process.cwd() };
    this.rules = this.buildRules();
  }

  // Trusted per-execution role registrations for the spec write fence. Set by
  // the host (worktree/task setup) from the persisted task record — never from
  // a field of the request an agent can influence.
  private readonly specFenceByExecution = new Map<string, SpecFenceRegistration>();

  /** Registers the trusted role (and required sandbox isolation) of an execution for the spec fence. */
  registerSpecFence(executionId: string, registration: SpecFenceRegistration): void {
    if (!executionId) throw new Error('registerSpecFence requires an executionId');
    if (!this.specFenceByExecution.has(executionId) && this.specFenceByExecution.size >= MAX_TRACKED_EXECUTIONS * 10) {
      const oldest = this.specFenceByExecution.keys().next().value;
      if (oldest !== undefined) this.specFenceByExecution.delete(oldest);
    }
    this.specFenceByExecution.set(executionId, { ...registration });
  }

  clearSpecFence(executionId: string): void {
    this.specFenceByExecution.delete(executionId);
  }

  /** The trusted role for an execution; undefined (fenced) when none is known. */
  specFenceRole(executionId?: string): string | undefined {
    if (!executionId) return undefined;
    const registered = this.specFenceByExecution.get(executionId);
    if (registered) return registered.role;
    try {
      return this.options.resolveTaskRole?.(executionId);
    } catch {
      return undefined;
    }
  }

  specDirs(): string[] {
    return normalizeSpecDirs(this.options.specDirs ?? DEFAULT_SPEC_DIRS);
  }

  /** True when `target` resolves (lexically or through symlinks) into a spec directory. */
  isSpecPath(target: string, projectRoot: string = this.options.projectRoot): boolean {
    return isSpecPath(projectRoot, target, this.specDirs());
  }

  static isSpecAuthorRole(role: unknown): boolean {
    return isSpecAuthorRole(role);
  }

  static specFenceTouchedPaths(changes: ReadonlyArray<{ path: string; previousPath?: string }>, dirs?: readonly string[]): string[] {
    return specFenceTouchedPaths(changes, dirs);
  }

  static specWriteFenceBlocker(taskId: string, role: string | undefined, touchedSpecPaths: readonly string[]): string | null {
    return specWriteFenceBlocker(taskId, role, touchedSpecPaths);
  }

  /**
   * Layer A of the spec write fence. Returns a `deny` decision when the
   * request would write into a spec directory and the execution's trusted
   * role is not `spec-author`, or when a spec-author tries to mark a spec
   * `approved`/`retired` (human-only). Returns null when the fence does not
   * apply; ordinary classification then decides.
   */
  evaluateSpecFence(request: PolicyActionRequest): PolicyDecision | null {
    const dirs = this.specDirs();
    if (dirs.length === 0) return null;
    const projectRoot = request.projectRoot ?? this.options.projectRoot;
    const role = this.specFenceRole(request.executionId);
    const lower = request.tool.toLowerCase();
    const deny = (reason: string, rule: string = SPEC_WRITE_FENCE_RULE): PolicyDecision => ({
      decision: 'deny',
      rule,
      reasons: [reason, `execution role '${role || 'missing'}' is not '${SPEC_AUTHOR_ROLE}'; specifications are read-only for this task (no approver may override)`],
    });

    if (FILE_TOOLS_WRITE.has(lower)) {
      const rawPath = typeof request.input.path === 'string' ? request.input.path
        : typeof request.input.file === 'string' ? request.input.file : undefined;
      if (!rawPath || !isSpecPath(projectRoot, rawPath, dirs)) return null;
      if (isSpecAuthorRole(role)) {
        const content = collectStrings(request.input, [], new Set(['path', 'file'])).join('\n');
        if (isSpecManifestPath(rawPath) && AGENT_FORBIDDEN_STATUS.test(content)) {
          return {
            decision: 'deny',
            rule: SPEC_APPROVAL_FENCE_RULE,
            reasons: [`'${rawPath}': a spec-author may leave specs only in ${AGENT_WRITABLE_SPEC_STATUSES.join('/')}; approval and retirement go through the human approval path (wa assure spec approve)`],
          };
        }
        return null;
      }
      return deny(`${lower} to '${rawPath}' targets a specification directory (${dirs.map((d) => `${d}/`).join(', ')})`);
    }
    if (isSpecAuthorRole(role)) return null;

    if (lower === 'shell') {
      const command = typeof request.input.command === 'string' ? request.input.command.trim() : '';
      const reason = this.specShellFenceReason(command, projectRoot, dirs, 0);
      return reason ? deny(reason) : null;
    }
    if (lower === 'git') {
      const args = Array.isArray(request.input.args) ? (request.input.args as unknown[]).map((a) => String(a)) : [];
      const hit = args.find((arg) => wordMentionsSpec(projectRoot, arg, dirs));
      if (hit && !isSpecReadOnlyGit(args)) return deny(`git ${args.join(' ')} may modify specification path '${hit}'`);
      return null;
    }
    if (SPEC_FENCE_NON_WRITING_TOOLS.has(lower)) return null;
    // Any other tool (MCP servers, terminals, code-mode...) may write through
    // its own arguments; a spec path anywhere in them is denied.
    const hit = collectStrings(request.input, []).find((value) => wordMentionsSpec(projectRoot, value, dirs));
    return hit ? deny(`tool '${request.tool}' input references specification path '${hit}'`) : null;
  }

  private specShellFenceReason(command: string, projectRoot: string, dirs: string[], depth: number): string | null {
    if (!command || depth > 4) return null;
    let normalized = command.replace(/\\`([^`\\]+)\\`/g, '$($1)');
    normalized = normalized.replace(/`([^`]*)`/g, '$($1)');
    let entries: ParseEntry[];
    try {
      entries = parseShell(normalized, (key: string) => `$${key}`);
    } catch {
      return null; // doClassify denies unparseable commands.
    }
    let mention: string | undefined;
    for (let i = 0; i < entries.length; i++) {
      const entry = entries[i];
      if (typeof entry === 'string') {
        for (const match of entry.matchAll(/\$\(([^)]+)\)/g)) {
          const inner = this.specShellFenceReason(match[1]!, projectRoot, dirs, depth + 1);
          if (inner) return inner;
        }
        if (!mention && wordMentionsSpec(projectRoot, entry, dirs)) mention = entry;
        continue;
      }
      if ('comment' in entry) continue;
      if (entry.op === 'glob') {
        if (!mention && wordMentionsSpec(projectRoot, entry.pattern, dirs)) mention = entry.pattern;
        continue;
      }
      if (entry.op.includes('>')) {
        const next = entries[i + 1];
        const target = typeof next === 'string' ? next : next && typeof next === 'object' && 'op' in next && next.op === 'glob' ? next.pattern : '';
        if (entry.op === '>&' && /^\d+$/.test(target)) continue;
        if (target && wordMentionsSpec(projectRoot, target, dirs)) return `output redirection '${entry.op} ${target}' targets a specification directory`;
      }
    }
    if (!mention) return null;
    for (const segment of splitSegments(entries)) {
      const { name, args } = resolveCommand(segment.words);
      if (!isSpecReadOnlyCommand(name, args)) {
        return `command line references specification path '${mention}' and '${name || segment.words.join(' ')}' is not a read-only command`;
      }
    }
    return null;
  }

  checkModelLifecycle(request: { operation: 'load' | 'unload' | 'evict'; modelId: string;
    computerId: string; runtimeId: string; context?: number; memoryBytes?: number; automatic?: boolean }): PolicyDecision {
    const p = this.options.modelLifecycle;
    const reasons: string[] = [];
    if (p?.allowedRuntimes && !p.allowedRuntimes.includes(request.runtimeId)) reasons.push('runtime prohibited');
    if (p?.prohibitedComputers?.includes(request.computerId)) reasons.push('computer prohibited');
    if (p?.maximumContext !== undefined && (request.context ?? 0) > p.maximumContext) reasons.push('context exceeds policy');
    if (p?.maximumMemoryBytes !== undefined && (request.memoryBytes ?? Infinity) > p.maximumMemoryBytes && request.operation === 'load') reasons.push('memory exceeds policy');
    if (request.automatic && request.operation === 'load' && p?.autoLoad === false) reasons.push('automatic load prohibited');
    if (request.operation === 'evict' && (p?.eviction === false || p?.protectedModels?.includes(request.modelId))) reasons.push('eviction prohibited');
    return { decision: reasons.length ? 'deny' : 'allow', rule: 'model-lifecycle', reasons };
  }

  private trackCompiledOutput(executionId: string | undefined, absolutePath: string): void {
    if (!executionId) return;
    let set = this.compiledOutputsByExecution.get(executionId);
    if (!set) {
      if (this.compiledOutputsByExecution.size >= MAX_TRACKED_EXECUTIONS) {
        const oldest = this.compiledOutputsByExecution.keys().next().value;
        if (oldest !== undefined) this.compiledOutputsByExecution.delete(oldest);
      }
      set = new Set();
      this.compiledOutputsByExecution.set(executionId, set);
    }
    set.add(absolutePath);
    set.add(physicalPath(absolutePath));
  }

  private isTrackedCompiledOutput(executionId: string | undefined, absolutePath: string): boolean {
    if (!executionId) return false;
    let current: string | undefined = executionId;
    const visited = new Set<string>();
    while (current) {
      if (visited.has(current)) break;
      visited.add(current);
      if (this.compiledOutputsByExecution.get(current)?.has(absolutePath)) return true;
      current = this.parentExecutionByExecution.get(current);
    }
    return false;
  }

  // Mirrors compiledOutputsByExecution above, for the opposite question: has this
  // execution itself written to this path? classifyTestWorkspace uses it to refuse
  // auto-approving `node some.test.js` when "some.test.js" is a file the model just
  // wrote or edited in this same execution — otherwise a naming convention alone would
  // let arbitrary model-authored code launder itself into an auto-approved run.
  private readonly writtenPathsByExecution = new Map<string, Set<string>>();
  private readonly parentExecutionByExecution = new Map<string, string>();

  /**
   * Links a child execution to its parent execution in the delegation hierarchy.
   * Traversed to check model-authored paths and compiled outputs.
   */
  linkParentExecution(childExecId: string, parentExecId: string): void {
    if (childExecId && parentExecId && childExecId !== parentExecId) {
      this.parentExecutionByExecution.set(childExecId, parentExecId);
    }
  }

  registerDelegation(childExecId: string, parentExecId: string): void {
    this.linkParentExecution(childExecId, parentExecId);
  }

  private trackWrittenPath(executionId: string | undefined, absolutePath: string): void {
    if (!executionId) return;
    let set = this.writtenPathsByExecution.get(executionId);
    if (!set) {
      if (this.writtenPathsByExecution.size >= MAX_TRACKED_EXECUTIONS) {
        const oldest = this.writtenPathsByExecution.keys().next().value;
        if (oldest !== undefined) this.writtenPathsByExecution.delete(oldest);
      }
      set = new Set();
      this.writtenPathsByExecution.set(executionId, set);
    }
    set.add(absolutePath);
  }

  wasWrittenThisExecution(executionId: string | undefined, absolutePath: string): boolean {
    if (!executionId) return false;
    let current: string | undefined = executionId;
    const visited = new Set<string>();
    while (current) {
      if (visited.has(current)) break;
      visited.add(current);
      const set = this.writtenPathsByExecution.get(current);
      if (set && (set.has(absolutePath) || set.has(physicalPath(absolutePath)))) {
        return true;
      }
      current = this.parentExecutionByExecution.get(current);
    }
    return false;
  }

  private buildRules(): PolicyRule[] {
    const rules: PolicyRule[] = [
      { id: 'unknown-tool', description: 'Tools that are not registered are denied', effect: 'deny' },
      { id: 'mcp-explicit-approval', description: 'MCP servers require explicit approval in policy', effect: 'deny' },
      { id: 'filesystem-project-allow', description: 'Filesystem access inside the project root is allowed', effect: 'allow' },
      { id: 'filesystem-outside-deny', description: 'Filesystem access outside the project root is denied', effect: 'deny' },
      { id: 'filesystem-protected-ask', description: `Writes to protected project paths require approval (${[...PROTECTED_DIRS].map((d) => `${d}/`).join(', ')}, ${[...PROTECTED_FILES].join(', ')})`, effect: 'ask' },
      { id: 'network-default-deny', description: 'Network commands are denied unless networkAccess is enabled', effect: 'deny' },
      { id: 'shell-safe-allow', description: `Read-only commands are allowed; every sub-command, pipe and substitution must qualify (${[...SAFE_SHELL_COMMANDS].join(', ')})`, effect: 'allow' },
      { id: 'shell-dangerous-deny', description: `System-level destructive commands are denied (${[...DENY_SHELL_COMMANDS].join(', ')})`, effect: 'deny' },
      { id: 'shell-unknown-ask', description: 'Interpreters, package managers and other shell commands require approval (deny when non-interactive)', effect: 'ask' },
      { id: 'git-read-allow', description: `Read-only git commands are allowed (${[...GIT_ALLOW].join(', ')})`, effect: 'allow' },
      { id: 'git-write-ask', description: `Local git write commands require approval (${[...GIT_ASK].join(', ')})`, effect: 'ask' },
      { id: 'shell-compiled-binary-allow', description: 'Binaries compiled by this task via approved steps are allowed', effect: 'allow' },
      { id: 'shell-workspace-artifact-allow', description: 'Executable artifacts inside the isolated project workspace are allowed', effect: 'allow' },
      { id: 'shell-workspace-artifact-ask', description: 'Executable artifacts in protected project paths require approval', effect: 'ask' },
      { id: 'shell-build-workspace-allow', description: 'Workspace-scoped build commands confined to projectRoot are allowed', effect: 'allow' },
      { id: 'shell-build-workspace-install-ask', description: 'Build install targets may mutate system directories outside the workspace and require approval', effect: 'ask' },
      { id: 'shell-test-workspace-allow', description: 'Running an existing, project-local test file via its interpreter (no inline-eval flags, no extra arguments) is allowed', effect: 'allow' },
      { id: 'project-checks-allow', description: 'test / lint / typecheck / build run inside the project', effect: 'allow' },
      { id: 'scratchpad-allow', description: 'In-memory agent scratchpad tools (todo_write) are allowed', effect: 'allow' },
      { id: SPEC_WRITE_FENCE_RULE, description: `Writes into specification directories (${this.specDirs().map((d) => `${d}/`).join(', ') || 'none'}) are denied unless the execution's persisted role is '${SPEC_AUTHOR_ROLE}'; missing or unknown roles are denied`, effect: 'deny' },
      { id: SPEC_APPROVAL_FENCE_RULE, description: `Agents may leave specifications only in ${AGENT_WRITABLE_SPEC_STATUSES.join('/')}; approval and retirement are human-only`, effect: 'deny' },
    ];
    return rules;
  }

  /** Task-level evaluation (before scheduling). */
  evaluateTask(task: Task): { allowed: boolean; reasons: string[] } {
    const reasons: string[] = [];
    let allowed = true;

    const policy = task.policy;

    if (policy?.toolAccess === false && task.requirements.toolCalling) {
      allowed = false;
      reasons.push('policy disables tool access but the task requires tool calling');
    }

    if (policy?.maxExecutionTimeSeconds !== undefined && policy.maxExecutionTimeSeconds <= 0) {
      allowed = false;
      reasons.push('policy maxExecutionTimeSeconds must be positive');
    }

    if (policy?.localOnly) {
      reasons.push('local-only policy: scheduler will restrict to local computers');
    }

    if (policy?.networkAccess === false) {
      reasons.push('network access disabled by policy');
    }

    return { allowed, reasons };
  }

  /**
   * The single authoritative "may this task's data reach a hosted provider
   * (Anthropic/OpenAI/Google)" gate. Called by the Scheduler's hosted
   * placement branch, and by any command that talks to a hosted
   * `RuntimeAdapter` without going through the Scheduler (`wa ask
   * --allow-hosted`) — never duplicated as a second check with its own
   * logic, so there is exactly one place this rule can drift.
   *
   * Deny-by-default: a task must explicitly opt in (directly, or via the
   * engine-wide `allowHostedProvidersDefault`) even when `localOnly` is
   * unset. `localOnly`/`sensitive`|`restricted` dataClassification always
   * override an opt-in back to deny — checked before any prompt/context is
   * allowed to leave the process.
   */
  checkHostedEligibility(policy: PolicyRequirements | undefined, provider: string): { allowed: boolean; reason: string } {
    if (policy?.localOnly) {
      return { allowed: false, reason: `local-only policy forbids hosted provider '${provider}'` };
    }
    if (policy?.dataClassification === 'sensitive' || policy?.dataClassification === 'restricted') {
      return { allowed: false, reason: `dataClassification '${policy.dataClassification}' forbids hosted provider '${provider}'` };
    }
    const allowed = policy?.allowHostedProviders ?? this.options?.allowHostedProvidersDefault ?? false;
    return allowed
      ? { allowed: true, reason: `hosted provider '${provider}' explicitly allowed by policy` }
      : {
          allowed: false,
          reason: `hosted provider '${provider}' routing requires explicit policy eligibility (task policy.allowHostedProviders, or the engine-wide providers.allowHostedProviders default)`,
        };
  }

  /**
   * Subagent dispatch gating: sensitive or restricted data classification
   * forbids subagent dispatch (no uncontrolled blast radius).
   * allowSubagentDispatch: false also explicitly forbids it.
   */
  checkSubagentEligibility(policy: PolicyRequirements | undefined): { allowed: boolean; reason: string } {
    if (policy?.dataClassification === 'sensitive' || policy?.dataClassification === 'restricted') {
      return {
        allowed: false,
        reason: `dataClassification '${policy.dataClassification}' forbids subagent dispatch`,
      };
    }
    if (policy?.allowSubagentDispatch === false) {
      return {
        allowed: false,
        reason: `policy explicitly forbids subagent dispatch (allowSubagentDispatch: false)`,
      };
    }
    return {
      allowed: true,
      reason: 'subagent dispatch allowed by policy',
    };
  }

  /**
   * Action-level authorization. Agents and models can never bypass this:
   * every tool call is checked here before it executes.
   */
  private readonly mcpRules = new Map<string, { effect: import('../types/policy.js').PolicyEffect; risk: string }>();
  registerMCPTool(name: string, risk: string, effect: import('../types/policy.js').PolicyEffect): void { this.mcpRules.set(name, { risk, effect }); }
  unregisterMCPTool(name: string): void { this.mcpRules.delete(name); }

  /**
   * Verifies that the effective sandbox isolation satisfies any configured
   * policy requirement (`requiredIsolation`). Fails closed when required
   * isolation is unavailable or degrades to `'none'`.
   */
  checkIsolationCompliance(request: PolicyActionRequest): { allowed: boolean; reason?: string } {
    const required = (request.requiredIsolation ?? this.options.requiredIsolation ?? '').trim().toLowerCase();
    if (!required || required === 'none') {
      return { allowed: true };
    }

    const envSandbox = (process.env.WAZIR_SANDBOX ?? '').trim().toLowerCase();
    const rawEffective = request.effectiveIsolation ?? (envSandbox === 'none' ? 'none' : undefined);
    const effective = (rawEffective ?? '').trim().toLowerCase();

    if (!effective || effective === 'none') {
      return {
        allowed: false,
        reason: `policy requires '${required}' sandbox isolation, but effective isolation is '${effective || 'none'}' (refusing silent fallback to host execution)`,
      };
    }

    if (required === 'os' || required === 'required') {
      if (['bwrap', 'sandbox-exec', 'seatbelt', 'container'].includes(effective)) {
        return { allowed: true };
      }
      return {
        allowed: false,
        reason: `policy requires OS sandbox isolation, but effective isolation is '${effective}'`,
      };
    }

    if (required === 'seatbelt' || required === 'sandbox-exec') {
      if (effective === 'seatbelt' || effective === 'sandbox-exec') {
        return { allowed: true };
      }
      return {
        allowed: false,
        reason: `policy requires '${required}' isolation, but effective isolation is '${effective}'`,
      };
    }

    if (effective !== required) {
      return {
        allowed: false,
        reason: `policy requires '${required}' isolation, but effective isolation is '${effective}'`,
      };
    }

    return { allowed: true };
  }

  async authorize(request: PolicyActionRequest): Promise<PolicyDecision> {
    const decision = this.classify(request);
    return this.resolveAsk(request, decision);
  }

  async evaluate(request: PolicyActionRequest): Promise<PolicyDecision> {
    return this.authorize(request);
  }

  private async resolveAsk(request: PolicyActionRequest, decision: PolicyDecision): Promise<PolicyDecision> {
    if (decision.decision !== 'ask') {
      return decision;
    }

    // The queue is only useful when something is subscribed to answer it (the
    // fleet TUI). A plain `wa run` in a terminal has no subscriber, so route
    // the question to the interactive approver instead of parking it forever.
    const queue = this.options.approvalQueue;
    const useQueue = queue && (queue.hasSubscribers === undefined || queue.hasSubscribers || !this.options.approveCallback);
    if (queue && useQueue) {
      try {
        const approved = await queue.enqueue(request, decision);
        if (approved) {
          return {
            ...decision,
            decision: 'allow',
            rule: `${decision.rule}+user-approved`,
            reasons: [...decision.reasons, 'approved by user via approval queue'],
          };
        }
        return {
          ...decision,
          decision: 'deny',
          rule: decision.rule,
          reasons: [...decision.reasons, 'denied by user via approval queue'],
        };
      } catch {
        return {
          ...decision,
          decision: 'deny',
          rule: decision.rule,
          reasons: [...decision.reasons, 'approval queue resolution failed; denying'],
        };
      }
    }

    const approver = this.options.approveCallback;
    if (!approver) {
      return {
        ...decision,
        decision: 'deny',
        rule: `${decision.rule}+escalated-from-ask`,
        reasons: [...decision.reasons, 'approval required but no interactive approver is available; denying (never silently allowed)'],
      };
    }

    try {
      const approved = await approver(request, decision);
      if (approved === 'unavailable') {
        return {
          ...decision,
          decision: 'deny',
          rule: `${decision.rule}+escalated-from-ask`,
          reasons: [...decision.reasons, 'approval required but this session is non-interactive; denying (never silently allowed)'],
        };
      }
      void appendAuditEvent({
        type: 'approval_resolution',
        tool: request.tool,
        decision: approved ? 'allow' : 'deny',
        rule: decision.rule,
        reasons: decision.reasons,
        executionId: request.executionId,
        resolvedBy: 'interactive_approver',
        details: { input: request.input },
      }).catch(() => {});
      if (approved) {
        return {
          ...decision,
          decision: 'allow',
          rule: `${decision.rule}+user-approved`,
          reasons: [...decision.reasons, 'approved by user'],
        };
      }
      return {
        ...decision,
        decision: 'deny',
        rule: decision.rule,
        reasons: [...decision.reasons, 'denied by user'],
      };
    } catch {
      return {
        ...decision,
        decision: 'deny',
        rule: decision.rule,
        reasons: [...decision.reasons, 'approval callback failed; denying'],
      };
    }
  }

  /**
   * Explains how a shell command would be classified by policy without executing it.
   * Useful for operators inspecting policy rules and command security.
   */
  explainCommand(command: string, projectRoot?: string): PolicyDecision {
    const root = projectRoot ?? this.options.projectRoot;
    const request: PolicyActionRequest = {
      tool: 'shell',
      input: { command },
      projectRoot: root,
    };
    const decision = this.classify(request);
    decision.command = command;
    return decision;
  }

  classify(request: PolicyActionRequest): PolicyDecision {
    if (request.executionId && request.parentExecutionId) {
      this.linkParentExecution(request.executionId, request.parentExecutionId);
    }
    // A fenced execution may be registered with a sandbox requirement; the
    // registration wins over whatever the request itself claims.
    const registered = request.executionId ? this.specFenceByExecution.get(request.executionId) : undefined;
    const effective = registered?.requiredIsolation ? { ...request, requiredIsolation: registered.requiredIsolation } : request;
    const fence = this.evaluateSpecFence(effective);
    // Segment classification may discover compiler outputs before a later segment
    // denies the whole request. Only an allowed request may retain that provenance.
    const compiledBefore = new Map([...this.compiledOutputsByExecution]
      .map(([id, outputs]) => [id, new Set(outputs)] as const));
    const decision = fence ?? this.doClassify(effective);
    if (decision.decision !== 'allow') {
      this.compiledOutputsByExecution.clear();
      for (const [id, outputs] of compiledBefore) this.compiledOutputsByExecution.set(id, outputs);
    }
    decision.tool = request.tool;
    return decision;
  }

  private doClassify(request: PolicyActionRequest): PolicyDecision {
    const isolationCheck = this.checkIsolationCompliance(request);
    if (!isolationCheck.allowed) {
      return {
        decision: 'deny',
        rule: 'isolation-unavailable',
        reasons: [isolationCheck.reason ?? 'required sandbox isolation is unavailable'],
      };
    }

    const tool = request.tool;
    const projectRoot = request.projectRoot ?? this.options.projectRoot;
    const lower = tool.toLowerCase();
    if (lower === 'todo_write') {
      return {
        decision: 'allow',
        rule: 'scratchpad-allow',
        reasons: ['in-memory todo scratchpad has no external side effects'],
      };
    }
    if (lower === 'read_many_files') {
      const rawPaths = Array.isArray(request.input.paths) ? request.input.paths : undefined;
      if (!rawPaths || rawPaths.length === 0) {
        return {
          decision: 'deny',
          rule: 'filesystem-outside-deny',
          reasons: [`tool '${tool}' requires a non-empty paths array`],
        };
      }
      for (const entry of rawPaths) {
        if (typeof entry !== 'string' || entry.trim().length === 0) {
          return {
            decision: 'deny',
            rule: 'filesystem-outside-deny',
            reasons: [`tool '${tool}' paths entries must be non-empty strings`],
          };
        }
        const absolute = path.resolve(projectRoot, entry);
        if (!isRealpathInsideProject(projectRoot, absolute)) {
          return {
            decision: 'deny',
            rule: 'filesystem-outside-deny',
            reasons: [`path '${entry}' is outside project root '${projectRoot}'`],
          };
        }
      }
      return {
        decision: 'allow',
        rule: 'filesystem-project-allow',
        reasons: ['all read_many_files paths are inside project root'],
      };
    }
    if (lower === 'compact_memory') {
      return {
        decision: 'allow',
        rule: 'compaction-policy',
        reasons: ['agent requested context compaction via controller'],
      };
    }
    if (lower === 'remember_fact' || lower === 'recall_facts') {
      return {
        decision: 'allow',
        rule: 'fleet-memory-policy',
        reasons: [`'${tool}' only reads/writes the durable fleet-memory store, scoped to this project's root`],
      };
    }
    if (lower === 'web_search' || lower === 'web_fetch') {
      const web = this.options.web ?? {};
      const permitted = this.options.networkAllowed === true &&
        (lower === 'web_search' ? web.searchAllowed !== false : web.fetchAllowed !== false);
      return { decision: permitted ? 'allow' : 'deny', rule: 'web-network-policy',
        reasons: [permitted ? 'web access enabled by controller policy' : 'web access disabled by controller policy'] };
    }
    if (lower.startsWith('mcp.')) {
      const rule = this.mcpRules.get(tool);
      return { decision: rule?.effect ?? 'deny', rule: 'mcp-risk-policy', reasons: [rule ? `MCP ${rule.risk}` : 'MCP tool is not registered'] };
    }

    // 1. MCP — explicit approval only
    if (lower.startsWith('mcp:')) {
      // `mcp:<server>` or `mcp:<server>:<tool>`. An allow-list entry is either a
      // bare server name (every tool on it) or `server:tool` (that tool only), so
      // an operator can expose one tool of a server without the rest (F-25).
      const [server, ...toolParts] = tool.slice(4).split(':');
      const toolName = toolParts.join(':');
      const allowed = this.options.allowedMcpServers ?? [];
      if (allowed.includes(server) || allowed.includes(`${server}:*`)) {
        return { decision: 'allow', rule: 'mcp-explicit-approval', reasons: [`MCP server '${server}' is explicitly approved for all tools`] };
      }
      if (toolName && allowed.includes(`${server}:${toolName}`)) {
        return { decision: 'allow', rule: 'mcp-explicit-approval', reasons: [`MCP tool '${server}:${toolName}' is explicitly approved`] };
      }
      return {
        decision: 'deny',
        rule: 'mcp-explicit-approval',
        reasons: [`MCP ${toolName ? `tool '${server}:${toolName}'` : `server '${server}'`} is not in the allowed MCP list (explicit approval required)`],
      };
    }

    // 2. Project-scoped checks
    if (['test', 'lint', 'typecheck', 'build'].includes(lower)) {
      return {
        decision: 'allow',
        rule: 'project-checks-allow',
        reasons: [`'${tool}' runs inside the project root`],
      };
    }

    // 3. Filesystem tools — path containment
    if (FILE_TOOLS_READ.has(lower) || FILE_TOOLS_WRITE.has(lower)) {
      const rawPath = typeof request.input.path === 'string'
        ? request.input.path
        : typeof request.input.file === 'string'
          ? request.input.file
          : undefined;
      if (!rawPath) {
        // glob/search document `path` as optional, defaulting to the project
        // root — but this check used to deny both of them outright whenever
        // the model (correctly, per their own schema) omitted it, with a
        // message ("requires a path argument") that flatly contradicts what
        // the tool told the model. `read` has no such default (there's no
        // sensible "read the project root" as a single file), so it still
        // requires an explicit path.
        if (lower === 'glob' || lower === 'search') {
          return { decision: 'allow', rule: 'filesystem-project-root-allow', reasons: [`'${tool}' with no path defaults to the project root`] };
        }
        return { decision: 'deny', rule: 'filesystem-outside-deny', reasons: [`tool '${tool}' requires a path argument`] };
      }
      // A relative rawPath must resolve against the project root, not the
      // process's cwd (path.resolve(rawPath) alone would use cwd) — those
      // only coincide when the CLI happens to be invoked from projectRoot.
      const absolute = path.resolve(projectRoot, rawPath);
      if (isRealpathInsideProject(projectRoot, absolute)) {
        if (FILE_TOOLS_WRITE.has(lower)) {
          const protectedReason = protectedPathReason(projectRoot, absolute);
          if (protectedReason) {
            return { decision: 'ask', rule: 'filesystem-protected-ask', reasons: [`write to protected path '${rawPath}': ${protectedReason}`] };
          }
          this.trackWrittenPath(request.executionId, absolute);
        }
        return {
          decision: 'allow',
          rule: 'filesystem-project-allow',
          reasons: [`${FILE_TOOLS_WRITE.has(lower) ? 'write' : 'read'} path is inside project root`],
        };
      }
      return {
        decision: 'deny',
        rule: 'filesystem-outside-deny',
        reasons: [`path '${rawPath}' is outside project root '${projectRoot}'`],
      };
    }

    // 4. git — verb classification
    if (lower === 'git') {
      return this.classifyGit(request);
    }

    // 5. shell — command classification
    if (lower === 'shell') {
      return this.classifyShell(request);
    }

    // 5b. acp_harness — quarantined untrusted ACP harness dispatch & diff validation
    if (lower === 'acp_harness') {
      const targetPath = typeof request.input?.targetPath === 'string' ? request.input.targetPath : undefined;
      const changedFiles = Array.isArray(request.input?.changedFiles)
        ? (request.input.changedFiles.filter((f): f is string => typeof f === 'string'))
        : [];
      const pathsToCheck = [...(targetPath ? [targetPath] : []), ...changedFiles];
      for (const relPath of pathsToCheck) {
        if (!relPath || relPath.includes('\0') || relPath.split(/[\\/]+/).includes('..')) {
          return {
            decision: 'deny',
            rule: 'filesystem-outside-deny',
            reasons: [`acp_harness path '${relPath}' contains traversal or null byte`],
          };
        }
        const normalized = relPath.replace(/\\/g, '/').replace(/^\.\//, '');
        if (normalized.startsWith('.git/') || normalized === '.git' || normalized.startsWith('packages/policies/rego')) {
          return {
            decision: 'deny',
            rule: 'filesystem-outside-deny',
            reasons: [`acp_harness path '${relPath}' targets protected governance/git path`],
          };
        }
        const absolute = path.resolve(projectRoot, relPath);
        if (!isRealpathInsideProject(projectRoot, absolute)) {
          return {
            decision: 'deny',
            rule: 'filesystem-outside-deny',
            reasons: [`acp_harness path '${relPath}' is outside project root '${projectRoot}'`],
          };
        }
      }
      return {
        decision: 'allow',
        rule: 'v3-acp-harness-quarantined',
        reasons: ['ACP harness runs in untrusted worktree quarantine'],
      };
    }

    // 6. Unknown tools
    return {
      decision: 'deny',
      rule: 'unknown-tool',
      reasons: [`tool '${tool}' is not registered; unknown tools are denied by default`],
    };
  }

  private classifyGit(request: PolicyActionRequest): PolicyDecision {
    const args = Array.isArray(request.input.args)
      ? (request.input.args as unknown[]).map((a) => String(a))
      : [];
    if (args.some((a) => /[\r\n]/.test(a))) {
      return { decision: 'deny', rule: 'git-push-deny', reasons: ['git arguments may not contain line breaks'] };
    }
    const verbIndex = args.findIndex((a) => !a.startsWith('-'));
    const verb = verbIndex === -1 ? '' : args[verbIndex];
    const globalOptions = verbIndex === -1 ? args : args.slice(0, verbIndex);
    const verbArgs = verbIndex === -1 ? [] : args.slice(verbIndex + 1);

    if (args.some((arg) => ['-c', '--exec-path', '--upload-pack', '--receive-pack'].some((flag) => flagMatches(arg, flag)))) {
      return { decision: 'deny', rule: 'git-push-deny', reasons: ['git option can inject configuration or execute another program; denied'] };
    }

    // Global options come before the verb and can point git at another
    // repository or inject config that executes commands (`-c core.fsmonitor`,
    // `-c alias.status=!sh`), so a "read-only" verb is no longer read-only.
    for (const option of globalOptions) {
      if (GIT_GLOBAL_DENY_FLAGS.some((flag) => flagMatches(option, flag))) {
        return { decision: 'deny', rule: 'git-push-deny', reasons: [`git global option '${option}' can redirect git or inject executable configuration; denied`] };
      }
    }

    if (verb === 'reset' && args.includes('--hard')) {
      return { decision: 'deny', rule: 'git-push-deny', reasons: ['git reset --hard is destructive and denied'] };
    }

    if (GIT_ALLOW.has(verb) || GIT_CONDITIONAL.has(verb)) {
      for (const arg of verbArgs) {
        if (GIT_READ_VERB_DENY_FLAGS.some((flag) => flagMatches(arg, flag))) {
          return { decision: 'deny', rule: 'git-push-deny', reasons: [`git ${verb} ${arg} writes a file or runs an external program; denied`] };
        }
      }
    }

    if (GIT_NETWORK_READ_VERBS.has(verb) && !this.options.networkAllowed) {
      return { decision: 'deny', rule: 'network-default-deny', reasons: [`git ${verb} contacts a remote and network access is disabled by default policy`] };
    }
    if (GIT_ALLOW.has(verb)) {
      return { decision: 'allow', rule: 'git-read-allow', reasons: [`git ${verb} is a read-only command`] };
    }
    if (GIT_CONDITIONAL.has(verb)) {
      return this.classifyGitConditionalVerb(verb, verbArgs);
    }
    if (GIT_DENY.has(verb)) {
      return {
        decision: 'deny',
        rule: 'git-push-deny',
        reasons: [`git ${verb} is denied by default policy (publishing/destructive)`],
      };
    }
    if (GIT_ASK.has(verb)) {
      return {
        decision: 'ask',
        rule: 'git-write-ask',
        reasons: [`git ${verb} modifies local state and requires approval`],
      };
    }

    return { decision: 'ask', rule: 'git-write-ask', reasons: [`git ${verb || '(unknown)'} requires approval`] };
  }

  /** `branch` / `remote` / `config` are reads only for specific argument shapes. */
  private classifyGitConditionalVerb(verb: string, verbArgs: string[]): PolicyDecision {
    const ask = (why: string): PolicyDecision => ({ decision: 'ask', rule: 'git-write-ask', reasons: [`git ${verb} ${why}`] });
    const flags = verbArgs.filter((a) => a.startsWith('-'));
    const positionals = verbArgs.filter((a) => !a.startsWith('-'));

    if (verb === 'branch') {
      const unknownFlag = flags.find((f) => !GIT_BRANCH_READ_FLAGS.has(f.split('=')[0]));
      if (unknownFlag) return ask(`with '${unknownFlag}' modifies branches and requires approval`);
      const listing = flags.some((f) => ['--list', '-l', '--contains', '--no-contains', '--merged', '--no-merged', '--points-at', '--show-current', '-a', '-r', '--all', '--remotes'].includes(f.split('=')[0]));
      if (positionals.length > 0 && !listing) return ask(`'${positionals[0]}' creates a branch and requires approval`);
      return { decision: 'allow', rule: 'git-read-allow', reasons: ['git branch (listing form) is read-only'] };
    }

    if (verb === 'remote') {
      if (verbArgs.length === 0 || (positionals.length === 0 && flags.every((f) => f === '-v' || f === '--verbose'))) {
        return { decision: 'allow', rule: 'git-read-allow', reasons: ['git remote (listing form) is read-only'] };
      }
      if (GIT_REMOTE_READ_SUBCOMMANDS.has(positionals[0] ?? '') && !flags.some((f) => f === '--push' && positionals[0] !== 'get-url')) {
        return { decision: 'allow', rule: 'git-read-allow', reasons: [`git remote ${positionals[0]} is read-only`] };
      }
      return ask(`${positionals[0] ?? flags[0] ?? ''} modifies remotes and requires approval`);
    }

    // config
    if (flags.some((f) => GIT_CONFIG_WRITE_FLAGS.some((w) => flagMatches(f, w)))) {
      return ask('with a write/edit/file option modifies configuration and requires approval');
    }
    const reading = flags.some((f) => GIT_CONFIG_GET_FLAGS.has(f.split('=')[0]) && /^(--get|--get-all|--get-regexp|--get-urlmatch|--list|-l)$/.test(f.split('=')[0]));
    const unknownFlag = flags.find((f) => !GIT_CONFIG_GET_FLAGS.has(f.split('=')[0]));
    if (!reading || unknownFlag || positionals.length > 1) {
      return ask('sets a configuration value (hooks, aliases and fsmonitor can execute commands) and requires approval');
    }
    return { decision: 'allow', rule: 'git-read-allow', reasons: ['git config (get/list form) is read-only'] };
  }

  private classifyShell(request: PolicyActionRequest & { isSubshell?: boolean }, allowArtifactExecution = true): PolicyDecision {
    const command = typeof request.input.command === 'string' ? request.input.command.trim() : '';
    if (!command) {
      return { decision: 'deny', rule: 'shell-unknown-ask', reasons: ['empty shell command'] };
    }

    // `sh -c` runs each line as its own command, but shell-quote treats a line
    // break as plain whitespace, so `ls\nrm -rf ~` would be classified as one
    // `ls` invocation (F-4). Multi-line command text is never auto-classified.
    if (/[\r\n]/.test(command)) {
      return { decision: 'deny', rule: 'shell-dangerous-deny', reasons: ['shell command contains a line break; chain commands with && or ; instead'] };
    }

    // shell-quote does not understand backtick substitution; rewrite it to $(...) so it is inspected too.
    let normalized = command.replace(/\\`([^`\\]+)\\`/g, '$($1)');
    normalized = normalized.replace(/`([^`]*)`/g, '$($1)');

    let entries: ParseEntry[];
    try {
      // Keep `$VAR` as a visible marker instead of expanding it to '' so a
      // path such as `$HOME/.ssh` is recognised as unverifiable rather than
      // silently becoming the project-relative `/.ssh`.
      entries = parseShell(normalized, (key: string) => `$${key}`);
    } catch (error) {
      return {
        decision: 'deny',
        rule: 'shell-unknown-ask',
        reasons: [`shell command could not be parsed: ${error instanceof Error ? error.message : String(error)}`],
      };
    }

    // Grouping and command substitution must not turn a tracked artifact into a
    // bare invocation after splitSegments discards the shell operators.
    const allowSegmentArtifactExecution = allowArtifactExecution && !entries.some(
      (entry) => typeof entry !== 'string' && 'op' in entry && ['(', '<(', '>('].includes(entry.op),
    );
    const segments = splitSegments(entries);
    if (segments.length === 0) {
      return { decision: 'deny', rule: 'shell-unknown-ask', reasons: ['shell command contains no executable command'] };
    }

    const projectRoot = request.projectRoot ?? this.options.projectRoot;
    const decisions: PolicyDecision[] = [];
    for (const segment of segments) {
      decisions.push(...this.classifyShellSegment(segment, projectRoot, request.executionId, request.effectiveIsolation, allowSegmentArtifactExecution && !request.isSubshell));
    }

    // `curl https://x | sh`, `bash <(wget -O- x)`: a fetch feeding an
    // interpreter is remote code execution even when network access is on and
    // each half alone would only ask (governance hardening G-8).
    const byPipeline = new Map<number, string[]>();
    for (const segment of segments) {
      const { name } = resolveCommand(segment.words);
      const list = byPipeline.get(segment.pipeline ?? -1) ?? [];
      list.push(name);
      byPipeline.set(segment.pipeline ?? -1, list);
    }
    for (const names of byPipeline.values()) {
      const fetch = names.find((n) => NETWORK_COMMANDS.has(n));
      const interpreter = names.find((n) => CODE_INTERPRETERS.has(n));
      if (fetch && interpreter && names.length > 1) {
        decisions.push({
          decision: 'deny',
          rule: 'shell-dangerous-deny',
          reasons: [`'${fetch}' output is fed to the interpreter '${interpreter}' (download-and-execute); denied`],
        });
      }
    }

    const merged = mostRestrictive(decisions);
    if (segments.length > 1) {
      merged.reasons.unshift(`command line contains ${segments.length} sub-commands; each was classified and the most restrictive decision applies`);
    }
    return merged;
  }

  private classifyShellSegment(segment: ShellSegment, projectRoot: string, executionId?: string, effectiveIsolation?: string, allowArtifactExecution = true): PolicyDecision[] {
    const decisions: PolicyDecision[] = [];
    const text = segment.words.join(' ');

    for (const redirect of segment.redirects) {
      const decision = this.classifyRedirect(redirect, projectRoot, executionId);
      if (decision) decisions.push(decision);
    }

    if (segment.words.length === 0) {
      return decisions;
    }

    // Inspect any command substitutions embedded inside quoted words (e.g. "outer $(reboot)")
    const substitutions: string[] = [];
    for (const word of segment.words) {
      const match = word.match(/\$\((.+)\)/);
      if (match) {
        substitutions.push(match[1]);
        decisions.push(this.classifyShell({ tool: 'shell', input: { command: match[1] }, projectRoot, executionId, effectiveIsolation }, false));
      }
    }

    // Assignments that hijack the command or inject code into it (G-2).
    const resolvedName = resolveCommand(segment.words).name;
    for (const assignment of leadingAssignments(segment.words, resolvedName)) {
      if (DANGEROUS_ENV_ASSIGNMENT.test(assignment)) {
        const variable = assignment.slice(0, assignment.indexOf('='));
        decisions.push({
          decision: 'ask',
          rule: 'shell-env-injection-ask',
          reasons: [`environment assignment '${variable}=...' can change which program runs or inject code into it; approval required`],
        });
      }
    }

    // `env -S "sudo ls"` re-splits its argument into a command line.
    const split = envSplitString(segment.words);
    if (split !== undefined) {
      decisions.push({ decision: 'ask', rule: 'shell-unknown-ask', reasons: ["'env -S' re-splits its argument into a new command line; approval required"] });
      if (split.trim()) decisions.push(this.classifyShell({ tool: 'shell', input: { command: split }, projectRoot, executionId, effectiveIsolation }, false));
    }

    if (this.options.denyCommands?.some((d) => text.startsWith(d))) {
      decisions.push({ decision: 'deny', rule: 'shell-dangerous-deny', reasons: [`command matches operator deny list: ${text}`] });
      return decisions;
    }
    // Word-boundary match: an allow entry `ls` must not also allow `lsof`/`lsblk` (G-11).
    if (this.options.allowCommands?.some((a) => text === a || text.startsWith(a.endsWith(' ') ? a : `${a} `))) {
      decisions.push({ decision: 'allow', rule: 'shell-safe-allow', reasons: [`command matches operator allow list: ${text}`] });
      return decisions;
    }

    const { name, args } = resolveCommand(segment.words);

    // `bash -c "$(curl ...)"`: an interpreter running fetched text (G-8).
    if (CODE_INTERPRETERS.has(name)) {
      const fetched = [...substitutions, ...args.flatMap((a) => [...a.matchAll(/\$\((.+)\)|`([^`]*)`/g)].map((m) => m[1] ?? m[2] ?? ''))]
        .find((inner) => this.mentionsNetworkCommand(inner));
      if (fetched !== undefined) {
        decisions.push({ decision: 'deny', rule: 'shell-dangerous-deny', reasons: [`'${name}' would execute text fetched by '${fetched.trim()}' (download-and-execute); denied`] });
        return decisions;
      }
    }
    if (name === 'git') {
      const gitDecision = this.classifyGit({ tool: 'git', input: { args }, projectRoot });
      decisions.push(gitDecision.decision === 'allow' && args[0] === 'config'
        ? { decision: 'ask', rule: 'git-write-ask', reasons: ['git config requires approval in shell commands'] }
        : gitDecision);
      return decisions;
    }

    if (
      SHELL_INTERPRETERS.has(name) &&
      args.length === 2 &&
      /^-[a-zA-Z]*c[a-zA-Z]*$/.test(args[0]) &&
      typeof args[1] === 'string' &&
      !args[1].includes('$(') &&
      !args[1].includes('`')
    ) {
      const inner = this.classifyShell({
        tool: 'shell',
        input: { command: args[1] },
        projectRoot,
        executionId,
        effectiveIsolation,
        isSubshell: true,
      }, false);
      decisions.push(inner);
      // Extra shell flags (`-l` sources profile files, `-i` rc files) can run
      // code beyond the inspected string, so they never auto-allow.
      if (args[0] !== '-c' && inner.decision === 'allow') {
        decisions.push({ decision: 'ask', rule: 'shell-unknown-ask', reasons: [`'${name} ${args[0]}' may source startup files before the command; approval required`] });
      }
      return decisions;
    }

    // `git` through the shell gets the same verb rules as the git tool
    // (`git push` was only an ask here while the git tool denies it), but
    // never more permissive than the generic state-modifying ask (G-9).
    if (name === 'git') {
      const gitDecision = this.classifyGit({ tool: 'git', input: { args }, projectRoot });
      if (gitDecision.decision === 'deny') {
        decisions.push(gitDecision);
        return decisions;
      }
    }

    // Running a binary this exact task already compiled via an already-approved compile
    // step isn't really "an arbitrary unknown command" — the source that produced it was
    // already scrutinized when the compile itself was allowed. Narrower than trusting any
    // executable: only ones this task's own compile output is tracked under (see
    // trackCompiledOutput), and only a bare `./path`/absolute-path invocation, not e.g.
    // `bash -c "$(cat ./hello)"` trying to launder it through another command.
    // resolveCommand() basenames its result (so `wrapper` unwrapping works uniformly),
    // which strips the very `./`/`/` prefix this check needs — read it off the raw word.
    const rawFirstWord = stripAssignments(segment.words)[0] ?? '';
    if (allowArtifactExecution && (rawFirstWord.startsWith('./') || rawFirstWord.startsWith('.\\') || rawFirstWord.startsWith('/') || /^[a-zA-Z]:[/\\]/.test(rawFirstWord)) && !rawFirstWord.includes('..')) {
      const absolute = path.resolve(projectRoot, rawFirstWord);
      if (this.isTrackedCompiledOutput(executionId, absolute)) {
        decisions.push({
          decision: 'allow',
          rule: 'shell-compiled-binary-allow',
          reasons: [`'${rawFirstWord}' is a binary this task already compiled via an approved compile step`],
        });
        return decisions;
      }
      if (this.options.allowWorkspaceArtifactExecution === true && isInside(projectRoot, absolute)) {
        const protectedReason = protectedPathReason(projectRoot, absolute);
        if (protectedReason) {
          decisions.push({
            decision: 'ask',
            rule: 'shell-workspace-artifact-ask',
            reasons: [`execution of workspace artifact in protected path '${rawFirstWord}': ${protectedReason}`],
          });
          return decisions;
        }
        const sandboxDisabled =
          (effectiveIsolation ?? '').trim().toLowerCase() === 'none' ||
          (process.env.WAZIR_SANDBOX ?? '').trim().toLowerCase() === 'none';
        if (sandboxDisabled) {
          decisions.push({
            decision: 'ask',
            rule: 'shell-workspace-artifact-ask',
            reasons: [`execution of workspace artifact '${rawFirstWord}' requires approval when sandbox isolation is disabled (effectiveIsolation=none)`],
          });
          return decisions;
        }
        decisions.push({
          decision: 'allow',
          rule: 'shell-workspace-artifact-allow',
          reasons: [`'${rawFirstWord}' is an executable artifact inside the isolated workspace`],
        });
        return decisions;
      }
    }

    const buildDecision = this.classifyBuildWorkspace(name, args, projectRoot, executionId);
    if (buildDecision) {
      decisions.push(buildDecision);
      // make/cargo/go/ninja run model-authored recipes and build scripts. That
      // is only acceptable unattended inside the OS sandbox, exactly like the
      // workspace-artifact rule above (G-10).
      const sandboxDisabled =
        (effectiveIsolation ?? '').trim().toLowerCase() === 'none' ||
        (process.env.WAZIR_SANDBOX ?? '').trim().toLowerCase() === 'none';
      if (buildDecision.decision === 'allow' && sandboxDisabled && ['make', 'cmake', 'ninja', 'cargo', 'go'].includes(name)) {
        decisions.push({
          decision: 'ask',
          rule: 'shell-build-workspace-ask',
          reasons: [`'${name}' executes project-defined build steps and requires approval when sandbox isolation is disabled (effectiveIsolation=none)`],
        });
      }
      return decisions;
    }

    const testDecision = this.classifyTestWorkspace(name, args, projectRoot, executionId);
    if (testDecision) {
      decisions.push(testDecision);
      return decisions;
    }

    decisions.push(this.classifyCommandName(name));
    if (SAFE_SHELL_COMMANDS.has(name)) {
      decisions.push(...this.classifySafeCommandArgs(name, args, projectRoot, executionId, effectiveIsolation));
      // `echo /etc/passwd | xargs cat`: the paths xargs hands to `cat` come
      // from stdin, so nothing above could inspect them (second-pass S-2).
      const viaXargs = stripAssignments(segment.words).some((w, i) => i < segment.words.length - 1 && basename(w) === 'xargs');
      if (viaXargs && PATH_READING_COMMANDS.has(name)) {
        decisions.push({ decision: 'ask', rule: 'shell-unknown-ask', reasons: [`'${name}' via xargs receives its file arguments from stdin, which cannot be checked against the project root`] });
      }
    }

    return decisions;
  }

  private classifyTestWorkspace(
    name: string,
    args: string[],
    projectRoot: string,
    executionId?: string,
  ): PolicyDecision | null {
    if (!TEST_FILE_INTERPRETERS.has(name)) return null;
    if (args.length !== 1) return null;
    const target = args[0];
    if (!target || target.startsWith('-')) return null;
    if (target.includes('$') || target.startsWith('~') || target.split(/[/\\]/).includes('..')) return null;
    if (!TEST_FILE_NAME_PATTERN.test(target)) return null;

    const absolute = path.resolve(projectRoot, target);
    if (!isInside(projectRoot, absolute)) return null;
    if (protectedPathReason(projectRoot, absolute)) return null;
    if (!existsSync(absolute)) return null;
    // A file matching the test-naming convention that this same execution just wrote or
    // edited is not a pre-existing test to trust — running it would launder arbitrary
    // model-authored code through an auto-approved interpreter call.
    if (this.wasWrittenThisExecution(executionId, absolute)) return null;

    return {
      decision: 'allow',
      rule: 'shell-test-workspace-allow',
      reasons: [`'${name} ${target}' runs an existing test file confined to the project root`],
    };
  }

  private classifyBuildWorkspace(
    name: string,
    args: string[],
    projectRoot: string,
    executionId?: string,
  ): PolicyDecision | null {
    const BUILD_TOOLS = new Set([
      'make', 'cmake', 'ninja', 'cargo', 'go',
      'g++', 'gcc', 'clang', 'clang++', 'cc', 'c++', 'rustc', 'swiftc',
    ]);

    if (!BUILD_TOOLS.has(name)) return null;

    const checkPathInside = (target: string, desc: string): PolicyDecision | null => {
      if (!target || target === '/dev/null') return null;
      if (target.includes('$') || target.startsWith('~')) {
        return {
          decision: 'ask',
          rule: 'shell-unknown-ask',
          reasons: [`${desc} '${target}' contains shell expansions and cannot be verified inside workspace`],
        };
      }
      const absolute = path.resolve(projectRoot, target);
      if (!isInside(projectRoot, absolute)) {
        return {
          decision: 'deny',
          rule: 'filesystem-outside-deny',
          reasons: [`${desc} '${target}' is outside project root '${projectRoot}'`],
        };
      }
      const protectedReason = protectedPathReason(projectRoot, absolute);
      if (protectedReason) {
        return {
          decision: 'ask',
          rule: 'filesystem-protected-ask',
          reasons: [`${desc} '${target}' writes to a protected path: ${protectedReason}`],
        };
      }
      return null;
    };

    if (name === 'make') {
      for (let i = 0; i < args.length; i++) {
        const arg = args[i];
        if (arg === '-C' || arg === '--directory') {
          const dir = args[i + 1] ?? '';
          i++;
          const check = checkPathInside(dir, 'make directory argument');
          if (check) return check;
        } else if (arg.startsWith('-C') && arg.length > 2) {
          const check = checkPathInside(arg.slice(2), 'make directory argument');
          if (check) return check;
        } else if (arg.startsWith('--directory=')) {
          const check = checkPathInside(arg.slice('--directory='.length), 'make directory argument');
          if (check) return check;
        } else if (arg === '-f' || arg === '--file') {
          const file = args[i + 1] ?? '';
          i++;
          const check = checkPathInside(file, 'makefile path');
          if (check) return check;
        } else if (arg.startsWith('--file=')) {
          const check = checkPathInside(arg.slice('--file='.length), 'makefile path');
          if (check) return check;
        } else if (/^(DESTDIR|PREFIX)=/i.test(arg)) {
          const val = arg.split('=')[1];
          const check = checkPathInside(val, `make variable '${arg}'`);
          if (check) return check;
        } else if (!arg.startsWith('-') && !arg.includes('=')) {
          const lower = arg.toLowerCase();
          if (lower === 'install' || lower.startsWith('install-') || lower === 'uninstall') {
            return {
              decision: 'ask',
              rule: 'shell-build-workspace-install-ask',
              reasons: [`'make ${arg}' may mutate system directories outside the workspace and requires approval`],
            };
          }
          if (arg.startsWith('/') || arg.startsWith('~') || arg.split('/').includes('..')) {
            const check = checkPathInside(arg, 'target path');
            if (check) return check;
          }
        }
      }
      return {
        decision: 'allow',
        rule: 'shell-build-workspace-allow',
        reasons: ["'make' is a workspace-local build command confined to the project root"],
      };
    }

    if (name === 'cmake') {
      for (let i = 0; i < args.length; i++) {
        const arg = args[i];
        if (arg === '-B' || arg === '-S' || arg === '--build' || arg === '--install') {
          const target = args[i + 1] ?? '';
          i++;
          if (arg === '--install') {
            return {
              decision: 'ask',
              rule: 'shell-build-workspace-install-ask',
              reasons: [`'cmake --install' may mutate system directories outside the workspace and requires approval`],
            };
          }
          const check = checkPathInside(target, `cmake ${arg}`);
          if (check) return check;
        } else if (arg.startsWith('-B') && arg.length > 2) {
          const check = checkPathInside(arg.slice(2), 'cmake -B');
          if (check) return check;
        } else if (arg.startsWith('--build=') || arg.startsWith('--install=')) {
          if (arg.startsWith('--install=')) {
            return {
              decision: 'ask',
              rule: 'shell-build-workspace-install-ask',
              reasons: [`'cmake --install' may mutate system directories outside the workspace and requires approval`],
            };
          }
          const check = checkPathInside(arg.split('=')[1], 'cmake build dir');
          if (check) return check;
        } else if (arg === '--target' || arg.startsWith('--target=')) {
          const target = arg.startsWith('--target=') ? arg.slice(9) : (args[i + 1] ?? '');
          if (target.toLowerCase() === 'install') {
            return {
              decision: 'ask',
              rule: 'shell-build-workspace-install-ask',
              reasons: [`'cmake --target install' may mutate system directories outside the workspace and requires approval`],
            };
          }
        } else if (!arg.startsWith('-') && !arg.includes('=')) {
          if (arg.startsWith('/') || arg.startsWith('~') || arg.split('/').includes('..')) {
            const check = checkPathInside(arg, 'cmake path argument');
            if (check) return check;
          }
        }
      }
      return {
        decision: 'allow',
        rule: 'shell-build-workspace-allow',
        reasons: ["'cmake' is a workspace-local build command confined to the project root"],
      };
    }

    if (name === 'ninja') {
      for (let i = 0; i < args.length; i++) {
        const arg = args[i];
        if (arg === '-C') {
          const dir = args[i + 1] ?? '';
          i++;
          const check = checkPathInside(dir, 'ninja directory');
          if (check) return check;
        } else if (!arg.startsWith('-')) {
          if (arg.toLowerCase() === 'install') {
            return {
              decision: 'ask',
              rule: 'shell-build-workspace-install-ask',
              reasons: [`'ninja install' may mutate system directories outside the workspace and requires approval`],
            };
          }
          if (arg.startsWith('/') || arg.startsWith('~') || arg.split('/').includes('..')) {
            const check = checkPathInside(arg, 'ninja target path');
            if (check) return check;
          }
        }
      }
      return {
        decision: 'allow',
        rule: 'shell-build-workspace-allow',
        reasons: ["'ninja' is a workspace-local build command confined to the project root"],
      };
    }

    if (name === 'cargo') {
      const subcommand = args.find((a) => !a.startsWith('-')) ?? '';
      if (subcommand === 'install') {
        return {
          decision: 'ask',
          rule: 'shell-build-workspace-install-ask',
          reasons: ["'cargo install' installs binaries outside workspace and requires approval"],
        };
      }
      if (['build', 'check', 'test', 'run', 'clippy', 'bench'].includes(subcommand)) {
        for (let i = 0; i < args.length; i++) {
          const arg = args[i];
          if (arg === '--target-dir' || arg === '--manifest-path') {
            const target = args[i + 1] ?? '';
            i++;
            const check = checkPathInside(target, `cargo ${arg}`);
            if (check) return check;
          } else if (arg.startsWith('--target-dir=') || arg.startsWith('--manifest-path=')) {
            const check = checkPathInside(arg.split('=')[1], `cargo ${arg}`);
            if (check) return check;
          }
        }
        return {
          decision: 'allow',
          rule: 'shell-build-workspace-allow',
          reasons: [`'cargo ${subcommand}' is a workspace-local build command confined to the project root`],
        };
      }
    }

    if (name === 'go') {
      const subcommand = args.find((a) => !a.startsWith('-')) ?? '';
      if (subcommand === 'install') {
        return {
          decision: 'ask',
          rule: 'shell-build-workspace-install-ask',
          reasons: ["'go install' installs binaries outside workspace and requires approval"],
        };
      }
      if (['build', 'test', 'vet', 'run'].includes(subcommand)) {
        for (let i = 0; i < args.length; i++) {
          const arg = args[i];
          if (arg === '-o') {
            const target = args[i + 1] ?? '';
            i++;
            const check = checkPathInside(target, 'go -o output target');
            if (check) return check;
            this.trackCompiledOutput(executionId, path.resolve(projectRoot, target));
          }
        }
        return {
          decision: 'allow',
          rule: 'shell-build-workspace-allow',
          reasons: [`'go ${subcommand}' is a workspace-local build command confined to the project root`],
        };
      }
    }


    if (['g++', 'gcc', 'clang', 'clang++', 'cc', 'c++', 'rustc', 'swiftc'].includes(name)) {
      // Plugins, sub-tool wrappers, alternate linkers and spec/response files
      // execute arbitrary programs at compile time; `-fplugin=/tmp/x.so` was
      // auto-allowed (governance hardening G-5).
      for (let i = 0; i < args.length; i++) {
        if (compilerExecOption(name, args, i)) {
          return {
            decision: 'deny',
            rule: 'shell-dangerous-deny',
            reasons: [`'${name} ${args[i]}${args[i] === '-C' ? ` ${args[i + 1]}` : ''}' loads or executes another program at compile time; denied`],
          };
        }
      }
      for (let i = 0; i < args.length; i++) {
        const arg = args[i];
        if (arg === '-o' || arg === '--out-dir') {
          const target = args[i + 1] ?? '';
          i++;
          const check = checkPathInside(target, `${name} output target`);
          if (check) return check;
          this.trackCompiledOutput(executionId, path.resolve(projectRoot, target));
        } else if (arg.startsWith('-o') && arg.length > 2) {
          const target = arg.slice(2);
          const check = checkPathInside(target, `${name} output target`);
          if (check) return check;
          this.trackCompiledOutput(executionId, path.resolve(projectRoot, target));
        } else if (arg.startsWith('--out-dir=')) {
          const target = arg.slice('--out-dir='.length);
          const check = checkPathInside(target, `${name} output directory`);
          if (check) return check;
          this.trackCompiledOutput(executionId, path.resolve(projectRoot, target));
        } else if (!arg.startsWith('-') && !arg.includes('=')) {
          if (arg.startsWith('/') || arg.startsWith('~') || arg.split('/').includes('..')) {
            const check = checkPathInside(arg, `${name} source file`);
            if (check) return check;
          }
        }
      }
      return {
        decision: 'allow',
        rule: 'shell-build-workspace-allow',
        reasons: [`'${name}' is a workspace-local compile command confined to the project root`],
      };
    }

    return null;
  }

  /**
   * A binary on the safe list is only safe for its read-only argument shapes.
   * This checks the flags that make it execute a program or write a file, and
   * applies project containment to every path it would read.
   */
  private classifySafeCommandArgs(
    name: string,
    args: string[],
    projectRoot: string,
    executionId?: string,
    effectiveIsolation?: string,
  ): PolicyDecision[] {
    const decisions: PolicyDecision[] = [];
    const execFlags = EXEC_FLAGS[name] ?? [];
    const outputFlags = OUTPUT_FLAGS[name] ?? [];
    const valueFlags = NON_PATH_VALUE_FLAGS[name] ?? [];
    const pathValueFlags = ['--files0-from', '-f', '--file', ...(name === 'find' ? ['-newer', '-anewer', '-cnewer', '-samefile', '-newerBB', '-newermm', '-newerBm', '-newermB'] : [])];
    let positionalIndex = 0;
    const patternGiven = PATTERN_FIRST_COMMANDS.has(name) && args.some((a) => ['-e', '--regexp', '-f', '--file'].some((f) => flagMatches(a, f)));

    for (let i = 0; i < args.length; i++) {
      const arg = args[i];

      if (arg === '--') {
        for (const rest of args.slice(i + 1)) decisions.push(...this.classifyReadPath(name, rest, projectRoot));
        break;
      }

      // `ps eww` / `ps -E` print other processes' environments, i.e. the
      // operator's API keys (same rationale as excluding env/printenv, F-13).
      if (name === 'ps' && (arg === '-E' || (!arg.startsWith('-') && /e/.test(arg)) || /^-[a-zA-Z]*E/.test(arg))) {
        decisions.push({ decision: 'ask', rule: 'shell-unknown-ask', reasons: [`'ps ${arg}' prints process environments (credentials) and requires approval`] });
        continue;
      }

      if (name === 'javac' && (JAVAC_EXEC_OPTIONS.some((f) => flagMatches(arg, f)) || arg.startsWith('-J') || arg.startsWith('@'))) {
        decisions.push({ decision: 'deny', rule: 'shell-dangerous-deny', reasons: [`'javac ${arg}' loads annotation processors, compiler plugins or JVM agents (arbitrary code); denied`] });
        continue;
      }

      if (name === 'find' && arg === '-delete') {
        decisions.push({ decision: 'ask', rule: 'shell-unknown-ask', reasons: ['find -delete removes files and requires approval'] });
        continue;
      }

      const execFlag = execFlags.find((f) => flagMatches(arg, f));
      if (execFlag) {
        if (name === 'find' && ['-exec', '-execdir', '-ok', '-okdir'].includes(execFlag)) {
          // `find -exec <cmd> ...` is as safe as `<cmd> ...` itself: the whole
          // clause (not just its command name) is classified, so its own path
          // arguments are containment-checked (`-exec cat /etc/passwd`). The
          // clause ends at `;` or at `{} +`; before, a `+`-terminated clause
          // swallowed everything up to a later `;`, hiding a second
          // `-exec rm ...` entirely (governance hardening G-1).
          let end = i + 1;
          while (end < args.length && args[end] !== ';' && !(args[end] === '+' && args[end - 1] === '{}')) end++;
          const rawWords = args.slice(i + 1, end);
          if (rawWords.length === 0 || (rawWords.length === 1 && (rawWords[0] === '+' || rawWords[0] === ';'))) {
            decisions.push({
              decision: 'deny',
              rule: 'shell-dangerous-deny',
              reasons: [`'find ${execFlag}' requires an inner command; denied`],
            });
          } else {
            const clause = rawWords.map((w) => (w === '{}' ? '.' : w));
            decisions.push(...this.classifyShellSegment({ words: clause, redirects: [] }, projectRoot, executionId, effectiveIsolation, false));
          }
          i = end;
          continue;
        }
        decisions.push({ decision: 'deny', rule: 'shell-dangerous-deny', reasons: [`'${name} ${execFlag}' executes an arbitrary program under a read-only command; denied`] });
        continue;
      }

      const outputFlag = outputFlags.find((f) => flagMatches(arg, f) || attachedValue(arg, f) !== undefined);
      if (outputFlag) {
        const target = attachedValue(arg, outputFlag) ?? args[++i] ?? '';
        const writeDecision = this.classifyWriteTarget(`${name} ${outputFlag}`, target, projectRoot, executionId);
        decisions.push(writeDecision);
        if (writeDecision.decision === 'allow' && NATIVE_COMPILER_COMMANDS.has(name) && target) {
          this.trackCompiledOutput(executionId, path.resolve(projectRoot, target));
        }
        continue;
      }

      if (arg.startsWith('-') && arg.length > 1) {
        // Flags whose value is a file the command reads (`grep -f FILE`,
        // `wc --files0-from=FILE`); `sort -f` is "fold case", not a file.
        const takesPath = pathValueFlags.includes(arg) && !(name === 'sort' && arg === '-f') && !(name === 'cut' && arg === '-f') && !(name === 'uniq' && arg === '-f');
        if (takesPath) {
          const target = args[++i];
          if (target !== undefined) decisions.push(...this.classifyReadPath(name, target, projectRoot));
          continue;
        }
        if (valueFlags.includes(arg)) {
          i += 1; // the next argument is this flag's non-path value
          continue;
        }
        const eq = arg.indexOf('=');
        if (eq > 0) {
          if (!valueFlags.includes(arg.slice(0, eq))) {
            decisions.push(...this.classifyReadPath(name, arg.slice(eq + 1), projectRoot));
          }
        } else if (!arg.startsWith('--') && !valueFlags.includes(arg.slice(0, 2))) {
          // `-f/etc/passwd`-style attached values: anything from the first
          // path character on is treated as a path.
          const pathStart = arg.search(/[/~]/);
          if (pathStart > 0) decisions.push(...this.classifyReadPath(name, arg.slice(pathStart), projectRoot));
        }
        continue;
      }

      if (PATTERN_FIRST_COMMANDS.has(name) && positionalIndex === 0 && !patternGiven) {
        positionalIndex += 1; // the pattern, not a file
        continue;
      }
      positionalIndex += 1;
      decisions.push(...this.classifyReadPath(name, arg, projectRoot));
    }
    return decisions;
  }

  /**
   * Containment check for a path a safe command would read. Only arguments
   * that can actually leave the project (absolute, `~`, or containing `..`)
   * are resolved; everything else is project-relative by construction.
   */
  private classifyReadPath(name: string, candidate: string, projectRoot: string): PolicyDecision[] {
    if (!PATH_READING_COMMANDS.has(name)) return [];
    if (!candidate || candidate === '-' || candidate === '/dev/null' || candidate.startsWith('/dev/std')) return [];
    if (candidate.includes('$')) {
      return [{ decision: 'ask', rule: 'shell-unknown-ask', reasons: [`'${name}' argument '${candidate}' depends on shell expansion and cannot be verified to stay inside the project`] }];
    }
    const mayEscape = candidate.startsWith('~') || candidate.startsWith('/') || candidate.split('/').includes('..');
    // Relative paths can still escape through a symlink (G-3).
    if (!mayEscape && isInside(projectRoot, path.resolve(projectRoot, candidate))) return [];
    if (!candidate.startsWith('~') && isInside(projectRoot, path.resolve(projectRoot, candidate))) return [];
    return [{
      decision: 'deny',
      rule: 'filesystem-outside-deny',
      reasons: [`'${name}' would read '${candidate}', which is outside project root '${projectRoot}'`],
    }];
  }

  /** A file written by an output flag is held to the same rules as a `>` redirect. */
  private classifyWriteTarget(what: string, target: string, projectRoot: string, executionId?: string): PolicyDecision {
    if (!target) {
      return { decision: 'ask', rule: 'shell-unknown-ask', reasons: [`'${what}' with an undetermined output target requires approval`] };
    }
    if (target === '/dev/null') return { decision: 'allow', rule: 'shell-safe-allow', reasons: [`'${what}' discards output`] };
    if (target.includes('$') || target.startsWith('~')) {
      return { decision: 'ask', rule: 'shell-unknown-ask', reasons: [`'${what} ${target}' output path cannot be verified to stay inside the project`] };
    }
    const absolute = path.resolve(projectRoot, target);
    if (!isInside(projectRoot, absolute)) {
      return { decision: 'deny', rule: 'filesystem-outside-deny', reasons: [`'${what} ${target}' writes outside project root '${projectRoot}'`] };
    }
    const protectedReason = protectedPathReason(projectRoot, absolute);
    if (protectedReason) {
      return { decision: 'ask', rule: 'filesystem-protected-ask', reasons: [`'${what} ${target}' writes a protected path: ${protectedReason}`] };
    }
    this.trackWrittenPath(executionId, absolute);
    return { decision: 'allow', rule: 'shell-safe-allow', reasons: [`'${what} ${target}' writes inside the project`] };
  }

  private classifyRedirect(redirect: { op: string; target: string }, projectRoot: string, executionId?: string): PolicyDecision | null {
    if (redirect.op === '<&' || redirect.op === '<<<') return null;
    if (redirect.op === '<') {
      // `cat < /etc/passwd` reads the file exactly like `cat /etc/passwd`
      // (second-pass review S-1): same containment as a path argument.
      if (!redirect.target) return { decision: 'ask', rule: 'shell-unknown-ask', reasons: ['input redirection with an undetermined source requires approval'] };
      return this.classifyReadPath('cat', redirect.target, projectRoot)[0] ?? null;
    }
    if (redirect.op === '>&' && /^\d+$/.test(redirect.target)) return null;
    if (!redirect.target) {
      return { decision: 'ask', rule: 'shell-unknown-ask', reasons: ['output redirection with an undetermined target requires approval'] };
    }
    if (redirect.target === '/dev/null') return null;
    if (redirect.target.includes('$') || redirect.target.startsWith('~')) {
      return { decision: 'ask', rule: 'shell-unknown-ask', reasons: [`output redirection to '${redirect.target}' depends on shell expansion and cannot be verified to stay inside the project`] };
    }
    const absolute = path.resolve(projectRoot, redirect.target);
    if (isInside(projectRoot, absolute)) {
      const protectedReason = protectedPathReason(projectRoot, absolute);
      if (protectedReason) {
        return { decision: 'ask', rule: 'filesystem-protected-ask', reasons: [`output redirection to protected path '${redirect.target}': ${protectedReason}`] };
      }
      // A file this execution writes through the shell is no more a
      // pre-existing test than one written with the write tool (G-4).
      this.trackWrittenPath(executionId, absolute);
      return null;
    }
    return {
      decision: 'deny',
      rule: 'filesystem-outside-deny',
      reasons: [`output redirection to '${redirect.target}' is outside project root '${projectRoot}'`],
    };
  }

  /** Whether any simple command in `command` is a network command. */
  private mentionsNetworkCommand(command: string): boolean {
    try {
      const entries = parseShell(command.replace(/`([^`]*)`/g, '$($1)'), (key: string) => `$${key}`);
      return splitSegments(entries).some((segment) => NETWORK_COMMANDS.has(resolveCommand(segment.words).name));
    } catch {
      return true; // unparseable text fed to an interpreter is treated as hostile
    }
  }

  private classifyCommandName(cmd: string): PolicyDecision {
    if (!cmd) {
      return { decision: 'ask', rule: 'shell-unknown-ask', reasons: ['could not determine the command to execute; approval required'] };
    }

    if (NETWORK_COMMANDS.has(cmd)) {
      if (this.options.networkAllowed) {
        return { decision: 'allow', rule: 'network-default-deny', reasons: [`network command '${cmd}' allowed because networkAccess is enabled`] };
      }
      return {
        decision: 'deny',
        rule: 'network-default-deny',
        reasons: [`network command '${cmd}' is denied: network access is disabled by default policy`],
      };
    }

    if (DENY_SHELL_COMMANDS.has(cmd)) {
      return { decision: 'deny', rule: 'shell-dangerous-deny', reasons: [`'${cmd}' is a dangerous command and denied by policy`] };
    }

    if (SAFE_SHELL_COMMANDS.has(cmd)) {
      return { decision: 'allow', rule: 'shell-safe-allow', reasons: [`'${cmd}' is on the safe command list`] };
    }

    if (ASK_SHELL_COMMANDS.has(cmd)) {
      return { decision: 'ask', rule: 'shell-unknown-ask', reasons: [`'${cmd}' is a state-modifying command and requires approval`] };
    }

    return { decision: 'ask', rule: 'shell-unknown-ask', reasons: [`'${cmd}' is not on the safe command list and requires approval`] };
  }
}

export function createPolicyEngine(options: PolicyEngineOptions): PolicyEngine {
  return new PolicyEngine(options);
}
