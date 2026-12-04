import { renderBarChart } from '/control-center/viz-charts.js';
import { buildOrchestratorPrompt, showExportModal } from '/control-center/orchestrator-export.js';

function escHtml(value) {
  return String(value ?? '').replace(/[&<>"']/g, (ch) => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
  }[ch]));
}

export async function renderFleetView(container, ctx) {
  const response = await fetch('/api/v1/control-center/fleet');
  const data = await response.json();
  
  const card = document.createElement('div');
  card.className = 'card';
  card.innerHTML = `
    <div class="card-header">
      <h3>Fleet Overview</h3>
      <button onclick="discoverFleet()">Discover</button>
    </div>
    <div class="card-body">
      <table>
        <thead>
          <tr><th>Name</th><th>Status</th><th>Version</th></tr>
        </thead>
        <tbody>
          ${data.map(item => `
            <tr onclick="ctx.setInspector(${JSON.stringify(item)})">
              <td>${item.name}</td>
              <td>${item.status}</td>
              <td>${item.version}</td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    </div>
  `;
  
  container.appendChild(card);
  
  async function discoverFleet() {
    await fetch('/fleet/discover', { method: 'POST' });
    renderFleetView(container, ctx);
  }
}

export async function renderModelsView(container, ctx) {
  const cat = await ctx.api('/api/v1/control-center/intelligence/model-catalog');
  const s = cat.summary || {};
  const fmtTok = (n) => {
    if (!n) return '0';
    if (n >= 1_000_000) return `${(n / 1_000_000).toFixed(2)}M`;
    if (n >= 1_000) return `${(n / 1_000).toFixed(1)}K`;
    return `${n}`;
  };
  const taskTypes = cat.taskTypes || [];
  const matrix = cat.matrix || [];
  const cellMap = new Map(matrix.map(c => [`${c.model}::${c.taskType}`, c]));
  const models = (cat.models || []).filter(m => !m.isNonLlmRunner);
  const matrixModels = Array.from(new Set(matrix.map(c => c.model)));

  const wrap = document.createElement('div');
  wrap.innerHTML = `
    <div class="kpi-strip">
      <div class="kpi-card"><div>Input Tokens</div><strong>${fmtTok(s.totalInputTokens)}</strong></div>
      <div class="kpi-card"><div>Output Tokens</div><strong>${fmtTok(s.totalOutputTokens)}</strong></div>
      <div class="kpi-card"><div>Avg Throughput</div><strong>${s.avgOutputTps != null ? `${s.avgOutputTps.toFixed(1)} tok/s` : 'n/a'}</strong></div>
      <div class="kpi-card"><div>Peak Throughput</div><strong>${s.peakOutputTps != null ? `${s.peakOutputTps.toFixed(1)} tok/s` : 'n/a'}</strong></div>
      <div class="kpi-card"><div>Wasted (Failed)</div><strong>${fmtTok(s.wastedTokens)}</strong></div>
    </div>
    <div class="chart-card" style="margin-top:12px;overflow:auto;">
      <h3 style="margin-top:0;">Model × Task Type Performance Matrix</h3>
      <table style="width:100%;border-collapse:collapse;font-size:12px;">
        <thead>
          <tr>
            <th style="text-align:left;padding:6px;">Model</th>
            ${taskTypes.map(t => `<th style="padding:6px;">${t}</th>`).join('')}
          </tr>
        </thead>
        <tbody>
          ${matrixModels.map(m => `
            <tr>
              <td style="padding:6px;font-weight:600;">${m}</td>
              ${taskTypes.map(t => {
                const c = cellMap.get(`${m}::${t}`);
                if (!c) return '<td style="text-align:center;opacity:0.35;">—</td>';
                const pct = c.successRate != null ? `${Math.round(c.successRate * 100)}%` : 'n/a';
                const tps = c.avgOutputTps != null ? ` · ${c.avgOutputTps.toFixed(1)} t/s` : '';
                return `<td style="text-align:center;padding:6px;border:1px solid rgba(148,163,184,0.2);">${pct} (${c.attempts})${tps}</td>`;
              }).join('')}
            </tr>
          `).join('')}
        </tbody>
      </table>
    </div>
    ${cat.failureDiagnostics && cat.failureDiagnostics.totalFailed > 0 ? `
      <div class="chart-card" style="margin-top:12px;">
        <h3 style="margin-top:0;color:var(--accent-orange);">Top Failure Drivers &amp; Fixes (${cat.failureDiagnostics.totalFailed}/${cat.failureDiagnostics.totalRuns} failed)</h3>
        <div style="display:grid;grid-template-columns:repeat(auto-fill,minmax(260px,1fr));gap:10px;">
          ${(cat.failureDiagnostics.rootCauses || []).slice(0, 3).map(rc => `
            <div style="padding:10px;border:1px solid rgba(148,163,184,0.2);border-radius:8px;">
              <strong>${rc.title}</strong> (${rc.failureCount} · ${fmtTok(rc.wastedTokens)} wasted)
              <div style="font-size:12px;color:var(--accent-cyan);margin-top:4px;">Fix: ${(rc.recommendedFixes || [])[0] || ''}</div>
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
          ${models.slice(0, 30).map(m => `
            <tr>
              <td>${m.canonicalName}</td>
              <td>${m.family}</td>
              <td>${m.attempts}</td>
              <td>${m.successRate != null ? `${Math.round(m.successRate * 100)}%` : '-'}</td>
              <td>${fmtTok(m.inputTokens)} / ${fmtTok(m.outputTokens)}</td>
              <td>${m.avgOutputTps != null ? m.avgOutputTps.toFixed(1) : 'n/a'}</td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    </div>
  `;
  container.appendChild(wrap);
}

export async function renderEndpointsView(container, ctx) {
  const response = await fetch('/api/v1/control-center/endpoints');
  const data = await response.json();
  
  const card = document.createElement('div');
  card.className = 'card';
  card.innerHTML = `
    <div class="card-header">
      <h3>Endpoints</h3>
    </div>
    <div class="card-body">
      <table>
        <thead>
          <tr><th>Name</th><th>Status</th><th>Actions</th></tr>
        </thead>
        <tbody>
          ${data.map(item => `
            <tr onclick="ctx.setInspector(${JSON.stringify(item)})">
              <td>${item.name}</td>
              <td>${item.status}</td>
              <td><button onclick="testEndpoint('${item.id}')">Test</button></td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    </div>
  `;
  
  container.appendChild(card);
  
  async function testEndpoint(id) {
    await fetch(`/endpoints/${id}/test`, { method: 'POST' });
    renderEndpointsView(container, ctx);
  }
}

export async function renderContextView(container, ctx) {
  const response = await fetch('/api/v1/control-center/intelligence/accounting');
  const data = await response.json();
  
  const card = document.createElement('div');
  card.className = 'card';
  card.innerHTML = `
    <div class="card-header">
      <h3>Context</h3>
    </div>
    <div class="card-body">
      <table>
        <thead>
          <tr><th>Key</th><th>Value</th></tr>
        </thead>
        <tbody>
          ${Object.entries(data).map(([key, value]) => `
            <tr onclick="ctx.setInspector({key: '${key}', value: ${JSON.stringify(value)}})">
              <td>${key}</td>
              <td>${value}</td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    </div>
  `;
  
  container.appendChild(card);
}

export async function renderAdaptersView(container, ctx) {
  const response = await fetch('/api/v1/control-center/adapters');
  const data = await response.json();
  
  const card = document.createElement('div');
  card.className = 'card';
  card.innerHTML = `
    <div class="card-header">
      <h3>Adapters</h3>
    </div>
    <div class="card-body">
      <table>
        <thead>
          <tr><th>Name</th><th>Type</th><th>Status</th></tr>
        </thead>
        <tbody>
          ${data.map(item => `
            <tr onclick="ctx.setInspector(${JSON.stringify(item)})">
              <td>${item.name}</td>
              <td>${item.type}</td>
              <td>${item.status}</td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    </div>
  `;
  
  container.appendChild(card);
}

export async function renderAnalyticsView(container, ctx) {
  const response = await fetch('/api/v1/control-center/analytics/history');
  const data = await response.json();
  
  const card = document.createElement('div');
  card.className = 'card';
  card.innerHTML = `
    <div class="card-header">
      <h3>Analytics</h3>
    </div>
    <div class="card-body">
      <div id="analytics-chart"></div>
    </div>
  `;
  
  container.appendChild(card);
  
  if (data.chartSpec) {
    renderBarChart(document.getElementById('analytics-chart'), data.chartSpec);
  }
}

export async function renderOptimizationView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><p>Loading Optimization Lab…</p></div>`;

  let data;
  try {
    data = await ctx.api('/api/v1/control-center/optimization/analyze', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ goal: 'reliability' })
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

  function draw() {
    const shownCauses = diagFilter.value === 'critical' ? causes.filter(rc => rc.severity === 'critical') : causes;
    card.innerHTML = `
      <div class="chart-card" style="margin-bottom:12px;display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap;">
        <div>
          <h2 style="margin:0;">Optimization Lab</h2>
          <p style="margin:4px 0 0;color:var(--text-secondary);font-size:12px;">Goal: ${escHtml(data.goal)} · Gates: ${(data.mandatoryGates || []).join(', ')}</p>
        </div>
        <button class="btn btn-primary" id="opt-export-btn">Export Prompt for Orchestrator</button>
      </div>
      ${diag ? `
      <div class="chart-card" style="margin-bottom:12px;">
        <div style="display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:8px;">
          <h3 style="margin:0;color:var(--accent-orange);">High Failure Rate Root-Cause Diagnosis (${Math.round((diag.overallFailureRate || 0) * 100)}% fail · ${diag.totalFailed}/${diag.totalRuns})</h3>
          <div style="display:flex;gap:6px;">
            <button class="btn btn-sm pill ${diagFilter.value === 'all' ? 'active' : ''}" data-diag-filter="all" type="button">All Issues</button>
            <button class="btn btn-sm pill ${diagFilter.value === 'critical' ? 'active' : ''}" data-diag-filter="critical" type="button">Critical Only</button>
          </div>
        </div>
        <div style="display:grid;grid-template-columns:repeat(auto-fill,minmax(280px,1fr));gap:10px;margin-top:10px;">
          ${shownCauses.slice(0, 6).map(rc => `
            <div style="padding:10px;border:1px solid rgba(148,163,184,0.2);border-radius:8px;">
              <div style="display:flex;justify-content:space-between;gap:6px;">
                <strong>${escHtml(rc.title)}</strong>
                <span class="pill ${sevClass(rc.severity)}" style="font-size:11px;">${escHtml(rc.severity)}</span>
              </div>
              <div style="font-size:12px;color:var(--text-secondary);margin:4px 0;">${escHtml(rc.failureCount)} failures · ${escHtml(rc.whyItHappens)}</div>
              <ul style="font-size:12px;margin:4px 0 0 16px;padding:0;">
                ${(rc.recommendedFixes || []).map(f => `<li>${escHtml(f)}</li>`).join('')}
              </ul>
            </div>
          `).join('')}
        </div>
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
            ${candidates.map(c => `
              <tr>
                <td>${escHtml(c.title)}</td>
                <td>${escHtml(c.baselineMetric)}</td>
                <td>${escHtml(c.candidateAction)}</td>
                <td><span class="pill ${sevClass(c.severity)}">${escHtml(c.severity || 'n/a')}</span></td>
                <td><span class="pill ${lifecycleClass(c.lifecycleState)}" data-status-for="${escHtml(c.id)}">${escHtml(c.lifecycleState)}</span></td>
                <td style="display:flex;gap:6px;flex-wrap:wrap;">
                  ${c.fixSnippet && c.severity === 'critical' ? `<button class="btn btn-sm" data-fix-id="${escHtml(c.id)}" type="button">▶ Run Fix</button>` : ''}
                  <button class="btn btn-sm btn-success" data-approve-id="${escHtml(c.id)}" data-title="${escHtml(c.title)}" data-action="${escHtml(c.candidateAction)}" type="button">✓ Approve</button>
                  <button class="btn btn-sm btn-danger" data-reject-id="${escHtml(c.id)}" type="button">✗ Reject</button>
                </td>
              </tr>
              <tr data-detail-row-for="${escHtml(c.id)}"><td colspan="6"></td></tr>
            `).join('')}
          </tbody>
        </table>
      </div>
    `;

    card.querySelectorAll('[data-diag-filter]').forEach(btn => {
      btn.addEventListener('click', () => { diagFilter.value = btn.dataset.diagFilter; draw(); });
    });

    card.querySelector('#opt-export-btn')?.addEventListener('click', () => {
      showExportModal(buildOrchestratorPrompt({ failureDiagnostics: diag, candidates, fixResults }));
    });

    card.querySelectorAll('[data-fix-id]').forEach(btn => {
      btn.addEventListener('click', () => runFix(btn.dataset.fixId, btn));
    });
    card.querySelectorAll('[data-approve-id]').forEach(btn => {
      btn.addEventListener('click', () => applyAction(btn.dataset.approveId, 'approved', btn.dataset.title, btn.dataset.action));
    });
    card.querySelectorAll('[data-reject-id]').forEach(btn => {
      btn.addEventListener('click', () => applyAction(btn.dataset.rejectId, 'rejected'));
    });
  }

  function detailCell(id) {
    const row = card.querySelector(`[data-detail-row-for="${id}"]`);
    return row ? row.querySelector('td') : null;
  }

  async function runFix(id, btn) {
    const candidate = candidates.find(c => c.id === id);
    if (!candidate?.fixSnippet) return;
    const cell = detailCell(id);
    btn.disabled = true;
    btn.textContent = 'Running…';
    if (cell) cell.innerHTML = `<div class="terminal-output">$ ${escHtml(candidate.fixSnippet)}\n(starting…)</div>`;

    let job;
    try {
      job = await ctx.api('/api/v1/control-center/optimization/fix', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ id, command: candidate.fixSnippet }),
      });
    } catch (err) {
      if (cell) cell.innerHTML = `<div class="terminal-output failed">Failed to start fix: ${escHtml(err?.message || err)}</div>`;
      btn.disabled = false;
      btn.textContent = '▶ Run Fix';
      return;
    }

    const renderJob = (j) => {
      if (!cell) return;
      const failed = j.status === 'failed';
      const body = j.note
        ? j.note
        : `${j.stdout || ''}${j.stderr ? `\n${j.stderr}` : ''}` || '(no output)';
      cell.innerHTML = `<div class="terminal-output ${failed ? 'failed' : ''}">$ ${escHtml(j.command)}\nstatus: ${escHtml(j.status)}${j.exitCode != null ? ` (exit ${j.exitCode})` : ''}\n\n${escHtml(body)}</div>`;
    };
    renderJob(job);

    while (job.status === 'running') {
      await new Promise(r => setTimeout(r, 1200));
      try {
        job = await ctx.api(`/api/v1/control-center/optimization/fix/${job.jobId}`);
      } catch {
        break;
      }
      renderJob(job);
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
      const candidate = candidates.find(c => c.id === id);
      if (candidate) candidate.lifecycleState = result.lifecycleState;
      const badge = card.querySelector(`[data-status-for="${id}"]`);
      if (badge) {
        badge.textContent = result.lifecycleState;
        badge.className = `pill ${lifecycleClass(result.lifecycleState)}`;
      }
      if (cell && result.workflow) {
        cell.innerHTML = `
          <div class="workflow-output">
            <strong>Workflow generated:</strong> ${escHtml(result.workflow.pattern)} via ${escHtml(result.workflow.orchestrator)}<br>
            ${escHtml(result.workflow.rationale)}<br>
            Steps: ${(result.workflow.nodes || []).map(n => escHtml(n.label)).join(' → ')}
          </div>`;
      } else if (cell) {
        cell.innerHTML = `<div class="workflow-output">Marked ${escHtml(result.lifecycleState)}.</div>`;
      }
    } catch (err) {
      if (cell) cell.innerHTML = `<div class="terminal-output failed">Action failed: ${escHtml(err?.message || err)}</div>`;
    }
  }

  draw();
}

export async function renderAnalystView(container, ctx) {
  const history = [];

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
          </select>
          <button id="analyst-export-btn" class="btn" disabled>Export Prompt for Orchestrator</button>
        </div>
      </div>
      <div style="display:flex;gap:8px;margin-top:10px;">
        <input type="text" id="analyst-question" style="flex:1;padding:8px;" placeholder="Ask about failures, models, tok/s, or fixes...">
        <button id="analyst-ask-btn" class="btn btn-primary">Analyze</button>
      </div>
      <div id="analyst-response" style="margin-top:12px;"></div>
    </div>
  `;

  const askBtn = container.querySelector('#analyst-ask-btn');
  const input = container.querySelector('#analyst-question');
  const responseDiv = container.querySelector('#analyst-response');
  const exportBtn = container.querySelector('#analyst-export-btn');

  const runAsk = async () => {
    const mode = container.querySelector('#analyst-mode').value;
    const question = input.value.trim() || `Analyze ${mode} and recommend fixes`;

    askBtn.disabled = true;
    askBtn.textContent = 'Analyzing…';
    responseDiv.innerHTML = `<p style="color:var(--text-secondary);">Analyzing ${escHtml(mode)}…</p>`;

    try {
      const data = await ctx.api('/api/v1/control-center/analyst/ask', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ question, mode })
      });
      history.push({ mode, question, summary: data.summary, remediationSteps: data.remediationSteps || [] });
      exportBtn.disabled = false;
      responseDiv.innerHTML = `
        <p><strong>${escHtml(data.summary)}</strong></p>
        ${data.recommendedAction ? `<p style="color:var(--accent-cyan);font-size:12px;">${escHtml(data.recommendedAction)}</p>` : ''}
        ${(data.remediationSteps || []).length ? `<ul>${data.remediationSteps.map(s => `<li>${escHtml(s)}</li>`).join('')}</ul>` : ''}
        ${(data.claims || []).length ? `<ul style="color:var(--text-secondary);font-size:12px;">${data.claims.map(c => `<li>${escHtml(c.text)} (${c.evidenceCount})</li>`).join('')}</ul>` : ''}
      `;
    } catch (err) {
      responseDiv.innerHTML = `<p style="color:var(--accent-red);">Analysis failed: ${escHtml(err?.message || err)}</p>`;
    } finally {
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
  const card = document.createElement('div');
  card.className = 'card';
  card.innerHTML = `
    <div class="card-header">
      <h3>Reports</h3>
      <button onclick="generateReport()">Generate Report</button>
    </div>
    <div class="card-body">
      <p>Reports will be generated and displayed here.</p>
    </div>
  `;
  
  container.appendChild(card);
  
  async function generateReport() {
    await fetch('/api/v1/control-center/reports/generate', { method: 'POST' });
    renderReportsView(container, ctx);
  }
}

export async function renderSetupView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><h2>Setup &amp; Local AI Providers</h2><p>Loading saved setup...</p></div>`;
  const data = await ctx.api('/api/v1/control-center/setup');
  let profile = data.profile;
  const draw = () => {
    const providers = profile?.providers || [];
    const nodes = profile?.fleetNodes || [];
    container.innerHTML = `
      <div class="chart-card">
        <div style="display:flex;justify-content:space-between;align-items:center;gap:12px;flex-wrap:wrap;">
          <div>
            <h2 style="margin:0;">Setup &amp; Local AI Providers</h2>
            <p style="margin:4px 0 0;color:var(--text-secondary);">Saved at <code>${data.path}</code></p>
          </div>
          <div style="display:flex;gap:8px;">
            <button id="cc-setup-extract" class="btn">Scan Local AI Tools</button>
            <button id="cc-setup-verify" class="btn">Verify All</button>
            <button id="cc-setup-save" class="btn btn-primary">Save Setup</button>
          </div>
        </div>
        <div id="cc-setup-msg" style="margin-top:8px;color:var(--accent-cyan);"></div>
      </div>
      <div style="display:grid;grid-template-columns:repeat(auto-fill,minmax(260px,1fr));gap:12px;margin-top:12px;">
        ${providers.map(p => `
          <div class="chart-card">
            <div style="display:flex;justify-content:space-between;align-items:center;">
              <strong>${p.name}</strong>
              <span class="pill">${p.verificationStatus}</span>
            </div>
            <div style="font-size:12px;color:var(--text-secondary);margin-top:6px;">
              ${p.authConfigured ? 'Auth Configured · ' : ''}${(p.detectedModels || []).slice(0, 3).join(', ') || 'No models'}
            </div>
          </div>
        `).join('')}
      </div>
      <div class="chart-card" style="margin-top:12px;">
        <h3 style="margin-top:0;">Fleet Nodes (${nodes.length})</h3>
        <div class="table-grid">
          ${nodes.map(n => `<div><strong>${n.name}</strong> (${n.runtime}) — ${n.endpointUrl} · <span class="pill">${n.verificationStatus}</span></div>`).join('')}
        </div>
      </div>
    `;
    container.querySelector('#cc-setup-extract')?.addEventListener('click', async () => {
      const res = await ctx.api('/api/v1/control-center/setup/extract', { method: 'POST', body: '{}' });
      profile = res.profile;
      draw();
    });
    container.querySelector('#cc-setup-verify')?.addEventListener('click', async () => {
      const res = await ctx.api('/api/v1/control-center/setup/verify', { method: 'POST', body: JSON.stringify({ profile }) });
      profile = res.profile;
      draw();
    });
    container.querySelector('#cc-setup-save')?.addEventListener('click', async () => {
      const res = await ctx.api('/api/v1/control-center/setup/save', { method: 'POST', body: JSON.stringify({ profile }) });
      profile = res.profile;
      draw();
      const msg = container.querySelector('#cc-setup-msg');
      if (msg) msg.textContent = `Saved to ${res.path}`;
    });
  };
  draw();
}
