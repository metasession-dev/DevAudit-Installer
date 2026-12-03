# Skills Overview

DevAudit ships ten AI skills with the SDLC framework, synced into every consumer, plus one operator-only skill that lives in this repo and never syncs anywhere. One synced skill orchestrates the lifecycle; eight specialize within particular stages; one (`devaudit-configure`) keeps the repo's DevAudit settings right.

This page is the short reader-facing overview. The full contract for skill structure, sync behavior, triggers, and evolution lives in [`sdlc/SKILLS.md`](../sdlc/SKILLS.md).

## The shipped skills (synced into every consumer)

| Skill | Role | Primary stage(s) | What it produces |
| --- | --- | --- | --- |
| `sdlc-implementer` | Orchestrator | 1-5 | Drives the tracked SDLC path end to end, including phase routing, evidence checkpoints, PR readiness, and resume/watch behavior |
| `e2e-test-engineer` | E2E and visual specialist | 2 | Maintains the end-to-end and API/integration test pack (Playwright, pytest, Jest, Vitest) in smoke / critical / full tiers, proves acceptance criteria, captures per-AC evidence shots, and helps classify failures |
| `e2e-test-data` | E2E test-data specialist | 1, 2 | Declares the data a requirement's tests need, helps write the project's seed and reset scripts, test accounts and teardown, and runs the three drift checks (seed against schema, against specs, live data against baseline) |
| `e2e-ci-reliability` | E2E suite reliability specialist | 2, 4 | Diagnoses long-run E2E suite flake (accumulated degradation vs. cold-compile vs. host ceiling) as distinct from application defects, and applies sharding, warm-up, or capacity fixes |
| `ci-cycle-time` | CI cycle-time analyst | 4 | Read-only: runs `scripts/ci-cycle-report.sh`, attributes a slow pull request or pipeline (queue, slowest steps, report-only steps, repeated tiers, runners, workers, documentation-only PRs) and ranks the fixes by minutes saved and risk; hands the chosen changes to `devaudit-configure` and `e2e-ci-reliability` |
| `governance-doc-author` | Governance-document specialist | 1-3 | Authors or refreshes governance artifacts such as ROPA, DPIA, AI disclosure, incident response, and periodic review docs |
| `requirements-aligner` | SRS alignment specialist | 1, 3 | Maintains `docs/SRS.md` and drops per-REQ `srs-alignment.md` traceability evidence |
| `adr-author` | Architecture-decision specialist | 1, 3 | Maintains `docs/ADR/` and drops per-REQ `architecture-decision.md` evidence |
| `risk-register-keeper` | Risk-assessment specialist | 1, 3 | Maintains `compliance/risk-register.md` and drops per-REQ `risk-assessment.md` evidence |
| `devaudit-configure` | Repo-settings guide | 0, and after any `devaudit update` | Uses `devaudit doctor` to find where `sdlc-config.json` disagrees with how the repo really deploys, runs CI and gates releases on its tests, explains the evidence, applies each confirmed change through `devaudit configure` (validated), asks the operator to set secrets through `devaudit configure secret`, regenerates with `devaudit update`, and opens a fix PR. See [`configure.md`](./configure.md#the-devaudit-configure-skill). |

## Fleet operator (this repo only, never synced)

| Skill | Role | Runs from | What it produces |
| --- | --- | --- | --- |
| `fleet-doctor` | Fleet drift auditor | `DevAudit-Installer` (operator's own checkout, with sibling consumer repos on disk) | Sweeps every active consumer via `devaudit doctor --json`, classifies each finding as framework-origin (raised as an issue in `devaudit`/`DevAudit-Installer`) or consumer-drift (fixed in place — hotfix, Lightweight-path housekeeping, or postponed into the consumer's next tracked REQ bundle; this is unrelated to *release* deferral, see [`fleet-doctor.md`](./fleet-doctor.md)) |

`fleet-doctor` lives at `.claude/skills/fleet-doctor/` in this repo, not under `sdlc/files/_common/skills/` (the synced-template pool) — that's what keeps `devaudit update` from ever copying it into a consumer, where it would have no siblings to audit. See [`docs/fleet-doctor.md`](./fleet-doctor.md) for the full walkthrough.

## How the model works

- The stage docs own when a skill is needed.
- The skill owns how that work is executed.
- `devaudit update` syncs the skills into a consumer repo's `.claude/skills/`.
- Claude Code gets the deepest integration because it can auto-discover and auto-fire skills.
- Other agents still use the same SDLC, but consume the rules through `INSTRUCTIONS.md` and the synced workflow docs instead of a native skill runtime.

## Skill family structure

There are three practical groups:

| Group | Skills | Purpose |
| --- | --- | --- |
| Orchestration | `sdlc-implementer` | Owns workflow routing, checkpoints, and end-to-end lifecycle control |
| Execution specialists | `e2e-test-engineer`, `e2e-test-data`, `e2e-ci-reliability`, `ci-cycle-time`, `governance-doc-author` | Own bounded procedural work that the orchestrator delegates |
| SoT-alignment family | `requirements-aligner`, `adr-author`, `risk-register-keeper` | Keep the persistent source-of-truth documents aligned with the change and emit per-REQ traceability artifacts |
| Repo configuration | `devaudit-configure` | Keeps `sdlc-config.json` (deploy host, production URL, custom deploy, runner, CI keys, test tiers, E2E release gate) in line with the repo, through the validated `devaudit configure` CLI |

## When to use which skill

- Use `sdlc-implementer` when the work is a tracked `REQ-XXX` change and needs the full SDLC path.
- Use `e2e-test-engineer` when the work involves end-to-end, authenticated-flow, screenshot, or visual-regression testing.
- Use `e2e-test-data` when the tests need seed data, fixtures, test accounts or teardown, when a seed is out of date, when tests leave data behind, or when `devaudit doctor` reports a `test-data` finding.
- Use `e2e-ci-reliability` when a full-regression run fails a different, unrelated spec each time, when isolated reruns of "failing" specs pass clean, or when the regression tier has grown large enough that sharding is worth considering — not for authoring test content. A fix it applies (sharding, warm-up) is made durable via `e2e/ci-reliability/regression-run.sh`, a fixed-path hook `e2e-regression.yml` invokes if present (devaudit-installer#928) — never as a hand-edit or `.devaudit-patches` entry against the generated workflow.
- Use `ci-cycle-time` when CI or a pull request is slow ("CI is slow", "why did this PR take so long", "queue time", "how do we shorten releases", "review our pipeline") or `devaudit doctor` reports a `ci-cycle` finding. It only measures and recommends; the chosen changes go through `devaudit-configure` or `e2e-ci-reliability`. Not for a spec that fails or flakes.
- Use `governance-doc-author` when a project needs or refreshes governance evidence rather than code.
- Use `devaudit-configure` when `devaudit doctor` reports a `deploy-host`, `production-url`, `custom-deploy`, `ci-runner`, `e2e-release-gate` or `test-tiers` finding, when the team wants a different tier to gate the release PR, when the project deploys somewhere other than what onboarding recorded (Vercel, AWS, self-hosted), or when a CI setting such as the runner needs to change. It never edits `sdlc-config.json` or workflows by hand and never handles secret values.
- Use the SoT-alignment family when the requirement changes product requirements, architecture decisions, or risk posture and the persistent documents must stay truthful.

## `sdlc-implementer` sub-flows worth knowing before they fire

These aren't separate skills — they're named, independently-triggerable mechanisms inside `sdlc-implementer` that an operator can otherwise be surprised by mid-REQ:

- **Headless (delivery run) rules** (devaudit-installer#1273; delivery runs are parked, the portal no longer starts them) — when the prompt says `This is DevAudit delivery run <id>` (or the issue carries a `DevAudit-Run: <id>` line) nobody is in the session: only tracked work is taken, a spec that needs splitting fails the run, every question is answered by the issue body or recorded as an assumption, the run reports its phases with `devaudit delivery report` and stops at "awaiting approval", and it never force-pushes, touches branch protection or secrets, or approves. See [`delivery-runs.md`](./delivery-runs.md).
- **Requirements gap flow** (devaudit-installer#212) — when `sdlc-implementer` (or a delegated skill) discovers an acceptance criterion is untestable, ambiguous, or missing entirely (not just "buggy"), it doesn't file a defect — it returns a 3-option resolution to the operator: accept the gap, amend the ACs, or file a follow-up REQ.
- **Scope-expansion halt gate** (devaudit-installer#171) — fires on *any* out-of-scope request while a REQ is active, in any phase. If you ask for something unrelated mid-implementation, the skill halts and asks how you want to reconcile it with the in-flight work, rather than silently expanding scope.
- **Tracking a long-running REQ across sessions** — the skill maintains a "LAST STEP / NEXT STEP" sticky comment on the issue plus a driver tag (`[Skill driving]` / `[Native agent driving]` / `[Operator driving]` / `[Blocked]`) on every status update. This is the primary way to tell what state a REQ is in without re-reading the whole thread — check the sticky first.
- **`Bundles: #A, #B`** — the structural trigger phrase for opting multiple REQs into one shared branch/PR/release. See [`docs/change-workflows.md`](./change-workflows.md) for the behavioral contract (lineage, atomic approval); this is just the syntax that turns it on.

- **Stage 3 sign-offs in one reply** (devaudit-installer#1200, #1211, #1212) — at Phase 3 step 5d, before the evidence commit, the skill lists every pending `## Operator sign-off` block in `srs-alignment.md`, `architecture-decision.md`, `risk-assessment.md` and `e2e-scope-decision.md` and asks once: `approved`, `updated and approved`, or a list of changes. It records your GitHub login and name, never its own, and only on that reply. A conditional box that does not apply (one of `adr-author`'s "If ADR:" / "If no-ADR:" pair) is marked `- [~]`. `scripts/check-operator-signoffs.sh REQ-XXX` shows what is pending. See [Phase 3](../sdlc/files/_common/skills/sdlc-implementer/SKILL.md).
- **The SDLC configuration at plan approval** (devaudit-installer#1247) — at Phase 1 step 11, before any code is written, the skill runs `scripts/show-sdlc-config.sh <RISK>` and prints a "What happens when" block from `sdlc-config.json`: who approves, what blocks the release PR, what runs after deploy and on a schedule, whether the UAT-environment check and the human UAT pack apply to this change and who runs the pack, where it deploys, which standards. It is printed for every risk class and is a pause for HIGH and CRITICAL (or with `--require-plan-approval`; `--confirm-config` makes it a pause for every class). The operator can answer `change <key> to <value>`; the skill runs `devaudit configure set` (previewed with `--dry-run`) and prints the block again. Nothing changed here alters the portal's own gates; `approval.mode` is the one key `configure` also writes to the portal, with a project-admin credential.
- **The human UAT pack** (devaudit-installer#1198, #1215) — at Phase 3 step 3c, for a REQ that needs it (`uat.human_pack`: `risk`, the default, means MEDIUM risk and above), the skill writes `uat-briefing.md` and `uat-test-procedure.md` and copies `uat-execution-record.md` for the tester. The tester's completed record lands on the integration branch before UAT approval. With `uat.mode: auto` the agent executes the procedure on the UAT environment in Phase 4 step 4a, stores per-step evidence under `compliance/evidence/REQ-XXX/uat/` and fills the record (front matter `execution_mode: agent_executed`); a named independent human reviews and signs, and the agent never records UAT in the portal (devaudit-installer#1246). Templates: [`references/`](../sdlc/files/_common/skills/sdlc-implementer/references/).
- **The Phase 5 failed-execution hand-off** (devaudit-installer#1199) — after the production deploy, an execution that failed or timed out and has no resolution blocks "Mark as Released". The skill posts a fixed message: the executions, the resolution to choose ([decision table](../sdlc/files/_common/skills/sdlc-implementer/references/phase5-triage-decision-table.md)), the git steps, the portal step and the order ([template](../sdlc/files/_common/skills/sdlc-implementer/references/phase5-triage-handoff.md.template)).
- **The UI-change regression sweep** (devaudit-installer#1199) — at Phase 2 step 5c, for a change to UI-facing files, the skill greps all of `e2e/` for each changed or removed label, selector or route and runs the `regression` project once before the release PR, recording both under `## UI regression sweep` in `test-execution-summary.md`. See [`e2e-test-tiers.md`](./e2e-test-tiers.md#ui-change-regression-sweep-devaudit-installer1199).

## See also

- [`sdlc/SKILLS.md`](../sdlc/SKILLS.md) for the canonical skill contract and current trigger catalog
- [`docs/adding-a-skill.md`](./adding-a-skill.md) for skill authoring
- [`docs/change-workflows.md`](./change-workflows.md) for when the orchestrator is used and when the lightweight path applies
- [`docs/fleet-doctor.md`](./fleet-doctor.md) for the operator-only fleet-wide drift audit

## Required-gate failure triage (devaudit-installer#1016)

`sdlc-implementer` Phase 4 step 5a halts `[Blocked]` on a failing required check on the release PR and offers exactly two paths, fix or accept with a documented exception (never automatic). `e2e-test-engineer` Phase 6 produces the `## E2E failures & triage` rows and drafts the accepted-exception record only when the operator chose Accept. The record template ships in `sdlc-implementer/references/`. See [e2e-test-tiers.md](e2e-test-tiers.md#when-a-tier-fails-fix-or-accept-devaudit-installer1016).
