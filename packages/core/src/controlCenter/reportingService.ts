import type { ControlCenterStore } from './controlCenterStore.js';

export type ReportFormat = 'json' | 'markdown' | 'csv' | 'html' | 'pdf';

export interface GeneratedReport {
  id: string;
  title: string;
  reportType: string;
  format: ReportFormat;
  content: string | Buffer;
  generatedAt: string;
}

export class ReportingService {
  constructor(private readonly store: ControlCenterStore) {}

  generateReport(params: { reportType: string; format: ReportFormat }): GeneratedReport {
    const { reportType, format } = params;
    const now = new Date().toISOString();
    const id = `report-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
    
    // Gather data from store
    const machines = this.store.listMachines();
    const endpoints = this.store.listEndpoints();
    const runs = this.store.listRuns();
    const findings = [];

    const reportTitle = `${reportType.charAt(0).toUpperCase() + reportType.slice(1)} Report`;
    
    const content = this.generateContent(reportType, format, reportTitle, now, machines, endpoints, runs, findings);
    
    return {
      id,
      title: reportTitle,
      reportType,
      format,
      content,
      generatedAt: now,
    };
  }

  private generateContent(
    reportType: string,
    format: ReportFormat,
    title: string,
    timestamp: string,
    machines: unknown[],
    endpoints: unknown[],
    runs: unknown[],
    findings: unknown[]
  ): string | Buffer {
    const machineCount = machines.length;
    const endpointCount = endpoints.length;
    const runCount = runs.length;
    const findingCount = findings.length;

    switch (format) {
      case 'json':
        return JSON.stringify({
          title,
          timestamp,
          summary: {
            machines: machineCount,
            endpoints: endpointCount,
            runs: runCount,
            findings: findingCount,
          },
          reportType,
          data: {
            machines,
            endpoints,
            runs,
            findings,
          },
        }, null, 2);

      case 'markdown':
        return [
          `# ${title}`,
          '',
          `**Generated at:** ${timestamp}`,
          '',
          '## Summary',
          '',
          `- Machines: ${machineCount}`,
          `- Endpoints: ${endpointCount}`,
          `- Runs: ${runCount}`,
          `- Findings: ${findingCount}`,
          '',
          '## Details',
          '',
          '### Machines',
          this.formatListAsMarkdown(machines, 'machine'),
          '',
          '### Endpoints',
          this.formatListAsMarkdown(endpoints, 'endpoint'),
          '',
          '### Runs',
          this.formatListAsMarkdown(runs, 'run'),
          '',
          '### Findings',
          this.formatListAsMarkdown(findings, 'finding'),
        ].join('\n');

      case 'csv':
        const csvRows: string[] = [];
        csvRows.push(['Type', 'Count'].join(','));
        csvRows.push(['machines', String(machineCount)].join(','));
        csvRows.push(['endpoints', String(endpointCount)].join(','));
        csvRows.push(['runs', String(runCount)].join(','));
        csvRows.push(['findings', String(findingCount)].join(','));
        return csvRows.join('\n');

      case 'html':
        return [
          '<!DOCTYPE html>',
          '<html lang="en">',
          '<head>',
          '<meta charset="UTF-8">',
          `<title>${this.escapeHtml(title)}</title>`,
          '<style>',
          'body { font-family: sans-serif; margin: 20px; }',
          'h1 { color: #333; }',
          'h2 { color: #555; margin-top: 20px; }',
          'table { border-collapse: collapse; width: 100%; margin-top: 10px; }',
          'th, td { border: 1px solid #ddd; padding: 8px; text-align: left; }',
          'th { background-color: #f2f2f2; }',
          '</style>',
          '</head>',
          '<body>',
          `<h1>${this.escapeHtml(title)}</h1>`,
          `<p><strong>Generated at:</strong> ${this.escapeHtml(timestamp)}</p>`,
          '<h2>Summary</h2>',
          '<table>',
          '<tr><th>Metric</th><th>Count</th></tr>',
          `<tr><td>Machines</td><td>${machineCount}</td></tr>`,
          `<tr><td>Endpoints</td><td>${endpointCount}</td></tr>`,
          `<tr><td>Runs</td><td>${runCount}</td></tr>`,
          `<tr><td>Findings</td><td>${findingCount}</td></tr>`,
          '</table>',
          '</body>',
          '</html>',
        ].join('\n');

      case 'pdf':
        return this.generateMinimalPDF(title, timestamp, machineCount, endpointCount, runCount, findingCount);

      default:
        throw new Error(`Unsupported report format: ${format}`);
    }
  }

  private generateMinimalPDF(
    title: string,
    timestamp: string,
    machineCount: number,
    endpointCount: number,
    runCount: number,
    findingCount: number
  ): Buffer {
    const escapePdfText = (s: string): string =>
      s.replace(/\\/g, '\\\\').replace(/\(/g, '\\(').replace(/\)/g, '\\)');
    const safeTitle = escapePdfText(title);
    const safeTs = escapePdfText(timestamp);
    const lines = [
      `Title: ${safeTitle}`,
      `Generated: ${safeTs}`,
      `Machines: ${machineCount}`,
      `Endpoints: ${endpointCount}`,
      `Runs: ${runCount}`,
      `Findings: ${findingCount}`,
    ];
    const streamBody = [
      'BT',
      '/F1 12 Tf',
      '72 740 Td',
      ...lines.map((line, i) => (i === 0 ? `(${line}) Tj` : `0 -18 Td (${line}) Tj`)),
      'ET',
    ].join('\n');
    const streamBytes = Buffer.byteLength(streamBody, 'utf8');

    const objs = [
      '1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n',
      '2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n',
      '3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >> /Contents 4 0 R >>\nendobj\n',
      `4 0 obj\n<< /Length ${streamBytes} >>\nstream\n${streamBody}\nendstream\nendobj\n`,
    ];

    let body = '%PDF-1.4\n';
    const offsets: number[] = [];
    for (const obj of objs) {
      offsets.push(Buffer.byteLength(body, 'utf8'));
      body += obj;
    }

    const xrefOffset = Buffer.byteLength(body, 'utf8');
    const xrefEntries = [
      '0000000000 65535 f \n',
      ...offsets.map((off) => `${String(off).padStart(10, '0')} 00000 n \n`),
    ].join('');

    const pdf = `${body}xref\n0 ${objs.length + 1}\n${xrefEntries}trailer\n<< /Size ${objs.length + 1} /Root 1 0 R >>\nstartxref\n${xrefOffset}\n%%EOF`;
    return Buffer.from(pdf, 'utf8');
  }

  private formatListAsMarkdown(items: unknown[], label: string): string {
    if (items.length === 0) return `No ${label}s found.`;
    return items.map((item, i) => `- ${this.stringifyItem(item, i)}`).join('\n');
  }

  private stringifyItem(item: unknown, index: number): string {
    if (typeof item === 'string') return item;
    if (typeof item === 'object' && item !== null) {
      const keys = Object.keys(item);
      if (keys.length === 0) return `Item ${index + 1}`;
      return `Item ${index + 1}: ${JSON.stringify(item, null, 2).replace(/\n/g, '\n  ')}`;
    }
    return String(item);
  }

  private escapeHtml(str: string): string {
    return str
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#039;');
  }
}
