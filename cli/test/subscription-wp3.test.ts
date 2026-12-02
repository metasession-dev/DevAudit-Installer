import { describe, it, expect, afterEach } from 'vitest';
import { promises as fs } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { subscriptionCheck } from '../src/commands/doctor-subscription.js';
import { CHECK_EXPLANATIONS, gapsFromCheck } from '../src/lib/doctor-explain.js';
import { DevAuditApiError, DevAuditClient, type Entitlement } from '../src/lib/devaudit-api.js';
import { npmRegistryKeys, npmRegistryManualCommands, setNpmRegistry, unsetNpmRegistry, type NpmRunner } from '../src/lib/npm-registry.js';
import { runAuthLogin } from '../src/commands/auth/login.js';
import { runAuthLogout } from '../src/commands/auth/logout.js';

// DevAudit-Installer#1346 WP3 — the entitlement client, the `subscription` doctor check, and the npm registry config.

const AUTH = { token: 'mctok_x', baseUrl: 'https://devaudit.example' };
const cfg = { devaudit: { project_slug: 'example-app' } };
const entitled = (extra: Partial<Entitlement> = {}): Entitlement => ({ organisationId: 'o1', organisationSlug: 'example-org', planId: 'team', entitled: true, trialEndsAt: null, ...extra });
const apiError = (status: number, body = '{}') => new DevAuditApiError(`GET /api/entitlement → HTTP ${status}`, status, body);

describe('DevAuditClient.getEntitlement', () => {
  const realFetch = globalThis.fetch;
  afterEach(() => {
    globalThis.fetch = realFetch;
  });

  it('asks for exactly one of org or project, with the token, and returns the answer', async () => {
    const seen: Array<{ url: string; token: string | undefined }> = [];
    globalThis.fetch = (async (url: string, init: RequestInit) => {
      seen.push({ url, token: (init.headers as Record<string, string>)['x-devaudit-token'] });
      return new Response(JSON.stringify(entitled({ trialEndsAt: '2027-01-01T00:00:00Z' })), { status: 200 });
    }) as typeof fetch;
    const client = new DevAuditClient({ token: 'mctok_x', baseUrl: 'https://devaudit.example/' });
    expect((await client.getEntitlement({ project: 'my app' })).planId).toBe('team');
    await client.getEntitlement({ org: 'example-org' });
    expect(seen).toEqual([
      { url: 'https://devaudit.example/api/entitlement?project=my%20app', token: 'mctok_x' },
      { url: 'https://devaudit.example/api/entitlement?org=example-org', token: 'mctok_x' },
    ]);
  });

  it('throws the API error type on a non-200', async () => {
    globalThis.fetch = (async () => new Response('{"error":"forbidden"}', { status: 403 })) as typeof fetch;
    const client = new DevAuditClient({ token: 't', baseUrl: 'https://devaudit.example' });
    await expect(client.getEntitlement({ org: 'x' })).rejects.toMatchObject({ name: 'DevAuditApiError', status: 403 });
  });
});

describe('the subscription doctor check', () => {
  const token = async () => AUTH;

  it('says how to sign in when there is no token, without calling the portal', async () => {
    let called = false;
    const r = await subscriptionCheck({ cfg }, { token: async () => null, entitlement: async () => { called = true; return entitled(); } });
    expect(r).toMatchObject({ name: 'subscription', ok: true });
    expect(r.detail).toBe('Sign in (`devaudit auth login`) to check the subscription.');
    expect(called).toBe(false);
  });

  it('is ok when entitled, and adds the trial end date', async () => {
    const plain = await subscriptionCheck({ cfg }, { token, entitlement: async () => entitled() });
    expect(plain).toMatchObject({ ok: true, detail: 'active (plan team, organisation example-org)' });
    const trial = await subscriptionCheck({ cfg }, { token, entitlement: async () => entitled({ trialEndsAt: '2027-12-01T00:00:00.000Z' }) });
    expect(trial.detail).toBe('active (plan team, organisation example-org; trial ends 2027-12-01)');
  });

  it('asks the portal about the project named in the config', async () => {
    const seen: string[] = [];
    await subscriptionCheck({ cfg: { project_slug: 'flat-slug' } }, { token, entitlement: async (_a, p) => { seen.push(p); return entitled(); } });
    await subscriptionCheck({ cfg }, { token, entitlement: async (_a, p) => { seen.push(p); return entitled(); } });
    expect(seen).toEqual(['flat-slug', 'example-app']);
    expect((await subscriptionCheck({ cfg: {} }, { token })).detail).toContain('no project slug');
  });

  it('is not ok when not entitled, with the portal message', async () => {
    const r = await subscriptionCheck({ cfg }, { token, entitlement: async () => entitled({ entitled: false, message: 'Your DevAudit subscription has ended.' }) });
    expect(r.ok).toBe(false);
    expect(r.detail).toBe('Your DevAudit subscription has ended.');
    expect(r.findings![0]!.subject).toBe('not-entitled');
    const fallback = await subscriptionCheck({ cfg }, { token, entitlement: async () => entitled({ entitled: false }) });
    expect(fallback.detail).toBe('The organisation has no active DevAudit subscription.');
  });

  it('maps 401, 404, other 4xx, 5xx and an unreachable portal', async () => {
    const run = (e: unknown) => subscriptionCheck({ cfg }, { token, entitlement: async () => { throw e; } });
    expect(await run(apiError(401))).toMatchObject({ ok: false, findings: [{ subject: 'token-invalid' }] });
    expect(await run(apiError(404))).toMatchObject({ ok: false, findings: [{ subject: 'portal-unsupported' }] });
    const refused = await run(apiError(403, '{"error":"forbidden"}'));
    expect(refused.ok).toBe(false);
    expect(refused.detail).toContain('HTTP 403');
    expect(refused.detail).toContain('forbidden');
    for (const e of [apiError(503), new TypeError('fetch failed')]) {
      const r = await run(e);
      expect(r.ok).toBe(true);
      expect(r.findings![0]!.subject).toBe('unreachable');
    }
  });

  it('every finding has an explanation, and a lapsed org becomes a gap', async () => {
    for (const s of ['not-entitled', 'token-invalid', 'portal-unsupported', 'refused', 'unreachable']) expect(CHECK_EXPLANATIONS[`subscription:${s}`], s).toBeDefined();
    expect(CHECK_EXPLANATIONS['subscription']).toBeDefined();
    const r = await subscriptionCheck({ cfg }, { token, entitlement: async () => entitled({ entitled: false, message: 'ended' }) });
    expect(gapsFromCheck(r)).toHaveLength(1);
  });
});

