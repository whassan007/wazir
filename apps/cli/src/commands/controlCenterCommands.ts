import { Command } from 'commander';
import fs from 'fs';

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
    const tokenPath = `${process.env.HOME || process.env.USERPROFILE}/.wazir/local-operator.token`;
    return fs.readFileSync(tokenPath, 'utf8').trim();
  } catch (error) {
    throw new Error('No authentication token found. Set WAZIR_API_TOKEN or create ~/.wazir/local-operator.token');
  }
}

async function callApi<T>(endpoint: string, method: string = 'GET', body?: any): Promise<T> {
  const apiUrl = getApiUrl();
  const token = getAuthToken();
  
  try {
    const response = await fetch(`${apiUrl}${endpoint}`, {
      method,
      headers: {
        'Authorization': `Bearer ${token}`,
        'Content-Type': 'application/json',
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    
    if (!response.ok) {
      if (response.status === 401) {
        throw new Error('Authentication failed. Please check your token.');
      }
      throw new Error(`API request failed with status ${response.status}: ${response.statusText}`);
    }
    
    return (await response.json()) as T;
  } catch (error: any) {
    if (error.code === 'ECONNREFUSED' || error.message.includes('fetch failed')) {
      throw new Error('Control Plane API is offline or unreachable. Please ensure the service is running.');
    }
    throw error;
  }
}

function printTable(data: any[], columns: {name: string, key: string}[]) {
  if (data.length === 0) {
    console.log('No data to display');
    return;
  }
  const rows = data.map(row => {
    const out: Record<string, unknown> = {};
    for (const col of columns) out[col.name] = row[col.key];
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
        const result = await callApi<FleetStatus[]>('/api/v1/control-center/fleet/discover', 'POST');
        
        if (options.json) {
          console.log(JSON.stringify(result, null, 2));
        } else {
          printTable(result, [
            { name: 'ID', key: 'id' },
            { name: 'Name', key: 'name' },
            { name: 'Status', key: 'status' },
            { name: 'Created At', key: 'createdAt' }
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
        const result = await callApi<FleetStatus[]>('/api/v1/control-center/fleet', 'GET');
        
        if (options.json) {
          console.log(JSON.stringify(result, null, 2));
        } else {
          printTable(result, [
            { name: 'ID', key: 'id' },
            { name: 'Name', key: 'name' },
            { name: 'Status', key: 'status' },
            { name: 'Created At', key: 'createdAt' }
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
        const result = await callApi<FleetStatus>(`/api/v1/control-center/machines/${id}`, 'GET');
        
        if (options.json) {
          console.log(JSON.stringify(result, null, 2));
        } else {
          printTable([result], [
            { name: 'ID', key: 'id' },
            { name: 'Name', key: 'name' },
            { name: 'Status', key: 'status' },
            { name: 'Created At', key: 'createdAt' }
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

  const modelsCmd = (program.commands.find((c) => c.name() === 'models') ?? program.command('models'));

  if (!modelsCmd.commands.some((c) => c.name() === 'list')) modelsCmd
    .command('list')
    .option('--json', 'Output JSON format')
    .description('List all models')
    .action(async (options) => {
      try {
        const result = await callApi<Model[]>('/api/v1/control-center/models', 'GET');
        
        if (options.json) {
          console.log(JSON.stringify(result, null, 2));
        } else {
          printTable(result, [
            { name: 'ID', key: 'id' },
            { name: 'Name', key: 'name' },
            { name: 'Version', key: 'version' },
            { name: 'Created At', key: 'createdAt' }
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
        const result = await callApi<Endpoint[]>('/api/v1/control-center/endpoints', 'GET');
        
        if (options.json) {
          console.log(JSON.stringify(result, null, 2));
        } else {
          printTable(result, [
            { name: 'ID', key: 'id' },
            { name: 'Name', key: 'name' },
            { name: 'URL', key: 'url' },
            { name: 'Status', key: 'status' },
            { name: 'Created At', key: 'createdAt' }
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
        const result = await callApi<any>(`/api/v1/control-center/endpoints/${id}/test`, 'POST');
        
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
        const result = await callApi<Run[]>('/api/v1/control-center/runs', 'GET');
        
        if (options.json) {
          console.log(JSON.stringify(result, null, 2));
        } else {
          printTable(result, [
            { name: 'ID', key: 'id' },
            { name: 'Name', key: 'name' },
            { name: 'Status', key: 'status' },
            { name: 'Created At', key: 'createdAt' },
            { name: 'Updated At', key: 'updatedAt' }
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
        const result = await callApi<Run>(`/api/v1/control-center/runs/${id}`, 'GET');
        
        if (options.json) {
          console.log(JSON.stringify(result, null, 2));
        } else {
          printTable([result], [
            { name: 'ID', key: 'id' },
            { name: 'Name', key: 'name' },
            { name: 'Status', key: 'status' },
            { name: 'Created At', key: 'createdAt' },
            { name: 'Updated At', key: 'updatedAt' }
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
        await callApi<any>(`/api/v1/control-center/runs/${id}/pause`, 'POST');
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
        await callApi<any>(`/api/v1/control-center/runs/${id}/resume`, 'POST');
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
        await callApi<any>(`/api/v1/control-center/runs/${id}/cancel`, 'POST');
        console.log(`Run ${id} cancelled successfully`);
      } catch (error: any) {
        console.error(`Error cancelling run ${id}: ${error.message}`);
        process.exit(1);
      }
    });
}
