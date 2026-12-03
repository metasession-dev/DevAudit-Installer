---
description: Install or update DevAudit SDLC in a consuming project — auto-detects which is needed and runs the correct command.
---

# DevAudit Install or Update — Consumer Workflow

This workflow detects whether your project needs a fresh DevAudit install or just a template update, then runs the correct command. Run this from the **consuming project's** root directory (not DevAudit-Installer).

> **This workflow is synced into consuming projects by `devaudit install`/`update` (section 2i).** It lands at `.devin/workflows/devaudit-update-install.md` and is available as `/devaudit-update-install` in Windsurf.

## Prerequisites

- Node.js >= 22
- You are in the consuming project's root directory
- For a fresh install: you need a DevAudit portal token (`DEVAUDIT_USER_TOKEN`) and know your project slug, stack, and host
- For an update: the project was previously onboarded (has `sdlc-config.json`)
- The repository's **"Allow auto-merge"** setting (repo Settings → General) should be enabled. `close-out-release.yml` arms auto-merge on the reconciliation PR it opens (devaudit#620) — with this off, `gh pr merge --auto` fails outright and the PR is left needing a manual merge. Neither `devaudit install` nor `devaudit update` sets this automatically today; check/enable it once per repo.

## Steps

### 1. Detect whether this is a fresh install or an update

The presence of `sdlc-config.json` in the project root is the marker:

```bash
// turbo
if [ -f sdlc-config.json ]; then
  echo "MODE: update"
  echo "Existing sdlc-config.json found — project is already onboarded"
  cat sdlc-config.json
else
  echo "MODE: install"
  echo "No sdlc-config.json found — project needs a fresh DevAudit install"
fi
```

Also check for other DevAudit markers that confirm onboarding:

```bash
// turbo
echo "SDLC/ dir:         $(test -d SDLC && echo YES || echo NO)"
echo ".husky/ hooks:     $(test -f .husky/pre-push && echo YES || echo NO)"
echo "scripts/ dir:      $(test -d scripts && echo YES || echo NO)"
echo "CI workflow:       $(test -f .github/workflows/ci.yml && echo YES || echo NO)"
echo "INSTRUCTIONS.md:   $(test -f INSTRUCTIONS.md && echo YES || echo NO)"
echo "SDLC/bin/ binary:  $(test -f SDLC/bin/devaudit-sdlc.cjs && echo YES || echo NO)"
echo "SDLC/blueprints:   $(test -d SDLC/blueprints && echo YES || echo NO)"
```

If `MODE: install` — proceed to step 2.
If `MODE: update` — skip to step 3.

### 2. Fresh install — run `devaudit install`

This onboards the project into the DevAudit SDLC framework. It creates `sdlc-config.json`, syncs all templates, sets up git hooks, CI workflows, and registers the project with the DevAudit portal.

You will need:
- Your DevAudit portal token (set as `DEVAUDIT_USER_TOKEN` env var or pass via `--token`)
- Your project slug (the name registered on the DevAudit portal)
- Your stack (e.g. `node`, `python`) and host (e.g. `railway`, `vercel`)

