export async function renderWorkflowStudioView(container, ctx) {
  container.innerHTML = `
    <div class="workflow-studio">
      <div class="prompt-bar">
        <h2>Workflow Generator</h2>
        <input type="text" id="objective-input" placeholder="Enter workflow objective...">
        <select id="orchestrator-select">
          <option value="gemini">Gemini</option>
          <option value="deepseek_meta_harness">DeepSeek Meta Harness</option>
          <option value="local">Local</option>
        </select>
        <select id="pattern-select">
          <!-- Options will be populated dynamically -->
        </select>
        <button id="generate-btn">Generate Pipeline</button>
      </div>
      
      <div class="pipeline-svg-container">
        <h2>Water Pipeline Flow</h2>
        <svg width="800" height="400" id="pipeline-svg">
          <!-- SVG elements will be drawn here -->
        </svg>
      </div>
      
      <div class="template-section">
        <h2>Template Management</h2>
        <select id="template-select">
          <option value="">Select a template...</option>
        </select>
        <button id="validate-dag-btn">Validate DAG</button>
      </div>
    </div>
  `;

  // Populate pattern select
  const patternSelect = container.querySelector('#pattern-select');
  const patterns = [
    'Pattern 1: Basic Flow',
    'Pattern 2: Conditional Routing',
    'Pattern 3: Parallel Processing',
    'Pattern 4: Error Handling',
    'Pattern 5: Data Transformation',
    'Pattern 6: Aggregation',
    'Pattern 7: Filtering',
    'Pattern 8: Scheduling',
    'Pattern 9: Monitoring',
    'Pattern 10: Notification'
  ];
  
  patterns.forEach(pattern => {
    const option = document.createElement('option');
    option.value = pattern;
    option.textContent = pattern;
    patternSelect.appendChild(option);
  });

  // Populate template select
  const templateSelect = container.querySelector('#template-select');
  try {
    const response = await fetch('/api/v1/control-center/studio/templates');
    const templates = await response.json();
    
    templates.forEach(template => {
      const option = document.createElement('option');
      option.value = template.id;
      option.textContent = template.name;
      templateSelect.appendChild(option);
    });
  } catch (error) {
    console.error('Failed to load templates:', error);
  }

  // Generate Pipeline button handler
  container.querySelector('#generate-btn').addEventListener('click', async () => {
    const objective = container.querySelector('#objective-input').value;
    const orchestrator = container.querySelector('#orchestrator-select').value;
    const pattern = container.querySelector('#pattern-select').value;
    
    if (!objective) {
      alert('Please enter a workflow objective');
      return;
    }
    
    try {
      const response = await fetch('/api/v1/control-center/studio/generate', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ objective, orchestrator, pattern })
      });
      
      if (response.ok) {
        const result = await response.json();
        console.log('Pipeline generated:', result);
        // Handle success - maybe refresh pipeline view or show notification
      } else {
        throw new Error(`Failed to generate pipeline: ${response.status}`);
      }
    } catch (error) {
      console.error('Error generating pipeline:', error);
      alert('Failed to generate pipeline');
    }
  });

  // Validate DAG button handler
  container.querySelector('#validate-dag-btn').addEventListener('click', async () => {
    const selectedTemplate = container.querySelector('#template-select').value;
    
    if (!selectedTemplate) {
      alert('Please select a template first');
      return;
    }
    
    try {
      const response = await fetch('/api/v1/control-center/studio/validate', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ templateId: selectedTemplate })
      });
      
      if (response.ok) {
        const result = await response.json();
        console.log('DAG validation result:', result);
        alert(`Validation passed: ${result.message || 'No issues found'}`);
      } else {
        const error = await response.json();
        alert(`Validation failed: ${error.message || 'Unknown error'}`);
      }
    } catch (error) {
      console.error('Error validating DAG:', error);
      alert('Failed to validate DAG');
    }
  });

  // Render pipeline SVG
  renderPipelineSVG(container.querySelector('#pipeline-svg'));
}

