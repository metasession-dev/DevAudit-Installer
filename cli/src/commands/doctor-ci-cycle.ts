import { promises as fs } from 'node:fs';
import { join } from 'node:path';
import type { Remediation } from '@metasession.co/devaudit-core';
import type { CheckResult, Finding } from '../lib/doctor-types.js';
import { defaultGh, type GhRunner } from '../lib/deploy-detect.js';
import { GITHUB_HOSTED, resolveRunnerLabel } from './doctor-config.js';

/**
 * DevAudit-Installer#1351 — `ci-cycle`: the cheap signs that CI takes longer than it needs to. Informational, never a
 * failure, and never changes the doctor exit code. Each finding points at the `ci-cycle-time` skill, which measures
 * the whole pipeline and ranks the fixes (`scripts/ci-cycle-report.sh` collects the same facts in full).
 *
 *  - `report-only-duplicates` (static): the report-only authenticated E2E step runs a project the gating E2E step
 *    already runs, so the same tests run twice and the second run can never fail the pull request.
 *  - `playwright-workers-1` (static): a Playwright config pins `workers` to 1 in CI.
 *  - `report-only-share` (live): in the latest successful run a report-only step took over 25% of the gating job.
 *  - `report-only-unreviewed` (live): the report-only step failed in at least 3 of the last 10 runs, so its failures
 *    are being ignored.
 *  - `single-runner` (live): one runner carries the CI label while 5 or more workflows are active.
 *  - `setup-runner-wait` (live): a run waited over 3 minutes in "Set up runner" while no other run of the repository was
 *    active, which points at the runner host's host-wide job lock shared by several repositories.
 *
 * The live findings read the last completed runs of the CI workflow (`ci.yml`, or the first `ci-<target>.yml` of a
 * multi-target repository) and the runner list through `gh api`; without `gh`, or
 * when `skipLive` is set (a re-check), only the static ones run.
 */

export interface CiCycleDeps {
  readonly gh?: GhRunner;
}

const guidance = (id: string, summary: string, plan: string[]): Remediation => ({ id, tier: 'C', summary, plan, needsPortal: false });
const SKILL = 'use the ci-cycle-time skill to measure the whole pipeline and rank the fixes';

const PLAYWRIGHT_CONFIGS = ['playwright.config.ts', 'playwright.config.js', 'playwright.config.mjs', 'playwright.config.cjs'];
/** `workers: 1` or `workers: process.env.CI ? 1 : …` */
const WORKERS_ONE = /\bworkers\s*:\s*(?:1\s*[,}\n]|process\.env\.CI\s*\?\s*1\s*:)/;
const REPORT_ONLY = /report-only/i;
const SHARE_THRESHOLD = 0.25;
const SHARE_MIN_SECONDS = 300;
const UNREVIEWED_MIN_FAILURES = 3;
const SAMPLE_RUNS = 10;
const SINGLE_RUNNER_MIN_WORKFLOWS = 5;
const SETUP_WAIT_SECONDS = 180;

interface Step {
  readonly name: string;
  readonly conclusion: string | null;
  readonly started_at: string | null;
  readonly completed_at: string | null;
}
interface Job {
  readonly started_at: string | null;
  readonly completed_at: string | null;
  readonly conclusion: string | null;
  readonly steps?: readonly Step[];
}

const seconds = (from: string | null, to: string | null): number | null => {
  if (!from || !to) return null;
  const s = (Date.parse(to) - Date.parse(from)) / 1000;
  return Number.isFinite(s) && s >= 0 ? s : null;
};

async function ghJson<T>(gh: GhRunner, cwd: string, path: string): Promise<T | null> {
  const r = await gh(['api', path], cwd);
  if (r.exitCode !== 0) return null;
  try {
    return JSON.parse(r.stdout) as T;
  } catch {
    return null;
  }
}

interface Gating {
  readonly jobSeconds: number;
  readonly reportOnlySeconds: number;
  readonly reportOnlyFailed: boolean;
  /** The job's start, and when its first step after "Set up job" began (null when it has none): the wait between is "Set up runner". */
  readonly started: string | null;
  readonly setupEnd: string | null;
}

/** The longest job of a run, with the seconds of its report-only steps and whether one of them failed. */
function gatingJob(jobs: readonly Job[]): Gating | null {
  let best: { jobSeconds: number; job: Job } | null = null;
  for (const job of jobs) {
    if (job.conclusion === 'skipped') continue;
    const s = seconds(job.started_at, job.completed_at);
    if (s !== null && (best === null || s > best.jobSeconds)) best = { jobSeconds: s, job };
  }
  if (best === null || best.jobSeconds === 0) return null;
  const steps = (best.job.steps ?? []).filter((st) => REPORT_ONLY.test(st.name));
  return {
    jobSeconds: best.jobSeconds,
    reportOnlySeconds: steps.reduce((sum, st) => sum + (seconds(st.started_at, st.completed_at) ?? 0), 0),
    reportOnlyFailed: steps.some((st) => st.conclusion === 'failure'),
    started: best.job.started_at,
    setupEnd: (best.job.steps ?? []).find((st) => st.name !== 'Set up job' && st.started_at)?.started_at ?? null,
  };
}

