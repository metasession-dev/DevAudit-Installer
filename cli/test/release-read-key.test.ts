import { describe, it, expect, afterEach, beforeEach } from 'vitest';
import { promises as fs } from 'node:fs';
import { execa } from 'execa';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { releaseSecretsCheck, isInstallerRepo } from '../src/commands/doctor-release-secrets.js';
import { runFix, type FixDeps } from '../src/commands/doctor-fix.js';
import { findReleaseProject, issueReleaseReadKey, RELEASE_READ_KEY_NAME, RELEASE_READ_KEY_SECRET, type IssueReleaseReadKeyResult, type SetSecret } from '../src/lib/release-read-key.js';
import { CHECK_EXPLANATIONS, gapsFromCheck } from '../src/lib/doctor-explain.js';
import type { DevAuditProject } from '../src/lib/devaudit-api.js';
import type { Proposal } from '../src/lib/doctor-types.js';

// DevAudit-Installer#1357 — the release read key: a doctor check, and a tier B fix that issues it and stores it as a secret.

const REMOTE = 'https://github.com/example-org/example-installer';
const project = (slug: string, repo_url: string | null = REMOTE): DevAuditProject => ({ id: `id-${slug}`, slug, name: slug, repo_url });

describe('findReleaseProject', () => {
  const projects = [project('installer'), project('other', 'https://github.com/example-org/other'), project('no-repo', null)];

  it('matches the repository address however the remote is written', () => {
    for (const remote of [REMOTE, `${REMOTE}.git`, 'git@github.com:example-org/example-installer.git', 'https://GitHub.com/Example-Org/Example-Installer/']) {
      expect(findReleaseProject(projects, remote)).toMatchObject({ kind: 'found', project: { slug: 'installer' } });
    }
  });

  it('says none for no match or no remote, and ambiguous for several', () => {
    expect(findReleaseProject(projects, 'https://github.com/example-org/nothing')).toEqual({ kind: 'none' });
    expect(findReleaseProject(projects, null)).toEqual({ kind: 'none' });
    expect(findReleaseProject([project('a'), project('b')], REMOTE)).toEqual({ kind: 'ambiguous', slugs: ['a', 'b'] });
  });

  it('an override names a project of the person, or finds none', () => {
    expect(findReleaseProject(projects, null, 'other')).toMatchObject({ kind: 'found', project: { slug: 'other' } });
    expect(findReleaseProject(projects, REMOTE, 'unknown')).toEqual({ kind: 'none' });
  });
});

