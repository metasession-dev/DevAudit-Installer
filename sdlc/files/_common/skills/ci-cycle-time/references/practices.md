# Practice: findings mapped to fixes, keys and skills

Fast, trusted pull request feedback is the aim: 10 to 15 minutes, a queue under 5, and every check either gates or does not run. Order of preference: remove repeated work, parallelise, move work to the right tier, add capacity. Cutting coverage is last.

| Finding | Practice | Change | Applied with | Risk |
| --- | --- | --- | --- | --- |
| A report-only step is a large share of the job, repeats gating tests, or its failures are never read | A check either gates or it does not exist. Informational steps nobody reads are removed, moved to a nightly run with an owner, or promoted to a gate. | `report_only_e2e_enabled false` removes the step and its seed step (`e2e_projects` stays); or `report_only_e2e_projects` limited to projects the gating step does not run; the broad suite then runs on the release pull request (`release_gate_tier critical`) and nightly (`scheduled_full_regression`) | `devaudit-configure` | Authenticated flows lose their per-PR signal; the release gate and nightly run must cover them and someone must read the nightly result. |
| Playwright `workers` is 1 in CI on a multi-core runner | Parallelise before cutting coverage: more workers, then shards, then more runners. | `workers: process.env.CI ? 2 : undefined`, raised stepwise; shard only when workers stop helping | `e2e-ci-reliability` (its `references/worker-counts.md`) | Suites that share a database or a login can fail at higher counts; raise one step at a time and rerun twice. |
| Queue dominates: one runner serves many workflows | Capacity matches demand; heavy workflows do not block the PR gate. | Add runners or autoscale (infrastructure); move the nightly and regression crons off working hours (`scheduled_full_regression`); `runner` or the `CI_RUNNER_LABEL` variable to separate labels for the PR gate and the heavy workflows | `devaudit-configure` for keys; infrastructure otherwise | Self-hosted runner changes need the runner owner; GitHub-hosted runners are never required by DevAudit. |
| The same tier runs for every event (PR, integration push, release PR, post-deploy, nightly) | Never repeat work for the same tree; run each tier where it is read. | Keep smoke on the PR; `critical` on the release pull request (`release_gate_tier`); the full suite nightly; set `post_deploy_full_regression false` when the release gate already ran the full pack | `devaudit-configure` | A tier moved later finds defects later; keep the nightly result visible (see the next row). |
| A red broad suite is found at release time | A red nightly run is seen the next morning, with an owner. | `scheduled_full_regression` on the integration branch; an owner for the nightly result (issue, chat alert) | `devaudit-configure`; owner is a team decision | None added, but without an owner the nightly run is the same unread step. |
| Documentation or evidence-only PRs run the full gate | Test impact analysis: run what a change can affect. | `paths_ignore` covering documentation and evidence paths (`doctor` `pull-request-gates` names the gaps); the plan job skips the gates for those changes | `devaudit-configure` | A path that holds code in disguise (a config in `docs/`) would skip its gate; list only paths that are never executed. |
| Many small PRs, each paying the gate, or the release PR repeats the integration run | Batch the expensive gate: a release train or a merge queue so it runs once per batch. | Process change (merge queue in GitHub settings, a release cadence) | Recommend only; the operator decides | A batch failure blocks several changes; keep batches small. |
| Flaky or state-dependent specs cause re-runs | Flake quarantine with owners: a flaky spec is quarantined to the nightly run with an issue and an owner, not retried on every PR. | Tag and quarantine through `e2e-test-engineer`; shard or warm up through `e2e-ci-reliability` | `e2e-ci-reliability`, `e2e-test-engineer` | A quarantined spec stops gating; the owner and a deadline stop it staying that way. |
| A slow gating step that is not E2E (install, build, audit) | Cache and skip when nothing changed. | Review the step's cache keys and `working_directory`; the workflows already skip install when the lockfile is unchanged | Operator, with a PR | Low, but verify the cache is hit (step minutes on a warm run). |

## Keys

`report_only_e2e_enabled`, `report_only_e2e_projects`, `e2e_projects`, `release_gate_tier` (`none`, `smoke`, `critical`, `full`), `post_deploy_full_regression`, `scheduled_full_regression` (cron), `paths_ignore`, `runner`, `e2e_regression_timeout_minutes`. `devaudit configure get <key>` describes each; `devaudit configure set` validates and `--dry-run` shows the files that change.

## Do not recommend

- Skipping or deleting tests to save time, without the risk stated and `e2e-test-engineer` involved.
- Serving a production build to speed up the dev server (it can break `networkidle` waits suite-wide; see `e2e-ci-reliability`).
- Requiring GitHub-hosted runners: DevAudit does not require them and a project may not use them.
- Anything that turns off a required check or a compliance gate (SAST, audit, release evidence).
