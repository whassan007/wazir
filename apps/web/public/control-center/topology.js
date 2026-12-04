export function renderTopologyView(container, state, api, onSelectNode) {
  // Lens options
  const lenses = ['physical', 'models_endpoints', 'orchestration', 'bottlenecks', 'context_flow'];
  
  // State management
  let currentLens = 'physical';
  let nodes = [];
  let edges = [];
  let nodePositions = {};
  let isDragging = false;
  let dragStart = { x: 0, y: 0 };
  let viewBox = { x: 0, y: 0, width: 800, height: 600 };
  let scale = 1;
  
  // Create container elements
  const controlPanel = document.createElement('div');
  controlPanel.className = 'topology-controls';
  
  const lensSelector = document.createElement('select');
  lensSelector.className = 'lens-selector';
  lenses.forEach(lens => {
    const option = document.createElement('option');
    option.value = lens;
    option.textContent = lens.replace('_', ' ');
    lensSelector.appendChild(option);
  });
  lensSelector.value = currentLens;
  
  const searchInput = document.createElement('input');
  searchInput.type = 'text';
  searchInput.placeholder = 'Search nodes...';
  searchInput.className = 'search-input';
  
  const saveButton = document.createElement('button');
  saveButton.textContent = 'Save Layout';
  saveButton.className = 'save-layout-btn';
  
  controlPanel.appendChild(lensSelector);
  controlPanel.appendChild(searchInput);
  controlPanel.appendChild(saveButton);
  
  const svgContainer = document.createElement('div');
  svgContainer.className = 'topology-svg-container';
  
  container.innerHTML = '';
  container.appendChild(controlPanel);
  container.appendChild(svgContainer);
  
  // SVG element
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  svg.setAttribute('width', '100%');
  svg.setAttribute('height', '100%');
  svg.setAttribute('viewBox', `${viewBox.x} ${viewBox.y} ${viewBox.width} ${viewBox.height}`);
  svg.setAttribute('preserveAspectRatio', 'xMidYMid meet');
  
  // Add event listeners
  lensSelector.addEventListener('change', async (e) => {
    currentLens = e.target.value;
    await loadTopology();
  });
  
  searchInput.addEventListener('input', (e) => {
    const searchTerm = e.target.value.toLowerCase();
    const filteredNodes = nodes.filter(node => 
      node.name.toLowerCase().includes(searchTerm)
    );
    
    // Highlight matching nodes
    document.querySelectorAll('.node').forEach(nodeEl => {
      const nodeId = nodeEl.getAttribute('data-node-id');
      if (filteredNodes.some(n => n.id === nodeId)) {
        nodeEl.classList.add('highlighted');
      } else {
        nodeEl.classList.remove('highlighted');
      }
    });
  });
  
  saveButton.addEventListener('click', async () => {
    try {
      const layout = {};
      document.querySelectorAll('.node').forEach(nodeEl => {
        const id = nodeEl.getAttribute('data-node-id');
        const x = parseFloat(nodeEl.getAttribute('cx'));
        const y = parseFloat(nodeEl.getAttribute('cy'));
        layout[id] = { x, y };
      });
      
      await api.put('/api/v1/control-center/topology/layout', { layout });
    } catch (error) {
      console.error('Failed to save layout:', error);
    }
  });
  
  // Add SVG to container
  svgContainer.appendChild(svg);
  
  // Load topology data
  async function loadTopology() {
    try {
      const response = await fetch(`/api/v1/control-center/topology?lens=${currentLens}`);
      if (!response.ok) throw new Error('Failed to fetch topology');
      
      const data = await response.json();
      nodes = data.nodes || [];
      edges = data.edges || [];
      nodePositions = data.positions || {};
      
      renderGraph();
    } catch (error) {
      console.error('Error loading topology:', error);
    }
  }
  
  // Render graph
  function renderGraph() {
    // Clear existing SVG content
    while (svg.firstChild) {
      svg.removeChild(svg.firstChild);
    }
    
    // Create defs for arrowheads
    const defs = document.createElementNS('http://www.w3.org/2000/svg', 'defs');
    const marker = document.createElementNS('http://www.w3.org/2000/svg', 'marker');
    marker.setAttribute('id', 'arrowhead');
    marker.setAttribute('viewBox', '0 0 10 10');
    marker.setAttribute('refX', '5');
    marker.setAttribute('refY', '5');
    marker.setAttribute('markerWidth', '6');
    marker.setAttribute('markerHeight', '6');
    marker.setAttribute('orient', 'auto-start-reverse');
    
    const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    path.setAttribute('d', 'M 0 0 L 10 5 L 0 10 z');
    path.setAttribute('fill', '#666');
    
    marker.appendChild(path);
    defs.appendChild(marker);
    svg.appendChild(defs);
    
    // Render edges
    edges.forEach(edge => {
      const line = document.createElementNS('http://www.w3.org/2000/svg', 'line');
      line.setAttribute('x1', edge.source.x);
      line.setAttribute('y1', edge.source.y);
      line.setAttribute('x2', edge.target.x);
      line.setAttribute('y2', edge.target.y);
      
      // Set edge style based on type
      if (edge.configured === false) {
        line.setAttribute('stroke-dasharray', '5,5');
      }
      
      line.setAttribute('stroke', '#666');
      line.setAttribute('stroke-width', '2');
      line.setAttribute('marker-end', 'url(#arrowhead)');
      
      svg.appendChild(line);
    });
    
    // Render nodes
    nodes.forEach(node => {
      const g = document.createElementNS('http://www.w3.org/2000/svg', 'g');
      g.setAttribute('class', 'node');
      g.setAttribute('data-node-id', node.id);
      
      // Node circle
      const circle = document.createElementNS('http://www.w3.org/2000/svg', 'circle');
      circle.setAttribute('cx', node.x || nodePositions[node.id]?.x || 0);
      circle.setAttribute('cy', node.y || nodePositions[node.id]?.y || 0);
      circle.setAttribute('r', '20');
      circle.setAttribute('fill', '#4a90e2');
      circle.setAttribute('stroke', '#333');
      circle.setAttribute('stroke-width', '2');
      circle.setAttribute('cursor', 'move');
      
      // Node text
      const text = document.createElementNS('http://www.w3.org/2000/svg', 'text');
      text.setAttribute('x', circle.getAttribute('cx'));
      text.setAttribute('y', circle.getAttribute('cy') + 5);
      text.setAttribute('text-anchor', 'middle');
      text.setAttribute('font-size', '10px');
      text.setAttribute('fill', '#fff');
      text.textContent = node.name;
      
      g.appendChild(circle);
      g.appendChild(text);
      svg.appendChild(g);
      
      // Add drag events to node
      circle.addEventListener('mousedown', (e) => {
        isDragging = true;
        dragStart = {
          x: e.clientX,
          y: e.clientY
        };
        
        // Bring to front
        g.parentNode.appendChild(g);
      });
      
      // Click handler for node selection
      circle.addEventListener('click', () => {
        onSelectNode(node);
      });
    });
    
    // Add pan/zoom functionality
    let isPanning = false;
    let lastX = 0;
    let lastY = 0;
    
    svg.addEventListener('mousedown', (e) => {
      if (e.target.tagName === 'svg') {
        isPanning = true;
        lastX = e.clientX;
        lastY = e.clientY;
      }
    });
    
    svg.addEventListener('mousemove', (e) => {
      if (isPanning) {
        const dx = e.clientX - lastX;
        const dy = e.clientY - lastY;
        
        viewBox.x -= dx / scale;
        viewBox.y -= dy / scale;
        
        lastX = e.clientX;
        lastY = e.clientY;
        
        updateViewBox();
      }
      
      if (isDragging) {
        // Update node position during drag
        const rect = svg.getBoundingClientRect();
        const x = ((e.clientX - rect.left) / scale) + viewBox.x;
        const y = ((e.clientY - rect.top) / scale) + viewBox.y;
        
        // This would require updating the actual node positions in state
        // For simplicity, we're just handling visual updates here
      }
    });
    
    svg.addEventListener('mouseup', () => {
      isPanning = false;
      isDragging = false;
    });
    
    svg.addEventListener('wheel', (e) => {
      e.preventDefault();
      const zoomIntensity = 0.1;
      const delta = e.deltaY > 0 ? -zoomIntensity : zoomIntensity;
      
      scale += delta;
      scale = Math.max(0.1, Math.min(scale, 5)); // Limit zoom range
      
      updateViewBox();
    });
    
    function updateViewBox() {
      svg.setAttribute('viewBox', `${viewBox.x} ${viewBox.y} ${viewBox.width / scale} ${viewBox.height / scale}`);
    }
    
    // Initial viewbox setup
    updateViewBox();
  }
  
  // Initialize
  loadTopology();
}
