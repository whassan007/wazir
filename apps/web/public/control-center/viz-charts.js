function escSvg(value) {
  return String(value ?? '').replace(/[&<>"']/g, (ch) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  }[ch]));
}

export function renderBarChart(items = [], opts = {}) {
  const {
    width = 300,
    height = 200,
    barHeight = 20,
    barSpacing = 10,
    barRadius = 3,
    padding = 20,
    barColor = '#4ade80',
    labelColor = '#64748b',
    valueColor = '#94a3b8',
  } = opts;

  if (!Array.isArray(items) || items.length === 0) {
    return `<svg width="${width}" height="40" viewBox="0 0 ${width} 40" xmlns="http://www.w3.org/2000/svg"><text x="10" y="24" fill="${labelColor}" font-size="12px">No chart data</text></svg>`;
  }

  const maxLabelLength = Math.max(0, ...items.map((item) => String(item.label ?? '').length));
  const maxLabelWidth = Math.min(width * 0.45, maxLabelLength * 7.5);
  const chartWidth = Math.max(40, width - padding * 2 - maxLabelWidth - 40);
  const maxValue = Math.max(1, ...items.map((item) => Number(item.value) || 0));
  const computedHeight = Math.max(height, padding + items.length * (barHeight + barSpacing));

  return `
    <svg width="${width}" height="${computedHeight}" viewBox="0 0 ${width} ${computedHeight}" xmlns="http://www.w3.org/2000/svg">
      <g transform="translate(${padding}, 0)">
        ${items.map((item, i) => {
          const val = Math.max(0, Number(item.value) || 0);
          const barWidth = Math.max(0, (val / maxValue) * chartWidth);
          const y = i * (barHeight + barSpacing);
          const barY = y + barSpacing;
          const labelY = barY + barHeight / 2;
          const valueX = maxLabelWidth + barWidth + 8;

          return `
            <g>
              <text x="0" y="${labelY}" fill="${labelColor}" font-size="12px" dominant-baseline="middle" text-anchor="start">
                ${escSvg(item.label ?? '')}
              </text>
              <rect x="${maxLabelWidth}" y="${barY}" width="${barWidth}" height="${barHeight}" rx="${barRadius}" fill="${escSvg(item.color || barColor)}" />
              <text x="${valueX}" y="${labelY}" fill="${valueColor}" font-size="12px" dominant-baseline="middle" text-anchor="start">
                ${escSvg(val)}
              </text>
            </g>
          `;
        }).join('')}
      </g>
    </svg>
  `;
}

export function renderSparkline(values = [], opts = {}) {
  const {
    width = 100,
    height = 30,
    strokeWidth = 2,
    color = '#4ade80',
    fill = 'none',
  } = opts;

  if (!Array.isArray(values) || values.length === 0) {
    return `<svg width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" xmlns="http://www.w3.org/2000/svg"></svg>`;
  }

  const nums = values.map((v) => Number(v) || 0);
  const max = Math.max(...nums);
  const min = Math.min(...nums);
  const range = max - min || 1;

  const points = nums.map((value, i) => {
    const x = (i / (nums.length - 1 || 1)) * width;
    const y = height - ((value - min) / range) * height;
    return `${x},${y}`;
  }).join(' ');

  return `
    <svg width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" xmlns="http://www.w3.org/2000/svg">
      <polyline points="${points}" fill="${escSvg(fill)}" stroke="${escSvg(color)}" stroke-width="${strokeWidth}" fill-rule="evenodd" />
    </svg>
  `;
}

export function renderStageTimeline(stages = [], totalDurationMs = 0) {
  const totalWidth = 300;
  const barHeight = 20;
  const barSpacing = 10;
  const barRadius = 3;
  const padding = 20;

  if (!Array.isArray(stages) || stages.length === 0) {
    return `<svg width="${totalWidth}" height="40" xmlns="http://www.w3.org/2000/svg"><text x="10" y="24" fill="#94a3b8" font-size="12px">No stage timeline data</text></svg>`;
  }

  const safeTotal = Math.max(1, Number(totalDurationMs) || 0);

  return `
    <svg width="${totalWidth}" height="${padding + stages.length * (barHeight + barSpacing)}" xmlns="http://www.w3.org/2000/svg">
      <g transform="translate(${padding}, 0)">
        ${stages.map((stage, i) => {
          const dur = Math.max(0, Number(stage.durationMs) || 0);
          const width = Math.max(4, (dur / safeTotal) * (totalWidth - padding * 2));
          const y = i * (barHeight + barSpacing);
          const barY = y + barSpacing;

          return `
            <g>
              <rect x="0" y="${barY}" width="${width}" height="${barHeight}" rx="${barRadius}" fill="${escSvg(stage.color || '#4ade80')}" />
              <text x="5" y="${barY + barHeight / 2}" fill="white" font-size="12px" dominant-baseline="middle" text-anchor="start">
                ${escSvg(stage.name ?? '')}
              </text>
              <text x="${Math.max(5, totalWidth - padding * 2 - 5)}" y="${barY + barHeight / 2}" fill="#cbd5e1" font-size="12px" dominant-baseline="middle" text-anchor="end">
                ${escSvg(dur)}ms
              </text>
            </g>
          `;
        }).join('')}
      </g>
    </svg>
  `;
}
