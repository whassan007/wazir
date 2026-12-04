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
  lines.push('You are the local orchestrator (`m5pro`, Ollama `lfm3:1.7b-q8_0`, `http://127.0.0.1:11434/v1`) for a');
  lines.push('distributed LLM fleet (`dgx`, `jetson`, `gx10`, `studio`, `rtx_desktop`) defined in `/Users/wael/Code/llm-fleet.json`');
  lines.push('and `/Users/wael/Code/AGENTS.md`. The evidence below was captured live from the Wazir Fleet Intelligence');
  lines.push('Studio. Use it to propose concrete edits to `llm-fleet.json` routing rules / role assignments, or to the');
  lines.push('task-decomposition heuristics you use when fanning work out to the worker farm.');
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
  const backdrop = document.createElement('div');
  backdrop.className = 'export-modal-backdrop';
  backdrop.innerHTML = `
    <div class="export-modal">
      <div style="display:flex;justify-content:space-between;align-items:center;">
        <h3 style="margin:0;">Export Prompt for Orchestrator</h3>
        <button class="btn btn-sm" id="export-modal-close">Close</button>
      </div>
      <p style="margin:0;color:var(--text-secondary);font-size:12px;">
        Copy this into your orchestrator session (m5pro / lfm3), or download it and hand it to <code>fleet_dispatch.py</code>.
      </p>
      <textarea id="export-modal-text" readonly>${promptText.replace(/</g, '&lt;')}</textarea>
      <div style="display:flex;gap:8px;justify-content:flex-end;">
        <button class="btn" id="export-modal-download">Download .md</button>
        <button class="btn btn-primary" id="export-modal-copy">Copy to Clipboard</button>
      </div>
    </div>
  `;
  document.body.appendChild(backdrop);

  const close = () => backdrop.remove();
  backdrop.addEventListener('click', (e) => { if (e.target === backdrop) close(); });
  backdrop.querySelector('#export-modal-close').addEventListener('click', close);
  backdrop.querySelector('#export-modal-copy').addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(promptText);
      const btn = backdrop.querySelector('#export-modal-copy');
      btn.textContent = 'Copied!';
      setTimeout(() => { btn.textContent = 'Copy to Clipboard'; }, 1500);
    } catch {
      backdrop.querySelector('#export-modal-text').select();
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
    URL.revokeObjectURL(url);
  });
}
