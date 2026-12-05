export const CONTROL_CENTER_API_SCHEMA_VERSION = '1.1.0';
export const CONTROL_CENTER_PROTOCOL_VERSION = '2';

export class ApiContractError extends Error {
  readonly endpoint: string;
  readonly expectedSchema: string;
  readonly actualType: string;
  readonly actualKeys: string[];
  readonly apiVersion?: string;
  readonly statusCode?: number;

  constructor(params: {
    message: string;
    endpoint: string;
    expectedSchema: string;
    actualType: string;
    actualKeys?: string[];
    apiVersion?: string;
    statusCode?: number;
  }) {
    super(params.message);
    this.name = 'ApiContractError';
    this.endpoint = params.endpoint;
    this.expectedSchema = params.expectedSchema;
    this.actualType = params.actualType;
    this.actualKeys = params.actualKeys ?? [];
    this.apiVersion = params.apiVersion;
    this.statusCode = params.statusCode;
  }
}

export interface ControlCenterMachineDTO {
  id: string;
  name: string;
  platform: string;
  arch: string;
  status: string;
  address?: string | null;
  ssh_alias?: string | null;
  ram_gb?: number | null;
  vram_gb?: number | null;
  cpu_cores?: number | null;
  gpu_name?: string | null;
  source?: string;
  last_seen_at: string;
}

export interface ControlCenterEndpointDTO {
  id: string;
  machine_id: string;
  runtime: string;
  url: string;
  port: number;
  protocol: string;
  auth_required?: number | boolean;
  health_level: string;
  reachability_ok?: number | boolean;
  service_ok?: number | boolean;
  model_available?: number | boolean;
  inference_ok?: number | boolean;
  workload_ok?: number | boolean;
  latency_ms?: number | null;
  last_checked_at: string;
  error?: string | null;
}

export interface ControlCenterModelInstanceDTO {
  id: string;
  model_id: string;
  machine_id: string;
  runtime: string;
  endpoint_id: string;
  state: string;
  context_limit?: number | null;
  vram_gb?: number | null;
  quantization?: string | null;
  compatibility?: string;
  last_seen_at: string;
}

export interface ControlCenterRunDTO {
  id: string;
  correlation_id: string;
  project_id: string;
  objective: string;
  authority: string;
  pattern: string;
  status: string;
  machine_id?: string | null;
  model_id?: string | null;
  endpoint_id?: string | null;
  input_tokens?: number | null;
  output_tokens?: number | null;
  duration_ms?: number | null;
  cost_usd?: number | null;
  error?: string | null;
  created_at: string;
  updated_at: string;
}

export interface ControlCenterRunStageDTO {
  id: string;
  run_id: string;
  stage_index: number;
  label: string;
  status: string;
  machine_id?: string | null;
  model_id?: string | null;
  started_at?: string | null;
  finished_at?: string | null;
  detail?: string | null;
}

export interface HealthEnvelopeDTO {
  status: string;
  name: string;
  version: string;
  apiSchemaVersion?: string;
  protocolVersion?: string;
  dbSchemaVersion?: string;
  auth?: {
    operatorToken?: boolean;
    viewerToken?: boolean;
    registrationToken?: boolean;
  };
}

export interface ComponentVersionEntry {
  component: string;
  version: string;
  buildId?: string;
  commit?: string;
  source: string;
  status: 'ok' | 'mismatch' | 'unavailable';
  detail?: string;
}

export interface ComponentCompatibilityReport {
  compatible: boolean;
  checkedAt: string;
  canonicalVersion: string;
  apiSchemaVersion: string;
  protocolVersion: string;
  components: ComponentVersionEntry[];
  mismatches: string[];
  upgradeActions: Array<{
    component: string;
    reason: string;
    command: string;
    workingDirectory?: string;
  }>;
}

function assertObject(raw: unknown, endpoint: string, expectedSchema: string): Record<string, unknown> {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) {
    const actualType = Array.isArray(raw) ? 'array' : raw === null ? 'null' : typeof raw;
    throw new ApiContractError({
      message: `API contract mismatch on ${endpoint}: expected ${expectedSchema} object, got ${actualType}`,
      endpoint,
      expectedSchema,
      actualType,
    });
  }
  return raw as Record<string, unknown>;
}

function assertArrayField<T>(
  obj: Record<string, unknown>,
  field: string,
  endpoint: string,
  expectedSchema: string,
): T[] {
  const val = obj[field];
  if (!Array.isArray(val)) {
    const actualType = val === null ? 'null' : typeof val;
    throw new ApiContractError({
      message: `API contract mismatch on ${endpoint}: expected array '${field}' in ${expectedSchema}, got ${actualType} (keys: ${Object.keys(obj).join(', ')})`,
      endpoint,
      expectedSchema,
      actualType,
      actualKeys: Object.keys(obj),
    });
  }
  return val as T[];
}

export function parseEndpointsEnvelope(raw: unknown, endpoint = '/api/v1/control-center/endpoints'): { endpoints: ControlCenterEndpointDTO[] } {
  const obj = assertObject(raw, endpoint, 'EndpointsEnvelope');
  const endpoints = assertArrayField<ControlCenterEndpointDTO>(obj, 'endpoints', endpoint, 'EndpointsEnvelope');
  return { endpoints };
}

