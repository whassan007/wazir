import { renderSankeyView } from '/control-center/viz-sankey.js';
import { renderUniverseView } from '/control-center/viz-universe.js';
import { renderOperationsView, renderRunsReplayView, renderAgentGraphView } from '/control-center/views-operations.js';
import {
  renderFleetView,
  renderModelsView,
  renderEndpointsView,
  renderContextView,
  renderAdaptersView,
  renderAnalyticsView,
  renderOptimizationView,
  renderAnalystView,
  renderReportsView,
  renderSetupView,
} from '/control-center/views-observatories.js';
import { renderWorkflowStudioView } from '/control-center/views-studio.js';
import { renderFleetLogsView, renderFleetLifecycleView } from '/control-center/views-fleet-ops.js';
import { renderShatranjView } from '/control-center/views-shatranj.js';
import { renderRaqibView } from '/control-center/views-raqib.js';
import { renderQualificationView } from '/control-center/views-qualification.js';
import { createTextScaleControl } from '/text-scale.js';
import { renderMiDumpView } from '/control-center/views-mi-dump.js';
import { renderMiDiagnosticsView } from '/control-center/views-mi-timeline.js';
import {
  renderMiControlView,
  renderMiIncidentsView,
  renderMiSubagentsView,
  renderMiPatternsView,
  renderMiRecoveryView,
} from '/control-center/views-mission-intelligence.js';
import { initAskWazirPanel, openAskWazir, renderInspectorWithTabs } from '/control-center/ask-wazir-panel.js';

const miRail = [
  { id: 'mi-control', label: 'Mission Control' },
  { id: 'mi-diagnostics', label: 'Mission Diagnostics' },
  { id: 'mi-incidents', label: 'Incident Center' },
  { id: 'mi-dump', label: 'Dump & Diagnose' },
  { id: 'mi-subagents', label: 'Subagent Intelligence' },
  { id: 'mi-patterns', label: 'Failure Patterns' },
  { id: 'mi-recovery', label: 'Recovery Center' },
];

const rail = [
  { id: 'shatranj', label: 'WAEL AI OS (Shatranj)' },
  { id: 'intelligence', label: 'Execution Flow' },
  { id: 'universe', label: 'Fleet Universe' },
  { id: 'fleet', label: 'Fleet' },
  { id: 'operations', label: 'Operations' },
  { id: 'raqib', label: 'Incident Centre' },
  { id: 'qualification', label: 'Qualification Center' },
  { id: 'replay', label: 'Runs & Replay' },
  { id: 'agent-graph', label: 'Agent Graph' },
  { id: 'models', label: 'Models' },
  { id: 'endpoints', label: 'Endpoints' },
  { id: 'context', label: 'Context' },
  { id: 'adapters', label: 'Adapters' },
  { id: 'studio', label: 'Workflow Studio' },
  { id: 'analytics', label: 'Analytics' },
  { id: 'optimization', label: 'Optimization Lab' },
  { id: 'analyst', label: 'AI Analyst' },
  { id: 'reports', label: 'Reports' },
  { id: 'logs', label: 'LLM Logs' },
  { id: 'lifecycle', label: 'Updates & Models' },
  { id: 'setup', label: 'Setup & Providers' },
];

let currentView = 'intelligence';
let currentParams = {};
let theme = localStorage.getItem('wazir_theme') || 'dark';
let inspectorData = null;
let renderSeq = 0;

const views = {
  'mi-control': renderMiControlView,
  'mi-diagnostics': renderMiDiagnosticsView,
  'mi-incidents': renderMiIncidentsView,
  'mi-dump': renderMiDumpView,
  'mi-subagents': renderMiSubagentsView,
  'mi-patterns': renderMiPatternsView,
  'mi-recovery': renderMiRecoveryView,
  intelligence: renderSankeyView,
  universe: renderUniverseView,
  fleet: renderFleetView,
  operations: renderOperationsView,
  raqib: renderRaqibView,
  qualification: renderQualificationView,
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
  logs: renderFleetLogsView,
  lifecycle: renderFleetLifecycleView,
  setup: renderSetupView,
};

