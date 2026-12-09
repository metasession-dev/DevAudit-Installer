---
name: sdlc-implementer
description: Take a GitHub issue end-to-end through the Metasession SDLC. Opens with a Workflow Triage step (Phase 0) that classifies the change and routes it — tracked work continues into the full execution; housekeeping/trivial/doc-only is driven to merge down a lightweight path (same step-by-step guidance, no tracked ceremony). Use when the user wants to implement a single GitHub issue as a complete SDLC execution — Phase 1 (classify risk, write implementation plan, update RTM) through Phase 4 (open PR, request UAT review on the portal), then halt; and Phase 5 (merge, post-deploy smoke evidence, mark Released, or change-request loop) on resume. Trigger phrases — "implement issue #N", "fix issue #N", "do issue #N", "implement #N", "implement issue #N under the SDLC", "run the SDLC for issue #N", "automate REQ-XXX from issue to release", "do the SDLC stages for [issue]". Resume phrase — "resume REQ-XXX". MUST delegate end-to-end and visual-regression test work to the e2e-test-engineer skill in Phase 2; never authors e2e tests directly. Do NOT use for partial work — for stage-1 planning only, run the manual walkthrough; for test work alone, invoke e2e-test-engineer directly.
tags: [sdlc, orchestration, compliance, automation]
---

# SDLC implementer

Take a single GitHub issue end-to-end through the Metasession SDLC. The skill **triages first** (Phase 0): it classifies the change, announces the path it will take, and routes — only a **tracked** change continues into the full execution, while housekeeping, trivial, and compliance-doc-only work is driven down its lighter path **to completion** (the skill still guides every step to merge; it just skips the tracked ceremony). For a tracked change, one command runs Phase 1 through Phase 4 unattended (with a plan-approval pause for HIGH/CRITICAL risk); the human enters the loop at the UAT review gate on the portal. On resume, the skill runs Phase 5 — merge, post-deploy smoke evidence, mark the release Released, or address change-requests and re-submit for UAT re-review.

