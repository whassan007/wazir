function escHtml(value) {
  return String(value ?? '').replace(/[&<>"']/g, (ch) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  }[ch]));
}

export async function renderFleetLogsView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><p>Loading LLM Logs…</p></div>`;

  let state = { machineId: 'all', runtime: 'all', level: 'all', search: '' };
  let data;
  try {
    data = await ctx.api('/api/v1/control-center/fleet/logs');
  } catch (err) {
    container.innerHTML = `<div class="chart-card"><p style="color:var(--accent-red);">Failed to load LLM Logs: ${escHtml(err?.message || err)}</p></div>`;
    return;
  }

  const draw = () => {
    const logs = data?.logs || [];
    const stats = data?.stats || { total: 0, byLevel: {}, byMachine: {} };
    const machines = Object.keys(stats.byMachine || {});

    container.innerHTML = `
      <div class="kpi-strip">
        <div class="kpi-card"><div>Total Logs</div><strong>${escHtml(stats.total ?? 0)}</strong></div>
        <div class="kpi-card"><div>Errors</div><strong style="color:var(--accent-red);">${escHtml(stats.byLevel?.error ?? 0)}</strong></div>
        <div class="kpi-card"><div>Warnings</div><strong style="color:var(--accent-orange);">${escHtml(stats.byLevel?.warn ?? 0)}</strong></div>
        <div class="kpi-card"><div>Machines</div><strong>${escHtml(machines.length)}</strong></div>
      </div>
      <div class="chart-card" style="margin-top:12px;">
        <div style="display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;">
          <h2 style="margin:0;">Multi-Machine LLM Server Logs</h2>
          <div style="display:flex;gap:8px;align-items:center;flex-wrap:wrap;">
            <label style="font-size:12px;"><input type="checkbox" id="logs-include-remote" checked> Include Remote SSH</label>
            <button id="logs-collect-btn" class="btn btn-primary btn-sm" type="button">Collect Logs</button>
          </div>
        </div>
        <div style="display:flex;gap:8px;margin-top:10px;flex-wrap:wrap;">
          <select id="logs-machine" class="btn btn-sm">
            <option value="all">All Machines</option>
            ${machines.map((m) => `<option value="${escHtml(m)}" ${state.machineId === m ? 'selected' : ''}>${escHtml(m)}</option>`).join('')}
          </select>
          <select id="logs-runtime" class="btn btn-sm">
            <option value="all">All Runtimes</option>
            ${['ollama', 'lmstudio', 'mlx', 'vllm', 'llamacpp', 'wazir'].map((r) => `<option value="${r}" ${state.runtime === r ? 'selected' : ''}>${r}</option>`).join('')}
          </select>
          <select id="logs-level" class="btn btn-sm">
            <option value="all">All Levels</option>
            ${['error', 'warn', 'info'].map((l) => `<option value="${l}" ${state.level === l ? 'selected' : ''}>${l}</option>`).join('')}
          </select>
          <input id="logs-search" type="text" style="flex:1;min-width:180px;padding:6px;" placeholder="Search message, model, category..." value="${escHtml(state.search)}">
          <button id="logs-filter-btn" class="btn btn-sm" type="button">Filter</button>
        </div>
        <div id="logs-status" style="margin-top:8px;font-size:12px;color:var(--text-secondary);"></div>
        <div style="max-height:480px;overflow:auto;margin-top:10px;">
          <table style="width:100%;border-collapse:collapse;font-size:12px;">
            <thead>
              <tr><th style="text-align:left;">Time</th><th style="text-align:left;">Machine</th><th style="text-align:left;">Runtime</th><th style="text-align:left;">Level</th><th style="text-align:left;">Message</th></tr>
            </thead>
            <tbody>
              ${logs.map((l, idx) => `
                <tr data-log-idx="${idx}" style="cursor:pointer;">
                  <td style="white-space:nowrap;">${escHtml(String(l.timestamp || '').slice(0, 19))}</td>
                  <td>${escHtml(l.machine_id)}</td>
                  <td>${escHtml(l.runtime)}</td>
                  <td><span class="pill ${l.level === 'error' ? 'severity-critical' : l.level === 'warn' ? 'severity-high' : ''}">${escHtml(l.level)}</span></td>
                  <td style="font-family:monospace;font-size:11px;">${escHtml(l.message)}</td>
                </tr>
              `).join('')}
            </tbody>
          </table>
        </div>
      </div>
    `;

    container.querySelectorAll('tr[data-log-idx]').forEach((row) => {
      row.addEventListener('click', () => {
        const entry = logs[Number(row.dataset.logIdx)];
        if (entry) ctx.setInspector(`${entry.machine_id} · ${entry.runtime}`, entry);
      });
    });

    const applyFilter = async () => {
      state.machineId = container.querySelector('#logs-machine').value;
      state.runtime = container.querySelector('#logs-runtime').value;
      state.level = container.querySelector('#logs-level').value;
      state.search = container.querySelector('#logs-search').value;
      const q = new URLSearchParams(state);
      data = await ctx.api(`/api/v1/control-center/fleet/logs?${q.toString()}`);
      draw();
    };

    container.querySelector('#logs-filter-btn')?.addEventListener('click', applyFilter);
    container.querySelector('#logs-collect-btn')?.addEventListener('click', async () => {
      const btn = container.querySelector('#logs-collect-btn');
      const statusEl = container.querySelector('#logs-status');
      const includeRemote = Boolean(container.querySelector('#logs-include-remote')?.checked);
      btn.disabled = true;
      btn.textContent = 'Collecting…';
      try {
        const res = await ctx.api('/api/v1/control-center/fleet/logs/collect', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ includeRemote }),
        });
        data = await ctx.api('/api/v1/control-center/fleet/logs');
        draw();
        const s2 = container.querySelector('#logs-status');
        if (s2) s2.textContent = `Collected ${res.ingestedCount} entries across ${res.machinesScanned} machine(s).`;
      } catch (err) {
        if (statusEl) statusEl.innerHTML = `<span style="color:var(--accent-red);">Collection failed: ${escHtml(err?.message || err)}</span>`;
        btn.disabled = false;
        btn.textContent = 'Collect Logs';
      }
    });
  };

  draw();
}

export async function renderFleetLifecycleView(container, ctx) {
  container.innerHTML = `<div class="chart-card"><p>Loading Updates &amp; Models…</p></div>`;

  let currency;
  let opsData = { operations: [], audit: [] };
  try {
    [currency, opsData] = await Promise.all([
      ctx.api('/api/v1/control-center/fleet/currency'),
      ctx.api('/api/v1/control-center/fleet/operations'),
    ]);
  } catch (err) {
    container.innerHTML = `<div class="chart-card"><p style="color:var(--accent-red);">Failed to load lifecycle view: ${escHtml(err?.message || err)}</p></div>`;
    return;
  }

  const pollOperation = async (job, outputEl) => {
    const renderJob = (j) => {
      if (!outputEl) return;
      const failed = j.status === 'failed';
      outputEl.innerHTML = `<div class="terminal-output ${failed ? 'failed' : ''}">${escHtml(j.action)} on ${escHtml(j.machineId)} (${escHtml(j.status)} · ${escHtml(j.progressPct)}%)\n${escHtml(j.progressStatus)}\n${escHtml(j.stdout || '')}${j.stderr ? `\n${escHtml(j.stderr)}` : ''}</div>`;
    };
    renderJob(job);
    let current = job;
    while (current.status === 'running') {
      await new Promise((r) => setTimeout(r, 1000));
      if (!container.isConnected) return;
      try {
        current = await ctx.api(`/api/v1/control-center/fleet/operations/${encodeURIComponent(current.jobId)}`);
        renderJob(current);
      } catch {
        break;
      }
    }
  };

  const draw = () => {
    const sum = currency?.summary || {};
    const servers = currency?.servers || [];
    const models = currency?.models || [];
    const suggestions = currency?.suggestions || [];
    const machines = Array.from(new Set(servers.map((s) => s.machineId)));

    container.innerHTML = `
      <div class="kpi-strip">
        <div class="kpi-card"><div>Servers Checked</div><strong>${escHtml(sum.totalServers ?? 0)}</strong></div>
        <div class="kpi-card"><div>Outdated Servers</div><strong style="color:var(--accent-orange);">${escHtml(sum.outdatedServers ?? 0)}</strong></div>
        <div class="kpi-card"><div>Outdated Models</div><strong style="color:var(--accent-orange);">${escHtml(sum.outdatedModels ?? 0)}</strong></div>
        <div class="kpi-card"><div>Suggested Models</div><strong style="color:var(--accent-cyan);">${escHtml(sum.suggestionsCount ?? 0)}</strong></div>
      </div>

      <div class="chart-card" style="margin-top:12px;display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;">
        <h2 style="margin:0;">Server &amp; Model Lifecycle Control</h2>
        <button id="lc-check-online-btn" class="btn btn-primary btn-sm" type="button">Check Upstream Versions &amp; Digests</button>
      </div>

      <div id="lc-active-op" style="margin-top:8px;"></div>

      <div class="chart-card" style="margin-top:12px;">
        <h3 style="margin-top:0;">Server Runtime Versions (${servers.length})</h3>
        <table style="width:100%;border-collapse:collapse;font-size:12px;">
          <thead><tr><th style="text-align:left;">Machine</th><th>Runtime</th><th>Installed</th><th>Latest</th><th>Status</th><th>Actions</th></tr></thead>
          <tbody>
            ${servers.map((s) => `
              <tr>
                <td>${escHtml(s.machineName)}</td>
                <td>${escHtml(s.runtime)}</td>
                <td>${escHtml(s.installedVersion || 'unknown')}</td>
                <td>${escHtml(s.latestVersion || 'n/a')}</td>
                <td><span class="pill ${s.status === 'outdated' ? 'severity-high' : s.status === 'unreachable' ? 'severity-critical' : ''}">${escHtml(s.status)}</span></td>
                <td style="display:flex;gap:6px;">
                  <button class="btn btn-sm" data-srv-dryrun="${escHtml(s.machineId)}" data-runtime="${escHtml(s.runtime)}" type="button">Dry Run</button>
                  <button class="btn btn-sm btn-primary" data-srv-upgrade="${escHtml(s.machineId)}" data-runtime="${escHtml(s.runtime)}" type="button">Upgrade</button>
                </td>
              </tr>
            `).join('')}
          </tbody>
        </table>
      </div>

      <div class="chart-card" style="margin-top:12px;">
        <h3 style="margin-top:0;">Installed Models (${models.length})</h3>
        <table style="width:100%;border-collapse:collapse;font-size:12px;">
          <thead><tr><th style="text-align:left;">Machine</th><th style="text-align:left;">Model</th><th>Status</th><th>Upgrade Target</th><th>Actions</th></tr></thead>
          <tbody>
            ${models.map((m) => `
              <tr>
                <td>${escHtml(m.machineName)}</td>
                <td>${escHtml(m.modelName)}</td>
                <td><span class="pill ${m.status !== 'up_to_date' ? 'severity-high' : ''}">${escHtml(m.status)}</span></td>
                <td>${escHtml(m.recommendedUpgrade || '—')}</td>
                <td style="display:flex;gap:6px;flex-wrap:wrap;">
                  <button class="btn btn-sm" data-mdl-op="update" data-machine="${escHtml(m.machineId)}" data-model="${escHtml(m.modelName)}" type="button">Update</button>
                  ${m.recommendedUpgrade ? `<button class="btn btn-sm btn-primary" data-mdl-op="upgrade" data-machine="${escHtml(m.machineId)}" data-model="${escHtml(m.modelName)}" data-target="${escHtml(m.recommendedUpgrade)}" type="button">Upgrade</button>` : ''}
                  <button class="btn btn-sm btn-danger" data-mdl-op="remove" data-machine="${escHtml(m.machineId)}" data-model="${escHtml(m.modelName)}" type="button">Remove</button>
                </td>
              </tr>
            `).join('')}
          </tbody>
        </table>
      </div>

      <div class="chart-card" style="margin-top:12px;">
        <h3 style="margin-top:0;">Suggested New Models (${suggestions.length})</h3>
        <div style="display:grid;grid-template-columns:repeat(auto-fill,minmax(280px,1fr));gap:10px;">
          ${suggestions.slice(0, 9).map((sg) => `
            <div style="padding:10px;border:1px solid rgba(148,163,184,0.2);border-radius:8px;">
              <div style="display:flex;justify-content:space-between;gap:6px;">
                <strong>${escHtml(sg.modelId)}</strong>
                <span class="pill">${escHtml(sg.fitStatus)}</span>
              </div>
              <div style="font-size:12px;color:var(--text-secondary);margin:4px 0;">${escHtml(sg.machineName)} · ${escHtml(sg.category)} · ${escHtml(sg.fitReason)}</div>
              <div style="font-size:12px;margin-bottom:8px;">${escHtml(sg.rationale)}</div>
              <button class="btn btn-sm btn-primary" data-mdl-op="pull" data-machine="${escHtml(sg.machineId)}" data-model="${escHtml(sg.modelId)}" type="button">Install</button>
            </div>
          `).join('')}
        </div>
      </div>

      <div class="chart-card" style="margin-top:12px;">
        <h3 style="margin-top:0;">Manual Remote Model Instruction</h3>
        <div style="display:flex;gap:8px;flex-wrap:wrap;">
          <select id="lc-manual-machine" class="btn btn-sm">
            ${machines.map((m) => `<option value="${escHtml(m)}">${escHtml(m)}</option>`).join('')}
          </select>
          <select id="lc-manual-action" class="btn btn-sm">
            <option value="pull">pull</option>
            <option value="update">update</option>
            <option value="upgrade">upgrade</option>
            <option value="remove">remove</option>
          </select>
          <input id="lc-manual-model" type="text" style="flex:1;min-width:160px;padding:6px;" placeholder="Model name (e.g. qwen3-coder:30b)">
          <input id="lc-manual-target" type="text" style="flex:1;min-width:160px;padding:6px;" placeholder="Target model (for upgrade)">
          <button id="lc-manual-submit" class="btn btn-primary btn-sm" type="button">Run</button>
        </div>
      </div>

      <div class="chart-card" style="margin-top:12px;">
        <h3 style="margin-top:0;">Recent Audit Trail (${(opsData.audit || []).length})</h3>
        <table style="width:100%;border-collapse:collapse;font-size:12px;">
          <thead><tr><th style="text-align:left;">Time</th><th style="text-align:left;">Action</th><th style="text-align:left;">Machine</th><th style="text-align:left;">Model/Runtime</th><th style="text-align:left;">Status</th></tr></thead>
          <tbody>
            ${(opsData.audit || []).slice(0, 15).map((a) => `
              <tr>
                <td>${escHtml(String(a.created_at || '').slice(0, 19))}</td>
                <td>${escHtml(a.action)}</td>
                <td>${escHtml(a.target_machine)}</td>
                <td>${escHtml(a.target_model || a.runtime || '-')}</td>
                <td><span class="pill">${escHtml(a.status)}</span></td>
              </tr>
            `).join('')}
          </tbody>
        </table>
      </div>
    `;

    const activeOpEl = container.querySelector('#lc-active-op');

    container.querySelector('#lc-check-online-btn')?.addEventListener('click', async () => {
      const btn = container.querySelector('#lc-check-online-btn');
      btn.disabled = true;
      btn.textContent = 'Checking…';
      try {
        currency = await ctx.api('/api/v1/control-center/fleet/currency?online=1');
        draw();
      } catch (err) {
        if (activeOpEl) activeOpEl.innerHTML = `<div class="terminal-output failed">${escHtml(err?.message || err)}</div>`;
        btn.disabled = false;
        btn.textContent = 'Check Upstream Versions & Digests';
      }
    });

    const runModelOp = async (payload) => {
      try {
        const job = await ctx.api('/api/v1/control-center/fleet/models/manage', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(payload),
        });
        await pollOperation(job, activeOpEl);
      } catch (err) {
        if (activeOpEl) {
          activeOpEl.innerHTML = `<div class="terminal-output failed">${escHtml(err?.message || err)}</div>`;
        }
      }
    };

    container.querySelectorAll('[data-mdl-op]').forEach((btn) => {
      btn.addEventListener('click', () => {
        runModelOp({
          action: btn.dataset.mdlOp,
          machineId: btn.dataset.machine,
          modelName: btn.dataset.model,
          targetModelName: btn.dataset.target || undefined,
        });
      });
    });

    container.querySelectorAll('[data-srv-dryrun], [data-srv-upgrade]').forEach((btn) => {
      btn.addEventListener('click', async () => {
        const isDry = Boolean(btn.dataset.srvDryrun);
        const machineId = btn.dataset.srvDryrun || btn.dataset.srvUpgrade;
        const runtime = btn.dataset.runtime;
        try {
          const job = await ctx.api('/api/v1/control-center/fleet/server/upgrade', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ machineId, runtime, dryRun: isDry }),
          });
          await pollOperation(job, activeOpEl);
        } catch (err) {
          if (activeOpEl) activeOpEl.innerHTML = `<div class="terminal-output failed">${escHtml(err?.message || err)}</div>`;
        }
      });
    });

    container.querySelector('#lc-manual-submit')?.addEventListener('click', () => {
      const machineId = container.querySelector('#lc-manual-machine').value;
      const action = container.querySelector('#lc-manual-action').value;
      const modelName = container.querySelector('#lc-manual-model').value.trim();
      const targetModelName = container.querySelector('#lc-manual-target').value.trim();
      if (!modelName) return;
      runModelOp({
        action,
        machineId,
        modelName,
        targetModelName: targetModelName || undefined,
      });
    });
  };

  draw();
}
