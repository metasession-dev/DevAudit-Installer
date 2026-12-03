---
name: ci-cycle-time
description: Diagnose why CI or a pull request takes too long and rank the fixes by minutes saved — queue time, the slowest steps, steps that never gate, work repeated for the same commit, runner contention, Playwright workers, documentation-only changes running the full gate. Read-only: it measures and recommends, and hands each chosen change to `devaudit-configure` or `e2e-ci-reliability`. Trigger on "CI is slow", "why did this PR take so long", "queue time", "PR waiting for CI", "how do we shorten releases", "review our pipeline". Do NOT use for a spec that fails or flakes (that is `e2e-ci-reliability`), for writing tests (`e2e-test-engineer`), or to change settings (`devaudit-configure`).
version: 1.0.0
tags:
  - ci
  - performance
  - testing
---

# CI Cycle Time

Finds where the time between "PR opened" and "PR merged" goes, and ranks what to change. The target is fast, trusted feedback on a pull request: 10 to 15 minutes from push to result, with a queue under 5. A check either gates or it does not exist; a slow check nobody acts on costs minutes on every change and protects nothing.

## Hard rules

- **Read-only.** Never edit `sdlc-config.json`, a workflow or a Playwright config here. Present the ranked report, get the operator's choice, then hand over (Phase 5).
- **Measured, not assumed.** Every finding cites a number from the collected data. If a number could not be collected (the report's `notes`), say so and rank the finding as "unmeasured", never guess it.
- **Cut waste before coverage.** Remove repeated work, parallelise, then move work to a better tier. Dropping a test is last, and never silently.
- **Say what each fix risks.** A faster pipeline that stops catching a defect is a regression.

## Phase 1 — Collect

Run `./scripts/ci-cycle-report.sh` from the repository root (needs `gh` signed in, and `jq`). It prints one JSON document and changes nothing; `WORKFLOW` selects the gating workflow (default `ci.yml`, `ci-<target>.yml` for a multi-target project) and `RUNS` how many runs to read (default 20). Also run `devaudit doctor` and read its `ci-cycle`, `ci-runner`, `test-tiers` and `e2e-regression` lines. Read `references/metrics.md` for what each field means and the thresholds.

If the operator asks about one pull request, also read its checks (`gh pr checks <n>`) and which run each came from.

## Phase 2 — Attribute

For the run or PR in question, then for the sample, split elapsed time into:

1. **Waiting**, in two parts: `queueMinutes` (created to started: waiting for a runner) and `setupMinutes` (started to the first real step: waiting in "Set up runner"). A large `queueMinutes` is runner capacity or contention. A large `setupMinutes` with `otherRunsDuringSetup` 0 is not this repository's own queue: several repositories share a runner host (`hostServices` lists the runner services on this machine and what each serves) and its job-started hook takes a host-wide lock, so jobs of different repositories wait for each other; more runners for this repository do not help. If either is the larger part, the problem is not the tests.
2. **Run** (`runs[].runMinutes`), by step (`latestJob.steps`): the slowest steps and their share.
3. **Gating vs report-only**: a step flagged `reportOnly` (or `continue-on-error`) can never fail the PR. Its minutes buy information only; check `reportOnlyFailed` for whether anyone acts on it, and whether `config.report_only_e2e_projects` (default `e2e_projects`) repeats projects the gating E2E step already ran.
4. **Repetition** (`repeats`): the same commit tested by several workflows, or the same tier at the PR, the integration push, the release PR, the post-deploy run and the nightly run.
5. **Runners** (`runners`): runners carrying the label against `activeWorkflows`, and `busy`.
6. **Parallelism** (`playwright.workers`): a worker count of 1 in CI on a multi-core runner leaves the cores idle.
7. **Scope** (`pullRequests[].docsOnly`, `config.paths_ignore`): documentation or evidence-only changes that ran the full gate.
8. **Multipliers**: failed or re-run runs, and open flaky or state-dependent spec issues (`gh issue list --search "flaky OR flake"`); each re-run repeats the whole bill.

## Phase 3 — Rank

Estimate minutes saved per pull request and per week (runs per week from the sample dates), the risk and whether the change is reversible, using `references/practices.md` for the fix that fits each finding. Order by minutes saved first, cheapest and safest first within a tie. Several findings overlap (removing a step also removes its queue pressure): count each minute once.

## Phase 4 — Report

Fill `references/report-template.md`: a ranked table (finding, evidence, change, minutes saved per PR, risk, which skill applies it), the totals, what could not be measured, and the one measurement to repeat after the change (the queue and run minutes of the next PR). Lead with the 2 or 3 changes that remove most of the time. Do not pad the table with minor findings.

## Phase 5 — Hand over, on approval

For each change the operator approves:

- A `sdlc-config.json` key (`report_only_e2e_enabled`, `report_only_e2e_projects`, `e2e_projects`, `release_gate_tier`, `scheduled_full_regression`, `post_deploy_full_regression`, `paths_ignore`, `runner`): invoke `devaudit-configure`, which validates it, shows the regenerated-file impact and opens the PR. Its "CI cycle time" section lists them.
- Playwright `workers`, sharding, warm-up or a flaky tier: invoke `e2e-ci-reliability`; for a shared-database suite read its worker-count reference first.
- A step to promote to a gate, or a slow spec to split: `e2e-test-engineer`.
- More or autoscaled runners, a merge queue or release train: infrastructure; write it up as a recommendation with the evidence and an owner, do not attempt it here.
- A host-wide lock wait: the fix is a runner-host change tracked outside DevAudit (`docs/self-hosted-runner-ci.md`, "Job isolation"); name the runs and minutes as evidence. Where the project accepts hosted minutes, light jobs (status fallback, evidence upload, release registration) can run on a GitHub-hosted runner so they stop competing for the lock; recommend it as an option, never as a requirement.

After the change merges, rerun Phase 1 on the next PR and report the before and after.

## What this skill does not do

- It does not change coverage: deleting or skipping a test is a decision for the operator and `e2e-test-engineer`, with the risk stated.
- It does not edit generated workflows (`devaudit update` overwrites them) or run the pipeline.
- It does not read or print secret values; the report holds names and counts only.

## Principles

**One number per claim.** "The report-only step is 31 of 40 minutes" beats "it is slow".

**A gate that cannot fail has an owner or goes.** Remove it, move it to the nightly run with someone who reads it, or promote it.

**Never repeat work for the same tree.** The same commit tested twice is waste unless the second run differs in what it proves.

**Broad suites belong where they are read:** the release pull request and the nightly run, with a red result seen the next morning, not at release time.
