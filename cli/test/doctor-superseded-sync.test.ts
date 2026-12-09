import { describe, it, expect, beforeAll, afterAll, afterEach } from 'vitest';
import { promises as fs } from 'node:fs';
import { join } from 'node:path';
import { setupServer } from 'msw/node';
import { http, HttpResponse } from 'msw';
import { buildDeferralContext, checkSupersededTicketSync, runDeferralChecks } from '../src/commands/doctor-deferral.js';
import { fixtureRepo } from './helpers-doctor-fixture.js';

// DevAudit-Installer#1390 — `devaudit doctor` flags a ticket the repository moved to superseded-releases/ whose
// portal release is not superseded. close-out-release.sh moves manifest predecessor tickets whatever the portal says,
// and the portal supersedes at close-out only a predecessor that was already deferred, so the two can disagree.

const BASE = 'https://devaudit.test';
const cfg = { project_slug: 'fixture', devaudit: { project_slug: 'fixture', base_url: BASE } };

const server = setupServer();
beforeAll(() => server.listen({ onUnhandledFrame: 'error' }));
afterAll(() => server.close());
afterEach(() => {
  server.resetHandlers();
  delete process.env['DEVAUDIT_VIEWER_API_KEY'];
});

type Latest = Record<string, unknown>;
const portal = (map: Record<string, Latest>) =>
  http.get(`${BASE}/api/ci/releases/resolve`, ({ request }) => {
    const l = map[new URL(request.url).searchParams.get('versionPrefix') ?? ''];
    return l ? HttpResponse.json({ latest: l }) : new HttpResponse(null, { status: 404 });
  });

async function ctxFor(dir: string) {
  return buildDeferralContext(dir, cfg, async () => null);
}

async function supersededTicket(dir: string, req: string, status = 'SUPERSEDED', by = 'REQ-200') {
  const d = join(dir, 'compliance', 'superseded-releases');
  await fs.mkdir(d, { recursive: true });
  await fs.writeFile(join(d, `RELEASE-TICKET-${req}.md`), `# Release Ticket: ${req}\n\n**Status:** ${status}\n**Superseded by:** ${by}\n`);
}

describe('superseded-ticket-sync (#1390)', () => {
  it('flags a SUPERSEDED ticket whose portal release is deferred, and says an admin supersedes it by hand', async () => {
    process.env['DEVAUDIT_VIEWER_API_KEY'] = 'viewer-secret';
    server.use(portal({ 'REQ-100': { id: 'rel-100', status: 'deferred' } }));
    const dir = await fixtureRepo(cfg);
    await supersededTicket(dir, 'REQ-100');
    const r = await checkSupersededTicketSync(await ctxFor(dir));
    expect(r.ok).toBe(false);
    expect(r.findings).toHaveLength(1);
    expect(r.findings?.[0]?.detail).toContain("portal release is 'deferred'");
    expect(r.findings?.[0]?.detail).toContain('into REQ-200');
    expect(r.findings?.[0]?.detail).toContain('Absorbed and deferred releases');
    expect(r.findings?.[0]?.remediation).toMatchObject({ id: 'supersede-on-portal', tier: 'C', needsPortal: true });
    expect(r.findings?.[0]?.remediation?.data).toMatchObject({ version: 'REQ-100', releaseId: 'rel-100', portalStatus: 'deferred' });
  });

  it('is clean when the portal says superseded, and ignores released and unknown releases', async () => {
    process.env['DEVAUDIT_VIEWER_API_KEY'] = 'viewer-secret';
    server.use(portal({ 'REQ-101': { status: 'superseded' }, 'REQ-102': { status: 'released' } }));
    const dir = await fixtureRepo(cfg);
    await supersededTicket(dir, 'REQ-101');
    await supersededTicket(dir, 'REQ-102');
    await supersededTicket(dir, 'REQ-103'); // not on the portal: 404
    const r = await checkSupersededTicketSync(await ctxFor(dir));
    expect(r.ok).toBe(true);
    expect(r.findings).toBeUndefined();
  });

  it('only reads tickets whose Status is SUPERSEDED', async () => {
    process.env['DEVAUDIT_VIEWER_API_KEY'] = 'viewer-secret';
    server.use(portal({ 'REQ-104': { status: 'draft' } }));
    const dir = await fixtureRepo(cfg);
    await supersededTicket(dir, 'REQ-104', 'RELEASED'); // reused REQ: original scope superseded, later scope released
    const r = await checkSupersededTicketSync(await ctxFor(dir));
    expect(r.ok).toBe(true);
  });

  it('skips with a note when there is no viewer key, no directory, or the portal is unreachable', async () => {
    const dir = await fixtureRepo(cfg);
    expect((await checkSupersededTicketSync(await ctxFor(dir))).detail).toContain('skipped (no compliance/superseded-releases/)');
    await supersededTicket(dir, 'REQ-105');
    const noKey = await checkSupersededTicketSync(await ctxFor(dir));
    expect(noKey.ok).toBe(true);
    expect(noKey.detail).toContain('skipped (no viewer key');
    process.env['DEVAUDIT_VIEWER_API_KEY'] = 'viewer-secret';
    server.use(http.get(`${BASE}/api/ci/releases/resolve`, () => new HttpResponse(null, { status: 503 })));
    const down = await checkSupersededTicketSync(await ctxFor(dir));
    expect(down.ok).toBe(true);
    expect(down.detail).toContain('portal portal returned 503');
  });

  it('is one of the deferral checks doctor runs', async () => {
    const dir = await fixtureRepo(cfg);
    const names = (await runDeferralChecks(await ctxFor(dir))).map((c) => c.name);
    expect(names).toContain('superseded-ticket-sync');
  });
});
