function escHtml(value) {
  return String(value ?? '').replace(/[&<>"']/g, (ch) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  }[ch]));
}

export async function renderWorkflowStudioView(container, ctx) {
  container.innerHTML = `
    <div class="chart-card workflow-studio">
      <div class="prompt-bar" style="display:flex;gap:8px;flex-wrap:wrap;align-items:center;">
        <h2 style="margin:0;width:100%;">Workflow Studio</h2>
        <input type="text" id="objective-input" style="flex:1;min-width:220px;padding:8px;" placeholder="Enter workflow objective...">
        <select id="orchestrator-select" class="btn">
          <option value="gemini">Gemini</option>
          <option value="deepseek_meta_harness">DeepSeek Meta Harness</option>
          <option value="local">Local</option>
        </select>
        <select id="pattern-select" class="btn"></select>
        <button id="generate-btn" class="btn btn-primary" type="button">Generate Pipeline</button>
      </div>

      <div id="studio-status" style="margin-top:10px;font-size:12px;color:var(--text-secondary);"></div>

      <div class="pipeline-svg-container" style="margin-top:12px;">
        <h3>Pipeline Flow</h3>
        <svg viewBox="0 0 820 260" style="width:100%;height:260px;background:var(--bg-canvas);border-radius:8px;" id="pipeline-svg"></svg>
      </div>

      <div class="template-section" style="margin-top:12px;display:flex;gap:8px;align-items:center;flex-wrap:wrap;">
        <select id="template-select" class="btn">
          <option value="">Select a template...</option>
        </select>
        <button id="validate-dag-btn" class="btn" type="button">Validate DAG</button>
      </div>
    </div>
  `;

  const statusEl = container.querySelector('#studio-status');
  const patternSelect = container.querySelector('#pattern-select');
  const templateSelect = container.querySelector('#template-select');
  const svgEl = container.querySelector('#pipeline-svg');

  let currentGraph = {
    nodes: [
      { id: 'reservoir_in', kind: 'reservoir_in', label: 'Objective Reservoir' },
      { id: 'pump_orch', kind: 'pump', label: 'Orchestrator' },
      { id: 'manifold_split', kind: 'manifold', label: 'Task Manifold' },
      { id: 'filter_qa', kind: 'filter_gate', label: 'Verification Gate' },
      { id: 'reservoir_out', kind: 'reservoir_out', label: 'Verified Output' },
    ],
    edges: [
      { source: 'reservoir_in', target: 'pump_orch' },
      { source: 'pump_orch', target: 'manifold_split' },
      { source: 'manifold_split', target: 'filter_qa' },
      { source: 'filter_qa', target: 'reservoir_out' },
    ],
  };

  let templatesList = [];

  try {
    const [patResp, tmplResp] = await Promise.all([
      ctx.api('/api/v1/control-center/patterns'),
      ctx.api('/api/v1/control-center/studio/templates'),
    ]);
    const patterns = patResp?.patterns || [];
    patterns.forEach((p) => {
      const opt = document.createElement('option');
      opt.value = p.id || p.name;
      opt.textContent = p.name || p.id;
      patternSelect.appendChild(opt);
    });
    templatesList = tmplResp?.templates || [];
    templatesList.forEach((t) => {
      const opt = document.createElement('option');
      opt.value = t.id;
      opt.textContent = t.name;
      templateSelect.appendChild(opt);
    });
  } catch (err) {
    statusEl.innerHTML = `<span style="color:var(--accent-red);">Failed to load studio metadata: ${escHtml(err?.message || err)}</span>`;
  }

  templateSelect.addEventListener('change', () => {
    const tmpl = templatesList.find((t) => t.id === templateSelect.value);
    if (tmpl) {
      currentGraph = { nodes: tmpl.nodes || [], edges: tmpl.edges || [] };
      renderPipelineSVG(svgEl, currentGraph, ctx);
      statusEl.textContent = `Loaded template: ${tmpl.name}`;
    }
  });

  container.querySelector('#generate-btn').addEventListener('click', async () => {
    const objective = container.querySelector('#objective-input').value.trim();
    const orchestrator = container.querySelector('#orchestrator-select').value;
    const pattern = patternSelect.value;

    if (!objective) {
      statusEl.innerHTML = `<span style="color:var(--accent-orange);">Please enter a workflow objective.</span>`;
      return;
    }

    try {
      const result = await ctx.api('/api/v1/control-center/studio/generate', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ objective, orchestrator, pattern }),
      });
      currentGraph = { nodes: result.nodes || [], edges: result.edges || [] };
      renderPipelineSVG(svgEl, currentGraph, ctx);
      statusEl.innerHTML = `<span style="color:var(--accent-green);">${escHtml(result.rationale || 'Pipeline generated.')}</span>`;
    } catch (err) {
      statusEl.innerHTML = `<span style="color:var(--accent-red);">Failed to generate pipeline: ${escHtml(err?.message || err)}</span>`;
    }
  });

  container.querySelector('#validate-dag-btn').addEventListener('click', async () => {
    try {
      const result = await ctx.api('/api/v1/control-center/studio/validate', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(currentGraph),
      });
      if (result.valid) {
        statusEl.innerHTML = `<span style="color:var(--accent-green);">DAG valid (${escHtml(result.nodeCount)} nodes, ${escHtml(result.edgeCount)} edges).</span>`;
      } else {
        statusEl.innerHTML = `<span style="color:var(--accent-red);">DAG invalid: ${escHtml((result.errors || []).join('; '))}</span>`;
      }
    } catch (err) {
      statusEl.innerHTML = `<span style="color:var(--accent-red);">Failed to validate DAG: ${escHtml(err?.message || err)}</span>`;
    }
  });

  renderPipelineSVG(svgEl, currentGraph, ctx);
}