describe('issueReleaseReadKey', () => {
  const realFetch = globalThis.fetch;
  let calls: string[] = [];
  let live: Array<{ id: string; name: string; revoked_at: string | null }> = [];
  let projects: DevAuditProject[] = [];
  beforeEach(() => { calls = []; live = []; projects = [project('installer')]; });
  afterEach(() => { globalThis.fetch = realFetch; });

  const portal = (): void => {
    globalThis.fetch = (async (url: string, init: RequestInit) => {
      const path = new URL(url).pathname;
      const method = init.method ?? 'GET';
      calls.push(`${method} ${path}${init.body ? ` ${String(init.body)}` : ''}`);
      if (method === 'GET' && path === '/api/projects') return new Response(JSON.stringify(projects), { status: 200 });
      if (method === 'GET' && path.endsWith('/api-keys')) return new Response(JSON.stringify(live), { status: 200 });
      if (method === 'POST' && path.endsWith('/api-keys')) return new Response(JSON.stringify({ id: 'new-key', name: RELEASE_READ_KEY_NAME, plainTextKey: 'mc_secret_value' }), { status: 201 });
      if (method === 'DELETE') return new Response('{}', { status: 200 });
      return new Response('{}', { status: 404 });
    }) as typeof fetch;
  };
  const opts = (setSecret: SetSecret, extra: Partial<Parameters<typeof issueReleaseReadKey>[0]> = {}) => ({
    baseUrl: 'https://devaudit.example', token: 'mctok_x', repoRoot: '/nonexistent', revokeExisting: false, remoteUrl: async () => REMOTE, setSecret, ...extra,
  });

  it('issues a viewer key on the project of this repository and hands its value only to the secret setter', async () => {
    portal();
    const seen: Array<[string, string]> = [];
    const r = await issueReleaseReadKey(opts(async (n, v) => (seen.push([n, v]), { ok: true })));
    expect(r).toEqual({ kind: 'issued', slug: 'installer', revoked: false });
    expect(seen).toEqual([[RELEASE_READ_KEY_SECRET, 'mc_secret_value']]);
    expect(calls).toContain(`POST /api/projects/id-installer/api-keys {"name":"${RELEASE_READ_KEY_NAME}","role":"viewer"}`);
    expect(JSON.stringify(r)).not.toContain('mc_secret_value');
  });

  it('asks for a slug when no project matches or several do, and takes one that is the person\'s', async () => {
    projects = [project('a', 'https://github.com/example-org/a'), project('b', 'https://github.com/example-org/b')];
    portal();
    const none = await issueReleaseReadKey(opts(async () => ({ ok: true })));
    expect(none).toEqual({ kind: 'project-needed', reason: 'none', slugs: ['a', 'b'] });
    expect(calls.some((c) => c.startsWith('POST'))).toBe(false);
    const named = await issueReleaseReadKey(opts(async () => ({ ok: true }), { project: 'b' }));
    expect(named).toMatchObject({ kind: 'issued', slug: 'b' });
  });

  it('a live key of the name is not replaced unless asked; replacing revokes it before issuing', async () => {
    live = [{ id: 'old-key', name: RELEASE_READ_KEY_NAME, revoked_at: null }];
    portal();
    expect(await issueReleaseReadKey(opts(async () => ({ ok: true })))).toEqual({ kind: 'exists-live', slug: 'installer' });
    expect(calls.some((c) => c.startsWith('DELETE') || c.startsWith('POST'))).toBe(false);
    const r = await issueReleaseReadKey(opts(async () => ({ ok: true }), { revokeExisting: true }));
    expect(r).toEqual({ kind: 'issued', slug: 'installer', revoked: true });
    const revoke = calls.findIndex((c) => c === 'DELETE /api/projects/id-installer/api-keys/old-key');
    const issue = calls.findIndex((c) => c.startsWith('POST /api/projects/id-installer/api-keys'));
    expect(revoke).toBeGreaterThanOrEqual(0);
    expect(revoke).toBeLessThan(issue);
  });

  it('when the secret cannot be set, the new key is revoked and nothing is left live', async () => {
    portal();
    const r = await issueReleaseReadKey(opts(async () => ({ ok: false, error: 'gh: not logged in' })));
    expect(r).toEqual({ kind: 'secret-failed', slug: 'installer', error: 'gh: not logged in' });
    expect(calls).toContain('DELETE /api/projects/id-installer/api-keys/new-key');
  });
});

