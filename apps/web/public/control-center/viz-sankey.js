export async function renderSankeyView(container, ctx) {
  const { api, state, setInspector, setFilterAndReload } = ctx;
  const { lens = 'attempts', windowHours = 24, machineId, model, status } = state;

  // Fetch data
  const params = new URLSearchParams({ lens, windowHours, ...(machineId && { machineId }), ...(model && { model }), ...(status && { status }) });
  const response = await api.fetch(`/api/v1/control-center/intelligence/sankey?${params}`);
  const data = await response.json();

  // Clear container
  container.innerHTML = '';

  // KPI Strip
  const kpiStrip = document.createElement('div');
  kpiStrip.className = 'kpi-strip';
  kpiStrip.innerHTML = `
    <div class="kpi">Attempts: ${data.summary.totalAttempts}</div>
    <div class="kpi">Succeeded: ${data.summary.succeeded}</div>
    <div class="kpi">Local Tokens: ${data.summary.totalTokens}</div>
    <div class="kpi">Success Rate: ${Math.round(data.summary.successRate * 100)}%</div>
  `;
  container.appendChild(kpiStrip);

  // Lens Pills and Window Selector
  const controls = document.createElement('div');
  controls.className = 'controls';

  const lenses = ['attempts', 'tokens', 'latency', 'cost', 'failures', 'context_pressure'];
  const windows = [24, 72, 168, 720];

  const lensPills = lenses.map(l => 
    `<button class="pill ${lens === l ? 'active' : ''}" data-lens="${l}">${l}</button>`
  ).join('');

  const windowButtons = windows.map(w => 
    `<button class="window-btn ${windowHours === w ? 'active' : ''}" data-window="${w}">${w}h</button>`
  ).join('');

  controls.innerHTML = `
    <div class="lens-pills">${lensPills}</div>
    <div class="window-selectors">${windowButtons}</div>
  `;
  container.appendChild(controls);

  // Sankey SVG
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  svg.setAttribute('viewBox', '0 0 960 440');
  svg.setAttribute('width', '100%');
  svg.setAttribute('height', '440');

  const nodeMap = new Map();
  data.nodes.forEach(node => {
    nodeMap.set(node.id, node);
  });

  // Draw links
  data.links.forEach(link => {
    const source = nodeMap.get(link.source);
    const target = nodeMap.get(link.target);
    
    const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    path.setAttribute('d', `M ${source.column * 240 + 120} ${source.y + source.height / 2} C ${source.column * 240 + 180} ${source.y + source.height / 2}, ${target.column * 240 + 60} ${target.y + target.height / 2}, ${target.column * 240 + 120} ${target.y + target.height / 2}`);
    path.setAttribute('stroke', '#4b5563');
    path.setAttribute('stroke-width', Math.max(1, link.value / 10));
    path.setAttribute('fill', 'none');
    path.setAttribute('class', 'sankey-link');
    
    const title = document.createElementNS('http://www.w3.org/2000/svg', 'title');
    title.textContent = `${link.source} → ${link.target}: ${link.value}`;
    path.appendChild(title);

    path.addEventListener('click', () => {
      setInspector(`${link.source} → ${link.target}`, link);
    });

    svg.appendChild(path);
  });

  // Draw nodes
  data.nodes.forEach(node => {
    const rect = document.createElementNS('http://www.w3.org/2000/svg', 'rect');
    rect.setAttribute('x', node.column * 240 + 80);
    rect.setAttribute('y', node.y);
    rect.setAttribute('width', 80);
    rect.setAttribute('height', node.height);
    rect.setAttribute('fill', '#3b82f6');
    rect.setAttribute('class', 'sankey-node');
    
    const title = document.createElementNS('http://www.w3.org/2000/svg', 'title');
    title.textContent = `${node.id}: ${node.value}`;
    rect.appendChild(title);

    rect.addEventListener('click', () => {
      setInspector(node.id, node);
    });

    svg.appendChild(rect);
  });

  container.appendChild(svg);

  // Insight Banner
  if (data.summary.efficiencyInsight) {
    const banner = document.createElement('div');
    banner.className = 'insight-banner';
    banner.textContent = data.summary.efficiencyInsight;
    container.appendChild(banner);
  }

  // Event Listeners for Controls
  document.querySelectorAll('.pill').forEach(btn => {
    btn.addEventListener('click', () => {
      const newLens = btn.dataset.lens;
      setFilterAndReload({ ...state, lens: newLens });
    });
  });

  document.querySelectorAll('.window-btn').forEach(btn => {
    btn.addEventListener('click', () => {
      const newWindow = parseInt(btn.dataset.window);
      setFilterAndReload({ ...state, windowHours: newWindow });
    });
  });
}
