import { describe, it, expect } from 'vitest';
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';

describe('Control Center Web Remediation UI Hygiene', () => {
  const dir = path.resolve(process.cwd(), 'apps/web/public/control-center');
  const activeModules = [
    'app.js',
    'orchestrator-export.js',
    'views-fleet-ops.js',
    'views-observatories.js',
    'views-operations.js',
    'views-studio.js',
    'viz-charts.js',
    'viz-sankey.js',
    'viz-universe.js',
  ];

  it('all active Control Center JS modules pass node --check, have no inline onclick=, and no hardcoded /Users/wael paths', () => {
    for (const file of activeModules) {
      const full = path.join(dir, file);
      execFileSync(process.execPath, ['--check', full]);
      const content = fs.readFileSync(full, 'utf8');
      expect(content).not.toMatch(/\bonclick\s*=/i);
      expect(content).not.toContain('/Users/wael/');
    }
  });
});