describe('the release-secrets doctor check', () => {
  const dirs: string[] = [];
  afterEach(async () => {
    await Promise.all(dirs.splice(0).map((d) => fs.rm(d, { recursive: true, force: true })));
  });
  async function repo(installer: boolean): Promise<string> {
    const dir = await fs.mkdtemp(join(tmpdir(), 'cli-release-secrets-'));
    dirs.push(dir);
    if (installer) {
      await fs.mkdir(join(dir, 'scripts'), { recursive: true });
      await fs.mkdir(join(dir, '.github', 'workflows'), { recursive: true });
      await fs.writeFile(join(dir, 'scripts', 'publish-to-portal.sh'), '#!/usr/bin/env bash\n');
      await fs.writeFile(join(dir, '.github', 'workflows', 'release.yml'), `env:\n  K: \${{ secrets.${RELEASE_READ_KEY_SECRET} }}\n`);
    }
    return dir;
  }
  const secrets = (names: string[] | 'fail') => async () => (names === 'fail' ? { exitCode: 1, stdout: '' } : { exitCode: 0, stdout: JSON.stringify(names.map((name) => ({ name }))) });

  it('is absent outside the installer repository', async () => {
    expect(await isInstallerRepo(await repo(false))).toBe(false);
    expect(await releaseSecretsCheck(await repo(false), { gh: secrets([]) })).toBeNull();
  });

  it('is ok when both secrets exist', async () => {
    const r = await releaseSecretsCheck(await repo(true), { gh: secrets(['DEVAUDIT_PUBLISH_TOKEN', RELEASE_READ_KEY_SECRET, 'OTHER']) });
    expect(r).toMatchObject({ name: 'release-secrets', ok: true });
  });

  it('proposes the tier B fix for a missing read key and guidance for a missing publish token', async () => {
    const r = await releaseSecretsCheck(await repo(true), { gh: secrets([]) });
    expect(r!.ok).toBe(false);
    const read = r!.findings!.find((f) => f.subject === 'read-key-missing')!;
    expect(read.remediation).toMatchObject({ id: 'issue-release-read-key', tier: 'B', needsPortal: true });
    const pub = r!.findings!.find((f) => f.subject === 'publish-token-missing')!;
    expect(pub.remediation).toMatchObject({ tier: 'C' });
    expect(pub.remediation!.plan.join(' ')).toContain('gh secret set DEVAUDIT_PUBLISH_TOKEN');
    const onlyRead = await releaseSecretsCheck(await repo(true), { gh: secrets(['DEVAUDIT_PUBLISH_TOKEN']) });
    expect(onlyRead!.findings!.map((f) => f.subject)).toEqual(['read-key-missing']);
  });

  it('reports nothing as missing when gh cannot list secrets, and names only (never a value)', async () => {
    const r = await releaseSecretsCheck(await repo(true), { gh: secrets('fail') });
    expect(r).toMatchObject({ ok: true });
    expect(r!.detail).toContain('not checked');
    expect(r!.findings).toBeUndefined();
  });

  it('has an explanation for the check and each finding, and becomes a gap', async () => {
    for (const k of ['release-secrets', 'release-secrets:read-key-missing', 'release-secrets:publish-token-missing']) expect(CHECK_EXPLANATIONS[k], k).toBeDefined();
    const r = await releaseSecretsCheck(await repo(true), { gh: secrets([]) });
    expect(gapsFromCheck(r!).length).toBe(2);
  });
});