const minutes = (s: number): string => `${Math.round(s / 60)} min`;

export async function ciCycleCheck(
  consumer: { readonly repoRoot: string; readonly cfg: Record<string, unknown> },
  deps: CiCycleDeps = {},
  opts: { readonly skipLive?: boolean } = {},
): Promise<CheckResult> {
  const name = 'ci-cycle';
  const { repoRoot, cfg } = consumer;
  const findings: Finding[] = [];

  // --- static: the report-only step repeats a gating project ---------------------------------------------------
  const strings = (v: unknown): string[] | null => (Array.isArray(v) ? v.filter((x): x is string => typeof x === 'string') : null);
  const reportOnly = cfg['report_only_e2e_enabled'] === false ? [] : (strings(cfg['report_only_e2e_projects']) ?? strings(cfg['e2e_projects']) ?? []);
  const gatingProject = typeof cfg['e2e_project'] === 'string' && cfg['e2e_project'] !== '' ? (cfg['e2e_project'] as string) : 'smoke';
  if (reportOnly.includes(gatingProject)) {
    findings.push({
      subject: 'report-only-duplicates',
      detail: `the report-only authenticated E2E step runs ${reportOnly.join(', ')}, which includes "${gatingProject}", the project the gating E2E step already runs: those tests run twice on every pull request and merge, and the second run can never fail the job.`,
      remediation: guidance('trim-report-only-e2e', 'Stop the report-only step repeating the gating tests', [
        SKILL,
        `devaudit configure set report_only_e2e_projects <the projects the gating step does not run>   (or devaudit configure set report_only_e2e_enabled false)`,
      ]),
    });
  }

  // --- static: Playwright pinned to one worker in CI -------------------------------------------------------------
  const workingDirectory = typeof cfg['working_directory'] === 'string' && cfg['working_directory'] !== '' ? (cfg['working_directory'] as string) : '.';
  const pinned: string[] = [];
  for (const dir of new Set(['.', workingDirectory])) {
    for (const file of PLAYWRIGHT_CONFIGS) {
      const text = await fs.readFile(join(repoRoot, dir, file), 'utf-8').catch(() => null);
      if (text !== null && WORKERS_ONE.test(text)) pinned.push(dir === '.' ? file : `${dir}/${file}`);
    }
  }
  if (pinned.length > 0) {
    findings.push({
      subject: 'playwright-workers-1',
      detail: `${pinned.join(', ')} sets workers to 1 in CI. If the runner has more than one core, the suite runs serially while the other cores sit idle.`,
      remediation: guidance('raise-playwright-workers', 'Run Playwright with more than one worker in CI', [
        SKILL,
        "use the e2e-ci-reliability skill (references/worker-counts.md) to raise workers safely: one step at a time, running the tier twice at each",
      ]),
    });
  }

  // --- live: what the last runs and the runners show --------------------------------------------------------------
  let liveNote = '';
  if (opts.skipLive) {
    liveNote = ' (run times and runners not read in a re-check)';
  } else {
    const gh = deps.gh ?? defaultGh;
    // A multi-target repository has `ci-<target>.yml` and no `ci.yml` (DevAudit-Installer#1363).
    const workflows = await fs.readdir(join(repoRoot, '.github', 'workflows')).catch(() => [] as string[]);
    const ciFile = workflows.includes('ci.yml') ? 'ci.yml' : (workflows.filter((f) => /^ci-.+\.yml$/.test(f)).sort()[0] ?? 'ci.yml');
    const runs = await ghJson<{ workflow_runs?: Array<{ id: number }> }>(gh, repoRoot, `repos/{owner}/{repo}/actions/workflows/${ciFile}/runs?per_page=${SAMPLE_RUNS}&status=completed`);
    if (runs === null) {
      liveNote = ` (run times and runners not read: gh is unavailable or ${ciFile} has no runs)`;
    } else {
      const ids = (runs.workflow_runs ?? []).map((r) => r.id);
      const gating = await Promise.all(ids.map(async (id) => gatingJob((await ghJson<{ jobs?: Job[] }>(gh, repoRoot, `repos/{owner}/{repo}/actions/runs/${id}/jobs?per_page=100`))?.jobs ?? [])));
      const latest = gating.find((g) => g !== null) ?? null;
      if (latest !== null && latest.reportOnlySeconds / latest.jobSeconds > SHARE_THRESHOLD && latest.reportOnlySeconds >= SHARE_MIN_SECONDS) {
        findings.push({
          subject: 'report-only-share',
          detail: `a report-only step took ${minutes(latest.reportOnlySeconds)} of the ${minutes(latest.jobSeconds)} gating job (${Math.round((latest.reportOnlySeconds / latest.jobSeconds) * 100)}%) in the latest run, and it cannot fail the pull request.`,
          remediation: guidance('review-report-only-step', 'Decide whether the report-only step earns its time', [
            SKILL,
            'devaudit configure set report_only_e2e_enabled false   (the critical tier stays on the release pull request; set scheduled_full_regression for a nightly run)',
          ]),
        });
      }
      const failed = gating.filter((g) => g !== null && g.reportOnlyFailed).length;
      if (failed >= UNREVIEWED_MIN_FAILURES) {
        findings.push({
          subject: 'report-only-unreviewed',
          detail: `the report-only step failed in ${failed} of the last ${gating.length} runs of ${ciFile} and the job still passed: its failures are not blocking anything, so nobody has to act on them.`,
          remediation: guidance('assign-report-only-owner', 'Give the report-only failures an owner, or remove the step', [
            SKILL,
            'promote the step to a gate once stable, move it to the nightly run with someone who reads it, or devaudit configure set report_only_e2e_enabled false',
          ]),
        });
      }

      // A long wait in "Set up runner" while nothing else of this repository ran is not this repository's queue: the
      // runner host's job-started hook takes a host-wide lock, so jobs of other repositories on the host go first.
      const windows = (await ghJson<{ workflow_runs?: Array<{ id: number; run_started_at?: string; updated_at?: string }> }>(gh, repoRoot, 'repos/{owner}/{repo}/actions/runs?per_page=100'))?.workflow_runs ?? [];
      const hostWaits: number[] = [];
      gating.forEach((g, i) => {
        const wait = g === null ? null : seconds(g.started, g.setupEnd);
        if (g === null || wait === null || wait < SETUP_WAIT_SECONDS) return;
        const busy = windows.some((w) => w.id !== ids[i] && w.run_started_at && w.updated_at && Date.parse(w.run_started_at) <= Date.parse(g.setupEnd!) && Date.parse(w.updated_at) >= Date.parse(g.started!));
        if (!busy) hostWaits.push(wait);
      });
      if (hostWaits.length > 0) {
        findings.push({
          subject: 'setup-runner-wait',
          detail: `${hostWaits.length} of the last ${gating.length} runs of ${ciFile} waited over ${SETUP_WAIT_SECONDS / 60} minutes in "Set up runner" (longest ${minutes(Math.max(...hostWaits))}) while no other run of this repository was active. Several repositories share a self-hosted runner host and its job-started hook takes a host-wide lock, so their jobs wait for each other; adding runners for this repository does not help.`,
          remediation: guidance('move-light-jobs-off-the-host', 'Stop light jobs competing for the host-wide lock', [
            SKILL,
            'the lock is a runner-host change tracked outside DevAudit (docs/self-hosted-runner-ci.md, "Job isolation")',
            'optional: run light or docs-only jobs (status fallback, evidence upload, release registration) on a GitHub-hosted runner, where hosted minutes are acceptable',
          ]),
        });
      }

      const { label } = await resolveRunnerLabel(repoRoot, cfg, gh);
      if (label !== 'github-ci' && !GITHUB_HOSTED.test(label)) {
        const runners = await ghJson<{ runners?: Array<{ labels: Array<{ name: string }> }> }>(gh, repoRoot, 'repos/{owner}/{repo}/actions/runners?per_page=100');
        const workflows = await ghJson<{ workflows?: Array<{ state: string }> }>(gh, repoRoot, 'repos/{owner}/{repo}/actions/workflows?per_page=100');
        const carrying = (runners?.runners ?? []).filter((r) => r.labels.some((l) => l.name === label)).length;
        const active = (workflows?.workflows ?? []).filter((w) => w.state === 'active').length;
        if (carrying === 1 && active >= SINGLE_RUNNER_MIN_WORKFLOWS) {
          findings.push({
            subject: 'single-runner',
            detail: `one runner carries the label \`${label}\` and ${active} workflows are active: they all wait for it, one job at a time, so a long run queues the pull request gate behind it.`,
            remediation: guidance('add-runner-capacity', 'Add runner capacity or move heavy workflows off the pull request runner', [
              SKILL,
              'register a second runner with the label, or devaudit configure set scheduled_full_regression to a time nobody is waiting',
            ]),
          });
        }
      }
    }
  }

  if (findings.length === 0) {
    return { name, ok: true, detail: `no repeated report-only tests, single Playwright worker, slow report-only step or single busy runner found${liveNote}`, suspectedOrigin: 'consumer-drift' };
  }
  return { name, ok: true, detail: `${findings.length} way(s) to shorten CI${liveNote}`, suspectedOrigin: 'consumer-drift', findings };
}
