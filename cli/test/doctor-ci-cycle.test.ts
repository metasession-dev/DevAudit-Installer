import { describe, it, expect, afterEach } from 'vitest';
import { promises as fs } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { ciCycleCheck } from '../src/commands/doctor-ci-cycle.js';
import { CHECK_EXPLANATIONS, gapsFromCheck } from '../src/lib/doctor-explain.js';
import type { GhRunner } from '../src/lib/deploy-detect.js';

// DevAudit-Installer#1351 — the `ci-cycle` doctor check: report-only cost, one Playwright worker, one runner.

const dirs: string[] = [];
afterEach(async () => {
  await Promise.all(dirs.splice(0).map((d) => fs.rm(d, { recursive: true, force: true })));
});
async function repo(files: Record<string, string> = {}): Promise<string> {
  const dir = await fs.mkdtemp(join(tmpdir(), 'cli-doctor-ci-cycle-'));
  dirs.push(dir);
  for (const [path, content] of Object.entries(files)) {
    await fs.mkdir(join(dir, path, '..'), { recursive: true });
    await fs.writeFile(join(dir, path), content);
  }
  return dir;
}
const subjects = (r: Awaited<ReturnType<typeof ciCycleCheck>>) => (r.findings ?? []).map((f) => f.subject);

const at = (minute: number): string => new Date(Date.UTC(2026, 11, 1, 16, minute)).toISOString();
/** A completed job of `total` minutes whose report-only step takes `reportOnly` of them and ends with `conclusion`. */
const job = (total: number, reportOnly: number, conclusion = 'success') => ({
  jobs: [
    { started_at: at(0), completed_at: at(total), conclusion: 'success', steps: [
      { name: 'E2E Tests', conclusion: 'success', started_at: at(0), completed_at: at(total - reportOnly) },
      { name: 'Authenticated E2E (report-only)', conclusion, started_at: at(total - reportOnly), completed_at: at(total) },
    ] },
    { started_at: at(0), completed_at: at(1), conclusion: 'success', steps: [] },
  ],
});

/** A fake gh answering `gh api <path>` from a table keyed by the path's tail, and `variable list` with a runner label. */
function fakeGh(opts: { readonly windows?: unknown[]; readonly jobs?: Record<number, unknown>; readonly runIds?: number[]; readonly runners?: unknown; readonly workflows?: number; readonly fail?: boolean }): GhRunner {
  return async (args) => {
    if (opts.fail) return { exitCode: 1, stdout: '' };
    if (args[0] === 'variable') return { exitCode: 0, stdout: JSON.stringify([{ name: 'CI_RUNNER_LABEL', value: 'example-ci' }]) };
    const path = String(args[1]);
    if (path.includes('/workflows/ci.yml/runs')) return { exitCode: 0, stdout: JSON.stringify({ workflow_runs: (opts.runIds ?? [1]).map((id) => ({ id })) }) };
    const m = /\/actions\/runs\/(\d+)\/jobs/.exec(path);
    if (m) return { exitCode: 0, stdout: JSON.stringify(opts.jobs?.[Number(m[1])] ?? job(40, 31)) };
    if (path.endsWith('/actions/runs?per_page=100')) return { exitCode: 0, stdout: JSON.stringify({ workflow_runs: opts.windows ?? [] }) };
    if (path.includes('/actions/runners')) return { exitCode: 0, stdout: JSON.stringify(opts.runners ?? { runners: [] }) };
    if (path.includes('/actions/workflows?')) return { exitCode: 0, stdout: JSON.stringify({ workflows: Array.from({ length: opts.workflows ?? 0 }, () => ({ state: 'active' })) }) };
    return { exitCode: 1, stdout: '' };
  };
}

