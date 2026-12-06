/**
 * Fleet Intelligence Studio — Qualification Center (SHAH & FIL)
 */

function escapeHtml(value) {
  return String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function renderGateCard(title, gate) {
  const verdict = gate?.verdict || 'UNKNOWN';
  const badgeClass = verdict === 'PASS' ? 'badge-ok' : verdict === 'FAIL' ? 'badge-err' : 'badge-warn';
  const checks = Array.isArray(gate?.checks) ? gate.checks : [];
  return `
    <div class="card">
      <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:8px;">
        <h3 style="margin:0;">${escapeHtml(title)}</h3>
        <span class="badge ${badgeClass}">${escapeHtml(verdict)}</span>
      </div>
      <div class="muted" style="margin-bottom:10px;">${escapeHtml(gate?.details || '')}</div>
      <div style="display:flex;flex-direction:column;gap:6px;">
        ${checks
          .map(
            (c) => `
          <div style="display:flex;justify-content:space-between;font-size:13px;padding:4px 0;border-top:1px solid var(--border, #2a2f3a);">
            <span>${escapeHtml(c.name || c.id)}</span>
            <span class="badge ${c.verdict === 'PASS' ? 'badge-ok' : 'badge-err'}">${escapeHtml(c.verdict)}</span>
          </div>
        `,
          )
          .join('')}
      </div>
    </div>
  `;
}

export async function renderQualificationView({ content, api }) {
  content.innerHTML = '<div class="loading">Loading Qualification Center...</div>';

  let summary;
  let runsData;
  try {
    [summary, runsData] = await Promise.all([
      api('/api/v1/qualification/summary'),
      api('/api/v1/qualification/runs'),
    ]);
  } catch (err) {
    content.innerHTML = `<div class="card"><h3>Qualification Center</h3><p class="muted">Failed to load qualification status: ${escapeHtml(err?.message || err)}</p></div>`;
    return;
  }

  const runs = Array.isArray(runsData?.runs) ? runsData.runs : [];
  const overallVerdict = summary?.verdict || 'UNKNOWN';

  content.innerHTML = `
    <div style="display:flex;flex-direction:column;gap:16px;">
      <div class="card" style="display:flex;justify-content:space-between;align-items:center;">
        <div>
          <h2 style="margin:0 0 4px 0;">Qualification Center</h2>
          <div class="muted">SHAH pre-activation governance &amp; FIL post-install verification</div>
        </div>
        <div style="display:flex;align-items:center;gap:12px;">
          <span class="badge ${overallVerdict === 'PASS' ? 'badge-ok' : 'badge-warn'}">${escapeHtml(overallVerdict)}</span>
          <button id="qual-run-btn" class="btn btn-primary">Run Qualification</button>
        </div>
      </div>

      <div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(300px,1fr));gap:16px;">
        ${renderGateCard('SHAH Governance Gate', summary?.shah)}
        ${renderGateCard('FIL Integrity Gate', summary?.fil)}
      </div>

      <div class="card">
        <h3 style="margin:0 0 10px 0;">Recent Qualification Runs</h3>
        ${
          runs.length === 0
            ? '<div class="muted">No qualification runs recorded.</div>'
            : `<div style="display:flex;flex-direction:column;gap:8px;">
                ${runs
                  .map(
                    (r) => `
                  <div style="display:flex;justify-content:space-between;align-items:center;padding:6px 0;border-top:1px solid var(--border, #2a2f3a);font-size:13px;">
                    <span><strong>${escapeHtml(r.id)}</strong> &middot; ${escapeHtml(r.target)} (${escapeHtml(r.scope)})</span>
                    <span>
                      <span class="badge ${r.verdict === 'PASS' ? 'badge-ok' : 'badge-err'}">${escapeHtml(r.verdict)}</span>
                      <span class="muted" style="margin-left:8px;">${escapeHtml(r.completedAt || '')}</span>
                    </span>
                  </div>
                `,
                  )
                  .join('')}
              </div>`
        }
      </div>
    </div>
  `;

  const btn = content.querySelector('#qual-run-btn');
  if (btn) {
    btn.addEventListener('click', async () => {
      btn.disabled = true;
      btn.textContent = 'Running...';
      try {
        await api('/api/v1/qualification/run', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ target: 'local-fleet', scope: 'full' }),
        });
        await renderQualificationView({ content, api });
      } catch (err) {
        btn.disabled = false;
        btn.textContent = 'Run Qualification';
      }
    });
  }
}