describe('doctor --fix issue-release-read-key (tier B)', () => {
  const proposal: Proposal = {
    check: 'release-secrets', subject: 'read-key-missing', detail: 'd',
    remediation: { id: 'issue-release-read-key', tier: 'B', summary: 'Issue the release read key', plan: ['p'], needsPortal: true },
  };
  const ask = (over: Partial<NonNullable<FixDeps['ask']>> = {}): NonNullable<FixDeps['ask']> => ({
    confirm: async () => true, input: async () => 'typed', select: async () => 'x', nonInteractiveReason: () => null, ...over,
  });
  const deps = (over: Partial<FixDeps> = {}): FixDeps => ({
    repoRoot: '/nonexistent', baseUrl: '', credential: async () => ({ token: 'mctok_x', baseUrl: 'https://devaudit.example', source: 'env' }), ...over,
  });
  const base0 = { yes: false, dryRun: false, json: false };
  const issued = (revoked = false): IssueReleaseReadKeyResult => ({ kind: 'issued', slug: 'installer', revoked });

  it('issues and stores the key after a typed reason and a confirmation, without printing a value', async () => {
    const seen: unknown[] = [];
    const r = await runFix([proposal], deps({ ask: ask(), issueReleaseReadKey: async (o) => (seen.push(o), issued()) }), base0);
    expect(r.outcomes[0]).toMatchObject({ status: 'applied', tier: 'B' });
    expect(r.outcomes[0]!.message).toContain("project 'installer'");
    expect(r.outcomes[0]!.message).toContain(RELEASE_READ_KEY_SECRET);
    expect(seen[0]).toMatchObject({ baseUrl: 'https://devaudit.example', token: 'mctok_x', revokeExisting: false });
  });

  it('never runs without an interactive terminal, even with --yes', async () => {
    let called = false;
    const r = await runFix([proposal], deps({ ask: ask({ nonInteractiveReason: () => 'no TTY' }), issueReleaseReadKey: async () => (called = true, issued()) }), { ...base0, yes: true });
    expect(r.outcomes[0]!.status).toBe('unapplied');
    expect(called).toBe(false);
  });

  it('a declined confirmation changes nothing', async () => {
    let called = false;
    const r = await runFix([proposal], deps({ ask: ask({ confirm: async () => false }), issueReleaseReadKey: async () => (called = true, issued()) }), base0);
    expect(r.outcomes[0]!.status).toBe('unapplied');
    expect(called).toBe(false);
  });

  it('asks for the project slug when none matches, and uses the typed one', async () => {
    const slugs: Array<string | undefined> = [];
    let n = 0;
    const issue = async (o: { project?: string }): Promise<IssueReleaseReadKeyResult> => {
      slugs.push(o.project);
      return n++ === 0 ? { kind: 'project-needed', reason: 'none', slugs: ['a'] } : issued();
    };
    const asked: string[] = [];
    const r = await runFix([proposal], deps({ ask: ask({ input: async (m) => (asked.push(m), m.includes('slug') ? 'installer' : 'typed reason') }), issueReleaseReadKey: issue as never }), base0);
    expect(r.outcomes[0]!.status).toBe('applied');
    expect(slugs).toEqual([undefined, 'installer']);
    expect(asked.some((m) => m.includes('DevAudit project slug'))).toBe(true);
  });

  it('replaces a live key only after a second confirmation, and reports a failed secret honestly', async () => {
    let n = 0;
    const first = async (o: { revokeExisting: boolean }): Promise<IssueReleaseReadKeyResult> => (n++ === 0 ? { kind: 'exists-live', slug: 'installer' } : (expect(o.revokeExisting).toBe(true), issued(true)));
    const ok = await runFix([proposal], deps({ ask: ask(), issueReleaseReadKey: first as never }), base0);
    expect(ok.outcomes[0]!.message).toContain('revoked the previous key');
    let confirms = 0;
    const declinedSecond = await runFix([proposal], deps({ ask: ask({ confirm: async () => (confirms += 1) === 1 }), issueReleaseReadKey: async () => ({ kind: 'exists-live', slug: 'installer' }) }), base0);
    expect(declinedSecond.outcomes[0]!.status).toBe('unapplied');
    const failed = await runFix([proposal], deps({ ask: ask(), issueReleaseReadKey: async () => ({ kind: 'secret-failed', slug: 'installer', error: 'gh: not logged in' }) }), base0);
    expect(failed.outcomes[0]).toMatchObject({ status: 'failed' });
    expect(failed.outcomes[0]!.message).toContain('nothing is left behind');
  });

  it('a missing personal access token is a failure with the credential message, not a crash', async () => {
    const { DeferralCredentialError } = await import('../src/lib/release-deferral-api.js');
    const r = await runFix([proposal], deps({ ask: ask(), credential: async () => { throw new DeferralCredentialError('Sign in first: devaudit auth login'); } }), base0);
    expect(r.outcomes[0]).toMatchObject({ status: 'failed', message: 'Sign in first: devaudit auth login' });
  });

  it('--dry-run changes nothing', async () => {
    let called = false;
    const r = await runFix([proposal], deps({ ask: ask(), issueReleaseReadKey: async () => (called = true, issued()) }), { ...base0, dryRun: true });
    expect(r.outcomes[0]!.status).toBe('planned');
    expect(called).toBe(false);
  });
});