export function parseRunsEnvelope(raw: unknown, endpoint = '/api/v1/control-center/runs'): { runs: ControlCenterRunDTO[]; total: number } {
  const obj = assertObject(raw, endpoint, 'RunsEnvelope');
  const runs = assertArrayField<ControlCenterRunDTO>(obj, 'runs', endpoint, 'RunsEnvelope');
  const total = typeof obj.total === 'number' ? obj.total : runs.length;
  return { runs, total };
}

export function parseRunDetailEnvelope(raw: unknown, endpoint = '/api/v1/control-center/runs/:id'): { run: ControlCenterRunDTO; stages: ControlCenterRunStageDTO[] } {
  const obj = assertObject(raw, endpoint, 'RunDetailEnvelope');
  const run = assertObject(obj.run, endpoint, 'RunDetailEnvelope.run') as unknown as ControlCenterRunDTO;
  const stages = Array.isArray(obj.stages) ? (obj.stages as ControlCenterRunStageDTO[]) : [];
  return { run, stages };
}

export function parseFleetEnvelope(raw: unknown, endpoint = '/api/v1/control-center/fleet'): { machines: ControlCenterMachineDTO[]; endpoints: ControlCenterEndpointDTO[] } {
  const obj = assertObject(raw, endpoint, 'FleetEnvelope');
  const machines = assertArrayField<ControlCenterMachineDTO>(obj, 'machines', endpoint, 'FleetEnvelope');
  const endpoints = Array.isArray(obj.endpoints) ? (obj.endpoints as ControlCenterEndpointDTO[]) : [];
  return { machines, endpoints };
}

export function parseFleetDiscoverEnvelope(raw: unknown, endpoint = '/api/v1/control-center/fleet/discover'): {
  machines: ControlCenterMachineDTO[];
  endpoints: ControlCenterEndpointDTO[];
  modelInstances: ControlCenterModelInstanceDTO[];
  discoveredAt?: string;
} {
  const obj = assertObject(raw, endpoint, 'FleetDiscoverEnvelope');
  const machines = assertArrayField<ControlCenterMachineDTO>(obj, 'machines', endpoint, 'FleetDiscoverEnvelope');
  const endpoints = Array.isArray(obj.endpoints) ? (obj.endpoints as ControlCenterEndpointDTO[]) : [];
  const modelInstances = Array.isArray(obj.modelInstances) ? (obj.modelInstances as ControlCenterModelInstanceDTO[]) : [];
  return {
    machines,
    endpoints,
    modelInstances,
    discoveredAt: typeof obj.discoveredAt === 'string' ? obj.discoveredAt : undefined,
  };
}

export function parseModelsEnvelope(raw: unknown, endpoint = '/api/v1/control-center/models'): { models: ControlCenterModelInstanceDTO[] } {
  const obj = assertObject(raw, endpoint, 'ModelsEnvelope');
  const models = assertArrayField<ControlCenterModelInstanceDTO>(obj, 'models', endpoint, 'ModelsEnvelope');
  return { models };
}

export function parseHealthEnvelope(raw: unknown, endpoint = '/health'): HealthEnvelopeDTO {
  const obj = assertObject(raw, endpoint, 'HealthEnvelope');
  if (typeof obj.status !== 'string' || typeof obj.version !== 'string') {
    throw new ApiContractError({
      message: `API contract mismatch on ${endpoint}: missing status or version`,
      endpoint,
      expectedSchema: 'HealthEnvelope',
      actualType: 'object',
      actualKeys: Object.keys(obj),
    });
  }
  return obj as unknown as HealthEnvelopeDTO;
}

export function parseCompatibilityEnvelope(raw: unknown, endpoint = '/api/v1/control-center/compatibility'): ComponentCompatibilityReport {
  const obj = assertObject(raw, endpoint, 'ComponentCompatibilityReport');
  if (typeof obj.compatible !== 'boolean' || !Array.isArray(obj.components)) {
    throw new ApiContractError({
      message: `API contract mismatch on ${endpoint}: expected compatible boolean and components array`,
      endpoint,
      expectedSchema: 'ComponentCompatibilityReport',
      actualType: 'object',
      actualKeys: Object.keys(obj),
    });
  }
  return obj as unknown as ComponentCompatibilityReport;
}

/**
 * Formats an actionable error message from an HTTP error response body (JSON, HTML, or empty).
 */
export function parseApiErrorBody(rawText: string, status: number, statusText: string): string {
  const trimmed = (rawText || '').trim();
  if (!trimmed) {
    return `HTTP ${status} ${statusText}`.trim();
  }
  if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
    try {
      const parsed = JSON.parse(trimmed) as Record<string, unknown>;
      if (typeof parsed.error === 'string' && parsed.error.trim()) {
        return parsed.code ? `${parsed.error} (${String(parsed.code)})` : parsed.error;
      }
      if (typeof parsed.message === 'string' && parsed.message.trim()) {
        return parsed.message;
      }
    } catch {
      // fall through to text summary
    }
  }
  if (trimmed.startsWith('<')) {
    const preMatch = trimmed.match(/<pre>([\s\S]*?)<\/pre>/i);
    if (preMatch?.[1]) {
      return `HTTP ${status}: ${preMatch[1].trim()}`;
    }
    return `HTTP ${status}: unexpected HTML response`;
  }
  return `HTTP ${status}: ${trimmed.slice(0, 240)}`;
}
