#!/usr/bin/env node
import { execFileSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { hostname, userInfo } from 'node:os';
import path from 'node:path';

let raw = '';
process.stdin.setEncoding('utf8');
for await (const chunk of process.stdin) {
  raw += chunk;
}

const request = JSON.parse(raw.trim() || '{}');
const prompt = String(request.prompt ?? '');
const worktreeRoot = process.cwd();
const headSha = existsSync(path.join(worktreeRoot, '.git'))
  ? execFileSync('git', ['rev-parse', 'HEAD'], { cwd: worktreeRoot, encoding: 'utf8' }).trim()
  : 'unknown';

const sleepMatch = prompt.match(/SLEEP_MS=(\d+)/);
if (sleepMatch) {
  const ms = Number(sleepMatch[1]);
  await new Promise((resolve) => setTimeout(resolve, ms));
}

process.stdout.write(`${JSON.stringify({
  type: 'tool_call',
  path: 'tools/phoenicia/compile.mjs',
  payload: {
    workerHost: hostname(),
    workerUser: userInfo().username,
    workerPid: process.pid,
    headSha,
    prompt,
  },
})}\n`);

process.stdout.write(`${JSON.stringify({
  type: 'result',
  payload: {
    status: 'completed',
    workerHost: hostname(),
    workerUser: userInfo().username,
    headSha,
  },
})}\n`);