> Sign in first (`devaudit auth login`, or the two `npm config` lines in [Getting the CLI](https://devaudit.ai/docs/onboarding.md#getting-the-cli-sign-in-to-the-devaudit-registry) the first time) so npm can reach the DevAudit registry.

```bash
DEVAUDIT_USER_TOKEN=your_token_here npx @metasession.co/devaudit-cli install --yes
```

`install --yes` (and `update`, `join`) ends with a read-only **Credentials** block that reports, by name and status only, whether an uploader key is on this machine (it should not be: it is CI-only), whether your own viewer key works, and whether your PAT is valid. `install` also issues your own read-only viewer key and saves it in `~/.config/devaudit/viewer-keys.json`; pass `--no-viewer-key` to skip it. See `docs/credentials.md`.

For interactive mode (guided: it suggests a preset and shows a summary; `--preset <A|B|C|D|custom>` skips the preset question):

```bash
DEVAUDIT_USER_TOKEN=your_token_here npx @metasession.co/devaudit-cli install
```

For a dry run first (no mutations):

```bash
DEVAUDIT_USER_TOKEN=your_token_here npx @metasession.co/devaudit-cli install --dry-run
```

After install completes, verify the markers:

```bash
// turbo
echo "sdlc-config.json:  $(test -f sdlc-config.json && echo YES || echo NO)"
echo "SDLC/ dir:         $(test -d SDLC && echo YES || echo NO)"
echo ".husky/ hooks:     $(test -f .husky/pre-push && echo YES || echo NO)"
echo "CI workflow:       $(test -f .github/workflows/ci.yml && echo YES || echo NO)"
echo "INSTRUCTIONS.md:   $(test -f INSTRUCTIONS.md && echo YES || echo NO)"
echo "SDLC/bin/ binary:  $(test -f SDLC/bin/devaudit-sdlc.cjs && echo YES || echo NO)"
echo "SDLC/blueprints:   $(test -d SDLC/blueprints && echo YES || echo NO)"
```

All should show `YES`. If any show `NO`, check the install output for errors.

Skip to step 4.

### 3. Update — run `devaudit update`

This syncs the latest SDLC templates, binary, blueprints, hooks, scripts, and skills from the published CLI package into your repo, re-applies branch protection, and stamps `devaudit_synced_version` into `sdlc-config.json`. It does not touch portal registration or secrets.

```bash
npx @metasession.co/devaudit-cli update .
```

For a dry run first (no mutations):

```bash
npx @metasession.co/devaudit-cli update --dry-run .
```

After update completes, verify the new binary + blueprints landed:

```bash
// turbo
echo "SDLC/bin/ binary:  $(test -f SDLC/bin/devaudit-sdlc.cjs && echo YES || echo NO)"
echo "SDLC/blueprints:   $(ls SDLC/blueprints/*.raw.md 2>/dev/null | wc -l) file(s)"
echo "Binary works:      $(node SDLC/bin/devaudit-sdlc.cjs --phase=issue --view >/dev/null 2>&1 && echo YES || echo NO)"
```

Expected: `binary: YES`, `blueprints: 6 file(s)`, `Binary works: YES`.

### 4. Review the diff

Whether install or update, review what changed before committing:

```bash
// turbo
git status --short
git diff --stat
```

Key files to expect:
- `SDLC/` — stage docs, blueprints, binary, config templates
- `.husky/` — pre-commit, pre-push, commit-msg hooks
- `.github/workflows/ci.yml` — CI pipeline with quality gates
- `scripts/` — evidence upload, compliance validation scripts
- `INSTRUCTIONS.md`, `CLAUDE.md`, `.cursorrules`, `.windsurfrules` — AI agent pointers
- `.claude/skills/` — sdlc-implementer, e2e-test-engineer, ci-cycle-time and e2e-test-data skills (`ci-cycle-time` diagnoses slow CI; the last owns seed, reset and test-data drift; `e2e_data_isolation` in `sdlc-config.json` declares where the tests get their data)
- `.gitignore` — sentinel file entries

### 5. Hand off to the sdlc-implementer skill

The changes are staged in the working tree. The remaining steps — invoking the SDLC engine for the sentinel, running local gates, creating a feature branch, committing, pushing, opening a PR, monitoring CI, and confirming it registers no portal release (#1020) — are all owned by the **sdlc-implementer** skill that was synced into `.claude/skills/` by the install/update.

Invoke the sdlc-implementer skill and tell it:

> **Housekeeping change.** The working tree has uncommitted changes from `devaudit install` (or `devaudit update`). Commit type is `chore:`, no `REQ-XXX`, commit message `chore: sync SDLC templates from DevAudit` with no skip-CI tag of any kind (it would suppress the required `Quality Gates` check). Use the SDLC lightweight path: invoke the SDLC engine for the sentinel, run local gates, create a `chore/sync-devaudit-sdlc-{version}` branch, commit, push, open a PR targeting `develop`, wait for terminal-green checks on the current PR SHA, then guide merge. This is normal integration housekeeping: it has PR review only, creates no tracked approval release, and is absorbed into the next tracked REQ through bundled-change lineage. A standalone housekeeping release is allowed only when the `sdlc-implementer` standalone-exception contract is explicitly satisfied.

The skill will:
1. Invoke `node SDLC/bin/devaudit-sdlc.cjs --phase=issue --view` to write the `.sdlc-implementer-invoked` sentinel
2. Run local gates (lint, tsc, test)
3. Create a `chore/` branch, commit, and push
4. Open a PR targeting `develop`
5. Monitor CI checks and wait for terminal green on the current PR SHA
6. Guide review → merge
7. Record the merge as integration history to be bundled into the next tracked REQ, unless the explicit standalone-housekeeping exception was used

**Do not** manually run these steps yourself — the skill owns the SDLC ceremony and stays in sync with the framework's evolution. If the skill is not available (e.g. the AI agent doesn't support skills), fall back to the manual steps documented in `SDLC/0-project-setup.md` and the sdlc-implementer skill definition at `.claude/skills/sdlc-implementer/SKILL.md`.

## What install does (fresh project)

1. Creates `sdlc-config.json` with stack, host, and project slug
2. Syncs all SDLC templates (stage docs, skills, blueprints, binary)
3. Sets up git hooks (husky: pre-commit, pre-push, commit-msg, prepare-commit-msg)
4. Generates CI workflow (`.github/workflows/ci.yml`) with quality gates
5. Registers the project on the DevAudit portal
6. Issues an API key and stores it as a GitHub secret
7. Applies branch protection rules
8. Syncs scripts (evidence upload, compliance validation)
9. Adds `postinstall` script (`playwright install chromium`) to `package.json` if `@playwright/test` is a required dep and no postinstall exists — ensures browsers auto-install after `npm ci`
10. Syncs Windsurf workflow files to `.devin/workflows/` — including this workflow itself

## What update does (existing project)

1. Syncs all SDLC templates (stage docs, skills, blueprints, binary) — manifest-driven (devaudit-installer#930): an unmodified file updates silently, a hand-edited one is preserved as a reported conflict instead of overwritten
2. Syncs git hooks — manifest-driven, same conflict handling
3. Regenerates CI workflow from template — manifest-driven, same conflict handling
4. Syncs scripts — manifest-driven, same conflict handling
5. Updates AI agent pointer files (`.cursorrules`, `.windsurfrules`, `CLAUDE.md`, etc.)
6. Adds sentinel entries to `.gitignore` if missing
7. Adds `postinstall` script (`playwright install chromium`) to `package.json` if `@playwright/test` is a required dep and no postinstall exists — ensures browsers auto-install after `npm ci`
8. Syncs Windsurf workflow files to `.devin/workflows/` — manifest-driven, same conflict handling
9. Checks branch protection on the release + integration branches and adds only what is missing (a required check, a review count below the minimum); every other setting is kept. Branches protected by rulesets are left alone, and a private repo on GitHub Free is reported, not written (devaudit-installer#990)
10. Stamps `devaudit_synced_version` (and `e2e_regression_enabled` if `--enable-/--disable-e2e-regression` was passed) into `sdlc-config.json` — no other `sdlc-config.json` key is touched
11. Does NOT touch: portal registration, API keys, secrets
12. Writes `.devaudit/sync-manifest.json` last, recording every managed file's hash for the next sync's conflict detection (devaudit-installer#930)

## Common issues

- **`npx` prompts to install the package** — this is normal on first run. Answer `y` to proceed. The package is `@metasession.co/devaudit-cli`.
- **Install fails with 401/403** — `DEVAUDIT_USER_TOKEN` is missing, expired, or wrong. Get a new token from the DevAudit portal `/settings/api-keys`.
- **Update reports a sync conflict** — a managed file's on-disk content no longer matches what `devaudit update` last wrote (a hand-edit, or a pre-existing file at that path). Devaudit-installer#930: the local file is left untouched, the fresh template content is written to `<path>.devaudit-new` next to it, and the conflict is listed in the sync's summary and in `devaudit doctor`'s `sync-conflicts` check. Resolve it: `mv <path>.devaudit-new <path>` to take upstream, or move your change into a `.devaudit-patches/` patch or an `sdlc-config.json` key first, then take upstream the same way. Review every conflict in the same PR that adopts the update, following the process in [sync-conflict-review.md](https://github.com/metasession-dev/DevAudit-Installer/blob/main/docs/sync-conflict-review.md) (list → diff → classify → act → verify → record the outcome per path in the PR description).
- **`SDLC/bin/devaudit-sdlc.cjs` missing after update** — the sync section 2h failed. Check that the CLI version you're using is >= 0.3.2 (the version that added the engine sync).
- **Postinstall script not added** — ensure you're using CLI >= 0.3.3. If a `postinstall` script already exists (and doesn't mention `playwright install`), it won't be overwritten — a warning is logged instead. Add `playwright install chromium` manually if needed.
- **Pre-push hook blocks pushes** — the hook checks for `.sdlc-implementer-invoked`. Run `node SDLC/bin/devaudit-sdlc.cjs --phase=issue` before committing to write the sentinel.
- **Doctor reports a deferred release** (`release-pr-closed`, `deferred-will-ship`, `predecessors-none`, `bundle-members`) — these are non-gating findings about a release PR closed unmerged (ticket `- **Release intent:** deferred-to-next — …`, RTM `DEFERRED`). The update does not change them; see `docs/doctor.md`. `devaudit doctor` now also reports `deferred-portal-sync` (D1), `deferred-ticket-sync` (D2) and `deferral-age` (D5, `deferral_max_age_days`, default 30). `devaudit doctor --fix` proposes and, after confirmation, applies the repairs (ticket/RTM edits are local; deferring or resuming the portal release needs the admin's own personal access token, a typed reason and confirmation, never CI/API/viewer keys); the manual portal route remains the fallback.
- **Close-out reconciliation PR never merges itself** — `gh api repos/{owner}/{repo} -q '.allow_auto_merge'` should print `true`. If it's `false`, enable "Allow auto-merge" in repo Settings → General (or `gh api -X PATCH repos/{owner}/{repo} -f allow_auto_merge=true` with admin access) and re-run the close-out workflow, or manually merge the pending PR this once.
