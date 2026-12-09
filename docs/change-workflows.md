# Change workflows and release types

This is the process contract for choosing and executing a release path. The
operator-facing canonical steps are in [release playbooks](./release-playbooks/).
The `sdlc-implementer` skill and generated workflows must implement the same
contract; a difference is a defect.

## Choose the path

| Change type                                                    | Commit types                                           | Requirement        | Canonical path                                                    |
| -------------------------------------------------------------- | ------------------------------------------------------ | ------------------ | ----------------------------------------------------------------- |
| Tracked feature, behavioral fix, refactor, or performance work | `feat`, `fix`, `refactor`, `perf`                      | `REQ-XXX` required | Feature branch -> PR to integration -> tracked release promotion  |
| Housekeeping                                                   | `chore`, `ci`, `build`, `test`, `compliance`, `revert` | No new REQ         | Feature branch -> PR to integration -> wait for tracked promotion |
| Trivial docs/formatting                                        | `docs`, `chore`                                        | No new REQ         | Same lightweight integration path                                 |
| Compliance-doc-only                                            | `compliance`, `docs`                                   | Existing REQ only  | Feature branch -> PR to integration; attach to existing release   |

A housekeeping type is not a way to avoid tracked controls. Anything affecting
runtime or user-visible behavior, authentication, data handling, production
risk, or material product behavior is tracked work. Production-impacting urgency
uses the hotfix path, not a direct push.

## Canonical GitFlow

```text
feature branch -> PR to $INTEGRATION_BRANCH -> terminal-green CI + required review
-> merge -> $INTEGRATION_BRANCH -> PR to $RELEASE_BRANCH
-> terminal-green release checks -> merge
```

Use configured branch names, normally `develop` and `main`. Protected
branches are never updated by normal direct pushes or local merges. Auto-merge
may be enabled, but a PR may merge only after all required checks are terminal
green on its current head SHA. Queued, running, stale, cancelled, unexpectedly
skipped, and failed checks are not green.

The exceptional hotfix route is:

```text
hotfix/* from $RELEASE_BRANCH -> PR to $RELEASE_BRANCH -> terminal-green checks
and review -> merge -> mandatory backmerge/* PR to $INTEGRATION_BRANCH
```

## Tracked release lifecycle

| Stage       | Operator / agent action                                                        | Portal outcome                                                                              |
| ----------- | ------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------- |
| 1 Plan      | Allocate REQ, RTM entry, risk/test planning; HIGH/CRITICAL needs plan approval | Release can be created early for correctly scoped evidence                                  |
| 2 Implement | Feature branch, tests/gates, integration PR, then merge                        | Integration CI registers the release and uploads gate evidence                              |
| 3 Evidence  | Upload documents/artifacts and render first-class test execution history       | Complete reviewer evidence: artifacts, iterations, test executions, checks, lineage         |
| 4 Review    | Truthful integration -> release PR; submit for UAT                             | Approval gate and full release check set apply to every in-scope REQ                        |
| 5 Deploy    | Merge after terminal-green checks; wait for deployment and host verification   | Deployment and smoke test executions, Production review, `released`, automated close-out PR |

The standard release check set is `Quality Gates`, `Release Scope Integrity`,
`Compliance Validation`, `DevAudit Release Approval`, and `E2E Regression
Suite`. External hosting checks are operational signals unless explicitly made
required by branch protection. Do not report production green while an E2E,
post-deploy, or host deployment check is queued or in progress.

## Release shapes and lineage

A release is keyed by `(project, version)`.

