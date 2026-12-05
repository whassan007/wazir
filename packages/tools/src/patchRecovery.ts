import * as crypto from 'node:crypto';
import * as path from 'node:path';
import type { PatchErrorCode } from './multiEdit.js';
import { readProjectFile } from './paths.js';

function hashContent(content: string): string {
  return crypto.createHash('sha256').update(content).digest('hex');
}

export interface PatchAttemptResult {
  ok: boolean;
  errorCode?: PatchErrorCode;
  error?: string;
  output?: string;
  metadata?: Record<string, unknown>;
}

export interface BoundedRecoveryOptions {
  projectRoot: string;
  filePath: string;
  applyPatch: (expectedHash: string) => Promise<PatchAttemptResult>;
  regeneratePatch: (context: {
    freshContent: string;
    freshHash: string;
    previousErrorCode: PatchErrorCode;
    previousError: string;
  }) => Promise<(expectedHash: string) => Promise<PatchAttemptResult>>;
}

export interface BoundedRecoveryResult {
  ok: boolean;
  attempts: number;
  recovered: boolean;
  result: PatchAttemptResult;
}

const RECOVERABLE_ERROR_CODES = new Set<PatchErrorCode>([
  'STALE_FILE_REVISION',
  'MISSING_SEARCH_BLOCK',
]);

/**
 * Coordinates per-file advisory locking and bounded 1-turn patch recovery
 * so concurrent edits never silently overwrite each other.
 */
export class PatchRecoveryCoordinator {
  private readonly locks = new Map<string, Promise<void>>();

  /**
   * Acquires an advisory per-file lock, serializing operations on the same
   * normalized file path while allowing different files to proceed concurrently.
   */
  async withFileLock<T>(filePath: string, fn: () => Promise<T>): Promise<T> {
    const key = path.resolve(filePath);
    const prev = this.locks.get(key) ?? Promise.resolve();
    let release!: () => void;
    const current = new Promise<void>((resolve) => {
      release = resolve;
    });
    const tail = prev.then(() => current, () => current);
    this.locks.set(key, tail);

    await prev.catch(() => {});
    try {
      return await fn();
    } finally {
      release();
      if (this.locks.get(key) === tail) {
        this.locks.delete(key);
      }
    }
  }

  /**
   * Applies a patch under a per-file lock with at most 1 bounded recovery turn
   * when failing with STALE_FILE_REVISION or MISSING_SEARCH_BLOCK.
   */
  async applyWithBoundedRecovery(options: BoundedRecoveryOptions): Promise<BoundedRecoveryResult> {
    const lockKey = path.resolve(options.projectRoot, options.filePath);
    return this.withFileLock(lockKey, async () => {
      const initialRead = await readProjectFile(options.projectRoot, options.filePath);
      const initialHash = hashContent(initialRead.content);

      const firstResult = await options.applyPatch(initialHash);
      if (firstResult.ok) {
        return {
          ok: true,
          attempts: 1,
          recovered: false,
          result: firstResult,
        };
      }

      if (!firstResult.errorCode || !RECOVERABLE_ERROR_CODES.has(firstResult.errorCode)) {
        return {
          ok: false,
          attempts: 1,
          recovered: false,
          result: firstResult,
        };
      }

      const freshRead = await readProjectFile(options.projectRoot, options.filePath);
      const freshHash = hashContent(freshRead.content);

      const regeneratedApply = await options.regeneratePatch({
        freshContent: freshRead.content,
        freshHash,
        previousErrorCode: firstResult.errorCode,
        previousError: firstResult.error ?? '',
      });

      const secondResult = await regeneratedApply(freshHash);
      return {
        ok: secondResult.ok,
        attempts: 2,
        recovered: secondResult.ok,
        result: secondResult,
      };
    });
  }
}
