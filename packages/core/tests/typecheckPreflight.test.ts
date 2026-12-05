import { promises as fs } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import { runProjectPreflight } from '../../workers/src/preflight.js';
import {
  extractTargetFileContext,
  parseTscDiagnostics,
  TypecheckRepairService,
  validateRepairPatchSafety,
} from '../src/services/typecheckPreflightAndRepair.js';

const tempDirs: string[] = [];

async function makeTempProject(): Promise<string> {
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'wazir-preflight-test-'));
  tempDirs.push(dir);
  return dir;
}

afterEach(async () => {
  await Promise.all(tempDirs.splice(0).map((d) => fs.rm(d, { recursive: true, force: true })));
});

describe('runProjectPreflight', () => {
  it('classifies missing node_modules as MISSING_DEPENDENCIES (environment)', async () => {
    const dir = await makeTempProject();
    await fs.writeFile(path.join(dir, 'package.json'), JSON.stringify({ name: 'demo', scripts: { typecheck: 'tsc --noEmit' } }));
    const res = await runProjectPreflight(dir, { checkDiskSpace: true });
    expect(res.ok).toBe(false);
    expect(res.failureCode).toBe('MISSING_DEPENDENCIES');
    expect(res.failureClass).toBe('environment');
    expect(res.scripts.typecheck).toBe('tsc --noEmit');
    expect(res.writable).toBe(true);
    expect(typeof res.availableDiskBytes).toBe('number');
  });

  it('classifies missing tsc binary as MISSING_TOOLCHAIN', async () => {
    const dir = await makeTempProject();
    await fs.mkdir(path.join(dir, 'node_modules'), { recursive: true });
    const res = await runProjectPreflight(dir);
    expect(res.ok).toBe(false);
    expect(res.failureCode).toBe('MISSING_TOOLCHAIN');
    expect(res.failureClass).toBe('toolchain');
  });

  it('classifies missing tsconfig.json as MISSING_TSCONFIG', async () => {
    const dir = await makeTempProject();
    await fs.mkdir(path.join(dir, 'node_modules', '.bin'), { recursive: true });
    const tscName = process.platform === 'win32' ? 'tsc.cmd' : 'tsc';
    await fs.writeFile(path.join(dir, 'node_modules', '.bin', tscName), '#!/bin/sh\n');
    const res = await runProjectPreflight(dir);
    expect(res.ok).toBe(false);
    expect(res.failureCode).toBe('MISSING_TSCONFIG');
    expect(res.failureClass).toBe('environment');
  });

  it('passes when node_modules, tsc, tsconfig.json exist and sanitizes env vars', async () => {
    process.env.WAZIR_TEST_API_KEY = 'secret-value';
    const dir = await makeTempProject();
    await fs.mkdir(path.join(dir, 'node_modules', '.bin'), { recursive: true });
    const tscName = process.platform === 'win32' ? 'tsc.cmd' : 'tsc';
    await fs.writeFile(path.join(dir, 'node_modules', '.bin', tscName), '#!/bin/sh\n');
    await fs.writeFile(path.join(dir, 'tsconfig.json'), '{}');
    const res = await runProjectPreflight(dir);
    delete process.env.WAZIR_TEST_API_KEY;
    expect(res.ok).toBe(true);
    expect(res.sanitizedEnv.WAZIR_TEST_API_KEY).toBeUndefined();
  });
});

describe('TypecheckRepairService', () => {
  it('parses structured tsc diagnostics and extracts file context', () => {
    const diags = parseTscDiagnostics(
      "src/index.ts(12,5): error TS2322: Type 'string' is not assignable to type 'number'.",
    );
    expect(diags).toEqual([
      {
        file: 'src/index.ts',
        line: 12,
        column: 5,
        code: 'TS2322',
        message: "Type 'string' is not assignable to type 'number'.",
      },
    ]);

    const ctx = extractTargetFileContext(
      'src/index.ts',
      "import { Foo } from './foo';\nexport interface Bar { id: string; }\nexport type Baz = number;",
    );
    expect(ctx.imports).toHaveLength(1);
    expect(ctx.interfaces).toHaveLength(1);
    expect(ctx.typeAliases).toHaveLength(1);
  });

  it('rejects unsafe @ts-ignore and as any repairs', () => {
    expect(validateRepairPatchSafety('// @ts-ignore\nconst x = 1;').safe).toBe(false);
    expect(validateRepairPatchSafety('const x = y as any;').safe).toBe(false);
    expect(validateRepairPatchSafety('const x: number = 1;').safe).toBe(true);
  });

  it('discovers target repo script and performs at most 1 bounded repair', async () => {
    const dir = await makeTempProject();
    await fs.mkdir(path.join(dir, 'src'), { recursive: true });
    await fs.writeFile(path.join(dir, 'package.json'), JSON.stringify({ scripts: { typecheck: 'tsc --noEmit' } }));
    await fs.writeFile(path.join(dir, 'src', 'a.ts'), 'const x: number = "bad";\n');

    let calls = 0;
    const service = new TypecheckRepairService({
      maxRepairAttempts: 1,
      runCommand: async () => {
        calls += 1;
        if (calls === 1) {
          return {
            exitCode: 2,
            stdout: "src/a.ts(1,7): error TS2322: Type 'string' is not assignable to type 'number'.",
            stderr: '',
          };
        }
        return { exitCode: 0, stdout: '', stderr: '' };
      },
    });

    const result = await service.runAndRepair(dir, async () => [
      { file: 'src/a.ts', content: 'const x: number = 42;\n' },
    ]);

    expect(result.status).toBe('repaired');
    expect(result.attemptsUsed).toBe(1);
    expect(result.commandUsed.projectRoot).toBe(path.resolve(dir));
  });
});
