import { promises as fs } from 'node:fs';
import path from 'node:path';

export interface CommanderOptionLike {
  flags?: string;
  short?: string;
  long?: string;
  description?: string;
  mandatory?: boolean;
  hidden?: boolean;
  defaultValue?: unknown;
}

export interface CommanderArgumentLike {
  _name?: string;
  name?: () => string;
  required?: boolean;
  variadic?: boolean;
  description?: string;
}

export interface CommanderCommandLike {
  name(): string;
  aliases?(): string[];
  description?(): string;
  commands?: readonly CommanderCommandLike[];
  options?: readonly CommanderOptionLike[];
  registeredArguments?: readonly CommanderArgumentLike[];
  _hidden?: boolean;
  _deprecated?: boolean;
  parent?: CommanderCommandLike | null;
}

export interface DiscoveredOption {
  flags: string;
  short?: string;
  long?: string;
  description: string;
  mandatory: boolean;
  hidden: boolean;
  deprecated: boolean;
  defaultValue?: unknown;
}

export interface DiscoveredArgument {
  name: string;
  required: boolean;
  variadic: boolean;
  description: string;
}

export interface DiscoveredCommand {
  commandPath: string;
  name: string;
  aliases: string[];
  description: string;
  options: DiscoveredOption[];
  arguments: DiscoveredArgument[];
  hidden: boolean;
  deprecated: boolean;
  interactive: boolean;
  depth: number;
}

export interface CommandInventory {
  rootName: string;
  globalOptions: DiscoveredOption[];
  commands: DiscoveredCommand[];
  interactiveEntryPoints: string[];
}

export interface CommandDisposition {
  testId: string;
  commandPath: string;
  documentedInDocs: boolean;
  registeredInCliIndex: boolean;
  hasTestCoverage: boolean;
  gap?: 'RELEASE_QUALIFICATION_GAP';
}

export interface InventoryComparisonReport {
  dispositions: CommandDisposition[];
  gaps: CommandDisposition[];
  undocumentedCommands: string[];
  unregisteredInIndex: string[];
}

const INTERACTIVE_HINT_RE = /\b(interactive|tui|repl|chat|wizard|prompt|studio|attach)\b/i;

function toOption(opt: CommanderOptionLike): DiscoveredOption {
  const desc = opt.description ?? '';
  return {
    flags: opt.flags ?? [opt.short, opt.long].filter(Boolean).join(', '),
    short: opt.short,
    long: opt.long,
    description: desc,
    mandatory: Boolean(opt.mandatory),
    hidden: Boolean(opt.hidden),
    deprecated: /\bdeprecated\b/i.test(desc),
    defaultValue: opt.defaultValue,
  };
}

function toArgument(arg: CommanderArgumentLike): DiscoveredArgument {
  const name = typeof arg.name === 'function' ? arg.name() : (arg._name ?? 'arg');
  return {
    name,
    required: Boolean(arg.required),
    variadic: Boolean(arg.variadic),
    description: arg.description ?? '',
  };
}

function isInteractiveCommand(
  commandPath: string,
  description: string,
  options: DiscoveredOption[],
): boolean {
  if (INTERACTIVE_HINT_RE.test(commandPath) || INTERACTIVE_HINT_RE.test(description)) {
    return true;
  }
  return options.some(
    (opt) =>
      opt.long === '--interactive' ||
      opt.long === '--tui' ||
      opt.long === '--attach' ||
      INTERACTIVE_HINT_RE.test(opt.description),
  );
}

