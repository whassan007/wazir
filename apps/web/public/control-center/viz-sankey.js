export async function renderSankeyView(container, ctx) {
  const { perspective, lens, windowHours, project } = ctx;
  
  const response = await fetch(
    `/api/v1/control-center/intelligence/sankey?perspective=${perspective}&lens=${lens}&windowHours=${windowHours}&projects=${project}`
  );
  
  if (!response.ok) {
    throw new Error(`HTTP error! status: ${response.status}`);
  }
  
  const data = await response.json();
  
  // Clear container
  container.innerHTML = '';
  
  // Render KPI strip
  const kpiStrip = document.createElement('div');
  kpiStrip.className = 'kpi-strip';
  kpiStrip.innerHTML = `
    <div class="kpi-item">
      <span class="kpi-label">Attempts</span>
      <span class="kpi-value">${data.kpis.attempts}</span>
    </div>
    <div class="kpi-item">
      <span class="kpi-label">Succeeded</span>
      <span class="kpi-value">${data.kpis.successful_attempts}</span>
    </div>
    <div class="kpi-item">
      <span class="kpi-label">Local Tokens</span>
      <span class="kpi-value">${data.kpis.local_tokens}</span>
    </div>
    <div class="kpi-item">
      <span class="kpi-label">Success Rate</span>
      <span class="kpi-value">${data.kpis.success_rate}%</span>
    </div>
    <div class="kpi-item">
      <span class="kpi-label">Scope</span>
      <span class="kpi-value">${data.kpis.scope}</span>
    </div>
  `;
  
  container.appendChild(kpiStrip);
  
  // Render insight banner
  const insightBanner = document.createElement('div');
  insightBanner.className = 'insight-banner';
  insightBanner.textContent = data.insight;
  container.appendChild(insightBanner);
  
  // Render Sankey diagram
  const svgContainer = document.createElement('div');
  svgContainer.style.width = '100%';
  svgContainer.style.height = '460px';
  svgContainer.style.overflow = 'hidden';
  
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  svg.setAttribute('viewBox', '0 0 980 460');
  svg.setAttribute('width', '100%');
  svg.setAttribute('height', '100%');
  
  // Add tooltip
  const tooltip = document.createElement('div');
  tooltip.className = 'sankey-tooltip';
  tooltip.style.position = 'absolute';
  tooltip.style.display = 'none';
  tooltip.style.backgroundColor = '#333';
  tooltip.style.color = 'white';
  tooltip.style.padding = '8px';
  tooltip.style.borderRadius = '4px';
  tooltip.style.pointerEvents = 'none';
  tooltip.style.zIndex = '1000';
  
  container.appendChild(svgContainer);
  svgContainer.appendChild(svg);
  svgContainer.appendChild(tooltip);
  
  // Process nodes and links
  const nodes = data.nodes;
  const links = data.links;
  
  // Create node positions
  const nodePositions = {};
  const nodeWidth = 120;
  const nodeHeight = 40;
  const horizontalSpacing = 150;
  const verticalSpacing = 60;
  
  // Group nodes by level
  const levels = {};
  nodes.forEach(node => {
    if (!levels[node.level]) levels[node.level] = [];
    levels[node.level].push(node);
  });
  
  // Position nodes
  Object.keys(levels).forEach(level => {
    const levelNodes = levels[level];
    const y = (levelNodes.length * verticalSpacing) / 2;
    
    levelNodes.forEach((node, index) => {
      nodePositions[node.id] = {
        x: horizontalSpacing * level,
        y: y - (levelNodes.length * verticalSpacing) / 2 + index * verticalSpacing
      };
    });
  });
  
  // Draw links
  links.forEach(link => {
    const sourcePos = nodePositions[link.source];
    const targetPos = nodePositions[link.target];
    
    if (!sourcePos || !targetPos) return;
    
    const pathData = `M ${sourcePos.x + nodeWidth} ${sourcePos.y + nodeHeight / 2}
                     C ${sourcePos.x + nodeWidth + 50} ${sourcePos.y + nodeHeight / 2},
                       ${targetPos.x - 50} ${targetPos.y + nodeHeight / 2},
                       ${targetPos.x} ${targetPos.y + nodeHeight / 2}`;
    
    const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    path.setAttribute('d', pathData);
    path.setAttribute('fill', 'none');
    path.setAttribute('stroke', link.color || '#444');
    path.setAttribute('stroke-width', Math.max(1, link.value / 10));
    path.setAttribute('opacity', 0.7);
    path.setAttribute('class', 'sankey-link');
    
    // Add hover effect
    path.addEventListener('mouseover', () => {
      path.setAttribute('opacity', 1);
      tooltip.style.display = 'block';
      tooltip.textContent = `${link.source} → ${link.target}: ${link.value}`;
      tooltip.style.left = (event.pageX + 10) + 'px';
      tooltip.style.top = (event.pageY - 10) + 'px';
    });
    
    path.addEventListener('mouseout', () => {
      path.setAttribute('opacity', 0.7);
      tooltip.style.display = 'none';
    });
    
    // Add click to inspect
    path.addEventListener('click', () => {
      const insight = `Link from ${link.source} to ${link.target} with value ${link.value}`;
      alert(insight);
    });
    
    svg.appendChild(path);
  });
  
  // Draw nodes
  nodes.forEach(node => {
    const pos = nodePositions[node.id];
    if (!pos) return;
    
    const rect = document.createElementNS('http://www.w3.org/2000/svg', 'rect');
    rect.setAttribute('x', pos.x);
    rect.setAttribute('y', pos.y);
    rect.setAttribute('width', nodeWidth);
    rect.setAttribute('height', nodeHeight);
    rect.setAttribute('fill', node.color || '#666');
    rect.setAttribute('rx', 4);
    rect.setAttribute('ry', 4);
    
    const text = document.createElementNS('http://www.w3.org/2000/svg', 'text');
    text.setAttribute('x', pos.x + nodeWidth / 2);
    text.setAttribute('y', pos.y + nodeHeight / 2);
    text.setAttribute('text-anchor', 'middle');
    text.setAttribute('dominant-baseline', 'middle');
    text.setAttribute('fill', 'white');
    text.setAttribute('font-size', '10px');
    text.textContent = node.label;
    
    // Add hover effect
    rect.addEventListener('mouseover', () => {
      rect.setAttribute('opacity', 0.8);
      tooltip.style.display = 'block';
      tooltip.textContent = `${node.label}: ${node.value}`;
      tooltip.style.left = (event.pageX + 10) + 'px';
      tooltip.style.top = (event.pageY - 10) + 'px';
    });
    
    rect.addEventListener('mouseout', () => {
      rect.setAttribute('opacity', 1);
      tooltip.style.display = 'none';
    });
    
    svg.appendChild(rect);
    svg.appendChild(text);
  });
}
