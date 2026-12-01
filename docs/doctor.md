# `devaudit doctor`

The single-repo health check for a DevAudit consumer. Run it locally, in CI, or swept across every project your account can see with `--fleet`.

```bash
devaudit doctor          # human-readable
devaudit doctor --json   # machine-readable — suitable for CI
devaudit doctor --fleet  # sweep every project you have access to, checked out locally as siblings
devaudit doctor --fix [--yes] [--reason <text>] [--dry-run]   # propose and apply repairs (one project)
```

Implementation: [`cli/src/commands/doctor.ts`](../cli/src/commands/doctor.ts) (single-repo), [`cli/src/commands/fleet.ts`](../cli/src/commands/fleet.ts) (`--fleet`).

## How to use doctor

Run it from the root of a consumer repo (anywhere inside the checkout works).

1. **After `devaudit install` or `devaudit update`, run `devaudit doctor`.** Read the output top to bottom:
   - `✓` / `✗` lines under the tool check: a `✗` means a required tool is missing (exit `6`); install it and re-run.
   - `⚠` lines are onboarding, deploy-config and release findings. They never fail plain `doctor`; each says what is wrong and, where it can, which command fixes it.
   - `skipped (…)` means doctor could not check something (for example `gh` is not authenticated, or no portal key); it is not a pass.
