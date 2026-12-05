// Builds a copy/download-ready Markdown prompt summarizing live Optimization Lab
// and AI Analyst findings, so it can be pasted to the local orchestrator
// (m5pro / Ollama lfm3) to improve fleet routing and task decomposition.

function fmtPct(n) {
  return typeof n === 'number' ? `${Math.round(n * 100)}%` : 'n/a';
}

export function buildOrchestratorPrompt(ctx) {
  const lines = [];
  lines.push('# Orchestrator Improvement Brief — Wazir Fleet Intelligence Studio');
  lines.push('');
  lines.push('You are the local orchestrator for a distributed LLM fleet.');
  lines.push('Resolve fleet configuration dynamically from `WAZIR_FLEET_CONFIG` or `~/.wazir/fleet-hosts.json`,');
  lines.push('and verify target project paths via Control Center API before executing any change.');
  lines.push('');
  lines.push(`_Generated ${new Date().toISOString()}_`);
  lines.push('');

  if (ctx.failureDiagnostics) {
    const d = ctx.failureDiagnostics;
    lines.push('## Failure Root Causes');
    lines.push(`Overall failure rate: ${fmtPct(d.overallFailureRate)} (${d.totalFailed}/${d.totalRuns} runs), ${Math.round((d.totalWastedTokens || 0) / 1000)}K wasted tokens.`);
    lines.push('');
    for (const rc of (d.rootCauses || []).slice(0, 8)) {
      lines.push(`- **${rc.title}** (severity: ${rc.severity}, ${rc.failureCount} failures, ${Math.round((rc.wastedTokens || 0) / 1000)}K wasted tok)`);
      lines.push(`  - Why: ${rc.whyItHappens}`);
      if (rc.recommendedFixes?.length) lines.push(`  - Recommended fixes: ${rc.recommendedFixes.join('; ')}`);
      if (rc.fixSnippet) lines.push(`  - Fix command: \`${rc.fixSnippet}\``);
      if (rc.topModels?.length) lines.push(`  - Top models affected: ${rc.topModels.join(', ')}`);
    }
    lines.push('');
  }

  if (ctx.candidates?.length) {
    lines.push('## Optimization Candidates');
    for (const c of ctx.candidates) {
      lines.push(`- [${c.lifecycleState || 'proposed'}] **${c.title}** — ${c.candidateAction} (confidence ${fmtPct(c.confidence)}, severity ${c.severity || 'n/a'})`);
    }
    lines.push('');
  }

  if (ctx.fixResults?.length) {
    lines.push('## Fix Commands Already Run');
    for (const f of ctx.fixResults) {
      lines.push(`- \`${f.command}\` → ${f.status}${f.exitCode != null ? ` (exit ${f.exitCode})` : ''}`);
    }
    lines.push('');
  }

  if (ctx.analystHistory?.length) {
    lines.push('## AI Analyst Copilot Findings');
    for (const h of ctx.analystHistory) {
      lines.push(`- (${h.mode}) Q: ${h.question}`);
      lines.push(`  A: ${h.summary}`);
      if (h.remediationSteps?.length) lines.push(`  Steps: ${h.remediationSteps.join('; ')}`);
    }
    lines.push('');
  }

  if (ctx.currency) {
    lines.push('## Outdated Servers & Models');
    for (const s of (ctx.currency.servers || []).filter((x) => x.status === 'outdated')) {
      lines.push(`- Server ${s.machineName} (${s.runtime}): installed ${s.installedVersion || 'unknown'}, latest ${s.latestVersion || 'n/a'}`);
    }
    for (const m of (ctx.currency.models || []).filter((x) => x.status !== 'up_to_date')) {
      lines.push(`- Model ${m.modelName} on ${m.machineName}: ${m.status}${m.recommendedUpgrade ? ` -> upgrade to ${m.recommendedUpgrade}` : ''}`);
    }
    lines.push('');
  }

  if (ctx.logErrors?.length) {
    lines.push('## Recent LLM Server Log Errors');
    for (const e of ctx.logErrors.slice(0, 8)) {
      lines.push(`- [${e.machine_id}/${e.runtime}] ${e.message}`);
    }
    lines.push('');
  }

  lines.push('## Task');
  lines.push('1. Identify which of the above root causes are caused by routing subtasks to the wrong fleet node or model.');
  lines.push('2. Propose exact edits to `llm-fleet.json` (`routing_policy`, per-node `roles`, `max_concurrency`) or `AGENTS.md`');
  lines.push('   that would prevent them, citing the evidence above.');
  lines.push('3. State the expected measurable improvement (pass rate, wasted tokens, latency) for each change.');
  lines.push('4. Flag anything that needs a human decision instead of an automatic routing change.');
  lines.push('');

  return lines.join('\n');
}

export function showExportModal(promptText) {
  document.querySelectorAll('.export-modal-backdrop').forEach((el) => el.remove());

  const backdrop = document.createElement('div');
  backdrop.className = 'export-modal-backdrop';
  backdrop.innerHTML = `
    <div class="export-modal">
      <div style="display:flex;justify-content:space-between;align-items:center;">
        <h3 style="margin:0;">Export Prompt for Orchestrator</h3>
        <button class="btn btn-sm" id="export-modal-close" type="button">Close</button>
      </div>
      <p style="margin:0;color:var(--text-secondary);font-size:12px;">
        Copy this into your orchestrator session (m5pro / lfm3), or download it and hand it to <code>fleet_dispatch.py</code>.
      </p>
      <textarea id="export-modal-text" readonly></textarea>
      <div style="display:flex;gap:8px;justify-content:flex-end;">
        <button class="btn" id="export-modal-download" type="button">Download .md</button>
        <button class="btn btn-primary" id="export-modal-copy" type="button">Copy to Clipboard</button>
      </div>
    </div>
  `;
  const textarea = backdrop.querySelector('#export-modal-text');
  textarea.value = promptText;
  document.body.appendChild(backdrop);

  const onKeyDown = (e) => {
    if (e.key === 'Escape') close();
  };
  const close = () => {
    document.removeEventListener('keydown', onKeyDown);
    backdrop.remove();
  };
  document.addEventListener('keydown', onKeyDown);
  backdrop.addEventListener('click', (e) => { if (e.target === backdrop) close(); });
  backdrop.querySelector('#export-modal-close').addEventListener('click', close);
  backdrop.querySelector('#export-modal-copy').addEventListener('click', async () => {
    const btn = backdrop.querySelector('#export-modal-copy');
    try {
      await navigator.clipboard.writeText(promptText);
      btn.textContent = 'Copied!';
      setTimeout(() => { btn.textContent = 'Copy to Clipboard'; }, 1500);
    } catch {
      textarea.select();
      btn.textContent = 'Selected — press Cmd/Ctrl+C';
      setTimeout(() => { btn.textContent = 'Copy to Clipboard'; }, 2000);
    }
  });
  backdrop.querySelector('#export-modal-download').addEventListener('click', () => {
    const blob = new Blob([promptText], { type: 'text/markdown' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `orchestrator-prompt-${Date.now()}.md`;
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  });
}
