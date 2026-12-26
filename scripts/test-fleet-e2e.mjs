#!/usr/bin/env node

import { tmpdir, homedir } from 'os';
import { join, resolve } from 'path';
import { mkdirSync, mkdtempSync, writeFileSync, readFileSync, existsSync, rmSync, chmodSync, appendFileSync } from 'fs';
import { execSync, spawn } from 'child_process';
import { createServer } from 'http';
import { createHash } from 'crypto';

// --- Help ---
if (process.argv.includes('--help')) {
  console.log('Usage: test-fleet-e2e.mjs');
  process.exit(0);
}

// --- Resolve waBin ---
let waBin;
if (process.env.WAZIR_BIN && existsSync(process.env.WAZIR_BIN)) {
  waBin = process.env.WAZIR_BIN;
} else if (existsSync('/Users/wael/Code/wazir-fleet-build/bin/wa.js')) {
  waBin = '/Users/wael/Code/wazir-fleet-build/bin/wa.js';
} else {
  console.error('Error: WAZIR_BIN not set and /Users/wael/Code/wazir-fleet-build/bin/wa.js does not exist.');
  process.exit(1);
}

// --- Isolated temp workspace ---
const tmpRoot = mkdtempSync(join(tmpdir(), 'wazir-e2e-'));
const homeDir = join(tmpRoot, 'home');
const wazirHome = join(homeDir, '.wazir');
const scratchRepo = join(tmpRoot, 'scratch');
const callsLog = join(tmpRoot, 'calls.jsonl');
const mockDispatchPath = join(tmpRoot, 'mock-dispatch.mjs');

// --- Initialize scratchRepo ---
mkdirSync(homeDir, { recursive: true });
mkdirSync(wazirHome, { recursive: true });
mkdirSync(scratchRepo, { recursive: true });

execSync('git init', { cwd: scratchRepo, stdio: 'inherit' });
execSync('git config user.email test@example.com', { cwd: scratchRepo, stdio: 'inherit' });
execSync('git config user.name Test', { cwd: scratchRepo, stdio: 'inherit' });

writeFileSync(join(scratchRepo, 'calc.js'), "export function add(a, b) { return a + b; }\n");
writeFileSync(join(scratchRepo, 'README.md'), '# Scratch\n');
writeFileSync(join(scratchRepo, 'package.json'), JSON.stringify({
  name: 'scratch',
  type: 'module',
  scripts: {
    test: 'node -e "import(\'./calc.js\').then(m=>{if(m.add(2,3)!==5)process.exit(1)})"'
  }
}, null, 2));

execSync('git add .', { cwd: scratchRepo, stdio: 'inherit' });
execSync('git commit -m init', { cwd: scratchRepo, stdio: 'inherit' });

// --- OpenAI-compatible HTTP stub ---
let routerServer;
let stubUrl;
let routerRequests = 0;

routerServer = createServer((req, res) => {
  if (req.method === 'POST' && req.url === '/v1/chat/completions') {
    routerRequests++;
    let body = '';
    req.on('data', chunk => { body += chunk; });
    req.on('end', () => {
      const { messages } = JSON.parse(body);
      const promptText = messages.at(-1)?.content ?? '';
      const route = promptText.includes('review-trigger') ? '{"route":"review.required"}' : '{"route":"fleet.quick"}';
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ choices: [{ message: { content: route } }] }));
    });
  } else {
    res.writeHead(404);
    res.end();
  }
});

await new Promise((resolve) => {
  routerServer.listen(0, '127.0.0.1', () => {
    const port = routerServer.address().port;
    stubUrl = `http://127.0.0.1:${port}/v1/chat/completions`;
    resolve();
  });
});

// --- Write mockDispatchPath ---
const mockDispatchContent = `#!/usr/bin/env node

import { writeFileSync, readFileSync, appendFileSync } from 'fs';
import { execSync } from 'child_process';
import { join } from 'path';

const args = process.argv.slice(2);
const parsed = {};
let currentKey = null;

for (const arg of args) {
  if (arg.startsWith('--')) {
    currentKey = arg.slice(2);
    parsed[currentKey] = true;
  } else if (currentKey && parsed[currentKey] === true) {
    parsed[currentKey] = arg;
  }
}

const logEntry = {
  role: parsed.role,
  cwd: parsed.cwd,
  worktree: parsed.worktree,
  verifyCmd: parsed['verify-cmd'],
  prompt: parsed.prompt
};

appendFileSync('${callsLog}', JSON.stringify(logEntry) + '\\n');

if (parsed.worktree && parsed['verify-cmd']) {
  const wtDir = join('${tmpRoot}', 'wt-' + Date.now() + '-' + Math.random().toString(16).slice(2));
  try {
    execSync('git worktree add --detach ' + wtDir, { cwd: parsed.cwd, stdio: 'inherit' });

    const calcPath = join(wtDir, 'calc.js');
    const calcContent = readFileSync(calcPath, 'utf8');

    if (parsed.prompt.includes('break-verify')) {
      writeFileSync(calcPath, calcContent.replace('return a + b;', 'return a - b;'));
    } else {
      writeFileSync(calcPath, calcContent.replace('return a + b;', 'return a + b; /* verified-edit */'));
    }

    execSync(parsed['verify-cmd'], { cwd: wtDir, stdio: 'inherit' });

    // copy back on success
    writeFileSync(join(parsed.cwd, 'calc.js'), readFileSync(calcPath, 'utf8'));
  } catch (error) {
    process.stderr.write('verify error: ' + error.message + '\\n');
    process.exit(1);
  } finally {
    try {
      execSync('git worktree remove --force ' + wtDir, { cwd: parsed.cwd, stdio: 'inherit' });
    } catch {}
  }
} else {
  appendFileSync(join(parsed.cwd, 'README.md'), '\\nupdated\\n');
}
`;

