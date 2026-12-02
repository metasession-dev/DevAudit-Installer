# DevAudit Installer

> **DevAudit is more than a self-hosted compliance evidence portal: it applies an SDLC designed to produce reviewable evidence for ISO 29119, ISO 27001, SOC 2, GDPR, and the EU AI Act.** It helps teams implement and demonstrate controls consistently; it does not make a project compliant merely by being installed.

This repo — `DevAudit-Installer` — is the **framework + client** side of DevAudit: the SDLC you run and the tooling that gets installed into your project. It holds two of DevAudit's three pillars:

1. **The SDLC framework** (`sdlc/`) — stage docs, templates, per-stack/host adapters, and ten AI skills (`sdlc-implementer` orchestrator + `e2e-test-engineer`, `e2e-test-data`, `e2e-ci-reliability`, `ci-cycle-time`, `governance-doc-author`, the SoT-alignment family of `requirements-aligner` / `adr-author` / `risk-register-keeper`, and `devaudit-configure` for repo settings).
2. **The CLI + compliance gates** (`cli/`, `core/`, `plugin-sdk/`, `plugins/*`, and the CI workflow templates under `sdlc/files/ci/`) — what onboards your project and what runs on every push/PR to feed the portal.

The third pillar — the **evidence portal** (the product/server side: what you see, the source of truth for releases, evidence, and approvals) — lives in the DevAudit portal, running at <https://devaudit.ai>. **Topics are split, not duplicated:** the product story, standards coverage, the portal UI, release lifecycle/approvals, and the API are documented on [devaudit.ai](https://devaudit.ai/); the CLI, onboarding, the SDLC process, the skills, and the workflows that upload evidence are documented here. Each side cross-references the other.

Start at the portal for the big picture:

