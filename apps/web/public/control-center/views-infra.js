import { api } from './api.js';
import { state } from './state.js';

export async function renderFleetView(container) {
  // Implementation for fleet view
}

export async function renderModelsView(container) {
  const models = state.models;
  const machines = state.machines;
  
  const table = document.createElement('table');
  table.className = 'deployment-matrix';
  
  const thead = document.createElement('thead');
  thead.innerHTML = `
    <tr>
      <th>Model</th>
      <th>Machine</th>
      <th>Runtime</th>
      <th>Endpoint</th>
      <th>State</th>
    </tr>
  `;
  
  const tbody = document.createElement('tbody');
  
  models.forEach(model => {
    const machine = machines.find(m => m.id === model.machineId);
    if (!machine) return;
    
    const runtime = machine.runtimes.find(r => r.id === model.runtimeId);
    if (!runtime) return;
    
    const endpoint = machine.endpoints.find(e => e.id === model.endpointId);
    if (!endpoint) return;
    
    const row = document.createElement('tr');
    row.innerHTML = `
      <td>${model.name}</td>
      <td>${machine.name}</td>
      <td>${runtime.type}</td>
      <td>${endpoint.url}</td>
      <td><span class="badge ${model.state}">${model.state}</span></td>
    `;
    
    tbody.appendChild(row);
  });
  
  table.appendChild(thead);
  table.appendChild(tbody);
  container.appendChild(table);
}

export async function renderEndpointsView(container) {
  const endpoints = state.endpoints;
  
  const table = document.createElement('table');
  table.className = 'endpoints-view';
  
  const thead = document.createElement('thead');
  thead.innerHTML = `
    <tr>
      <th>Endpoint</th>
      <th>Health</th>
      <th>Actions</th>
    </tr>
  `;
  
  const tbody = document.createElement('tbody');
  
  endpoints.forEach(endpoint => {
    const row = document.createElement('tr');
    
    // Health badges
    const healthBadges = [
      endpoint.reachability_ok ? 'reachability_ok' : 'reachability_fail',
      endpoint.service_ok ? 'service_ok' : 'service_fail',
      endpoint.model_available ? 'model_available' : 'model_unavailable',
      endpoint.inference_ok ? 'inference_ok' : 'inference_fail',
      endpoint.workload_ok ? 'workload_ok' : 'workload_fail'
    ];
    
    const badgesHTML = healthBadges.map(badge => 
      `<span class="badge ${badge}">${badge.split('_')[0]}</span>`
    ).join(' ');
    
    row.innerHTML = `
      <td>${endpoint.url}</td>
      <td>${badgesHTML}</td>
      <td>
        <button onclick="testEndpoint('${endpoint.id}')">Test</button>
      </td>
    `;
    
    tbody.appendChild(row);
  });
  
  table.appendChild(thead);
  table.appendChild(tbody);
  container.appendChild(table);
}

export async function renderContextView(container) {
  const context = state.context;
  
  const div = document.createElement('div');
  div.className = 'context-view';
  
  // Utilization bars
  const utilizationBars = [
    { value: context.utilization.measured, label: 'measured', color: '#4CAF50' },
    { value: context.utilization.estimated, label: 'estimated', color: '#FF9800' },
    { value: context.utilization.unavailable, label: 'unavailable', color: '#F44336' }
  ];
  
  const barsHTML = utilizationBars.map(bar => `
    <div class="utilization-bar">
      <span>${bar.label}</span>
      <div style="width: ${bar.value}%"></div>
    </div>
  `).join('');
  
  div.innerHTML = `
    <h3>Context Utilization</h3>
    ${barsHTML}
    <button onclick="analyzeContext()">Analyze</button>
  `;
  
  container.appendChild(div);
}

export async function renderAdaptersView(container) {
  const adapters = await api('/api/v1/control-center/adapters');
  
  const div = document.createElement('div');
  div.className = 'adapters-view';
  
  const table = document.createElement('table');
  const thead = document.createElement('thead');
  thead.innerHTML = `
    <tr>
      <th>Adapter</th>
      <th>Status</th>
    </tr>
  `;
  
  const tbody = document.createElement('tbody');
  
  adapters.forEach(adapter => {
    const row = document.createElement('tr');
    
    // Determine badges based on adapter status
    const dynamic = adapter.dynamic ? 'dynamic' : '';
    const installed = adapter.installed ? 'installed' : '';
    const merged = adapter.merged ? 'merged' : '';
    
    const badges = [dynamic, installed, merged].filter(Boolean).join(' ');
    
    row.innerHTML = `
      <td>${adapter.name}</td>
      <td><span class="badge ${badges}">${badges || 'none'}</span></td>
    `;
    
    tbody.appendChild(row);
  });
  
  table.appendChild(thead);
  table.appendChild(tbody);
  div.appendChild(table);
  container.appendChild(div);
}

export async function renderOperationsView(container) {
  const runs = state.runs;
  
  const table = document.createElement('table');
  table.className = 'operations-view';
  
  const thead = document.createElement('thead');
  thead.innerHTML = `
    <tr>
      <th>Operation</th>
      <th>Status</th>
      <th>Actions</th>
    </tr>
  `;
  
  const tbody = document.createElement('tbody');
  
  runs.forEach(run => {
    const row = document.createElement('tr');
    
    row.innerHTML = `
      <td>${run.name}</td>
      <td><span class="badge ${run.status}">${run.status}</span></td>
      <td>
        <button onclick="pauseRun('${run.id}')">Pause</button>
        <button onclick="resumeRun('${run.id}')">Resume</button>
        <button onclick="cancelRun('${run.id}')">Cancel</button>
      </td>
    `;
    
    tbody.appendChild(row);
  });
  
  table.appendChild(thead);
  table.appendChild(tbody);
  container.appendChild(table);
}

// Helper functions for actions
async function testEndpoint(id) {
  await api(`/api/v1/control-center/endpoints/${id}/test`, { method: 'POST' });
}

async function analyzeContext() {
  await api('/api/v1/control-center/context/analyze', { method: 'POST' });
}

async function pauseRun(id) {
  await api(`/api/v1/control-center/runs/${id}/pause`, { method: 'POST' });
}

async function resumeRun(id) {
  await api(`/api/v1/control-center/runs/${id}/resume`, { method: 'POST' });
}

async function cancelRun(id) {
  await api(`/api/v1/control-center/runs/${id}/cancel`, { method: 'POST' });
}
