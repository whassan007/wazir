function escHtml(value) {
  return String(value ?? '').replace(/[&<>"']/g, (ch) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  }[ch]));
}

export async function renderUniverseView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><p>Loading Fleet Universe…</p></div>`;

  let fleetData;
  let topologyData;
  try {
    [fleetData, topologyData] = await Promise.all([
      ctx.api('/api/v1/control-center/fleet'),
      ctx.api('/api/v1/control-center/topology?lens=physical'),
    ]);
  } catch (err) {
    container.innerHTML = `<div class="chart-card"><p style="color:var(--accent-red);">Failed to load Fleet Universe: ${escHtml(err?.message || err)}</p></div>`;
    return;
  }

  const svgNS = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(svgNS, 'svg');
  svg.setAttribute('viewBox', '0 0 960 460');
  svg.setAttribute('width', '100%');
  svg.setAttribute('height', '460');

  const viewport = document.createElementNS(svgNS, 'g');
  viewport.setAttribute('id', 'universe-viewport');
  svg.appendChild(viewport);

  let scale = 1;
  const applyZoom = () => {
    viewport.setAttribute('transform', `translate(${480 * (1 - scale)}, ${230 * (1 - scale)}) scale(${scale})`);
  };

  // Zoom/pan controls (kept outside viewport so they stay stationary)
  const controlsGroup = document.createElementNS(svgNS, 'g');
  controlsGroup.setAttribute('transform', 'translate(830, 16)');

  const makeBtn = (x, label, fontSize, handler) => {
    const g = document.createElementNS(svgNS, 'g');
    g.style.cursor = 'pointer';
    const rect = document.createElementNS(svgNS, 'rect');
    rect.setAttribute('x', String(x));
    rect.setAttribute('y', '0');
    rect.setAttribute('width', '34');
    rect.setAttribute('height', '28');
    rect.setAttribute('fill', '#3b82f6');
    rect.setAttribute('rx', '4');
    const txt = document.createElementNS(svgNS, 'text');
    txt.setAttribute('x', String(x + 17));
    txt.setAttribute('y', '18');
    txt.setAttribute('font-size', String(fontSize));
    txt.setAttribute('text-anchor', 'middle');
    txt.setAttribute('fill', 'white');
    txt.textContent = label;
    g.append(rect, txt);
    g.addEventListener('click', handler);
    return g;
  };

  controlsGroup.appendChild(makeBtn(0, '+', 18, () => {
    scale = Math.min(scale * 1.2, 3);
    applyZoom();
  }));
  controlsGroup.appendChild(makeBtn(40, '-', 18, () => {
    scale = Math.max(scale / 1.2, 0.5);
    applyZoom();
  }));
  controlsGroup.appendChild(makeBtn(80, 'Reset', 10, () => {
    scale = 1;
    applyZoom();
  }));

  svg.appendChild(controlsGroup);

  const machineNodes = fleetData?.machines || [];
  const centerX = 480;
  const centerY = 230;
  const radius = 150;
  const machineCoords = new Map();

  machineNodes.forEach((node, index) => {
    const angle = (index / Math.max(1, machineNodes.length)) * Math.PI * 2;
    const x = centerX + Math.cos(angle) * radius;
    const y = centerY + Math.sin(angle) * radius;
    machineCoords.set(node.id, { x, y });

    const statusRing = document.createElementNS(svgNS, 'circle');
    statusRing.setAttribute('cx', String(x));
    statusRing.setAttribute('cy', String(y));
    statusRing.setAttribute('r', '25');
    statusRing.setAttribute('fill', 'none');
    statusRing.setAttribute('stroke-width', '4');
    statusRing.setAttribute(
      'stroke',
      node.status === 'online' ? '#22c55e' : node.status === 'degraded' ? '#f59e0b' : '#ef4444',
    );

    const nodeCircle = document.createElementNS(svgNS, 'circle');
    nodeCircle.setAttribute('cx', String(x));
    nodeCircle.setAttribute('cy', String(y));
    nodeCircle.setAttribute('r', '20');
    nodeCircle.setAttribute('fill', '#1f2937');
    nodeCircle.setAttribute('stroke', '#4b5563');
    nodeCircle.setAttribute('stroke-width', '2');
    nodeCircle.style.cursor = 'pointer';

    const nodeName = document.createElementNS(svgNS, 'text');
    nodeName.setAttribute('x', String(x));
    nodeName.setAttribute('y', String(y - 32));
    nodeName.setAttribute('text-anchor', 'middle');
    nodeName.setAttribute('font-size', '12');
    nodeName.setAttribute('fill', '#ffffff');
    nodeName.textContent = node.name || node.id;

    const ramText = document.createElementNS(svgNS, 'text');
    ramText.setAttribute('x', String(x));
    ramText.setAttribute('y', String(y + 38));
    ramText.setAttribute('text-anchor', 'middle');
    ramText.setAttribute('font-size', '10');
    ramText.setAttribute('fill', '#9ca3af');
    ramText.textContent = `${node.ram_gb ?? '?'}GB RAM · ${node.gpu_util ?? 'n/a'}% GPU`;

    const clickHandler = () => ctx.setInspector(node.name || node.id, node);
    nodeCircle.addEventListener('click', clickHandler);
    nodeName.addEventListener('click', clickHandler);
    ramText.addEventListener('click', clickHandler);

    viewport.append(statusRing, nodeCircle, nodeName, ramText);
  });

  const topoNodes = topologyData?.nodes || [];
  const topoEdges = topologyData?.edges || [];
  const topoCoords = new Map();

  topoNodes.forEach((tn, idx) => {
    if (machineCoords.has(tn.id)) {
      topoCoords.set(tn.id, machineCoords.get(tn.id));
    } else {
      const angle = (idx / Math.max(1, topoNodes.length)) * Math.PI * 2;
      topoCoords.set(tn.id, {
        x: centerX + Math.cos(angle) * 210,
        y: centerY + Math.sin(angle) * 195,
      });
    }
  });

  topoEdges.forEach((edge) => {
    const src = topoCoords.get(edge.source);
    const dst = topoCoords.get(edge.target);
    if (!src || !dst) return;
    const line = document.createElementNS(svgNS, 'line');
    line.setAttribute('x1', String(src.x));
    line.setAttribute('y1', String(src.y));
    line.setAttribute('x2', String(dst.x));
    line.setAttribute('y2', String(dst.y));
    line.setAttribute('stroke', '#64748b');
    line.setAttribute('stroke-width', '1');
    line.setAttribute('stroke-dasharray', '4,4');
    viewport.insertBefore(line, viewport.firstChild);
  });

  container.innerHTML = '';
  const card = document.createElement('div');
  card.className = 'chart-card';
  card.appendChild(svg);
  container.appendChild(card);
}