export function introspectCommanderProgram(program: CommanderCommandLike): CommandInventory {
  const globalOptions = (program.options ?? []).map(toOption);
  const commands: DiscoveredCommand[] = [];
  const interactiveEntryPoints: string[] = [];

  const visit = (cmd: CommanderCommandLike, parentPath: string, depth: number): void => {
    const name = cmd.name();
    const commandPath = parentPath ? `${parentPath} ${name}` : name;
    const description = typeof cmd.description === 'function' ? cmd.description() : '';
    const aliases = typeof cmd.aliases === 'function' ? cmd.aliases() : [];
    const options = (cmd.options ?? []).map(toOption);
    const args = (cmd.registeredArguments ?? []).map(toArgument);
    const hidden = Boolean(cmd._hidden);
    const deprecated = Boolean(cmd._deprecated) || /\bdeprecated\b/i.test(description);
    const interactive = isInteractiveCommand(commandPath, description, options);

    commands.push({
      commandPath,
      name,
      aliases,
      description,
      options,
      arguments: args,
      hidden,
      deprecated,
      interactive,
      depth,
    });

    if (interactive) {
      interactiveEntryPoints.push(commandPath);
    }

    for (const sub of cmd.commands ?? []) {
      visit(sub, commandPath, depth + 1);
    }
  };

  for (const top of program.commands ?? []) {
    visit(top, '', 1);
  }

  return {
    rootName: program.name(),
    globalOptions,
    commands,
    interactiveEntryPoints,
  };
}

export function toCommandTestId(commandPath: string): string {
  const normalized = commandPath
    .trim()
    .toUpperCase()
    .replace(/[^A-Z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '');
  return `Q-CMD-${normalized || 'ROOT'}`;
}

async function readIfExists(filePath: string): Promise<string> {
  return fs.readFile(filePath, 'utf8').catch(() => '');
}

async function collectDocsText(repoRoot: string): Promise<string> {
  const parts: string[] = [await readIfExists(path.join(repoRoot, 'README.md'))];
  const docsDir = path.join(repoRoot, 'docs');
  const entries = await fs.readdir(docsDir, { withFileTypes: true }).catch(() => []);
  for (const entry of entries) {
    if (entry.isFile() && entry.name.endsWith('.md')) {
      parts.push(await readIfExists(path.join(docsDir, entry.name)));
    }
  }
  return parts.join('\n');
}

export async function compareInventoryWithDocs(
  discovered: CommandInventory,
  repoRoot: string,
  coveredCommandPaths: ReadonlySet<string> = new Set(),
): Promise<InventoryComparisonReport> {
  const [docsText, cliIndexText] = await Promise.all([
    collectDocsText(repoRoot),
    readIfExists(path.join(repoRoot, 'apps', 'cli', 'src', 'index.ts')),
  ]);

  const dispositions: CommandDisposition[] = [];
  const gaps: CommandDisposition[] = [];
  const undocumentedCommands: string[] = [];
  const unregisteredInIndex: string[] = [];

  for (const cmd of discovered.commands) {
    const testId = toCommandTestId(cmd.commandPath);
    const documentedInDocs =
      docsText.includes(cmd.commandPath) || docsText.includes(cmd.name);
    const registeredInCliIndex =
      cliIndexText.length === 0 ||
      cliIndexText.includes(cmd.name) ||
      cliIndexText.includes(cmd.commandPath);
    const hasTestCoverage =
      coveredCommandPaths.size === 0 ? false : coveredCommandPaths.has(cmd.commandPath);

    const disposition: CommandDisposition = {
      testId,
      commandPath: cmd.commandPath,
      documentedInDocs,
      registeredInCliIndex,
      hasTestCoverage,
      ...(coveredCommandPaths.size > 0 && !hasTestCoverage
        ? { gap: 'RELEASE_QUALIFICATION_GAP' as const }
        : {}),
    };

    dispositions.push(disposition);
    if (!documentedInDocs && !cmd.hidden) {
      undocumentedCommands.push(cmd.commandPath);
    }
    if (!registeredInCliIndex) {
      unregisteredInIndex.push(cmd.commandPath);
    }
    if (disposition.gap) {
      gaps.push(disposition);
    }
  }

  return {
    dispositions,
    gaps,
    undocumentedCommands,
    unregisteredInIndex,
  };
}
