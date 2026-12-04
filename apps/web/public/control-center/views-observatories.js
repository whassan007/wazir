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
