import { renderTopologyView } from '/control-center/topology.js';
import {
  renderFleetView,
  renderModelsView,
  renderEndpointsView,
  renderContextView,
  renderAdaptersView,
  renderOperationsView,
} from '/control-center/views-infra.js';
import {
  renderMissionView,
  renderPatternsView,
  renderConfigsView,
  renderAnalyticsView,
  renderOptimizationView,
  renderAnalystView,
  renderReportsView,
} from '/control-center/views-orch-intel.js';

const NAV = [
  { group: 'Operations', items: [['mission', 'Mission Control'], ['fleet', 'Fleet Overview'], ['operations', 'Live Operations'], ['topology', 'Topology Graph']] },
  { group: 'Infrastructure', items: [['models', 'Models Matrix'], ['endpoints', 'Endpoints'], ['context', 'Context Observatory'], ['adapters', 'Adapter Observatory']] },
  { group: 'Orchestration', items: [['patterns', 'Execution Patterns'], ['configs', 'Config Registry']] },
  { group: 'Intelligence', items: [['analytics', 'Performance History'], ['optimization', 'Optimization Center'], ['analyst', 'AI Analyst'], ['reports', 'Reports']] },
];

const state = { view: 'fleet', overview: null, machines: [], endpoints: [], models: [], runs: [] };

async function api(path, opts = {}) {
  const res = await fetch(path, {
    headers: { 'Content-Type': 'application/json', ...(opts.headers || {}) },
    ...opts,
  });
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  return res.json();
}

function logFeed(msg) {
  const el = document.getElementById('cc-feed');
  const line = document.createElement('div');
  line.textContent = `[${new Date().toLocaleTimeString()}] ${msg}`;
  el.prepend(line);
}

function showInspector(title, data) {
  document.getElementById('cc-inspector').innerHTML = `
    <h3 style="margin-top:0;">${title}</h3>
    <pre style="white-space:pre-wrap;font-size:12px;color:var(--cc-muted);">${JSON.stringify(data, null, 2)}</pre>
  `;
}

function renderSidebar() {
  const sb = document.getElementById('cc-sidebar');
  sb.innerHTML = NAV.map(g => `
    <div class="cc-nav-group">
      <div class="cc-nav-title">${g.group}</div>
      ${g.items.map(([id, label]) => `<button class="cc-nav-btn ${state.view === id ? 'active' : ''}" data-view="${id}">${label}</button>`).join('')}
    </div>
  `).join('');
  sb.querySelectorAll('[data-view]').forEach(btn => {
    btn.onclick = () => {
      state.view = btn.dataset.view;
      history.pushState({}, '', `/control-center/${state.view}`);
      renderSidebar();
      renderMain();
    };
  });
}

async function refreshData() {
  const [overview, fleet, modelsRes, runsRes] = await Promise.all([
    api('/api/v1/control-center/overview'),
    api('/api/v1/control-center/fleet'),
    api('/api/v1/control-center/models'),
    api('/api/v1/control-center/runs'),
  ]);
  state.overview = overview;
  state.machines = fleet.machines || [];
  state.endpoints = fleet.endpoints || [];
  state.models = modelsRes.models || [];
  state.runs = runsRes.runs || [];
}

async function renderMain() {
  const main = document.getElementById('cc-main');
  const map = {
    fleet: () => renderFleetView(main, state, api, showInspector),
    models: () => renderModelsView(main, state, api, showInspector),
    endpoints: () => renderEndpointsView(main, state, api, showInspector),
    context: () => renderContextView(main, state, api),
    adapters: () => renderAdaptersView(main, state, api),
    operations: () => renderOperationsView(main, state, api, refreshData),
    topology: () => renderTopologyView(main, state, api, n => showInspector(n.label, n)),
    mission: () => renderMissionView(main, state, api, refreshData),
    patterns: () => renderPatternsView(main, state, api),
    configs: () => renderConfigsView(main, state, api),
    analytics: () => renderAnalyticsView(main, state, api),
    optimization: () => renderOptimizationView(main, state, api),
    analyst: () => renderAnalystView(main, state, api),
    reports: () => renderReportsView(main, state, api),
  };
  await (map[state.view] || map.fleet)();
}

function connectSse() {
  const badge = document.getElementById('sse-badge');
  const es = new EventSource('/api/v1/control-center/events');
  es.onopen = () => { badge.textContent = 'Live SSE'; };
  es.onerror = () => { badge.textContent = 'Reconnecting…'; };
  for (const evt of ['fleet.discovered', 'endpoint.tested', 'run.created', 'run.completed', 'run.failed']) {
    es.addEventListener(evt, async e => {
      logFeed(`${evt}: ${e.data.slice(0, 120)}`);
      await refreshData();
      await renderMain();
    });
  }
}

document.getElementById('discover-btn').onclick = async () => {
  logFeed('Discovering fleet...');
  await api('/api/v1/control-center/fleet/discover', { method: 'POST', body: JSON.stringify({ probeInference: false }) });
  await refreshData();
  await renderMain();
};

(async () => {
  const seg = location.pathname.split('/').filter(Boolean)[1];
  if (seg) state.view = seg;
  renderSidebar();
  await refreshData();
  await renderMain();
  connectSse();
})();