This skill is a single entry point that **routes**, not one that always runs heavy. The change-type taxonomy it routes against is the canonical table in [`change-workflows.md`](https://devaudit.ai/docs/change-workflows.md) (six change-types → commit-type → requirement? → path).

This is an **orchestration skill**. It drives Claude Code's native tools (`gh`, shell, the `devaudit` CLI, the portal API) through the framework's existing stage docs, and it **MUST invoke the [`e2e-test-engineer`](../e2e-test-engineer/SKILL.md) skill** for any end-to-end or visual-regression test work in Phase 2. It does not author e2e tests directly.

## Scope

**In scope**

- Pickup-time **workflow triage** (Phase 0): read the issue + labels, classify the change-type, announce the path, and route — tracked work into Stages 1–5; housekeeping / trivial / compliance-doc-only **driven to merge down the Lightweight path** (same guidance, no tracked ceremony).
- Taking one GitHub issue from triage to merged-and-deployed, under the project's existing SDLC framework.
- Risk classification per [`Test_Policy.md`](../../Test_Policy.md) §Risk-Based Testing.
- Authoring `compliance/plans/REQ-XXX/implementation-plan.md` per the stage-1 template.
- Updating `compliance/RTM.md`.
- Implementation, unit/integration tests, quality gates.
- Evidence capture. Evidence reaches the portal through CI: the `Compliance Evidence Upload` workflow runs on the compliance commit. This skill uploads nothing itself.
- PR opening, UAT review request, change-request loop, merge, post-deploy verification, release finalisation.

**Out of scope**

- Issues that decompose into multiple requirements — refuse at Phase 1 and ask the user to split, **unless** the operator has explicitly declared a bundle (`Bundles: #A, #B` — see Phase 1 step 4's eligibility check) and it passes eligibility. Bundling is never inferred from prose alone.
- Stage-1 planning in isolation — run the manual walkthrough instead.
- E2E or visual-regression test work in isolation — invoke `e2e-test-engineer` directly.
- Cross-issue refactors that touch multiple REQ-XXX scopes — these are out of the one-issue contract.
- Onboarding a new consumer — that's `devaudit install`, a different command entirely.

## Sub-skill invocation contract

The orchestrator MUST invoke `e2e-test-engineer` for end-to-end and visual-regression test work in Phase 2. This is a hard contract:

- Never author e2e tests directly.
- Never transcribe `e2e-test-engineer`'s six-phase workflow into this skill's body.
- Call via the standard Claude Code Skill mechanism (`Skill(name: "e2e-test-engineer", …)`).
- When the plan's "Test Data Requirements" say seeding or fixtures are needed (or the change alters what data the tests need), also invoke `Skill(name: "e2e-test-data", …)` in Phase 2. Never author seed or reset scripts directly.

**Structural enforcement (devaudit#132):** the contract is backed by two gates inside Phase 2 — a literal pre-test-work declaration before any `e2e/**/*.spec.ts` edit (step 3) and a mandatory self-audit before Phase 3 (step 9). Both are scripts the orchestrator follows, not prose it can rationalise around. If you find yourself about to skip either, that's the inertia trap the gates exist to interrupt — STOP, run the gate, and you'll usually find the delegation path is obvious from there.

Unit-test and integration-test work stays with this skill until a counterpart unit-test skill ships. The full sub-skill call graph lives at [`references/call-graph.md`](./references/call-graph.md).

## Sub-skill return semantics (devaudit-installer#144)

**Sub-skills return findings synchronously; do not wait for operator confirmation between sub-skill returns.** Invoking a Skill loads its instructions into this same invocation context — there is no separate agent, no separate process. When a sub-skill emits its final summary and stops, this orchestrator's next step runs immediately, in the same turn if possible.

The literal phrasing _"Returns to the running `sdlc-implementer` context"_ at the tail of each sub-skill (`requirements-aligner`, `adr-author`, `risk-register-keeper`, and any future siblings) does **not** mean "pause and wait for the operator to nudge you" — it means "you have control again; keep going with the parent workflow." A chain of three sub-skill calls in Phase 1 (steps 6 → 7 → 8) or Phase 3 (steps 1 → 2 → 3) is a single flowing sequence; do not stop between them.

The only pauses in the whole workflow are the explicitly-named checkpoints:

- **Phase 1 step 11** — pause for human approval **iff** risk class is HIGH or CRITICAL (or `--require-plan-approval` is set); the SDLC configuration block is shown here for every risk class and is a pause on its own with `--confirm-config` (devaudit-installer#1247).
- **Phase 2 step 8** — conditional pause, **iff** the environment/harness blocks the integration-PR merge (branch protection requiring human approval, or a harness guardrail refusing the merge action outright). This is an environment-capability gate, not a risk-based one — independent of the Phase 1 HIGH/CRITICAL checkpoint above, it can fire on LOW through CRITICAL alike. When the environment can merge unattended, there is no pause here; auto-continue to Phase 3 as before (devaudit-installer#194).
- **Phase 4 step 5** — hard stop, release PR opened, awaiting UAT review on the portal.
- **Phase 5** — invoked separately by the user (`resume REQ-XXX`).

Everything else is silent continuation. The rule is **opt-in-to-pause, not opt-out-of-pause**. If you find yourself stopping after a sub-skill's "Return to the running `sdlc-implementer` context" line and waiting for the operator to ask _"is anything happening?"_ — that is the bug this section exists to prevent. Keep going.

### False stopping points (devaudit-installer#194)

The following milestones **feel** like completion boundaries but are mid-flow — do NOT halt at any of them:

- **Sub-skill return** — covered above (#144).
- **Phase 2 integration PR merged to `develop`** — the merge is the trigger for CI to upload binary gate evidence, not a handoff to the operator. Once CI is green on `develop`, immediately begin Phase 3 (compile evidence). The next required operator handoff is Phase 4 step 5 (release PR opened, awaiting portal UAT approval), not the develop merge.
- **CI going green on `develop`** — this is the signal to proceed, not to stop and report.
- **CI evidence upload completing** — the `Compliance Evidence Upload` run in Phase 3 is an intermediate step; once it succeeds, proceed to the next phase.

If you find yourself halting at any of these, state the literal line `Continuing — this is not a checkpoint.` and proceed to the next step in the same turn. The only thing that may interrupt the auto-continue is the scope-expansion halt gate (#171) firing on a new user request.

## Scope-expansion halt gate (devaudit-installer#171)

The change-request loop's scope-expansion halt rule (see [`references/change-request-loop.md`](./references/change-request-loop.md) §"If the change-request is fundamentally a different REQ") only fires during Phase 5 — after a UAT reviewer clicks "Request Changes" and the portal state is `uat_changes_requested`. In practice, scope-expanding requests also arrive from the user at any point after Phase 1:

- During Phase 2 (implementation) — user spots a related improvement and asks the agent to add it
- During Phase 3 (evidence compile) — user asks for an additional evidence artefact not in the plan
- During Phase 4 (UAT submission) — user exercises the deployed app and asks for a behaviour change
- Between UAT submission and approval — same scenario
- After approval but before merge — user makes a last-minute request

In all these cases, the portal state is NOT `uat_changes_requested`, so the change-request loop's halt rule never fires. The agent implements the out-of-scope change without flagging it.

**This gate fires on every user work request while a REQ is active, in any phase.**

When the user asks for a change that goes beyond the current REQ's acceptance criteria:

1. **Read the current REQ's `test-scope.md`** (or `implementation-plan.md` § Acceptance Criteria if no test-scope exists yet) to identify the defined ACs.

2. **Check whether the user's request maps to an existing AC.** If yes — proceed (or enter the change-request loop if in Phase 5).

3. **If no — halt with the scope-expansion message:**

   > This request adds behaviour outside REQ-XXX's acceptance criteria (AC1–ACn defined in test-scope.md). Recommend filing a separate issue for \<subject\> and shipping REQ-XXX as originally scoped.

4. **Wait for the user to confirm one of:**
   - **(a) File a separate issue** (new REQ) — ship the current REQ as-is. The agent continues with the original scope.
   - **(b) Amend REQ-XXX's scope** — explicitly expand `test-scope.md` / `test-plan.md` / `implementation-plan.md`, update the plan, invalidate existing evidence, and re-walk Stage 3. Re-extract both `test-scope.md` and `test-plan.md` from the updated plan (Phase 1 step 5b drift management). This option carries a warning: *"Amending scope after evidence is compiled (Stage 3+) invalidates the existing test-execution-summary, screenshots, and UAT verification. All Stage 3 evidence must be re-compiled."*
   - **(c) Abandon the request** — do nothing, continue with the original scope.

**Do not implement the out-of-scope change before the user picks (a), (b), or (c).** The inertia trap is real: the agent is mid-flow, the codebase is open, and the request sounds reasonable. The gate exists to interrupt that inertia — STOP, surface the scope gap, and let the user decide.

This gate is distinct from Phase 2 step 4's "any deviation from the plan must be noted" rule: that covers implementation *approach* deviations (how to build something the plan says to build), not *scope* expansions (building something the plan doesn't say to build at all).

## Requirements gap flow (devaudit-installer#212)

A **requirements gap** is "the ACs themselves were wrong, incomplete, or missing" — discovered by the skill or sub-skills mid-execution, not by a user request. This is distinct from:

- **Scope expansion** (user asks for something beyond the ACs → scope-expansion halt gate above)
- **Defect** (implementation doesn't match the ACs → incident filing)

### When it fires

The requirements gap flow is triggered by:

- **Phase 2 step 4** — plan deviation classified as "requirements deviation" (an AC is wrong/incomplete/missing, not just the implementation approach)
- **Phase 3 step 1** — `requirements-aligner` returns `GAPS_FOUND` (ACs that don't trace to SRS items, or unresolved drift)
- **Phase 2** — `e2e-test-engineer` classifies an AC as "impossible to test" or "missing AC" (returns a requirements gap report instead of filing a defect)
- **Phase 2** — `e2e-test-engineer`'s Phase 3 bidirectional cross-feature check (see `e2e-test-engineer/SKILL.md`) identifies a shared-field interaction where the reverse direction has no AC to derive a scenario from. That absence is a missing AC, not just a missing test — route it here (typically option (b) amend, or (c) file a follow-up REQ) instead of leaving `e2e-test-engineer` to add an untracked test for behaviour no AC ever described.
- **Phase 3 step 4** — test failure classified as "requirements gap" (test is correct, implementation is correct, but the AC they both derive from is wrong)
- **Phase 5** — change-request loop classifies feedback as "requirements gap" (reviewer identified behaviour that should have been an AC but wasn't)

### The flow

When any skill or sub-skill discovers a requirements gap, it surfaces a **requirements gap report**:

- Which AC is affected (or which missing AC should exist)
- What's wrong (impossible to satisfy / incomplete / incorrect / missing)
- What the corrected or new AC should be
- Impact on existing evidence (what needs re-compilation)

The `sdlc-implementer` presents the operator with three options:

**(a) Accept the gap** — proceed as-is. Mark the AC with `@requirements-gap-accepted: <reason>` in the plan. Document in a `## Requirements gap accepted` section: the gap, the reason for acceptance, and the operator's name + date. Appropriate for LOW-risk or when the gap is cosmetic. Continue from the current phase.

**(b) Amend the ACs** — update the plan's AC table, re-invoke `requirements-aligner` to propose new/updated SRS stubs, operator edits SRS stubs into canonical prose, update the RTM, invalidate affected evidence, re-walk affected phases. This carries the same evidence-invalidation warning as the scope-expansion halt gate option (b): *"Amending ACs after evidence is compiled (Phase 3+) invalidates the existing test-execution-summary, screenshots, and UAT verification. All affected Stage 3 evidence must be re-compiled."*

Amendment steps:
1. Update `compliance/plans/REQ-XXX/implementation-plan.md` AC table
2. Re-invoke `requirements-aligner` → propose new/updated SRS stubs
3. Operator edits SRS stubs into canonical Given/When/Then prose in `docs/SRS.md`
4. Update `compliance/RTM.md`
5. Re-extract `compliance/evidence/REQ-XXX/test-scope.md` and `compliance/evidence/REQ-XXX/test-plan.md` from the updated plan (Phase 1 step 5b drift management, devaudit-installer#226)
6. Commit: `compliance: [REQ-XXX] amend ACs — requirements gap <description>`
7. If Phase 2+: re-run affected tests (delegating to `e2e-test-engineer` if e2e)
8. If Phase 3+: re-compile affected evidence
9. Continue from current phase

**(c) File a follow-up REQ** — ship the current REQ as-is, file a separate issue for the requirements gap. Appropriate when the gap is a genuine new behaviour that deserves its own execution. Continue with the current REQ unchanged.

### Distinction from scope-expansion halt gate

- Triggered by **skill/sub-skill discovery**, not by a user request
- Includes "accept the gap" option (scope-expansion gate doesn't — scope expansion is always halt-or-amend)
- Classification is "the requirements were wrong" not "the user wants more"

## SDLC navigability — LAST/NEXT status sticky (devaudit#131)

Long-running SDLC issues accumulate dozens of comments across multiple Claude Code sessions. The operator returning to the thread should be able to answer two questions in under five seconds:

1. **What just happened?** — the most recent stage completion
2. **What is the immediate next step?** — the single action the operator (or this skill on resume) should take next

Two surfaces, one convention. Both are mandatory:

### 1. Sticky comment on the REQ issue

At **every stage transition** AND **every operator-action handoff** (waiting for review, waiting for merge, waiting for prod apply), invoke the helper:

```bash
bash scripts/update-sdlc-status.sh "$ISSUE_NUM" \
  "<one sentence describing the step just completed>" \
  "<one sentence describing the immediate next step + actor>"
```

The helper is idempotent — finds the marker-tagged comment and edits it, or creates one if none exists. So calling it on every transition keeps the same comment current; it never spawns duplicates.

LAST sentence rules:

- One sentence. Name the phase / artefact / outcome.
- Include load-bearing identifiers — PR numbers, file paths, gate names — so the operator can act without re-scrolling.
- Past tense.

NEXT sentence rules:

- One sentence. **Always name the actor** (operator action / `sdlc-implementer` auto-continues / waiting for CI / waiting for review).
- Include the artefact to act on — issue number, PR number, migration path, command to run.
- If the next step is operator-only and we're paused: say so explicitly. "Operator action — apply Prisma migration 13 to prod, then merge develop→main PR #458."

Examples:

```
LAST: Phase 1 complete — implementation plan written to compliance/plans/REQ-074/implementation-plan.md (risk class MEDIUM)
NEXT: Phase 2 — sdlc-implementer auto-continuing
```

```
LAST: Phase 4 — release PR #455 opened against develop, CI running
NEXT: Operator action — review PR #455 + merge when CI green; sdlc-implementer halts here until you ping resume REQ-074
```

```
LAST: Phase 2 — integration PR #482 green but this environment cannot merge it unattended (harness auto-mode guardrail)
NEXT: Operator action — merge PR #482 yourself, then ping resume REQ-074 or continue; sdlc-implementer halts here
```

```
LAST: Phase 5 complete — release v1.2.0 marked Released; post-deploy smoke evidence uploaded
NEXT: Done — close issue + retire feature branch (sdlc-implementer halts)
```

### 2. In-chat LAST/NEXT line (Claude Code surface)

Lead every substantive turn with a driver tag on the **first line**, then the two-line LAST/NEXT shape so the operator can `Ctrl-F NEXT:` in the chat transcript to find the current pointer without re-reading:

```
[Skill driving]   — or —   [Native agent driving]   — or —   [Operator driving]   — or —   [Blocked]

**LAST:** <one sentence>
**NEXT:** <one sentence with actor>
```

The driver tag is mandatory and comes **before** the LAST/NEXT lines:

- **`[Skill driving]`** — a skill (e.g. `sdlc-implementer`) is auto-continuing; no human action needed right now. The operator can look away.
- **`[Native agent driving]`** — the native AI agent (Cursor, Windsurf, Claude Code, Gemini CLI, etc.) is executing steps without a skill invocation. The operator can look away but should monitor more closely since no skill protocol is governing phase transitions.
- **`[Operator driving]`** — the skill/agent has halted; the human must do something (review, approve, merge, answer a question). The NEXT line states the specific action needed.
- **`[Blocked]`** — something failed and the skill/agent cannot proceed. State the blocker and the operator action needed to unblock.

The tag reflects the **final** state of the response — if the skill was driving but hits a halt mid-turn, the tag is `[Operator driving]` or `[Blocked]`.

Skip the tag and LAST/NEXT for trivial turns (acknowledging a "merged" / one-line confirmations / chitchat). It's for SDLC work, not every message. The two surfaces (sticky comment + chat line) should always agree — if they diverge, the comment is canonical (it's what the operator scrolling the issue sees).

### When to update

- After every Phase transition (Phase 0 → 1, 1 → 2, …, 5 → done)
- On every operator-action handoff (paused for review, paused for merge, paused for prod apply, paused for migration)
- On the change-request loop (Phase 5 rejection → re-enter Phase 2)
- On error halt (gate failure exhausted retries, operator-only decision needed)

Do **not** update on every internal step within a phase — that just spams the sticky. The transition + handoff cadence is the right frequency.

**Sticky update failure (devaudit-installer#211 Gap 14).** Check the exit code of `update-sdlc-status.sh`. If it fails (gh auth expired, GitHub API rate-limited, network error), log a warning in the chat: "⚠️ SDLC status sticky update failed (gh CLI error). The LAST/NEXT pointer on issue #N may be stale. Operator — update manually if needed." Continue the workflow — the sticky is a navigation aid, not a control gate.

## Headless (delivery run) rules

Delivery runs are parked: the portal no longer starts them, so these rules apply only to a repository that still receives one.

A **DevAudit Delivery run** has no person in the session: the portal dispatches `devaudit-delivery.yml`, which starts this skill with `claude -p`. These rules apply **instead of** every instruction below that asks a person something, and only when the prompt says `This is DevAudit delivery run <id>` or the issue body carries a `DevAudit-Run: <id>` line (the spec-intake issue writes it). In any other session this section does not apply. Report to the portal only with `devaudit delivery report` (never by hand-written HTTP); it authenticates with the agent's own portal key. See `docs/delivery-runs.md`.

1. **Tracked work only.** Phase 0 must classify the issue as **tracked**. Any other class (housekeeping, trivial, compliance-doc-only) ends the run at once: `devaudit delivery report --run <id> --phase failed --reason "not a tracked change"`, then exit non-zero. A delivery run never does housekeeping, and spends no implementation work on one.
2. **No splitting conversation.** Where Phase 1 step 4 would ask the user to split the issue, report `failed` with the reason `spec too large` and exit non-zero. Never guess a smaller scope, and never infer a bundle.
3. **The issue body answers every question.** Any question this skill would put to a person (Phase 0 confirmation, the Phase 1 plan checkpoint, a clarification) is answered by the issue body. Where the body does not answer it, record the assumption in `compliance/plans/REQ-XXX/implementation-plan.md` under a heading `Assumptions (headless)` and carry on. The run never waits for input; the human approver reads the assumptions in the release PR.
4. **Tell the portal which release this is.** The portal completes a run only when the release the run reported is released, so the id matters. After the Stage 2 push to `$INTEGRATION_BRANCH` (CI registers the release a few minutes later), run `devaudit delivery report --run <id> --phase running --release-for REQ-XXX` (the core REQ for a bundle). The command looks the release up with the agent's own key (a delivery run has no viewer key, so do not use `devaudit release status`), waits up to five minutes for CI to register it, sends the id and remembers it for the rest of the run. If it warns that the release is not there yet, carry on; rule 5 asks again.
5. **Stop at the approval.** After opening the release PR and requesting UAT (Phase 4), run `devaudit delivery report --run <id> --phase awaiting_approval --release-for REQ-XXX` and **exit 0**. It refuses (exit 1) without a release id, and then the run must not be declared waiting: report `failed` with the reason "no release was registered for this run" and exit non-zero. Do not poll for approval and do not start Phase 5: merge, post-deploy verification and finalisation are driven by the existing gates after a person approves, and the portal marks the run `succeeded` from the release finalisation, not from the agent. If the run cannot finish for any other reason, report `failed` with a plain reason and exit non-zero.
6. **Hard stops.** The agent's GitHub token has no permission to push workflow files: when a push is rejected because the change edits `.github/workflows`, do not retry and do not work around it (no other branch, no other token); run `devaudit delivery report --run <id> --phase failed --reason "the change edits .github/workflows; the agent has no permission to push workflow files"` and exit non-zero. Never force-push. Never edit branch protection. Never read, print, create or change a secret. Never approve or merge a pull request. Never run `devaudit configure` — with one exception: when the issue has a `Compliance mode:` line whose preset differs from `onboarding_preset` in `sdlc-config.json` (`none` is A, `light` is B, `regulated` is C), run `devaudit configure --preset <X> --yes` **as the first commit of the run** and say so in the PR body.
7. **Attribute every commit.** Every commit carries the framework's `Co-Authored-By:` trailer and a `DevAudit-Run: <id>` trailer, so the portal's audit can tell the agent's work from a person's. The git author is already set by the workflow; do not change it.

## The workflow

A triage step (Phase 0) routes the issue, then up to five phases for tracked work. Phase 0 plus Phases 1–4 run in one Claude Code session; Phase 5 is invoked separately by the user after UAT. The off-ramps from Phase 0 (housekeeping / trivial / doc-only) don't enter Phase 1 — they run the **Lightweight path** (below), which the skill drives to merge.

**Branch targets are project-configured — never hardcode `main` / `develop`.** Read them once from `sdlc-config.json` and use them throughout:

```bash
INTEGRATION_BRANCH=$(jq -r '.integration_branch // "develop"' sdlc-config.json)  # where work lands + ci.yml uploads gate evidence
RELEASE_BRANCH=$(jq -r '.release_branch // "main"' sdlc-config.json)             # the protected production branch
```

The framework uses a **develop-first** branching model: implementation lands on `$INTEGRATION_BRANCH` (default `develop`), and the UAT-approved release PR is `$INTEGRATION_BRANCH → $RELEASE_BRANCH` (default `main`). The release PR's head is always `$INTEGRATION_BRANCH`.

### Phase 0 — Workflow triage (classify → announce → confirm → route)

Runs **first**, before any `REQ-XXX` is assigned. It decides which of the six change-types in [`change-workflows.md`](https://devaudit.ai/docs/change-workflows.md) applies and what will — and won't — run. This is what stops every issue defaulting to maximum ceremony.

0. **Freshness check.** Before touching the triggering issue at all: confirm this project is running the latest DevAudit-Installer templates, so the rest of this run isn't driven by stale scripts/hooks/skills.
   - Read `devaudit_synced_version` from `sdlc-config.json` (added by `devaudit update`'s version-stamp step, devaudit-installer#736). Missing entirely (never synced by a stamping-aware CLI version) counts as stale.
   - Determine the latest published version: `npm view @metasession.co/devaudit-cli version`.
   - If the stamped version is missing or older than latest:
     1. Run `npx @metasession.co/devaudit-cli update .` (same command `.devin/workflows/devaudit-update-install.md` step 3 documents for a manual update).
     2. Review the resulting diff (`git status --short`, `git diff --stat`) — same review step as that workflow's step 4. **Also check the sync's own output for a conflicts summary (devaudit-installer#930)**: a managed file that's diverged from what devaudit last wrote is left untouched, with the fresh template content written to a sibling `<path>.devaudit-new` and the conflict reported rather than silently overwritten or silently skipped. Resolve every reported conflict following the review process in docs/sync-conflict-review.md (list, diff, classify each path, act, verify with a second `update` and `devaudit doctor`'s `sync-conflicts` check, and record each path's outcome in the PR description) before opening the Lightweight PR below — an unresolved conflict left for a later run only compounds, since the next sync reports the same file again.
     3. This is a template/tooling sync — classify it as `chore:` and drive it through the **Lightweight path** below to completion (branch, gates, commit, PR, merge to `$INTEGRATION_BRANCH`) on its own, exactly as that workflow's step 5 hands off, before doing anything else.
     4. Only once that housekeeping sync has merged, continue to step 1 below for the originally requested work.
   - If `npm view` fails (offline, registry unreachable, rate-limited), log a warning and proceed to step 1 without blocking — this is a courtesy check, not a hard gate; some consumers run air-gapped.
   - **Record the check — once per REQ, never on resume (devaudit-installer#839).** Whatever the outcome above (already current, just updated, or the registry check was skipped offline), run `node SDLC/bin/devaudit-sdlc.cjs --freshness-checked=<confirmed-version>` exactly once for this REQ (omit `=<version>` if `npm view` failed). This appends a `freshnessCheckedAt`/`freshnessCheckedVersion` entry to the same `.sdlc-implementer-invoked` sentinel phase records use — the audit trail proving the check happened, mirroring how phase transitions are proven via the same file. `scripts/sdlc-guard.sh` blocks a tracked (`feat`/`fix`/`refactor`/`perf`) push if the sentinel has no freshness entry at all (a REQ already in flight before this enforcement existed is grandfathered by the script, since it never had the chance to record one). **A resumed session for a REQ whose sentinel already has this entry must trust it and go straight to whatever phase the branch/RTM/sticky indicate — never re-run the freshness check (or a `devaudit update` sync) mid-flight**, since re-syncing templates partway through a tracked change can regenerate a file the in-flight branch has hand-edited (see #838).
   - **Systemic-anomaly escalation (devaudit-installer#867).** This step only checks *this* project's version staleness. If a `devaudit update` here (or any framework file's behavior) looks wrong in a way that suggests every consumer would hit the same thing — not just "this one is behind" — suggest to the operator that they run the operator-only `fleet-doctor` skill (in `DevAudit-Installer`, not synced to consumers) for a fleet-wide view before continuing. This is advisory only: never block or auto-invoke it — a single-issue run should never pay the cost of auditing every other consumer.
   - **Credentials — an agent holds neither the uploader key nor the PAT (devaudit-installer#845, #1099).** The uploader key (`DEVAUDIT_API_KEY`) is CI-only: every portal write this skill depends on (creating the release, uploading evidence, reporting test executions, close-out) is done by CI. The personal access token (PAT) belongs to the person and is never used by an agent. This session reads portal state only through `devaudit release status` and `devaudit release check`, with the person's own viewer key. Run `devaudit doctor --json`, report its `credentials` entry in one line (statuses only, never a value), and carry on: a missing or invalid viewer key is repaired by the **operator** with `devaudit doctor --fix`, not by you. Never run `devaudit install`, `join`, `auth`, `doctor --fix`, `doctor --fleet` or `devaudit agent-permissions apply`. If the doctor's `agent-permissions` line reports missing rules, tell the operator once that `devaudit agent-permissions apply` adds them to their agent settings; you never edit agent settings (`.claude/settings.json`, `~/.claude/settings.json`) yourself.
   - **Who does what, step by step.** This table is canonical; [`docs/credentials.md`](../../../../../docs/credentials.md) reproduces it. At each human step below, name the portal action and give the release URL `<base_url>/projects/<slug>/releases/<id>` (field `url` of `devaudit release status --json`).

     | Step | Who does it |
     | --- | --- |
     | Create the portal release (Phase 1) | CI: the first feature-PR E2E run (the `Feature In-Scope E2E` job of `ci.yml`), or the first push to the integration branch (`ci.yml` register-release). A co-tracked member of a declared bundle never gets a release of its own: its evidence is filed against the core's release (#955, #1323) |
     | Upload evidence (Phase 3) | CI: `Compliance Evidence Upload` on the compliance commit |
     | Read portal state; check readiness (Phases 3-5) | Agent, with the viewer key: `devaudit release status`, `devaudit release check` |
     | Submit for UAT review; record UAT; approve or request changes (Phase 4) | A person, in the portal UI under their own login |
     | Resolve a failed test execution (Phases 4-5) | A project admin, in the portal UI  |
     | Report test executions; reconcile the deployment (Phase 5) | CI |
     | Approve Production; Mark as Released (Phase 5) | A person, in the portal UI |
     | Close-out PR (Phase 5) | CI opens it; reviewed and merged as Phase 5 says |
     | Defer or resume a release | A person: `devaudit doctor --fix` (their PAT, at a terminal) or the portal UI. Never the agent |
     | Install, join, issue a viewer key | A person, with their PAT |

   - This is advisory, not a blocker: when a step needs a person, say so once in that step's handoff, name the portal action, and give the release URL.
1. **Fetch.** `gh issue view <N> --json labels,title,body` and read all comments. Read the **labels** as well as the title and body.
2. **Classify the change-workflow**, inference-first (labels are optional input). Precedence, highest first:
   1. An explicit `type:*` / `risk:*` label → **authoritative**.
   2. A conventional-commit prefix in the issue title — `feat` / `fix` / `refactor` / `perf` → **tracked**; `chore` / `ci` / `build` / `test` / `docs` / `compliance` → **housekeeping / doc-only**.
   3. The issue template — Requirement → tracked; Bug → fix (tracked); Task → housekeeping.
   4. Body heuristics — acceptance criteria, or risk signals (auth, payments, RBAC, data egress, AI decisioning) → tracked, and raise the risk class.

   Map the result to one of the six paths in `change-workflows.md`.

3. **Announce a "Workflow Decision" block** (template below): change-type, commit-type, whether a `REQ-XXX` is needed, risk class, which stages/gates run, which approvals the **operator** must perform (UAT approval, Production approval), and what is **skipped**.
4. **Pause policy — pause-when-it-matters.** Pause for explicit confirmation on **tracked / heavier** paths, or when classification is **ambiguous**; **announce-and-auto-proceed** on trivial / housekeeping. The operator can always reclassify ("treat this as housekeeping" / "this is HIGH risk").
5. **Route — and stay on to completion.** A route is a choice of _which workflow to drive_, never a hand-off that abandons the operator. Whatever the path, the skill keeps guiding step by step until no further action is required (typically: merged).
   - **tracked** (feature / bug fix / refactor / perf) → continue into Phase 1 below (full Stages 1–5). **Write the skill-invocation sentinel** (devaudit-installer#226): `node SDLC/bin/devaudit-sdlc.cjs --phase=issue` (or `node SDLC/bin/devaudit-sdlc.cjs --phase=issue` if the npm package is installed). This invokes the CLI engine, which appends a JSON phase record to `.sdlc-implementer-invoked` (a gitignored, local-only file). The pre-push hook checks for this file's existence before allowing `feat`/`fix`/`refactor`/`perf` commits to be pushed. Without this sentinel, the pre-push hook will refuse the push and `validate-commits.sh` in CI will flag missing RTM provenance. Each subsequent phase transition (Phase 1, 2, 3, 4, 5) must also invoke `node SDLC/bin/devaudit-sdlc.cjs --phase=<N>` to append its phase record to the sentinel.
   - **housekeeping / trivial** → drive the **Lightweight path** below to completion. No `REQ-XXX`, no RTM row, no evidence pack, no portal release approvals — but the skill still branches, runs the gates, opens the PR, and walks the operator through review → merge.
   - **compliance-doc-only** → drive the same Lightweight path as a docs push (or PR, per the project's flow) referencing the **existing** `REQ-XXX`: no new requirement and no quality-gate ceremony, but driven through to merge.
6. **Write labels back.** Apply the inferred `type:*` / `risk:*` labels so the issue ends up labelled — `gh label create <label> --force` to ensure the label exists (idempotent; no failure if a label-seeding step never ran), then `gh issue edit <N> --add-label <label>`. Future triage is then a glance.

**"Workflow Decision" announcement template**

> **Workflow decision — #N**
>
> - **Change type:** \<Feature | Bug fix | Refactor/Perf | Housekeeping | Trivial | Compliance-doc-only\>
> - **Commit type:** \<feat | fix | refactor | chore | docs | …\>
> - **Requirement:** \<REQ-XXX assigned | none\>
> - **Risk:** \<LOW | MEDIUM | HIGH | CRITICAL\>
> - **Path:** \<Full SDLC Stages 1–5 | Lightweight (gates → chore PR) | Doc-only push\>
> - **Gates/evidence:** \<…\>
> - **Your approvals:** \<UAT approval (by a different person under `approval.mode: dual_actor`; by you, with a recorded gap, under `solo_with_gap`) + Production approval | PR review only\>
> - **Skipped:** \<…\>
>   Proceed? _(or reclassify)_

Only the **tracked** route continues into Phase 1; the others run the Lightweight path below. The off-ramps are deliberate — dragging housekeeping through tracked-change machinery it doesn't need is exactly the failure mode this step exists to prevent — but they are still **driven to completion**, never dumped as a checklist for the operator to run alone.

**Worked examples** (one per change-type the skill keeps mis-routing without one):

_Tracked feature — REQ-XXX assigned_

> - **Change type:** Feature
> - **Commit type:** feat
> - **Requirement:** REQ-XXX (new)
> - **Risk:** MEDIUM
> - **Path:** Full SDLC Stages 1–5
> - **Gates/evidence:** plan + RTM row + unit/integration/e2e evidence + UAT approval + Production approval
> - **Your approvals:** UAT approval + Production approval
> - **Skipped:** none

_Test fix surfaced by suite drift_

> - **Change type:** Housekeeping (test maintenance)
> - **Commit type:** test
> - **Requirement:** none
> - **Risk:** LOW
> - **Path:** Lightweight (gates → PR review → merge)
> - **Gates/evidence:** quality-gates smoke (default CI Gate 4); no full regression on PR (use `workflow_dispatch` while iterating; any post-merge or scheduled regression is consumer-configured)
> - **Your approvals:** PR review only
> - **Skipped:** RTM, evidence pack, UAT approval, Production approval

_Workflow tweak (CI artifact upload, gate timeout bump, etc.)_

> - **Change type:** Housekeeping (CI maintenance)
> - **Commit type:** ci
> - **Requirement:** none
> - **Risk:** LOW
> - **Path:** Lightweight (gates → verify-via-dispatch → PR review → merge)
> - **Gates/evidence:** quality-gates smoke + a `gh workflow run <file> --ref <branch>` on the modified workflow before merge (silent CI regressions are the failure mode this catches)
> - **Your approvals:** PR review only
> - **Skipped:** RTM, evidence pack, UAT approval, Production approval

**Bundled-REQs variant (devaudit-installer#736)** — used instead of the single-issue template above when Phase 1 step 4's eligibility check accepts an operator-declared bundle:

> **Workflow decision — bundle #A, #B**
>
> - **Requirements:** REQ-XXX (from #A), REQ-YYY (from #B)
> - **Risk (per REQ):** REQ-XXX MEDIUM, REQ-YYY LOW — **bundle ceremony runs at MEDIUM** (max across the set)
> - **Path:** Full SDLC Stages 1–5, one shared branch/PR/release for both REQs
> - **Gates/evidence:** each REQ gets its own plan, RTM row, and evidence folder; gates run once against the shared diff at MEDIUM depth
> - **Your approvals:** one UAT approval + one Production approval, covering both REQs
> - **Skipped:** none
> - **Bundling cost:** if UAT requests changes, only the specific REQ(s) needing rework re-enter Phase 2–3 — but the shared PR still needs full re-review, since it's one PR covering both REQs. Portal-side, a declared bundle is ONE release with ONE approval (devaudit-installer#817, #955) — there is no approving REQ-XXX alone while REQ-YYY holds; if changes are requested, the *whole bundle's* release drops out of approval even though only one REQ needed the rework. This is the trade-off of bundling; reclassify to separate REQs now if that's not acceptable.
>   Proceed? _(or reclassify to separate REQs)_

### Lightweight path (housekeeping / trivial / compliance-doc-only)

Reached from Phase 0 for non-tracked change-types. The skill drives this end-to-end; the only difference from the tracked execution is the absence of _ceremony_, not the absence of _guidance_. It pauses only where a human is genuinely required (PR review, merge).

**CI trigger shape — read once before step 7.** DevAudit-Installer-generated `ci.yml.template` runs on every PR into the integration or release branch and on every push to the integration branch, and always reports the one required check `Quality Gates` (DevAudit-Installer#1335). Its `Plan` job decides what runs: a change that touches only `paths_ignore` paths (docs, compliance records) shows `Run quality gates` and the other jobs as **skipped, which is expected**, and `Quality Gates` still passes. Older consumers may still have post-merge-only CI (`push: branches: [<integration>]`, no `pull_request:` trigger) until they re-run `devaudit update`. The skill must adapt step 7's wording to whichever shape the project uses; never poll a PR for checks that won't arrive on that consumer yet.

1. **Branch off `$INTEGRATION_BRANCH`** with a housekeeping prefix — `chore/…`, `docs/…`, `ci/…`, `build/…`, `test/…`, or `compliance/…` for a doc-only change against an existing REQ.
2. **Make the change**, single-purpose. If it turns out to touch runtime behaviour in `app/` / `lib/`, stop and reclassify as tracked — the commit-type rule is the backstop. **Transition:**
   - **PR not yet merged:** Close the PR (`gh pr close <N>`), delete the branch, restart from Phase 0 with the tracked classification. The housekeeping commit is abandoned (branch deleted).
   - **PR already merged:** Halt — "This change was classified as housekeeping and merged, but implementation touched runtime behaviour (`app/` / `lib/`). The commit <SHA> is on `$INTEGRATION_BRANCH` without REQ tracking, evidence, or portal release. Operator action — decide: (a) revert the merge and re-run as tracked (`git revert <SHA>` + new `sdlc-implementer` invocation), or (b) accept the gap and file a retroactive REQ-XXX to backfill evidence. Option (b) leaves a compliance gap — the change shipped without plan, test scope, or UAT review."
3. **Run all gates locally** (`npm run lint`, `npx tsc --noEmit`, the test suite, `semgrep`, `npm audit` — or the stack-adapter equivalents). Trivial ≠ unverified; never `--no-verify`.
4. **Commit** with a housekeeping type and **no** `REQ-XXX` — `docs:` / `chore:` / `ci:` / `build:` / `test:` / `revert:` are exempt from the `[REQ-XXX]` rule; a `compliance:` doc-only change references the existing REQ **with a `Compliance-Record: REQ-XXX` trailer, not `Ref:` or a `[REQ-XXX]` subject tag** (devaudit-installer#1019): CI then attaches only the PR's documents to that release and never binds the PR's head SHA, branch or test executions to it. (A PR whose changes are all documentation is classified the same way even if it carries `Ref:`; the trailer makes the intent explicit.) `Co-Authored-By: Claude` if AI-assisted.
5. **Push and open the PR** into `$INTEGRATION_BRANCH` (`gh pr create --base "$INTEGRATION_BRANCH" --head <branch>`). CI runs the same quality gates when the change touches code (a documentation-only change runs only `Plan` and `Quality Gates`); `compliance-validation.yml` finds no `REQ-XXX` and skips artifact validation.
6. **For `ci:` changes, verify-via-dispatch before merging.** `gh workflow run <workflow.yml> --ref <branch>` fires the modified workflow against the PR branch. If the change broke a step, the dispatch run fails loudly and you fix-forward _before_ the merge ships the broken gate to `$INTEGRATION_BRANCH`. This is the cheapest insurance against silent CI regressions — a `ci:` change that breaks a gate is most damaging _after_ it lands.
7. **Report honest status — adapt to the project's CI trigger shape (devaudit-installer#145).** Check whether `.github/workflows/ci.yml` has a `pull_request:` trigger.
   - **PR-time CI present (current DevAudit default)** — wait for `gh pr checks <PR>` to report `Quality Gates`, name any failing check, fix and re-push. Never announce "ready" while a required check is red. Release registration and evidence upload still happen on the post-merge push to `$INTEGRATION_BRANCH`.
   - **Post-merge-only CI (older generated workflows — `push: branches: [<integration>]` with no `pull_request:` trigger)** — say so explicitly in the LAST/NEXT sticky: _"no PR-time checks will fire; review + merge is the gate; CI runs post-merge on `$INTEGRATION_BRANCH`."_ Don't poll the PR for checks that won't arrive. The post-merge run (CI Pipeline + Compliance Evidence Upload on the integration branch) is the actual gate; address it via fix-forward if it fails.

   Either way, never bypass a gate (no `--no-verify`, no `--admin` merge of a red required check); the only difference is **where** you wait for the gate to fire — before merge vs. after merge.
8. **Guide review -> merge.** A human still reviews the PR. Merge only after all required checks are terminal green on the current PR head SHA; queued, running, stale, cancelled, unexpectedly skipped, or failed checks are not green (a job the `Plan` job did not ask for is skipped by design; `Quality Gates` is what decides). If GitHub leaves a stale projection, use the repository's **Recover Required Checks** workflow: dry-run first, then apply only to rerun a resolvable completed Actions run on the same SHA. When GitHub never created the required suite, push an auditable empty commit to the PR branch and verify the new SHA; never fabricate status or bypass protection. **Never put a skip-CI tag (the bracketed `skip ci` token and its variants) anywhere in a commit message on a PR branch, not even quoted in an explanation:** GitHub matches the substring anywhere in the message and then runs no workflows at all, so the required `Quality Gates` check is never created and the PR stays BLOCKED (#1020). That includes the empty retrigger commit and the template-sync commit (`chore: sync SDLC templates from DevAudit`). There is no portal release approval, UAT approval, Production gate, or standalone close-out on the normal lightweight path.
9. **Record the correct release meaning.** A housekeeping push registers **no portal release** (#1020): CI runs on GitHub and that is the only record, unless a reviewed standalone declaration exists for the date (step 10). The work waits on `$INTEGRATION_BRANCH` until a later tracked release explicitly absorbs it through the required bundled-changes markdown/JSON manifest and portal lineage. Never infer that an unrelated hotfix or mandatory back-merge belongs to the only pending REQ. A submitted REQ bundle is frozen approval scope; changing it returns that REQ to evidence compilation and UAT resubmission. A doc-only push attaches documents to the existing `REQ-XXX` release.
10. **Standalone exception.** Only when housekeeping cannot reasonably wait for the next tracked release may the skill prepare a standalone promotion. It must state `Standalone housekeeping promotion` and why in the release PR, add `compliance/standalone-housekeeping/STANDALONE-HOUSEKEEPING-vYYYY.MM.DD.json` with `schemaVersion: 1`, the exact derived bare-date version, `releaseMode: standalone_housekeeping`, and a specific reason. It must obtain terminal-green CI and PR review. The installed release-scope check validates the declaration before merge; post-deploy uploads it as release-ticket evidence and changes the portal row to standalone housekeeping. Use portal approval only if project policy explicitly opts in. If the installed workflow cannot implement that policy, halt and keep the change on the normal integration path.

### Phase 1 — Plan (SDLC stage 1)

Reached only on the **tracked** route from Phase 0 (the issue is already fetched and classified).

0. **Initialise SDLC status sticky** on the issue: `bash scripts/update-sdlc-status.sh "$ISSUE_NUM" "Phase 0 complete — classified as tracked SDLC work" "Phase 1 — sdlc-implementer authoring implementation plan"`. From now until the issue closes, the sticky is the always-current pointer to "what's next" — the operator scans it on every return to the issue.
1. **Confirm the issue scope.** Re-read the `gh issue view <N>` output from Phase 0 — title, body, all comments — with implementation in mind.
2. **Classify risk** per `Test_Policy.md` §Risk-Based Testing. Emit a one-paragraph rationale citing the signals you used (auth surface, financial calc, data egress, RBAC, AI decisioning, etc.).
3. **Assign REQ-XXX.** Inspect `compliance/RTM.md` for existing entries; take the next free number. If the issue references an existing REQ, use that instead. **Do not create the portal release from this session.** CI creates it: on the first feature-PR E2E run (the `feature-e2e` job of `ci.yml`) or, failing that, on the first push to the integration branch (`ci.yml` register-release). Nothing is uploaded from the session. Planning evidence you write (`compliance/evidence/REQ-XXX/test-scope.md` and the rest) is committed and reaches the portal through CI like any other evidence, so incident reports during Stage 2 still attach to the `REQ-XXX` release.

   **Bundle mode (devaudit-installer#817).** When Phase 1 step 4 determined the bundle is eligible, this step runs once per REQ-XXX in the bundle, but there is **one** portal release for the whole bundle, created by CI, not one per REQ. Every CI upload for a declared-bundle member is filed against the core's release via `scripts/resolve-bundle-release.sh <REQ-XXX>` (devaudit-installer#955), and each member's evidence keeps its own REQ as the requirement tag, so it stays separately attributable inside the one shared release. That is what makes the bundle's UAT approval atomic: one release, one approval, covering every `co_tracked` member. `co_tracked` members are never submitted to the portal as releases of their own: a member submitted that way would become a separate sibling release that must itself reach UAT approval before the core can proceed, which is the opposite of one release. If you ever find a portal release named after a bundled member, do not submit it for review; update the consumer to the current release (`devaudit update`) and report it.
4. **Detect over-scoping.** If the issue spans clearly distinct deliverables (e.g. "build SAML SSO + reorganise the admin dashboard + migrate from Postgres 14 to 16"), halt with a clear message asking the user to split the issue into separate ones. Do not proceed past Phase 1.

   **Bundle eligibility (devaudit-installer#736).** A hard halt is the wrong answer when several already-tracked, genuinely-independent issues just happen to be small — forcing N full REQ→plan→PR→UAT→release cycles for e.g. two five-line unrelated fixes is avoidable ceremony. The operator can opt into sharing one branch/PR/release across multiple REQs by structurally declaring it — `Bundles: #A, #B` in the triggering issue's body/comment, or by invoking `sdlc-implementer` directly against multiple issue numbers. **Never infer bundle-worthiness from free prose alone** — the declaration must be structural.

   When a bundle is declared, evaluate eligibility instead of halting unconditionally:
   - **Python parity (devaudit-installer#995).** Declared bundles work on `stack: python` too: the Python CI template detects a live declared bundle (`derive-release-version.sh` in bundle-only mode), registers the run on the bundle's single core-REQ release instead of the date release, generates and submits the bundle manifest, and files each member's artifacts against that release through `resolve-bundle-release.sh`. Close-out of the members is the shared `close-out-release.sh`. Nothing changes for Python work that declares no bundle (the date-based release model stays). Re-run `devaudit update` first: a Python project synced before #995 has the old template and would not register the bundle.
   - **Reject** (fall back to the halt-and-ask-to-split behavior above) if: any bundled issue classifies as CRITICAL risk; the bundled issues' risk classes span more than one tier apart (e.g. LOW + HIGH); or any two bundled issues touch overlapping files/logic (evidence and rollback must stay REQ-isolated even inside one shared PR).
   - **Otherwise eligible.** Run Phase 1 steps 1–12 once per REQ-XXX in the bundle — own plan, own AC table, own SRS-IDs, own ADR/risk assessment, own RTM row, same as the single-REQ path — but targeting one shared branch (Phase 2 step 1) instead of each REQ getting its own, and landing as one shared PR (Phase 2 step 8) instead of N.
   - **Bundle-level ceremony = the max risk class across the set.** A HIGH member anywhere in the bundle means the whole bundle gets HIGH-level gates and the Phase 1 step 11 checkpoint fires — bundling must never quietly downgrade the depth of gates or evidence a higher-risk member would have received alone.
   - Author the declared-bundle manifest (`compliance/pending-releases/BUNDLED-CHANGES-<primary-REQ>.md`/`.json`, extending `generate-bundled-changes.sh`'s existing schema with `role: "co_tracked"` / `relationship: "bundled"` members — distinct from that script's existing `predecessor`/`housekeeping` roles, which model absorbing *other* releases, not co-equal REQs declared together up front) once the REQ numbers are assigned in step 3, so Phase 2's shared-PR and Phase 4's release-scope validation can both read it. `role` must be spelled with an underscore (`co_tracked`) (devaudit-installer#817) — `resolve-bundle-release.sh`, `submit-bundle-manifest.sh` and `close-out-release.sh` all select on that exact value. The `co_tracked` members are a **local declaration**: they stay in this committed manifest (derive-release-version.sh step 0 and CI regeneration read them) but are not sent to the portal (devaudit-installer#955); the manifest's predecessors and housekeeping items still are.
   - This trade-off must be visible to the operator at declaration time, not discovered later: the Phase 0 "Workflow Decision" announcement (see the bundled variant below) must call out that if UAT requests changes, only the specific REQ(s) needing rework re-enter Phase 2–3, but the *shared PR* still needs full re-review since it's one PR.
5. **Write the implementation plan.** Create `compliance/plans/REQ-XXX/implementation-plan.md` from `sdlc/files/_common/Implementation_Plan_TEMPLATE.md` (synced into the consumer's `SDLC/` directory at install). The template's shape is load-bearing — it carries the **Framework attribution** section that closes four framework clauses on upload:

   | Clause                                        | What the plan must contain                                                                                |
   | --------------------------------------------- | --------------------------------------------------------------------------------------------------------- |
   | **ISO 29119 §3.4** Test Plan                  | Acceptance criteria + verification strategy per AC.                                                       |
   | **ISO 27001 A.8.25** Secure SDLC              | Threat model + secrets / dependency considerations.                                                       |
   | **GDPR Art. 25** Data protection by design    | Per-purpose data flows + lawful basis + retention. Explicit "no personal data" callout if not applicable. |
   | **EU AI Act Art. 11** Technical documentation | Model provenance + oversight path when AI is in scope. Explicit "no AI in scope" callout if not.          |

   For HIGH/CRITICAL also include: threat model (against STRIDE categories applicable to the touched surfaces), four-eyes attestation slot, rollback plan — the template has slots for all of these.

   **Don't delete sections** — mark with `N/A — <reason>` if a clause genuinely doesn't apply (e.g. UI-only change with no personal-data scope). Empty stubs commit-then-upload as placeholder evidence and break the audit trail.

5b. **Extract `test-scope.md` and `test-plan.md` from the implementation plan (devaudit-installer#226).** After step 5, extract two artefacts from the plan into `compliance/evidence/REQ-XXX/` so CI's `validate-compliance-artifacts.sh` finds them in the expected location:

   - **`compliance/evidence/REQ-XXX/test-scope.md`** — the AC table with SRS-IDs, risk class, and verification method per AC. Extracted from the plan's "Acceptance criteria" table. Carry the plan's **Technique** column across: the test design technique that justifies the tests for each AC (equivalence partitioning, boundary values, state transition, decision table, error guessing, risk-based, or `n/a — <reason>`). For a HIGH-risk REQ every AC row must have one: `validate-compliance-artifacts.sh` fails a blank or unknown technique when the column is present and warns when it is absent (DevAudit-Installer#1395).
   - **`compliance/evidence/REQ-XXX/test-plan.md`** — the test file listing with AC coverage mapping: which test file covers which AC, test type (unit/integration/e2e), and whether each AC has at least one test. Extracted from the plan's "Test scope" section.

   These files are the CI validator's expected artefacts. Without them, `validate-compliance-artifacts.sh` fails and the pre-push hook blocks the push. The plan directory (`compliance/plans/REQ-XXX/`) retains the full plan; these are extracted subsets for CI validation.

   **Drift management (devaudit-installer#226).** If the plan's AC table changes after step 5b (requirements gap flow option (b), scope-expansion halt gate option (b), or plan deviation), re-extract both `test-scope.md` and `test-plan.md` from the updated plan. The extracted files must always match the plan's current AC table. Phase 2 step 5b checks plan ↔ test-scope AC consistency before running E2E.

6. **Invoke `requirements-aligner` to populate the SRS-ID column on the AC table.** The plan's "Acceptance criteria" table carries an SRS-ID column per AC; `requirements-aligner` fuzzy-matches each AC against `docs/SRS.md` and proposes new `REQ-AREA-NNN` stubs, flags stale items, or annotates `@srs-deferred`. Don't author the SRS-ID column inline — call via the standard Claude Code Skill mechanism (`Skill(name: "requirements-aligner", …)`). Block plan APPROVAL until every AC has a resolved SRS-ID per the skill's Phase 1 contract (configurable via `sdlc-config.json:requirements_aligner.block_on_stage_1`; ramp-up mode default-on for legacy projects).

   **SRS stub editing (devaudit-installer#212 Gap 5).** After `requirements-aligner` returns, the plan's SRS items proposed/touched section may contain N new stubs and M stale items. The operator must edit `docs/SRS.md` to flesh out the stubs into canonical Given/When/Then prose and update stale items. Do not proceed to Phase 2 until the SRS is updated. The skill enforces this by checking that no stub placeholders remain in `docs/SRS.md` for the proposed SRS-IDs before auto-continuing. A stub placeholder is any SRS entry containing `<TODO>` or the `@srs-stub` marker.
7. **Invoke `adr-author` to decide ADR-worthiness + draft the ADR if needed.** The plan's "Architecture decisions" section is no longer authored inline as bullets — `adr-author` applies its decision tree (new third-party dependency / new database/cache/queue / new external service / pattern change spanning >3 files / HIGH-CRITICAL risk class / file-path signals from `sdlc-config.json:adr_author.file_paths_signal_architecture`), allocates the next `ADR-NNN`, drafts a Context/Decision/Consequences/Alternatives/Status stub at `docs/ADR/ADR-NNN-<slug>.md`, and injects either _"Produced ADR-NNN: <title>"_ or _"No ADR needed — <rationale>"_ into the plan's section. Call via the standard Claude Code Skill mechanism (`Skill(name: "adr-author", …)`). Configurable via `sdlc-config.json:adr_author.block_on_stage_1`; advisory by default in v1.
8. **Invoke `risk-register-keeper` for MEDIUM/HIGH risk classifications.** The plan's "Threat model" / Risks section is no longer authored as orphan bullets — when risk class is MEDIUM or HIGH (LOW skipped by default per `sdlc-config.json:risk_register_keeper.stage_1_min_risk_class`), `risk-register-keeper` reads the plan + diff, identifies discrete risks the change introduces, allocates `RISK-NNN` per project, drafts canonical rows in `compliance/risk-register.md`, and injects the RISK-NNN reference list into the plan's "Risk register entries" sub-section. The skill also enforces the `solo_with_gap` control-gap entry exists for projects in that approval mode. Call via the standard Claude Code Skill mechanism (`Skill(name: "risk-register-keeper", …)`). Configurable via `sdlc-config.json:risk_register_keeper.block_on_stage_1`; advisory by default in v1.

**Sub-skill failure behavior (devaudit-installer#211 Gap 15).** If a sub-skill fails during steps 6–8, behavior is defined per-skill:
- **`requirements-aligner` fails** (e.g. no `docs/SRS.md`): If `block_on_stage_1` is true, halt — "requirements-aligner could not find SRS.md. Operator action — create `docs/SRS.md` or disable `requirements_aligner.block_on_stage_1` in `sdlc-config.json`." If false, warn and continue with `@srs-deferred` on all ACs.
- **`adr-author` fails**: Warn and continue — ADR is advisory by default. Mark the plan's "Architecture decisions" section as "ADR assessment skipped — <error>".
- **`risk-register-keeper` fails**: If `block_on_stage_1` is true, halt. If false, warn and continue — mark the plan's "Risk register entries" section as "Risk assessment skipped — <error>".
9. **Update `compliance/RTM.md`** with the new entry: REQ-XXX, title, risk class, linked issue, linked test cases (placeholder), and a provenance marker `sdlc-implementer@<version>` (devaudit-installer#226). The provenance column is the last column in the RTM row — `validate-commits.sh` in CI checks for its presence when `feat`/`fix`/`refactor`/`perf` commits cite a REQ-XXX. Without the stamp, CI fails with "no sdlc-implementer provenance in RTM.md." If the RTM table doesn't have a provenance column, add one with header `Provenance`. If any RTM cell text needs literal pipe characters (regexes, enum examples, status notes), escape them as `\|` rather than writing bare `|`, otherwise markdownlint will misparse the row as extra columns.
10. **Post plan summary as an issue comment.** Format: TL;DR; Risk class + signals; Acceptance criteria (with SRS-IDs); Architectural decisions (ADR-NNN reference or no-ADR rationale); Risk register entries (RISK-NNN list); Technical approach (one paragraph); Dependencies; Test scope.
11. **Show the SDLC configuration, then checkpoint (devaudit-installer#1247).**
    - **Show.** Run `bash scripts/show-sdlc-config.sh <RISK>` with the plan's risk class and print its output verbatim in chat ("What happens when": who approves, what blocks the release PR, what runs after deploy and on a schedule, whether the UAT-environment check and the human UAT pack apply to this change and who runs the pack, where it deploys, which standards, test data), and write the same block to the status sticky. It reads `sdlc-config.json`, so the block is the live configuration; never paraphrase it from memory. State which of the two cases below applies.
    - **Checkpoint** — pause for human approval **iff** risk class is HIGH or CRITICAL. LOW and MEDIUM pass through to Phase 2 automatically, with the block printed for information and the line "Settings shown for information; not pausing. Reply `change <key> to <value>` to change one before the tests are written." The checkpoint can be forced on for all classes via the `--require-plan-approval` flag (or `DEVAUDIT_REQUIRE_PLAN_APPROVAL=1` env var) for orgs that want it always-on. `--confirm-config` (or `DEVAUDIT_CONFIRM_CONFIG=1`) makes the configuration block alone a pause for every risk class, whatever the plan approval does.
    - **Change.** At a pause the operator may answer `change <key> to <value>` (one or more). For each, run `devaudit configure set <key> <value> --dry-run`, show the preview, then the real `devaudit configure set <key> <value> --reason "<the operator's reason>"` once they confirm; re-run `show-sdlc-config.sh` and print the new block. Never edit `sdlc-config.json` by hand, and do not run the no-argument `devaudit configure` (it asks questions and needs a terminal; tell the operator to run it themselves if they prefer questions). Offer only keys that appear in the block. `approval.mode` is the one key that `configure` also writes to the portal (the project's approval policy, with a project-admin credential): say so when it is offered, and do not attempt the portal write without a credential from the operator; otherwise only the file changes and `devaudit doctor` reports the mismatch. No change here alters the portal's own gates (`uat_cycle_missing`, the release gate, required checks, the admin role to approve); it changes which evidence arrives.
    - **After a change.** If `configure set` says the workflows or scripts regenerate, run `devaudit update` and land that change in its own PR into `$INTEGRATION_BRANCH` before Phase 2 continues. Record the old and new value and the reason in the sticky. A change to `uat.human_pack`, `uat.mode` or the test tiers applies to this REQ from then on. For a bundle print one block, with the UAT lines per REQ.
12. **Update SDLC status sticky** before exiting Phase 1: `bash scripts/update-sdlc-status.sh "$ISSUE_NUM" "Phase 1 complete — plan written to compliance/plans/REQ-XXX/implementation-plan.md (risk class <CLASS>)" "Phase 2 — sdlc-implementer auto-continuing"` (or "Operator action — review plan + ping resume" if the HIGH/CRITICAL checkpoint paused).

### Phase 2 — Implement and test (SDLC stage 2)

1. **Branch off `$INTEGRATION_BRANCH`.** `git checkout "$INTEGRATION_BRANCH" && git pull && git checkout -b feat/REQ-XXX-<slug>`. The slug is a kebab-case fragment of the issue title (max 6 words). **Bundle mode (devaudit-installer#736):** when Phase 1 step 4 determined the bundle is eligible, branch once for the whole bundle instead — `feat/bundle-<slug>` — and every bundled REQ's steps 2–7 below commit onto that same shared branch (still one commit per REQ, preserving per-REQ `git revert`ability). **Advisory — concurrent REQ check:** check for existing open PRs to `$INTEGRATION_BRANCH` that touch overlapping files (`gh pr list --base "$INTEGRATION_BRANCH" --state open --json files`). If overlap is detected: warn the operator — "PR #M (REQ-YYY) is open and touches <overlapping files>. Merging this REQ first may cause conflicts for REQ-YYY. Proceed with caution." This is advisory, not blocking.
2. **Write failing tests first** per [`Test_Architecture.md`](../../Test_Architecture.md). Depth scales with risk class:
   - LOW — unit tests on the changed function(s); no e2e required unless the change touches a user-facing flow.
   - MEDIUM — unit + integration; e2e for any UI-facing change.
   - HIGH — unit + integration + e2e for every user-visible path + at least one negative/abuse test.
   - CRITICAL — HIGH plus targeted security tests (authz bypass attempts, input fuzzing where applicable).
3. **E2E delegation gate — pre-test-work declaration (devaudit#132).** Before creating or editing **any** `e2e/**/*.spec.ts` file in this phase, follow these three steps in order. The literal script exists because the "MUST invoke" prose alone has been bypassed by inertia in past runs; the declaration is the structural defence.

   a. Output the single literal line, verbatim: `Delegating e2e test work to e2e-test-engineer.`
   b. Immediately invoke `Skill(name: "e2e-test-engineer", args: "<the change summary + plan pointer>")`. The change summary is one sentence; the plan pointer is `compliance/plans/REQ-XXX/implementation-plan.md`.
   c. **Do not author or edit any `e2e/**/*.spec.ts` file in this skill's own tool calls.** The e2e-test-engineer skill owns spec authoring end-to-end — including the "this AC needs no e2e" decision. If you feel the urge to write a spec inline, that's the inertia trap — STOP and re-invoke the skill.

   When in doubt about whether work qualifies: visual-regression tests, screenshot diffs, browser-driven flows, any file ending in `.spec.ts` under `e2e/`, and any `playwright.config.ts`/`evidence/`/`baselines/` directory all qualify. Unit/integration tests under `tests/unit/`, `tests/integration/`, or stack-equivalent paths stay with this orchestrator.
4. **Implement against the plan.** Reference `compliance/plans/REQ-XXX/implementation-plan.md` as you go. Any deviation from the plan must be classified:
   - **Implementation deviation** (approach changed, ACs still correct) — note in a `## Plan deviation` section of the plan. Continue.
   - **Requirements deviation** (an AC is wrong, incomplete, or missing) — trigger the [requirements gap flow](#requirements-gap-flow-devaudit-installer212). Do NOT just note it as a plan deviation. The AC table must be updated, `requirements-aligner` must be re-invoked to re-check SRS alignment, and the RTM must be updated.
   
   The classification question: "Did the implementation deviate from the plan's approach (how to build it), or did the plan's requirements deviate from reality (what to build)?" If the former, note and continue. If the latter, trigger the requirements gap flow.

4b. **Reconcile test-plan.md file paths with actual files (devaudit-installer#241).** After writing/updating tests (both unit and E2E), diff the actual test file paths against `compliance/evidence/REQ-XXX/test-plan.md`. The test plan was authored during Stage 1 with predicted file paths — during implementation, tests are often added to existing files instead of creating new ones. This is a natural drift, but it must be reconciled before committing so `validate-compliance-artifacts.sh` doesn't fail at PR time.

   For each file path referenced in `test-plan.md`:
   - If the file exists on disk → OK, no action needed.
   - If the file does not exist → check whether a test covering the same AC was added to a different file. If so, update `test-plan.md` to reference the actual file path.
   - If the file does not exist and no equivalent test was found → **HALT**: "test-plan.md references <file> but no test file exists and no equivalent test covering the same AC was found. Either create the test file, update test-plan.md to point to the actual test file, or remove the entry if the AC is no longer relevant."

   Commit the updated `test-plan.md` alongside the test code. This is a file-path reconciliation — it does not change the AC table (that's the step 5b plan ↔ test-scope AC consistency check, which is separate and checks AC drift, not file-path drift).
5. **Run gates locally, cheap-first.** The gates are not equivalent-cost — `npm run lint` is seconds, `npx playwright test` is 30–60 minutes. Iterate on the fast gates; spend the e2e cost once.

   **Fast gates** (run on every change, ideally pre-commit):
   - `npm run lint` (or stack-adapter equivalent)
   - `npx tsc --noEmit` (or stack-adapter equivalent)
   - `npx vitest run` (unit/integration)
   - `semgrep scan --config auto`
   - `npm audit --audit-level=high` (or stack-adapter equivalent)

   **E2E gate** — run _once_, after the fast gates are clean:
   - `npx playwright test` (delegated to `e2e-test-engineer`, which has its own focused-iteration discipline for within-e2e fix-and-verify loops)

5b. **E2E gate verification — mandatory before commit (devaudit-installer#226).** After running gates in step 5, verify the E2E gate actually ran before proceeding to step 7 (commit). This is the skill-level enforcement that backs the pre-push hook.

   Check whether the change touches UI-facing files:
   ```bash
   git diff --name-only "$INTEGRATION_BRANCH"...HEAD -- 'app/**/*.tsx' 'src/**/*.tsx' 'pages/**/*.tsx' 'app/**/*.jsx' 'src/**/*.jsx' 'pages/**/*.jsx'
   ```

   - **If UI-facing files are present:** check for `.e2e-gate-passed` sentinel file (written by `e2e-test-engineer` after a successful run) or `playwright-report/` directory with recent content. If neither exists, **HALT**: "E2E gate was not run. The change touches UI-facing files. Run `npx playwright test` (or invoke `e2e-test-engineer`) before committing. Do not defer to CI — install Playwright browsers with `npx playwright install` if needed. The pre-push hook will also block this push."

     **Also check for `.e2e-evidence-wired` sentinel (devaudit-installer#226).** If `e2e/**/*.spec.ts` files were authored or modified, verify the `.e2e-evidence-wired` sentinel exists (written by `e2e-test-engineer` Phase 5½ after validating `tagTest()` and `evidenceShot()` calls). If missing, **HALT**: "Evidence wiring validation (Phase 5½) was not run. The change includes E2E spec files but no evidence wiring sentinel. Invoke `e2e-test-engineer` to validate `tagTest()` and `evidenceShot()` calls before committing. The pre-push hook will also block this push."
   - **If no UI-facing files (API-only, config, docs):** skip the check. Note the exemption in the commit body: "E2E gate skipped — no UI-facing files in this change." **Persist the decision (devaudit-installer#737)** — since `e2e-test-engineer` was never invoked, this skill writes the record itself, not the sub-skill:
     - Inject into `compliance/plans/REQ-XXX/implementation-plan.md`'s *E2E test coverage* section: `` `@e2e-deferred: <rationale>` `` — the same rationale as the commit-body note, e.g. "No UI-facing files touched by this REQ's diff (`services/financial-report-service.ts` only) — no e2e/visual-regression surface exists to test."
     - Write `compliance/evidence/REQ-XXX/e2e-scope-decision.md` with `e2e_required: false`, the rationale above, and `spec_path: null` — same shape as `e2e-test-engineer/SKILL.md`'s artefact (see that file's Phase 7 for the exact template). Commit it alongside the code change; it uploads at Phase 3 step 3b as `evidence_type=e2e_scope_decision`.
   - **If `e2e-test-engineer` was invoked and determined e2e is not needed** (e.g. schema-only change): the skill writes `.e2e-gate-passed` with a `NOT_NEEDED` reason. The sentinel check passes. Note the exemption in the commit body: "E2E gate not needed — e2e-test-engineer assessed no UI surface (turn N)." `e2e-test-engineer` itself already wrote the plan's *E2E test coverage* section and `compliance/evidence/REQ-XXX/e2e-scope-decision.md` (devaudit-installer#737) — do not duplicate or overwrite either.

   **Plan ↔ test-scope AC consistency check (devaudit-installer#226 drift management).** Before running E2E, verify the AC table in `compliance/plans/REQ-XXX/implementation-plan.md` matches `compliance/evidence/REQ-XXX/test-scope.md`. Compare the AC IDs in both files — if they diverge (new AC added to plan but not re-extracted, or AC removed from plan but still in test-scope), **HALT**: "test-scope.md is out of sync with implementation-plan.md. AC IDs differ: <diff>. Re-extract test-scope.md and test-plan.md from the updated plan (Phase 1 step 5b) before running E2E."

   **Plan ↔ spec cross-check (devaudit-installer#578).** A plan can name Playwright as the verification method for a surface and ship zero of it — neither the AC-consistency check above nor the pre-push freshness check notices, because both answer "did *a* run happen," not "does evidence exist for *this* REQ's planned coverage." This is exactly what happened on `example-app` REQ-095: `implementation-plan.md` scoped Playwright coverage for four surfaces, only Vitest was written, and the push still went through on a stale unrelated regression run. Before running E2E:

   - Read `compliance/plans/REQ-XXX/implementation-plan.md`'s test-strategy / surface-inventory section. Collect every surface that names "Playwright" (or "E2E") as its verification method.
   - For each such surface, check whether any `e2e/**/*.spec.ts` file tags this REQ (`tagTest('REQ-XXX', ...)` or `@requirement REQ-XXX`) covering that surface.
   - If the plan names Playwright for a surface and no spec tags this REQ at all, **HALT**: "Plan requires Playwright coverage for REQ-XXX (surface: <surface>); no spec tags this REQ (`tagTest('REQ-XXX', …)` / `@requirement REQ-XXX`). Invoke `e2e-test-engineer` to write the planned coverage, or amend the plan (Phase 1 step 5b drift management) if the surface genuinely doesn't need it — do not silently ship the gap."
   - If the plan names no Playwright coverage anywhere, this check is a no-op — proceed to the sentinel check above.

5c. **UI-change regression sweep (devaudit-installer#1199).** Applies when step 5b found UI-facing files. A gate tier (`smoke`, `critical`) runs only part of `e2e/`, so a changed label, selector or flow can break a spec in another tier and ship stale.
   - (a) For every user-visible label or text, `data-testid`, accessible role name or route that the diff changes or removes, run `grep -rn "<old value>" e2e/` over **all** of `e2e/`, not only the gate tier. List each hit and update or retire the spec through `e2e-test-engineer` (its "needs updating" and "obsolete" buckets).
   - (b) Run the `regression` Playwright project once (`npx playwright test --project=regression`, or the project's equivalent) in the same isolated stack the feature PR uses, before Phase 4 opens the release PR. Failures go through the Phase 3 step 4 triage.
   - (c) Record both in `test-execution-summary.md` under `## UI regression sweep`: the strings searched, the hits and what was done, and the regression run result. A REQ with no UI-facing files writes `## UI regression sweep: not applicable (no UI-facing files changed)`; a project with no `regression` project says so there.
6. **On gate failure**, iterate up to N=3 attempts. Each iteration: read the failure output, propose a fix, apply, re-run. On exhausted attempts, halt with the full failure output and explicit resume instructions: "Gate <name> failed after N=3 attempts. Last failure: <output>. Operator action — fix the failure, commit to the feature branch, push, then ping `resume REQ-XXX`. The skill will re-run the gate from where it left off." Update the sticky with the same. Never use `--no-verify`, `eslint-disable`, `@ts-expect-error`, `xfail`, or any other bypass.
7. **Commit** using Conventional Commits with `Ref: REQ-XXX` trailer and `Co-Authored-By: Claude` trailer. One commit per logical step; never amend a commit that's already been pushed. **Also include the sentinel git trailer (devaudit#775).** `node SDLC/bin/devaudit-sdlc.cjs --phase=<N>` prints a `Sdlc-Implementer-Sentinel: <json>` line after appending the phase record — copy it verbatim into every commit message trailer for the rest of this tracked session. The `.sdlc-implementer-invoked` file it also writes is gitignored and never reaches a CI checkout, so CI-uploaded evidence (`upload-evidence.sh` running inside `ci.yml`) has no way to prove sdlc-implementer provenance without this trailer — without it, every CI-sourced evidence item reads as "MANUAL BYPASS ATTEMPT" on the portal even though the skill genuinely drove the work.
8. **Land the work on `$INTEGRATION_BRANCH`.** Push the feature branch, then open a PR `feat/REQ-XXX-<slug> → $INTEGRATION_BRANCH` and merge it once CI is green. **Bundle mode:** once every bundled REQ has completed steps 2–7 on the shared branch, open **one** PR `feat/bundle-<slug> → $INTEGRATION_BRANCH` referencing every bundled REQ-XXX in its title/body, instead of one PR per REQ. This is the **integration hop** — there is no UAT approval gate here (that's the release PR in Phase 4); for MEDIUM+ risk get a peer review on this PR per the project's norms. The push to `$INTEGRATION_BRANCH` is what triggers `ci.yml` to register the release and upload gate evidence. **Merge conflict resolution:** if the PR has merge conflicts (another feature branch merged first), pull the latest `$INTEGRATION_BRANCH` into the feature branch (`git merge "$INTEGRATION_BRANCH" --no-edit`), resolve conflicts (preferring the feature branch's changes for files this REQ touches), push, wait for CI. If conflicts are in files this REQ doesn't touch, halt — "Merge conflict in <files> from another feature. Operator action — review the conflict, these files are outside REQ-XXX's scope."

   **Merge refused by the environment (devaudit-installer#837).** If CI is green but the merge itself cannot be performed — branch protection requires a human approval this session cannot supply, or the harness's own guardrails refuse the merge action outright (e.g. an auto-mode guardrail declining "Merge Without Review", regardless of REQ-XXX's risk class) — this is not a gate failure; do not loop retrying the merge. Halt:

   - Comment on the issue: "Integration PR #<N> is ready (CI green) but this environment cannot merge it unattended (<reason>). Operator action — merge PR #<N> yourself (`gh pr merge <N> --merge` or via the GitHub UI), then say `resume REQ-XXX` or `continue`."
   - Update the sticky: `bash scripts/update-sdlc-status.sh "$ISSUE_NUM" "Phase 2 — integration PR #<N> green, merge blocked by environment (<reason>)" "Operator action — merge PR #<N> yourself, then ping resume REQ-XXX or continue; sdlc-implementer halts here"`.
   - This halt is orthogonal to the Phase 1 HIGH/CRITICAL checkpoint (step 11) and can fire on any risk class.
   - This does not change behavior in environments that *can* merge unattended — attempt the merge and auto-continue exactly as before when it succeeds.

8a. **Resume-detection after a merge-refused halt (devaudit-installer#837).** On `resume REQ-XXX` or `continue` after the halt above, do not assume the operator has merged — check first, mirroring Phase 4's admin-merge resume pattern ("When the cancel-and-admin-merge conditions are NOT met", below):

    - Run `gh pr view <N> --json state,mergedAt,statusCheckRollup`.
    - **Not merged** — re-state the halt: "PR #<N> is still open. Operator action — merge it, then say `resume REQ-XXX`." Do not proceed.
    - **Merged, CI on `$INTEGRATION_BRANCH` still pending** — wait/poll before proceeding, as step 11 already does for the post-merge CI trigger.
    - **Merged, CI on `$INTEGRATION_BRANCH` green** — proceed to step 9 (E2E delegation self-audit) and Phase 3, exactly as the unblocked path would have.
    - **Merged, CI on `$INTEGRATION_BRANCH` red** — follow step 11's "CI failure on `$INTEGRATION_BRANCH` post-merge" fix-forward path.

9. **E2E delegation self-audit — mandatory before Phase 3 (devaudit#132).** Run `git diff "$INTEGRATION_BRANCH"...HEAD --name-only` and walk the file list. For **every** entry matching `e2e/**/*.spec.ts`, state out loud one of:

   - _"Authored via `e2e-test-engineer` skill invocation on turn N."_ — with the turn pointer the operator can verify from the chat transcript.
   - _"Pre-existing file; only mechanical edits (path renames, import fixes, lint-only) applied directly. No scenario / assertion / selector changes."_ — applies only to non-substantive sweeps where the e2e-test-engineer skill would have nothing to contribute.

   If you cannot place a spec file in either category — STOP. Do not proceed to Phase 3. Revert the direct edits (`git checkout "$INTEGRATION_BRANCH" -- <file>`) and re-do the work via `Skill(name: "e2e-test-engineer", …)`. The audit must be honest: omitting a file or fabricating a turn pointer is worse than the original delegation gap because it pollutes the audit trail with a false attribution.

   This is the post-hoc check that catches anything step 3 missed. If both gates fire (declaration before the spec edit + audit before Phase 3) and you still see a direct authoring path, that's evidence the gates need to be stronger and worth a follow-up issue.

10. **Update SDLC status sticky** before exiting Phase 2: `bash scripts/update-sdlc-status.sh "$ISSUE_NUM" "Phase 2 complete — feat branch landed on $INTEGRATION_BRANCH; all gates green" "Phase 3 — sdlc-implementer auto-continuing (evidence compile)"`.

11. **Auto-continue to Phase 3 — mandatory, NOT a checkpoint (devaudit-installer#194).** After the integration PR merges and `develop` CI is green, do NOT return control to the operator. State the literal line:

    > `Phase 2 complete — auto-continuing to Phase 3 (compile evidence).`

    Then proceed to Phase 3 step 1 in the same turn. The integration-PR merge *feels* terminal — that is the inertia trap. The next required operator handoff is Phase 4 step 5 (release PR opened, awaiting portal UAT approval), not the develop merge. The only thing that interrupts this auto-continue is the scope-expansion halt gate (#171) firing on a new user request.

    **CI failure on `$INTEGRATION_BRANCH` post-merge.** If CI on `$INTEGRATION_BRANCH` fails after the integration PR merges:
    - Read the failure output, attempt fix-forward (commit fix to `$INTEGRATION_BRANCH` directly, push, wait for CI) up to N=3 attempts.
    - If fix-forward succeeds: auto-continue to Phase 3.
    - If fix-forward exhausts attempts: halt — "CI on `$INTEGRATION_BRANCH` failed after integration merge. N=3 fix-forward attempts exhausted. Last failure: <output>. Operator action — fix CI on `$INTEGRATION_BRANCH`, then ping `resume REQ-XXX`."
    - If the failure is unrelated to this REQ's changes (e.g. another feature broke `$INTEGRATION_BRANCH`): document on the PR, attempt cancel-and-admin-merge per the existing external-gate rule (adapted for post-merge context), or halt and surface.

### Phase 3 — Compile evidence (SDLC stage 3)

1. **Invoke `requirements-aligner` to drop the per-REQ SRS-alignment artefact.** The skill's Phase 2 produces `compliance/evidence/REQ-XXX/srs-alignment.md` — the per-REQ trace from each AC to its SRS item, with an operator sign-off block. The artefact uploads with `evidence_type=srs_alignment` (visible in Documents tab + audit-pack export; v1 orphan-by-design per META-COMPLY framework-registry-auditor). Call via the standard Skill mechanism; don't inline the alignment logic. **Gap status return (devaudit-installer#212 Gap 3):** `requirements-aligner` returns a gap status to `sdlc-implementer`:
   - `CLEAN` — all ACs trace to SRS items, no drift. Continue to step 2.
   - `GAPS_FOUND` — one or more ACs don't trace, or drift is unresolved. Return the gap details.
   
   When `sdlc-implementer` receives `GAPS_FOUND`:
   - If `block_on_stage_3: true` (configurable via `sdlc-config.json:requirements_aligner.block_on_stage_3`) — halt with the [requirements gap flow](#requirements-gap-flow-devaudit-installer212). The operator must resolve the gaps (edit SRS stubs, update ACs, or accept with `@requirements-gap-accepted`) before evidence upload proceeds. The block verifies artefact content (no unresolved gaps without `@srs-deferred`), not just artefact existence.
   - If `block_on_stage_3: false` — warn: "SRS alignment gaps found: <details>. Evidence will upload with gaps recorded. Consider resolving before UAT review." Continue to step 2.
2. **Invoke `adr-author` to drop the per-REQ architecture-decision artefact.** The skill's Phase 2 produces `compliance/evidence/REQ-XXX/architecture-decision.md` — either _"Produced ADR-NNN: <title>"_ with the file pointer, or _"No ADR needed — <rationale>"_. Operator sign-off block at the bottom. The artefact uploads with `evidence_type=architecture_decision`; clause attribution per the META-COMPLY framework-registry-auditor review. Call via the standard Skill mechanism.
3. **Invoke `risk-register-keeper` to drop the per-REQ risk-assessment artefact.** The skill's Phase 3 produces `compliance/evidence/REQ-XXX/risk-assessment.md` — a summary table of RISK-NNN entries this REQ opened / mitigated / accepted, framework cross-references, and an operator sign-off block. The artefact uploads with `evidence_type=risk_assessment`; clause attribution per the META-COMPLY framework-registry-auditor review. Call via the standard Skill mechanism.
3b. **Verify the per-REQ e2e-scope-decision artefact exists (devaudit-installer#737).** `compliance/evidence/REQ-XXX/e2e-scope-decision.md` should already be on disk by this point — written either by `e2e-test-engineer`'s Phase 7 (when it was invoked in Phase 2) or by this skill directly (Phase 2 step 5b, the no-UI-facing-files case). If it's missing, that's a gap in Phase 2, not something to author fresh here — halt: "compliance/evidence/REQ-XXX/e2e-scope-decision.md is missing. Phase 2 step 5b should have produced it (via `e2e-test-engineer` or directly). Do not fabricate the artefact at Stage 3 — re-run the relevant Phase 2 step." Once present, it uploads at step 6 below with `evidence_type=e2e_scope_decision`, alongside `architecture_decision` and `risk_assessment`.
3c. **Write the human UAT pack (devaudit-installer#1198).** Stage 4 asks a UAT reviewer who may not know the system, the business or the environments to record results; the pack gives them a procedure and an execution record that is itself ISO/IEC/IEEE 29119-3 evidence. It is required per `uat.human_pack` in `sdlc-config.json` (`risk`, the default: MEDIUM risk and above; `always`; `never`), read with the RTM `Risk` cell (devaudit-installer#1215); when it is not required, skip this step. Copy the three templates from `references/` into `compliance/evidence/REQ-XXX/`:
   - `uat-briefing.md` from `uat-briefing.md.template`: business background, what changed and what did not, scope, environment and URL, accounts and prerequisites (credentials are delivered out of band, never written down), tester rules, entry and exit criteria, glossary. Write it for someone who has never seen the system.
   - `uat-test-procedure.md` from `uat-test-procedure.md.template`: numbered steps with AC, SRS item, account, precondition, click-by-click action, exact expected result, evidence file name (`REQ-XXX-AC<n>-<slug>.png`) and a stop-if-fails flag, with a positive and a negative step per AC. Seed the steps from the scenarios `e2e-test-engineer` derived that a human can run through the UI, and from `test-plan.md`. Every AC id in `srs-alignment.md` must appear either in a step or in the `ACs not testable by a human` table with a reason and where it is covered instead. **Declared bundle (devaudit-installer#1226):** a bundle has one UAT, so write one pack, on the core; a `co_tracked` member needs none of its own (the validator and `devaudit doctor` skip it). The core's procedure covers the core's ACs and each member's ACs, the latter labelled `<REQ>/ACn`; only the core's own AC ids are checked by the validator. Each member's Stage 3 sign-offs are still its own.
   - `uat-execution-record.md` from `uat-execution-record.md.template`, with only its header filled (release, environment; leave the build SHA for the day UAT starts). Leave the front matter's `execution_mode: manual` as it is: it names the run that happens, and Phase 4 step 4a changes it only if the agent executes the run. The tester completes the rest, or, when `uat.mode` is `auto`, the agent does in step 4a and a human reviews it.
   Replace every `REPLACE` marker in the briefing and the procedure: `validate-compliance-artifacts.sh` fails the release PR while one remains, or while an AC is unaccounted for. The three files upload with the other evidence (`uat-briefing.md` and `uat-test-procedure.md` as `test_cases`, `uat-execution-record.md` as `test_report`).
4. **Re-run the full test pack** with artefact capture. **Classify test failures (devaudit-installer#212 Gap 7):**
   - **Implementation bug** — test is correct, implementation is wrong. Fix the implementation. (Current behaviour.)
   - **Test bug** — test is wrong, implementation is correct. Fix the test. (Already handled by `e2e-test-engineer` Phase 6 triage.)
   - **Requirements gap** — the test is correct, the implementation is correct, but the AC the test derives from is wrong or incomplete. The test reveals behaviour the AC didn't anticipate. Trigger the [requirements gap flow](#requirements-gap-flow-devaudit-installer212) instead of fixing code or test.
   
   The classification question: "Is the test testing the right thing? Is the implementation doing the right thing? If both are 'right' but they disagree, the AC they both derive from is wrong."

   **On test failure — delegate incident filing to `e2e-test-engineer` (devaudit-installer#210 §6a).** When the test pack re-run fails, do NOT file incidents inline. Instead, invoke `Skill(name: "e2e-test-engineer", args: "Phase 6 triage — test pack re-run failed for REQ-XXX. Triage failures and file application defects with the `incident` label + `### Framework attribution` section per the standard convention.")`. `e2e-test-engineer` returns with a summary of filed incidents. This ensures all incidents follow the correct filing convention (label + attribution) so `incident-export.yml` fires on close → `incident_report` evidence lands on the portal → `ISO29119.3.5.4` flips to COVERED.

   - `npm run test:e2e -- --reporter=html` (produces `playwright-report/`)
   - `npx vitest run --coverage` (produces `coverage/`)

5. **Generate nil incident report if no incidents were closed (devaudit-installer#210 §8a).** After the test pack re-run passes, check whether any `incident`-labelled issues were closed during this REQ's lifecycle (`gh issue list --label incident --state closed --search "REQ-XXX" --json number`). If none were closed and the test pack re-run passes:
   - Create `compliance/governance/nil-incident-report-<version>.md` from the `nil-incident-report.md.template` template.
   - Set frontmatter `incident_kind: "no_incidents_attestation"`, `source_release: "<version>"`, and `semantic_id: "NIL-<version>"`. The `source_release` must be the REQ or standalone housekeeping release that actually owns the attestation.
   - Fill in the scope section (test cases executed/passed/failed, defects filed, incidents reported).
   - Leave the sign-off section with REPLACE markers — the operator fills it in.
   - The nil report uploads as source-owned `incident_report` evidence via `compliance-evidence.yml`'s `upload_incident_report` function, flipping `ISO29119.3.5.4` to COVERED for clean releases. Historical nil reports are not re-uploaded to later REQs unless an explicit bundle manifest references the source release; even then ownership remains on the source release.
   - If incidents WERE closed, skip nil report generation — the populated incident report(s) from `incident-export.yml` serve as the evidence.

5b. **Validate test-execution-summary.md gate states (devaudit-installer#240).** Before uploading evidence, verify that `compliance/evidence/REQ-XXX/test-execution-summary.md` does not contain invalid gate states. Run:

   ```bash
   bash scripts/validate-test-summary.sh origin/main
   ```

   If the validator fails, fix the summary before proceeding. E2E gate results must be one of: `PASS`, `FAIL`, `NOT_NEEDED` (with reason), or `SKIPPED` (with operator-approved rationale). The word "deferred" must never appear in `test-execution-summary.md` — not as a gate state, not in prose, not in final assessment. "Deferred to CI" and "Playwright browsers not installed locally" are environment issues, not gate states. The CI validator (`validate-test-summary.sh`) will reject any summary containing "deferred" or "browsers not installed" on PRs to main.

5b.0. **Record environment and data readiness (DevAudit-Installer#1395).** For a HIGH-risk REQ, `test-execution-summary.md` carries a `## Environment and data readiness` section, written before the tests it describes were relied on: the environment each level ran in (URL or runner), the commit under test and how you verified it, the test data (seed or reset command, and the `e2e_data_isolation` mode), the tool versions that matter (runtime, browser), and anything that was not ready and what was done about it. Use the template `references/readiness-record.md.template`. The validator warns when a HIGH-risk summary has no such section. It is the 29119 environment and data readiness record; it needs no new evidence file.

5b.1. **Render the Test Executions table from the portal's execution read model when available (devaudit-installer#394).** Do not hand-build execution rows from uploaded artefacts if the portal exposes first-class test execution records. Read the executions with the viewer key, save the JSON, and render the markdown table with (the renderer accepts the `devaudit release status --json` output as well as a release-journey payload, devaudit-installer#1199):

   ```bash
   devaudit release status REQ-XXX --json > /tmp/release-status.json \
     && bash scripts/render-test-executions.sh /tmp/release-status.json
   ```

   If `release status` exits non-zero (portal unreachable, no viewer key, no release), stop and report it; do not render. A table rendered from a failed read says "No first-class test execution records", which is not true (devaudit-installer#1214).

   First-class rows must preserve:
   - source release
   - SDLC stage
   - execution ordinal within that source release + stage
   - execution kind / outcome
   - workflow or run link
   - related evidence
   - incident or remediation reference

   If the portal does not expose first-class test executions, do not infer executions from uploaded artefact groups. Record the gap in the summary and keep the release unresolved until the execution read model is available.

5b2. **Write `compliance/evidence/REQ-XXX/ai-use-note.md` (devaudit-installer#1301).** You are an AI agent, so AI was used on this REQ: the answer to "if AI was used" is always yes for a run you drive, and the release page shows "No AI use note uploaded for this release" without it. Write it now, alongside the other per-REQ artefacts, with at least:

   - `**Tool:** <the agent, for example Claude Code>` (the portal's AI Contributors panel parses this field; YAML frontmatter with `ai_contributors:` is also accepted)
   - `**Model:** <model name and version, when known>` and `**Session:** <session id, when known>`
   - `**Commits:**` the commits of this REQ that you wrote (the ones carrying the `Sdlc-Implementer-Sentinel:` trailer)
   - `**Human reviewer:** <the operator who approves the release>`
   - what the AI did, in a few lines; and `## Bundled Release Context` when the REQ is a bundle

   CI warns, or fails when `ai_use_note` is `required` in `sdlc-config.json`, for a REQ with agent commits and no note.

5c. **Run the Phase 3 completion guard before any PR/release-review step (devaudit-installer#341).** The tracked-release evidence pack is incomplete until the required Git artefacts exist. Before proceeding past Phase 3, verify:

   - `compliance/evidence/REQ-XXX/test-scope.md`
   - `compliance/evidence/REQ-XXX/test-plan.md`
   - `compliance/evidence/REQ-XXX/test-execution-summary.md`
   - `compliance/evidence/REQ-XXX/security-summary.md`
   - `compliance/evidence/REQ-XXX/ai-use-note.md` (step 5b2: always, for a run you drive; #1301)
   - `compliance/pending-releases/RELEASE-TICKET-REQ-XXX.md`
   - `compliance/evidence/REQ-XXX/implementation-plan.md` (copied for every risk class: the portal's release checklist wants a plan for every requirement; CI also uploads `compliance/plans/REQ-XXX/implementation-plan.md` if no copy is there, #1080)
   - any already-mandatory AI artefacts required by the risk/usage rules
   - if `compliance/pending-releases/BUNDLED-CHANGES-REQ-XXX.md` exists, regenerate the paired JSON manifest too and keep both aligned with the current approval scope
   - if `compliance/pending-releases/BUNDLED-CHANGES-REQ-XXX.md` exists, the canonical artefacts must carry the bundle narrative too:
     - release ticket includes `## Bundled Changes` or `## Absorbed Predecessor Releases`
     - `test-execution-summary.md` includes `## Bundled Release Context`
     - `security-summary.md` includes `## Bundled Release Context`
     - `ai-use-note.md` includes `## Bundled Release Context` when AI use is documented

   Run:

   ```bash
   MISSING=0
   for f in \
     compliance/evidence/REQ-XXX/test-scope.md \
     compliance/evidence/REQ-XXX/test-plan.md \
     compliance/evidence/REQ-XXX/test-execution-summary.md \
     compliance/evidence/REQ-XXX/security-summary.md \
     compliance/evidence/REQ-XXX/ai-use-note.md \
     compliance/pending-releases/RELEASE-TICKET-REQ-XXX.md
   do
     [ -f "$f" ] || { echo "MISSING: $f"; MISSING=1; }
   done
   [ "$MISSING" -eq 0 ] || exit 1
   ```

   If any required artefact is missing, halt with an explicit error and do **not** continue to Phase 4:

   > "Phase 3 incomplete — `test-execution-summary.md` is missing. This file satisfies the portal's Test Reports gate (`evidence_type=test_report`). Create it before opening the release PR."

5d. **Collect the Stage 3 operator sign-offs in one exchange, before the evidence commit (devaudit-installer#1200, #1212).** `srs-alignment.md`, `architecture-decision.md`, `risk-assessment.md` and `e2e-scope-decision.md` each end in an `## Operator sign-off` block (unticked `- [ ]` boxes, `**Reviewer:** <operator-name>`, `**Date:** <YYYY-MM-DD>`). They attest to the finished evidence, so the Phase 1 plan approval does not cover them, and they are not collected by editing four markdown files by hand. Run:

   ```bash
   bash scripts/check-operator-signoffs.sh REQ-XXX --json
   ```

   If it exits 0, continue. Otherwise print, for each file in the result: its path; its unticked boxes, verbatim; and a one-line summary of what to check, written by you from the artefact (for example "ADR-009 status is Accepted", "SRS items for AC1-AC4 are present", "residual risk ratings", "e2e scope matches the diff"). Then ask once, for all files: **"Reply `approved`, `updated and approved` (you edited the files yourself), or list the changes needed."**
   - **`approved`**: tick each box that applies (`- [x]`) and mark a conditional box that does not apply `- [~]` (for example the one of `adr-author`'s "If ADR:" / "If no-ADR:" pair that does not match the verdict; `check-operator-signoffs.sh` counts `- [~]` as answered), set `**Reviewer:**` to the GitHub login of the human running the session plus their git name (`gh api user --jq .login`, `git config user.name`; never the agent) and `**Date:**` to today, and add under the block `_Approved by <login> (<name>) in the Claude Code session on <YYYY-MM-DD>; recorded by the agent from the operator's explicit reply._`
   - **`updated and approved`**: re-read the files first and keep the operator's edits; then do the same.
   - **a list of changes**: edit the artefacts, show what changed, and ask again.

   Never tick a box or fill Reviewer without that explicit reply in this session; the Phase 1 PROCEED is not one. This holds under `approval.mode: dual_actor` as well: the agent only records the operator's reply. The signed files then go out in the same compliance commit as the rest of the evidence (step 6), so CI uploads them signed and there is no second upload. Re-run the check; it must exit 0 before step 6. `Compliance Validation` fails the release PR while any block is pending (`validate-compliance-artifacts.sh`).
6. **Organise artefacts** under `compliance/evidence/REQ-XXX/` with date-prefixed naming:

   ```
   compliance/evidence/REQ-XXX/
   ├── test-scope.md                     ← extracted in Phase 1 step 5b
   ├── test-plan.md                      ← extracted in Phase 1 step 5b
   ├── implementation-plan.md            ← copied from compliance/plans/ in step 6b
   ├── srs-alignment.md                  ← produced in step 1 by requirements-aligner
   ├── architecture-decision.md          ← produced in step 2 by adr-author
   ├── risk-assessment.md                ← produced in step 3 by risk-register-keeper
   ├── e2e-scope-decision.md             ← produced in Phase 2; verified in step 3b
   ├── uat-briefing.md                   ← step 3c (per uat.human_pack)
   ├── uat-test-procedure.md             ← step 3c
   ├── uat-execution-record.md           ← step 3c; completed by the UAT tester
   ├── YYYY-MM-DD_e2e-results.json
   ├── YYYY-MM-DD_playwright-report/
   ├── YYYY-MM-DD_traces/                ← per-test trace.zip + error-context.md
   ├── YYYY-MM-DD_unit-coverage/
   └── YYYY-MM-DD_screenshots/*.png
   ```

   Copy Playwright's `test-results/` folder verbatim into `YYYY-MM-DD_traces/` so trace-by-test-name is available for audit without walking the HTML report's hash-name index. For HIGH/CRITICAL releases the traces are part of the audit trail — _"what state was the page in when test X failed and was overridden?"_ answers in one `ls` instead of an HTML-report walk.

6b. **Copy `implementation-plan.md` from `compliance/plans/` to `compliance/evidence/` (devaudit-installer#226).** The CI validator (`validate-compliance-artifacts.sh`) expects `implementation-plan.md` in `compliance/evidence/REQ-XXX/`, not in `compliance/plans/REQ-XXX/`. Copy (not move) the file so the plan directory retains the original:

   ```bash
   cp compliance/plans/REQ-XXX/implementation-plan.md compliance/evidence/REQ-XXX/implementation-plan.md
   ```

   This ensures the pre-push hook's compliance validator check passes. The plan directory retains the original for in-flight reference; the evidence directory has the copy for CI validation and audit. Do this for **every** risk class, not only MEDIUM/HIGH: the validator only *requires* the plan for MEDIUM/HIGH, but the portal's release checklist shows "Implementation plan present" as missing for any requirement that has none (devaudit-installer#1080). As a safety net `upload-compliance-documents.sh` uploads the plan from `compliance/plans/` when the evidence folder has no copy.

6. **Evidence reaches the portal through CI, not from this session (devaudit-installer#1099).** The artefacts above are committed under `compliance/evidence/REQ-XXX/`; when the compliance commit reaches `$INTEGRATION_BRANCH`, the `Compliance Evidence Upload` workflow uploads them. Evidence types CI uploads include `screenshot`, `e2e_result`, `test_report`, `audit_log`, `compliance_document`, `manual_upload`, `srs_alignment` (from step 1), `architecture_decision` (from step 2), `risk_assessment` (from step 3), `e2e_scope_decision` (verified in step 3b). Find the run for that commit with `gh run list --workflow "Compliance Evidence Upload" --commit <sha>`, wait for it to finish (`gh run watch <run-id>`), and report the result. **If the run failed, report its URL to the operator and stop; do not retry from the session.**
7. **Verify the uploads landed.** Once the run succeeded, run `devaudit release status --json` (viewer key) and check the release shows the expected evidence. A missing artefact means CI skipped or failed it: report it to the operator; never upload by hand.
8. **Update `compliance/RTM.md`** with the portal link for each evidence row CI uploaded. A row whose upload did not land stays unverified: do not mark it verified. On `resume REQ-XXX`, re-check the `Compliance Evidence Upload` run for the latest compliance commit before proceeding to Phase 4.
8b. **Sign-offs were collected at step 5d (devaudit-installer#1212).** They are part of the evidence CI uploaded; nothing to collect here.
9. **Update SDLC status sticky** before exiting Phase 3: `bash scripts/update-sdlc-status.sh "$ISSUE_NUM" "Phase 3 complete — evidence committed and CI upload confirmed; SRS-alignment + ADR + risk-assessment artefacts attached" "Phase 4 — sdlc-implementer auto-continuing (open release PR)"`. While step 5d has pending sign-offs the NEXT text is instead `"Operator action — reply approved / updated and approved / changes for N pending Stage 3 sign-off(s): <files>"`.

### Phase 4 — Submit for UAT review (SDLC stage 4)

1. **Prepare the truthful release PR** — the PR that carries the UAT approval approval gate (`check-release-approval.yml`), always into `$RELEASE_BRANCH` from `$INTEGRATION_BRANCH` (e.g. `develop → main`). The implementation already landed on `$INTEGRATION_BRANCH` in Phase 2; this promotes it. (Note: if other work is also waiting on `$INTEGRATION_BRANCH`, this is a bundled release — every in-scope REQ keeps its own release record and Production approval.)

   **Sign-off guard (devaudit-installer#1200).** Before preparing the PR, run `bash scripts/check-operator-signoffs.sh REQ-XXX`. If it exits 1, halt: "Stage 3 sign-offs pending: <list>. Reply approved / updated and approved / changes to resume." and go back to Phase 3 step 5d. Do not open or refresh the release PR with an unsigned block.

   Before creating a PR manually, run the synced helper:

   ```bash
   ./scripts/prepare-release-pr.sh --apply --mode=update
   ```

   For a declared bundle the helper names every co-tracked REQ in the PR title (`+ REQ-122`) and summary (`Co-tracked:`), and it **refuses** (exit 1) when the bundle manifest omits commits merged to `$INTEGRATION_BRANCH` after it was generated (devaudit-installer#1283, #1288): run the `Regenerate it:` command it prints, commit the regenerated `BUNDLED-CHANGES-<core>.md` and `.json` through a compliance PR, then run the helper again. The develop-to-main PR fails Release Scope Integrity for the same reason.

   This is mandatory for devaudit-installer#312. It detects an existing open `$INTEGRATION_BRANCH → $RELEASE_BRANCH` PR, derives the current governing release from the current head, and ensures there is exactly one truthful release PR. If the existing PR is stale, the default `update` mode rewrites the title/body and comments with the refresh. Use `--mode=recreate` only when the operator explicitly wants the older PR closed and a new PR opened.

   If the helper reports multiple open release PRs, halt with: "Multiple open release PRs for `$INTEGRATION_BRANCH → $RELEASE_BRANCH`; operator action — close duplicates or choose the authoritative PR, then resume REQ-XXX." Do not open another PR.

   PR body per the SDLC PR template (see [`.github/pull_request_template.md`](../../../../../.github/pull_request_template.md)):
   - Closes #N
   - REQ-XXX
   - Risk: <class>
   - Evidence: `https://devaudit.ai/projects/<slug>/requirements/REQ-XXX`
   - For HIGH/CRITICAL: Four-eyes attestation: `@<reviewer-username>`
   - For HIGH/CRITICAL: Rollback plan: reference to `compliance/plans/REQ-XXX/implementation-plan.md` §Rollback
   - Test plan
   - SDLC checklist

2. **Check who approves, by `sdlc-config.json` `approval.mode`** (default `dual_actor`):
   - **`dual_actor`** (presets C and D): verify the UAT reviewer ≠ skill-trigger user for HIGH/CRITICAL. If they match, halt with a configuration error: "HIGH/CRITICAL risk requires an independent UAT reviewer; the configured reviewer matches the trigger user — fix the four-eyes attestation slot in the implementation plan and re-run."
   - **`solo_with_gap`** (presets A and B): do **not** halt, for any risk class (the gap and the attestation are the same for LOW, MEDIUM, HIGH and CRITICAL; a project that needs independence for high-risk work uses preset C or D). Instead require both before handing off for approval: (a) the control-gap `RISK-NNN` entry is signed off (the `risk-register-keeper` Phase 4 check), and (b) a `## Sign-off (solo, recorded gap)` section on the release ticket stating that the approver is the author, that the human independently reviewed the diff before clicking _Approve_ in the portal, and linking the RISK entry. Without both the skill refuses to hand off. The portal's approval policy must also allow it (`devaudit doctor` reports a disagreement as `approval-policy`).

   **Actor type, as the explanation.** The AI tooling (the skill-trigger) and the human operator (the portal-approver) are distinct actors; that is why the skill never approves anything itself. It is the explanation, not the condition: under `dual_actor` the condition is a different reviewer, under `solo_with_gap` it is the signed-off RISK entry plus the attestation above. Under `dual_actor` record the interpretation on the release ticket under `## Sign-off (dual-actor)`.

3. **Apply labels** — `awaiting-uat-review`, `risk:<class>`.
4. **Comment on the issue.** Post the `manual` comment, or the `auto` comment when `uat.mode` is `auto` and the UAT pack applies (step 4a then runs and the reviewer is not asked to execute the procedure). **`manual`:** "Implementation complete. PR #M opened. Evidence on portal: <release URL>. Reviewer action — in the portal (`<base_url>/projects/<slug>/releases/<id>`, your own login): click **Submit for UAT review** if it is not submitted yet, perform UAT by executing `compliance/evidence/REQ-XXX/uat-test-procedure.md` and completing `uat-execution-record.md` (read `uat-briefing.md` first; links in the release ticket under `## UAT pack`), record it in the portal. Before approving: the operator lands the completed record through a PR into `$INTEGRATION_BRANCH` and waits for its `Compliance Evidence Upload` run, so the record is on the portal when the reviewer approves (devaudit-installer#1212). The release PR's head is `$INTEGRATION_BRANCH`, so that commit moves it and re-runs every required check on the release PR, the release-gate E2E tier included: land the record as soon as UAT is done, so the checks are green again by the time the reviewer approves (devaudit-installer#1228). Then approve or request changes. Resume with `resume REQ-XXX` once UAT approval is granted on the portal." **`auto`:** "Implementation complete. PR #M opened. Evidence on portal: <release URL>. The agent will now execute the UAT procedure on the UAT environment (step 4a) and land `uat-execution-record.md` for your review. Reviewer action, once that PR is merged: in the portal (`<base_url>/projects/<slug>/releases/<id>`, your own login) click **Submit for UAT review** if it is not submitted yet, read the record and the evidence under `compliance/evidence/REQ-XXX/uat/`, tick your decision, sign, and record the UAT outcome. Resume with `resume REQ-XXX` once UAT approval is granted on the portal."
4a. **Agent-executed UAT, only when `uat.mode` is `auto` (devaudit-installer#1246).** Skip this step when `uat.mode` is `manual` (the default), when the UAT pack does not apply (step 3c), or when the operator has said the run is to be done by hand; then the comment in step 4 stands. In `auto` the agent executes `uat-test-procedure.md` and a human reviews the result; the agent never records or submits UAT in the portal, and never signs. `auto` is allowed for every risk class, HIGH and CRITICAL included, because the human review is always required.
   - **Before starting.** The build under test must be deployed to the UAT environment named in `uat-briefing.md`, and the operator preparation items in the record (migrations, accounts, data) must be initialled. If not, stop and ask the operator; do not do them yourself. Changing an application setting or loading data is an **operator action**: list it as a precondition in the record and wait for the operator. It is never performed by the agent.
   - **Accounts.** Use only the UAT accounts the briefing's accounts table names, read from the environment variables it names (names only in the file, never values). Never a production or personal account, and never one you create. A step whose account is not available is `BLOCKED`, not guessed.
   - **Execute.** Drive the UAT environment with a browser (the project's Playwright tooling, or the harness's browser) and run each step exactly as written: the action click by click, the expected result compared with what is on screen. Record the actual result and `PASS`, `FAIL` or `BLOCKED` per step. Honour "stop if fails". Take the screenshot the step names; where a screenshot is not practical, save the relevant page text as a `.txt` file with the same base name. Store all of it under `compliance/evidence/REQ-XXX/uat/`. An action you take beyond the steps (a login, clearing a cookie) goes in the record's "Actions taken by the agent" table with the account used.
   - **Record.** Edit `uat-execution-record.md`: front matter `execution_mode: agent_executed`, `executed_by` set to the agent and its version, `tested_sha` set to the build under test; the header, results (with each evidence file name), deviations, defect log, summary counts, AC coverage and a recommendation. Leave the independence declaration, "Reviewed by", the reviewer decision and the sign-off table to the human reviewer. `validate-compliance-artifacts.sh` fails the PR if `executed_by` is missing or a named evidence file is not in `uat/`.
   - **Land and hand off.** Commit the record and the `uat/` files on a branch and open a PR into `$INTEGRATION_BRANCH` (the same landing as step 4: it must be on the portal before the reviewer approves). Then tell the reviewer: read the record and the evidence; under `dual_actor` confirm you did not write the change; tick "The agent's results are accepted" or "A manual re-run is required"; sign; record the outcome in the portal with execution mode **agent-executed** (if the portal offers the field) under your own login. If the reviewer requires a manual re-run, the same file is overwritten by the tester's run with `execution_mode: manual`; do not re-execute.
   - **A failed or blocked run** is reported as such. Do not retry until it passes, do not edit expected results, and do not mark a step `PASS` on a judgement call; a defect goes in the log and the reviewer decides.
5. **Inspect PR blockers before handoff (devaudit-installer#304).** Run `gh pr view <N> --json mergeStateStatus,reviewDecision,statusCheckRollup,url` and categorize the state:
   - `reviewDecision` not approved → human approval blocker; hand off to the reviewer.
   - Release Approval Gate failing while portal state is not `uat_approved` → portal approval blocker; hand off to portal UAT reviewer.
   - Release Approval Gate failing while portal state is `uat_approved` → retry path below.
   - Release Approval Gate failing while portal state is `deferred` → the release was deliberately deferred by a portal admin (the gate gives a specific message and stays failed). This is not a blocker to retry or work around: ask the operator whether to resume it (admin-only, see "Closing a release PR without releasing") or leave it deferred and merge nothing.
   - Compliance validation / evidence completeness failing → real workflow or evidence defect; fix or create a follow-up PR before handoff.
   - Checks pending → wait/poll until terminal before declaring the PR ready.
   - Stale PR context detected by `prepare-release-pr.sh` → rerun the helper in `--apply` mode and repeat this blocker inspection.

   **Executable loop (devaudit-installer#304).** Use the bundled watcher rather than a one-shot `gh` read when the PR is blocked or waiting:

   ```bash
   node SDLC/bin/devaudit-sdlc.cjs \
     --watch-pr=<N> \
     --repo <owner/name> \
     --req XXX \
     --release REQ-XXX \
     --project-slug <project-slug> \
     --base-url <devaudit-base-url>
   ```

   The watcher persists retry state in `.sdlc-pr-watch.json`, polls `gh pr view` + `gh pr checks`, re-runs likely flaky workflows automatically, and re-runs the Release Approval Gate when the portal is already approved but GitHub has not converged yet. For a release PR (`$INTEGRATION_BRANCH -> $RELEASE_BRANCH`), it must not call the PR green until the full required release check set has reached terminal success: `Quality Gates`, `Release Scope Integrity`, `Compliance Validation`, `DevAudit Release Approval`, and `E2E Regression Suite`. Use `--once` when you only need a single classification pass.

5a. **Required-gate failure triage (devaudit-installer#1016, R1/R3).** If any required check on the release PR is failing - `E2E Regression Suite` first (the tier on the release PR is the project's `release_gate_tier`: critical by default, smoke or full when configured), then `Quality Gates` (including the dependency audit), `Release Scope Integrity`, `Compliance Validation` - do **not** proceed to UAT, evidence upload or the Phase 4 hand-off. The watcher (`--watch-pr`) already comments on the issue and updates the sticky within one poll of a red required check; act on it now:

   - End the turn **`[Blocked]`**. List every failed spec/step with its error excerpt and run URL (`gh run view <id> --log-failed`, or the `e2e-regression-results.json` artifact), and state: *"This release is blocked until one of the two paths below is completed."*
   - Delegate classification to `e2e-test-engineer` Phase 6 (flake / test bug / application defect / seed-data gap): `Skill(name: "e2e-test-engineer", args: "Phase 6 triage - release PR required-gate failure for REQ-XXX. Failed: <specs + run URL>. Classify each, produce the E2E failures & triage rows, and draft the accepted-exception record only if the operator chooses Accept.")`.
   - Offer **exactly two paths** and wait for the operator to choose:
     - **(a) Fix** - a `fix/<issue#>-<slug>` PR into `$INTEGRATION_BRANCH` (note: when the release PR's head is `$INTEGRATION_BRANCH` this moves the head and re-runs the release checks), then a green re-run on the new PR head SHA. The earlier failed execution is then resolved in the portal as `retry_passed`, with the passing cycle as the resolving cycle, by a project admin (release page, journey panel).
     - **(b) Accept** - a documented exception, **never automatic**: copy `references/e2e-accepted-failure.md.template` to `compliance/evidence/REQ-XXX/accepted-e2e-failure-<spec>.md`; fill the failure table, evidence of classification, **impact assessment** (affected journeys and requirements, data/security/compliance exposure, blast radius, likelihood and severity, compensating controls or manual verification performed), why it does not block this release, the **decision-maker, date and review date**, and open a **tracking issue** (label `accepted-e2e-failure`) holding the fix plan. Check it with `bash scripts/validate-risk-acceptance-record.sh --kind e2e <record>`. A project admin then resolves the failed execution in the portal (release page, journey panel) as `accepted_exception`, with the reason, the tracking issue URL as the remediation reference, and the committed record named in the reason; CI uploads the committed record as evidence type `accepted_e2e_failure`.
   - **Recording the decision never requires merging into the release head** (R3): a project admin records it in the portal (journey panel on the release page: `retry_passed`, `superseded`, `accepted_exception` or `incident_remediated`), which clears the portal's `execution_triage_missing` directly. A compliance-record PR is optional and must never be a prerequisite for the release PR going green. The portal mirrors an `accepted_exception` onto the release check of the same run when that match is unambiguous, and resolves a **cancelled** run as `superseded` once a later run in the same stage passes, so cancellations need no triage; failures and timeouts still do.
   - After the decision, **regenerate `test-execution-summary.md`** (R11): refresh the `CI as of:` stamp, re-render the Test executions table with `render-test-executions.sh` so every CI attempt (including the failed one) is listed, fill `## E2E failures & triage`, and run `bash scripts/validate-test-summary.sh`. The summary must never read PASS while a failure is unresolved, and "known unrelated flakes" is not evidence.
   - The silent route is closed: a failure is either fixed or accepted with a record, in the portal and in the summary.

   **Dependency-audit gate failures (devaudit-installer#1017).** A failing `Quality Gates` dependency-audit step with no code change - newly disclosed advisories, often repo-wide, with the release PR's head being `$INTEGRATION_BRANCH` - is the same fix-or-accept decision, with these specifics:
   - Read `dependency-risk-evaluation.json` from the failing run (the `ci-results` artifact): `unresolved[]` gives each advisory's ID, severity, package, installed version, dependency path and what introduced it. Add fix availability from `npm audit --json` (`fixAvailable`). List them for the operator and end the turn `[Blocked]`.
   - **(a) Fix** - a dependency bump PR (`fix/<issue#>-<slug>` into `$INTEGRATION_BRANCH`), classified by the real semver bump. Note that it moves the head of a release PR whose head is `$INTEGRATION_BRANCH` and re-triggers its checks against the same audit, so land it first rather than merging compliance PRs ahead of it.
   - **(b) Accept** - never automatic. Copy `references/dependency-risk-acceptance.md.template` to `compliance/security/risk-acceptances/<advisory-id>.md` and fill advisories, reachability and exploitability (with how it was checked), impact assessment, compensating controls and remediation; open a tracking issue labelled `accepted-dependency-risk` whose body carries `Review by: YYYY-MM-DD`; check the record with `bash scripts/validate-risk-acceptance-record.sh --kind dependency <record>`. Then add one entry per advisory and dependency path to `compliance/security/accepted-vulnerabilities.json` (`"schemaVersion": 2`, the fields `evaluate-npm-audit.sh` lists, plus `acceptanceRecord` pointing at the record and `remediationIssue` equal to the record's `tracking_issue`, `expiresAt` no later than the record's `review_by`). The gate re-evaluates on the next push; an entry whose record is missing, invalid, mismatched or expired fails the gate again, and `devaudit doctor` (`accepted-exceptions`) flags entries expiring within 14 days. The records upload as evidence type `accepted_dependency_risk`.

5b. **AC coverage before the UAT handoff (devaudit-installer#1096).** The portal marks an acceptance criterion "tested" only from a Playwright result whose test is tagged to that AC; a screenshot alone leaves it "untested", and nothing else tells the approver why. Run `devaudit doctor --json` and read the `test-tiers` entry's `acCoverage` (and its findings whose subject starts with this `REQ-XXX`). It is local and static: no portal call, no PAT. `not-listed` means doctor could not see a tier project in this environment (`playwright.config.ts` defines it only under a variable), not that a test is missing: run doctor again with that variable set, then use the result. For every AC that is not `covered`, list it in the handoff comment with the three options and leave the choice to the operator: (a) **add or retitle a test** as `[REQ-XXX][ACn]` (it then runs at feature-PR time and counts as tested); (b) **raise the release gate** (`devaudit configure set release_gate_tier full`) so a test that only lives in the `regression` project is re-run on the release PR; (c) **mark the AC not applicable on the portal** with a reason (project admin, "Mark not applicable" on its row, the flow in step 6a). `screenshot-but-no-test` and `no-test` need a decision; `covered, not re-run on the release PR` is information. This check reports and never blocks the release by itself. Not checked for non-Playwright runners (it says so).
6. **Hard stop only after blocker classification.** Phase 4 ends here. Do not proceed to merge; the human's next action is reviewing on the portal or clearing the categorized blocker above.
6a. **Requirements with no UI to screenshot.** The portal marks a requirement `covered` only from screenshot evidence for its acceptance criteria. A REQ with nothing to screenshot (dependency or CVE remediation, CI, config or docs change) stays `pending` in the release's Requirement coverage and the release page lists it in the guidance panel. Tell the operator, in the Phase 4 handoff, to mark it **Not applicable** on the release page (Requirement coverage, "Mark not applicable" on its row, with a reason; project admin only). The skill does not change requirement status itself.
7. **Require a separate UAT record.** Submitting for UAT review is a queue transition only, and so is no evidence UAT passed. Run `devaudit release check` (read-only) before the handoff; when it passes, tell the reviewer to click **Submit for UAT review** on the release page (`<base_url>/projects/<slug>/releases/<id>`), perform UAT, and record it there under their own login before approving. A failed UAT needs a remediation reference and returns to the change-request loop. The skill never runs a script to record or submit UAT, and must not create a passing UAT record on behalf of the reviewer.
8. **Update SDLC status sticky** before halting: `bash scripts/update-sdlc-status.sh "$ISSUE_NUM" "Phase 4 — truthful release PR #<N> prepared against $RELEASE_BRANCH; blockers classified" "Operator action — open the release in the portal (URL in the issue comment), Submit for UAT review, perform UAT, record UAT in the portal, then approve or request changes on the portal; sdlc-implementer halts until you ping resume REQ-XXX"`. This is a critical handoff — the sticky must reflect that the agent has stopped + the operator is on the hook.

**When a PR has waited more than 30 minutes for CI** (queue plus run, with nothing failing), invoke `Skill(name: "ci-cycle-time", ...)` (DevAudit-Installer#1351): it measures where the time went and ranks the fixes, and hands the chosen ones to `devaudit-configure`. Do not change the pipeline from here.

**When an external gate hangs or fails for unrelated reasons.** A required gate may fail for reasons outside the change's scope — flaky infra, an unrelated regression test that hangs at hour-plus runtime with no log activity, a known-failing suite. When this happens:

1. **Verify it's actually unrelated.** Read the failure (or the lack of one). If it's the change's fault, fix it; this section does not apply. **If the pattern is a different, seemingly-unrelated E2E spec failing on each retry of the same gate** (not the same spec every time), that's a suite-reliability signature, not a per-spec flake to wave off individually — invoke `Skill(name: "e2e-ci-reliability", args: "<gate name + summary of which specs failed across which retries>")` to classify it (accumulated degradation, cold-compile, or a host ceiling) before deciding whether cancel-and-admin-merge is warranted. This is also the skill to invoke for a general CI-health/reliability review independent of any specific test-content change — e.g. when the regression tier has grown large enough that sharding is worth considering, outside the context of a specific gate failure.
2. **Document the rationale on the PR.** A sticky comment naming: which gate, what the failure was, why it's unrelated to the change, and what concrete fallback verification is available (for example, a consumer-configured regression run or post-deploy verification).
3. **A failed required gate is never waived silently (devaudit-installer#1016).** If the operator decides to accept the failure rather than fix it, that is path (b) of step 5a: a documented exception record is mandatory, and the portal triage is recorded by a project admin in the portal (release page, journey panel). **Cancel-and-admin-merge is allowed** (for a gate that *hung*, not one that reported failures) when **all three** hold: (a) ≥3 other required gates are green, (b) the change has no scope-overlap with the failing gate (e.g. service-layer fix vs hung UI e2e, or an `E2E: N/A by scope` test-plan), and (c) a concrete fallback verification exists (a consumer-configured regression run, manual dispatch, or post-deploy smoke). If any of the three fail, hold the merge and surface the blocker to the operator.
4. **Record the decision in the release ticket.** The release ticket's `## Verification` section must mention the cancelled gate by run-ID and the fallback that justifies bypassing it. Auditors look here first.

**When the cancel-and-admin-merge conditions are NOT met.** If only one or two of the three conditions hold, the skill cannot bypass the gate. Escalation path:
- Update the sticky: "Phase 4 BLOCKED — gate <name> failing for unrelated reasons. Cancel-and-admin-merge conditions not met (<which condition failed>). Operator action — resolve the gate, re-classify it as unrelated with evidence, or accept the risk and admin-merge manually."
- If the operator chooses to admin-merge manually (outside the skill), on `resume REQ-XXX` the skill should detect the PR is merged and proceed to Phase 5.
- Timeout escalation: if the gate hasn't resolved in 24 hours (configurable via `sdlc-config.json:phase4.gate_timeout_hours`), escalate the sticky to "Phase 4 BLOCKED 24h — gate <name> still failing. Escalation required."

**Release Approval Gate retry (devaudit-installer#211 Gap 17).** If the Release Approval Gate check fails on the PR and the portal approval was already given (API sync delay, stale cache), retry logic: re-run the Release Approval Gate workflow up to 3 times with 30-second intervals (`gh workflow run check-release-approval.yml` or trigger via `workflow_dispatch`). If it still fails after 3 retries: halt — "Release Approval Gate still failing after 3 retries. Portal may show approval but the gate can't verify it. Operator action — check the portal release status manually, verify the API key is valid, and re-run the workflow from GitHub Actions if needed."

**Auto-refresh on UAT approval (devaudit#562, devaudit-installer#283, #351).** When the portal's UAT approval is granted, the portal automatically sends a `repository_dispatch('release-approved')` event to the consuming project's repo. This triggers `check-release-approval.yml` to re-run without manual intervention and create a fresh passing `DevAudit Release Approval` check run on the approved PR head SHA. The retry logic above is still needed for edge cases (API sync delays, network issues), but the common path is now fully automated. If the auto-refresh doesn't fire (e.g. portal GitHub trigger misconfigured), the manual retry sequence above remains the fallback.

### Phase 5 — Finalise or change-request loop (SDLC stage 5)

Invoked separately by the user after UAT activity on the portal. Trigger: "resume REQ-XXX", "REQ-XXX UAT done", or just re-firing the skill on the same issue.

0. **Re-read state (devaudit-installer#226).** On resume, reconstruct state from the filesystem before acting:
   - Re-read `compliance/RTM.md` to check the REQ-XXX row's current status.
   - Check whether `compliance/pending-releases/RELEASE-TICKET-REQ-XXX.md` still exists (not yet moved to `approved-releases/`).
   - Check `git log` for the merge commit on `$RELEASE_BRANCH`.
   - If resuming after an environment detour (not a UAT approval), re-read `compliance/evidence/REQ-XXX/` to see which artefacts already exist and resume at the appropriate phase.

1. **Read portal state with `devaudit release status --json` (devaudit-installer#876, #1099).** Never raw `curl`, and never the uploader key: `release status` reads with the person's own viewer key (environment `DEVAUDIT_VIEWER_API_KEY`, else the CLI config folder). Inspect `status`. **Why:** this is a read-only lookup — it never uploads evidence, creates a release, or approves anything — so it uses the credential that structurally cannot mutate anything, even if the local environment running the skill is compromised. See [`docs/credentials.md`](../../../../../docs/credentials.md) for the credential model. Retry up to 3 times with exponential backoff (5s, 15s, 45s) when the command reports the portal unreachable (exit 4). If all retries fail, halt — "Portal unreachable. Cannot determine UAT approval state. Operator action — verify portal availability, then ping `resume REQ-XXX`." If it reports no viewer key (exit 3), halt — "No working viewer key on this machine. Operator action — run `devaudit doctor --fix` (or `devaudit auth viewer-key set`), then ping `resume REQ-XXX`." Never guess the portal state. No other Phase 5 step changes — this substitution is scoped to this one read.

2. **Branch on state:**
   - **UAT approved** → run stage 5:
     - **Bundled-release state is already covered by step 1 (devaudit-installer#817).** A declared bundle (Phase 1 step 4) shares exactly one portal release across every `co_tracked` REQ member, keyed by the primary/bundle-key REQ — a declared bundle is one portal release with one UAT approval (devaudit-installer#955), so there is no per-REQ portal state left to enumerate separately. Step 1's read of that one release's state is authoritative for every bundled REQ. If it's `uat_changes_requested`: halt — "The bundle's shared release <primary-REQ> has changes requested on the portal. Cannot merge until it's re-approved." If it's still `uat_review`: halt — "The bundle's shared release <primary-REQ> is still pending UAT review." If it's `uat_approved` (or `prod_review`/`prod_approved`/`released`): proceed with merge. (For a non-bundled single-REQ release, step 1's read of REQ-XXX's own release state is this same check — nothing else to enumerate, same as before #817.)
     - **UAT execution record check (devaudit-installer#1198, #1212).** When the UAT pack applies (step 3c), read `compliance/evidence/REQ-XXX/uat-execution-record.md` on `$INTEGRATION_BRANCH` before merging. It must have no empty PASS / FAIL / BLOCKED cell in `## Results`, no `REPLACE` marker outside HTML comments, and a name and date for both the tester and the operator under `## Sign-off`. When the front matter says `execution_mode: agent_executed` (step 4a), the agent is the executor and it needs instead a named reviewer with a date, a ticked reviewer decision, and the operator's name and date. It should have landed before the UAT approval (Phase 4 step 4). If it is incomplete, halt: "UAT execution record incomplete or not landed: the tester's completed record must be on `$INTEGRATION_BRANCH` and uploaded before UAT approval. Operator action — land it, re-request UAT approval if it was approved without it, then ping `resume REQ-XXX`." Never commit the record at merge time. For a manual run never fill the tester's results yourself; for an agent-executed run the results are the agent's (step 4a), but never fill the reviewer's declaration, decision or sign-off.
     - `gh pr merge <M> --merge` (merge commit; `--squash` and `--rebase` are blocked by branch protection on SDLC repos and would break the audit trail).
     - **Before watching `post-deploy-prod.yml`**, verify the workflow exists and has triggered: `gh run list --workflow post-deploy-prod.yml --limit 1 --json status,conclusion`. If no run appears within 5 minutes of the merge, halt — "post-deploy-prod.yml did not trigger after merge. Check workflow configuration, secrets, and deployment platform. Operator action — run `gh workflow run post-deploy-prod.yml` manually, then ping `resume REQ-XXX`."
     - **Gate topology:** when a host waits for CI before deploy, only pre-deploy eligibility belongs to the main-push suite. Post-deploy evidence and full regression trigger from a successful production `deployment_status`, not that same push. If the provider skipped the SHA due to CI gating, redeploy that exact SHA before running post-deploy verification.
     - Watch `post-deploy-prod.yml` via `gh run watch` — block until the workflow reaches a terminal state. Wrap in a timeout (30 minutes default, configurable via `sdlc-config.json:post_deploy.timeout_minutes`). If the timeout fires: halt — "post-deploy-prod.yml has not reached a terminal state in N minutes. The deployment may be stuck. Operator action — check hosting platform logs, decide whether to wait or rollback, then ping `resume REQ-XXX`."
     - Treat `post-deploy-prod.yml` success as necessary but not sufficient. The workflow must also confirm the hosting platform's GitHub deployment status for the merged SHA reached terminal `success`. If it reports `deployment_status_timeout`, `deployment_status_missing`, or terminal failure, remain blocked and preserve the deployment ID, SHA, environment, final observed state, target URL, elapsed time, and independent health-probe result. A successful health probe is corroboration only, never deployment-status proof. Halt — "The host deployment for <sha> is not terminal-successful after merge. Do not approve Production or mark Released. Operator action — inspect provider logs, fix forward or rollback, then rerun post-deploy verification once the production state is understood."
     - Verify production smoke evidence uploaded (`--environment production`) at `https://devaudit.ai/projects/<slug>/releases/<version>`.
     - **Post-deploy full-regression triage gate (devaudit-installer#844).** The post-deploy regression E2E tier (#821, [`Test_Strategy.md`](../../Test_Strategy.md) §"E2E gating model — three tiers") runs as evidence against this release, not a merge/deploy gate — `CHECK_REQUIRED=false` by design, so its own failures never blocked the merge or the deploy above. But the portal enforces a separate, stricter rule at release-**closure** time: every failed test execution tied to this release needs documented incident/non-incident triage before "Mark as Released" succeeds — attempting it without that triage returns a raw `Test execution <uuid> is failed without a documented incident or non-incident triage` error. This is intentional, designed behaviour, not a bug to route around — check for it now, before the operator hits it cold:
       - Run `devaudit release status <REQ> --json` (viewer key, same read as step 1). An execution blocks closure when it is in `.executions[]` with `outcome` `failed` or `timed_out` and an empty `resolution_type`.
       - **None failed** → proceed, nothing to do here.
       - **Some failed** → delegate classification to `e2e-test-engineer`'s Phase 6 triage buckets (flake / test bug / application defect / seed-data gap): `Skill(name: "e2e-test-engineer", args: "Phase 6 triage — post-deploy full-regression failures for REQ-XXX, release <version>. Failed executions: <list of spec/execution IDs>. Classify each and file incidents with the `incident` label + `### Framework attribution` section per the standard convention where warranted.")`. `e2e-test-engineer` returns a classification per failure plus any filed incident links.
       - **Recording that triage decision in the portal (devaudit-installer#845(c), #1099).** Resolving a failed execution is a portal action by a **project admin** (release page, journey panel), not something this session or a script does: the uploader key is CI-only. Choose each resolution with [`references/phase5-triage-decision-table.md`](./references/phase5-triage-decision-table.md) (flake with a passing rerun, superseded run, accepted exception, fixed forward, open defect), and note there that the post-deploy run tests the deployed SHA, so a spec fix merged to `develop` later cannot give a `retry_passed` for an already-released SHA. **This hand-off is a hard step, not a note.** Fill [`references/phase5-triage-handoff.md.template`](./references/phase5-triage-handoff.md.template) (executions blocking closure, the git steps, the portal step, the order) and post it both as the comment on the issue and in chat, with the release URL; the sticky NEXT line names how many executions still block closure. Never leave "Mark as Released" failing with only the raw portal error as explanation. After the admin confirms, re-read the executions with `devaudit release status --json`.
     - **Read `production_review.terminal_status` from `sdlc-config.json`** (default: `prod_review`). Branch:
       - If `released` (Option B): CI's `post-deploy-prod.yml` already moved the release to `released`; confirm it with `devaudit release status --json`.
       - If `prod_review` (Option A, default): after `post-deploy-prod.yml` completes, the release is at `prod_review`. Update the sticky to "Phase 5 — production deployed; awaiting prod approval on portal" and halt. The operator clicks "Approve Production" (`prod_review` → `prod_approved`) then "Mark as Released" (`prod_approved` → `released`) in the portal. On next `resume REQ-XXX`, the skill reads the portal state — if `released`, finalise (close issue, update sticky to terminal). If `prod_approved`, prompt the operator to click "Mark as Released". If still `prod_review`, report "awaiting production approval" and stop.
     - Comment on the issue: "Released. Production smoke evidence: <link>." (only after release status is `released`)
     - **Phase 5 close-out — mandatory automated reconciliation.** After the portal release is `released`, wait for the portal's `repository_dispatch('release-closed')` event to open `chore/close-out-REQ-XXX` against `$INTEGRATION_BRANCH`. Verify the PR updates the RTM, moves the ticket to `approved-releases/`, and moves manifest-listed predecessors to `superseded-releases/`. Review and merge the close-out PR only after its required checks are terminal green on its current head SHA. If no PR appears, manually dispatch the Release Close-out workflow. Use `scripts/close-out-release.sh` locally only for documented recovery/catch-up; never make a normal direct close-out commit to a protected branch.

       These steps are mandatory — "PR merged" or "release marked Released" is not complete until the automated close-out PR has merged or a documented fallback reconciliation is complete. Without it, CI can keep uploading evidence against a completed REQ and pollute the audit trail.
     - **Update SDLC status sticky** to the terminal state: `bash scripts/update-sdlc-status.sh "$ISSUE_NUM" "Phase 5 complete — release marked Released; production smoke evidence uploaded; automated close-out reconciled RTM and release ticket" "Done — close issue + retire feature branch (sdlc-implementer halts)"`.
     - Close the issue only after close-out reconciliation completes.
     - If production smoke fails: do NOT mark as Released. **Delegate incident filing to `governance-doc-author` (devaudit-installer#210 §6c)** — invoke `Skill(name: "governance-doc-author", args: "Production smoke failure for REQ-XXX. File an incident issue with the `incident` label + `### Framework attribution` section (ISO29119.3.5.4 + SOC2.CC7.2), severity `blocker`. Include the production URL, git SHA, testExecutionId (CI run ID), and smoke results in the issue body.")`. Page the on-call per the project's incident playbook, follow the rollback plan from the implementation plan. If the rollback also fails: update the sticky to "Phase 5 CRITICAL — production smoke failed AND rollback failed. Production is in a broken state. Operator action — page on-call immediately, engage hosting platform support, declare incident per the project's incident playbook. This is beyond the skill's scope." Do NOT attempt further automated remediation. **Update the sticky** to reflect the incident state: `… "Phase 5 BLOCKED — production smoke failed; INCIDENT issue #N filed" "Operator action — read INCIDENT #N + execute rollback per plan"`.

   - **Changes requested** → run change-request loop:
     - Fetch change-request comments from the PR (`gh pr view <M> --comments`) and from the portal release page.
     - **Classify the change request (devaudit-installer#210 §6b, devaudit-installer#212 Gap 6):** Assess whether the change request is a **defect** (the implementation doesn't match the AC — the reviewer found a bug), a **requirements gap** (the reviewer identified behaviour that should have been an AC but wasn't — the plan was incomplete, not the implementation), or a **scope change** (the reviewer wants new behaviour this REQ genuinely shouldn't deliver).
       - **If it's a defect:** Delegate to `e2e-test-engineer` to file the incident with the `incident` label + `### Framework attribution` section before fixing. Invoke `Skill(name: "e2e-test-engineer", args: "Phase 6 triage — UAT reviewer found defect in REQ-XXX. Change-request comment: <summary>. Triage and file application defects with the `incident` label + `### Framework attribution` section per the standard convention.")`. `e2e-test-engineer` returns with a summary of filed incidents. Then fix the defect in the same Phase 2 re-run. This ensures UAT-discovered defects produce `incident_report` evidence, closing `ISO29119.3.5.4` for the defect — not just silently fixing it.
       - **If it's a requirements gap:** Trigger the [requirements gap flow](#requirements-gap-flow-devaudit-installer212) with the reviewer's feedback as the gap report. The operator decides: accept the gap (ship without the edge case), amend the ACs (add the edge case as a new AC, update plan + SRS, re-walk Phase 2-3), or file a follow-up REQ. If "amend" is chosen, the change-request iteration includes the new AC in the delta-plan section, `requirements-aligner` is re-invoked for the new AC, and the SRS is updated. Do NOT file an incident — the plan was incomplete, not the implementation buggy. Do NOT use the scope-expansion halt gate — this is a plan quality issue, not a scope creep request.
       - **If it's a scope change:** Use the existing scope-expansion halt gate (REQ-SKILL-IMPLEMENTER-019) — file a separate issue or amend the REQ scope. Do NOT file an incident — the AC itself needs amendment, not a defect fix.
     - Add a new `## Change-request iteration N` section to `compliance/plans/REQ-XXX/implementation-plan.md` describing what changed and why.
     - **Update the release ticket status** (`compliance/pending-releases/RELEASE-TICKET-REQ-XXX.md`): set `**Status:**` to `CHANGES REQUESTED — ITERATION N` when entering the iteration. Commit the ticket update alongside the delta-plan section in the same iteration commit.
     - Re-run Phase 2 (implement + test) for the requested changes — same delegation to `e2e-test-engineer` for any e2e work.
     - Re-run Phase 3 (evidence) for the new/changed artefacts only; existing evidence stays. After evidence re-compile completes, update the release ticket status to `TESTED - PENDING SIGN-OFF (ITERATION N)`.
     - Push to the same branch (no force-push). The PR auto-updates.
     - Re-request UAT review on the portal: `POST /api/projects/<slug>/releases/<version>/approval-requests`.
     - Comment on the issue: "Change requests addressed in commits <SHAs>. UAT re-review requested."
     - **Update SDLC status sticky** for the re-review handoff: `bash scripts/update-sdlc-status.sh "$ISSUE_NUM" "Change-request iteration N applied; PR pushed; re-review requested" "Operator action — re-review on portal; sdlc-implementer halts until you ping resume REQ-XXX"`.
     - Hard stop again. The portal's release-approval state has reset; UAT must explicitly re-approve.
     - **After UAT re-approval (Phase 5 happy path):** update the release ticket status to `APPROVED — READY FOR MERGE`. After merge + deploy + prod verification: update to `RELEASED`. If rejected: update to `REJECTED — AWAITING OPERATOR DIRECTION`.
     - **Iteration cap (N=5).** If the change-request loop reaches 5 iterations without convergence, halt and ask the user to choose:
       - **Abandon:** Close the PR (`gh pr close <M>`), close the issue with "REQ-XXX abandoned after N=5 change-request iterations without convergence", update RTM status to `ABANDONED`, update release ticket status to `ABANDONED — ITERATION CAP REACHED (N=5)`, update sticky to terminal. Skill halts.
       - **Split:** Halt with "Recommend filing separate issues for: <inferred sub-scopes>. Close this PR after splitting. Each new issue gets its own `sdlc-implementer` invocation." The skill does not perform the split — it surfaces the recommendation and stops.
       - **Restart from fresh plan:** Keep the same REQ-XXX number (the portal release already exists). Archive the current implementation plan (`mv compliance/plans/REQ-XXX/implementation-plan.md compliance/plans/REQ-XXX/implementation-plan-v1-archived.md`), re-run Phase 1 from step 5 (write new plan). The PR stays open — the new plan's implementation replaces the code on the feature branch. Reset the iteration counter to 0.

   - **Portal state `deferred`** → halt. Report "Release <version> is deferred on the portal (deferred by an admin; `deferredReason`/`deferredUntil` are returned by `GET /api/ci/releases/resolve`)." Do not merge, retry the gate, or resume it yourself: resume is admin-only and needs a human PAT or portal session (see "Closing a release PR without releasing"). A resumed release returns to `draft`, so UAT must be re-requested afterwards. If the ticket carries `Release intent: deferred-to-next`, the work ships under the absorbing release instead.

   - **Still pending UAT (no approval, no change-request)** → report "UAT review still pending on the portal at <link>" and stop. Do not act.

   - **UAT rejected** → halt. Post on the issue: "UAT rejected this release. Options: (a) close PR and re-plan from scratch, (b) escalate to a different reviewer, (c) appeal the rejection with new context." See [`references/change-request-loop.md`](./references/change-request-loop.md) §"If the change-request is a rejection" for details. Do not attempt to address — the reviewer has marked the release fundamentally broken. Wait for the user to decide.

#### Closing a release PR without releasing (devaudit-installer#955)

When a REQ finished Phases 1–4 but its release PR is closed unmerged (e.g. REQ-034: `uat_approved`, PR closed) and the work is meant to ship with the next release, record the decision in the repo, not just in the closed PR:

1. **Set the release-ticket field** in `compliance/pending-releases/RELEASE-TICKET-REQ-XXX.md`: `- **Release intent:** deferred-to-next — <reason, PR #N closed unmerged>` (the validator rejects any other value; omit the line for no declared intent).
2. **Keep the RTM row** and set its status to `DEFERRED` (non-terminal; `validate-commits.sh` and `derive-release-version.sh` ignore deferred tickets/rows). Do not delete the ticket or the row, and keep the ticket in `compliance/pending-releases/` (there is no `deferred-releases/` directory).
3. **Comment on the closed PR** with the reason and that the REQ is deferred to the next release.
4. **Portal defer is an ADMIN-ONLY step, done by the operator — never run by this skill or CI.** A portal admin may additionally defer the portal release. The operator can run `devaudit doctor --fix` (their own PAT, at a terminal; it asks for a typed reason and a confirmation) or use the portal UI; you do neither, and you never run `doctor --fix` yourself. The portal accepts a defer from `draft`, `uat_review`, `uat_rejected` or `uat_approved`; resume returns the release to `draft`. Both accept the operator's PAT since metasession-dev/devaudit#923; on an older portal `doctor --fix` reports "this portal route does not accept a personal access token; use the portal UI": send the operator to the portal UI (release page) in that case. Neither is possible with `DEVAUDIT_API_KEY`, the viewer key or CI, and the CI status PATCH cannot set it. Both write `release.deferred` / `release.resumed` audit events. The portal never writes back into the ticket: `Release intent` stays the sole declaration.
5. **Defer before the successor's close-out.** The portal supersedes at close-out only predecessors that are already deferred; one left in another state stays as it is and an admin must supersede it by hand. A test-only PR must not carry `[REQ-NNN]` (it can create an unintended draft release; defer such a draft, never supersede it). Deferred is reversible and the work remains pending; superseded is terminal (absorbed by a successor); abandoned is cancelled or dropped.

The absorbing release must then list the deferred REQ under `**Absorbed predecessor releases:**` in its ticket. `generate-bundled-changes.sh` refuses to run when a pending ticket carries this intent and the field says `None`/omits it, and when the field says `None` but that REQ's commits are already in the release range — deferred REQs are never absorbed silently.

**Promotion gate and diagnosis.** A develop-to-main promotion PR fails the `Release Scope Integrity` job (via `check-release-pr-scope.sh` calling `check-deferred-reqs-in-range.sh`; not a separate required check) when a deferred REQ's commits are in the diff and the REQ is not listed under `Absorbed predecessor releases`. `devaudit doctor` reports `release-pr-closed`, `deferred-will-ship`, `predecessors-none`, `bundle-members`, `deferred-portal-sync`, `deferred-ticket-sync` and `deferral-age` as non-gating findings (the person's viewer key is enough to diagnose, and the uploader key is never used; see `docs/doctor.md`). A deferral older than `deferral_max_age_days` (`sdlc-config.json`, positive integer, default 30) or past its review-by date is flagged. `devaudit doctor --fix` repairs them (tier A local edits; tier B portal defer/resume with the operator's PAT).

## Native agent responsibilities and re-invocation protocol (devaudit-installer#226)

The `skill` tool is a **stateless instruction injection** — not a persistent sub-agent. When invoked, the skill's markdown is loaded into the native agent's context. The native agent executes the steps. But the skill has no persistent state, no execution monitoring, and no re-invoke triggers. The following protocol bridges this gap.

### Native agent responsibilities

The native agent (the AI coding assistant executing this skill) is responsible for:

- **Command execution** — running `npx playwright test`, `npm run dev`, `mongod`, etc.
- **Environment debugging** — port conflicts, stale locks, missing binaries, Playwright browser installs
- **Browser inspection** — reading page snapshots, DOM state, error dialogs during E2E debugging
- **External service interaction** — hosting-platform deploy status, UAT health checks, DevAudit portal (human-only)
- **Git operations** — merge conflicts, push retries, branch management

The skill is responsible for workflow decisions, compliance checklists, and phase transitions. The native agent executes; the skill decides what to do next.

### Re-invocation protocol

After any **environment detour** — service startup failure, test debugging iteration loop, CI failure fix — the native agent must re-invoke this skill to get back on track:

```
Skill(name: "sdlc-implementer", args: "resume REQ-XXX — <detour description>, re-enter at Phase N")
```

The skill re-reads state from the filesystem and continues from where it left off. It is idempotent on re-entry:

- Re-read `compliance/RTM.md` to confirm the REQ-XXX row exists and has a provenance stamp.
- Re-read `compliance/evidence/REQ-XXX/` to see which artefacts already exist.
- Check `git log` for commits already made on this branch.
- Resume at the appropriate phase: if Phase 2 implementation is complete but Phase 3 artefacts are missing, resume at Phase 3 step 1.

The native agent must NOT continue to the next phase (Phase 3 → Phase 4, Phase 2 → Phase 3) without re-invoking the skill. The only exception is the skill's own auto-continue steps (Phase 2 step 11) where the skill explicitly says it will continue to the next phase in the same turn.

**PR merged to main is not done.** After the release PR is merged, Phase 5 waits for deploy/host verification, portal `released`, and the automated close-out PR back to the integration branch. The merge is not the end of the workflow.

### Commit-history hygiene recovery (devaudit-installer#315)

Commit-level `[REQ-XXX]` hygiene is preventive, not the strongest source of release truth after history has already merged to a protected integration branch. If CI reports a missing commit-level REQ after the branch has exactly one active tracked release ticket or one matching RTM row, treat the release ticket / RTM context as authoritative and add a follow-up compliance note instead of rewriting protected history. The generated `validate-commits.sh` implements this as a warning in the exactly-one-active-release case. If there are zero or multiple active tracked releases, the validation remains a hard error because the release context is ambiguous.

### Commit-scoping rule for SRS updates (devaudit-installer#226)

When a commit is authored as part of REQ-XXX's SDLC flow, the commit subject must cite `[REQ-XXX]` — the **active REQ** driving the current SDLC flow — regardless of which other REQs the content touches. Other REQs may appear in the body for traceability, but never in the subject.

**Correct:**
```
docs: [REQ-085] add SRS stubs for REQ-083/084/085 — order status revert, checkout separation, tab payment

Ref: REQ-083, REQ-084
```

**Incorrect:**
```
docs: [REQ-083/084] update SRS with order status revert fix and checkout separation
```

The portal's commit scanner parses `REQ-XXX` tags from commit subjects within a PR's diff. Citing the wrong REQ in the subject causes the portal to associate out-of-scope REQs with the current release.

## Compliance constraints

Hard rules — the skill's SKILL.md fails review if any of these are violated. Audited against ISO 29119, ISO 27001, SOC 2, GDPR, and the EU AI Act; details in [`references/compliance-constraints.md`](./references/compliance-constraints.md).

1. **Never skip the UAT review gate** for any risk class. The portal enforces this server-side via `check-release-approval.yml`; do not attempt to merge with that check still red.
2. **For HIGH/CRITICAL, the skill MUST NOT act as the UAT approver.** Check at Phase 4 that the configured UAT reviewer differs from the skill-trigger user; halt with a configuration error otherwise. (SOC 2 CC8 — segregation of duties.)
3. **Plan checkpoint mandatory for HIGH/CRITICAL.** LOW/MEDIUM pass through Phase 1 automatically; HIGH/CRITICAL pause for human plan approval before code is written.
4. **Change-request loop triggers full UAT re-review.** The portal's release-approval state resets when new commits land on the PR — respect it. Surface a "UAT re-review needed" comment; never rely on prior approval covering subsequent changes.
5. **AI involvement disclosed on every commit** via `Co-Authored-By: Claude`. (ISO 27001 disclosure norms + EU AI Act Art. 13 transparency.)
6. **All portal mutations are audit-logged and attributed.** Evidence, test executions and close-out reach the portal through CI, with the CI key. Human actions (submit, record UAT, approve, resolve a failed execution, mark released, defer) are done in the portal UI under the person's own login, or by `devaudit doctor --fix` for defer and resume. This skill makes no portal write and uses no private back-channel.
7. **Never file incidents inline (devaudit-installer#210).** Incident filing (label application, framework attribution, severity classification) is delegated to `e2e-test-engineer` (for E2E-discovered defects) or `governance-doc-author` (for non-E2E incidents). The orchestrator's job is to detect the defect, delegate the filing, receive the return summary, and act on it (halt, rollback, re-review). This keeps the incident filing convention in one place — the sub-skills — and prevents silent evidence gaps where defects are found and fixed but never recorded on the portal.

Plus one process risk surfaced explicitly in the principles below (rubber-stamping at UAT). Not enforceable architecturally — the UAT reviewer is the load-bearing human.

## Principles

**The UAT reviewer is the load-bearing human.** This skill makes it easy to produce many releases per day. The control regime depends on the UAT reviewer actually reading what they're approving. If the human approves without reviewing, the controls are formally satisfied but substantively broken — auditors will notice. Where possible, the UAT reviewer should be a different human from the skill-trigger user (mandatory for HIGH/CRITICAL).

**Never bypass a gate to ship faster.** No `--no-verify`. No `eslint-disable`. No `@ts-expect-error`. No `xfail`. No "we'll fix it in the next PR." If a gate is structurally wrong for this change, halt and surface the blocker — fix the gate, not the bypass.

**The implementation plan is the source of truth, not a one-shot artefact.** When implementation deviates from the plan (and it will), update the plan in place under a `## Plan deviation` section. The plan documents intent + reality; the RTM, the evidence, and the PR all reference it.

**Never close the issue until Phase 5 completes.** An issue closed at Phase 4 (PR opened) loses its tie to the release outcome. Closure is the signal that the change is Released; don't generate that signal prematurely.

**Never mark a release as Released without verifying production smoke evidence on the portal.** "The post-deploy workflow ran" is not the same as "production smoke evidence is on the portal." Verify the artefact landed before flipping the status.

**Confirm before destructive operations.** Force-pushing, branch deletion, tag deletion, `git reset --hard`, modifying CI/CD pipelines — all need explicit user sign-off when they arise mid-skill. The cost of confirming is a sentence; the cost of getting it wrong is real.

**Issue too big? Refuse at Phase 1.** If the issue spans multiple distinct deliverables, the right answer is "split this issue" — not "sub-divide into multiple REQs silently". Halt at Phase 1 with the proposed split for the user to confirm. The one exception is an operator-declared bundle (`Bundles: #A, #B`) that passes Phase 1 step 4's eligibility check (devaudit-installer#736) — that's an explicit, structural opt-in, never inferred, and still gets full per-REQ ceremony at the bundle's max risk class.

**Ambiguity is a question, not a guess.** If the issue is unclear about scope, acceptance criteria, or which subsystem is affected, ask. Implementing on guesses is worse than no implementation — it encodes the misunderstanding into evidence and the audit trail.

## References

- [`change-workflows.md`](https://devaudit.ai/docs/change-workflows.md) — the canonical change-type taxonomy and the pickup-time **Workflow triage** decision Phase 0 runs against.
- [`references/compliance-constraints.md`](./references/compliance-constraints.md) — the six architectural constraints + the process risk, audited per framework.
- [`references/call-graph.md`](./references/call-graph.md) — sub-skill invocation map; what `sdlc-implementer` calls and when.
- [`references/change-request-loop.md`](./references/change-request-loop.md) — Phase 5 change-request flow in detail, including portal-state semantics.
- [`../e2e-test-engineer/SKILL.md`](../e2e-test-engineer/SKILL.md) — the test-work sub-skill this orchestrator delegates to.
- [`../e2e-ci-reliability/SKILL.md`](../e2e-ci-reliability/SKILL.md) — the suite-reliability sub-skill invoked when a gate's E2E failures show a shifting-failure signature, or for a general CI reliability review.
- [`SKILLS.md`](../../../../SKILLS.md) — skill contract and conventions for the framework.
- Portal: `docs/implementing-an-sdlc-issue.md` — the user-facing walkthrough this skill automates. (Lives in the portal repo, currently private; the synced framework copy at `sdlc/files/_common/implementing-an-sdlc-issue.md` is the consumer-visible equivalent.)
- Portal: `docs/standards-coverage.md` — which SDLC artefacts satisfy which compliance clauses. (Same: portal repo, currently private.)
- `metasession-dev/DevAudit-Installer#29` — the umbrella issue tracking this skill's delivery.
