import { renderStageTimeline, renderBarChart } from '/control-center/viz-charts.js';

export async function renderOperationsView(container, ctx) {
  const runsResponse = await fetch('/api/v1/control-center/runs');
  const runs = await runsResponse.json();
  
  container.innerHTML = `
    <div class="operations-view">
      <h2>Operations</h2>
      <table class="runs-table">
        <thead>
          <tr>
            <th>Status</th>
            <th>Machine</th>
            <th>Model</th>
            <th>Tokens</th>
            <th>Duration</th>
          </tr>
        </thead>
        <tbody>
          ${runs.map(run => `
            <tr onclick="window.location.hash = '#/runs/${run.id}/replay'">
              <td><span class="status-badge status-${run.status}">${run.status}</span></td>
              <td>${run.machine}</td>
              <td>${run.model}</td>
              <td>${run.tokens}</td>
              <td>${run.durationMs}ms</td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    </div>
  `;
}

export async function renderRunsReplayView(container, ctx) {
  const runId = ctx.params.runId;
  const replayResponse = await fetch(`/api/v1/control-center/runs/${runId}/replay`);
  const replay = await replayResponse.json();
  
  container.innerHTML = `
    <div class="replay-view">
      <h2>Run Replay</h2>
      ${renderStageTimeline(replay.stages, replay.totalDurationMs)}
      <h3>Events</h3>
      <ul class="events-list">
        ${replay.events.map(event => `
          <li>${event.type}: ${event.message}</li>
        `).join('')}
      </ul>
    </div>
  `;
}

export async function renderAgentGraphView(container, ctx) {
  const graphResponse = await fetch('/api/v1/control-center/intelligence/agent-graph');
  const graphData = await graphResponse.json();
  
  container.innerHTML = `
    <div class="agent-graph-view">
      <h2>Agent Graph</h2>
      <svg width="800" height="600" class="graph-svg">
        ${graphData.nodes.map(node => `
          <circle cx="${node.x}" cy="${node.y}" r="10" fill="blue" />
          <text x="${node.x}" y="${node.y - 15}" text-anchor="middle">${node.id}</text>
        `).join('')}
        ${graphData.links.map(link => `
          <line x1="${link.source.x}" y1="${link.source.y}" x2="${link.target.x}" y2="${link.target.y}" stroke="black" />
        `).join('')}
      </svg>
      <table class="summary-table">
        <thead>
          <tr>
            <th>Node</th>
            <th>Type</th>
            <th>Status</th>
          </tr>
        </thead>
        <tbody>
          ${graphData.nodes.map(node => `
            <tr>
              <td>${node.id}</td>
              <td>${node.type}</td>
              <td>${node.status}</td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    </div>
  `;
}
