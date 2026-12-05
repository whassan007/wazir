import { describe, it, expect } from 'vitest';
import {
  filterCriticalIssues,
  escapeCsvField,
  formatCriticalIssues,
  formatAllIssuesAndRecommendationsText,
} from '../../../apps/web/public/control-center/critical-export.js';

const SAMPLE_INCIDENTS = [
  {
    incidentId: 'inc-crit-1',
    category: 'compile_or_type_error',
    title: 'TS2741: Missing "layer", or width',
    severity: 'critical',
    diagnosisConfidence: 'confirmed',
    projectId: 'lorecraft',
    targetMachineId: 'dgx-spark',
    targetModelId: 'qwen3-coder-next:latest',
    failureCount: 24,
    historicalFailedTokens: 120000,
    remediationState: 'detected',
    sampleErrors: ['error TS2741: Property layer is missing\nLine 42'],
  },
  {
    incidentId: 'inc-high-1',
    category: 'network_timeout',
    title: 'Transient timeout',
    severity: 'high',
    projectId: 'wazir',
    targetMachineId: 'gx10',
    targetModelId: 'qwen3-coder:30b',
    failureCount: 3,
    historicalFailedTokens: 5000,
    remediationState: 'detected',
    sampleErrors: ['ETIMEDOUT'],
  },
];

describe('Web Critical Issues Export', () => {
  it('filters only critical issues (case-insensitive)', () => {
    const filtered = filterCriticalIssues(SAMPLE_INCIDENTS);
    expect(filtered).toHaveLength(1);
    expect(filtered[0].incidentId).toBe('inc-crit-1');
  });

  it('escapes RFC 4180 CSV fields containing commas, quotes, and newlines', () => {
    expect(escapeCsvField('plain')).toBe('plain');
    expect(escapeCsvField('a,b')).toBe('"a,b"');
    expect(escapeCsvField('say "hi"')).toBe('"say ""hi"""');
    expect(escapeCsvField('line1\nline2')).toBe('"line1\nline2"');
  });

  it('formats critical issues as Text, CSV, and JSON', () => {
    const text = formatCriticalIssues(SAMPLE_INCIDENTS, 'text', { exportedAt: '2026-12-04T09:10:00Z' });
    expect(text).toContain('Wazir Critical Issues (1)');
    expect(text).toContain('inc-crit-1');
    expect(text).not.toContain('inc-high-1');

    const csv = formatCriticalIssues(SAMPLE_INCIDENTS, 'csv', { exportedAt: '2026-12-04T09:10:00Z' });
    expect(csv.startsWith('id,severity,category,title,')).toBe(true);
    expect(csv).toContain('"TS2741: Missing ""layer"", or width"');
    expect(csv).toContain('"error TS2741: Property layer is missing\nLine 42"');
    expect(csv).not.toContain('inc-high-1');

    const jsonStr = formatCriticalIssues(SAMPLE_INCIDENTS, 'json', { exportedAt: '2026-12-04T09:10:00Z' });
    const parsed = JSON.parse(jsonStr);
    expect(parsed.count).toBe(1);
    expect(parsed.severity).toBe('critical');
    expect(parsed.issues[0].incidentId).toBe('inc-crit-1');
  });

  it('handles empty critical issues cleanly', () => {
    expect(formatCriticalIssues([], 'text')).toBe('No critical issues found.');
    const parsed = JSON.parse(formatCriticalIssues([], 'json'));
    expect(parsed.count).toBe(0);
    expect(parsed.issues).toEqual([]);
  });

  it('formats all issues across severities and recommendations in one shot', () => {
    expect(formatAllIssuesAndRecommendationsText()).toBe('No optimization issues or recommendations found.');

    const text = formatAllIssuesAndRecommendationsText({
      incidents: SAMPLE_INCIDENTS,
      goal: 'reliability',
      mandatoryGates: ['typecheck', 'tests'],
      failureDiagnostics: {
        totalRuns: 100,
        totalFailed: 27,
        overallFailureRate: 0.27,
        totalWastedTokens: 125000,
        rootCauses: [
          {
            id: 'rc-1',
            title: 'TypeScript Errors',
            severity: 'critical',
            failureCount: 24,
            shareOfFailures: 0.88,
            wastedTokens: 120000,
            whyItHappens: 'Missing interfaces',
            recommendedFixes: ['Run tsc preflight'],
            fixSnippet: 'npm run typecheck',
            expectedImpact: 'Catches missing types',
            sampleErrors: ['TS2741'],
          },
        ],
        hotspots: [
          {
            model: 'qwen3-coder:30b',
            shortModel: 'Qwen3-Coder 30B',
            taskType: 'coding',
            attempts: 50,
            failed: 20,
            failureRate: 0.4,
            wastedTokens: 80000,
            dominantCause: 'compile_or_type_error',
            betterAlternative: 'qwen3-coder-next:latest',
            suggestedAction: 'Run routing comparison',
          },
        ],
      },
      candidates: [
        {
          id: 'cand-1',
          title: 'Enable TS preflight',
          category: 'toolchain',
          severity: 'critical',
          sampleSize: 24,
          evidenceStatus: 'measured',
          baselineMetric: '88% failure share',
          candidateAction: 'Run scoped tsc --noEmit',
          confidence: 0.9,
          risks: ['Minor latency'],
          rollbackProcedure: 'Disable preflight flag',
          lifecycleState: 'proposed',
        },
      ],
    });

    expect(text).toContain('Wazir Optimization Lab — All Issues & Recommendations');
    expect(text).toContain('=== REMEDIATION INCIDENTS (2) ===');
    expect(text).toContain('inc-crit-1');
    expect(text).toContain('inc-high-1');
    expect(text).toContain('=== ROOT-CAUSE FAILURE DIAGNOSTICS (1) ===');
    expect(text).toContain('Run tsc preflight');
    expect(text).toContain('=== HIGH-FAILURE MODEL x TASK HOTSPOTS (1) ===');
    expect(text).toContain('Run routing comparison');
    expect(text).toContain('=== OPTIMIZATION RECOMMENDATIONS & CANDIDATES (1) ===');
    expect(text).toContain('Run scoped tsc --noEmit');
  });
});
