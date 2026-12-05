import { renderBarChart } from '/control-center/viz-charts.js';
import { buildOrchestratorPrompt, showExportModal } from '/control-center/orchestrator-export.js';
import { filterCriticalIssues, formatCriticalIssues, formatAllIssuesAndRecommendationsText, copyTextToClipboard } from '/control-center/critical-export.js';

function escHtml(value) {
  return String(value ?? '').replace(/[&<>"']/g, (ch) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  }[ch]));
}

export async function renderFleetView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><p>Loading Fleet…</p></div>`;

  let data;
  try {
    data = await ctx.api('/api/v1/control-center/fleet');
  } catch (err) {
    container.innerHTML = `<div class="chart-card"><p style="color:var(--accent-red);">Failed to load Fleet: ${escHtml(err?.message || err)}</p></div>`;
    return;
  }

  const machines = data?.machines || [];
  container.innerHTML = `
    <div class="chart-card">
      <div style="display:flex;justify-content:space-between;align-items:center;gap:10px;">
        <h3 style="margin:0;">Fleet Overview (${machines.length})</h3>
        <button id="fleet-discover-btn" class="btn btn-primary btn-sm" type="button">Discover</button>
      </div>
      <table style="width:100%;margin-top:10px;border-collapse:collapse;font-size:12px;">
        <thead>
          <tr><th style="text-align:left;">Name</th><th style="text-align:left;">Platform</th><th style="text-align:left;">Status</th><th style="text-align:left;">RAM</th></tr>
        </thead>
        <tbody>
          ${machines.map((item) => `
            <tr data-machine-id="${escHtml(item.id)}" style="cursor:pointer;">
              <td>${escHtml(item.name)}</td>
              <td>${escHtml(item.platform)} (${escHtml(item.arch)})</td>
              <td><span class="pill">${escHtml(item.status)}</span></td>
              <td>${item.ram_gb != null ? `${escHtml(item.ram_gb)} GB` : 'n/a'}</td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    </div>
  `;

  container.querySelectorAll('tr[data-machine-id]').forEach((row) => {
    row.addEventListener('click', () => {
      const m = machines.find((item) => item.id === row.dataset.machineId);
      if (m) ctx.setInspector(m.name || m.id, m);
    });
  });

  const discoverBtn = container.querySelector('#fleet-discover-btn');
  discoverBtn?.addEventListener('click', async () => {
    discoverBtn.disabled = true;
    discoverBtn.textContent = 'Discovering…';
    try {
      await ctx.api('/api/v1/control-center/fleet/discover', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: '{}',
      });
      await renderFleetView(container, ctx);
    } catch (err) {
      discoverBtn.disabled = false;
      discoverBtn.textContent = 'Discover';
      ctx.setInspector('Fleet Discovery Error', { error: err?.message || String(err) });
    }
  });
}

export async function renderModelsView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><p>Loading Models…</p></div>`;

  let cat;
  try {
    cat = await ctx.api('/api/v1/control-center/intelligence/model-catalog');
  } catch (err) {
    container.innerHTML = `<div class="chart-card"><p style="color:var(--accent-red);">Failed to load Models: ${escHtml(err?.message || err)}</p></div>`;
    return;
  }

  const s = cat.summary || {};
  const fmtTok = (n) => {
    if (!n) return '0';
    if (n >= 1_000_000) return `${(n / 1_000_000).toFixed(2)}M`;
    if (n >= 1_000) return `${(n / 1_000).toFixed(1)}K`;
    return `${n}`;
  };
  const taskTypes = cat.taskTypes || [];
  const matrix = cat.matrix || [];
  const cellMap = new Map(matrix.map((c) => [`${c.model}::${c.taskType}`, c]));
  const models = (cat.models || []).filter((m) => !m.isNonLlmRunner);
  const matrixModels = Array.from(new Set(matrix.map((c) => c.model)));

  container.innerHTML = `
    <div class="kpi-strip">
      <div class="kpi-card"><div>Input Tokens</div><strong>${escHtml(fmtTok(s.totalInputTokens))}</strong></div>
      <div class="kpi-card"><div>Output Tokens</div><strong>${escHtml(fmtTok(s.totalOutputTokens))}</strong></div>
      <div class="kpi-card"><div>Avg Throughput</div><strong>${s.avgOutputTps != null ? `${escHtml(s.avgOutputTps.toFixed(1))} tok/s` : 'n/a'}</strong></div>
      <div class="kpi-card"><div>Peak Throughput</div><strong>${s.peakOutputTps != null ? `${escHtml(s.peakOutputTps.toFixed(1))} tok/s` : 'n/a'}</strong></div>
      <div class="kpi-card"><div>Wasted (Failed)</div><strong>${escHtml(fmtTok(s.wastedTokens))}</strong></div>
    </div>
    <div class="chart-card" style="margin-top:12px;overflow:auto;">
      <h3 style="margin-top:0;">Model × Task Type Performance Matrix</h3>
      <table style="width:100%;border-collapse:collapse;font-size:12px;">
        <thead>
          <tr>
            <th style="text-align:left;padding:6px;">Model</th>
            ${taskTypes.map((t) => `<th style="padding:6px;">${escHtml(t)}</th>`).join('')}
          </tr>
        </thead>
        <tbody>
          ${matrixModels.map((m) => `
            <tr>
              <td style="padding:6px;font-weight:600;">${escHtml(m)}</td>
              ${taskTypes.map((t) => {
                const c = cellMap.get(`${m}::${t}`);
                if (!c) return '<td style="text-align:center;opacity:0.35;">—</td>';
                const pct = c.successRate != null ? `${Math.round(c.successRate * 100)}%` : 'n/a';
                const tps = c.avgOutputTps != null ? ` · ${c.avgOutputTps.toFixed(1)} t/s` : '';
                return `<td style="text-align:center;padding:6px;border:1px solid rgba(148,163,184,0.2);">${escHtml(pct)} (${escHtml(c.attempts)})${escHtml(tps)}</td>`;
              }).join('')}
            </tr>
          `).join('')}
        </tbody>
      </table>
    </div>
    ${cat.failureDiagnostics && cat.failureDiagnostics.totalFailed > 0 ? `
      <div class="chart-card" style="margin-top:12px;">
        <h3 style="margin-top:0;color:var(--accent-orange);">Top Failure Drivers &amp; Fixes (${escHtml(cat.failureDiagnostics.totalFailed)}/${escHtml(cat.failureDiagnostics.totalRuns)} failed)</h3>
        <div style="display:grid;grid-template-columns:repeat(auto-fill,minmax(260px,1fr));gap:10px;">
          ${(cat.failureDiagnostics.rootCauses || []).slice(0, 3).map((rc) => `
            <div style="padding:10px;border:1px solid rgba(148,163,184,0.2);border-radius:8px;">
              <strong>${escHtml(rc.title)}</strong> (${escHtml(rc.failureCount)} · ${escHtml(fmtTok(rc.wastedTokens))} wasted)
              <div style="font-size:12px;color:var(--accent-cyan);margin-top:4px;">Fix: ${escHtml((rc.recommendedFixes || [])[0] || '')}</div>
            </div>
          `).join('')}
        </div>
      </div>
    ` : ''}
    <div class="chart-card" style="margin-top:12px;">
      <h3 style="margin-top:0;">Models (${models.length})</h3>
      <table style="width:100%;border-collapse:collapse;font-size:12px;">
        <thead>
          <tr><th style="text-align:left;">Model</th><th>Family</th><th>Runs</th><th>Pass %</th><th>In / Out</th><th>Avg tok/s</th></tr>
        </thead>
        <tbody>
          ${models.slice(0, 30).map((m) => `
            <tr>
              <td>${escHtml(m.canonicalName)}</td>
              <td>${escHtml(m.family)}</td>
              <td>${escHtml(m.attempts)}</td>
              <td>${m.successRate != null ? `${Math.round(m.successRate * 100)}%` : '-'}</td>
              <td>${escHtml(fmtTok(m.inputTokens))} / ${escHtml(fmtTok(m.outputTokens))}</td>
              <td>${m.avgOutputTps != null ? escHtml(m.avgOutputTps.toFixed(1)) : 'n/a'}</td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    </div>
  `;
}

export async function renderEndpointsView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><p>Loading Endpoints…</p></div>`;

  let data;
  try {
    data = await ctx.api('/api/v1/control-center/endpoints');
  } catch (err) {
    container.innerHTML = `<div class="chart-card"><p style="color:var(--accent-red);">Failed to load Endpoints: ${escHtml(err?.message || err)}</p></div>`;
    return;
  }

  const endpoints = data?.endpoints || [];
  container.innerHTML = `
    <div class="chart-card">
      <h3 style="margin-top:0;">Endpoints (${endpoints.length})</h3>
      <table style="width:100%;border-collapse:collapse;font-size:12px;">
        <thead>
          <tr><th style="text-align:left;">URL</th><th style="text-align:left;">Runtime</th><th style="text-align:left;">Health</th><th>Actions</th></tr>
        </thead>
        <tbody>
          ${endpoints.map((item) => `
            <tr data-endpoint-row="${escHtml(item.id)}" style="cursor:pointer;">
              <td>${escHtml(item.url)}</td>
              <td>${escHtml(item.runtime)}</td>
              <td><span class="pill">${escHtml(item.health_level)}</span></td>
              <td><button class="btn btn-sm" data-test-endpoint="${escHtml(item.id)}" type="button">Test</button></td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    </div>
  `;

  container.querySelectorAll('tr[data-endpoint-row]').forEach((row) => {
    row.addEventListener('click', (e) => {
      if (e.target.closest('button')) return;
      const ep = endpoints.find((item) => item.id === row.dataset.endpointRow);
      if (ep) ctx.setInspector(ep.url || ep.id, ep);
    });
  });

  container.querySelectorAll('button[data-test-endpoint]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const id = btn.dataset.testEndpoint;
      btn.disabled = true;
      btn.textContent = 'Testing…';
      try {
        await ctx.api(`/api/v1/control-center/endpoints/${encodeURIComponent(id)}/test`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: '{}',
        });
        await renderEndpointsView(container, ctx);
      } catch (err) {
        btn.disabled = false;
        btn.textContent = 'Test';
        ctx.setInspector('Endpoint Test Error', { id, error: err?.message || String(err) });
      }
    });
  });
}

