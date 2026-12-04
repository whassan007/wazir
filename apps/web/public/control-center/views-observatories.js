import { renderBarChart } from '/control-center/viz-charts.js';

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
  const response = await fetch('/api/v1/control-center/models');
  const data = await response.json();
  
  const card = document.createElement('div');
  card.className = 'card';
  card.innerHTML = `
    <div class="card-header">
      <h3>Models</h3>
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
  const response = await fetch('/api/v1/control-center/optimization/recommendations');
  const data = await response.json();
  
  const card = document.createElement('div');
  card.className = 'card';
  card.innerHTML = `
    <div class="card-header">
      <h3>Optimization</h3>
    </div>
    <div class="card-body">
      <table>
        <thead>
          <tr><th>Recommendation</th><th>Impact</th><th>Status</th></tr>
        </thead>
        <tbody>
          ${data.map(item => `
            <tr onclick="ctx.setInspector(${JSON.stringify(item)})">
              <td>${item.recommendation}</td>
              <td>${item.impact}</td>
              <td>${item.status}</td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    </div>
  `;
  
  container.appendChild(card);
}

export async function renderAnalystView(container, ctx) {
  const card = document.createElement('div');
  card.className = 'card';
  card.innerHTML = `
    <div class="card-header">
      <h3>Analyst</h3>
    </div>
    <div class="card-body">
      <input type="text" id="analyst-question" placeholder="Ask a question...">
      <button onclick="askAnalyst()">Ask</button>
      <div id="analyst-response"></div>
    </div>
  `;
  
  container.appendChild(card);
  
  async function askAnalyst() {
    const question = document.getElementById('analyst-question').value;
    const response = await fetch('/api/v1/control-center/analyst/ask', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ question })
    });
    
    const data = await response.json();
    
    const responseDiv = document.getElementById('analyst-response');
    responseDiv.innerHTML = `
      <p>${data.answer}</p>
      ${data.claims ? `<ul>${data.claims.map(claim => `<li>${claim}</li>`).join('')}</ul>` : ''}
      ${data.chartSpec ? renderBarChart(document.createElement('div'), data.chartSpec) : ''}
    `;
  }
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