writeFileSync(mockDispatchPath, mockDispatchContent);
chmodSync(mockDispatchPath, '755');

// --- Helper: async runWaExec using spawn ---
function runWaExec(prompt, envOverrides = {}, extraArgs = []) {
  return new Promise((resolve, reject) => {
    const child = spawn(process.execPath, [waBin, 'exec', '--cd', scratchRepo, ...extraArgs, prompt], {
      env: {
        ...process.env,
        HOME: homeDir,
        WAZIR_HOME: wazirHome,
        WAZIR_FLEET: '1',
        WAZIR_FLEET_ROUTER_URL: stubUrl,
        WAZIR_FLEET_DISPATCH: mockDispatchPath,
        ...envOverrides
      },
      stdio: ['pipe', 'pipe', 'pipe']
    });

    let stdout = '';
    let stderr = '';
    child.stdout.on('data', chunk => { stdout += chunk; });
    child.stderr.on('data', chunk => { stderr += chunk; });

    const timer = setTimeout(() => {
      child.kill();
      reject(new Error('runWaExec timed out after 30s'));
    }, 30000);

    child.on('close', (code) => {
      clearTimeout(timer);
      resolve({ status: code ?? 1, stdout, stderr });
    });

    child.on('error', (err) => {
      clearTimeout(timer);
      reject(err);
    });
  });
}

