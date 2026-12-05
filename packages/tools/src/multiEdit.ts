import * as crypto from 'node:crypto';
import type { FileMutationResult, Tool, ToolResult } from '@wazir/core';
import { computeSmartEdit } from './editMatcher.js';
import { errorMessage, readProjectFile, writeProjectFile } from './paths.js';
import { collectPostEditDiagnostics } from './lspDiagnosticsHook.js';

function hashContent(content: string): string {
  return crypto.createHash('sha256').update(content).digest('hex');
}

export type PatchErrorCode =
  | 'STALE_FILE_REVISION'
  | 'MISSING_SEARCH_BLOCK'
  | 'AMBIGUOUS_SEARCH_BLOCK'
  | 'OVERLAPPING_EDITS'
  | 'MALFORMED_PATCH';

export interface MultiEditEntry {
  oldString: string;
  newString: string;
  replaceAll?: boolean;
}

function classifySmartEditError(errorMsg: string): PatchErrorCode {
  const lower = errorMsg.toLowerCase();
  if (lower.includes('multiple') || lower.includes('ambiguous') || lower.includes('locations in file')) {
    return 'AMBIGUOUS_SEARCH_BLOCK';
  }
  if (lower.includes('not found') || lower.includes('empty')) {
    return 'MISSING_SEARCH_BLOCK';
  }
  return 'MALFORMED_PATCH';
}