function renderPipelineSVG(svgElement, graph, ctx) {
  svgElement.innerHTML = '';
  const nodes = graph?.nodes || [];
  const edges = graph?.edges || [];
  if (nodes.length === 0) return;

  const spacing = Math.max(120, 740 / Math.max(1, nodes.length));
  const coords = new Map();
  nodes.forEach((n, idx) => {
    coords.set(n.id, { x: 40 + idx * spacing, y: 110 });
  });

  edges.forEach((edge) => {
    const src = coords.get(edge.source);
    const dst = coords.get(edge.target);
    if (!src || !dst) return;
    const line = document.createElementNS('http://www.w3.org/2000/svg', 'line');
    line.setAttribute('x1', String(src.x + 100));
    line.setAttribute('y1', String(src.y + 20));
    line.setAttribute('x2', String(dst.x));
    line.setAttribute('y2', String(dst.y + 20));
    line.setAttribute('stroke', '#64748b');
    line.setAttribute('stroke-width', '2');
    svgElement.appendChild(line);
  });

  nodes.forEach((node) => {
    const pos = coords.get(node.id);
    const g = document.createElementNS('http://www.w3.org/2000/svg', 'g');
    g.setAttribute('transform', `translate(${pos.x}, ${pos.y})`);
    g.style.cursor = 'pointer';

    const rect = document.createElementNS('http://www.w3.org/2000/svg', 'rect');
    rect.setAttribute('width', '100');
    rect.setAttribute('height', '40');
    rect.setAttribute('fill', '#2563eb');
    rect.setAttribute('rx', '6');

    const text = document.createElementNS('http://www.w3.org/2000/svg', 'text');
    text.setAttribute('x', '50');
    text.setAttribute('y', '24');
    text.setAttribute('text-anchor', 'middle');
    text.setAttribute('fill', 'white');
    text.setAttribute('font-size', '11');
    const lbl = String(node.label || node.id);
    text.textContent = lbl.length > 14 ? `${lbl.slice(0, 12)}..` : lbl;

    g.append(rect, text);
    g.addEventListener('click', () => ctx.setInspector(node.label || node.id, node));
    svgElement.appendChild(g);
  });
}
