import { describe, it, expect } from 'vitest';
import { checkSubscription, NO_SUBSCRIPTION_MESSAGE, OLD_PORTAL_MESSAGE } from '../src/install/entitlement.js';
import { findOrCreateProject } from '../src/install/project.js';
import { DevAuditApiError, type DevAuditProject, type Entitlement } from '../src/lib/devaudit-api.js';
import type { InstallContext, InstallPlan } from '../src/install/types.js';

// DevAudit-Installer#1346 D4 — `install` refuses an organisation without a subscription before it writes anything.

const ctx = (extra: Partial<InstallContext> = {}): InstallContext => ({ token: 't', baseUrl: 'https://devaudit.example', dryRun: false, repoRoot: '/nonexistent', ...extra }) as InstallContext;
const plan = { projectSlug: 'example-app' } as InstallPlan;
const project: DevAuditProject = { id: 'p1', slug: 'example-app', name: 'example-app' };
const entitled = (extra: Partial<Entitlement> = {}): Entitlement => ({ organisationId: 'o', organisationSlug: 'example-org', planId: 'team', entitled: true, ...extra });
const apiError = (status: number, body = '{}') => new DevAuditApiError(`HTTP ${status}`, status, body);

function client(opts: { project?: DevAuditProject | null; entitlement?: Entitlement | Error }) {
  const calls: string[] = [];
  return {
    calls,
    getProjectBySlug: async () => { calls.push('project'); return opts.project === undefined ? project : opts.project; },
    getEntitlement: async (p: { project: string } | { org: string }) => {
      calls.push(`entitlement:${JSON.stringify(p)}`);
      if (opts.entitlement instanceof Error) throw opts.entitlement;
      return opts.entitlement ?? entitled();
    },
  };
}

describe('checkSubscription (install)', () => {
  it('a dry run asks nothing', async () => {
    const c = client({});
    const r = await checkSubscription(ctx({ dryRun: true }), plan, c);
    expect(r.status).toBe('planned');
    expect(c.calls).toEqual([]);
  });

  it('an existing project is asked about by slug and passes when entitled', async () => {
    const c = client({ entitlement: entitled({ trialEndsAt: '2027-12-01T00:00:00Z' }) });
    const r = await checkSubscription(ctx(), plan, c);
    expect(r).toMatchObject({ status: 'ok', message: 'subscription active (plan team, organisation example-org; trial ends 2027-12-01)' });
    expect(c.calls).toEqual(['project', 'entitlement:{"project":"example-app"}']);
  });

  it('not entitled stops with the portal message, or a default sentence', async () => {
    await expect(checkSubscription(ctx(), plan, client({ entitlement: entitled({ entitled: false, message: 'Your DevAudit subscription has ended.' }) }))).rejects.toThrow('Your DevAudit subscription has ended.');
    await expect(checkSubscription(ctx(), plan, client({ entitlement: entitled({ entitled: false }) }))).rejects.toThrow(NO_SUBSCRIPTION_MESSAGE);
  });

  it('a new project is not asked about (the organisation is unknown); the portal decides at creation', async () => {
    const c = client({ project: null });
    const r = await checkSubscription(ctx(), plan, c);
    expect(r.status).toBe('skipped');
    expect(c.calls).toEqual(['project']);
  });

  it('404 means an old portal; 402 and 403 show the portal message; anything else is rethrown', async () => {
    await expect(checkSubscription(ctx(), plan, client({ entitlement: apiError(404) }))).rejects.toThrow(OLD_PORTAL_MESSAGE);
    await expect(checkSubscription(ctx(), plan, client({ entitlement: apiError(402, '{"message":"Resubscribe","error":"payment_required"}') }))).rejects.toThrow('Resubscribe');
    await expect(checkSubscription(ctx(), plan, client({ entitlement: apiError(403, '{"error":"forbidden"}') }))).rejects.toThrow('forbidden');
    await expect(checkSubscription(ctx(), plan, client({ entitlement: apiError(500) }))).rejects.toMatchObject({ status: 500 });
    await expect(checkSubscription(ctx(), plan, client({ entitlement: new TypeError('fetch failed') }))).rejects.toThrow('fetch failed');
  });
});

describe('findOrCreateProject refusals (install)', () => {
  const realFetch = globalThis.fetch;
  const withPortal = (answers: Array<{ status: number; body: unknown }>) => {
    let i = 0;
    globalThis.fetch = (async () => {
      const a = answers[Math.min(i++, answers.length - 1)]!;
      return new Response(JSON.stringify(a.body), { status: a.status });
    }) as typeof fetch;
  };

  it('a 402 from project creation stops the install with the portal message', async () => {
    const dir = await import('node:fs').then((fs) => fs.promises.mkdtemp(`${(process.env['TMPDIR'] ?? '/tmp')}/cli-install-ent-`));
    try {
      await import('node:child_process').then(({ execFileSync }) => {
        execFileSync('git', ['init', '-q'], { cwd: dir });
        execFileSync('git', ['remote', 'add', 'origin', 'https://github.com/example-org/example-app.git'], { cwd: dir });
      });
      withPortal([{ status: 200, body: [] }, { status: 402, body: { error: 'payment_required', message: 'Your DevAudit subscription has ended.' } }]);
      await expect(findOrCreateProject(ctx({ repoRoot: dir }), plan)).rejects.toThrow('Your DevAudit subscription has ended.');
      withPortal([{ status: 200, body: [] }, { status: 403, body: { error: 'Only org owners can create projects in this organisation' } }]);
      await expect(findOrCreateProject(ctx({ repoRoot: dir }), plan)).rejects.toThrow('Only org owners can create projects');
    } finally {
      globalThis.fetch = realFetch;
      await import('node:fs').then((fs) => fs.promises.rm(dir, { recursive: true, force: true }));
    }
  });
});
