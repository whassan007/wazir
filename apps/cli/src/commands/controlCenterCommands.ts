import { Command } from 'commander';
import fs from 'node:fs';
import path from 'node:path';
import {
  ApiContractError,
  CONTROL_CENTER_API_SCHEMA_VERSION,
  parseApiErrorBody,
  parseEndpointsEnvelope,
  parseFleetDiscoverEnvelope,
  parseFleetEnvelope,
  parseModelsEnvelope,
  parseRunDetailEnvelope,
  parseRunsEnvelope,
  resolveWazirHome,
} from '@wazir/shared';

interface FleetStatus {
  id: string;
  name: string;
  status: string;
  createdAt: string;
}

interface Model {
  id: string;
  name: string;
  version: string;
  createdAt: string;
}

interface Endpoint {
  id: string;
  name: string;
  url: string;
  status: string;
  createdAt: string;
}

interface Run {
  id: string;
  name: string;
  status: string;
  createdAt: string;
  updatedAt: string;
}

function getApiUrl(): string {
  return process.env.WAZIR_API_URL || 
         process.env.WAZIR_CONTROLLER_URL || 
         'http://127.0.0.1:4800';
}

function getAuthToken(): string {
  if (process.env.WAZIR_API_TOKEN) {
    return process.env.WAZIR_API_TOKEN;
  }
  
  try {
    const tokenPath = path.join(resolveWazirHome(), 'local-operator.token');
    return fs.readFileSync(tokenPath, 'utf8').trim();
  } catch (error) {
    throw new Error('No authentication token found. Set WAZIR_API_TOKEN or create ~/.wazir/local-operator.token');
  }
}