describe('the ci-cycle doctor check (#1351): static findings', () => {
  it('is quiet and ok for a project with nothing to report, without gh', async () => {
    const r = await ciCycleCheck({ repoRoot: await repo(), cfg: { e2e_projects: ['critical'] } }, { gh: fakeGh({ fail: true }) });
    expect(r).toMatchObject({ name: 'ci-cycle', ok: true });
    expect(r.findings).toBeUndefined();
    expect(r.detail).toContain('gh is unavailable');
  });

  it('names a report-only step that repeats the gating project, and honours the opt-outs', async () => {
    const gh = fakeGh({ fail: true });
    const dup = await ciCycleCheck({ repoRoot: await repo(), cfg: { e2e_projects: ['smoke', 'critical'] } }, { gh });
    expect(subjects(dup)).toEqual(['report-only-duplicates']);
    expect(dup.ok).toBe(true);
    expect(dup.findings![0]!.detail).toContain('"smoke"');
    expect(subjects(await ciCycleCheck({ repoRoot: await repo(), cfg: { e2e_projects: ['smoke'], report_only_e2e_enabled: false } }, { gh }))).toEqual([]);
    expect(subjects(await ciCycleCheck({ repoRoot: await repo(), cfg: { e2e_projects: ['smoke'], report_only_e2e_projects: ['critical'] } }, { gh }))).toEqual([]);
    expect(subjects(await ciCycleCheck({ repoRoot: await repo(), cfg: { e2e_project: 'quick', e2e_projects: ['quick'] } }, { gh }))).toEqual(['report-only-duplicates']);
  });

  it('finds one Playwright worker in CI, at the root and in the working directory, and not a larger count', async () => {
    const gh = fakeGh({ fail: true });
    for (const text of ['workers: process.env.CI ? 1 : undefined,', '  workers: 1,\n']) {
      expect(subjects(await ciCycleCheck({ repoRoot: await repo({ 'playwright.config.ts': text }), cfg: {} }, { gh }))).toEqual(['playwright-workers-1']);
    }
    const sub = await ciCycleCheck({ repoRoot: await repo({ 'web/playwright.config.ts': 'workers: 1,' }), cfg: { working_directory: 'web' } }, { gh });
    expect(sub.findings![0]!.detail).toContain('web/playwright.config.ts');
    for (const text of ['workers: process.env.CI ? 4 : undefined,', 'workers: 10,', 'fullyParallel: true,']) {
      expect(subjects(await ciCycleCheck({ repoRoot: await repo({ 'playwright.config.ts': text }), cfg: {} }, { gh }))).toEqual([]);
    }
  });
});

/** A 40 minute job that spent `setup` minutes between its start and its first real step. */
const waitJob = (setup: number) => ({
  jobs: [{ started_at: at(0), completed_at: at(40), conclusion: 'success', steps: [
    { name: 'Set up job', conclusion: 'success', started_at: at(0), completed_at: at(0) },
    { name: 'Checkout', conclusion: 'success', started_at: at(setup), completed_at: at(40) },
  ] }],
});

describe('the ci-cycle doctor check (#1351): the host-wide runner lock', () => {
  const cfg = { e2e_projects: ['critical'] };
  const other = { id: 2, run_started_at: at(-30), updated_at: at(5) };

  it('reports a long Set up runner wait while nothing else of the repository ran', async () => {
    const r = await ciCycleCheck({ repoRoot: await repo(), cfg }, { gh: fakeGh({ jobs: { 1: waitJob(20) }, windows: [{ id: 1, run_started_at: at(-1), updated_at: at(40) }] }) });
    expect(subjects(r)).toEqual(['setup-runner-wait']);
    expect(r.findings![0]!.detail).toContain('longest 20 min');
    expect(r.findings![0]!.remediation!.plan.join(' ')).toContain('GitHub-hosted');
  });

  it('stays quiet when another run of the repository was active, the wait was short, or there is no step to measure to', async () => {
    const busy = await ciCycleCheck({ repoRoot: await repo(), cfg }, { gh: fakeGh({ jobs: { 1: waitJob(20) }, windows: [{ id: 1, run_started_at: at(-1), updated_at: at(40) }, other] }) });
    expect(subjects(busy)).toEqual([]);
    expect(subjects(await ciCycleCheck({ repoRoot: await repo(), cfg }, { gh: fakeGh({ jobs: { 1: waitJob(2) }, windows: [] }) }))).toEqual([]);
    expect(subjects(await ciCycleCheck({ repoRoot: await repo(), cfg }, { gh: fakeGh({ jobs: { 1: job(40, 4) }, windows: [] }) }))).toEqual([]);
  });
});

