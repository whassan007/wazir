// apps/web/public/control-center/views-orch-intel.js

export async function renderMissionView(container) {
  container.innerHTML = `
    <div class="mission-view">
      <h2>Mission Control</h2>
      <div class="mission-input-section">
        <label for="mission-prompt">Objective Prompt</label>
        <textarea id="mission-prompt" rows="4" placeholder="Describe your mission objective clearly..."></textarea>
        <div class="mission-actions">
          <button id="btn-recommend">Recommend</button>
          <button id="btn-deploy" disabled>Deploy</button>
        </div>
      </div>
      <div id="pareto-alternatives" class="alternatives-section" style="display:none;">
        <h3>Pareto Alternatives</h3>
        <ul id="alternatives-list"></ul>
      </div>
    </div>
  `;

  const promptInput = container.querySelector('#mission-prompt');
  const recommendBtn = container.querySelector('#btn-recommend');
  const deployBtn = container.querySelector('#btn-deploy');
  const alternativesSection = container.querySelector('#pareto-alternatives');
  const alternativesList = container.querySelector('#alternatives-list');

  recommendBtn.addEventListener('click', async () => {
    const prompt = promptInput.value.trim();
    if (!prompt) return;

    recommendBtn.disabled = true;
    alternativesSection.style.display = 'none';

    try {
      const res = await fetch('/api/v1/control-center/mission/recommend', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ prompt })
      });

      if (!res.ok) throw new Error(`Recommendation failed: ${res.status}`);
      const data = await res.json();

      alternativesList.innerHTML = '';
      data.alternatives.forEach((alt, idx) => {
        const li = document.createElement('li');
        li.innerHTML = `
          <strong>Alternative ${idx + 1}:</strong> ${alt.description}
          <br><small>Score: ${alt.score.toFixed(2)} | Risk: ${alt.risk}</small>
        `;
        alternativesList.appendChild(li);
      });

      alternativesSection.style.display = 'block';
      deployBtn.disabled = false;
    } catch (err) {
      console.error(err);
      alternativesSection.innerHTML = `<p style="color:red;">Error: ${err.message}</p>`;
    } finally {
      recommendBtn.disabled = false;
    }
  });

  deployBtn.addEventListener('click', async () => {
    const prompt = promptInput.value.trim();
    if (!prompt) return;

    deployBtn.disabled = true;

    try {
      const res = await fetch('/api/v1/control-center/runs', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ prompt })
      });

      if (!res.ok) throw new Error(`Deployment failed: ${res.status}`);
      const data = await res.json();
      alert(`Deployment started: ${data.runId}`);
    } catch (err) {
      alert(`Deployment failed: ${err.message}`);
    } finally {
      deployBtn.disabled = false;
    }
  });
}

export async function renderPatternsView(container) {
  container.innerHTML = `
    <div class="patterns-view">
      <h2>Execution Patterns</h2>
      <div id="patterns-grid"></div>
    </div>
  `;

  const patternsGrid = container.querySelector('#patterns-grid');

  try {
    const res = await fetch('/api/v1/control-center/patterns');
    if (!res.ok) throw new Error(`Failed to fetch patterns: ${res.status}`);
    const patterns = await res.json();

    patternsGrid.innerHTML = patterns.map((pattern, idx) => `
      <div class="pattern-card">
        <h3>${pattern.name}</h3>
        <p>${pattern.description}</p>
        <div class="pattern-meta">
          <span>Category: ${pattern.category}</span>
          <span>Complexity: ${pattern.complexity}</span>
        </div>
      </div>
    `).join('');
  } catch (err) {
    patternsGrid.innerHTML = `<p style="color:red;">Error loading patterns: ${err.message}</p>`;
  }
}