describe('devaudit doctor --fix, through the real command, in the installer repository (no sdlc-config.json)', () => {
  const BIN = resolve(dirname(fileURLToPath(import.meta.url)), '..', 'bin', 'devaudit.js');
  const dirs: string[] = [];
  afterEach(async () => {
    await Promise.all(dirs.splice(0).map((d) => fs.rm(d, { recursive: true, force: true })));
  });

  /** An installer-shaped repository and a `gh` that lists only the publish token as a secret. */
  async function installer(): Promise<{ dir: string; env: NodeJS.ProcessEnv }> {
    const dir = await fs.mkdtemp(join(tmpdir(), 'cli-release-secrets-cmd-'));
    dirs.push(dir);
    await fs.mkdir(join(dir, 'scripts'), { recursive: true });
    await fs.mkdir(join(dir, '.github', 'workflows'), { recursive: true });
    await fs.mkdir(join(dir, 'bin'), { recursive: true });
    await fs.writeFile(join(dir, 'scripts', 'publish-to-portal.sh'), '#!/usr/bin/env bash\n');
    await fs.writeFile(join(dir, '.github', 'workflows', 'release.yml'), `K: \${{ secrets.${RELEASE_READ_KEY_SECRET} }}\n`);
    await fs.writeFile(join(dir, 'bin', 'gh'), '#!/bin/sh\nif [ "$1" = secret ] && [ "$2" = list ]; then echo \'[{"name":"DEVAUDIT_PUBLISH_TOKEN"}]\'; exit 0; fi\nexit 1\n', { mode: 0o755 });
    await execa('git', ['init', '-q'], { cwd: dir });
    return { dir, env: { ...process.env, PATH: `${join(dir, 'bin')}:${process.env['PATH'] ?? ''}`, CI: '' } };
  }

  // The stub gh is a POSIX shell script on a ':'-separated PATH, so these two run on Linux and macOS; the check's own logic is
  // covered on every platform above with a fake gh runner.
  it.skipIf(process.platform === 'win32')('reports the missing read key and plans the tier B fix in a dry run, changing nothing', async () => {
    const { dir, env } = await installer();
    const r = await execa('node', [BIN, 'doctor', '--json', '--fix', '--dry-run'], { cwd: dir, env, reject: false });
    const json = JSON.parse(r.stdout) as { onboarding: Array<{ name: string; ok: boolean }>; fix?: { outcomes: Array<{ id: string; tier: string; status: string }> } };
    expect(json.onboarding.find((c) => c.name === 'release-secrets')).toMatchObject({ ok: false });
    expect(json.fix?.outcomes).toEqual([expect.objectContaining({ id: 'issue-release-read-key', tier: 'B', status: 'planned' })]);
  }, 60_000);

  it.skipIf(process.platform === 'win32')('does not apply it without an interactive terminal, even with --yes', async () => {
    const { dir, env } = await installer();
    const r = await execa('node', [BIN, 'doctor', '--json', '--fix', '--yes'], { cwd: dir, env, reject: false });
    const json = JSON.parse(r.stdout) as { fix?: { outcomes: Array<{ id: string; status: string }> } };
    expect(json.fix?.outcomes).toEqual([expect.objectContaining({ id: 'issue-release-read-key', status: 'unapplied' })]);
  }, 60_000);

  it('applies nothing outside the installer repository', async () => {
    const dir = await fs.mkdtemp(join(tmpdir(), 'cli-release-secrets-none-'));
    dirs.push(dir);
    await execa('git', ['init', '-q'], { cwd: dir });
    const r = await execa('node', [BIN, 'doctor', '--json', '--fix', '--dry-run'], { cwd: dir, reject: false });
    const json = JSON.parse(r.stdout) as { onboarding: Array<{ name: string }>; fix?: { outcomes: unknown[] } };
    expect(json.onboarding.some((c) => c.name === 'release-secrets')).toBe(false);
    expect(json.fix?.outcomes).toEqual([]);
  }, 60_000);
});
