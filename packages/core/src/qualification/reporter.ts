import { mkdir, writeFile } from 'node:fs/promises';
import path from 'node:path';
import type {
  QualificationEvidenceRecord,
  QualificationRunResult,
} from './runner.js';

export interface QualificationMetrics {
  inventoryTotal: number;
  executedCount: number;
  inventoryCoverage: number;
  executionCoverage: number;
  passRateAmongExecuted: number;
  mandatoryGateCompletion: number;
  regressionFailureRate: number;
  p0DefectCount: number;
  p1DefectCount: number;
}

export interface DiagnosticCorrelation {
  testId: string;
  status: string;
  matchedLines: string[];
}

export function calculateQualificationMetrics(
  run: QualificationRunResult,
): QualificationMetrics {
  const inventoryTotal = Math.max(run.totalInventoryCount, run.records.length);
  const executed = run.records.filter(
    (r) =>
      r.status !== 'UNTESTED' &&
      r.status !== 'BLOCKED' &&
      r.status !== 'SKIPPED_UNSAFE',
  );
  const passed = executed.filter((r) => r.status === 'PASS');
  const mandatory = run.records.filter((r) => r.mandatory);
  const mandatoryPassed = mandatory.filter((r) => r.status === 'PASS');
  const regressions = executed.filter((r) => r.isRegression);
  const regressionsFailed = regressions.filter((r) => r.status === 'FAIL');

  return {
    inventoryTotal,
    executedCount: executed.length,
    inventoryCoverage:
      inventoryTotal === 0 ? 0 : run.records.length / inventoryTotal,
    executionCoverage:
      inventoryTotal === 0 ? 0 : executed.length / inventoryTotal,
    passRateAmongExecuted:
      executed.length === 0 ? 0 : passed.length / executed.length,
    mandatoryGateCompletion:
      mandatory.length === 0 ? 1 : mandatoryPassed.length / mandatory.length,
    regressionFailureRate:
      regressions.length === 0 ? 0 : regressionsFailed.length / regressions.length,
    p0DefectCount: run.records.filter(
      (r) => r.status === 'FAIL' && r.severity === 'P0',
    ).length,
    p1DefectCount: run.records.filter(
      (r) => r.status === 'FAIL' && r.severity === 'P1',
    ).length,
  };
}

export function correlateDiagnostics(
  rawLogText: string,
  runRecords: QualificationEvidenceRecord[],
): DiagnosticCorrelation[] {
  const lines = rawLogText.split(/\r?\n/);
  return runRecords
    .filter((r) => r.status === 'FAIL' || r.status === 'BLOCKED')
    .map((record) => ({
      testId: record.testId,
      status: record.status,
      matchedLines: lines.filter((line) => line.includes(record.testId)),
    }));
}

export async function generateQualificationReportBundle(
  run: QualificationRunResult,
  outputDir: string = path.join(process.cwd(), 'reports', 'qualification'),
): Promise<{ outputDir: string; metrics: QualificationMetrics }> {
  const evidenceDir = path.join(outputDir, 'evidence');
  await mkdir(evidenceDir, { recursive: true });

  const metrics = calculateQualificationMetrics(run);

  await writeFile(
    path.join(outputDir, 'inventory.json'),
    JSON.stringify(
      { runId: run.runId, scope: run.scope, total: run.totalInventoryCount },
      null,
      2,
    ),
    'utf8',
  );
  await writeFile(
    path.join(outputDir, 'coverage.json'),
    JSON.stringify(metrics, null, 2),
    'utf8',
  );

  const testRows = [
    'testId,status,severity,mandatory,durationMs,model,node',
    ...run.records.map((r) =>
      [
        r.testId,
        r.status,
        r.severity,
        r.mandatory,
        r.durationMs,
        r.model ?? '',
        r.node ?? '',
      ].join(','),
    ),
  ].join('\n');
  await writeFile(path.join(outputDir, 'test-results.csv'), testRows, 'utf8');

  const defectRows = [
    'testId,severity,status,message',
    ...run.records
      .filter((r) => r.status === 'FAIL')
      .map((r) =>
        [r.testId, r.severity, r.status, JSON.stringify(r.message ?? '')].join(','),
      ),
  ].join('\n');
  await writeFile(path.join(outputDir, 'defects.csv'), defectRows, 'utf8');

  const perfRows = [
    'testId,durationMs',
    ...run.records.map((r) => `${r.testId},${r.durationMs}`),
  ].join('\n');
  await writeFile(path.join(outputDir, 'performance.csv'), perfRows, 'utf8');

  const regRows = [
    'testId,status,durationMs',
    ...run.records
      .filter((r) => r.isRegression)
      .map((r) => `${r.testId},${r.status},${r.durationMs}`),
  ].join('\n');
  await writeFile(path.join(outputDir, 'regressions.csv'), regRows, 'utf8');

  const modelRows = [
    'testId,model,status',
    ...run.records
      .filter((r) => Boolean(r.model))
      .map((r) => `${r.testId},${r.model},${r.status}`),
  ].join('\n');
  await writeFile(path.join(outputDir, 'model-results.csv'), modelRows, 'utf8');

  const hwRows = [
    'testId,node,status',
    ...run.records
      .filter((r) => Boolean(r.node))
      .map((r) => `${r.testId},${r.node},${r.status}`),
  ].join('\n');
  await writeFile(path.join(outputDir, 'hardware-results.csv'), hwRows, 'utf8');

  const summaryMd = [
    `# Qualification Summary (${run.runId})`,
    '',
    `- Scope: ${run.scope}`,
    `- State: ${run.state}`,
    `- Execution Coverage: ${(metrics.executionCoverage * 100).toFixed(1)}%`,
    `- Pass Rate (Executed): ${(metrics.passRateAmongExecuted * 100).toFixed(1)}%`,
    `- Mandatory Gate Completion: ${(metrics.mandatoryGateCompletion * 100).toFixed(1)}%`,
    `- P0 Defects: ${metrics.p0DefectCount}`,
    `- P1 Defects: ${metrics.p1DefectCount}`,
  ].join('\n');
  await writeFile(path.join(outputDir, 'summary.md'), summaryMd, 'utf8');

  for (const record of run.records) {
    await writeFile(
      path.join(evidenceDir, `${record.testId.replace(/[^a-zA-Z0-9._-]/g, '_')}.json`),
      JSON.stringify(record, null, 2),
      'utf8',
    );
  }

  return { outputDir, metrics };
}
