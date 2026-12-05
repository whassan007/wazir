import { describe, it, expect } from 'vitest';
import {
  ApiContractError,
  parseEndpointsEnvelope,
  parseRunsEnvelope,
  parseRunDetailEnvelope,
  parseFleetEnvelope,
  parseModelsEnvelope,
  parseHealthEnvelope,
  parseApiErrorBody,
} from '../src/apiContracts.js';

describe('API Contracts & Envelope Validation', () => {
  it('reproduces and prevents the data2.map is not a function failure on endpoints and runs', () => {
    // Valid envelopes
    const ep = parseEndpointsEnvelope({
      endpoints: [
        {
          id: 'ep-1',
          machine_id: 'local',
          runtime: 'ollama',
          url: 'http://127.0.0.1:11434',
          port: 11434,
          protocol: 'http',
          health_level: 'service_responding',
          last_checked_at: '2026-12-04T00:00:00Z',
        },
      ],
    });
    expect(Array.isArray(ep.endpoints)).toBe(true);
    expect(ep.endpoints.map((e) => e.id)).toEqual(['ep-1']);

    const runs = parseRunsEnvelope({
      runs: [
        {
          id: 'run-1',
          correlation_id: 'corr-1',
          project_id: 'lorecraft',
          objective: 'Fix TS2741',
          authority: 'wazir-orch',
          pattern: 'coding',
          status: 'failed',
          created_at: '2026-12-04T00:00:00Z',
          updated_at: '2026-12-04T00:00:00Z',
        },
      ],
      total: 1,
    });
    expect(runs.total).toBe(1);
    expect(runs.runs.map((r) => r.id)).toEqual(['run-1']);
  });

  it('throws actionable ApiContractError when an endpoint returns an unexpected shape', () => {
    expect(() => parseEndpointsEnvelope({ wrongKey: [] })).toThrow(ApiContractError);
    expect(() => parseRunsEnvelope([])).toThrow(ApiContractError);
    expect(() => parseFleetEnvelope({ machines: 'not-an-array' })).toThrow(ApiContractError);
    expect(() => parseModelsEnvelope(null)).toThrow(ApiContractError);
    expect(() => parseRunDetailEnvelope({ stages: [] })).toThrow(ApiContractError);
    expect(() => parseHealthEnvelope({ status: 'ok' })).toThrow(ApiContractError);
  });

  it('parses JSON, HTML, and empty API error bodies into actionable messages', () => {
    expect(parseApiErrorBody('{"error":"Unauthorized","code":"AUTH_ERR"}', 401, 'Unauthorized')).toBe('Unauthorized (AUTH_ERR)');
    expect(parseApiErrorBody('<!DOCTYPE html><html><body><pre>Cannot GET /endpoints</pre></body></html>', 404, 'Not Found')).toBe('HTTP 404: Cannot GET /endpoints');
    expect(parseApiErrorBody('', 503, 'Service Unavailable')).toBe('HTTP 503 Service Unavailable');
  });
});