- [What is DevAudit](https://devaudit.ai/) — the three pillars in depth
- [Standards coverage](docs/framework-registry.md) — clause-by-clause mapping for ISO 29119 / ISO 27001 / SOC 2 / GDPR / EU AI Act

## Contents

- [Getting the CLI](#getting-the-cli)
- [Upgrading an existing project to 2.0](#upgrading-an-existing-project-to-20)
- [The CLI: `install`, `update`, `join`](#the-cli-install-update-join)
  - [When to use which command](#when-to-use-which-command)
- [Other CLI commands](#other-cli-commands)
- [Quick start — onboard a new project (`install`)](#quick-start--onboard-a-new-project-install)
- [Quick start — keep a consumer in sync (`update`)](#quick-start--keep-a-consumer-in-sync-update)
- [Quick start — teammate joining an existing project (`join`)](#quick-start--teammate-joining-an-existing-project-join)
- [The SDLC at a glance](#the-sdlc-at-a-glance)
  - [Which AI agent? Any of them.](#which-ai-agent-any-of-them)
  - [Tracked releases (`REQ-XXX`)](#tracked-releases-req-xxx)
  - [Housekeeping changes (`v2026.06.04`)](#housekeeping-changes-v20260604)
- [Architecture](#architecture)
- [Documentation](#documentation)
- [Related repositories](#related-repositories)
- [Contributing](#contributing)
- [Licence](#licence)

## Getting the CLI

From 2.0 the CLI and its packages come from the DevAudit registry (`https://devaudit.ai/api/npm/`), not from public npm, and a download needs an organisation with an active DevAudit subscription (a trial counts). Once per machine, sign in: `devaudit auth login` with a 2.0 CLI, or the first time the two `npm config` lines in [Getting the CLI](./docs/onboarding.md#getting-the-cli-sign-in-to-the-devaudit-registry). Then `npx @metasession.co/devaudit-cli@latest <command>` runs the latest (Node ≥ 22), or `npm install -g @metasession.co/devaudit-cli` once for the short form `devaudit <command>`. `npm view @metasession.co/devaudit-cli version` shows the latest version, and `devaudit doctor` says when your CLI or a project's last sync is behind (`cli-version`).

## Upgrading an existing project to 2.0

2.0 is a breaking release: DevAudit is subscription-only (see [Licence](#licence)), the packages move from public npm to the DevAudit registry, and the generated CI becomes one `ci.yml` that also checks the subscription. A project keeps working on the files it has until it is updated: nothing changes in it on the day 2.0 is published. To move one:

1. **Sign in to the registry** on the machine you update from ([Getting the CLI](#getting-the-cli)).
2. **If the project has no `.devaudit/sync-manifest.json`**, sync it once with 1.16.0 from public npm and merge that pull request first, so 2.0 knows which files it wrote: `npx --@metasession.co:registry=https://registry.npmjs.org/ @metasession.co/devaudit-cli@1.16.0 update`. Without it, 2.0 reports every existing synced file as a conflict instead of updating it (nothing is deleted).
3. **Check what the new CI subscription check needs:** the `DEVAUDIT_API_KEY` repository secret (`devaudit install` set it; `devaudit doctor` reports it missing under `secrets`) and the portal address: `devaudit.base_url` in `sdlc-config.json`, or the `DEVAUDIT_BASE_URL` secret or repository variable. `devaudit doctor` reports a project with no address (`portal-address`), and `devaudit doctor --fix` sets it.
4. **Run `npx @metasession.co/devaudit-cli@latest update`** on a fix branch, review the diff and merge the sync pull request. The required check is still `Quality Gates`; read the upgrade notes in [`cli/CHANGELOG.md`](./cli/CHANGELOG.md) first.
5. **Run `devaudit doctor`:** `subscription` should be ok, and `ci-pipeline` names anything left from the old CI layout.

Without an active subscription the registry refuses the download, and an updated project's CI fails `Quality Gates` at its subscription check (a DevAudit outage only warns). `devaudit doctor --fleet` sweeps every project your account can see.

## The CLI: `install`, `update`, `join`

Install or run it as in [Getting the CLI](#getting-the-cli). The packages, all served by the DevAudit registry:

| Package                                                                                                                            | Purpose                                          |
| ---------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------ |
| `@metasession.co/devaudit-cli`                                       | The `devaudit` binary                            |
| `@metasession.co/devaudit-core`                                     | The pure shared core of the CLI and the portal — see [`core/README.md`](./core/README.md) |
| `@metasession.co/devaudit-plugin-sdk`                         | Plugin contract types — see [`plugin-sdk/README.md`](./plugin-sdk/README.md) for authoring a plugin |
| `@metasession.co/devaudit-plugin-prisma`                   | First-party plugin — Prisma migration hooks      |
| `@metasession.co/devaudit-plugin-evidence-export` | First-party plugin — bulk evidence bundle export |

Native binaries (no Node runtime) via brew / scoop / `curl | sh` are on the roadmap — tell DevAudit support if you would use one.

### When to use which command

|                    | `install`                                                                                                                    | `update`                                                                                                                                            | `join`                                                                                                            |
| ------------------ | ---------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------- |
| Use when           | First time on a project — no `sdlc-config.json` yet                                                                          | Framework has a new version (or you bumped on purpose)                                                                                              | A teammate is joining a project that's already been onboarded                                                     |
| Touches            | Creates portal project · issues API key · uploads GitHub secrets · sets branch protection · installs hooks · syncs templates | Refreshes framework-owned files that haven't been hand-edited since the last sync (a hand-edit is detected and preserved as a reported conflict instead — see `docs/consuming-projects.md#sync-conflicts`), then applies reviewed `.devaudit-patches/*.patch` consumer overrides; a patch that no longer applies cleanly is skipped with a warning rather than aborting the sync | Installs hooks + AI skills locally; **does not** rotate API keys, create new portal projects, or overwrite config |
| Frequency          | Once per project lifetime                                                                                                    | Each release (or on demand to pick up a fix)                                                                                                        | Once per teammate per project                                                                                     |
| Interactive?       | Yes — 12 steps, usually ~5-10 min for the full operator flow                                                                 | No — non-interactive, ~1-2 min                                                                                                                      | Minimal — local-only prompts                                                                                      |
| `sdlc-config.json` | Created                                                                                                                      | Read                                                                                                                                                | Read                                                                                                              |

> An interactive `install` is guided: it detects your stack, tests and host, suggests one of four presets (see [`docs/presets.md`](docs/presets.md)) and shows a summary to accept, change or expand. `--preset <A|B|C|D|custom>` skips the preset question and `--from-scan <file>` takes the suggestion from a scan report; see [`docs/onboarding.md`](docs/onboarding.md#presets-and-the-guided-install).
>
> `install` against an already-onboarded repo auto-detects the situation and flips to **developer mode** internally (same as running `join` explicitly). The three detection bits: `sdlc-config.json` exists · portal returns a project for the slug · an `Onboarding-issued` API key already exists. Any one missing → operator mode (safe default). (A fourth bit — a `DEVAUDIT_USER_TOKEN` repo secret — was dropped in devaudit-installer#912: `install` no longer writes that secret, since nothing in CI ever consumed it.)

## Other CLI commands

Beyond `install`/`update`/`join`, the CLI ships:

| Command | Purpose |
| --- | --- |
| `devaudit scan` | Reads a repository and reports what it is set up to evidence, clause by clause, for the standards you choose (SOC 2, ISO 27001, ISO 29119, GDPR, EU AI Act), from files only: no network by default, a readiness report and never "compliant". `--json`, `--html`, `--sarif`, `--badge`, `--out`, `--ci --max-missing N`. [`docs/scan.md`](./docs/scan.md). |
| `devaudit doctor` (`--fleet`, `--fix`, `--explain <check>`, `--guided`) | Local health check of a consumer project; `--fleet` sweeps every project your account can see (read-only). Also reports non-gating release-deferral mismatches after a release PR is closed unmerged, whether `sdlc-config.json` matches the repo's real deploy host, production URL, custom deploy and CI runner, whether the test tiers resolve to tests and the E2E release gate fits the suite, and whether a pending release still has Stage 3 sign-offs to collect or a missing UAT pack (`stage3-evidence`), whether the organisation has an active subscription (`subscription`) and the CI subscription check has a server address to ask (`portal-address`), signs that CI is slower than it needs to be (`ci-cycle`), and whether your CLI or the project's last sync is behind (`cli-version`); `--fix` repairs them in tiers (local edits such as the deploy host; portal defer/resume only with your PAT, a reason and confirmation). `--explain` says why a check matters; `--guided` walks the gaps one at a time and lets you fix, leave or stop. How to use it: [`docs/doctor.md`](./docs/doctor.md#how-to-use-doctor). |
| `devaudit agent-permissions apply` | Adds the recommended Claude Code deny rules (keep an agent session away from your PAT and credential folder) to your user settings (or `--scope project\|local`) after a confirmation, with a backup; idempotent. `--include-env-files` is the opt-in extra. [`docs/agent-permissions.md`](./docs/agent-permissions.md). |
| `devaudit configure` (no arguments: guided; `list`, `get`, `set`, `secret`) | Validated changes to this repo's `sdlc-config.json` (deploy host, production URL secret, custom deploy settings, runner and CI keys, test tiers and the E2E release gate) and repo secrets via `gh`'s masked prompt; refuses values that don't fit and flags ones the repo's evidence contradicts. In Claude Code the `devaudit-configure` skill walks you through it. See [`docs/configure.md`](./docs/configure.md). |
| `devaudit push` | Upload an evidence file to a project/release (the CLI port of `scripts/upload-evidence.sh`) — what CI calls to record test executions, gate results, and other evidence. It needs the CI-only uploader key, so it is for CI and automation only; `sdlc-implementer` no longer calls it. Full flag reference: [`docs/push.md`](./docs/push.md). |
| `devaudit status` | Show a consumer project's current framework state (synced version, onboarding checklist, pending releases). |
| `devaudit uninstall` | Disconnect a repo from DevAudit: revokes its API key(s), removes the GitHub secrets/variables `install` wrote, and drops it from `sdlc-config.json`. Leaves branch protection and synced files in place. |
| `devaudit bootstrap-governance` | Copy the governance starter templates into `compliance/governance/` (opt-in since v0.1.36 — see the note below). |
| `devaudit plugin list \| install \| remove \| update` | Manage first-party/third-party CLI plugins (see `@metasession.co/devaudit-plugin-prisma` and `@metasession.co/devaudit-plugin-evidence-export` as examples). |
| `devaudit upgrade`, `devaudit config`, `devaudit org` | Reserved — currently unimplemented stubs, tracked for a future release. Running them prints a "not implemented yet" notice rather than doing anything. |

Full flag reference for any command: `devaudit <command> --help`. Natural-language prompt equivalents for AI agents: [`docs/prompts-faq.md`](./docs/prompts-faq.md).

## Quick start — onboard a new project (`install`)

```bash
# 1. Issue a DevAudit Personal Access Token at https://devaudit.ai/settings/tokens,
#    and sign in to the DevAudit registry once per machine (see "Getting the CLI" above)
export DEVAUDIT_USER_TOKEN="mctok_..."

# 2. Run the CLI against your consumer project's repo
npx @metasession.co/devaudit-cli@latest install ../path/to/your-consumer-project
```

The CLI starts in seconds; the full 12-step operator flow usually takes about 5-10 minutes. It validates the PAT, stops before writing anything if your organisation has no active subscription, detects your stack (Node / Python) + host (Railway), creates the project + a CI API key on the portal, sets GitHub secrets and branch protection, bootstraps husky + commitlint hooks, and syncs the framework templates. The CLI leaves the tree dirty for you to review + open an onboarding PR.

**What you commit afterwards:** `sdlc-config.json`, `.github/workflows/*`, `SDLC/`, `.claude/skills/*`, `scripts/`, root rule files (`AGENTS.md` / `CLAUDE.md` / `.cursorrules` / `.windsurfrules` / `GEMINI.md` / `INSTRUCTIONS.md`). First push to develop runs the gates; the portal starts seeing evidence on the same push.

**Governance docs are opt-in since v0.1.36.** `install` no longer auto-seeds the five starter templates (ROPA, DPIA, AI disclosure, incident report, periodic review) — the placeholders were auto-uploading as portal evidence on the first CI push, masking the project's true coverage state. Run `npx @metasession.co/devaudit-cli@latest bootstrap-governance` explicitly when you want the starters on disk, or invoke the `governance-doc-author` skill (v0.1.37+) to drive authoring from scratch. **The governance starters are stubs you must replace before committing** — see [`docs/governance-templates.md`](./docs/governance-templates.md). Full walkthrough: [`docs/onboarding.md`](./docs/onboarding.md).

## Quick start — keep a consumer in sync (`update`)

When the framework ships a new version, re-sync each consumer. Re-running `update` against an unchanged framework version regenerates the same content for every section — but "regenerates the same content" is not the same as "changes nothing on disk": the formatter step (`formatSyncedFiles`) still runs the consumer's own prettier over every file each section wrote, and the version stamp step still checks and (if needed) rewrites `sdlc-config.json`'s `devaudit_synced_version`. A file whose local content differs from what devaudit last wrote is left untouched and reported as a conflict, with the fresh content written to `<path>.devaudit-new` alongside it, even on an otherwise "no-op" run — see `docs/consuming-projects.md#sync-conflicts`.

> **Finding the latest version:** the CLI comes from the DevAudit registry, not public npm or GitHub releases ([Getting the CLI](#getting-the-cli)). Check your installed version with `devaudit --version` and the latest with `npm view @metasession.co/devaudit-cli version`; `npx @metasession.co/devaudit-cli@latest` always runs the latest. Moving a project from 1.x to 2.0 has its own steps: [Upgrading an existing project to 2.0](#upgrading-an-existing-project-to-20).

```bash
# Inside the consumer's repo (the common case):
cd ../path/to/your-project
git checkout develop && git pull
git checkout -b chore/devaudit-update-to-vX.Y.Z

npx @metasession.co/devaudit-cli@latest update

# Review the diff, run local gates, commit + open PR, merge once CI green:
git diff
npm run lint && npx tsc --noEmit && npm test
git add -A && git commit -m "chore: devaudit update to vX.Y.Z"
git push -u origin HEAD
```

From anywhere, syncing one or several:

```bash
npx @metasession.co/devaudit-cli@latest update ../consumer-1 ../consumer-2
```

The CLI reads each consumer's `sdlc-config.json`, copies the templates from its bundled `sdlc/files/`, fires plugin `beforeSync`/`afterSync` hooks, and leaves the tree dirty for review. It bundles the framework, so it needs no DevAudit-Installer checkout at runtime. Check the [`cli/CHANGELOG.md`](./cli/CHANGELOG.md) before merging — most releases require no operator action beyond reviewing the diff, but occasionally a release adds a new GitHub secret or schema change that needs an explicit step.

By default, the generated SDLC treats the repo-owned GitHub checks as authoritative (`Quality Gates`, `Compliance Validation`, `DevAudit Release Approval`). `Quality Gates` is the one branch-protection check; the generated `ci.yml` always reports it ([`docs/ci-pipeline.md`](./docs/ci-pipeline.md)). Hosting-platform check suites are operational signals, not merge gates, unless a consumer explicitly promotes them into branch protection.

## Quick start — teammate joining an existing project (`join`)

You're the second (or nth) developer on a project that's already been onboarded. Running `install` here would silently rotate the team's CI API key. Use `join` instead — same template sync, no portal call-outs:

```bash
cd ../path/to/your-project
npx @metasession.co/devaudit-cli@latest join
```

Full guide: [`sdlc/files/_common/joining-an-existing-project.md`](./sdlc/files/_common/joining-an-existing-project.md) (synced into every consumer's `SDLC/`). Or just run `install` — the CLI auto-detects and flips behaviour as described above.

## The SDLC at a glance

Develop-main (`develop` → `main`), one owner-developer partnered with AI agents. The framework distinguishes **tracked releases**, normal **integration-housekeeping history**, and the explicit **standalone-housekeeping** exception.

### Which AI agent? Any of them.

`devaudit install` writes drop-in rule files for agents that have a native rule-file mechanism, plus the canonical `INSTRUCTIONS.md` that any LLM-driven agent can consume:

| Agent                                                 | File installed                                                                                                                                  | Integration depth                                                                                                                                               |
| ----------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Claude Code**                                       | `CLAUDE.md` + `.claude/skills/{sdlc-implementer,e2e-test-engineer,e2e-test-data,e2e-ci-reliability,ci-cycle-time,governance-doc-author,requirements-aligner,adr-author,risk-register-keeper,devaudit-configure}/` | **Deepest** — skills auto-fire from natural-language prompts ("implement issue #N", "run e2e tests", "draft an ADR for REQ-066", "open a risk-register entry"). |
| **Cursor**                                            | `.cursorrules` (pointer → `INSTRUCTIONS.md`)                                                                                                    | Rules load automatically; the agent reads the SDLC content on demand.                                                                                           |
| **Windsurf**                                          | `.windsurfrules` (pointer → `INSTRUCTIONS.md`)                                                                                                  | Same as Cursor — rules-on-load, content-on-demand.                                                                                                              |
| **Gemini CLI**                                        | `GEMINI.md` (pointer → `INSTRUCTIONS.md`)                                                                                                       | Same pattern as Cursor + Windsurf.                                                                                                                              |
| **Codex / AGENTS-compatible agents**                  | `AGENTS.md` (pointer → `INSTRUCTIONS.md` + relevant `SDLC/` workflow files)                                                                     | Native root entrypoint for agents that read the AGENTS convention.                                                                                              |
| **GitHub Copilot / Aider / Continue / any other LLM** | `INSTRUCTIONS.md` (canonical)                                                                                                                   | No native rule-file integration; the agent reads `INSTRUCTIONS.md` when you point it at the SDLC content.                                                       |

The SDLC content + compliance gates + portal don't depend on which agent you pick. Claude Code's auto-firing skills are the most ergonomic today; the other agents do the same work with a slightly more manual "read the workflow file then run the stage" cadence.

### Tracked releases (`REQ-XXX`)

The default path for any user-visible change. Triggered by `feat`/`fix`/`refactor`/`perf` commits, which **must** cite a `[REQ-XXX]` (enforced by commitlint + `validate-commits.sh`). Runs all five stages:

```
0 Project setup → 1 Plan (REQ-XXX, risk, plan) → 2 Implement & test (gates green)
→ 3 Compile evidence (+ UAT verification) → 4 Submit for review (PR + UAT approval)
→ 5 Deploy to main (prod smoke + Production approval)
```

The **`sdlc-implementer`** skill orchestrates one GitHub issue through Stages 1–5 on Claude Code, pausing at required human approvals, risk decisions, and blockers it cannot safely resolve. It delegates to sibling specialists: **`e2e-test-engineer`** for the E2E test pack, **`e2e-test-data`** for seed and test data, **`e2e-ci-reliability`** and **`ci-cycle-time`** for a flaky or slow pipeline, **`governance-doc-author`** for Tier-1/2 governance docs, **`devaudit-configure`** for the project's DevAudit settings, and the SoT-alignment family (**`requirements-aligner`**, **`adr-author`**, **`risk-register-keeper`**) at Stage 1 plan approval and Stage 3 evidence compilation. Each SoT-alignment skill maintains one persistent source-of-truth document (`docs/SRS.md`, `docs/ADR/`, `compliance/risk-register.md`) and produces the applicable per-REQ Tier 3 evidence. On Cursor / Windsurf / Gemini CLI / Codex / Copilot the same workflow runs step-by-step against the synced `INSTRUCTIONS.md`; the control gates and evidence contract stay the same even where agent integration is less automated.

### Housekeeping changes (`v2026.06.04`)

Integration housekeeping (GitHub CI history only, no portal row) for develop pushes that don't carry a `REQ-XXX` — typically `docs:`, `chore:`, `ci:`, `build:`, `test:`, `compliance:`, `revert:` commits. The lightweight path still requires local gates, terminal-green PR checks, and human PR review. It does **not** create a tracked approval release, UAT/production approval request, release ticket, or security-summary stub PR.

The portal records nothing for it (#1020): the run is GitHub CI history only, and a bare-date `vYYYY.MM.DD` version exists only for a standalone housekeeping release. The next tracked `REQ-XXX` release absorbs relevant work through its bundled-changes manifest while retaining the source history and evidence ownership for audit.

Use a **standalone housekeeping release** only when the change cannot reasonably wait for the next tracked REQ. The release PR must state `Standalone housekeeping promotion`, include the validated `STANDALONE-HOUSEKEEPING-vYYYY.MM.DD.json` declaration and reason, and pass production verification. The portal then records it as a distinct standalone release. See [the housekeeping playbook](./docs/release-playbooks/housekeeping-release.md) for the exception contract.

→ Which workflow applies to which change type, and what release each produces: [**`docs/change-workflows.md`**](./docs/change-workflows.md).
→ Full stage-3 walkthrough including the housekeeping path: [**`3-compile-evidence.md`**](./sdlc/files/_common/3-compile-evidence.md).
→ The stage-by-stage operational walkthrough: [**`implementing-an-sdlc-issue.raw.md`**](./sdlc/src/blueprints/implementing-an-sdlc-issue.raw.md) — the file synced into every consumer at `implementing-an-sdlc-issue.md` is a short step-gate stub that redirects an agent to the orchestration engine (`devaudit-sdlc.cjs --phase=issue`) rather than the walkthrough content itself; view the same content locally with `devaudit-sdlc.cjs --phase=issue --view`.

## Architecture

The framework follows a three-layer polyglot adapter pattern ([ADR-001](./docs/ADR/ADR-001-polyglot-sdlc-architecture.md)):

- **Process layer** (`sdlc/files/_common/`) — stage docs 0–5, test policies, evidence shape, skills. Stack-agnostic.
- **Stack adapters** (`sdlc/files/stacks/<name>/`) — language-specific commands and hooks (Node, Python today).
- **Host adapters** (`sdlc/files/hosts/<name>/`) — deployment-specific deploy-wait and prod-URL logic (Railway today).

Adding a new stack or host means dropping a new `adapter.json` + supporting files; no installer-script changes. The CLI substitutes each consumer's `sdlc-config.json` into the templates at `install`/`update` time.

## Documentation

**This repo (framework, CLI, process):**

| Doc                                                                                                                                | What                                                                                                                                                                         |
| ---------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [`docs/what-you-get.md`](./docs/what-you-get.md)                                                                                   | What a customer gets (the process, the gates, the evidence) in plain language                                                                                                |
| [`docs/onboarding.md`](./docs/onboarding.md)                                                                                       | Getting the CLI (signing in to the DevAudit registry) and the `devaudit install` operator walkthrough                                                                        |
| [`docs/onboarding-checklist.md`](./docs/onboarding-checklist.md)                                                                   | Checklist to set up, review and maintain an onboarded project, each step pointing to its document                                                                                    |
| [`docs/scan.md`](./docs/scan.md) · [`docs/presets.md`](./docs/presets.md)                                                          | `devaudit scan` (what a repository can evidence) and the four onboarding presets with their gaps                                                                            |
| [`docs/framework-registry.md`](./docs/framework-registry.md)                                                                       | The framework registry: the clauses of SOC 2, ISO 27001, ISO 29119, GDPR and the EU AI Act and what evidence each needs                                                     |
| [`docs/sync-conflict-review.md`](./docs/sync-conflict-review.md)                                                                   | Reviewing a sync conflict (`<path>.devaudit-new`) after `devaudit update`                                                                                                   |
| [`docs/agent-permissions.md`](./docs/agent-permissions.md)                                                                         | The recommended Claude Code deny rules that keep an agent away from your personal access token                                                                              |
| [`docs/delivery-runs.md`](./docs/delivery-runs.md)                                                                                 | DevAudit Delivery runs (parked: the portal no longer starts them)                                                                                                           |
| [`docs/compliance-reader-brief.md`](./docs/compliance-reader-brief.md) · [answers](./docs/compliance-reader-brief-answers.md)      | Four questions for a compliance reader about the registry's clause wording, and the maintainer's prepared answers (not an independent review)                                                                                |
| [`docs/consuming-projects.md`](./docs/consuming-projects.md)                                                                       | Operator manual for consumer maintainers                                                                                                                                     |
| [`docs/sdlc-framework.md`](./docs/sdlc-framework.md)                                                                               | Framework structure, tiers, adapter layering, schematic                                                                                                                      |
| [`docs/governance-templates.md`](./docs/governance-templates.md)                                                                   | Five starter templates (ROPA, DPIA, AI disclosure, incident report, periodic review) installed once into `compliance/governance/`. **Replace before going to production.**   |
| [`docs/incident-export.md`](./docs/incident-export.md)                                                                             | Path A vs. Path B incident-export routing, what each `### Framework attribution` tick means, and what to do when a Path B PR appears                                        |
| [`docs/change-workflows.md`](./docs/change-workflows.md)                                                                           | Change types → workflow → release type, and what to expect                                                                                                                   |
| [`docs/compliance-gates.md`](./docs/compliance-gates.md)                                                                           | Which GitHub Actions workflow owns which approval/evidence gate                                                                                                              |
| [`docs/ci-pipeline.md`](./docs/ci-pipeline.md) · [ADR-004](./docs/ADR/ADR-004-single-ci-pipeline.md) | How the generated `ci.yml` decides what runs (plan job, docs-only changes, merge reuse, release provenance) and the one required check `Quality Gates` |
| [`docs/evidence-tiers.md`](./docs/evidence-tiers.md)                                                                               | Tier 1/2/3 evidence model and the CI-vs-git storage split                                                                                                                    |
| [`docs/release-lineage-and-test-execution-audit-model.md`](./docs/release-lineage-and-test-execution-audit-model.md)               | Reviewer/auditor model for bundled lineage, controlled iterations, and first-class test executions                                                                           |
| [`docs/release-lineage-producer-contract.md`](./docs/release-lineage-producer-contract.md)                                         | Producer-side contract for the release-lineage/test-execution model                                                                                                          |
| [`docs/e2e-test-tiers.md`](./docs/e2e-test-tiers.md)                                                                               | Smoke / critical / regression E2E model and how it fits the SDLC, including what to do when a required tier fails (fix, or accept with a documented exception)              |
| [`docs/e2e-local-db-ci.md`](./docs/e2e-local-db-ci.md)                                                                             | Running the generated E2E gate against a disposable local DB instead of prod                                                                                                 |
| [`docs/doctor.md`](./docs/doctor.md) · [`docs/configure.md`](./docs/configure.md) · [`docs/fleet-doctor.md`](./docs/fleet-doctor.md)                                           | `devaudit doctor` health check, and the operator-only fleet-wide drift audit built on it                                                                                    |
| [`docs/credentials.md`](./docs/credentials.md) | Who holds which credential (uploader key, per-person viewer key, PAT, portal login), where it lives, the lookup order, `devaudit release status`, rotate / revoke / leaving. |
| [`docs/housekeeping-release-runbook.md`](./docs/housekeeping-release-runbook.md)                                                   | Pre-flight sync + health-check runbook to run before starting the next tracked REQ                                                                                          |
| [`docs/prompts-faq.md`](./docs/prompts-faq.md)                                                                                     | Quick reference of natural-language prompts and CLI commands, per skill/feature                                                                                             |
| [`docs/push.md`](./docs/push.md)                                                                                                   | Full flag reference for `devaudit push` — the evidence-upload command CI and the SDLC skills call under the hood                                                            |
| [`docs/branch-protection-setup.md`](./docs/branch-protection-setup.md)                                                             | Required GitHub branch-protection rules for `main`/`develop`                                                                                                                  |
| [`docs/self-hosted-runner-ci.md`](./docs/self-hosted-runner-ci.md)                                                                 | Host-level bootstrap requirements for self-hosted CI runners                                                                                                                 |
| [`docs/SRS.md`](./docs/SRS.md)                                                                                                     | Living Software Requirements Specification for the CLI + framework                                                                                                           |
| [`docs/release-playbooks/`](./docs/release-playbooks/) — [high-risk](./docs/release-playbooks/high-risk-release.md), [low-risk](./docs/release-playbooks/low-risk-release.md), [housekeeping](./docs/release-playbooks/housekeeping-release.md) | Step-by-step playbooks for a **high-risk**, **low-risk**, or **housekeeping** release — each written twice: driving it with an AI agent, and by hand |
| [`docs/issues/`](./docs/issues/)                                                                                                    | Internal proposal / incident write-ups — historical design decisions and known gaps, not operator-facing guidance                                                           |
| [`sdlc/src/blueprints/implementing-an-sdlc-issue.raw.md`](./sdlc/src/blueprints/implementing-an-sdlc-issue.raw.md)                 | Operational stage-by-stage walkthrough. The file synced to consumers at `implementing-an-sdlc-issue.md` is a step-gate stub pointing back to this content, not the walkthrough itself — see `devaudit-sdlc.cjs --phase=issue --view`. |
| [`docs/skills.md`](./docs/skills.md) · [`sdlc/SKILLS.md`](./sdlc/SKILLS.md) · [`docs/adding-a-skill.md`](./docs/adding-a-skill.md) | The ten shipped skills (`sdlc-implementer`, `e2e-test-engineer`, `e2e-test-data`, `e2e-ci-reliability`, `ci-cycle-time`, `governance-doc-author`, `requirements-aligner`, `adr-author`, `risk-register-keeper`, `devaudit-configure`) + authoring new ones |
| [`docs/adding-a-stack.md`](./docs/adding-a-stack.md) · [`docs/adding-a-host.md`](./docs/adding-a-host.md)                          | Adapter contracts                                                                                                                                                            |
| [`INSTRUCTIONS.md`](./INSTRUCTIONS.md)                                                                                             | Working conventions for this repo                                                                                                                                            |

**Maintaining this repo (releases):**

| Doc | What |
| --- | --- |
| [`docs/devaudit-release-procedure.md`](./docs/devaudit-release-procedure.md) | How a release is prepared, validated, published to the DevAudit registry and closed out (the `release-devaudit` command follows it) |
| [`docs/release-validation-plan.md`](./docs/release-validation-plan.md) | What the pre-release validation checks, layer by layer |
| [`docs/devaudit-on-devaudit-onboarding.md`](./docs/devaudit-on-devaudit-onboarding.md) | The plan to run DevAudit's own SDLC on the portal and this repository (not done yet) |
| [`docs/public-docs.txt`](./docs/public-docs.txt) | The documents published to `https://devaudit.ai/docs/` with each release |

**Portal (product, server, the things you see):**

| Doc                                                                                                                    | What                                                       |
| ---------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------- |
| [What is DevAudit](https://devaudit.ai/)                     | The three pillars, value proposition                       |
| [Standards coverage](docs/framework-registry.md)                 | Clause-by-clause standards mapping                         |
| Portal ↔ consumer integration          | API, evidence categories, when/how artifacts are displayed (described on `devaudit.ai`) |
| Releases & approvals           | Release lifecycle states, types, approval (described on `devaudit.ai`) |

## Related repositories

| Repo                                                                        | Role                                                                                                                                             |
| ---------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------ |
| `metasession-dev/devaudit` (private; described on [devaudit.ai](https://devaudit.ai/))   | DevAudit evidence portal (Next.js, `devaudit.ai`). Product, portal and release documentation is on [devaudit.ai](https://devaudit.ai/); the authoritative consumers list too.  |

For the current list of onboarded consumer projects, ask the portal directly (`devaudit doctor --fleet`, or the portal's own project list) rather than a hardcoded table here — a project list checked into git goes stale the moment a consumer onboards, offboards, or gets renamed on the portal side.

## Contributing

See [`INSTRUCTIONS.md`](./INSTRUCTIONS.md) for working conventions, and the `adding-a-stack.md` / `adding-a-host.md` / `adding-a-skill.md` guides for adding framework artefacts. DevAudit-Installer does not run its own SDLC against itself — CI green is the merge bar.

## Licence

Proprietary. DevAudit, including this repository's software, SDLC templates, workflows, scripts, skills and documentation, may be used only while your organisation holds an active DevAudit subscription (a trial counts), under the platform terms at <https://devaudit.ai/terms>. See [`LICENSE`](./LICENSE). Versions 1.16.0 and earlier keep the licence they were published under, as `LICENSE` states.