async function callApi<T = unknown>(endpoint: string, method: string = 'GET', body?: any): Promise<T> {
  const apiUrl = getApiUrl();
  const token = getAuthToken();
  
  try {
    const response = await fetch(`${apiUrl}${endpoint}`, {
      method,
      headers: {
        'Authorization': `Bearer ${token}`,
        'Content-Type': 'application/json',
        'X-Wazir-Client-Name': 'wazir-cli',
        'X-Wazir-Api-Schema': CONTROL_CENTER_API_SCHEMA_VERSION,
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    
    const rawText = await response.text();
    if (!response.ok) {
      if (response.status === 401) {
        throw new Error('Authentication failed. Please check your token.');
      }
      throw new Error(parseApiErrorBody(rawText, response.status, response.statusText));
    }
    
    try {
      return JSON.parse(rawText) as T;
    } catch {
      throw new ApiContractError({
        message: `API contract mismatch on ${endpoint}: expected JSON response, got ${rawText.slice(0, 80)}`,
        endpoint,
        expectedSchema: 'JSON',
        actualType: 'text',
        statusCode: response.status,
      });
    }
  } catch (error: any) {
    if (error.code === 'ECONNREFUSED' || error.message?.includes('fetch failed')) {
      throw new Error('Control Plane API is offline or unreachable. Please ensure the service is running.');
    }
    throw error;
  }
}

function printTable(data: unknown, columns: {name: string, key: string}[]) {
  if (!Array.isArray(data)) {
    throw new ApiContractError({
      message: `Expected array for table rendering, got ${data === null ? 'null' : typeof data}`,
      endpoint: 'cli-table',
      expectedSchema: 'Array',
      actualType: typeof data,
    });
  }
  if (data.length === 0) {
    console.log('No data to display');
    return;
  }
  const rows = data.map(row => {
    const out: Record<string, unknown> = {};
    const rec = (row && typeof row === 'object' ? row : {}) as Record<string, unknown>;
    for (const col of columns) out[col.name] = rec[col.key];
    return out;
  });
  console.table(rows);
}

export function registerControlCenterCommands(program: Command): void {
  const fleetCmd = (program.commands.find((c) => c.name() === 'fleet') ?? program.command('fleet'));

  fleetCmd
    .command('discover')
    .option('--json', 'Output JSON format')
    .description('Discover fleet machines')
    .action(async (options) => {
      try {
        const raw = await callApi('/api/v1/control-center/fleet/discover', 'POST');
        const result = parseFleetDiscoverEnvelope(raw, '/api/v1/control-center/fleet/discover');
        
        if (options.json) {
          console.log(JSON.stringify(result, null, 2));
        } else {
          printTable(result.machines, [
            { name: 'ID', key: 'id' },
            { name: 'Name', key: 'name' },
            { name: 'Status', key: 'status' },
            { name: 'Platform', key: 'platform' },
            { name: 'Last Seen', key: 'last_seen_at' }
          ]);
        }
      } catch (error: any) {
        console.error(`Error discovering fleet: ${error.message}`);
        process.exit(1);
      }
    });

  fleetCmd
    .command('cc-status')
    .option('--json', 'Output JSON format')
    .description('Get fleet status')
    .action(async (options) => {
      try {
        const raw = await callApi('/api/v1/control-center/fleet', 'GET');
        const result = parseFleetEnvelope(raw, '/api/v1/control-center/fleet');
        
        if (options.json) {
          console.log(JSON.stringify(result, null, 2));
        } else {
          printTable(result.machines, [
            { name: 'ID', key: 'id' },
            { name: 'Name', key: 'name' },
            { name: 'Status', key: 'status' },
            { name: 'Platform', key: 'platform' },
            { name: 'Last Seen', key: 'last_seen_at' }
          ]);
        }
      } catch (error: any) {
        console.error(`Error getting fleet status: ${error.message}`);
        process.exit(1);
      }
    });

  fleetCmd
    .command('inspect <id>')
    .option('--json', 'Output JSON format')
    .description('Inspect a specific machine')
    .action(async (id, options) => {
      try {
        const result = await callApi<Record<string, unknown>>(`/api/v1/control-center/machines/${encodeURIComponent(id)}`, 'GET');
        
        if (options.json) {
          console.log(JSON.stringify(result, null, 2));
        } else {
          printTable([result], [
            { name: 'ID', key: 'id' },
            { name: 'Name', key: 'name' },
            { name: 'Status', key: 'status' },
            { name: 'Last Seen', key: 'last_seen_at' }
          ]);
        }
      } catch (error: any) {
        console.error(`Error inspecting machine ${id}: ${error.message}`);
        process.exit(1);
      }
    });

  fleetCmd
    .command('sync-ledgers')
    .option('--json', 'Output JSON format')
    .description('Ingest existing Fleet execution ledgers into Control Center')
    .action(async (options) => {
      try {
        const { ControlCenterStore, FleetLedgerService } = await import('@wazir/core');
        const ccStore = new ControlCenterStore();
        const svc = new FleetLedgerService(ccStore);
        const summary = svc.syncAll();
        ccStore.close();
        if (options.json) {
          console.log(JSON.stringify(summary, null, 2));
        } else {
          console.log(`Synced ${summary.ingestedRuns} runs from ${summary.scannedFiles} ledger files.`);
        }
      } catch (error: any) {
        console.error(`Error syncing ledgers: ${error.message}`);
        process.exit(1);
      }
    });

  fleetCmd
    .command('logs')
    .option('--machine <id>', 'Filter by machine ID')
    .option('--runtime <runtime>', 'Filter by runtime')
    .option('--level <level>', 'Filter by log level (info|warn|error)')
    .option('--collect', 'Collect logs before querying')
    .option('--remote', 'Include remote SSH machines when collecting')
    .option('--json', 'Output JSON format')
    .description('Collect and query LLM server logs across fleet machines')
    .action(async (options) => {
      try {
        if (options.collect) {
          await callApi('/api/v1/control-center/fleet/logs/collect', 'POST', {
            machineId: options.machine,
            includeRemote: Boolean(options.remote),
          });
        }
        const params = new URLSearchParams();
        if (options.machine) params.set('machineId', options.machine);
        if (options.runtime) params.set('runtime', options.runtime);
        if (options.level) params.set('level', options.level);
        const res = await callApi<{ logs: any[]; stats: any }>(`/api/v1/control-center/fleet/logs?${params.toString()}`, 'GET');
        if (options.json) {
          console.log(JSON.stringify(res, null, 2));
        } else {
          printTable((res.logs || []).slice(0, 30), [
            { name: 'Timestamp', key: 'timestamp' },
            { name: 'Machine', key: 'machine_id' },
            { name: 'Runtime', key: 'runtime' },
            { name: 'Level', key: 'level' },
            { name: 'Message', key: 'message' },
          ]);
        }
      } catch (error: any) {
        console.error(`Error reading fleet logs: ${error.message}`);
        process.exit(1);
      }
    });

  fleetCmd
    .command('currency')
    .option('--online', 'Check upstream GitHub/PyPI/Ollama Registry versions')
    .option('--machine <id>', 'Filter by machine ID')
    .option('--json', 'Output JSON format')
    .description('Detect outdated LLM servers and models across the fleet')
    .action(async (options) => {
      try {
        const params = new URLSearchParams();
        if (options.online) params.set('online', '1');
        if (options.machine) params.set('machineId', options.machine);
        const res = await callApi<any>(`/api/v1/control-center/fleet/currency?${params.toString()}`, 'GET');
        if (options.json) {
          console.log(JSON.stringify(res, null, 2));
        } else {
          console.log('Servers:');
          printTable(res.servers || [], [
            { name: 'Machine', key: 'machineId' },
            { name: 'Runtime', key: 'runtime' },
            { name: 'Installed', key: 'installedVersion' },
            { name: 'Latest', key: 'latestVersion' },
            { name: 'Status', key: 'status' },
          ]);
          console.log('Models:');
          printTable(res.models || [], [
            { name: 'Machine', key: 'machineId' },
            { name: 'Model', key: 'modelName' },
            { name: 'Status', key: 'status' },
            { name: 'Upgrade', key: 'recommendedUpgrade' },
          ]);
        }
      } catch (error: any) {
        console.error(`Error checking fleet currency: ${error.message}`);
        process.exit(1);
      }
    });

  fleetCmd
    .command('upgrade-server <machineId>')
    .requiredOption('--runtime <runtime>', 'Runtime to upgrade (ollama|mlx|vllm|lmstudio)')
    .option('--apply', 'Execute the upgrade instead of dry-run')
    .option('--json', 'Output JSON format')
    .description('Upgrade an LLM server runtime on a local or remote machine')
    .action(async (machineId, options) => {
      try {
        const res = await callApi<any>('/api/v1/control-center/fleet/server/upgrade', 'POST', {
          machineId,
          runtime: options.runtime,
          dryRun: !options.apply,
        });
        console.log(options.json ? JSON.stringify(res, null, 2) : `${res.status}: ${res.stdout || res.commandPreview}`);
      } catch (error: any) {
        console.error(`Error upgrading server: ${error.message}`);
        process.exit(1);
      }
    });

  const modelsCmd = (program.commands.find((c) => c.name() === 'models') ?? program.command('models'));

  modelsCmd
    .command('pull <machineId> <modelName>')
    .option('--endpoint <id>', 'Target endpoint ID')
    .option('--json', 'Output JSON format')
    .description('Pull or update a model on a fleet machine')
    .action(async (machineId, modelName, options) => {
      try {
        const res = await callApi<any>('/api/v1/control-center/fleet/models/manage', 'POST', {
          action: 'pull',
          machineId,
          modelName,
          endpointId: options.endpoint,
        });
        console.log(options.json ? JSON.stringify(res, null, 2) : `Job ${res.jobId}: ${res.status} (${res.progressStatus})`);
      } catch (error: any) {
        console.error(`Error pulling model: ${error.message}`);
        process.exit(1);
      }
    });

  modelsCmd
    .command('remove <machineId> <modelName>')
    .option('--force', 'Allow removing a model referenced in llm-fleet.json')
    .option('--json', 'Output JSON format')
    .description('Remove a model from a fleet machine')
    .action(async (machineId, modelName, options) => {
      try {
        const res = await callApi<any>('/api/v1/control-center/fleet/models/manage', 'POST', {
          action: 'remove',
          machineId,
          modelName,
          force: Boolean(options.force),
        });
        console.log(options.json ? JSON.stringify(res, null, 2) : `Job ${res.jobId}: ${res.status} (${res.progressStatus})`);
      } catch (error: any) {
        console.error(`Error removing model: ${error.message}`);
        process.exit(1);
      }
    });

  modelsCmd
    .command('upgrade <machineId> <modelName>')
    .option('--to <targetModel>', 'Target replacement model')
    .option('--remove-old', 'Remove old model after verifying new model')
    .option('--force', 'Allow removing protected old model')
    .option('--json', 'Output JSON format')
    .description('Upgrade a model on a fleet machine')
    .action(async (machineId, modelName, options) => {
      try {
        const res = await callApi<any>('/api/v1/control-center/fleet/models/manage', 'POST', {
          action: 'upgrade',
          machineId,
          modelName,
          targetModelName: options.to,
          removeOld: Boolean(options.removeOld),
          force: Boolean(options.force),
        });
        console.log(options.json ? JSON.stringify(res, null, 2) : `Job ${res.jobId}: ${res.status} (${res.progressStatus})`);
      } catch (error: any) {
        console.error(`Error upgrading model: ${error.message}`);
        process.exit(1);
      }
    });

  modelsCmd
    .command('suggest')
    .option('--machine <id>', 'Filter by machine ID')
    .option('--json', 'Output JSON format')
    .description('Suggest new models for fleet machines based on RAM and roles')
    .action(async (options) => {
      try {
        const q = options.machine ? `?machineId=${encodeURIComponent(options.machine)}` : '';
        const res = await callApi<{ suggestions: any[] }>(`/api/v1/control-center/fleet/models/suggestions${q}`, 'GET');
        if (options.json) {
          console.log(JSON.stringify(res, null, 2));
        } else {
          printTable(res.suggestions || [], [
            { name: 'Machine', key: 'machineId' },
            { name: 'Model', key: 'modelId' },
            { name: 'Category', key: 'category' },
            { name: 'Fit', key: 'fitStatus' },
            { name: 'Rationale', key: 'rationale' },
          ]);
        }
      } catch (error: any) {
        console.error(`Error fetching model suggestions: ${error.message}`);
        process.exit(1);
      }
    });

  if (!modelsCmd.commands.some((c) => c.name() === 'list')) modelsCmd
    .command('list')
    .option('--json', 'Output JSON format')
    .description('List all models')
    .action(async (options) => {
      try {
        const raw = await callApi('/api/v1/control-center/models', 'GET');
        const result = parseModelsEnvelope(raw, '/api/v1/control-center/models');
        
        if (options.json) {
          console.log(JSON.stringify(result, null, 2));
        } else {
          printTable(result.models, [
            { name: 'ID', key: 'id' },
            { name: 'Model', key: 'model_id' },
            { name: 'Machine', key: 'machine_id' },
            { name: 'Runtime', key: 'runtime' },
            { name: 'State', key: 'state' },
            { name: 'Last Seen', key: 'last_seen_at' }
          ]);
        }
      } catch (error: any) {
        console.error(`Error listing models: ${error.message}`);
        process.exit(1);
      }
    });

  const endpointsCmd = (program.commands.find((c) => c.name() === 'endpoints') ?? program.command('endpoints'));

  endpointsCmd
    .command('list')
    .option('--json', 'Output JSON format')
    .description('List all endpoints')
    .action(async (options) => {
      try {
        const raw = await callApi('/api/v1/control-center/endpoints', 'GET');
        const result = parseEndpointsEnvelope(raw, '/api/v1/control-center/endpoints');
        
        if (options.json) {
          console.log(JSON.stringify(result, null, 2));
        } else {
          printTable(result.endpoints, [
            { name: 'ID', key: 'id' },
            { name: 'Machine', key: 'machine_id' },
            { name: 'Runtime', key: 'runtime' },
            { name: 'URL', key: 'url' },
            { name: 'Health', key: 'health_level' },
            { name: 'Latency ms', key: 'latency_ms' },
            { name: 'Last Checked', key: 'last_checked_at' }
          ]);
        }
      } catch (error: any) {
        console.error(`Error listing endpoints: ${error.message}`);
        process.exit(1);
      }
    });

  endpointsCmd
    .command('test <id>')
    .option('--json', 'Output JSON format')
    .description('Test an endpoint')
    .action(async (id, options) => {
      try {
        const result = await callApi<any>(`/api/v1/control-center/endpoints/${encodeURIComponent(id)}/test`, 'POST');
        
        if (options.json) {
          console.log(JSON.stringify(result, null, 2));
        } else {
          console.log(`Endpoint ${id} test result:`);
          console.log(JSON.stringify(result, null, 2));
        }
      } catch (error: any) {
        console.error(`Error testing endpoint ${id}: ${error.message}`);
        process.exit(1);
      }
    });

  const runsCmd = (program.commands.find((c) => c.name() === 'runs') ?? program.command('runs'));

  runsCmd
    .command('list')
    .option('--json', 'Output JSON format')
    .description('List all runs')
    .action(async (options) => {
      try {
        const raw = await callApi('/api/v1/control-center/runs', 'GET');
        const result = parseRunsEnvelope(raw, '/api/v1/control-center/runs');
        
        if (options.json) {
          console.log(JSON.stringify(result, null, 2));
        } else {
          printTable(result.runs, [
            { name: 'ID', key: 'id' },
            { name: 'Project', key: 'project_id' },
            { name: 'Status', key: 'status' },
            { name: 'Machine', key: 'machine_id' },
            { name: 'Model', key: 'model_id' },
            { name: 'Created At', key: 'created_at' }
          ]);
        }
      } catch (error: any) {
        console.error(`Error listing runs: ${error.message}`);
        process.exit(1);
      }
    });

  runsCmd
    .command('inspect <id>')
    .option('--json', 'Output JSON format')
    .description('Inspect a specific run')
    .action(async (id, options) => {
      try {
        const endpoint = `/api/v1/control-center/runs/${encodeURIComponent(id)}`;
        const raw = await callApi(endpoint, 'GET');
        const result = parseRunDetailEnvelope(raw, endpoint);
        
        if (options.json) {
          console.log(JSON.stringify(result, null, 2));
        } else {
          printTable([result.run], [
            { name: 'ID', key: 'id' },
            { name: 'Project', key: 'project_id' },
            { name: 'Status', key: 'status' },
            { name: 'Machine', key: 'machine_id' },
            { name: 'Model', key: 'model_id' },
            { name: 'Created At', key: 'created_at' }
          ]);
        }
      } catch (error: any) {
        console.error(`Error inspecting run ${id}: ${error.message}`);
        process.exit(1);
      }
    });

  runsCmd
    .command('pause <id>')
    .description('Pause a run')
    .action(async (id) => {
      try {
        await callApi<any>(`/api/v1/control-center/runs/${encodeURIComponent(id)}/pause`, 'POST');
        console.log(`Run ${id} paused successfully`);
      } catch (error: any) {
        console.error(`Error pausing run ${id}: ${error.message}`);
        process.exit(1);
      }
    });

  runsCmd
    .command('resume <id>')
    .description('Resume a run')
    .action(async (id) => {
      try {
        await callApi<any>(`/api/v1/control-center/runs/${encodeURIComponent(id)}/resume`, 'POST');
        console.log(`Run ${id} resumed successfully`);
      } catch (error: any) {
        console.error(`Error resuming run ${id}: ${error.message}`);
        process.exit(1);
      }
    });

  runsCmd
    .command('cancel <id>')
    .description('Cancel a run')
    .action(async (id) => {
      try {
        await callApi<any>(`/api/v1/control-center/runs/${encodeURIComponent(id)}/cancel`, 'POST');
        console.log(`Run ${id} cancelled successfully`);
      } catch (error: any) {
        console.error(`Error cancelling run ${id}: ${error.message}`);
        process.exit(1);
      }
    });

  const optimizeCmd = (program.commands.find((c) => c.name() === 'optimize') ?? program.command('optimize'));

  optimizeCmd
    .command('incidents')
    .option('--project <id>', 'Filter by project ID')
    .option('--machine <id>', 'Filter by machine ID')
    .option('--severity <level>', 'Filter by severity')
    .option('--json', 'Output JSON format')
    .description('List classified remediation incidents')
    .action(async (options) => {
      try {
        const params = new URLSearchParams();
        if (options.project) params.set('projectId', options.project);
        if (options.machine) params.set('machineId', options.machine);
        if (options.severity) params.set('severity', options.severity);
        const res = await callApi<{ incidents: any[] }>(`/api/v1/control-center/remediation/incidents?${params.toString()}`, 'GET');
        if (options.json) {
          console.log(JSON.stringify(res, null, 2));
        } else {
          printTable(res.incidents || [], [
            { name: 'Incident ID', key: 'incidentId' },
            { name: 'Severity', key: 'severity' },
            { name: 'Project', key: 'projectId' },
            { name: 'Failures', key: 'failureCount' },
            { name: 'State', key: 'remediationState' },
          ]);
        }
      } catch (error: any) {
        console.error(`Error listing incidents: ${error.message}`);
        process.exit(1);
      }
    });

  optimizeCmd
    .command('inspect <incidentId>')
    .option('--json', 'Output JSON format')
    .description('Inspect evidence for an incident')
    .action(async (incidentId) => {
      try {
        const res = await callApi<any>(`/api/v1/control-center/remediation/incidents/${encodeURIComponent(incidentId)}/evidence`, 'GET');
        console.log(JSON.stringify(res, null, 2));
      } catch (error: any) {
        console.error(`Error inspecting incident ${incidentId}: ${error.message}`);
        process.exit(1);
      }
    });

  optimizeCmd
    .command('plan <incidentId>')
    .option('--project <id>', 'Target project ID')
    .option('--json', 'Output JSON format')
    .description('Create a structured remediation plan for an incident')
    .action(async (incidentId, options) => {
      try {
        const res = await callApi<any>('/api/v1/control-center/remediation/plans', 'POST', {
          incidentId,
          projectId: options.project,
        });
        console.log(options.json ? JSON.stringify(res, null, 2) : `Created plan ${res.remediationId} (state: ${res.state}, type: ${res.repairType})`);
      } catch (error: any) {
        console.error(`Error creating plan: ${error.message}`);
        process.exit(1);
      }
    });

  optimizeCmd
    .command('preflight <remediationId>')
    .option('--json', 'Output JSON format')
    .description('Run preflight checks on a remediation plan')
    .action(async (remediationId, options) => {
      try {
        const res = await callApi<any>(`/api/v1/control-center/remediation/plans/${encodeURIComponent(remediationId)}/preflight`, 'POST');
        console.log(options.json ? JSON.stringify(res, null, 2) : `Plan ${res.remediationId}: ${res.state}`);
      } catch (error: any) {
        console.error(`Error running preflight: ${error.message}`);
        process.exit(1);
      }
    });

  optimizeCmd
    .command('approve <remediationId>')
    .option('--reason <text>', 'Approval reason')
    .option('--json', 'Output JSON format')
    .description('Approve a remediation plan')
    .action(async (remediationId, options) => {
      try {
        const res = await callApi<any>(`/api/v1/control-center/remediation/plans/${encodeURIComponent(remediationId)}/approve`, 'POST', {
          reason: options.reason,
        });
        console.log(options.json ? JSON.stringify(res, null, 2) : `Plan ${res.remediationId}: ${res.state}`);
      } catch (error: any) {
        console.error(`Error approving plan: ${error.message}`);
        process.exit(1);
      }
    });

  optimizeCmd
    .command('apply <remediationId>')
    .option('--json', 'Output JSON format')
    .description('Execute an approved remediation plan')
    .action(async (remediationId, options) => {
      try {
        const res = await callApi<any>(`/api/v1/control-center/remediation/plans/${encodeURIComponent(remediationId)}/execute`, 'POST');
        console.log(options.json ? JSON.stringify(res, null, 2) : `Plan ${res.remediationId}: ${res.state}`);
      } catch (error: any) {
        console.error(`Error executing plan: ${error.message}`);
        process.exit(1);
      }
    });

  optimizeCmd
    .command('verify <remediationId>')
    .option('--json', 'Output JSON format')
    .description('Independently verify an applied remediation')
    .action(async (remediationId, options) => {
      try {
        const res = await callApi<any>(`/api/v1/control-center/remediation/plans/${encodeURIComponent(remediationId)}/verify`, 'POST');
        console.log(options.json ? JSON.stringify(res, null, 2) : `Plan ${res.remediationId}: ${res.state} (${res.verificationResult?.summary ?? ''})`);
      } catch (error: any) {
        console.error(`Error verifying plan: ${error.message}`);
        process.exit(1);
      }
    });

  optimizeCmd
    .command('rollback <remediationId>')
    .option('--reason <text>', 'Rollback reason')
    .option('--json', 'Output JSON format')
    .description('Roll back an applied or verified remediation')
    .action(async (remediationId, options) => {
      try {
        const res = await callApi<any>(`/api/v1/control-center/remediation/plans/${encodeURIComponent(remediationId)}/rollback`, 'POST', {
          reason: options.reason,
        });
        console.log(options.json ? JSON.stringify(res, null, 2) : `Plan ${res.remediationId}: ${res.state}`);
      } catch (error: any) {
        console.error(`Error rolling back plan: ${error.message}`);
        process.exit(1);
      }
    });

  optimizeCmd
    .command('history')
    .option('--json', 'Output JSON format')
    .description('Show remediation plan history')
    .action(async (options) => {
      try {
        const res = await callApi<{ history: any[] }>('/api/v1/control-center/remediation/history', 'GET');
        if (options.json) {
          console.log(JSON.stringify(res, null, 2));
        } else {
          printTable(res.history || [], [
            { name: 'Remediation ID', key: 'remediationId' },
            { name: 'Incident', key: 'incidentId' },
            { name: 'Type', key: 'repairType' },
            { name: 'State', key: 'state' },
            { name: 'Updated', key: 'updatedAt' },
          ]);
        }
      } catch (error: any) {
        console.error(`Error fetching history: ${error.message}`);
        process.exit(1);
      }
    });
}