2. **See what doctor would change, without changing anything:** `devaudit doctor --fix --dry-run`. Every proposal is listed as `planned` (tier A or B) or `reported` (tier C guidance with the exact command to run).
3. **Apply the fixes:** `devaudit doctor --fix`. Interactively it asks before each change (tier A), and for portal changes it also asks for a reason (tier B). In CI or scripts pass `--yes` for tier A; tier B (portal changes) is interactive-only and is never applied non-interactively; anything not authorised stays unapplied and the run exits `8`.
4. **Change a setting doctor does not fix itself** (production URL secret, custom deploy command, runner, E2E keys, secrets) with [`devaudit configure`](./configure.md), which validates the change and tells you what the next `devaudit update` will regenerate. In Claude Code, the [`devaudit-configure`](./configure.md#the-devaudit-configure-skill) skill walks you through it.
5. **Regenerate and re-check:** `devaudit update`, then `devaudit doctor` again; the findings you fixed should now pass. Commit on a `fix/<issue#>-<slug>` branch and open a PR.

### Worked example: a repo onboarded with the wrong deploy host

A repo deploys production on Vercel but was onboarded before `install` asked where production deploys, so its `sdlc-config.json` says `host: railway`.

```text
$ devaudit doctor
  ⚠ deploy-host     sdlc-config.json says host `railway`, but this repo deploys with vercel (high confidence: 2 recent production deployment(s) created by vercel[bot] (Vercel GitHub app))
  ⚠ production-url  the latest production deployment (https://….vercel.app) answers 401 to an unauthenticated request, so the post-deploy probe will fail; set DEVAUDIT_PROBE_HEADER (…)

$ devaudit doctor --fix
  Set host to vercel in sdlc-config.json? › yes
  ✓ [A] set-config host: applied — sdlc-config.json host: "railway" -> "vercel"; run `devaudit update` to regenerate the workflows; add the repo secret VERCEL_TOKEN: devaudit configure secret VERCEL_TOKEN
  i [C] add-probe-header DEVAUDIT_PROBE_HEADER: reported — devaudit configure secret DEVAUDIT_PROBE_HEADER

$ devaudit configure secret VERCEL_TOKEN            # paste at gh's masked prompt
$ devaudit configure secret DEVAUDIT_PROBE_HEADER   # e.g. x-vercel-protection-bypass: <token>
$ devaudit update && devaudit doctor
```

## Exit codes

- **`0`** — all required tools present.
- **`6`** — one or more required tools missing.
- **`8`** — `--fix` only: proposals remain unapplied (no TTY, declined or cancelled confirmation, `CI` set without `--yes` for tier A, a tier B proposal without an interactive terminal, a failed portal call, or guidance-only proposals). Tool failures (`6`) take precedence. `--fix --dry-run` exits `0`.
- **`2`** — `--fleet` combined with `--fix` or `--reason`, or `--reason` without `--fix`.

Onboarding-checklist gaps, release-closeout drift and release-deferral findings are reported but **do not** affect the exit code of plain `doctor` — they're warnings, not tool-preflight failures. Only `--fix` adds exit code `8`. A CI step that wants to gate on them should parse `--json` output itself rather than relying on the process exit code.

## What it checks

### 1. Required tools on PATH (gating)

`node` (>=22), `git`, `gh`, `jq`, `curl`. This is the only group that sets exit code `6` on failure.

### Bounded child processes and timing (devaudit-installer#1089)

Every child process `doctor` starts is bounded: the tool probes (`git`, `gh`, `jq`, `curl` `--version`) time out after 15 s, `gh` calls after 20 s, `git` calls after 15-30 s, the `credentials` portal calls after 5 s. A timeout is reported as "timed out" or "not checked", never a hang. The five tool probes run together. To see where a slow run spends its time (a loaded Windows runner, a slow `gh`), set `DEVAUDIT_DOCTOR_TIMING=1`: one `[doctor-timing] <check>: <ms>ms` line per check goes to **stderr** (stdout and `--json` are untouched). `devaudit update` has the same switch, `DEVAUDIT_UPDATE_TIMING=1`, with one line per sync section.

### 2. Onboarding-checklist invariants (non-gating, consumer projects only)

Skipped entirely (reported as `ok` with a "skipped" detail) when not run inside a consumer project (no `sdlc-config.json` at the repo root).

| Check | What it verifies |
| --- | --- |
| `srs` | `docs/SRS.md` exists — the one manual bootstrap step nothing in the framework authors on a consumer's behalf. |
| `rtm` | `compliance/RTM.md` has at least one real `REQ-XXX` row, not just the generated skeleton. |
| `semgrep` | Informational only — local semgrep availability. CI installs its own copy independently, so this only affects local pre-commit SAST runs. |
| `e2e-regression` | `e2e_regression_enabled` in `sdlc-config.json` agrees with whether `playwright.config.ts` actually defines `critical`/`regression` projects — catches either side drifting from the other. With `test_runner: pytest` there are no Playwright projects; the tiers are pytest markers and the `test-tiers` check covers them. |
| `credentials` | devaudit-installer#1099 — non-gating, names and statuses only, **never a value** (also in `--json`: `credentials: { uploaderKey, viewerKey, pat }`, each `{ status, source, project, expiresAt }`). **Uploader key** (CI-only): warns if `DEVAUDIT_API_KEY` is set in the environment, in a repo-root `.env` / `.env.local`, or as a literal in a tracked file (the variable name and file are reported). **Viewer key**: present (and from `env` or the legacy `.env`), and authenticates for this project (`GET /api/ci/releases/resolve`: 200 ok, 401 invalid, 403 belongs to another project, 404 project slug unknown on this portal); a key found only in `.env` is a legacy warning. **Personal access token**: present (and from `env` or the login cache). It is validated against the portal (`GET /api/projects`, this project in the list) **only at an interactive terminal**; a non-interactive run (an agent, CI, `--json` without a TTY) reports it as "not checked" and never sends it. When the PAT is accepted, its expiry comes from `GET /api/auth/token` (metasession-dev/devaudit#922): expiring within 14 days (`DEVAUDIT_PAT_EXPIRY_WARN_DAYS`) is a `warn` with a tier C `renew-pat` proposal, an expired token is `invalid`, and a portal without the route reports "expiry: not available". Every portal call has a 5 s timeout and is skipped when the credential is absent; an unreachable portal is "not checked", never a failure. Remediation: a missing or invalid viewer key is a **tier B** repair (`doctor --fix` issues your own named key with your PAT and saves it; an existing live key of that name is replaced only after a second confirmation); a viewer key found only in `.env` is a **tier A** repair (moved to `viewer-keys.json`, its `.env` line removed after confirmation); a renewed PAT and a local uploader key are tier C guidance (printed, never run). |
| `test-tiers` (AC coverage) | devaudit-installer#1096 — part of the `test-tiers` check, Playwright only: for every requirement in `compliance/RTM.md` that is not released and has a plan, each AC (rows of the plan's `## 1. Goal + acceptance criteria` table, `@e2e-deferred` skipped) is reported `covered`, `screenshot-but-no-test`, `no-test`, `covered, not re-run on the release PR` or `not-listed` (no matching test, but Playwright reported a tier project as not defined in this environment, so it is a note and not a finding). Uses `npx playwright test --list --reporter=json` (all projects), the requirement's screenshots and the release-gate mapping; no portal call. Tier C guidance, non-gating, in `--json` as `acCoverage` on the entry. See [`e2e-test-tiers.md`](./e2e-test-tiers.md#which-runs-count-before-approval). |
| `agent-permissions` | devaudit-installer#1098 — informational, never a failure, Claude Code only (other agents: "no documented mechanism … nothing to apply"). Reads `.claude/settings.json`, `.claude/settings.local.json` and `~/.claude/settings.json` and reports whether the recommended `permissions.deny` rules that keep an agent session away from your PAT are present: all of them, or how many and which group (`pat-commands`, `credential-store`) is missing. A missing group names the fix, `devaudit agent-permissions apply` ([`agent-permissions.md`](./agent-permissions.md)), as tier C guidance in plain `doctor` and `--fix` (nothing is written, exit codes unchanged) and as a tier A option (user scope) in `--guided`. For Gemini CLI, Cursor and Windsurf it says there is no documented mechanism `apply` can write. |
| `secrets` | Required GitHub repo secrets are present (`gh secret list`): the configured `api_key_secret` name (default `DEVAUDIT_API_KEY`), and (devaudit-installer#843) the resolved host adapter's own `required_secrets` from its `adapter.json` (e.g. `RAILWAY_TOKEN` for the `railway` host — never reported for a non-Railway consumer). A leftover viewer-key repo secret is reported as unused and removable (tier C, `gh secret delete`); nothing reads it. Presence only — `gh secret list` never returns values. `DEVAUDIT_USER_TOKEN` is deliberately not checked here (devaudit-installer#912) — it's never a repo secret; it's the operator's local credential (see `--fleet` below). |
| `pre-push-hook` | `.husky/pre-push` or `.git/hooks/pre-push` exists — this is what enforces the `sdlc-implementer` sentinel. |
| `reconcile-cli` | devaudit-installer#843/#1022 (named `railway-cli` before #1022) — the CLI the host adapter's `reconcile.required_cli` names (Railway: `railway`) is on `PATH`, checked only when `.github/workflows/reconcile-deployment.yml` is actually present in this consumer's synced files. Skipped when the host has no recovery workflow or its lookup needs no CLI (Vercel: curl + jq), so a consumer never sees a false positive for a tool it will never need. |
| `commitlint-config-shadowing` | devaudit-installer#942 — a legacy commitlint config (`.commitlintrc*`, `commitlint.config.{js,cjs,ts,cts}`, or a `package.json#commitlint` field) that commitlint's fixed search order loads *before* the managed `commitlint.config.mjs`, silently defeating its `Sdlc-Implementer-Sentinel:` exemption. Skipped when `commitlint.config.mjs` is not synced. |
| `sync-conflicts` | devaudit-installer#930 — lists every unresolved entry in `.devaudit/sync-manifest.json` with `conflict: true` (a managed file `update` detected as locally modified and left untouched, with the fresh upstream content sitting in a sibling `<path>.devaudit-new`). Non-gating — resolve each by following [sync-conflict-review.md](sync-conflict-review.md). Reports "skipped" if no manifest exists yet (never synced under a devaudit-installer#930-or-later CLI). |
| `accepted-exceptions` | devaudit-installer#1016/#1017 — lists every open GitHub issue labelled `accepted-e2e-failure` or `accepted-dependency-risk` whose body has no `Review by: YYYY-MM-DD` date or whose review date has passed, and every entry of `compliance/security/accepted-vulnerabilities.json` that has expired or expires within 14 days (the CI dependency gate fails on it again once expired), so a documented exception cannot quietly become permanent. Non-gating. The issue half is skipped when `gh` is missing or unauthenticated; the file half needs no `gh`. |
| `patch-conflicts` | devaudit-installer#1023 — lists every `.devaudit-patches/*.patch` the last `update` skipped because it no longer applies cleanly (the affected file carries the **unpatched** upstream template), with its linked upstream issue and the date it was first seen, read from the `patches` map in `.devaudit/sync-manifest.json`. Non-gating — re-roll or remove each patch following [consuming-projects.md § Re-rolling a conflicting patch](consuming-projects.md#re-rolling-a-conflicting-patch) and [sync-conflict-review.md](sync-conflict-review.md). Reports "skipped" if no manifest exists yet. |
| `deploy-host` | devaudit-installer#1040 — the `host` in `sdlc-config.json` matches where production really deploys. Evidence, strongest first: who created the repo's production GitHub deployments (`vercel[bot]`, the Railway app, or a GitHub Actions workflow, which means `custom`), then committed host files (`vercel.json`, `.vercel/`, `railway.json`/`railway.toml`, `fly.toml`, `serverless.yml`, `appspec.yml`, `terraform/`, `k8s/`, `helm/`). A confident mismatch carries a tier A `set-config` proposal (`doctor --fix` sets `host`); mixed evidence is reported without a proposal. What could not be checked (no `gh` access) is listed. |
| `production-url` | devaudit-installer#1040 — `production_url_secret` is set and that repo secret exists (by name; values are never read). When GitHub records a production deployment URL and it answers `401`/`403`/`407` to an unauthenticated request while `DEVAUDIT_PROBE_HEADER` is absent, it warns that the post-deploy probe will fail and names the secret to add. |
| `custom-deploy` | devaudit-installer#1040 — host `custom` only (skipped otherwise): `deploy_command` is set, every `deploy_secrets` entry is a valid secret name and exists, `deployed_sha_url` is https, `deploy_trigger` is `push_to_main`, `git_tag` or `manual`. Notes when no `deployed_sha_url` is set (the deploy is then verified by a health check only). |
| `ci-runner` | devaudit-installer#1040 — the runner CI will use exists. `runner: self-hosted` resolves through the `CI_RUNNER_LABEL` variable (`github-ci`, the default, is GitHub-hosted); any other label, or the resolved one, must be carried by a registered repository runner. Not checked when the runner list is not visible (needs repo admin; organization runners are not listed). |
| `e2e-release-gate` | devaudit-installer#1059 — reviews the E2E release gate (`release_gate_tier`, `post_deploy_full_regression`, `scheduled_full_regression`). Reports a gate set while `e2e_regression_enabled` is not true (no workflow is generated), an invalid gate value, a `full` gate with no `regression` project and no `test_tier_full` command, and a `full` gate whose recent `E2E Regression` runs (median of the last 30 finished runs, via `gh run list`) are longer than the limit that actually stops them: the fixed 40-minute timeout on the test command, or `e2e_regression_timeout_minutes` (default 55) when the Playwright `e2e/ci-reliability/regression-run.sh` hook exists. Only in the second case does it propose raising that key; otherwise it proposes sharding through the hook or moving slow tests out of the tier. Notes, not failures: `full` together with a post-deploy run (the same commit is tested twice), a configured cron with no scheduled run in the last 7 days, and a recommendation from the median run time (under 20 minutes: `full` is affordable before merge; otherwise `critical` plus a schedule). Read-only: every finding is tier C guidance that names the `devaudit configure` command, and nothing is applied by `--fix`. Run history that `gh` cannot show is listed as not checked. |
| `test-tiers` | devaudit-installer#1060 — each tier the project declares resolves to tests. Tests are found by collecting, never by running them: `pytest --collect-only -q`, `npx playwright test --list --project=<p>`, or the collect-only form of a custom `test_tier_*` command (pytest, Playwright, Jest `--listTests`, Vitest `list`; any other custom command is listed as not checkable). Reports a declared tier with zero tests, the smoke tier being empty on a project that has tests (with a pointer to the `e2e-test-engineer` skill) or on one with no tests yet, test files with no requirement tag (`REQ-035` or an SRS id such as `REQ-AI-001`; the feature scope selects by the ticket id), and recent regression runs longer than their timeout (the `full` gate reports that itself). Notes: no `critical` tier or one identical to smoke (the two-tier setup, `release_gate_tier smoke`), RTM requirements with no test in any tier (a heuristic), and a custom command that cannot be collected. A Playwright tier project that the config defines only under an environment variable cannot be listed in a bare run: it shows as `?` with a note "not listed: the Playwright project is not defined in this environment", and ACs with no matching test are `not-listed`. Set the variable and run doctor again to check them. Any other listing failure shows as `?` alone. Jest and Vitest repos are pointed at `devaudit configure set test_tier_smoke`. Read-only; tier C guidance only. |

### 3. Release closeout drift (non-gating)

`checkReleaseCloseoutDrift` — a reconciliation safety net. Flags any release ticket still sitting in `compliance/pending-releases/` whose portal release is already `released` (i.e. a close-out that was missed, e.g. a dropped dispatch). Calls the DevAudit portal API using `sdlc-config.json`'s `devaudit.project_slug`/`devaudit.base_url` plus a read key (see [Portal reads](#portal-reads-use-the-viewer-key)); skips gracefully if any of those aren't available. `compliance/pending-releases/` is resolved from the repo root, so the check gives the same answer from any subdirectory.

### 4. Release-deferral diagnosis (non-gating, read-only; #956)

A release PR closed without releasing leaves a ticket, the portal release and `develop` disagreeing. The ticket's `- **Release intent:** deferred-to-next — <reason>` line is the **sole declaration** of a deferral; deferred tickets stay in `compliance/pending-releases/`. These checks diagnose the mismatches; plain `doctor` never changes anything (repairs are opt-in via [`--fix`](#devaudit-doctor---fix)). They are reported under the `deferral` key of `--json`, never affect the exit code, and each degrades to `skipped (…)` when its data source is missing (no `compliance/`, git ref, `gh`, portal key, or network).

| Check | Situation | Warns when |
| --- | --- | --- |
| `release-pr-closed` | D3 | The ticket's linked release PR is closed unmerged (`gh pr view`), the portal release is still `draft`/`uat_review`/`uat_approved`, and the ticket has no `Release intent`. Needs `gh` and a portal key; without a key the closed PR is noted but not flagged. |
| `deferred-will-ship` | D4 | A deferred REQ's commits (`[REQ-x]` subject tag or `Ref: REQ-x` trailer, ignoring `Release-Closeout:` commits) are on `develop` (not yet on `main`) and no pending, non-deferred ticket lists it under `Absorbed predecessor releases` — it will ship unapproved. |
| `predecessors-none` | D6 | A ticket says `Absorbed predecessor releases: None` while another pending `REQ-<n>` ticket has commits since the last tag (or the merge-base with `main`). TypeScript port of the guard in `generate-bundled-changes.sh`. |
| `bundle-members` | D7 | For a declared bundle (`BUNDLED-CHANGES-<core>.json`): a `co_tracked` member ticket is still pending after the core ticket was archived or released on the portal, or a member has its own orphan `draft` portal release. Report only. |
| `deferred-portal-sync` | D1 | A ticket declares `Release intent: deferred-to-next` but its portal release is `draft`/`uat_review`/`uat_rejected`/`uat_approved`, not `deferred`. Needs a portal key. |
| `deferred-ticket-sync` | D2 | The portal release is `deferred` but the pending ticket has no `Release intent: deferred-to-next` (the ticket field is the sole declaration; the portal never writes it back). This can be an accidental deferral, so the repair is a decision, not a default: record it in the ticket, resume the portal release, or leave it (#1083). |
| `deferral-age` | D5 | A `deferred` portal release is older than `deferral_max_age_days` (`sdlc-config.json`, a positive integer, default `30`; an invalid value falls back to 30 and is noted) or past its portal review-by date (`deferredUntil`). Age comes from the portal's `deferredAt`. |
| `releases` | D8 | The existing check in section 3: portal `released` while the ticket is still pending. |

D1, D2 and D5 need the portal (viewer key is enough) and report `skipped (…)` without one, exactly like D3/D7. The repairs for all of these are in [`devaudit doctor --fix`](#devaudit-doctor---fix); the manual portal route (below) remains the fallback.

**Defer and resume are admin-only.** The portal `deferred` state is entered/left with `POST /api/releases/[id]/defer` and `/resume`, which reject CI, API and viewer keys. They accept a personal access token since metasession-dev/devaudit#923. An older portal answers a PAT with a redirect to the HTML sign-in page, which the CLI client reports as "this portal route does not accept a personal access token; use the portal UI" instead of a success (#1099); on such a portal, defer and resume from the portal UI. The read-only viewer key `doctor` uses can never do this.

### Portal reads use the viewer key

Every portal read in `doctor` is read-only (`GET /api/ci/releases/resolve`, and `GET /api/ci/delivery-readiness` for the `delivery-workflow` check, #1321) and uses your viewer key, looked up as `DEVAUDIT_VIEWER_API_KEY` in the environment, then `~/.config/devaudit/viewer-keys.json`, then the legacy repo-root `.env`. There is no fallback to `DEVAUDIT_API_KEY`: the uploader key is CI-only. `devaudit install` and `devaudit join` issue and save your viewer key (see [`credentials.md`](./credentials.md)). Key values are never printed. With no viewer key, portal-backed checks report `skipped`.

### `--json` shape

`--json` keeps `ok`, `tools`, `releaseCloseoutDrift` and `onboarding` exactly as before (`onboarding` gained `deploy-host`, `production-url`, `custom-deploy` and `ci-runner` at the end, #1040, then `e2e-release-gate` and `test-tiers`, #1059/#1060) and adds (additively):

- `deferral` — the seven checks of section 4 (`[]` outside a consumer project).
- `proposals` — flat list (deploy/CI findings from `onboarding` are appended after the release ones) of `{ check, subject, detail, remediation }`, where `remediation` is `{ id, tier, summary, plan[], needsPortal, data? }` (tier `A` local + reversible, `B` portal state change, `C` git history/code; `data` carries the machine-readable parameters `--fix` uses, such as the ticket path and portal release id). Plain `doctor` only describes them.
- `gaps` — every check that is not ok, as gaps (DevAudit-Installer#1116, WP4): `{ id, source, check, subject, title, why, controls, options[] }`, where `id` is `doctor:<check>:<subject>`, `title` and `why` say in plain words what is wrong and why it matters, `controls` is empty until a check is tied to a standard's clause, and each option is `{ id, label, tier, consequence, remediation? }` (tier `A`, `B` or `C` as for `--fix`). A finding with a repair has an option carrying it (so every `proposals` entry is also an option); a finding without one has a `guidance` option (tier `C`) that says what to do. The same shape is used by `devaudit scan` and the portal. Plain `doctor` prints no gap data.
- `fix` — only with `--fix`: `{ dryRun, outcomes[], unapplied }`, one outcome per proposal `{ id, check, subject, tier, status, message, uatApprovalIdsAtDefer? }` with `status` one of `applied`, `unchanged`, `planned`, `unapplied`, `failed`, `reported`.

## `devaudit doctor --fix`

`--fix` is opt-in, runs on **one** project (never with `--fleet`), and acts on the `proposals` of the run. Flags: `--yes` (global), `--reason <text>`, `--dry-run` (global).

| Tier | What | Rule |
| --- | --- | --- |
| **A** local + reversible | Ticket `Release intent` field, RTM `DEFERRED` row, `Absorbed predecessor releases` line (D4 when exactly one next ticket exists, D6); `host` in `sdlc-config.json` for a `deploy-host` mismatch (`set-config`, validated exactly like `devaudit configure set`, followed by the secrets and keys the new host still needs); move a viewer key out of `.env` into `viewer-keys.json` (`move-viewer-key`, #1099) | Confirm interactively, or accept with `--yes`. Edits are idempotent: a second run changes nothing. |
| **B** portal state change | Defer / resume (D1, D2, D3, D5); issue or replace your own viewer key (`issue-viewer-key`, #1099) | **Interactive terminal only.** Needs the operator's PAT (`DEVAUDIT_USER_TOKEN` / `devaudit auth login`), a **typed reason** **and** an explicit confirmation. `--yes` and `--reason` never replace either, and there is no non-interactive path (#1099). An outcome is reported `applied` only on a confirming JSON response from the portal. Never uses `DEVAUDIT_API_KEY`, `DEVAUDIT_VIEWER_API_KEY` or any CI key: with only those available the action fails with a clear message. |
| **C** git history / code, or guidance | Reverting a deferred REQ's commits (D4 alternative); closing out a drifted release (`./scripts/close-out-release.sh <REQ>`); the `devaudit configure` command for a deploy/CI finding (`production-url`, `custom-deploy`, `ci-runner`, `e2e-release-gate`, `test-tiers`), including `devaudit configure secret <NAME>` for a missing secret | Never executed; the commands are printed and never count as unapplied. |

- **Interactive** (TTY, `CI` unset, no `--json`): prompts for the resolution (D3: defer / abandon / reopen; abandon and reopen are guidance only), the reason, and a final confirmation.
- **Non-interactive** (`--json`, no TTY, or `CI` set): never prompts. A proposal the flags do not authorise stays unapplied and the run exits `8`. Tier A needs `--yes`; tier B (including D3) is never applied non-interactively. A D5 stale deferral is never resumed non-interactively: it needs an interactive choice of resume / extend / abandon (only resume changes the portal). A D2 undeclared deferral is never decided non-interactively either: it needs an interactive choice of record / resume / leave. *Record* writes only the ticket's `Release intent` and the RTM `DEFERRED` row (use it when the deferral was intended); *resume* returns the portal release to `draft` (use it when the deferral was a mistake) and does not restore the UAT approvals the defer superseded, so they must be given again.
- **`--dry-run`** prints each step as `planned` and changes nothing (exit `0`).
- A failed portal call is reported with its cause (401 token rejected, 403 not an admin, 404 release not found, 409 wrong state, 422 invalid input, timeout) and counts as unapplied. If the local edits of a D3 defer were made before a portal failure, the next run's D1 proposes the portal step again.
- After a successful portal defer the portal records the UAT approvals it superseded in its audit field `uat_approval_ids_at_defer`; the ids returned by the portal (when it returns them) are printed and included in the JSON outcome. A successful resume also removes the ticket's `Release intent` and flips a `DEFERRED` RTM row back to `TESTED - PENDING SIGN-OFF`.
- Applied actions are always printed; secrets are never printed.
- After `devaudit update`, `install` and `join`, the same check prints a read-only **Credentials** block (no prompts, no portal writes, exit code unchanged; skipped when `CI` or `GITHUB_ACTIONS` is set; printed once per invocation, one line per project for a multi-path `update`).
- Read-only runs (`doctor` without `--fix`) send only the viewer key to the portal, never the PAT. When `DEVAUDIT_USER_TOKEN` is set in the environment, `doctor` reports a `pat-env` note (the variable name, never the value): agent sessions started from that shell inherit it, so prefer `devaudit auth login`.

## `devaudit doctor --explain <check>` and `--guided`

`devaudit doctor --explain <check>` prints, for one check, why it matters and what you can do about it (including leaving it as it is), with the fix tier of each option and the standards clauses it bears on. It reads and changes nothing. An unknown check name lists the checks and exits `2`.

`devaudit doctor --guided` walks the current gaps one at a time; `devaudit doctor --guided <check>` walks only that check's. It is for a person at a terminal:

- **No terminal** (no TTY, `CI` set, or `--json`): it prompts for nothing, changes nothing, prints why and exits `8`. It never falls back to applying fixes (use `--fix` for that).
- **Every gap offers the fixes, "leave this as it is", and "stop".** Leaving a gap records nothing and is not an error; the next run reports it again. Stopping leaves the rest. A summary of fixed, left and still-open gaps ends the run.
- **Order:** gaps with a compliance consequence first (most clauses first), then gaps with a fix, guidance-only gaps last.
- **The same safeguards as `--fix`, by reuse:** a tier A fix is confirmed, a tier B portal change needs an interactive terminal, a typed reason and a confirmation (never `--yes`), tier C is printed and never run.
- **Re-check:** after an applied fix the check, and every check that depends on it, runs again and the new state is shown. A fix that does not clear the gap says so and the gap stays open.
- `--guided` cannot be combined with `--fix`, `--yes`, `--reason`, `--explain` or `--fleet` (exit `2`).

Exit code of `--guided`: `0` when there were no gaps or every gap was fixed or left as it is; `8` when a chosen fix was declined, refused or failed (or there was no terminal); `2` for a refused flag combination or an unknown check.

### The `test-data` check (non-gating)

Reads configuration and files only (and, for live drift, the last regression run's artifact through `gh`); it never contacts a backend, and is silent when no tier that writes data is enabled. Findings: `isolation-unset`, `shared-writes`, `shared-unattended` (shared data and a regression nobody watches: a schedule, or a run after every deploy), `seed-path-missing`, `seed-paths-empty`, `serialised-no-group`, `fixture-not-seeded` (a text heuristic), `feature-destructive` (feature runs include `regression` against shared data) and `seed-changed-since-last-run` (the seed hash differs from the last successful regression's run record; "not measured yet" without `gh`, a run or the field). Data findings point to the `e2e-test-data` skill, scope findings to `e2e-test-engineer`. `devaudit doctor --explain test-data:<finding>` explains each one. Every gap can be left as it is.

### The preset checks (non-gating)

| Check | Reports |
| --- | --- |
| `preset-drift` | The configuration no longer matches `onboarding_preset` (the closest preset is named when another fits better), or a gated tier has no tests. Silent for a project with no preset or `custom`. Repairs: set the key back (tier A), or record the project as `custom`. |
| `standards-fit` | SOC 2 or ISO 27001 needed while the author approves releases (names the clauses with a recorded gap), and differences between `compliance_frameworks` and the standards the portal shows. |
| `approval-policy` | `approval.mode` against the project's approval policy on the portal (read with the viewer key; not compared when the portal does not report one). |
| `durations` | The median duration of each job over the last 10 successful runs of `ci.yml` and `e2e-regression.yml`, or "not measured yet". |

### The Stage 3 evidence check (non-gating, devaudit-installer#1215)

| Check | Reports |
| --- | --- |
| `cli-version` | devaudit-installer#1265 — non-gating. The running CLI, and `devaudit_synced_version` in `sdlc-config.json` (the CLI that last ran `update`), against the latest published `@metasession.co/devaudit-cli`, read from the npm registry with a 3 second timeout. Behind is a finding (the check stays `ok`) with the fix: `npx @metasession.co/devaudit-cli@latest update`, or `npm install -g @metasession.co/devaudit-cli@latest`; a sync that is behind says `devaudit update`. Current, offline, slow or an unreadable answer is silent (a "skipped" detail); a development build newer than the registry counts as current. `DEVAUDIT_SKIP_VERSION_CHECK=1` turns the read off. `--explain cli-version` says why it matters. |
| `delivery-workflow` | Reported only while `delivery.enabled` is true (absent otherwise; delivery runs are parked, see [`delivery-runs.md`](./delivery-runs.md)): `.github/workflows/devaudit-delivery.yml` and `.devaudit/delivery-prompt.md` exist, the repository secrets `DEVAUDIT_AGENT_API_KEY` and `DEVAUDIT_AGENT_PORTAL_KEY` are set (names only, read with `gh secret list`; without a GitHub CLI session that can list them the check says it skipped the secrets and does not fail), and the workflow installs the Claude Code version this CLI generates. It also checks the agent's GitHub token source (#1286): `delivery.github_token_source` must be `secret` or `app` (finding `token-source`), `secret` needs the repository secret `DEVAUDIT_AGENT_GITHUB_TOKEN` (`token-secret-missing`), and a workflow generated before the token handling, which falls back to the default token or never resolves one, is `workflow-token-stale`. With `app` the check passes and says the portal mints the token at run time. **Portal side (#1321):** it also asks the portal what it would refuse a run for, with the read-only `GET /api/ci/delivery-readiness` and your viewer key (looked up like every doctor portal read, see [Portal reads use the viewer key](#portal-reads-use-the-viewer-key); the portal takes the project from the key; the key is only sent, never printed). Each problem becomes a finding with the portal's own message: `portal-repository-unsupported` (the project has no github.com repository), `portal-no-agent-key` (no live `delivery-agent` key: `devaudit install --delivery`), `portal-app-not-configured` (the portal has no DevAudit Agent GitHub App: operator work, and switching the token source does not help, because the portal needs the App for every run), `portal-app-not-installed` (with the App install link; needed whatever `delivery.github_token_source` says), `portal-workflow-missing` (the workflow is not on the default branch, for example only on an unmerged fix branch) and `portal-check-failed` (GitHub did not answer; try again). An unknown code is `portal-unknown`. When it cannot ask, the detail says the portal side was not probed and why, and the check does not fail on that: no `devaudit.base_url`, no viewer key, the portal unreachable, the viewer key rejected (401/403), delivery runs parked on the portal (404 while `DELIVERY_AGENT_RUNS_ENABLED` is off) or a portal older than the endpoint, the rate limit of 30 per project per hour (429), or another answer. Under `doctor --fleet` a viewer key stored for the project still probes; one from `DEVAUDIT_VIEWER_API_KEY` is skipped (it is one key for every project in the sweep). A finding makes the check fail (`ok: false`, still non-gating for the doctor exit code). Every finding is guidance: `devaudit update` regenerates the files, `devaudit install --delivery` or `gh secret set` stores a secret. `--explain delivery-workflow` says why it matters. See [`delivery-runs.md`](./delivery-runs.md). |
| `stage3-evidence` | For each pending release ticket that is not deferred: Stage 3 operator sign-offs still pending in `compliance/evidence/<REQ>/` (an unanswered `- [ ]` box, or a missing or placeholder Reviewer or Date; the rules of `scripts/check-operator-signoffs.sh`), and a missing `uat-briefing.md` or `uat-test-procedure.md` when `uat.human_pack` requires the pack (`risk`, the default, means MEDIUM risk and above from the RTM Risk cell; `always`; `never`). These are the gaps the release PR's `Compliance Validation` fails on. A `co_tracked` member of a live declared bundle needs no pack of its own (the bundle's pack is on its core, #1226), and a leftover pending copy of a ticket that is already released (archived elsewhere, or an RTM status of approved, released, superseded or abandoned) is skipped (#1227). An invalid `uat.human_pack` value is its own finding, with `devaudit configure set uat.human_pack risk` as the fix. `uat.mode` is checked too, each as a finding of its own: an unknown value (tier A fix `devaudit configure set uat.mode manual`), `auto` with `approval.mode: solo_with_gap` (no independent reviewer), and `auto` when `uat.enabled` is not true (no UAT environment to run on). Local and static, no portal call; each finding carries the steps to clear it, and `--explain stage3-evidence` says why it matters. |
| `pull-request-gates` | devaudit-installer#1297 — non-gating, informational. `docs-not-ignored`: `paths_ignore` leaves a documentation path out (`SDLC/`, `compliance/`, `docs/`, `.devaudit/`, `.github/ISSUE_TEMPLATE/`, markdown at any depth), so a change to it runs the full gates. (The `docs-only-skip-off` finding was removed with `paths_ignore_pull_request`, #1335.) |
| `ci-pipeline` | DevAudit-Installer#1335 — non-gating, informational, static. What is left of the CI layout before the single pipeline: `legacy-workflow` (`ci-status-fallback.yml`, `quality-gates-provenance.yml` or `feature-e2e.yml`, or a `-<target>` variant, is still in `.github/workflows/`; it reports a second `Quality Gates`), `retired-key` (`sdlc-config.json` still has `paths_ignore_pull_request` or `reuse_pull_request_gates`), `feature-workflow-guard` (a `playwright.config.*` tests for `Feature In-Scope E2E`; use `GITHUB_JOB === 'feature-e2e'`). See [`ci-pipeline.md`](./ci-pipeline.md#upgrading-from-the-earlier-layout). |
| `ci-cycle` | DevAudit-Installer#1351 — non-gating, informational. Cheap signs that CI is slower than it needs to be, each pointing at the `ci-cycle-time` skill: `report-only-duplicates` (the report-only authenticated E2E step runs the project the gating E2E step already runs), `playwright-workers-1` (a Playwright config pins `workers` to 1 in CI), and, read with `gh` from the last 10 completed runs of `ci.yml` and the runner list, `report-only-share` (a report-only step took over 25% of the gating job and at least 5 minutes), `report-only-unreviewed` (it failed in at least 3 of the 10 runs while the job passed) `single-runner` (one runner carries the CI label while 5 or more workflows are active) and `setup-runner-wait` (a run waited over 3 minutes in "Set up runner" while no other run of the repository was active: the runner host's host-wide job lock shared by several repositories, see [self-hosted-runner-ci.md](./self-hosted-runner-ci.md)). Without `gh`, and in a `--guided` re-check, only the static findings run. The full measurement is `scripts/ci-cycle-report.sh`. |

## `suspectedOrigin` tagging

Every onboarding-checklist and closeout-drift result carries a first-pass `suspectedOrigin: 'framework' | 'consumer-drift' | 'unknown'` (devaudit-installer#867):

- **`consumer-drift`** — the check reflects this consumer's own repo state (e.g. a missing file, a missing secret).
- **`unknown`** — the check depends on the operator's local machine/auth state rather than either repo (e.g. `secrets`/`pre-push-hook` when `gh` isn't authenticated).
- **`framework`** — reserved for cases that point at the framework/portal itself rather than anything a consumer could have done.

Tool-preflight checks (`node`/`git`/`gh`/`jq`/`curl`) are untagged — they describe the operator's own machine, not either repo. This is a *first-pass* signal: [`fleet-doctor`](./fleet-doctor.md) re-evaluates it with cross-consumer evidence (the same anomaly across every consumer is strong evidence for `framework`; one consumer diverging from every sibling is strong evidence for `consumer-drift`) rather than trusting the single-repo tag as final.

## Plugin extension point: `onDoctor`

Plugins can extend `doctor` via the `onDoctor` lifecycle hook (`plugin-sdk/src/lifecycle.ts`), invoked at the end of `runDoctor` via `discoverPlugins`/`runHook`, after the built-in checks have run. Two example implementations:

- [`plugins/devaudit-plugin-prisma/src/hooks/on-doctor.ts`](../plugins/devaudit-plugin-prisma/src/hooks/on-doctor.ts) — checks Prisma schema/migrations layout.
- [`plugins/devaudit-plugin-evidence-export/src/hooks/on-doctor.ts`](../plugins/devaudit-plugin-evidence-export/src/hooks/on-doctor.ts).

See [`plugin-sdk/README.md`](../plugin-sdk/README.md) for the general plugin-authoring contract and the full lifecycle-hook list; `onDoctor` follows the same `LoadedPlugin`/context shape as the other lifecycle hooks (`beforeSync`, `afterSync`, etc.).

## `--fleet`: sweeping every project you can see

`devaudit doctor --fleet` (devaudit-installer#861) is a self-service, multi-tenant fleet sweep — any DevAudit account can run it, not just Metasession's own operator tooling:

1. Calls `GET /api/projects` on the portal with your `DEVAUDIT_USER_TOKEN` to list every project your account can see (org membership or an explicit access grant — enforced portal-side by the same authz every other API call goes through). This is the actual tenant-isolation boundary: it is structurally impossible to see, let alone sweep, a project outside your own access, because the portal never returns it.
2. For each project with a `repo_url`, looks for a local checkout as a sibling of the current directory (`../<repo-name>`, matching the naming convention `fleet-doctor`'s Discover phase already used) — not found locally is a skip, not a failure.
3. As defense-in-depth (`repo_url` is an unverified string on the portal, not a proven ownership link — see devaudit-installer#861's design notes), confirms the local checkout's own `git remote get-url origin` actually matches `repo_url` before running anything against it; a mismatch is skipped.
4. Runs `devaudit doctor --json` against each matched local checkout and reports the aggregate — `--json` for machine consumption, human-readable otherwise. Each child doctor runs with `DEVAUDIT_DOCTOR_FLEET_CHILD=1` (#1321): the `delivery-workflow` portal probe then uses only a viewer key stored for that project and skips one from `DEVAUDIT_VIEWER_API_KEY`, which would be the same key for every project; the check says it skipped and why.

**`--fleet` is read-only and never forwards `--fix`** (`doctor --fleet --fix` / `--reason` are rejected with exit `2`; repair one project at a time). It never files issues, opens branches, or otherwise acts on your behalf — it only reports. Automated write actions (filing upstream issues, driving hotfixes, invoking `sdlc-implementer`) are a separate, deliberate choice layered on top — see [`docs/fleet-doctor.md`](./fleet-doctor.md) for how Metasession's own operator automation does this for its own fleet using `--fleet` as its discovery+collection step.

## See also

- [`docs/configure.md`](./configure.md) — `devaudit configure` and the `devaudit-configure` skill: validated changes to `sdlc-config.json` and repo secrets.
- [`docs/fleet-doctor.md`](./fleet-doctor.md) — Metasession's own automated fleet sweep, built on top of `devaudit doctor --fleet`, adding org-boundary enforcement and automated write actions for its own consumers.
- [`docs/onboarding.md`](./onboarding.md) — run `devaudit doctor` after `devaudit install` to confirm onboarding actually landed.
- [`docs/sdlc-framework.md`](./sdlc-framework.md) — how `doctor` fits into verifying the SDLC process is implemented and healthy, not just described.