describe('the ci-cycle doctor check (#1351): live findings', () => {
  const cfg = { e2e_projects: ['critical'] };

  it('reports a report-only step over a quarter of the gating job, with its minutes', async () => {
    const r = await ciCycleCheck({ repoRoot: await repo(), cfg }, { gh: fakeGh({ jobs: { 1: job(40, 31) } }) });
    expect(subjects(r)).toEqual(['report-only-share']);
    expect(r.findings![0]!.detail).toContain('31 min of the 40 min');
    expect(r.findings![0]!.detail).toContain('78%');
  });

  it('does not report a short or small report-only step', async () => {
    expect(subjects(await ciCycleCheck({ repoRoot: await repo(), cfg }, { gh: fakeGh({ jobs: { 1: job(40, 4) } }) }))).toEqual([]);
    expect(subjects(await ciCycleCheck({ repoRoot: await repo(), cfg }, { gh: fakeGh({ jobs: { 1: job(40, 8) } }) }))).toEqual([]);
  });

  it('reports failures nobody reviewed only from three failed runs', async () => {
    const failing = (n: number) => Object.fromEntries(Array.from({ length: 10 }, (_, i) => [i + 1, job(40, 4, i < n ? 'failure' : 'success')]));
    const ids = Array.from({ length: 10 }, (_, i) => i + 1);
    expect(subjects(await ciCycleCheck({ repoRoot: await repo(), cfg }, { gh: fakeGh({ runIds: ids, jobs: failing(2) }) }))).toEqual([]);
    const r = await ciCycleCheck({ repoRoot: await repo(), cfg }, { gh: fakeGh({ runIds: ids, jobs: failing(3) }) });
    expect(subjects(r)).toEqual(['report-only-unreviewed']);
    expect(r.findings![0]!.detail).toContain('3 of the last 10');
  });

  it('reports one runner for five or more workflows, and nothing for two runners, few workflows or a hosted runner', async () => {
    const one = { runners: [{ status: 'online', labels: [{ name: 'self-hosted' }, { name: 'example-ci' }] }] };
    const two = { runners: [...one.runners, ...one.runners] };
    const run = (runners: unknown, workflows: number, c: Record<string, unknown> = cfg) => ciCycleCheck({ repoRoot: '/nonexistent', cfg: c }, { gh: fakeGh({ jobs: { 1: job(40, 4) }, runners, workflows }) });
    expect(subjects(await run(one, 18))).toEqual(['single-runner']);
    expect((await run(one, 18)).findings![0]!.detail).toContain('18 workflows');
    expect(subjects(await run(two, 18))).toEqual([]);
    expect(subjects(await run(one, 4))).toEqual([]);
    expect(subjects(await run(one, 18, { ...cfg, runner: 'ubuntu-latest' }))).toEqual([]);
  });

  it('skips the live reads in a re-check, and never fails the check', async () => {
    const r = await ciCycleCheck({ repoRoot: await repo(), cfg: { e2e_projects: ['smoke'] } }, { gh: fakeGh({ jobs: { 1: job(40, 31) } }) }, { skipLive: true });
    expect(subjects(r)).toEqual(['report-only-duplicates']);
    expect(r.ok).toBe(true);
    expect(r.detail).toContain('not read in a re-check');
  });
});

describe('the ci-cycle doctor check: which CI workflow it reads (#1363)', () => {
  it('reads ci-<target>.yml in a multi-target repository that has no ci.yml', async () => {
    const dir = await repo({ '.github/workflows/ci-web.yml': 'name: CI\n', '.github/workflows/ci-api.yml': 'name: CI\n' });
    const paths: string[] = [];
    const gh: GhRunner = async (args) => { paths.push(String(args[1])); return { exitCode: 1, stdout: '' }; };
    const r = await ciCycleCheck({ repoRoot: dir, cfg: {} }, { gh });
    expect(paths[0]).toContain('/actions/workflows/ci-api.yml/runs');
    expect(r.detail).toContain('ci-api.yml has no runs');
  });

  it('prefers ci.yml when it exists', async () => {
    const dir = await repo({ '.github/workflows/ci.yml': 'name: CI\n', '.github/workflows/ci-web.yml': 'name: CI\n' });
    const paths: string[] = [];
    const gh: GhRunner = async (args) => { paths.push(String(args[1])); return { exitCode: 1, stdout: '' }; };
    await ciCycleCheck({ repoRoot: dir, cfg: {} }, { gh });
    expect(paths[0]).toContain('/actions/workflows/ci.yml/runs');
  });
});

describe('the ci-cycle explanations (#1351)', () => {
  it('every finding has an explanation that names the skill or its fix', async () => {
    for (const subject of ['report-only-duplicates', 'playwright-workers-1', 'report-only-share', 'report-only-unreviewed', 'single-runner', 'setup-runner-wait']) {
      const e = CHECK_EXPLANATIONS[`ci-cycle:${subject}`];
      expect(e, subject).toBeDefined();
      expect(e!.guidance.length).toBeGreaterThan(40);
    }
    expect(CHECK_EXPLANATIONS['ci-cycle']!.guidance).toContain('ci-cycle-time');
  });

  it('becomes one gap per finding even though the check is ok', async () => {
    const r = await ciCycleCheck({ repoRoot: await repo({ 'playwright.config.ts': 'workers: 1,' }), cfg: { e2e_projects: ['smoke'] } }, { gh: fakeGh({ fail: true }) });
    expect(gapsFromCheck(r)).toHaveLength(2);
  });
});