function renderPipelineSVG(svgElement) {
  const width = svgElement.getAttribute('width');
  const height = svgElement.getAttribute('height');
  
  // Clear existing content
  svgElement.innerHTML = '';
  
  // Define pipeline components
  const components = [
    { id: 'reservoir_in', x: 50, y: 200, label: 'Reservoir In' },
    { id: 'pump', x: 150, y: 200, label: 'Pump' },
    { id: 'manifold', x: 250, y: 200, label: 'Manifold' },
    { id: 'plant', x: 350, y: 200, label: 'Plant' },
    { id: 'filter_gate', x: 450, y: 200, label: 'Filter Gate' },
    { id: 'reservoir_out', x: 550, y: 200, label: 'Reservoir Out' }
  ];
  
  // Draw connections
  const connections = [
    { from: 'reservoir_in', to: 'pump' },
    { from: 'pump', to: 'manifold' },
    { from: 'manifold', to: 'plant' },
    { from: 'plant', to: 'filter_gate' },
    { from: 'filter_gate', to: 'reservoir_out' }
  ];
  
  // Draw connections
  connections.forEach(conn => {
    const fromComp = components.find(c => c.id === conn.from);
    const toComp = components.find(c => c.id === conn.to);
    
    const line = document.createElementNS('http://www.w3.org/2000/svg', 'line');
    line.setAttribute('x1', fromComp.x + 50);
    line.setAttribute('y1', fromComp.y);
    line.setAttribute('x2', toComp.x);
    line.setAttribute('y2', toComp.y);
    line.setAttribute('stroke', '#333');
    line.setAttribute('stroke-width', '2');
    line.setAttribute('marker-end', 'url(#arrowhead)');
    
    svgElement.appendChild(line);
  });
  
  // Draw components
  components.forEach(comp => {
    const g = document.createElementNS('http://www.w3.org/2000/svg', 'g');
    g.setAttribute('transform', `translate(${comp.x}, ${comp.y})`);
    
    const rect = document.createElementNS('http://www.w3.org/2000/svg', 'rect');
    rect.setAttribute('width', '100');
    rect.setAttribute('height', '40');
    rect.setAttribute('fill', '#4a90e2');
    rect.setAttribute('stroke', '#333');
    rect.setAttribute('stroke-width', '1');
    rect.setAttribute('rx', '5');
    
    const text = document.createElementNS('http://www.w3.org/2000/svg', 'text');
    text.setAttribute('x', '50');
    text.setAttribute('y', '25');
    text.setAttribute('text-anchor', 'middle');
    text.setAttribute('fill', 'white');
    text.setAttribute('font-family', 'Arial');
    text.setAttribute('font-size', '12');
    text.textContent = comp.label;
    
    g.appendChild(rect);
    g.appendChild(text);
    
    // Add click handler for inspection
    g.addEventListener('click', () => {
      alert(`Inspecting: ${comp.label}\nID: ${comp.id}`);
    });
    
    svgElement.appendChild(g);
  });
  
  // Add arrowhead marker definition
  const defs = document.createElementNS('http://www.w3.org/2000/svg', 'defs');
  const marker = document.createElementNS('http://www.w3.org/2000/svg', 'marker');
  marker.setAttribute('id', 'arrowhead');
  marker.setAttribute('markerWidth', '10');
  marker.setAttribute('markerHeight', '7');
  marker.setAttribute('refX', '0');
  marker.setAttribute('refY', '3.5');
  marker.setAttribute('orient', 'auto');
  
  const polygon = document.createElementNS('http://www.w3.org/2000/svg', 'polygon');
  polygon.setAttribute('points', '0 0, 10 3.5, 0 7');
  polygon.setAttribute('fill', '#333');
  
  marker.appendChild(polygon);
  defs.appendChild(marker);
  svgElement.appendChild(defs);
}