export async function renderConfigsView(container) {
  container.innerHTML = `
    <div class="configs-view">
      <h2>Configuration Versions</h2>
      <div id="configs-list"></div>
      <hr>
      <h3>Save New Version</h3>
      <form id="save-config-form">
        <label for="config-name">Name</label>
        <input type="text" id="config-name" required placeholder="e.g., v2.1.0">
        <label for="config-content">YAML/JSON Content</label>
        <textarea id="config-content" rows="10" required placeholder='{"key": "value"}'></textarea>
        <button type="submit">Save Version</button>
      </form>
    </div>
  `;

  const configsList = container.querySelector('#configs-list');
  const saveForm = container.querySelector('#save-config-form');

  async function loadConfigs() {
    try {
      const res = await fetch('/api/v1/control-center/configs');
      if (!res.ok) throw new Error(`Failed to fetch configs: ${res.status}`);
      const configs = await res.json();

      configsList.innerHTML = configs.map(cfg => `
        <div class="config-item">
          <strong>${cfg.name}</strong> (${cfg.version}) — ${cfg.createdAt}
          <button class="btn-clone" data-version="${cfg.version}">Clone</button>
        </div>
      `).join('');
    } catch (err) {
      configsList.innerHTML = `<p style="color:red;">Error loading configs: ${err.message}</p>`;
    }
  }

  await loadConfigs();

  saveForm.addEventListener('submit', async (e) => {
    e.preventDefault();
    const name = document.getElementById('config-name').value.trim();
    const content = document.getElementById('config-content').value.trim();

    try {
      const res = await fetch('/api/v1/control-center/configs', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ name, content })
      });

      if (!res.ok) throw new Error(`Save failed: ${res.status}`);
      alert('Configuration saved successfully');
      saveForm.reset();
      await loadConfigs();
    } catch (err) {
      alert(`Save failed: ${err.message}`);
    }
  });
}

export async function renderAnalyticsView(container) {
  container.innerHTML = `
    <div class="analytics-view">
      <h2>Analytics History</h2>
      <div class="time-range-selector">
        <label for="time-range">Time Range:</label>
        <select id="time-range">
          <option value="1h">1 hour</option>
          <option value="24h">24 hours</option>
          <option value="7d">7 days</option>
          <option value="30d">30 days</option>
          <option value="90d">90 days</option>
          <option value="all" selected>All time</option>
        </select>
        <button id="btn-refresh">Refresh</button>
      </div>
      <div id="analytics-content"></div>
    </div>
  `;

  const timeRangeSelect = container.querySelector('#time-range');
  const refreshBtn = container.querySelector('#btn-refresh');
  const analyticsContent = container.querySelector('#analytics-content');

  async function loadAnalytics() {
    const range = timeRangeSelect.value;
    analyticsContent.innerHTML = '<p>Loading analytics...</p>';

    try {
      const res = await fetch(`/api/v1/control-center/analytics/history?range=${range}`);
      if (!res.ok) throw new Error(`Failed to fetch analytics: ${res.status}`);
      const data = await res.json();

      analyticsContent.innerHTML = `
        <h3>Summary</h3>
        <ul>
          <li>Total Events: ${data.totalEvents}</li>
          <li>Success Rate: ${(data.successRate * 100).toFixed(1)}%</li>
          <li>Avg Duration: ${data.avgDuration.toFixed(2)}s</li>
        </ul>
        <h3>Timeline</h3>
        <canvas id="analytics-chart"></canvas>
      `;

      // Simple chart rendering (no external libs)
      const canvas = document.getElementById('analytics-chart');
      if (canvas && data.timeline) {
        const ctx = canvas.getContext('2d');
        canvas.width = 600;
        canvas.height = 200;
        ctx.clearRect(0, 0, canvas.width, canvas.height);

        const maxVal = Math.max(...data.timeline.map(d => d.value)) || 1;
        const barWidth = canvas.width / (data.timeline.length || 1);
        data.timeline.forEach((d, i) => {
          const height = (d.value / maxVal) * (canvas.height - 40);
          ctx.fillStyle = '#4a90e2';
          ctx.fillRect(i * barWidth + 10, canvas.height - height - 20, barWidth - 12, height);
          ctx.fillStyle = '#000';
          ctx.font = '10px sans-serif';
          ctx.fillText(d.label, i * barWidth + 10, canvas.height - 5);
        });
      }
    } catch (err) {
      analyticsContent.innerHTML = `<p style="color:red;">Error loading analytics: ${err.message}</p>`;
    }
  }

  refreshBtn.addEventListener('click', loadAnalytics);
  await loadAnalytics();
}

export async function renderOptimizationView(container) {
  container.innerHTML = `
    <div class="optimization-view">
      <h2>Optimization Recommendations</h2>
      <div id="recommendations-list"></div>
    </div>
  `;

  const recommendationsList = container.querySelector('#recommendations-list');

  try {
    const res = await fetch('/api/v1/control-center/optimization/recommendations');
    if (!res.ok) throw new Error(`Failed to fetch recommendations: ${res.status}`);
    const recommendations = await res.json();

    recommendationsList.innerHTML = recommendations.map(rec => `
      <div class="recommendation-card">
        <h3>${rec.title}</h3>
        <p>${rec.description}</p>
        <div class="recommendation-meta">
          <span>Impact: ${rec.impact}</span>
          <span>Effort: ${rec.effort}</span>
          <span>ROI: ${rec.roi.toFixed(2)}</span>
        </div>
        <button class="btn-apply" data-id="${rec.id}">Apply</button>
      </div>
    `).join('');

    // Attach apply handlers
    recommendationsList.querySelectorAll('.btn-apply').forEach(btn => {
      btn.addEventListener('click', async () => {
        const id = btn.dataset.id;
        try {
          const res = await fetch(`/api/v1/control-center/optimization/apply/${id}`, {
            method: 'POST'
          });
          if (!res.ok) throw new Error(`Apply failed: ${res.status}`);
          alert('Recommendation applied successfully');
        } catch (err) {
          alert(`Apply failed: ${err.message}`);
        }
      });
    });
  } catch (err) {
    recommendationsList.innerHTML = `<p style="color:red;">Error loading recommendations: ${err.message}</p>`;
  }
}

