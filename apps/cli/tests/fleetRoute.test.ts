import { describe, it, expect } from 'vitest';
import { mkdtempSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  classifyPrompt,
  fallbackRoute,
  parseRouterReply,
  planDispatch,
  resolveFleetConfig,
  runFleetDispatch,
  type FleetConfig,
} from '../src/fleetRoute.js';

const cfg: FleetConfig = { enabled: true, routerUrl: 'http://router.test/v1/chat/completions', dispatchPath: '/bin/echo', routerTimeoutMs: 500 };

const reply = (content: string, status = 200) =>
  (async () => new Response(JSON.stringify({ choices: [{ message: { content } }] }), { status })) as unknown as typeof fetch;

describe('parseRouterReply', () => {
  it('reads a plain JSON route', () => {
    expect(parseRouterReply('{"version":"1","route":"fleet.quick"}')).toBe('fleet.quick');
  });
  it('strips an empty or full think block', () => {
    expect(parseRouterReply('<think></think>{"version":"1","route":"fleet.author"}')).toBe('fleet.author');
    expect(parseRouterReply('<think>multi\nline</think>\n {"route":"review.required"}')).toBe('review.required');
  });
  it('rejects unknown routes and junk', () => {
    expect(parseRouterReply('{"route":"fleet.everything"}')).toBeUndefined();
    expect(parseRouterReply('This is a simple request')).toBeUndefined();
    expect(parseRouterReply('')).toBeUndefined();
  });
});

describe('fallbackRoute', () => {
  it('flags risky requests for review', () => {
    expect(fallbackRoute('deploy to prod with sudo now')).toBe('review.required');
    expect(fallbackRoute('rm -rf the build folder')).toBe('review.required');
  });
  it('sends multi-file or design work to author', () => {
    expect(fallbackRoute('Refactor the auth module')).toBe('fleet.author');
    expect(fallbackRoute('Update src/a.ts and src/b.ts to share the helper')).toBe('fleet.author');
  });
  it('sends small single-file edits to quick', () => {
    expect(fallbackRoute('Fix the typo in README.md')).toBe('fleet.quick');
  });
});

describe('classifyPrompt', () => {
  it('uses the router when it answers', async () => {
    const d = await classifyPrompt('Fix typo', cfg, reply('<think></think>{"version":"1","route":"fleet.quick"}'));
    expect(d).toMatchObject({ route: 'fleet.quick', source: 'router' });
  });
  it('falls back on an unusable reply', async () => {
    const d = await classifyPrompt('Refactor the auth module', cfg, reply('I think author'));
    expect(d).toMatchObject({ route: 'fleet.author', source: 'fallback', detail: 'unusable router reply' });
  });
  it('falls back on HTTP errors and network failures', async () => {
    expect((await classifyPrompt('Fix typo', cfg, reply('', 500))).source).toBe('fallback');
    const boom = (async () => { throw new Error('ECONNREFUSED'); }) as unknown as typeof fetch;
    const d = await classifyPrompt('Fix typo', cfg, boom);
    expect(d).toMatchObject({ route: 'fleet.quick', source: 'fallback', detail: 'ECONNREFUSED' });
  });
  it('sends thinking off and the trained system prompt', async () => {
    let sent: any;
    const spy = (async (_u: string, init: any) => {
      sent = JSON.parse(init.body);
      return new Response(JSON.stringify({ choices: [{ message: { content: '{"route":"fleet.quick"}' } }] }));
    }) as unknown as typeof fetch;
    await classifyPrompt('x', cfg, spy);
    expect(sent.chat_template_kwargs).toEqual({ enable_thinking: false });
    expect(sent.messages[0].content).toMatch(/^You classify requests for AIOS/);
    expect(sent.temperature).toBe(0);
  });
});

describe('planDispatch', () => {
  it('maps routes to fleet-dispatch roles', () => {
    expect(planDispatch('fleet.quick', 'p', '/w').args).toEqual(['agent', '--role', 'quick', '--cwd', '/w', '--compact', '--prompt', 'p']);
    expect(planDispatch('fleet.author', 'p', '/w').role).toBe('author');
    expect(planDispatch('security.posture_review', 'p', '/w').role).toBe('audit');
  });
  it('never runs review.required or SAFIR routes', () => {
    for (const r of ['review.required', 'safir.directory_lookup', 'safir.mission_review'] as const) {
      const plan = planDispatch(r, 'p', '/w');
      expect(plan.args).toBeUndefined();
      expect(plan.refusal).toBeTruthy();
    }
  });
});

describe('resolveFleetConfig', () => {
  const home = mkdtempSync(path.join(os.tmpdir(), 'wazir-fleet-'));
  it('is off without config', () => {
    expect(resolveFleetConfig({ WAZIR_HOME: home }).enabled).toBe(false);
  });
  it('reads config.json and lets WAZIR_FLEET override it', () => {
    writeFileSync(path.join(home, 'config.json'), JSON.stringify({ fleet: { enabled: true, routerUrl: 'http://r/x' } }));
    expect(resolveFleetConfig({ WAZIR_HOME: home })).toMatchObject({ enabled: true, routerUrl: 'http://r/x' });
    expect(resolveFleetConfig({ WAZIR_HOME: home, WAZIR_FLEET: '0' }).enabled).toBe(false);
    expect(resolveFleetConfig({ WAZIR_HOME: path.join(home, 'none'), WAZIR_FLEET: '1' }).enabled).toBe(true);
  });
});

describe('runFleetDispatch', () => {
  it('streams output and returns the exit code', async () => {
    const chunks: string[] = [];
    const r = await runFleetDispatch(cfg, ['hello', 'fleet'], (t) => chunks.push(t));
    expect(r.code).toBe(0);
    expect(chunks.join('')).toContain('hello fleet');
  });
  it('reports a missing fleet-dispatch', async () => {
    const r = await runFleetDispatch({ ...cfg, dispatchPath: '/nonexistent/fleet-dispatch' }, [], () => {});
    expect(r.code).toBe(127);
  });
});