| Version       | Meaning                                   | Review treatment                                             |
| ------------- | ----------------------------------------- | ------------------------------------------------------------ |
| `REQ-XXX`     | Tracked release                           | Active approval envelope with per-REQ evidence and lifecycle |
| `vYYYY.MM.DD` | Standalone housekeeping release (only with a reviewed `STANDALONE-HOUSEKEEPING-vYYYY.MM.DD.json` declaration) | Active release for the standalone exception; normal integration housekeeping has no portal row (#1020) |

A tracked promotion can bundle multiple REQs and/or prior housekeeping work. Each
absorbed predecessor REQ keeps its own release record (linked as historical
context); a REQ declared into a bundle up front does not get one (see
[Bundling several issues into one release](#bundling-several-issues-into-one-release)).
The approval envelope must include
`BUNDLED-CHANGES-REQ-XXX.md`, `BUNDLED-CHANGES-REQ-XXX.json`, a submitted bundle
manifest, and equivalent context in the ticket, test execution summary, security
summary, and AI-use note where relevant.

Evidence and test/deployment executions remain owned by their source release. The
portal shows predecessors as linked historical context. It must not make an
absorbed bare-date record look abandoned or still pending approval.

## Bundling several issues into one release

Several small, independent issues can ship as **one release**: declare them with
`Bundles: #A, #B` in the triggering issue or when invoking `sdlc-implementer`
(never inferred from prose). Eligibility: no CRITICAL member, risk tiers within one
step of each other, no overlapping files. Each issue still gets its own REQ, plan,
acceptance criteria, ticket, RTM row and **its own commit** (so any one can be
reverted), but they share one branch (`feat/bundle-<slug>`), one integration PR,
one release PR, and one portal release.

| Concept | How a declared bundle behaves |
| ------- | ----------------------------- |
| Portal release | **One**, keyed by the core REQ (the REQ whose number names `BUNDLED-CHANGES-<core>.{md,json}`). There is no portal release named after a member. |
| Evidence | Every member's evidence keeps the member's own REQ as its requirement tag, but is filed under the core's release (`scripts/resolve-bundle-release.sh <REQ>` decides; CI and the compliance-document upload call it for you). The portal shows each member as a requirement of the one release. |
| Approval | One UAT approval and one production approval for the whole bundle. If UAT requests changes the whole bundle's release drops out of approval, even if only one REQ needed rework; bundle scope also freezes at UAT submission. |
| Tickets and RTM | One `RELEASE-TICKET-REQ-XXX.md` and one RTM row per REQ (the compliance validator requires both). Members are **not** listed under "Absorbed predecessor releases"; that field is only for earlier, separate releases being absorbed. |
| Manifest | The committed `BUNDLED-CHANGES-<core>.{md,json}` lists members as `role: "co_tracked"`. That is a local declaration: `derive-release-version.sh` and CI regeneration read it, but `submit-bundle-manifest.sh` does not send `co_tracked` members to the portal (predecessors and housekeeping are still submitted). |
| Post-deploy | `post-deploy-prod.yml` acts once on the core's release: every pending member ticket resolves to the core. Defer a bundle on its core's ticket; its members are then skipped too, and the bundle is not promoted by a later release. |
| Close-out | The close-out PR releases the members with the core: their tickets move to `approved-releases/`, Status `RELEASED`, a `Released with bundle` backlink, RTM `RELEASED`. Absorbed predecessors are still superseded in the repository; the portal supersedes only those already deferred (see "Absorbed and deferred releases" below). |

Python (#995): declared bundles work on `stack: python` as well. When a live
declared bundle exists the Python CI template registers the run on the bundle's
single core-REQ release (instead of the date release), generates and submits the
bundle manifest, and files each member's artifacts against that release; without a
declared bundle the Python date-based release model is unchanged. Re-run
`devaudit update` first: a Python project synced before #995 has the old template.
Also, the feature E2E (a job of `ci.yml`) handles a single REQ per
run: when the commits name several REQs it uses the one in the branch name, and
skips only when the branch names none. A co-tracked member found that way files its
feature E2E evidence and test execution against the bundle core's release, never one
named after the member (#1323); a member of two live bundles fails the step.

### Deferring a finished REQ into the next release

Sometimes a REQ finishes Phases 1–4 (it may even be `uat_approved`) but its release PR
is closed unmerged and the work is meant to ship with the next release. Record that in
the repo, not only in the closed PR:

1. On the REQ's `RELEASE-TICKET-REQ-XXX.md` set
   `- **Release intent:** deferred-to-next — <reason, PR #N closed unmerged>`. The field
   is optional; absent means no declared intent. `validate-compliance-artifacts.sh`
   rejects a malformed value.
2. Keep the RTM row, and comment on the closed PR.
3. Leave the ticket in `compliance/pending-releases/` (there is no separate deferred
   directory) and set the RTM row to `DEFERRED`, a non-terminal status that
   `validate-compliance-artifacts.sh` accepts. `validate-commits.sh` and
   `derive-release-version.sh` ignore deferred tickets and rows, so the parked REQ is
   never derived as the in-flight release.
4. Optionally defer the portal release too. A portal admin does this with
   `devaudit doctor --fix` (their own PAT, a typed reason and confirmation) or **manually** with
   `POST /api/releases/[id]/defer` (and `/resume`), authenticated by a personal access
   token (`DEVAUDIT_USER_TOKEN` or the `devaudit auth login` cache; the portal's defer and
   resume routes accept a PAT since metasession-dev/devaudit#923; an older portal answers
   a PAT with a sign-in redirect, and `doctor --fix` then says to use the portal UI) or a portal session. It is admin-only: CI, API and viewer keys cannot do it and the CI status
   PATCH cannot set it. Allowed from `draft`, `uat_review`, `uat_rejected` and
   `uat_approved`; resume returns to `draft`. If the portal release is not deferred it
   stays at its current state (for example `uat_approved` with a closed PR) until the
   absorbing release supersedes it at close-out. Deferred is reversible and the work
   remains pending; superseded is terminal.

The next release lists the deferred REQ under `**Absorbed predecessor releases:**`.
`generate-bundled-changes.sh` **refuses** to run (naming the ticket) when a pending
ticket carries the intent and the field says `None` or omits it, and also when the field
says `None` but that pending REQ's `[REQ-x]` / `Ref: REQ-x` commits are already in the
`<since>..HEAD` range. A deferred REQ is never absorbed silently, because its code would
otherwise ship under another release's approval with no lineage and its ticket would
stay pending forever.

**A declared bundle's release PR names every REQ it carries** (#1283): the title is `Release: <core> — <title> + REQ-122` and the summary has a `Co-tracked: REQ-122` line, which also reaches the portal release row. **Its manifest must be current** (#1288): `generate-bundled-changes.sh <since> <core> --declared-bundle <members> --check <manifest>` exits 3 when the pending `BUNDLED-CHANGES-<core>.json` omits commits merged after it was generated. `prepare-release-pr.sh` then refuses (it cannot fix a stale manifest by editing the PR), and the promotion PR fails Release Scope Integrity. Regenerate the manifest and its `.md` with the command the message prints, merge them through a compliance PR, and run `prepare-release-pr.sh --apply`.

The develop-to-main **promotion gate** enforces the same rule at the PR:
`check-deferred-reqs-in-range.sh`, a failing step of `check-release-pr-scope.sh` inside
the existing Release Scope Integrity job (not a new required check), fails when a
deferred REQ's commits are in the diff and it is not listed under `Absorbed predecessor
releases`. `check-release-approval` also reports a portal `deferred` release with a
specific message (the gate still fails).

`devaudit doctor` diagnoses the state read-only (`release-pr-closed`,
`deferred-will-ship`, `predecessors-none`, `bundle-members`; see
[doctor](./doctor.md)). `devaudit doctor --fix` repairs them in tiers (A local edits, B portal defer/resume with the
operator's PAT, a reason and confirmation, C printed only); the manual portal route stays as the
fallback. Rationale:
[ADR-002](./ADR/ADR-002-release-deferral.md).

If you find a portal release named after a bundled member (an older consumer
version created these), do not submit it for review. Update the consumer
(`devaudit update`), leave the empty draft alone, and report it; there is no portal
action to discard an empty draft yet.

## Housekeeping

Default housekeeping is lightweight: applicable local gates, PR review, and
terminal-green integration CI. No REQ, RTM row, evidence pack, portal UAT/prod
approval, or standalone close-out. It waits on the integration branch until the
next tracked release; that release explicitly absorbs it into its bundled
context.

**Bundle scope freezes at UAT submission.** The submitted markdown/JSON manifest
is the approval-scope declaration, not a rolling scan of later integration
history. An unrelated hotfix or mandatory `main` back-merge remains independent
housekeeping and must not mutate an active REQ. A legitimate scope change returns
the REQ to implementation/evidence, updates the canonical manifest, and requires
a new UAT submission.

A standalone housekeeping promotion is an exception for work that cannot wait.
Its release PR must state `Standalone housekeeping promotion` and why it
cannot wait. It still requires terminal-green CI and PR review. Portal UAT/prod
approval is off by default unless the project explicitly opts in. The portal
must label and close it as standalone housekeeping so it is not later bundled.
### Absorbed and deferred releases: order and manual supersede

The bundle manifest (`BUNDLED-CHANGES-<core>.md` and `.json`) names each earlier release the new release absorbs with `role: "predecessor"` and `relationship: "superseded"`. The release ticket lists the same releases under `**Absorbed predecessor releases:**`.

Order matters. When the successor is released, the portal supersedes only those predecessor releases that are already **deferred** on the portal. A predecessor left in any other state (for example `uat_approved` with its pull request closed) is not superseded by the portal, even though the close-out pull request moves its ticket in the repository. So defer every predecessor on the portal **before** the successor's close-out (see step 4 above). This is a known limitation of the portal, tracked on the portal side.

If a predecessor was not deferred in time, a portal admin supersedes it by hand with the portal's release update call, authenticated by a personal access token, setting the release status to `superseded` and naming the successor. The close-out run in the consuming repository may report a cosmetic failure for the predecessor in that case; the successor's own release is not affected.

A pull request that only adds or changes tests for an existing REQ must not be tagged `[REQ-NNN]` in its title or commits. The tag tells CI the pull request produces that REQ's release, so CI starts a test execution and can create a draft release nobody intended. Use `Compliance-Record: REQ-NNN` for documentation that records evidence (below), and no REQ tag for test-only work. If a draft release was created by mistake, **defer** it; never supersede it.

If `close-out-release.sh` finds the portal reporting the REQ in any status other than `released`, it stops with `Portal reports REQ-NNN as '<status>', not 'released'. Refusing to close out.` and changes nothing. For `superseded` and `deferred` the message adds that no close-out is expected for such a release and names this section. This is intended: close out only after the portal says released. For a release that was deferred or superseded, no close-out is expected; do not loosen the check.

The release PR must also include the validated declaration
`compliance/standalone-housekeeping/STANDALONE-HOUSEKEEPING-vYYYY.MM.DD.json`.

## Close-out and repair

After the portal reaches `released`, it dispatches `release-closed`. The
consumer's Release Close-out workflow opens a `chore/close-out-REQ-XXX` PR to
integration, which updates the RTM, archives the ticket, reconciles release
branch changes, and moves superseded predecessor tickets. Review and merge that
administrative PR. Manual workflow dispatch is fallback; local
`close-out-release.sh` use is recovery-only.

Use portal repair/backfill controls only for real historical gaps. Repairs must
be idempotent and audit-logged; never invent lineage or bundle membership from
uncertain history.

## A required gate fails on the release PR

Whatever the release type, a failing required check on the release PR is fixed or accepted with a documented exception before UAT; see [e2e-test-tiers.md](e2e-test-tiers.md#when-a-tier-fails-fix-or-accept-devaudit-installer1016) (devaudit-installer#1016).

## Compliance-record PRs (devaudit-installer#1019)

A documentation-only PR that records evidence for an existing REQ (a triage record, an accepted-exception record, a corrected summary) carries `Compliance-Record: REQ-XXX` instead of `Ref:`/`[REQ-XXX]`. Its documents land on that REQ's release, and CI keeps its head SHA, branch and test executions off it. See [release-lineage-producer-contract.md](release-lineage-producer-contract.md#which-pull-requests-may-produce-a-release-scoped-execution-devaudit-installer1019).
