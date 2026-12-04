import { renderSankeyView } from '/control-center/viz-sankey.js';
import { renderUniverseView } from '/control-center/viz-universe.js';
import { renderOperationsView, renderRunsReplayView, renderAgentGraphView } from '/control-center/views-operations.js';
import { renderFleetView, renderModelsView, renderEndpointsView, renderContextView, renderAdaptersView, renderAnalyticsView, renderOptimizationView, renderAnalystView, renderReportsView, renderSetupView } from '/control-center/views-observatories.js';
import { renderWorkflowStudioView } from '/control-center/views-studio.js';

const rail = [
  'intelligence',
  'universe',
  'fleet',
  'operations',
  'replay',
  'agent-graph',
  'models',
  'endpoints',
  'context',
  'adapters',
  'studio',
  'analytics',
  'optimization',
  'analyst',
  'reports',
  'setup'
];

let currentView = 'intelligence';
let theme = localStorage.getItem('wazir_theme') || 'dark';
let inspectorData = null;

const views = {
  intelligence: renderSankeyView,
  universe: renderUniverseView,
  fleet: renderFleetView,
  operations: renderOperationsView,
  replay: renderRunsReplayView,
  'agent-graph': renderAgentGraphView,
  models: renderModelsView,
  endpoints: renderEndpointsView,
  context: renderContextView,
  adapters: renderAdaptersView,
  studio: renderWorkflowStudioView,
  analytics: renderAnalyticsView,
  optimization: renderOptimizationView,
  analyst: renderAnalystView,
  reports: renderReportsView,
  setup: renderSetupView
};

function api(path, opts = {}) {
  const token = localStorage.getItem('wazir_api_token');
  const headers = { ...opts.headers };
  
  if (token) {
    headers['Authorization'] = `Bearer ${token}`;
  }
  
  return fetch(`${location.origin}${path}`, {
    ...opts,
    headers
  }).then(async response => {
    if (response.status === 401) {
      showAuthPrompt();
      throw new Error('Unauthorized');
    }
    let body;
    try {
      body = await response.json();
    } catch {
      body = null;
    }
    if (!response.ok) {
      throw new Error(body?.error || `Request failed (${response.status})`);
    }
    return body;
  });
}

function showAuthPrompt() {
  const authBar = document.getElementById('cc-auth-bar');
  if (!authBar) {
    const bar = document.createElement('div');
    bar.id = 'cc-auth-bar';
    bar.innerHTML = `
      <input type="password" id="token-input" placeholder="Enter API token">
      <button onclick="saveToken()">Save</button>
    `;
    document.body.appendChild(bar);
  }
}

function saveToken() {
  const token = document.getElementById('token-input').value;
  localStorage.setItem('wazir_api_token', token);
  document.getElementById('cc-auth-bar').remove();
}

function setInspector(title, data) {
  inspectorData = { title, data };
  renderInspector();
}

function renderInspector() {
  const inspector = document.getElementById('inspector');
  if (!inspector) return;
  
  if (inspectorData) {
    inspector.innerHTML = `
      <h3>${inspectorData.title}</h3>
      <pre>${JSON.stringify(inspectorData.data, null, 2)}</pre>
    `;
  } else {
    inspector.innerHTML = '';
  }
}

function renderCommandBar() {
  const commandBar = document.createElement('div');
  commandBar.id = 'command-bar';
  commandBar.innerHTML = `
    <h1>${currentView}</h1>
    <button id="cmd-k">Cmd+K</button>
    <button onclick="toggleTheme()">Theme</button>
    <button onclick="refreshView()">Refresh</button>
  `;
  document.body.appendChild(commandBar);
}

function toggleTheme() {
  theme = theme === 'light' ? 'dark' : 'light';
  localStorage.setItem('wazir_theme', theme);
  document.documentElement.setAttribute('data-theme', theme);
  document.body.className = theme;
}

function refreshView() {
  renderView(currentView);
}

function renderView(view) {
  currentView = view;
  const container = document.getElementById('app-container');
  if (container) {
    container.innerHTML = '';
    views[view](container, { api, setInspector });
  }
  document.querySelector('#command-bar h1').textContent = view;
}

function showCommandPalette() {
  const palette = document.createElement('div');
  palette.id = 'command-palette';
  palette.innerHTML = `
    <input type="text" id="palette-input" placeholder="Type to search views...">
    <ul id="palette-list"></ul>
  `;
  document.body.appendChild(palette);
  
  const input = document.getElementById('palette-input');
  const list = document.getElementById('palette-list');
  
  input.addEventListener('input', () => {
    const query = input.value.toLowerCase();
    list.innerHTML = rail
      .filter(view => view.includes(query))
      .map(view => `<li onclick="selectView('${view}')">${view}</li>`)
      .join('');
  });
  
  document.addEventListener('keydown', (e) => {
    if ((e.metaKey || e.ctrlKey) && e.key === 'k') {
      e.preventDefault();
      input.focus();
    }
  });
}

function selectView(view) {
  renderView(view);
  document.getElementById('command-palette').remove();
}

function init() {
  const appContainer = document.createElement('div');
  appContainer.id = 'app-container';
  document.body.appendChild(appContainer);
  
  const inspector = document.createElement('div');
  inspector.id = 'inspector';
  document.body.appendChild(inspector);
  
  renderCommandBar();
  renderView(currentView);
  
  document.addEventListener('keydown', (e) => {
    if ((e.metaKey || e.ctrlKey) && e.key === 'k') {
      e.preventDefault();
      showCommandPalette();
    }
  });
}

init();
