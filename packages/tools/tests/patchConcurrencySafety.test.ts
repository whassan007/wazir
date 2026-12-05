import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import * as fs from 'node:fs/promises';
import * as os from 'node:os';
import * as path from 'node:path';
import type { ToolExecutionContext } from '@wazir/core';
import {
  readTool,
  editTool,
  multiEditTool,
  PatchRecoveryCoordinator,
  type PatchErrorCode,
} from '../src/index.js';

describe('WP08 Version-Aware Patch Generation & Concurrency Safety', () => {
  let tmpDir: string;
  let ctx: ToolExecutionContext;

  beforeEach(async () => {
    tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'wazir-wp08-'));
    ctx = {
      projectRoot: tmpDir,
      sessionId: 'test-session',
      agentId: 'test-agent',
    };
  });

  afterEach(async () => {
    await fs.rm(tmpDir, { recursive: true, force: true });
  });

  it('1. valid patch: readTool returns fileHash and editTool/multiEditTool succeed with expectedHash', async () => {
    const filePath = 'sample.ts';
    await fs.writeFile(
      path.join(tmpDir, filePath),
      'const a = 1;\nconst b = 2;\nconst c = 3;\n',
      'utf8',
    );

    const readRes = await readTool.execute({ path: filePath }, ctx);
    expect(readRes.ok).toBe(true);
    const fileHash = readRes.metadata?.fileHash as string;
    expect(typeof fileHash).toBe('string');
    expect(fileHash).toHaveLength(64);

    const editRes = await editTool.execute(
      {
        path: filePath,
        oldString: 'const a = 1;',
        newString: 'const a = 10;',
        expectedHash: fileHash,
      },
      ctx,
    );
    expect(editRes.ok).toBe(true);

    const readRes2 = await readTool.execute({ path: filePath }, ctx);
    const fileHash2 = readRes2.metadata?.fileHash as string;
    expect(fileHash2).not.toBe(fileHash);

    const multiRes = await multiEditTool.execute(
      {
        path: filePath,
        expectedHash: fileHash2,
        edits: [
          { oldString: 'const b = 2;', newString: 'const b = 20;' },
          { oldString: 'const c = 3;', newString: 'const c = 30;' },
        ],
      },
      ctx,
    );
    expect(multiRes.ok).toBe(true);

    const finalContent = await fs.readFile(path.join(tmpDir, filePath), 'utf8');
    expect(finalContent).toBe('const a = 10;\nconst b = 20;\nconst c = 30;\n');
  });

  it('2. stale file revision: rejects editTool and multiEditTool with STALE_FILE_REVISION', async () => {
    const filePath = 'stale.ts';
    await fs.writeFile(path.join(tmpDir, filePath), 'const x = 1;\n', 'utf8');

    const readRes = await readTool.execute({ path: filePath }, ctx);
    const staleHash = readRes.metadata?.fileHash as string;

    // External modification
    await fs.writeFile(path.join(tmpDir, filePath), 'const x = 2;\n', 'utf8');

    const editRes = await editTool.execute(
      {
        path: filePath,
        oldString: 'const x = 1;',
        newString: 'const x = 3;',
        expectedHash: staleHash,
      },
      ctx,
    );
    expect(editRes.ok).toBe(false);
    expect(editRes.error).toContain('STALE_FILE_REVISION');

    const multiRes = await multiEditTool.execute(
      {
        path: filePath,
        expectedHash: staleHash,
        edits: [{ oldString: 'const x = 1;', newString: 'const x = 3;' }],
      },
      ctx,
    );
    expect(multiRes.ok).toBe(false);
    expect(multiRes.error).toContain('STALE_FILE_REVISION');
    expect(multiRes.metadata?.errorCode).toBe('STALE_FILE_REVISION');
  });

  it('3. missing search block: multiEditTool emits MISSING_SEARCH_BLOCK', async () => {
    const filePath = 'missing.ts';
    await fs.writeFile(path.join(tmpDir, filePath), 'const hello = "world";\n', 'utf8');

    const res = await multiEditTool.execute(
      {
        path: filePath,
        edits: [{ oldString: 'const doesNotExist = 42;', newString: 'const x = 1;' }],
      },
      ctx,
    );
    expect(res.ok).toBe(false);
    expect(res.error).toContain('MISSING_SEARCH_BLOCK');
    expect(res.metadata?.errorCode).toBe('MISSING_SEARCH_BLOCK');
  });

  it('4. ambiguous search block: multiEditTool emits AMBIGUOUS_SEARCH_BLOCK', async () => {
    const filePath = 'ambiguous.ts';
    await fs.writeFile(
      path.join(tmpDir, filePath),
      'return true;\nconst mid = 1;\nreturn true;\n',
      'utf8',
    );

    const res = await multiEditTool.execute(
      {
        path: filePath,
        edits: [{ oldString: 'return true;', newString: 'return false;' }],
      },
      ctx,
    );
    expect(res.ok).toBe(false);
    expect(res.error).toContain('AMBIGUOUS_SEARCH_BLOCK');
    expect(res.metadata?.errorCode).toBe('AMBIGUOUS_SEARCH_BLOCK');
  });

  it('5. concurrent modification: withFileLock serializes same-file operations', async () => {
    const coordinator = new PatchRecoveryCoordinator();
    const filePath = path.join(tmpDir, 'concurrent.txt');
    await fs.writeFile(filePath, '0', 'utf8');

    const order: number[] = [];
    await Promise.all([
      coordinator.withFileLock(filePath, async () => {
        const val = Number(await fs.readFile(filePath, 'utf8'));
        await new Promise((r) => setTimeout(r, 20));
        await fs.writeFile(filePath, String(val + 1), 'utf8');
        order.push(1);
      }),
      coordinator.withFileLock(filePath, async () => {
        const val = Number(await fs.readFile(filePath, 'utf8'));
        await fs.writeFile(filePath, String(val + 10), 'utf8');
        order.push(2);
      }),
    ]);

    expect(order).toEqual([1, 2]);
    expect(await fs.readFile(filePath, 'utf8')).toBe('11');
  });

  it('6. malformed patch: multiEditTool emits MALFORMED_PATCH for empty edits or invalid entries', async () => {
    const filePath = 'malformed.ts';
    await fs.writeFile(path.join(tmpDir, filePath), 'const a = 1;\n', 'utf8');

    const emptyRes = await multiEditTool.execute({ path: filePath, edits: [] }, ctx);
    expect(emptyRes.ok).toBe(false);
    expect(emptyRes.error).toContain('MALFORMED_PATCH');
    expect(emptyRes.metadata?.errorCode).toBe('MALFORMED_PATCH');

    const emptyOldRes = await multiEditTool.execute(
      { path: filePath, edits: [{ oldString: '', newString: 'x' }] },
      ctx,
    );
    expect(emptyOldRes.ok).toBe(false);
    expect(emptyOldRes.error).toContain('MALFORMED_PATCH');
    expect(emptyOldRes.metadata?.errorCode).toBe('MALFORMED_PATCH');
  });

  it('7. overlapping edits: multiEditTool emits OVERLAPPING_EDITS and leaves file untouched', async () => {
    const filePath = 'overlap.ts';
    const original = 'line1\nline2\nline3\nline4\n';
    await fs.writeFile(path.join(tmpDir, filePath), original, 'utf8');

    const res = await multiEditTool.execute(
      {
        path: filePath,
        edits: [
          { oldString: 'line1\nline2', newString: 'A\nB' },
          { oldString: 'line2\nline3', newString: 'C\nD' },
        ],
      },
      ctx,
    );
    expect(res.ok).toBe(false);
    expect(res.error).toContain('OVERLAPPING_EDITS');
    expect(res.metadata?.errorCode).toBe('OVERLAPPING_EDITS');
    expect(await fs.readFile(path.join(tmpDir, filePath), 'utf8')).toBe(original);
  });

  it('8. successful 1-turn targeted recovery: recovers on STALE_FILE_REVISION / MISSING_SEARCH_BLOCK, does not retry non-recoverable errors', async () => {
    const coordinator = new PatchRecoveryCoordinator();
    const filePath = 'recover.ts';
    await fs.writeFile(path.join(tmpDir, filePath), 'const v = 1;\n', 'utf8');

    // Recoverable case: first attempt fails with STALE_FILE_REVISION, second succeeds
    let regenCalled = 0;
    const recoveryRes = await coordinator.applyWithBoundedRecovery({
      projectRoot: tmpDir,
      filePath,
      applyPatch: async () => ({
        ok: false,
        errorCode: 'STALE_FILE_REVISION',
        error: 'stale revision',
      }),
      regeneratePatch: async ({ freshContent, freshHash }) => {
        regenCalled += 1;
        expect(freshContent).toBe('const v = 1;\n');
        expect(freshHash).toHaveLength(64);
        return async (expectedHash: string) => {
          const res = await editTool.execute(
            {
              path: filePath,
              oldString: 'const v = 1;',
              newString: 'const v = 2;',
              expectedHash,
            },
            ctx,
          );
          return {
            ok: res.ok,
            errorCode: res.metadata?.errorCode as PatchErrorCode | undefined,
            error: res.error,
            output: res.output,
          };
        };
      },
    });

    expect(recoveryRes.ok).toBe(true);
    expect(recoveryRes.attempts).toBe(2);
    expect(recoveryRes.recovered).toBe(true);
    expect(regenCalled).toBe(1);
    expect(await fs.readFile(path.join(tmpDir, filePath), 'utf8')).toBe('const v = 2;\n');

    // Non-recoverable case: AMBIGUOUS_SEARCH_BLOCK should not trigger regeneration
    let nonRecRegenCalled = 0;
    const nonRecRes = await coordinator.applyWithBoundedRecovery({
      projectRoot: tmpDir,
      filePath,
      applyPatch: async () => ({
        ok: false,
        errorCode: 'AMBIGUOUS_SEARCH_BLOCK',
        error: 'ambiguous block',
      }),
      regeneratePatch: async () => {
        nonRecRegenCalled += 1;
        return async () => ({ ok: true });
      },
    });

    expect(nonRecRes.ok).toBe(false);
    expect(nonRecRes.attempts).toBe(1);
    expect(nonRecRes.recovered).toBe(false);
    expect(nonRecRegenCalled).toBe(0);
  });
});