function api(path, opts = {}) {
  const token = localStorage.getItem('wazir_api_token');
  const headers = { ...(opts.headers || {}) };
  if (token) {
    headers.Authorization = `Bearer ${token}`;
  }

  return fetch(`${location.origin}${path}`, {
    ...opts,
    headers,
  }).then(async (response) => {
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
  if (document.getElementById('cc-auth-bar')) return;
  const bar = document.createElement('div');
  bar.id = 'cc-auth-bar';
  bar.className = 'cc-auth-bar';

  const input = document.createElement('input');
  input.type = 'password';
  input.id = 'token-input';
  input.placeholder = 'Enter API token';
  input.style.padding = '6px 8px';

  const saveBtn = document.createElement('button');
  saveBtn.className = 'btn btn-primary btn-sm';
  saveBtn.type = 'button';
  saveBtn.textContent = 'Save';
  saveBtn.addEventListener('click', () => {
    localStorage.setItem('wazir_api_token', input.value.trim());
    bar.remove();
    renderView(currentView, currentParams);
  });

  const closeBtn = document.createElement('button');
  closeBtn.className = 'btn btn-sm';
  closeBtn.type = 'button';
  closeBtn.textContent = 'Dismiss';
  closeBtn.addEventListener('click', () => bar.remove());

  bar.append(input, saveBtn, closeBtn);
  document.body.appendChild(bar);
  input.focus();
}

function setInspector(title, data) {
  inspectorData = { title, data };
  renderInspector();
}

function renderInspector() {
  const inspector = document.getElementById('cc-inspector');
  if (!inspector) return;
  renderInspectorWithTabs(inspector, inspectorData);
}

function renderSidebar() {
  const sidebar = document.getElementById('cc-sidebar');
  if (!sidebar) return;
  sidebar.innerHTML = '';

  const miGroup = document.createElement('div');
  miGroup.className = 'rail-group-label';
  miGroup.textContent = 'Mission Intelligence';
  sidebar.appendChild(miGroup);

  for (const item of miRail) {
    const el = document.createElement('div');
    el.className = `rail-item${item.id === currentView ? ' active' : ''}`;
    el.textContent = item.label;
    el.dataset.viewId = item.id;
    el.addEventListener('click', () => navigate(item.id));
    sidebar.appendChild(el);
  }

  const fleetGroup = document.createElement('div');
  fleetGroup.className = 'rail-group-label';
  fleetGroup.textContent = 'Fleet & Studio';
  sidebar.appendChild(fleetGroup);

  for (const item of rail) {
    const el = document.createElement('div');
    el.className = `rail-item${item.id === currentView ? ' active' : ''}`;
    el.textContent = item.label;
    el.dataset.viewId = item.id;
    el.addEventListener('click', () => navigate(item.id));
    sidebar.appendChild(el);
  }
}

function renderCommandBar() {
  const topbar = document.getElementById('cc-topbar');
  if (!topbar) return;
  topbar.innerHTML = '';

  const title = document.createElement('h1');
  title.id = 'cc-view-title';
  title.style.margin = '0';
  title.style.fontSize = '16px';
  const currentMeta = [...miRail, ...rail].find((r) => r.id === currentView);
  title.textContent = currentMeta ? currentMeta.label : currentView;

  const actions = document.createElement('div');
  actions.style.display = 'flex';
  actions.style.gap = '8px';
  actions.style.alignItems = 'center';

  const textScaleCtrl = createTextScaleControl({ mode: 'rem' });

  const askWazirBtn = document.createElement('button');
  askWazirBtn.className = 'btn btn-sm';
  askWazirBtn.type = 'button';
  askWazirBtn.textContent = 'Ask Wazir';
  askWazirBtn.addEventListener('click', () => openAskWazir());

  const inspectorBtn = document.createElement('button');
  inspectorBtn.className = 'btn btn-sm';
  inspectorBtn.type = 'button';
  inspectorBtn.textContent = 'Inspector';
  inspectorBtn.addEventListener('click', () => {
    document.querySelector('.studio-shell')?.classList.toggle('inspector-collapsed');
  });

  const cmdkBtn = document.createElement('button');
  cmdkBtn.id = 'cmd-k';
  cmdkBtn.className = 'btn btn-sm';
  cmdkBtn.type = 'button';
  cmdkBtn.textContent = 'Cmd+K';
  cmdkBtn.addEventListener('click', toggleCommandPalette);

  const themeBtn = document.createElement('button');
  themeBtn.className = 'btn btn-sm';
  themeBtn.type = 'button';
  themeBtn.textContent = 'Theme';
  themeBtn.addEventListener('click', toggleTheme);

  const refreshBtn = document.createElement('button');
  refreshBtn.className = 'btn btn-sm';
  refreshBtn.type = 'button';
  refreshBtn.textContent = 'Refresh';
  refreshBtn.addEventListener('click', () => renderView(currentView, currentParams));

  actions.append(textScaleCtrl.element, askWazirBtn, inspectorBtn, cmdkBtn, themeBtn, refreshBtn);
  topbar.append(title, actions);
}

function applyTheme() {
  document.documentElement.setAttribute('data-theme', theme);
  document.body.className = theme;
}

function toggleTheme() {
  theme = theme === 'light' ? 'dark' : 'light';
  localStorage.setItem('wazir_theme', theme);
  applyTheme();
}

function navigate(view, params = {}) {
  renderView(view, params);
}

async function renderView(view, params = {}) {
  const resolvedView = views[view] ? view : 'intelligence';
  currentView = resolvedView;
  currentParams = params || {};

  renderSidebar();
  const titleEl = document.getElementById('cc-view-title');
  if (titleEl) {
    const meta = [...miRail, ...rail].find((r) => r.id === resolvedView);
    titleEl.textContent = meta ? meta.label : resolvedView;
  }

  const container = document.getElementById('cc-main');
  if (!container) return;
  container.innerHTML = '';

  const seq = ++renderSeq;
  try {
    await views[resolvedView](container, { api, setInspector, navigate, params: currentParams });
  } catch (err) {
    if (seq !== renderSeq) return;
    const card = document.createElement('div');
    card.className = 'chart-card';
    const p = document.createElement('p');
    p.style.color = 'var(--accent-red)';
    p.textContent = `View failed to load: ${err?.message || err}`;
    card.appendChild(p);
    container.innerHTML = '';
    container.appendChild(card);
  }
}

function closeCommandPalette() {
  const backdrop = document.getElementById('cc-cmdk');
  if (!backdrop) return;
  backdrop.style.display = 'none';
  backdrop.innerHTML = '';
}

function toggleCommandPalette() {
  const backdrop = document.getElementById('cc-cmdk');
  if (!backdrop) return;
  if (backdrop.style.display !== 'none') {
    closeCommandPalette();
    return;
  }

  backdrop.style.display = 'block';
  backdrop.innerHTML = '';

  const modal = document.createElement('div');
  modal.className = 'cmdk-modal';

  const input = document.createElement('input');
  input.type = 'text';
  input.id = 'palette-input';
  input.placeholder = 'Type to search views...';
  input.style.width = '100%';
  input.style.padding = '8px 10px';

  const list = document.createElement('ul');
  list.id = 'palette-list';
  list.className = 'cc-cmdk-list';

  const globalActions = [
    { id: 'action:diagnose', label: 'Diagnose Current Mission', run: () => navigate('mi-diagnostics') },
    { id: 'action:import-dump', label: 'Import Diagnostic Dump', run: () => navigate('mi-dump') },
    { id: 'action:failed-subagents', label: 'Investigate Failed Subagents', run: () => navigate('mi-subagents') },
    { id: 'action:postmortem', label: 'Generate Mission Postmortem', run: () => navigate('mi-diagnostics', { section: 'postmortem' }) },
    { id: 'action:ask-wazir', label: 'Ask Wazir', run: () => openAskWazir() },
  ];

  const renderMatches = (query) => {
    const q = query.trim().toLowerCase();
    list.innerHTML = '';
    for (const act of globalActions) {
      if (!q || act.label.toLowerCase().includes(q)) {
        const li = document.createElement('li');
        li.className = 'cc-cmdk-item';
        li.textContent = `⚡ ${act.label}`;
        li.addEventListener('click', () => {
          closeCommandPalette();
          act.run();
        });
        list.appendChild(li);
      }
    }
    const matches = [...miRail, ...rail].filter(
      (item) => item.id.includes(q) || item.label.toLowerCase().includes(q),
    );
    for (const item of matches) {
      const li = document.createElement('li');
      li.className = 'cc-cmdk-item';
      li.textContent = `${item.label} (${item.id})`;
      li.addEventListener('click', () => {
        closeCommandPalette();
        navigate(item.id);
      });
      list.appendChild(li);
    }
  };

  input.addEventListener('input', () => renderMatches(input.value));
  input.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') {
      closeCommandPalette();
    } else if (e.key === 'Enter') {
      const first = list.querySelector('.cc-cmdk-item');
      first?.click();
    }
  });

  modal.append(input, list);
  backdrop.appendChild(modal);
  backdrop.addEventListener('click', (e) => {
    if (e.target === backdrop) closeCommandPalette();
  });

  renderMatches('');
  input.focus();
}

function init() {
  initAskWazirPanel({ api });
  window.addEventListener('mi:rerender-inspector', renderInspector);
  applyTheme();
  renderCommandBar();
  renderSidebar();
  renderInspector();
  renderView(currentView);

  document.addEventListener('keydown', (e) => {
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k') {
      e.preventDefault();
      toggleCommandPalette();
    } else if (e.key === 'Escape') {
      closeCommandPalette();
    }
  });
}

init();
