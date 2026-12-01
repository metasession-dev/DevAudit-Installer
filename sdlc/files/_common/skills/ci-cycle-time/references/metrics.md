# Metrics: what `ci-cycle-report.sh` measures and what to make of it

All times are minutes. The script reads the last `RUNS` completed runs of the gating workflow (newest first) and the last 100 runs of every workflow.

## Fields

| Field | Meaning |
| --- | --- |
| `runs[].queueMinutes` | The gating job's `started_at` minus its `created_at`: time waiting for a runner. |
| `runs[].runMinutes` | The gating job's own execution time. The gating job is the longest job of the run. |
| `runs[].reportOnlyFailed` | A step whose name contains "report-only" failed in that run (it did not fail the job). |
| `latestJob.steps[]` | Every timed step of the newest run's gating job: `minutes`, `share` of the job (0 to 1), `reportOnly`. |
| `repeats.commitsRunMoreThanOnce` | Commits tested by two or more workflow runs, with the workflows. Normal for a PR (CI plus feature E2E); a problem when the same tier appears twice. |
| `repeats.byWorkflow` | Runs per workflow in the sample: which workflows occupy the runner. |
| `runners.list` | Registered runners: `status`, `busy`, `labels`. Empty when the token cannot read them (repository admin needed). |
| `runners.activeWorkflows` | Active workflows in the repository; all that use the runner label compete for it. |
| `pullRequests[].docsOnly` | The PR changed only documentation or evidence paths (`docs/`, `SDLC/`, `compliance/`, `.devaudit/`, `evidence/`, `pending-releases/`, issue templates, `*.md`). |
| `config` | The `sdlc-config.json` keys that decide CI cost; absent keys are defaults. |
| `playwright` | `workers` lines (line number first) and the project names found in the Playwright config. |
| `notes` | What could not be read. Never turn a note into a finding. |

## Thresholds

These are rules of thumb; state the number and the threshold it crossed.

| Signal | Worth reporting when |
| --- | --- |
| Time from push to PR result | median over 15 minutes (target 10 to 15) |
| Queue | median over 5 minutes, or any run over 15 |
| One step | over 25% of the gating job and over 5 minutes |
| Report-only step | over 25% of the job; or it repeats a project the gating step ran; or it failed in 3 or more of the last 10 runs |
| Same tier more than once for one commit | any, unless the second run is a different tier |
| Workers | `workers` 1 (or a constant below the core count) in CI on a runner with several cores; unknown core count: ask |
| Runner | one runner carrying the label while 5 or more workflows are active, or `busy` for most of the sample |
| Documentation-only PRs | any that ran the full gate (cost = their `runMinutes` plus queue) |
| Failed or re-run gating runs | over 10% of the sample: each re-run repeats the whole bill |

## Estimating minutes saved

- **Per PR**: the minutes the change removes from the gating job (a removed step's `minutes`; a parallelised step's `minutes` times (1 minus 1 over the new worker count) when the tests are independent), plus the queue minutes it removes (a removed step shortens every job queued behind it).
- **Per week**: per-PR saving times the weekly number of runs it applies to. Count runs per week from the sample's span; a changed key affects only the runs of the workflow it generates.
- **Contention**: when queue dominates, the saving of a change is the runner-minutes it frees, not the job's own time. Say so.
- **Parallelism**: "twice the workers" is at most half the step's time; measure with 2 workers before 8 for a suite that shares a database (see `e2e-ci-reliability`).
- Label every estimate as such, give the range when the data is thin (fewer than 10 runs), and never present a saving the data does not support.