describe('the npm registry config', () => {
  const recorder = (exitCode = 0): { run: NpmRunner; calls: string[][] } => {
    const calls: string[][] = [];
    return { calls, run: async (args) => { calls.push([...args]); return { exitCode }; } };
  };

  it('names the scoped registry and the token key from the base URL', () => {
    expect(npmRegistryKeys('https://devaudit.ai')).toEqual({
      registryKey: '@metasession.co:registry',
      registryUrl: 'https://devaudit.ai/api/npm/',
      tokenKey: '//devaudit.ai/api/npm/:_authToken',
    });
    expect(npmRegistryKeys('http://localhost:3000/').tokenKey).toBe('//localhost:3000/api/npm/:_authToken');
    expect(npmRegistryKeys('https://host.example/portal/').registryUrl).toBe('https://host.example/portal/api/npm/');
    expect(npmRegistryKeys('https://host.example/portal/').tokenKey).toBe('//host.example/portal/api/npm/:_authToken');
  });

  it('sets and deletes both keys at user level', async () => {
    const set = recorder();
    expect(await setNpmRegistry('https://devaudit.ai', 'mctok_x', set.run)).toBe(true);
    expect(set.calls).toEqual([
      ['config', 'set', '--location=user', '@metasession.co:registry', 'https://devaudit.ai/api/npm/'],
      ['config', 'set', '--location=user', '//devaudit.ai/api/npm/:_authToken', 'mctok_x'],
    ]);
    const del = recorder();
    expect(await unsetNpmRegistry('https://devaudit.ai', del.run)).toBe(true);
    expect(del.calls).toEqual([
      ['config', 'delete', '--location=user', '@metasession.co:registry'],
      ['config', 'delete', '--location=user', '//devaudit.ai/api/npm/:_authToken'],
    ]);
    expect(await setNpmRegistry('https://devaudit.ai', 'mctok_x', recorder(1).run)).toBe(false);
  });

  it('the commands printed for a failed npm never contain the token', () => {
    const commands = npmRegistryManualCommands('https://devaudit.ai').join('\n');
    expect(commands).toContain('<your DevAudit token>');
    expect(commands).not.toContain('mctok_');
  });
});

describe('auth login and logout', () => {
  const realFetch = globalThis.fetch;
  const realHome = process.env['HOME'];
  const realXdg = process.env['XDG_CONFIG_HOME'];
  let home = '';
  afterEach(async () => {
    globalThis.fetch = realFetch;
    if (realHome === undefined) delete process.env['HOME']; else process.env['HOME'] = realHome;
    if (realXdg === undefined) delete process.env['XDG_CONFIG_HOME']; else process.env['XDG_CONFIG_HOME'] = realXdg;
    if (home) await fs.rm(home, { recursive: true, force: true });
  });

  it('login writes the npm config after storing the token; a failing npm only warns', async () => {
    home = await fs.mkdtemp(join(tmpdir(), 'cli-auth-npm-'));
    process.env['HOME'] = home;
    process.env['XDG_CONFIG_HOME'] = join(home, '.config');
    globalThis.fetch = (async () => new Response('[]', { status: 200 })) as typeof fetch;
    const ok: string[][] = [];
    await runAuthLogin({ token: 'mctok_abc', baseUrl: 'https://devaudit.example' }, { npm: async (a) => { ok.push([...a]); return { exitCode: 0 }; } });
    expect(ok.map((c) => c[3])).toEqual(['@metasession.co:registry', '//devaudit.example/api/npm/:_authToken']);
    expect(ok[1]![4]).toBe('mctok_abc');
    // npm failing never fails the login
    await expect(runAuthLogin({ token: 'mctok_abc', baseUrl: 'https://devaudit.example' }, { npm: async () => ({ exitCode: 1 }) })).resolves.toBeUndefined();
  });

  it('logout removes the npm entries of the stored base URL, and never fails when npm does', async () => {
    home = await fs.mkdtemp(join(tmpdir(), 'cli-auth-npm-'));
    process.env['HOME'] = home;
    process.env['XDG_CONFIG_HOME'] = join(home, '.config');
    globalThis.fetch = (async () => new Response('[]', { status: 200 })) as typeof fetch;
    await runAuthLogin({ token: 'mctok_abc', baseUrl: 'https://devaudit.example' }, { npm: async () => ({ exitCode: 0 }) });
    const calls: string[][] = [];
    await runAuthLogout({ npm: async (a) => { calls.push([...a]); return { exitCode: 0 }; } });
    expect(calls.map((c) => `${c[1]} ${c[3]}`)).toEqual(['delete @metasession.co:registry', 'delete //devaudit.example/api/npm/:_authToken']);
    await expect(runAuthLogout({ npm: async () => ({ exitCode: 1 }) })).resolves.toBeUndefined();
  });
});