export async function renderContextView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><p>Loading Context &amp; Accounting…</p></div>`;

  let data;
  try {
    data = await ctx.api('/api/v1/control-center/intelligence/accounting');
  } catch (err) {
    container.innerHTML = `<div class="chart-card"><p style="color:var(--accent-red);">Failed to load Context: ${escHtml(err?.message || err)}</p></div>`;
    return;
  }

  const byMachine = data?.byMachine || [];
  const byModel = data?.byModel || [];

  container.innerHTML = `
    <div class="kpi-strip">
      <div class="kpi-card"><div>Total Runs</div><strong>${escHtml(data.totalRuns ?? 0)}</strong></div>
      <div class="kpi-card"><div>Total Tokens</div><strong>${escHtml(data.totalTokens ?? 0)}</strong></div>
      <div class="kpi-card"><div>Prompt Tokens</div><strong>${escHtml(data.promptTokens ?? 0)}</strong></div>
      <div class="kpi-card"><div>Completion Tokens</div><strong>${escHtml(data.completionTokens ?? 0)}</strong></div>
      <div class="kpi-card"><div>Success Rate</div><strong>${Math.round(data.successRate ?? 0)}%</strong></div>
    </div>
    <div class="chart-card" style="margin-top:12px;">
      <h3 style="margin-top:0;">By Machine (${byMachine.length})</h3>
      <table style="width:100%;border-collapse:collapse;font-size:12px;">
        <thead><tr><th style="text-align:left;">Machine</th><th>Runs</th><th>Succeeded</th><th>Failed</th><th>Tokens</th></tr></thead>
        <tbody>
          ${byMachine.map((m) => `
            <tr><td>${escHtml(m.machineId)}</td><td>${escHtml(m.runs)}</td><td>${escHtml(m.succeeded)}</td><td>${escHtml(m.failed)}</td><td>${escHtml(m.tokens)}</td></tr>
          `).join('')}
        </tbody>
      </table>
    </div>
    <div class="chart-card" style="margin-top:12px;">
      <h3 style="margin-top:0;">By Model (${byModel.length})</h3>
      <table style="width:100%;border-collapse:collapse;font-size:12px;">
        <thead><tr><th style="text-align:left;">Model</th><th>Runs</th><th>Succeeded</th><th>Failed</th><th>Tokens</th></tr></thead>
        <tbody>
          ${byModel.map((m) => `
            <tr><td>${escHtml(m.model)}</td><td>${escHtml(m.runs)}</td><td>${escHtml(m.succeeded)}</td><td>${escHtml(m.failed)}</td><td>${escHtml(m.tokens)}</td></tr>
          `).join('')}
        </tbody>
      </table>
    </div>
  `;
}

export async function renderAdaptersView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><p>Loading Adapters…</p></div>`;

  let data;
  try {
    data = await ctx.api('/api/v1/control-center/adapters');
  } catch (err) {
    container.innerHTML = `<div class="chart-card"><p style="color:var(--accent-red);">Failed to load Adapters: ${escHtml(err?.message || err)}</p></div>`;
    return;
  }

  const adapters = data?.adapters || [];
  container.innerHTML = `
    <div class="chart-card">
      <h3 style="margin-top:0;">Adapters (${adapters.length})</h3>
      <table style="width:100%;border-collapse:collapse;font-size:12px;">
        <thead>
          <tr><th style="text-align:left;">Name</th><th style="text-align:left;">Type</th><th style="text-align:left;">Status</th></tr>
        </thead>
        <tbody>
          ${adapters.map((item, idx) => `
            <tr data-adapter-idx="${idx}" style="cursor:pointer;">
              <td>${escHtml(item.name || item.id || 'adapter')}</td>
              <td>${escHtml(item.type || item.runtime || 'local')}</td>
              <td><span class="pill">${escHtml(item.status || (item.available ? 'available' : 'unavailable'))}</span></td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    </div>
  `;

  container.querySelectorAll('tr[data-adapter-idx]').forEach((row) => {
    row.addEventListener('click', () => {
      const item = adapters[Number(row.dataset.adapterIdx)];
      if (item) ctx.setInspector(item.name || item.id || 'Adapter', item);
    });
  });
}

export async function renderAnalyticsView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><p>Loading Analytics…</p></div>`;

  let data;
  try {
    data = await ctx.api('/api/v1/control-center/analytics/history');
  } catch (err) {
    container.innerHTML = `<div class="chart-card"><p style="color:var(--accent-red);">Failed to load Analytics: ${escHtml(err?.message || err)}</p></div>`;
    return;
  }

  const stats = data?.stats || {};
  const records = data?.records || [];
  const chartItems = records.slice(0, 12).map((r) => ({
    label: r.model_id || r.machine_id || r.id,
    value: Math.round(r.duration_ms || 0),
    color: r.passed ? '#22c55e' : '#ef4444',
  }));

  container.innerHTML = `
    <div class="kpi-strip">
      <div class="kpi-card"><div>Samples</div><strong>${escHtml(stats.count ?? 0)}</strong></div>
      <div class="kpi-card"><div>Median Latency</div><strong>${Math.round(stats.medianMs ?? 0)}ms</strong></div>
      <div class="kpi-card"><div>P95 Latency</div><strong>${Math.round(stats.p95Ms ?? 0)}ms</strong></div>
      <div class="kpi-card"><div>Pass Rate</div><strong>${Math.round((stats.passRate ?? 0) * 100)}%</strong></div>
      <div class="kpi-card"><div>Avg TPS</div><strong>${Number(stats.avgTps ?? 0).toFixed(1)}</strong></div>
    </div>
    <div class="chart-card" style="margin-top:12px;">
      <h3 style="margin-top:0;">Recent Benchmark Durations (ms)</h3>
      <div id="analytics-chart">${renderBarChart(chartItems, { width: 640 })}</div>
    </div>
  `;
}

