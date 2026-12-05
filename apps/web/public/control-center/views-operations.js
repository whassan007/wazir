import { renderStageTimeline } from '/control-center/viz-charts.js';

function escHtml(value) {
  return String(value ?? '').replace(/[&<>"']/g, (ch) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  }[ch]));
}

export async function renderOperationsView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><p>Loading Operations…</p></div>`;

  let data;
  try {
    data = await ctx.api('/api/v1/control-center/runs');
  } catch (err) {
    container.innerHTML = `<div class="chart-card"><p style="color:var(--accent-red);">Failed to load Operations: ${escHtml(err?.message || err)}</p></div>`;
    return;
  }

  const runs = data?.runs || [];
  container.innerHTML = `
    <div class="chart-card operations-view">
      <h2 style="margin-top:0;">Operations (${runs.length})</h2>
      <table class="runs-table" style="width:100%;border-collapse:collapse;font-size:12px;">
        <thead>
          <tr>
            <th style="text-align:left;">Status</th>
            <th style="text-align:left;">Machine</th>
            <th style="text-align:left;">Model</th>
            <th>Tokens</th>
            <th>Duration</th>
          </tr>
        </thead>
        <tbody>
          ${runs.map((run) => {
            const tokens = (run.input_tokens || 0) + (run.output_tokens || 0);
            return `
              <tr data-run-id="${escHtml(run.id)}" style="cursor:pointer;">
                <td><span class="pill">${escHtml(run.status)}</span></td>
                <td>${escHtml(run.machine_id || 'unknown')}</td>
                <td>${escHtml(run.model_id || 'unknown')}</td>
                <td style="text-align:center;">${escHtml(tokens)}</td>
                <td style="text-align:center;">${run.duration_ms != null ? `${escHtml(run.duration_ms)}ms` : 'n/a'}</td>
              </tr>
            `;
          }).join('')}
        </tbody>
      </table>
    </div>
  `;

  container.querySelectorAll('tr[data-run-id]').forEach((row) => {
    row.addEventListener('click', () => {
      const id = row.dataset.runId;
      if (ctx.navigate) ctx.navigate('replay', { runId: id });
    });
  });
}

export async function renderRunsReplayView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><p>Loading Run Replay…</p></div>`;

  let runId = ctx.params?.runId;
  let availableRuns = [];
  try {
    const runsResp = await ctx.api('/api/v1/control-center/runs?limit=50');
    availableRuns = runsResp?.runs || [];
    if (!runId && availableRuns.length > 0) {
      runId = availableRuns[0].id;
    }
  } catch (err) {
    container.innerHTML = `<div class="chart-card"><p style="color:var(--accent-red);">Failed to load runs: ${escHtml(err?.message || err)}</p></div>`;
    return;
  }

  if (!runId) {
    container.innerHTML = `<div class="chart-card"><h2>Run Replay</h2><p style="color:var(--text-secondary);">No recorded runs available to replay.</p></div>`;
    return;
  }

  let replay;
  try {
    replay = await ctx.api(`/api/v1/control-center/runs/${encodeURIComponent(runId)}/replay`);
  } catch (err) {
    container.innerHTML = `<div class="chart-card"><p style="color:var(--accent-red);">Failed to load replay for ${escHtml(runId)}: ${escHtml(err?.message || err)}</p></div>`;
    return;
  }

  const stageItems = (replay.stages || []).map((s) => {
    const started = s.started_at ? Date.parse(s.started_at) : 0;
    const finished = s.finished_at ? Date.parse(s.finished_at) : started;
    return {
      name: s.label || s.id,
      durationMs: Math.max(0, finished - started),
      color: s.status === 'failed' ? '#ef4444' : s.status === 'completed' ? '#22c55e' : '#38bdf8',
    };
  });

  container.innerHTML = `
    <div class="chart-card replay-view">
      <div style="display:flex;justify-content:space-between;align-items:center;gap:12px;flex-wrap:wrap;">
        <h2 style="margin:0;">Run Replay: ${escHtml(runId)}</h2>
        <select id="replay-run-select" class="btn btn-sm">
          ${availableRuns.map((r) => `<option value="${escHtml(r.id)}" ${r.id === runId ? 'selected' : ''}>${escHtml(r.id)} (${escHtml(r.status)})</option>`).join('')}
        </select>
      </div>
      <div style="margin-top:12px;">${renderStageTimeline(stageItems, replay.totalDurationMs || 0)}</div>
      <h3>Events (${(replay.events || []).length})</h3>
      <ul class="events-list">
        ${(replay.events || []).map((event) => `
          <li><strong>${escHtml(event.event_type)}</strong>: <code>${escHtml(event.payload_json)}</code></li>
        `).join('')}
      </ul>
    </div>
  `;

  container.querySelector('#replay-run-select')?.addEventListener('change', (e) => {
    if (ctx.navigate) ctx.navigate('replay', { runId: e.target.value });
  });
}

export async function renderAgentGraphView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><p>Loading Agent Graph…</p></div>`;

  let graphData;
  try {
    graphData = await ctx.api('/api/v1/control-center/intelligence/agent-graph');
  } catch (err) {
    container.innerHTML = `<div class="chart-card"><p style="color:var(--accent-red);">Failed to load Agent Graph: ${escHtml(err?.message || err)}</p></div>`;
    return;
  }

  const nodes = graphData?.nodes || [];
  const edges = graphData?.edges || [];

  const columns = { agent: 120, machine: 400, model: 680 };
  const byKind = { agent: [], machine: [], model: [] };
  nodes.forEach((n) => {
    const bucket = byKind[n.kind] || byKind.agent;
    bucket.push(n);
  });

  const coords = new Map();
  Object.entries(byKind).forEach(([kind, list]) => {
    const x = columns[kind] ?? 400;
    const step = 420 / Math.max(1, list.length + 1);
    list.forEach((n, idx) => {
      coords.set(n.id, { x, y: (idx + 1) * step });
    });
  });

  container.innerHTML = `
    <div class="chart-card agent-graph-view">
      <h2 style="margin-top:0;">Agent Graph (${nodes.length} nodes · ${edges.length} edges)</h2>
      <svg viewBox="0 0 820 440" style="width:100%;height:360px;background:var(--bg-canvas);border-radius:8px;">
        ${edges.map((edge) => {
          const s = coords.get(edge.source);
          const t = coords.get(edge.target);
          if (!s || !t) return '';
          return `<line x1="${s.x}" y1="${s.y}" x2="${t.x}" y2="${t.y}" stroke="#64748b" stroke-width="1.5" />`;
        }).join('')}
        ${nodes.map((node) => {
          const p = coords.get(node.id) || { x: 400, y: 200 };
          const color = node.kind === 'agent' ? '#38bdf8' : node.kind === 'machine' ? '#22c55e' : '#a855f7';
          return `
            <circle cx="${p.x}" cy="${p.y}" r="12" fill="${color}" />
            <text x="${p.x}" y="${p.y - 18}" text-anchor="middle" fill="#cbd5e1" font-size="11">${escHtml(node.label || node.id)}</text>
          `;
        }).join('')}
      </svg>
      <table class="summary-table" style="width:100%;margin-top:12px;border-collapse:collapse;font-size:12px;">
        <thead>
          <tr>
            <th style="text-align:left;">Node</th>
            <th style="text-align:left;">Kind</th>
            <th style="text-align:left;">Runs</th>
            <th style="text-align:left;">Status</th>
          </tr>
        </thead>
        <tbody>
          ${nodes.map((node) => `
            <tr>
              <td>${escHtml(node.label || node.id)}</td>
              <td>${escHtml(node.kind)}</td>
              <td>${escHtml(node.runs ?? 0)}</td>
              <td>${escHtml(node.status || 'unknown')}</td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    </div>
  `;
}
