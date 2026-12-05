function escHtml(value) {
  return String(value ?? '').replace(/[&<>"']/g, (ch) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  }[ch]));
}

export async function renderSankeyView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><p>Loading Execution Flow…</p></div>`;

  let data;
  try {
    data = await ctx.api('/api/v1/control-center/intelligence/sankey?perspective=project&lens=attempts&windowHours=0');
  } catch (err) {
    container.innerHTML = `<div class="chart-card"><p style="color:var(--accent-red);">Failed to load Execution Flow: ${escHtml(err?.message || err)}</p></div>`;
    return;
  }

  const s = data.summary || {};
  const nodes = data.nodes || [];
  const links = data.links || [];
  const maxCol = Math.max(3, ...nodes.map((n) => n.column || 0));

  container.innerHTML = `
    <div class="kpi-strip">
      <div class="kpi-card"><div>Attempts</div><strong>${escHtml(s.totalAttempts ?? 0)}</strong></div>
      <div class="kpi-card"><div>Succeeded</div><strong style="color:var(--accent-green);">${escHtml(s.succeeded ?? 0)}</strong></div>
      <div class="kpi-card" id="cc-sankey-failed-kpi" style="cursor:pointer;"><div>Failed (Click)</div><strong style="color:var(--accent-red);">${escHtml(s.failed ?? 0)}</strong></div>
      <div class="kpi-card"><div>Success Rate</div><strong>${Math.round((s.successRate || 0) * 100)}%</strong></div>
      <div class="kpi-card"><div>Tokens</div><strong>${Math.round((s.totalTokens || 0) / 1000)}K</strong></div>
    </div>
    <div class="chart-card" style="margin-top:12px;">
      <svg id="cc-sankey-svg" viewBox="0 0 980 420" style="width:100%;height:420px;"></svg>
    </div>
    <div id="cc-sankey-detail" class="chart-card" style="margin-top:12px;">
      <div style="color:var(--text-secondary);font-size:13px;">${escHtml(s.efficiencyInsight || 'Click any flow line or Failed node to inspect what happened.')}</div>
    </div>
  `;

  const svg = container.querySelector('#cc-sankey-svg');
  const detail = container.querySelector('#cc-sankey-detail');

  const colNodes = {};
  nodes.forEach((n) => {
    const c = n.column || 0;
    if (!colNodes[c]) colNodes[c] = [];
    colNodes[c].push(n);
  });

  const nodeRects = {};
  const colWidth = 820 / Math.max(1, maxCol);
  Object.keys(colNodes).forEach((colStr) => {
    const c = Number(colStr);
    const list = colNodes[c].sort((a, b) => b.value - a.value);
    const total = Math.max(1, list.reduce((acc, n) => acc + Math.max(1, n.value), 0));
    let y = 24;
    const x = 30 + c * colWidth;
    list.forEach((n) => {
      const h = Math.max(18, Math.min(360, (Math.max(1, n.value) / total) * 320));
      nodeRects[n.id] = { x, y, w: 14, h };
      y += h + 8;
    });
  });

  const showLinkDetail = (link) => {
    const reasons = (link.topFailureReasons || []).map((r) => `<li><strong>${escHtml(r.count)}x ${escHtml(r.title)}</strong> — Fix: ${escHtml(r.fix)}</li>`).join('');
    const runs = (link.sampleRuns || []).map((r) => `<li><code>${escHtml(r.status)}</code> ${escHtml(r.objective)} (${escHtml(r.modelId)} · ${escHtml(r.tokens)} tok)${r.error ? `<div style="color:var(--accent-red);font-size:11px;">${escHtml(r.error)}</div>` : ''}</li>`).join('');
    detail.innerHTML = `
      <h3 style="margin-top:0;">Flow: ${escHtml(link.sourceLabel || link.source)} → ${escHtml(link.targetLabel || link.target)}</h3>
      <div>Attempts: ${escHtml(link.attempts)} · Failed: ${escHtml(link.failures)} · Tokens: ${escHtml(link.tokens)}</div>
      ${reasons ? `<ul style="margin-top:8px;">${reasons}</ul>` : ''}
      ${runs ? `<ul style="margin-top:8px;font-size:12px;">${runs}</ul>` : ''}
    `;
    ctx.setInspector(`${link.sourceLabel || link.source} → ${link.targetLabel || link.target}`, link);
  };

  const showFailedAnalysis = () => {
    const fa = data.failureAnalysis;
    if (!fa) return;
    detail.innerHTML = `
      <h3 style="margin-top:0;color:var(--accent-red);">Why Runs Failed (${escHtml(fa.totalFailed)}/${escHtml(fa.totalRuns)} · ${Math.round((fa.overallFailureRate || 0) * 100)}%)</h3>
      <ul>
        ${(fa.rootCauses || []).slice(0, 5).map((rc) => `<li><strong>${escHtml(rc.title)} (${escHtml(rc.failureCount)})</strong> — Fix: ${escHtml((rc.recommendedFixes || [])[0] || '')}</li>`).join('')}
      </ul>
    `;
    ctx.setInspector('Failed Runs Analysis', fa);
  };

  container.querySelector('#cc-sankey-failed-kpi')?.addEventListener('click', showFailedAnalysis);

  const maxLinkVal = Math.max(1, ...links.map((l) => l.value || 1));
  links.forEach((link) => {
    const src = nodeRects[link.source];
    const dst = nodeRects[link.target];
    if (!src || !dst) return;
    const x1 = src.x + src.w;
    const y1 = src.y + src.h / 2;
    const x2 = dst.x;
    const y2 = dst.y + dst.h / 2;
    const dx = (x2 - x1) * 0.5;
    const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    path.setAttribute('d', `M ${x1} ${y1} C ${x1 + dx} ${y1}, ${x2 - dx} ${y2}, ${x2} ${y2}`);
    path.setAttribute('fill', 'none');
    path.setAttribute('stroke', String(link.target).includes('Failed') ? '#ef4444' : (String(link.target).includes('Succeeded') ? '#22c55e' : '#38bdf8'));
    path.setAttribute('stroke-width', String(Math.max(2, Math.min(20, (link.value / maxLinkVal) * 18))));
    path.setAttribute('opacity', '0.5');
    path.style.cursor = 'pointer';
    path.addEventListener('click', () => showLinkDetail(link));
    svg.appendChild(path);
  });

  nodes.forEach((node) => {
    const r = nodeRects[node.id];
    if (!r) return;
    const rect = document.createElementNS('http://www.w3.org/2000/svg', 'rect');
    rect.setAttribute('x', String(r.x));
    rect.setAttribute('y', String(r.y));
    rect.setAttribute('width', String(r.w));
    rect.setAttribute('height', String(r.h));
    rect.setAttribute('rx', '3');
    rect.setAttribute('fill', node.label === 'Failed' ? '#ef4444' : (node.label === 'Succeeded' ? '#22c55e' : '#38bdf8'));
    rect.style.cursor = 'pointer';
    rect.addEventListener('click', () => {
      if (node.label === 'Failed') showFailedAnalysis();
      else ctx.setInspector(node.label, node);
    });
    svg.appendChild(rect);

    const text = document.createElementNS('http://www.w3.org/2000/svg', 'text');
    const isLastCol = (node.column || 0) >= maxCol;
    const labelStr = String(node.label || '');
    const shortLabel = labelStr.length > 22 ? `${labelStr.slice(0, 19)}...` : labelStr;
    text.setAttribute('x', String(isLastCol ? r.x - 6 : r.x + r.w + 6));
    text.setAttribute('y', String(r.y + r.h / 2 + 4));
    text.setAttribute('text-anchor', isLastCol ? 'end' : 'start');
    text.setAttribute('font-size', '11');
    text.setAttribute('fill', '#cbd5e1');
    text.style.pointerEvents = 'none';
    text.textContent = shortLabel;
    svg.appendChild(text);
  });
}
