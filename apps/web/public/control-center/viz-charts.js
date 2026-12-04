export function renderBarChart(items, opts = {}) {
  const {
    width = 300,
    height = 200,
    barHeight = 20,
    barSpacing = 10,
    barRadius = 3,
    padding = 20,
    barColor = '#4ade80',
    textColor = '#64748b',
    labelColor = '#64748b',
    valueColor = '#94a3b8'
  } = opts;

  const maxLabelLength = Math.max(...items.map(item => (item.label?.length || 0), 0));
  const maxLabelWidth = maxLabelLength * 8;
  const chartWidth = width - padding * 2 - maxLabelWidth;
  const maxValue = Math.max(...items.map(item => item.value), 0);

  const svg = `
    <svg width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" xmlns="http://www.w3.org/2000/svg">
      <g transform="translate(${padding}, 0)">
        ${items.map((item, i) => {
          const barWidth = (item.value / maxValue) * chartWidth;
          const y = i * (barHeight + barSpacing);
          const barY = y + barSpacing;
          const labelX = 0;
          const labelY = y + barHeight / 2 + 4;
          const valueX = maxLabelWidth + padding;
          const valueY = y + barHeight / 2 + 4;

          return `
            <g key="${i}">
              <text x="${labelX}" y="${labelY}" fill="${labelColor}" font-size="12px" dominant-baseline="middle" text-anchor="start">
                ${item.label}
              </text>
              <rect x="${maxLabelWidth}" y="${barY}" width="${barWidth}" height="${barHeight}" rx="${barRadius}" fill="${item.color || barColor}" />
              <text x="${valueX}" y="${labelY}" fill="${valueColor}" font-size="12px" dominant-baseline="middle" text-anchor="start">
                ${item.value}
              </text>
            </g>
          `;
        }).join('')}
      </g>
    </svg>
  `;

  return svg;
}

export function renderSparkline(values, opts = {}) {
  const {
    width = 100,
    height = 30,
    strokeWidth = 2,
    color = '#4ade80',
    fill = 'none'
  } = opts;

  const max = Math.max(...values, 0);
  const min = Math.min(...values, 0);
  const range = max - min || 1;

  const points = values.map((value, i) => {
    const x = (i / (values.length - 1 || 1)) * width;
    const y = height - ((value - min) / range) * height;
    return `${x},${y}`;
  }).join(' ');

  const svg = `
    <svg width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" xmlns="http://www.w3.org/2000/svg">
      <polyline points="${points}" fill="${fill}" stroke="${color}" stroke-width="${strokeWidth}" fill-rule="evenodd" />
    </svg>
 `;

  return svg;
}

export function renderStageTimeline(stages, totalDurationMs) {
  const totalWidth = 300;
  const barHeight = 20;
  const barSpacing = 10;
  const barRadius = 3;
  const padding = 20;

  const svg = `
    <svg width="${totalWidth}" height="${padding + (stages.length * (barHeight + barSpacing))}" xmlns="http://www.w3.org/2000/svg">
      <g transform="translate(${padding}, 0)">
        ${stages.map((stage, i) => {
          const width = (stage.durationMs / totalDurationMs) * (totalWidth - padding * 2);
          const y = i * (barHeight + barSpacing);
          const barY = y + barSpacing;
          const barX = 0;

          return `
            <g key="${i}">
              <rect x="${barX}" y="${barY}" width="${width}" height="${barHeight}" rx="${barRadius}" fill="${stage.color || '#4ade80'}" />
              <text x="${barX + 5}" y="${barY + barHeight / 2}" fill="white" font-size="12px" dominant-baseline="middle" text-anchor="start">
                ${stage.name}
              </text>
              <text x="${barX + width - 5}" y="${barY + barHeight / 2}" fill="white" font-size="12px" dominant-baseline="middle" text-anchor="end">
                ${stage.durationMs}ms
              </text>
            </g>
          `;
        }).join('')}
      </g>
    </svg>
  `;

  return svg;
}