export const multiEditTool: Tool = {
  descriptor: {
    name: 'multi_edit',
    description:
      'Apply multiple ordered string replacements to a single file atomically in one call. ' +
      'Each edit sees the result of previous edits in the array; if any edit fails, the file is left untouched.',
    inputSchema: {
      type: 'object',
      properties: {
        path: { type: 'string', description: 'File path (relative to project root or absolute inside it)' },
        expectedHash: {
          type: 'string',
          description: 'Optional SHA-256 hash of expected file content for optimistic concurrency',
        },
        edits: {
          type: 'array',
          minItems: 1,
          description: 'Ordered list of replacements to apply sequentially',
          items: {
            type: 'object',
            properties: {
              oldString: { type: 'string', description: 'Text to replace (include 2-3 context lines for uniqueness)' },
              newString: { type: 'string', description: 'Replacement text' },
              replaceAll: { type: 'boolean', description: 'Replace all occurrences for this edit' },
            },
            required: ['oldString', 'newString'],
          },
        },
      },
      required: ['path', 'edits'],
    },
    permissions: ['filesystem_write'],
    riskLevel: 'medium',
    environment: 'local',
    sideEffectClass: 'NON_IDEMPOTENT_WRITE',
    concurrencySafety: 'exclusive',
  },
  async execute(input, ctx): Promise<ToolResult> {
    const started = Date.now();
    const filePath = String(input.path ?? '');
    const edits = Array.isArray(input.edits) ? (input.edits as MultiEditEntry[]) : [];

    const mutation: FileMutationResult = {
      path: filePath,
      attempted: true,
      succeeded: false,
      existedBefore: false,
      existsAfter: false,
      changed: false,
    };

    if (edits.length === 0) {
      return {
        ok: false,
        output: '',
        error: 'MALFORMED_PATCH: edits must be a non-empty array',
        durationMs: Date.now() - started,
        fileMutations: [mutation],
        metadata: { errorCode: 'MALFORMED_PATCH' satisfies PatchErrorCode },
      };
    }

    for (let i = 0; i < edits.length; i++) {
      const item = edits[i];
      if (
        !item ||
        typeof item !== 'object' ||
        typeof item.oldString !== 'string' ||
        typeof item.newString !== 'string' ||
        item.oldString.length === 0
      ) {
        return {
          ok: false,
          output: '',
          error: `MALFORMED_PATCH: edits[${i}] must have non-empty string oldString and string newString`,
          durationMs: Date.now() - started,
          fileMutations: [mutation],
          metadata: { errorCode: 'MALFORMED_PATCH' satisfies PatchErrorCode },
        };
      }
    }

    try {
      let current: string;
      let resolved: string;
      try {
        const readRes = await readProjectFile(ctx.projectRoot, filePath);
        current = readRes.content;
        resolved = readRes.resolved;
        mutation.existedBefore = true;
        mutation.existsAfter = true;
        mutation.beforeHash = hashContent(current);
        if (
          typeof input.expectedHash === 'string' &&
          input.expectedHash.trim() &&
          input.expectedHash.trim() !== mutation.beforeHash
        ) {
          return {
            ok: false,
            output: '',
            error: `STALE_FILE_REVISION: expected SHA-256 ${input.expectedHash.trim()}, found ${mutation.beforeHash} on disk. Re-read ${filePath} before editing.`,
            durationMs: Date.now() - started,
            fileMutations: [mutation],
            metadata: { errorCode: 'STALE_FILE_REVISION' satisfies PatchErrorCode },
          };
        }
      } catch (error) {
        return {
          ok: false,
          output: '',
          error: errorMessage(error),
          durationMs: Date.now() - started,
          fileMutations: [mutation],
        };
      }

      // Detect overlapping edit spans against the initial file content
      if (edits.length > 1) {
        const spans: Array<{ index: number; startLine: number; endLine: number }> = [];
        for (let i = 0; i < edits.length; i++) {
          const item = edits[i]!;
          if (item.replaceAll === true) continue;
          const probe = computeSmartEdit(current, item.oldString, item.newString, false);
          if (probe.ok) {
            spans.push({ index: i, startLine: probe.startLine, endLine: probe.endLine });
          }
        }
        for (let a = 0; a < spans.length; a++) {
          for (let b = a + 1; b < spans.length; b++) {
            const sa = spans[a]!;
            const sb = spans[b]!;
            if (sa.startLine <= sb.endLine && sb.startLine <= sa.endLine) {
              return {
                ok: false,
                output: '',
                error: `OVERLAPPING_EDITS: edits[${sa.index}] (lines ${sa.startLine}-${sa.endLine}) overlaps with edits[${sb.index}] (lines ${sb.startLine}-${sb.endLine})`,
                durationMs: Date.now() - started,
                fileMutations: [mutation],
                metadata: { errorCode: 'OVERLAPPING_EDITS' satisfies PatchErrorCode },
              };
            }
          }
        }
      }

      const diffs: string[] = [];
      const strategies: string[] = [];
      let totalReplacements = 0;

      for (let i = 0; i < edits.length; i++) {
        const item = edits[i]!;
        const res = computeSmartEdit(current, item.oldString, item.newString, item.replaceAll === true);
        if (!res.ok) {
          const errorCode = classifySmartEditError(res.error);
          return {
            ok: false,
            output: '',
            error: `${errorCode}: multi_edit failed at edits[${i}] (file left unmodified): ${res.error}`,
            durationMs: Date.now() - started,
            fileMutations: [mutation],
            metadata: { errorCode },
          };
        }
        current = res.nextContent;
        totalReplacements += res.count;
        strategies.push(res.strategyUsed);
        diffs.push(res.diffSnippet);
      }

      await writeProjectFile(ctx.projectRoot, filePath, current);
      mutation.succeeded = true;
      mutation.existsAfter = true;
      mutation.afterHash = hashContent(current);
      mutation.changed = mutation.beforeHash !== mutation.afterHash;
      const diag = await collectPostEditDiagnostics({
        projectRoot: ctx.projectRoot,
        filePath,
        resolvedPath: resolved,
        content: current,
        ctx,
      });
      return {
        ok: true,
        output: `edited ${resolved} (${edits.length} edit block(s), ${totalReplacements} replacement(s))\n${diffs.join('\n')}${diag.formatted ?? ''}`,
        durationMs: Date.now() - started,
        fileMutations: [mutation],
        metadata: { strategies, ...(diag.entries.length > 0 ? { diagnostics: diag.entries } : {}) },
      };
    } catch (error) {
      return {
        ok: false,
        output: '',
        error: errorMessage(error),
        durationMs: Date.now() - started,
        fileMutations: [mutation],
      };
    }
  },
};