export async function renderAnalystView(container) {
  container.innerHTML = `
    <div class="analyst-view">
      <h2>Analyst Q&A</h2>
      <div class="analyst-input-section">
        <input type="text" id="analyst-question" placeholder="Ask a natural language question..." size="60">
        <button id="btn-ask">Ask</button>
      </div>
      <div id="analyst-claims"></div>
    </div>
  `;

  const questionInput = container.querySelector('#analyst-question');
  const askBtn = container.querySelector('#btn-ask');
  const claimsContainer = container.querySelector('#analyst-claims');

  askBtn.addEventListener('click', async () => {
    const question = questionInput.value.trim();
    if (!question) return;

    askBtn.disabled = true;
    claimsContainer.innerHTML = '<p>Analyzing...</p>';

    try {
      const res = await fetch('/api/v1/control-center/analyst/ask', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ question })
      });

      if (!res.ok) throw new Error(`Ask failed: ${res.status}`);
      const data = await res.json();

      claimsContainer.innerHTML = data.claims.map(claim => `
        <div class="claim-card">
          <p>${claim.text}</p>
          <div class="claim-badges">
            ${claim.classifications.map(c => `
              <span class="badge badge-${c.type}">${c.type}: ${c.confidence.toFixed(2)}</span>
            `).join('')}
          </div>
        </div>
      `).join('');
    } catch (err) {
      claimsContainer.innerHTML = `<p style="color:red;">Error: ${err.message}</p>`;
    } finally {
      askBtn.disabled = false;
    }
  });
}

export async function renderReportsView(container) {
  container.innerHTML = `
    <div class="reports-view">
      <h2>Generate Report</h2>
      <div class="report-form">
        <label for="report-type">Report Type</label>
        <select id="report-type">
          <option value="summary">Summary</option>
          <option value="detailed">Detailed</option>
          <option value="audit">Audit</option>
        </select>
        <label for="report-format">Format</label>
        <select id="report-format">
          <option value="pdf">PDF</option>
          <option value="html">HTML</option>
          <option value="markdown">Markdown</option>
          <option value="csv">CSV</option>
          <option value="json">JSON</option>
        </select>
        <button id="btn-generate">Generate</button>
      </div>
      <div id="report-result"></div>
    </div>
  `;

  const typeSelect = container.querySelector('#report-type');
  const formatSelect = container.querySelector('#report-format');
  const generateBtn = container.querySelector('#btn-generate');
  const resultContainer = container.querySelector('#report-result');

  generateBtn.addEventListener('click', async () => {
    const type = typeSelect.value;
    const format = formatSelect.value;
    generateBtn.disabled = true;
    resultContainer.innerHTML = '<p>Generating report...</p>';

    try {
      const res = await fetch('/api/v1/control-center/reports/generate', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ type, format })
      });

      if (!res.ok) throw new Error(`Report generation failed: ${res.status}`);
      const data = await res.json();

      if (format === 'json') {
        resultContainer.innerHTML = `<pre>${JSON.stringify(data, null, 2)}</pre>`;
      } else if (format === 'csv') {
        resultContainer.innerHTML = `<pre>${data.content}</pre>`;
      } else if (format === 'html') {
        resultContainer.innerHTML = data.content;
      } else {
        // For PDF/Markdown, show download link
        const blob = new Blob([data.content], { type: data.mimeType });
        const url = URL.createObjectURL(blob);
        resultContainer.innerHTML = `
          <p>Report generated successfully.</p>
          <a href="${url}" download="report.${format}">Download ${format.toUpperCase()} report</a>
        `;
      }
    } catch (err) {
      resultContainer.innerHTML = `<p style="color:red;">Error: ${err.message}</p>`;
    } finally {
      generateBtn.disabled = false;
    }
  });
}