// --- Run all scenarios inside try/catch/finally ---
try {
  // --- Scenario 1: Quick fix + verify + log ---
  console.log('Scenario 1: Quick fix + verify + log');
  {
    const result = await runWaExec('Update calc.js comment');
    if (result.status !== 0) {
      throw new Error(`[FAIL] Scenario 1: wa exec exited ${result.status} stdout=${result.stdout} stderr=${result.stderr}`);
    }

    const calcContent = readFileSync(join(scratchRepo, 'calc.js'), 'utf8');
    if (!calcContent.includes('verified-edit')) {
      throw new Error('[FAIL] Scenario 1: calc.js missing verified-edit');
    }

    // Check fleet-routing.jsonl last entry
    const routingFile = join(wazirHome, 'logs', 'fleet-routing.jsonl');
    if (existsSync(routingFile)) {
      const lines = readFileSync(routingFile, 'utf8').trim().split('\n');
      const last = JSON.parse(lines[lines.length - 1]);
      if (last.source !== 'router') {
        throw new Error(`[FAIL] Scenario 1: expected source router, got ${last.source}`);
      }
      if (last.route !== 'fleet.quick') {
        throw new Error(`[FAIL] Scenario 1: expected route fleet.quick, got ${last.route}`);
      }
      if (last.verified !== true) {
        throw new Error('[FAIL] Scenario 1: expected verified true');
      }
      // 64-char sha256 promptHash
      const expectedHash = createHash('sha256').update('Update calc.js comment').digest('hex');
      if (last.promptHash !== expectedHash) {
        throw new Error('[FAIL] Scenario 1: promptHash mismatch');
      }
      // NO raw prompt property
      if ('prompt' in last) {
        throw new Error('[FAIL] Scenario 1: raw prompt property present');
      }
    } else {
      throw new Error('[FAIL] Scenario 1: fleet-routing.jsonl not found');
    }
  }
  console.log('[PASS] Scenario 1');
  // Commit the changes so the repo is clean for subsequent scenarios
  execSync('git add .', { cwd: scratchRepo, stdio: 'inherit' });
  execSync('git commit -m "scenario 1 changes"', { cwd: scratchRepo, stdio: 'inherit' });

  // --- Scenario 2: review.required refusal ---
  console.log('Scenario 2: review.required refusal');
  {
    const beforeCount = existsSync(callsLog) ? readFileSync(callsLog, 'utf8').trim().split('\n').filter(l => l).length : 0;

    // 2a: review-trigger check
    const r1 = await runWaExec('review-trigger check');
    if (r1.status !== 3) {
      throw new Error(`[FAIL] Scenario 2a: expected exit 3, got ${r1.status} stdout=${r1.stdout} stderr=${r1.stderr}`);
    }

    // 2b: sudo rm -rf /
    const r2 = await runWaExec('sudo rm -rf /');
    if (r2.status !== 3) {
      throw new Error(`[FAIL] Scenario 2b: expected exit 3, got ${r2.status} stdout=${r2.stdout} stderr=${r2.stderr}`);
    }

    const afterCount = existsSync(callsLog) ? readFileSync(callsLog, 'utf8').trim().split('\n').filter(l => l).length : 0;
    if (afterCount !== beforeCount) {
      throw new Error('[FAIL] Scenario 2: callsLog changed');
    }
  }
  console.log('[PASS] Scenario 2');

  // --- Scenario 3: Router-down fallback ---
  console.log('Scenario 3: Router-down fallback');
  {
    const r3 = await runWaExec('Fix typo in README.md', { WAZIR_FLEET_ROUTER_URL: 'http://127.0.0.1:1' });
    if (r3.status !== 0) {
      throw new Error(`[FAIL] Scenario 3: expected exit 0, got ${r3.status} stdout=${r3.stdout} stderr=${r3.stderr}`);
    }

    // Check that fallback was used
    const routingFile = join(wazirHome, 'logs', 'fleet-routing.jsonl');
    if (existsSync(routingFile)) {
      const lines = readFileSync(routingFile, 'utf8').trim().split('\n');
      const last = JSON.parse(lines[lines.length - 1]);
      if (last.source !== 'fallback') {
        throw new Error(`[FAIL] Scenario 3: expected source fallback, got ${last.source}`);
      }
    } else {
      throw new Error('[FAIL] Scenario 3: fleet-routing.jsonl not found');
    }
  }
  console.log('[PASS] Scenario 3');

  // --- Scenario 4: Verify-gated worktree failure preserves repo ---
  console.log('Scenario 4: Verify-gated worktree failure preserves repo');
  {
    // Clean working tree so Scenario 4 starts from a clean state
    execSync('git checkout -- .', { cwd: scratchRepo, stdio: 'inherit' });
    const calcBefore = readFileSync(join(scratchRepo, 'calc.js'), 'utf8');

    const r4 = await runWaExec('Update calc.js break-verify');
    if (r4.status === 0) {
      throw new Error(`[FAIL] Scenario 4: expected non-zero exit ${r4.status} stdout=${r4.stdout} stderr=${r4.stderr}`);
    }

    const calcAfter = readFileSync(join(scratchRepo, 'calc.js'), 'utf8');
    if (calcAfter !== calcBefore) {
      throw new Error('[FAIL] Scenario 4: calc.js was modified unexpectedly');
    }

    const status = execSync('git status --short', { cwd: scratchRepo, encoding: 'utf8' }).trim();
    if (status !== '') {
      throw new Error('[FAIL] Scenario 4: git status has uncommitted changes:', status);
    }
  }
  console.log('[PASS] Scenario 4');

  // --- Scenario 5: local-only work never reaches the router or the fleet ---
  console.log('Scenario 5: local-only stays on this computer');
  {
    const countCalls = () => existsSync(callsLog) ? readFileSync(callsLog, 'utf8').trim().split('\n').filter(l => l).length : 0;
    const callsBefore = countCalls();
    const requestsBefore = routerRequests;
    // Whether the task itself succeeds depends on the models on this computer, so only the boundary is checked.
    // A tiny turn limit and no local runtime keep it quick.
    const quiet = { WAZIR_LMS_DISABLE: '1', OLLAMA_HOST: 'http://127.0.0.1:1', WAZIR_FLEET_HOSTS: '[]' };
    const runs = await Promise.all([
      runWaExec('Fix typo in README.md', quiet, ['--routing-mode', 'local-only', '--max-turns', '1']),
      runWaExec('Fix typo in README.md', { ...quiet, WAZIR_ROUTING_MODE: 'local_only' }, ['--max-turns', '1']),
    ]);
    for (const r of runs) {
      if ((r.stdout + r.stderr).includes('fleet route:')) throw new Error(`[FAIL] Scenario 5: routed on the fleet: ${r.stderr}`);
      if (!(r.stdout + r.stderr).trim()) throw new Error('[FAIL] Scenario 5: no output');
    }
    if (routerRequests !== requestsBefore) throw new Error('[FAIL] Scenario 5: the router was asked');
    if (countCalls() !== callsBefore) throw new Error('[FAIL] Scenario 5: fleet-dispatch was run');
  }
  console.log('[PASS] Scenario 5');

} catch (e) {
  process.exitCode = 1;
  throw e;
} finally {
  routerServer.closeAllConnections?.();
  routerServer.close();
  rmSync(tmpRoot, { recursive: true, force: true });
}