export async function renderOptimizationView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><p>Loading Optimization Lab…</p></div>`;

  let data;
  try {
    data = await ctx.api('/api/v1/control-center/optimization/analyze', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ goal: 'reliability' }),
    });
  } catch (err) {
    container.innerHTML = `<div class="chart-card"><p style="color:var(--accent-red);">Failed to load Optimization Lab: ${escHtml(err?.message || err)}</p></div>`;
    return;
  }

  const diag = data.failureDiagnostics;
  const causes = diag?.rootCauses || [];
  const candidates = data.candidates || [];
  const fixResults = [];
  const diagFilter = { value: 'all' };

  const card = document.createElement('div');
  container.innerHTML = '';
  container.appendChild(card);

  function sevClass(sev) {
    return sev === 'critical' ? 'severity-critical' : sev === 'high' ? 'severity-high' : 'severity-medium';
  }
  function lifecycleClass(state) {
    return state === 'approved' ? 'lifecycle-approved' : state === 'rejected' ? 'lifecycle-rejected' : 'lifecycle-proposed';
  }

  function findByDataset(selector, key, id) {
    return Array.from(card.querySelectorAll(selector)).find((el) => el.dataset[key] === id) || null;
  }

  function detailCell(id) {
    const row = findByDataset('tr[data-detail-row-for]', 'detailRowFor', id);
    return row ? row.querySelector('td') : null;
  }

  function renderJobHtml(j) {
    const failed = j.status === 'failed';
    const body = j.note
      ? j.note
      : `${j.stdout || ''}${j.stderr ? `\n${j.stderr}` : ''}` || '(no output)';
    return `<div class="terminal-output ${failed ? 'failed' : ''}">$ ${escHtml(j.command)}\nstatus: ${escHtml(j.status)}${j.exitCode != null ? ` (exit ${j.exitCode})` : ''}\n\n${escHtml(body)}</div>`;
  }

  function renderWorkflowHtml(workflow) {
    return `
      <div class="workflow-output">
        <strong>Workflow generated:</strong> ${escHtml(workflow.pattern)} via ${escHtml(workflow.orchestrator)}<br>
        ${escHtml(workflow.rationale)}<br>
        Steps: ${(workflow.nodes || []).map((n) => escHtml(n.label)).join(' → ')}
      </div>`;
  }

  function renderDiagCards() {
    const diagContainer = card.querySelector('#opt-diag-cards');
    if (!diagContainer) return;
    const shownCauses = diagFilter.value === 'critical' ? causes.filter((rc) => rc.severity === 'critical') : causes;
    diagContainer.innerHTML = shownCauses.slice(0, 6).map((rc) => `
      <div style="padding:10px;border:1px solid rgba(148,163,184,0.2);border-radius:8px;">
        <div style="display:flex;justify-content:space-between;gap:6px;">
          <strong>${escHtml(rc.title)}</strong>
          <span class="pill ${sevClass(rc.severity)}" style="font-size:11px;">${escHtml(rc.severity)}</span>
        </div>
        <div style="font-size:12px;color:var(--text-secondary);margin:4px 0;">${escHtml(rc.failureCount)} failures · ${escHtml(rc.whyItHappens)}</div>
        <ul style="font-size:12px;margin:4px 0 0 16px;padding:0;">
          ${(rc.recommendedFixes || []).map((f) => `<li>${escHtml(f)}</li>`).join('')}
        </ul>
      </div>
    `).join('');
  }

  card.innerHTML = `
    <div class="chart-card" style="margin-bottom:12px;display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap;">
      <div>
        <h2 style="margin:0;">Remediation Command Center &amp; Optimization Lab</h2>
        <p style="margin:4px 0 0;color:var(--text-secondary);font-size:12px;">Goal: ${escHtml(data.goal)} · Gates: ${(data.mandatoryGates || []).map((g) => escHtml(g)).join(', ')}</p>
      </div>
      <div style="display:flex;gap:8px;align-items:center;flex-wrap:wrap;">
        <button class="btn btn-sm btn-primary" id="opt-copy-all-text-btn" type="button">Copy All Issues &amp; Recommendations</button>
        <select id="rem-copy-critical-format" class="btn btn-sm" aria-label="Critical issues export format">
          <option value="text">Text</option>
          <option value="csv">CSV</option>
          <option value="json">JSON</option>
        </select>
        <button class="btn btn-sm" id="rem-copy-critical-btn" type="button">Copy Critical Issues (0)</button>
        <span id="rem-copy-critical-feedback" style="font-size:11px;color:var(--accent-green,#22c55e);"></span>
        <button class="btn btn-sm" id="rem-refresh-btn" type="button">↻ Refresh Incidents</button>
        <button class="btn btn-primary" id="opt-export-btn" type="button">Export Prompt for Orchestrator</button>
      </div>
    </div>
    <div class="chart-card" id="rem-command-center" style="margin-bottom:12px;">
      <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:8px;">
        <h3 style="margin:0;">Autonomous Remediation Lifecycle</h3>
        <span id="rem-compat-badge" class="pill">Checking compatibility...</span>
      </div>
      <div id="rem-kpi-strip" style="display:grid;grid-template-columns:repeat(auto-fit,minmax(130px,1fr));gap:8px;margin-bottom:10px;"></div>
      <div style="display:grid;grid-template-columns:300px 1fr;gap:12px;">
        <div id="rem-incident-list" style="max-height:360px;overflow:auto;">Loading incidents...</div>
        <div id="rem-action-inspector" style="border:1px solid var(--border,#2a3140);border-radius:6px;padding:10px;">Select an incident to inspect evidence and prepare a repair.</div>
      </div>
      <div id="rem-live-terminal" style="background:#0b0e14;color:#e2e8f0;font-family:monospace;font-size:12px;padding:10px;border-radius:6px;margin-top:10px;max-height:180px;overflow:auto;white-space:pre-wrap;">[terminal] Ready. Select an incident and run Diagnose / Prepare Repair / Execute.</div>
    </div>
    ${diag ? `
    <div class="chart-card" style="margin-bottom:12px;">
      <div style="display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:8px;">
        <h3 style="margin:0;color:var(--accent-orange);">High Failure Rate Root-Cause Diagnosis (${Math.round((diag.overallFailureRate || 0) * 100)}% fail · ${escHtml(diag.totalFailed)}/${escHtml(diag.totalRuns)})</h3>
        <div style="display:flex;gap:6px;align-items:center;flex-wrap:wrap;">
          <button class="btn btn-sm pill active" data-diag-filter="all" type="button">All Issues</button>
          <button class="btn btn-sm pill" data-diag-filter="critical" type="button">Critical Only</button>
          <select id="diag-copy-critical-format" class="btn btn-sm" aria-label="Root-cause export format">
            <option value="text">Text</option>
            <option value="csv">CSV</option>
            <option value="json">JSON</option>
          </select>
          <button class="btn btn-sm" id="diag-copy-critical-btn" type="button">Copy Critical (${causes.filter((rc) => rc.severity === 'critical').length})</button>
        </div>
      </div>
      <div id="opt-diag-cards" style="display:grid;grid-template-columns:repeat(auto-fill,minmax(280px,1fr));gap:10px;margin-top:10px;"></div>
    </div>
    ` : ''}
    <div class="chart-card">
      <h3 style="margin-top:0;">Optimization Candidates (${candidates.length})</h3>
      <table style="width:100%;border-collapse:collapse;font-size:12px;">
        <thead>
          <tr>
            <th style="text-align:left;">Candidate</th><th>Baseline</th><th>Action</th>
            <th>Severity</th><th>Status</th><th>Actions</th>
          </tr>
        </thead>
        <tbody>
          ${candidates.map((c) => {
            const isAutoFixable = Boolean(c.canAutoFix) || (Boolean(c.fixSnippet) && !String(c.fixSnippet).trim().startsWith('#'));
            const isGuidance = Boolean(c.fixSnippet) && String(c.fixSnippet).trim().startsWith('#');
            let detailHtml = '';
            if (c.latestFixJob) detailHtml += renderJobHtml(c.latestFixJob);
            if (c.workflow) detailHtml += renderWorkflowHtml(c.workflow);
            return `
              <tr>
                <td>${escHtml(c.title)}</td>
                <td>${escHtml(c.baselineMetric)}</td>
                <td>${escHtml(c.candidateAction)}</td>
                <td><span class="pill ${sevClass(c.severity)}">${escHtml(c.severity || 'n/a')}</span></td>
                <td><span class="pill ${lifecycleClass(c.lifecycleState)}" data-status-for="${escHtml(c.id)}">${escHtml(c.lifecycleState)}</span></td>
                <td style="display:flex;gap:6px;flex-wrap:wrap;">
                  ${isAutoFixable ? `<button class="btn btn-sm" data-fix-id="${escHtml(c.id)}" type="button">▶ Run Fix</button>` : ''}
                  ${isGuidance ? `<button class="btn btn-sm" data-copy-guide-id="${escHtml(c.id)}" type="button">Copy Fix Guide</button>` : ''}
                  <button class="btn btn-sm btn-success" data-approve-id="${escHtml(c.id)}" data-title="${escHtml(c.title)}" data-action="${escHtml(c.candidateAction)}" type="button">✓ Approve</button>
                  <button class="btn btn-sm btn-danger" data-reject-id="${escHtml(c.id)}" type="button">✗ Reject</button>
                </td>
              </tr>
              <tr data-detail-row-for="${escHtml(c.id)}"><td colspan="6">${detailHtml}</td></tr>
            `;
          }).join('')}
        </tbody>
      </table>
    </div>
  `;

  renderDiagCards();

  // Wire Remediation Command Center
  (async function initRemediationCommandCenter() {
    const kpiEl = card.querySelector('#rem-kpi-strip');
    const listEl = card.querySelector('#rem-incident-list');
    const inspEl = card.querySelector('#rem-action-inspector');
    const termEl = card.querySelector('#rem-live-terminal');
    const compatEl = card.querySelector('#rem-compat-badge');
    const copyCriticalBtn = card.querySelector('#rem-copy-critical-btn');
    const copyAllTextBtn = card.querySelector('#opt-copy-all-text-btn');
    const copyCriticalFmt = card.querySelector('#rem-copy-critical-format');
    const copyCriticalFeedback = card.querySelector('#rem-copy-critical-feedback');
    let latestIncidents = [];
    let selectedIncidentId = null;
    let activePlan = null;

    function updateCriticalCopyCount(incidents) {
      const crit = filterCriticalIssues(incidents);
      const fallbackCrit = crit.length ? crit : filterCriticalIssues(causes);
      if (copyCriticalBtn) {
        copyCriticalBtn.textContent = `Copy Critical Issues (${fallbackCrit.length})`;
        copyCriticalBtn.disabled = fallbackCrit.length === 0;
      }
    }

    copyAllTextBtn?.addEventListener('click', async () => {
      const payload = formatAllIssuesAndRecommendationsText({
        incidents: latestIncidents,
        failureDiagnostics: diag,
        candidates,
        goal: data.goal,
        mandatoryGates: data.mandatoryGates,
        activePlan,
      });
      await copyTextToClipboard(payload);
      const count = latestIncidents.length + causes.length + (diag?.hotspots?.length || 0) + candidates.length;
      const msg = `Copied all issues & recommendations (${count} items)`;
      if (copyCriticalFeedback) copyCriticalFeedback.textContent = msg;
      appendTerm(`[clipboard] ${msg}`);
    });

    copyCriticalBtn?.addEventListener('click', async () => {
      const crit = filterCriticalIssues(latestIncidents);
      const source = crit.length ? crit : filterCriticalIssues(causes);
      const fmt = copyCriticalFmt?.value || 'text';
      const payload = formatCriticalIssues(source, fmt);
      await copyTextToClipboard(payload);
      const msg = `Copied ${source.length} critical issues (${fmt.toUpperCase()})`;
      if (copyCriticalFeedback) copyCriticalFeedback.textContent = msg;
      appendTerm(`[clipboard] ${msg}`);
    });

    card.querySelector('#diag-copy-critical-btn')?.addEventListener('click', async () => {
      const fmt = card.querySelector('#diag-copy-critical-format')?.value || 'text';
      const critCauses = filterCriticalIssues(causes);
      const payload = formatCriticalIssues(critCauses, fmt);
      await copyTextToClipboard(payload);
      appendTerm(`[clipboard] Copied ${critCauses.length} critical root causes (${fmt.toUpperCase()})`);
    });

    function appendTerm(line) {
      if (!termEl) return;
      termEl.textContent += `\n${line}`;
      termEl.scrollTop = termEl.scrollHeight;
    }

    async function loadCommandCenter() {
      try {
        const [incRes, pipeRes, compatRes] = await Promise.all([
          api('/api/v1/control-center/remediation/incidents'),
          api('/api/v1/control-center/remediation/pipeline'),
          api('/api/v1/control-center/compatibility'),
        ]);
        const incidents = Array.isArray(incRes.incidents) ? incRes.incidents : [];
        latestIncidents = incidents;
        updateCriticalCopyCount(incidents);
        if (compatEl) {
          compatEl.textContent = compatRes.compatible ? `Compatible (${compatRes.canonicalVersion})` : `Mismatch (${(compatRes.mismatches || []).length})`;
          compatEl.className = `pill ${compatRes.compatible ? 'healthy' : 'warn'}`;
        }
        if (kpiEl) {
          const c = pipeRes.counts || {};
          const totalTokens = incidents.reduce((s, i) => s + (i.historicalFailedTokens || 0), 0);
          kpiEl.innerHTML = [
            ['Open Incidents', incidents.length],
            ['Critical', incidents.filter((i) => i.severity === 'critical').length],
            ['Failed Tokens', `${Math.round(totalTokens / 1000)}K`],
            ['Executing', c.executing || 0],
            ['Verified', c.verified || 0],
            ['Rolled Back', c.rolled_back || 0],
          ].map(([lbl, val]) => `<div style="border:1px solid var(--border,#2a3140);border-radius:6px;padding:6px 8px;"><div style="font-size:11px;opacity:.75;">${escHtml(lbl)}</div><div style="font-size:16px;font-weight:700;">${escHtml(val)}</div></div>`).join('');
        }
        if (listEl) {
          listEl.innerHTML = incidents.map((inc) => `
            <div data-rem-inc="${escHtml(inc.incidentId)}" style="padding:8px;border:1px solid ${selectedIncidentId === inc.incidentId ? '#38bdf8' : 'var(--border,#2a3140)'};border-radius:6px;margin-bottom:6px;cursor:pointer;">
              <div style="display:flex;justify-content:space-between;font-size:12px;font-weight:600;">
                <span>${escHtml(inc.title)}</span>
                <span class="pill ${sevClass(inc.severity)}">${escHtml(inc.severity)}</span>
              </div>
              <div style="font-size:11px;opacity:.8;margin-top:2px;">${escHtml(inc.failureCount)} failures · ${escHtml(inc.projectId)} · ${escHtml(inc.remediationState)}</div>
            </div>
          `).join('') || '<div style="font-size:12px;opacity:.7;">No incidents detected.</div>';

          listEl.querySelectorAll('[data-rem-inc]').forEach((el) => {
            el.addEventListener('click', () => {
              selectedIncidentId = el.dataset.remInc;
              const inc = incidents.find((x) => x.incidentId === selectedIncidentId);
              if (inc && inc.remediationId) {
                api(`/api/v1/control-center/remediation/plans/${encodeURIComponent(inc.remediationId)}`).then((p) => {
                  activePlan = p;
                  renderInspector(inc, activePlan);
                }).catch(() => renderInspector(inc, null));
              } else if (inc) {
                activePlan = null;
                renderInspector(inc, null);
              }
            });
          });
        }
      } catch (err) {
        if (listEl) listEl.textContent = `Error loading remediation incidents: ${err.message}`;
      }
    }

    function renderInspector(inc, plan) {
      if (!inspEl) return;
      const op = plan && Array.isArray(plan.executableOperations) ? plan.executableOperations[0] : null;
      const cmd = op && op.commandPreviewPosix ? op.commandPreviewPosix : '';
      inspEl.innerHTML = `
        <div style="display:flex;justify-content:space-between;align-items:center;">
          <strong>${escHtml(inc.title)}</strong>
          <span class="pill">${escHtml(plan ? plan.state : inc.remediationState)}</span>
        </div>
        <div style="font-size:12px;margin:6px 0;opacity:.85;">
          Project: <strong>${escHtml(inc.projectId)}</strong> · Machine: <strong>${escHtml(inc.targetMachineId)}</strong> · Confidence: <strong>${escHtml(inc.diagnosisConfidence)}</strong>
        </div>
        ${plan ? `<div style="font-size:12px;margin:6px 0;">${escHtml(plan.humanExplanation)}</div>` : ''}
        ${cmd ? `<pre style="background:#0b0e14;color:#38bdf8;padding:8px;border-radius:4px;font-size:11px;overflow:auto;">${escHtml(cmd)}</pre>` : ''}
        <div style="display:flex;gap:6px;flex-wrap:wrap;margin-top:8px;">
          <button class="btn btn-sm" id="rem-btn-evidence" type="button">Inspect Evidence</button>
          <button class="btn btn-sm" id="rem-btn-diagnose" type="button">Diagnose</button>
          <button class="btn btn-sm btn-primary" id="rem-btn-plan" type="button">Prepare Repair</button>
          ${cmd ? `<button class="btn btn-sm" id="rem-btn-copy" type="button">Copy Command</button>` : ''}
          ${plan ? `
            <button class="btn btn-sm" id="rem-btn-preflight" type="button">Preflight</button>
            <button class="btn btn-sm btn-success" id="rem-btn-approve" type="button">Approve</button>
            <button class="btn btn-sm btn-primary" id="rem-btn-execute" type="button">Execute</button>
            <button class="btn btn-sm" id="rem-btn-verify" type="button">Verify</button>
            <button class="btn btn-sm btn-danger" id="rem-btn-rollback" type="button">Roll Back</button>
          ` : ''}
        </div>
      `;

      inspEl.querySelector('#rem-btn-evidence')?.addEventListener('click', async () => {
        const ev = await api(`/api/v1/control-center/remediation/incidents/${encodeURIComponent(inc.incidentId)}/evidence`);
        ctx.setInspector(`Evidence: ${inc.title}`, ev);
        appendTerm(`[evidence] Loaded ${ev.evidenceRuns?.length || 0} run(s) for ${inc.incidentId}`);
      });
      inspEl.querySelector('#rem-btn-diagnose')?.addEventListener('click', async () => {
        const d = await api(`/api/v1/control-center/remediation/incidents/${encodeURIComponent(inc.incidentId)}/diagnose`, { method: 'POST' });
        appendTerm(`[diagnose] ${inc.incidentId}: confidence=${d.diagnosisConfidence}`);
      });
      inspEl.querySelector('#rem-btn-plan')?.addEventListener('click', async () => {
        activePlan = await api('/api/v1/control-center/remediation/plans', { method: 'POST', body: JSON.stringify({ incidentId: inc.incidentId, projectId: inc.projectId }) });
        appendTerm(`[plan] Created ${activePlan.remediationId} (${activePlan.repairType})`);
        renderInspector(inc, activePlan);
      });
      inspEl.querySelector('#rem-btn-copy')?.addEventListener('click', async () => {
        await navigator.clipboard.writeText(cmd);
        appendTerm(`[clipboard] Copied validated command: ${cmd}`);
      });
      inspEl.querySelector('#rem-btn-preflight')?.addEventListener('click', async () => {
        activePlan = await api(`/api/v1/control-center/remediation/plans/${encodeURIComponent(activePlan.remediationId)}/preflight`, { method: 'POST' });
        appendTerm(`[preflight] ${activePlan.remediationId} -> ${activePlan.state}`);
        renderInspector(inc, activePlan);
      });
      inspEl.querySelector('#rem-btn-approve')?.addEventListener('click', async () => {
        activePlan = await api(`/api/v1/control-center/remediation/plans/${encodeURIComponent(activePlan.remediationId)}/approve`, { method: 'POST', body: JSON.stringify({ reason: 'Approved in Web Command Center' }) });
        appendTerm(`[approve] ${activePlan.remediationId} -> ${activePlan.state}`);
        renderInspector(inc, activePlan);
      });
      inspEl.querySelector('#rem-btn-execute')?.addEventListener('click', async () => {
        appendTerm(`[execute] Starting ${activePlan.remediationId}...`);
        activePlan = await api(`/api/v1/control-center/remediation/plans/${encodeURIComponent(activePlan.remediationId)}/execute`, { method: 'POST' });
        appendTerm(`[execute] ${activePlan.remediationId} -> ${activePlan.state} (exitCode=${activePlan.executionResult?.exitCode ?? 'n/a'})`);
        if (activePlan.executionResult?.stdout) appendTerm(activePlan.executionResult.stdout.slice(0, 600));
        renderInspector(inc, activePlan);
      });
      inspEl.querySelector('#rem-btn-verify')?.addEventListener('click', async () => {
        activePlan = await api(`/api/v1/control-center/remediation/plans/${encodeURIComponent(activePlan.remediationId)}/verify`, { method: 'POST' });
        appendTerm(`[verify] ${activePlan.remediationId} -> ${activePlan.state} (${activePlan.verificationResult?.summary || ''})`);
        renderInspector(inc, activePlan);
      });
      inspEl.querySelector('#rem-btn-rollback')?.addEventListener('click', async () => {
        activePlan = await api(`/api/v1/control-center/remediation/plans/${encodeURIComponent(activePlan.remediationId)}/rollback`, { method: 'POST', body: JSON.stringify({ reason: 'Rolled back in Web Command Center' }) });
        appendTerm(`[rollback] ${activePlan.remediationId} -> ${activePlan.state} (${activePlan.rollbackResult?.detail || ''})`);
        renderInspector(inc, activePlan);
      });
    }

    card.querySelector('#rem-refresh-btn')?.addEventListener('click', loadCommandCenter);
    await loadCommandCenter();
  })();

  card.querySelectorAll('[data-diag-filter]').forEach((btn) => {
    btn.addEventListener('click', () => {
      diagFilter.value = btn.dataset.diagFilter;
      card.querySelectorAll('[data-diag-filter]').forEach((b) => {
        b.classList.toggle('active', b.dataset.diagFilter === diagFilter.value);
      });
      renderDiagCards();
    });
  });

  card.querySelector('#opt-export-btn')?.addEventListener('click', () => {
    showExportModal(buildOrchestratorPrompt({ failureDiagnostics: diag, candidates, fixResults }));
  });

  card.querySelectorAll('[data-copy-guide-id]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const candidate = candidates.find((c) => c.id === btn.dataset.copyGuideId);
      if (!candidate?.fixSnippet) return;
      try {
        await navigator.clipboard.writeText(candidate.fixSnippet);
        btn.textContent = 'Copied!';
        setTimeout(() => { btn.textContent = 'Copy Fix Guide'; }, 1500);
      } catch {
        ctx.setInspector(`Fix Guide: ${candidate.title}`, { fixSnippet: candidate.fixSnippet });
      }
    });
  });

  card.querySelectorAll('[data-fix-id]').forEach((btn) => {
    btn.addEventListener('click', () => runFix(btn.dataset.fixId, btn));
  });
  card.querySelectorAll('[data-approve-id]').forEach((btn) => {
    btn.addEventListener('click', () => applyAction(btn.dataset.approveId, 'approved', btn.dataset.title, btn.dataset.action));
  });
  card.querySelectorAll('[data-reject-id]').forEach((btn) => {
    btn.addEventListener('click', () => applyAction(btn.dataset.rejectId, 'rejected'));
  });

  async function runFix(id, btn) {
    const candidate = candidates.find((c) => c.id === id);
    if (!candidate) return;
    const cell = detailCell(id);
    btn.disabled = true;
    btn.textContent = 'Running…';
    if (cell) cell.innerHTML = `<div class="terminal-output">$ ${escHtml(candidate.fixSnippet || id)}\n(starting…)</div>`;

    let job;
    try {
      job = await ctx.api('/api/v1/control-center/optimization/fix', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ id }),
      });
    } catch (err) {
      if (cell) cell.innerHTML = `<div class="terminal-output failed">Failed to start fix: ${escHtml(err?.message || err)}</div>`;
      btn.disabled = false;
      btn.textContent = '▶ Run Fix';
      return;
    }

    if (cell) cell.innerHTML = renderJobHtml(job);

    let pollErrors = 0;
    while (job.status === 'running') {
      await new Promise((r) => setTimeout(r, 1200));
      if (!container.isConnected) return;
      try {
        job = await ctx.api(`/api/v1/control-center/optimization/fix/${encodeURIComponent(job.jobId)}`);
        pollErrors = 0;
        if (cell) cell.innerHTML = renderJobHtml(job);
      } catch (err) {
        pollErrors += 1;
        if (pollErrors >= 3) {
          if (cell) cell.innerHTML = `<div class="terminal-output failed">Lost connection while polling fix status: ${escHtml(err?.message || err)}</div>`;
          btn.disabled = false;
          btn.textContent = '▶ Run Fix';
          return;
        }
      }
    }

    fixResults.push({ command: job.command, status: job.status, exitCode: job.exitCode });
    btn.disabled = false;
    btn.textContent = job.status === 'succeeded' ? '✓ Fixed — Run Again' : '▶ Run Fix';
  }

  async function applyAction(id, action, title, candidateAction) {
    const cell = detailCell(id);
    try {
      const result = await ctx.api('/api/v1/control-center/optimization/action', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ id, action, title, candidateAction }),
      });
      const candidate = candidates.find((c) => c.id === id);
      if (candidate) {
        candidate.lifecycleState = result.lifecycleState;
        candidate.workflow = result.workflow;
      }
      const badge = findByDataset('[data-status-for]', 'statusFor', id);
      if (badge) {
        badge.textContent = result.lifecycleState;
        badge.className = `pill ${lifecycleClass(result.lifecycleState)}`;
      }
      if (cell && result.workflow) {
        cell.innerHTML = renderWorkflowHtml(result.workflow);
      } else if (cell) {
        cell.innerHTML = `<div class="workflow-output">Marked ${escHtml(result.lifecycleState)}.</div>`;
      }
    } catch (err) {
      if (cell) cell.innerHTML = `<div class="terminal-output failed">Action failed: ${escHtml(err?.message || err)}</div>`;
    }
  }
}

export async function renderAnalystView(container, ctx) {
  const history = [];
  let inFlight = false;

  container.innerHTML = `
    <div class="chart-card">
      <div style="display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap;">
        <h3 style="margin:0;">Wazir AI Infrastructure Copilot</h3>
        <div style="display:flex;gap:8px;">
          <select id="analyst-mode" class="btn">
            <option value="failure">Failure</option>
            <option value="model">Model</option>
            <option value="performance">Performance</option>
            <option value="infrastructure">Infrastructure</option>
            <option value="cost">Cost</option>
            <option value="context">Context</option>
            <option value="orchestration">Orchestration</option>
            <option value="quality">Quality</option>
            <option value="executive">Executive</option>
          </select>
          <button id="analyst-export-btn" class="btn" type="button" disabled>Export Prompt for Orchestrator</button>
        </div>
      </div>
      <div style="display:flex;gap:8px;margin-top:10px;">
        <input type="text" id="analyst-question" style="flex:1;padding:8px;" placeholder="Ask about failures, models, tok/s, or fixes...">
        <button id="analyst-ask-btn" class="btn btn-primary" type="button">Analyze</button>
      </div>
      <div id="analyst-response" style="margin-top:12px;"></div>
    </div>
  `;

  const askBtn = container.querySelector('#analyst-ask-btn');
  const input = container.querySelector('#analyst-question');
  const responseDiv = container.querySelector('#analyst-response');
  const exportBtn = container.querySelector('#analyst-export-btn');

  const runAsk = async () => {
    if (inFlight) return;
    inFlight = true;
    const mode = container.querySelector('#analyst-mode').value;
    const question = input.value.trim() || `Analyze ${mode} and recommend fixes`;

    askBtn.disabled = true;
    askBtn.textContent = 'Analyzing…';
    responseDiv.innerHTML = `<p style="color:var(--text-secondary);">Analyzing ${escHtml(mode)}…</p>`;

    try {
      const data = await ctx.api('/api/v1/control-center/analyst/ask', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ question, mode }),
      });
      history.push({ mode, question, summary: data.summary, remediationSteps: data.remediationSteps || [] });
      exportBtn.disabled = false;
      const chartHtml = data.chartSpec?.items?.length
        ? `<div style="margin-top:10px;">${renderBarChart(data.chartSpec.items, { width: 520 })}</div>`
        : '';
      responseDiv.innerHTML = `
        <p><strong>${escHtml(data.summary)}</strong></p>
        ${data.recommendedAction ? `<p style="color:var(--accent-cyan);font-size:12px;">${escHtml(data.recommendedAction)}</p>` : ''}
        ${chartHtml}
        ${(data.remediationSteps || []).length ? `<ul>${data.remediationSteps.map((s) => `<li>${escHtml(s)}</li>`).join('')}</ul>` : ''}
        ${(data.claims || []).length ? `<ul style="color:var(--text-secondary);font-size:12px;">${data.claims.map((c) => `<li>${escHtml(c.text)} (${escHtml(c.evidenceCount)})</li>`).join('')}</ul>` : ''}
      `;
    } catch (err) {
      responseDiv.innerHTML = `<p style="color:var(--accent-red);">Analysis failed: ${escHtml(err?.message || err)}</p>`;
    } finally {
      inFlight = false;
      askBtn.disabled = false;
      askBtn.textContent = 'Analyze';
    }
  };

  askBtn.addEventListener('click', runAsk);
  input.addEventListener('keydown', (e) => { if (e.key === 'Enter') runAsk(); });
  exportBtn.addEventListener('click', () => {
    showExportModal(buildOrchestratorPrompt({ analystHistory: history }));
  });
}

export async function renderReportsView(container, ctx) {
  container.innerHTML = `
    <div class="chart-card">
      <div style="display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap;">
        <h3 style="margin:0;">Reports</h3>
        <div style="display:flex;gap:8px;align-items:center;">
          <select id="report-type" class="btn btn-sm">
            <option value="fleet_health">Fleet Health</option>
            <option value="execution_summary">Execution Summary</option>
          </select>
          <select id="report-format" class="btn btn-sm">
            <option value="markdown">Markdown</option>
            <option value="json">JSON</option>
            <option value="csv">CSV</option>
            <option value="html">HTML</option>
          </select>
          <button id="report-generate-btn" class="btn btn-primary btn-sm" type="button">Generate Report</button>
        </div>
      </div>
      <div id="report-output" style="margin-top:12px;color:var(--text-secondary);font-size:12px;">
        Select a report type and format, then click Generate Report.
      </div>
    </div>
  `;

  const btn = container.querySelector('#report-generate-btn');
  const out = container.querySelector('#report-output');

  btn?.addEventListener('click', async () => {
    const reportType = container.querySelector('#report-type').value;
    const format = container.querySelector('#report-format').value;
    btn.disabled = true;
    btn.textContent = 'Generating…';
    try {
      const report = await ctx.api('/api/v1/control-center/reports/generate', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ reportType, format }),
      });
      out.innerHTML = `
        <div style="margin-bottom:8px;"><strong>${escHtml(report.title)}</strong> (${escHtml(report.generatedAt)})</div>
        <pre class="terminal-output" style="max-height:420px;">${escHtml(report.content)}</pre>
      `;
    } catch (err) {
      out.innerHTML = `<p style="color:var(--accent-red);">Failed to generate report: ${escHtml(err?.message || err)}</p>`;
    } finally {
      btn.disabled = false;
      btn.textContent = 'Generate Report';
    }
  });
}

export async function renderSetupView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><h2>Setup &amp; Local AI Providers</h2><p>Loading saved setup...</p></div>`;

  let data;
  try {
    data = await ctx.api('/api/v1/control-center/setup');
  } catch (err) {
    container.innerHTML = `<div class="chart-card"><p style="color:var(--accent-red);">Failed to load setup: ${escHtml(err?.message || err)}</p></div>`;
    return;
  }

  let profile = data.profile;
  const draw = (statusMsg = '', isError = false) => {
    const providers = profile?.providers || [];
    const nodes = profile?.fleetNodes || [];
    container.innerHTML = `
      <div class="chart-card">
        <div style="display:flex;justify-content:space-between;align-items:center;gap:12px;flex-wrap:wrap;">
          <div>
            <h2 style="margin:0;">Setup &amp; Local AI Providers</h2>
            <p style="margin:4px 0 0;color:var(--text-secondary);">Saved at <code>${escHtml(data.path)}</code></p>
          </div>
          <div style="display:flex;gap:8px;">
            <button id="cc-setup-extract" class="btn" type="button">Scan Local AI Tools</button>
            <button id="cc-setup-verify" class="btn" type="button">Verify All</button>
            <button id="cc-setup-save" class="btn btn-primary" type="button">Save Setup</button>
          </div>
        </div>
        <div id="cc-setup-msg" style="margin-top:8px;color:${isError ? 'var(--accent-red)' : 'var(--accent-cyan)'};">${escHtml(statusMsg)}</div>
      </div>
      <div style="display:grid;grid-template-columns:repeat(auto-fill,minmax(260px,1fr));gap:12px;margin-top:12px;">
        ${providers.map((p) => `
          <div class="chart-card">
            <div style="display:flex;justify-content:space-between;align-items:center;">
              <strong>${escHtml(p.name)}</strong>
              <span class="pill">${escHtml(p.verificationStatus)}</span>
            </div>
            <div style="font-size:12px;color:var(--text-secondary);margin-top:6px;">
              ${p.authConfigured ? 'Auth Configured · ' : ''}${escHtml((p.detectedModels || []).slice(0, 3).join(', ') || 'No models')}
            </div>
          </div>
        `).join('')}
      </div>
      <div class="chart-card" style="margin-top:12px;">
        <h3 style="margin-top:0;">Fleet Nodes (${nodes.length})</h3>
        <div class="table-grid">
          ${nodes.map((n) => `<div><strong>${escHtml(n.name)}</strong> (${escHtml(n.runtime)}) — ${escHtml(n.endpointUrl)} · <span class="pill">${escHtml(n.verificationStatus)}</span></div>`).join('')}
        </div>
      </div>
    `;
    container.querySelector('#cc-setup-extract')?.addEventListener('click', async () => {
      try {
        const res = await ctx.api('/api/v1/control-center/setup/extract', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: '{}',
        });
        profile = res.profile;
        draw('Scanned local AI tools.');
      } catch (err) {
        draw(`Scan failed: ${err?.message || err}`, true);
      }
    });
    container.querySelector('#cc-setup-verify')?.addEventListener('click', async () => {
      try {
        const res = await ctx.api('/api/v1/control-center/setup/verify', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ profile }),
        });
        profile = res.profile;
        draw('Verification completed.');
      } catch (err) {
        draw(`Verify failed: ${err?.message || err}`, true);
      }
    });
    container.querySelector('#cc-setup-save')?.addEventListener('click', async () => {
      try {
        const res = await ctx.api('/api/v1/control-center/setup/save', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ profile }),
        });
        profile = res.profile;
        draw(`Saved to ${res.path}`);
      } catch (err) {
        draw(`Save failed: ${err?.message || err}`, true);
      }
    });
  };
  draw();
}
