import { describe, it, expect } from 'vitest';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { ControlCenterStore } from '../src/controlCenter/controlCenterStore.js';
import { FleetLedgerService } from '../src/controlCenter/fleetLedgerService.js';

describe('FleetLedgerService', () => {
  it('ingests JSONL ledger entries idempotently without modifying source files', () => {
    const dir = mkdtempSync(join(tmpdir(), 'wazir-ledger-test-'));
    try {
      const ledgerPath = join(dir, 'events.jsonl');
      const entries = [
        {
          run_id: 'run-test-1',
          package_id: 'PKG_01',
          worker_id: 'dgx',
          model_id: 'qwen3-coder:30b',
          parent_id: 'gemini-parent',
          acceptance_status: 'accepted',
          input_tokens: 100,
          output_tokens: 250,
          execution_time: 2.5,
          start_time: '2026-12-03T10:00:00Z',
          end_time: '2026-12-03T10:00:02Z',
        },
        {
          run_id: 'run-test-2',
          package_id: 'PKG_02',
          worker_id: 'gx10',
          model_id: 'qwen3-coder:30b',
          parent_id: 'gemini-parent',
          acceptance_status: 'failed',
          input_tokens: 50,
          output_tokens: 0,
          execution_time: 1.0,
          start_time: '2026-12-03T10:01:00Z',
          end_time: '2026-12-03T10:01:01Z',
        },
      ];
      writeFileSync(ledgerPath, entries.map((e) => JSON.stringify(e)).join('\n') + '\n', 'utf8');

      const store = new ControlCenterStore(':memory:');
      const svc = new FleetLedgerService(store, dir);
      const summary1 = svc.syncAll({ roots: [dir] });
      expect(summary1.ingestedRuns).toBeGreaterThanOrEqual(2);
      expect(summary1.byMachine.dgx).toBeGreaterThanOrEqual(1);
      expect(summary1.byAuthority['gemini-parent']).toBeGreaterThanOrEqual(2);
      expect(summary1.byStatus.completed).toBeGreaterThanOrEqual(1);
      expect(summary1.byStatus.failed).toBeGreaterThanOrEqual(1);

      const countBefore = store.listRuns().length;
      svc.syncAll({ roots: [dir] });
      expect(store.listRuns().length).toBe(countBefore);
      store.close();
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
