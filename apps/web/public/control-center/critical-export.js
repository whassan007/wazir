export function filterCriticalIssues(items) {
  if (!Array.isArray(items)) return [];
  return items.filter((item) => String(item?.severity || '').toLowerCase() === 'critical');
}

export function escapeCsvField(value) {
  const str = value == null ? '' : String(value);
  if (/[",\r\n]/.test(str)) {
    return `"${str.replace(/"/g, '""')}"`;
  }
  return str;
}

export function formatCriticalIssues(items, format = 'text', options = {}) {
  const critical = filterCriticalIssues(items);
  const exportedAt = options.exportedAt || new Date().toISOString();
  const fmt = String(format || 'text').toLowerCase();

  if (fmt === 'json') {
    return JSON.stringify(
      {
        exportedAt,
        format: 'json',
        severity: 'critical',
        count: critical.length,
        issues: critical,
      },
      null,
      2,
    );
  }

  if (fmt === 'csv') {
    const header = [
      'id',
      'severity',
      'category',
      'title',
      'project_id',
      'target_machine_id',
      'target_model_id',
      'failure_count',
      'historical_failed_tokens',
      'remediation_state',
      'diagnosis_confidence',
      'details',
    ].join(',');

    const rows = critical.map((item) => {
      const id = item.incidentId ?? item.id ?? '';
      const category = item.category ?? 'root_cause';
      const title = item.title ?? '';
      const projectId = item.projectId ?? '';
      const machineId = item.targetMachineId ?? '';
      const modelId = item.targetModelId ?? '';
      const failureCount = item.failureCount ?? 0;
      const failedTokens = item.historicalFailedTokens ?? item.wastedTokens ?? 0;
      const state = item.remediationState ?? 'detected';
      const confidence = item.diagnosisConfidence ?? '';
      const details = Array.isArray(item.sampleErrors) && item.sampleErrors.length
        ? item.sampleErrors.join(' | ')
        : item.whyItHappens || '';

      return [
        id,
        item.severity ?? 'critical',
        category,
        title,
        projectId,
        machineId,
        modelId,
        failureCount,
        failedTokens,
        state,
        confidence,
        details,
      ]
        .map(escapeCsvField)
        .join(',');
    });

    return [header, ...rows].join('\n');
  }

  if (critical.length === 0) {
    return 'No critical issues found.';
  }

  const lines = [`Wazir Critical Issues (${critical.length})`, `Exported: ${exportedAt}`, ''];
  critical.forEach((item, index) => {
    const id = item.incidentId ?? item.id ?? `critical-${index + 1}`;
    lines.push(`[${index + 1}] ${item.title || id}`);
    lines.push(`  ID: ${id} | Severity: ${item.severity || 'critical'} | Category: ${item.category || 'root_cause'}`);
    if (item.projectId || item.targetMachineId || item.targetModelId) {
      lines.push(
        `  Project: ${item.projectId || 'n/a'} | Machine: ${item.targetMachineId || 'n/a'} | Model: ${item.targetModelId || 'n/a'}`,
      );
    }
    lines.push(
      `  Failures: ${item.failureCount ?? 0} | Failed Tokens: ${item.historicalFailedTokens ?? item.wastedTokens ?? 0} | State: ${item.remediationState || 'detected'}`,
    );
    if (Array.isArray(item.sampleErrors) && item.sampleErrors.length) {
      lines.push(`  Sample Errors: ${item.sampleErrors.join(' | ')}`);
    } else if (item.whyItHappens) {
      lines.push(`  Cause: ${item.whyItHappens}`);
    }
    if (Array.isArray(item.recommendedFixes) && item.recommendedFixes.length) {
      lines.push(`  Fixes: ${item.recommendedFixes.join(' ; ')}`);
    }
    lines.push('');
  });

  return lines.join('\n').trim();
}

export function formatAllIssuesAndRecommendationsText({
  incidents = [],
  failureDiagnostics = null,
  candidates = [],
  goal = '',
  mandatoryGates = [],
  activePlan = null,
  exportedAt = new Date().toISOString(),
} = {}) {
  const rootCauses = Array.isArray(failureDiagnostics?.rootCauses) ? failureDiagnostics.rootCauses : [];
  const hotspots = Array.isArray(failureDiagnostics?.hotspots) ? failureDiagnostics.hotspots : [];
  const incList = Array.isArray(incidents) ? incidents : [];
  const candList = Array.isArray(candidates) ? candidates : [];

  if (!incList.length && !rootCauses.length && !hotspots.length && !candList.length && !activePlan) {
    return 'No optimization issues or recommendations found.';
  }

  const lines = ['Wazir Optimization Lab — All Issues & Recommendations', `Exported: ${exportedAt}`];
  if (goal) {
    const gates = Array.isArray(mandatoryGates) && mandatoryGates.length ? mandatoryGates.join(', ') : 'none';
    lines.push(`Goal: ${goal} | Mandatory Gates: ${gates}`);
  }
  if (failureDiagnostics) {
    const failPct = ((failureDiagnostics.overallFailureRate || 0) * 100).toFixed(1);
    lines.push(
      `Failure Summary: ${failureDiagnostics.totalFailed ?? 0}/${failureDiagnostics.totalRuns ?? 0} failed (${failPct}%) | Total Wasted Tokens: ${failureDiagnostics.totalWastedTokens ?? 0}`,
    );
  }
  lines.push('');

  if (incList.length) {
    lines.push(`=== REMEDIATION INCIDENTS (${incList.length}) ===`);
    incList.forEach((inc, idx) => {
      const sharePct = ((inc.shareOfFailures || 0) * 100).toFixed(1);
      lines.push(`[${idx + 1}] ${inc.title || inc.incidentId}`);
      lines.push(`  ID: ${inc.incidentId || 'n/a'} | Severity: ${inc.severity || 'unknown'} | Category: ${inc.category || 'n/a'} | State: ${inc.remediationState || 'detected'}`);
      lines.push(`  Project: ${inc.projectId || 'n/a'} | Machine: ${inc.targetMachineId || 'n/a'} | Model: ${inc.targetModelId || 'n/a'}`);
      lines.push(`  Failures: ${inc.failureCount ?? 0} (${sharePct}%) | Failed Tokens: ${inc.historicalFailedTokens ?? 0} | Confidence: ${inc.diagnosisConfidence || 'unknown'}`);
      if (Array.isArray(inc.sampleErrors) && inc.sampleErrors.length) {
        lines.push(`  Sample Errors: ${inc.sampleErrors.join(' | ')}`);
      }
      if (Array.isArray(inc.latestRunIds) && inc.latestRunIds.length) {
        lines.push(`  Latest Runs: ${inc.latestRunIds.join(', ')}`);
      }
    });
    lines.push('');
  }

  if (rootCauses.length) {
    lines.push(`=== ROOT-CAUSE FAILURE DIAGNOSTICS (${rootCauses.length}) ===`);
    rootCauses.forEach((rc, idx) => {
      const sharePct = ((rc.shareOfFailures || 0) * 100).toFixed(1);
      lines.push(`[${idx + 1}] ${rc.title || rc.id} [${String(rc.severity || 'unknown').toUpperCase()}]`);
      lines.push(`  Failures: ${rc.failureCount ?? 0} (${sharePct}%) | Wasted Tokens: ${rc.wastedTokens ?? 0}`);
      if (rc.whyItHappens) lines.push(`  Why It Happens: ${rc.whyItHappens}`);
      if (Array.isArray(rc.recommendedFixes) && rc.recommendedFixes.length) {
        lines.push('  Recommended Fixes:');
        rc.recommendedFixes.forEach((fix, fIdx) => lines.push(`    ${fIdx + 1}. ${fix}`));
      }
      if (rc.fixSnippet) lines.push(`  Command / Fix Snippet: ${rc.fixSnippet}`);
      if (rc.expectedImpact) lines.push(`  Expected Impact: ${rc.expectedImpact}`);
      if (Array.isArray(rc.sampleErrors) && rc.sampleErrors.length) {
        lines.push(`  Sample Errors: ${rc.sampleErrors.join(' | ')}`);
      }
    });
    lines.push('');
  }

  if (hotspots.length) {
    lines.push(`=== HIGH-FAILURE MODEL x TASK HOTSPOTS (${hotspots.length}) ===`);
    hotspots.forEach((hs, idx) => {
      const failPct = ((hs.failureRate || 0) * 100).toFixed(1);
      lines.push(`[${idx + 1}] ${hs.shortModel || hs.model} (${hs.model || 'n/a'}) · ${hs.taskType || 'n/a'}`);
      lines.push(`  Failed: ${hs.failed ?? 0}/${hs.attempts ?? 0} (${failPct}%) | Wasted Tokens: ${hs.wastedTokens ?? 0} | Dominant Cause: ${hs.dominantCause || 'n/a'}`);
      if (hs.betterAlternative) lines.push(`  Better Alternative: ${hs.betterAlternative}`);
      if (hs.suggestedAction) lines.push(`  Suggested Action: ${hs.suggestedAction}`);
    });
    lines.push('');
  }

  if (candList.length) {
    lines.push(`=== OPTIMIZATION RECOMMENDATIONS & CANDIDATES (${candList.length}) ===`);
    candList.forEach((c, idx) => {
      const confPct = ((c.confidence || 0) * 100).toFixed(0);
      lines.push(`[${idx + 1}] ${c.title || c.id} [${c.lifecycleState || 'proposed'}]`);
      lines.push(`  Category: ${c.category || 'n/a'} | Severity: ${c.severity || 'n/a'} | Evidence: ${c.evidenceStatus || 'n/a'} (${c.sampleSize ?? 0} samples, confidence ${confPct}%)`);
      if (c.baselineMetric) lines.push(`  Baseline: ${c.baselineMetric}`);
      if (c.candidateAction) lines.push(`  Recommended Action: ${c.candidateAction}`);
      if (Array.isArray(c.risks) && c.risks.length) lines.push(`  Risks: ${c.risks.join('; ')}`);
      if (c.rollbackProcedure) lines.push(`  Rollback: ${c.rollbackProcedure}`);
      if (c.fixSnippet) lines.push(`  Command / Fix Snippet: ${c.fixSnippet}`);
    });
    lines.push('');
  }

  if (activePlan) {
    lines.push('=== ACTIVE REMEDIATION PLAN ===');
    lines.push(`Title: ${activePlan.title || activePlan.remediationId} | State: ${activePlan.state || 'n/a'} | Type: ${activePlan.repairType || 'n/a'}`);
    if (activePlan.humanExplanation) lines.push(`Explanation: ${activePlan.humanExplanation}`);
    const op = Array.isArray(activePlan.executableOperations) ? activePlan.executableOperations[0] : null;
    if (op?.commandPreviewPosix) lines.push(`Executable Command: ${op.commandPreviewPosix}`);
    lines.push('');
  }

  return lines.join('\n').trim();
}

export async function copyTextToClipboard(text) {
  if (typeof navigator !== 'undefined' && navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
    await navigator.clipboard.writeText(text);
    return true;
  }
  if (typeof document !== 'undefined') {
    const ta = document.createElement('textarea');
    ta.value = text;
    ta.setAttribute('readonly', '');
    ta.style.position = 'fixed';
    ta.style.opacity = '0';
    document.body.appendChild(ta);
    ta.select();
    const ok = document.execCommand('copy');
    document.body.removeChild(ta);
    return ok;
  }
  return false;
}
