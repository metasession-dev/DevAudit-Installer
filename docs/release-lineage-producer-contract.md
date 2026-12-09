# Release Lineage Producer Contract

This document is the producer-side contract summary for the first-class release-lineage, iteration, and test-execution model introduced under umbrella `#397`.

Machine-readable source of truth:

- [`contracts/release-lineage-contract.json`](../contracts/release-lineage-contract.json)

Typed helper for CLI and generated workflow code:

- [`cli/src/lib/release-lineage-contract.ts`](../cli/src/lib/release-lineage-contract.ts)

The portal receiving side is implemented separately in `metasession-dev/devaudit`. This document defines what DevAudit-Installer producers are allowed and expected to emit.

## Scope

The contract covers three things:

1. first-class test-execution lifecycle events
2. evidence-lineage fields on uploads
3. bundled-release manifests for approval envelopes

Generated workflows must use this contract rather than inventing workflow-specific payload shapes.

## Canonical values

### SDLC stages

| Code | Name               | Meaning                                                                    |
| ---- | ------------------ | -------------------------------------------------------------------------- |
| `1`  | `plan`             | planning and scoping; documents only                                       |
| `2`  | `implement_test`   | implementation-time governed execution such as CI gates, security, and E2E |
| `3`  | `compile_evidence` | evidence preparation and release-ticket compilation; documents only        |
| `4`  | `uat_review`       | UAT and reviewer validation                                                |
| `5`  | `production`       | deploy, smoke, production approval, release finalisation                   |

### Environments

- `ci`
- `uat`
- `production`

### Suite kinds

- `quality_gate`
- `e2e`
- `security`
- `uat`
- `deployment`
- `smoke`

### Iterations and executions

Iteration 1 is the initial implementation and verification pass. A later
iteration opens only when a recorded defect, failed verification, missing
acceptance criterion, approved scope correction, or reviewer rejection causes
rework.

A workflow run, rerun, retry, manual UAT attempt, deployment, or smoke check is
a test execution. Repeating an execution against the same implementation does
not create another iteration. Producers attach each execution to the active
iteration and include the iteration-opening reference when rework begins.

### Providers

- `github_actions`
- `manual`
- `manual_uat`

### Outcomes

Non-terminal:

- `running`

Terminal:

- `passed`
- `failed`
- `cancelled`
- `skipped`
- `timed_out`
- `action_required`
- `unknown`

### Evidence scopes

- `release`
- `stage`
- `execution`
- `approval`

The key rule is simple: uploads are only `execution` scoped when they are outputs from a real governed run. Uploading a document does not create an iteration or test execution.

## What is and is not a test execution

Execution-scoped evidence is execution output such as:

- E2E results
- screenshots from execution
- security scan output
- gate outcome summaries
- smoke-test output
- deployment execution output when tied to a real deployment test execution

Release-, stage-, or approval-scoped evidence includes:

- release tickets
- RTMs
- implementation plans
- test plans
- test execution summaries
- security summaries
- bundled-change manifests
- approval records

These documents may describe an iteration or execution, but they create neither.

## Lifecycle payloads

The contract defines three payload families:

### 1. `test_execution.started`

Emitted when a governed execution begins.

Required properties:

- `schemaVersion`
- `idempotencyKey`
- `sourceRelease`
- `sdlcStage`
- `environment`
- `suiteKind`
- `provider`
- `startedAt`
- `outcome = "running"`

`completedAt` must not be present.

### 2. `test_execution.completed`

Emitted under `if: always()` when the execution reaches a terminal state.

Required properties:

- everything needed to identify the execution
- `completedAt`
- terminal `outcome`

### 3. `test_execution.reconciled`

Only for late correction of a previously recorded terminal execution.

Use this when:

- a workflow result arrives late
- a run attempt was misclassified
- a post-failure correction needs to append an audit trail

Do not use it as the normal completion path.

## Idempotency keys

Recommended shape:

`provider:project-or-repo:workflow-or-source:run-or-ticket:attempt:stage:release`

Current contract regex:

`^(github|manual):[A-Za-z0-9._/-]+:[A-Za-z0-9._/-]+:[A-Za-z0-9._:-]+:[A-Za-z0-9._:-]+:[A-Za-z0-9._:-]+:[A-Za-z0-9._-]+$`

Example:

`github:metasession-dev/example-app:Quality-Gates:12345:attempt:2:stage:2:REQ-093`

The key must be stable across retries for the same logical test execution record.

## Evidence upload transport

Generated projects use `testExecutionId`, `testExecutionRecordId`, and
`evidenceScope=execution`. The upload helper maps those canonical producer
fields to any older multipart field names still required at the portal HTTP
boundary. That mapping is an internal transport detail, not a legacy producer
mode.

If the portal does not expose the required first-class execution capability,
the producer fails or leaves readiness unresolved. It must not treat an
artifact grouping key as proof that a test execution occurred.

## Which pull requests may produce a release-scoped execution (devaudit-installer#1019)

A test execution, a tested SHA and a branch bind a release to **code**. A pull request that changes no code must not move them, even when its commits carry `Ref: REQ-XXX` for that release (the REQ-109 shape: a doc-only compliance PR into `develop` whose commit trailer attached its head SHA, branch and a `Feature In-Scope E2E` run to REQ-109's release, while the release PR was a different PR).

`scripts/classify-pr-attribution.sh --base <ref>` decides, from the PR's own diff and commits: `attach` (some changed path is not documentation), `skip:doc-only` (every changed path is under `compliance/`, `docs/`, `SDLC/`, `.devaudit/`, `.github/ISSUE_TEMPLATE/`, or is a `*.md`), `skip:compliance-record` (doc-only, and a commit carries `Compliance-Record: REQ-XXX`), or `skip:no-changes`. The plan job of `ci.yml` (`scripts/ci-plan.sh`) uses it to set `req_id=none` for the feature E2E (a visible `::notice::`), and, on `pull_request` events, `upload-evidence.sh` drops `--git-sha`, `--branch` and `--create-release-if-missing` (the document still uploads) and `report-test-execution.sh start|complete` records nothing, each with a `::warning::`. `--no-attribution-guard` or `DEVAUDIT_ATTRIBUTION_GUARD=0` turns it off; a failure to compute the range degrades to `attach`. `push` events are never guarded.

A doc-only compliance PR should use `Compliance-Record: REQ-XXX`; `derive-release-version.sh` treats it like `Ref:` (step 2-bis), so the PR's documents still reach that REQ's release when it is pushed to the integration branch.

**Portal behaviour confirmed for this change** (metasession-dev/devaudit `lib/services/release-service.ts`, `findOrCreateRelease`): an upload to an **existing** release never overwrites its `branch`; only title, change type and summary are back-filled when null. A release row's branch is therefore set once, at creation, by whichever upload creates it first. Test cycles, however, are recorded with the uploader's own `commit_sha` and `branch` and attach to the release's journey, so an unrelated PR's execution can interleave with the release's real ones. The guard above stops the installer from sending them. Server-side enforcement (marking a cycle from a non-matching branch non-approval-eligible) needs a rule for what identifies "the release's own work" on the server and is tracked as an open design question in the umbrella (#1024, portal phase).

## Bundle manifest

`BUNDLED-CHANGES-REQ-XXX.md` remains the human-readable narrative.

The machine-readable companion:

- `BUNDLED-CHANGES-REQ-XXX.json`

must describe:

- the approval envelope release
- the core release
- constituent release membership
- relationship type (`superseded`, `absorbed`, `inherited`); a deferred release (`Release intent: deferred-to-next`) is not a relationship: it stays pending until a successor lists it under `Absorbed predecessor releases`, and only then is it recorded as a predecessor. The portal supersedes a predecessor at the successor's close-out only if it was already deferred, so defer it before the close-out
- role (`core`, `predecessor`, `tracked_sibling`, `follow_up`, `housekeeping`)
- locally only, `co_tracked` (relationship `bundled`): a REQ declared into the bundle
  up front (`Bundles: #A, #B`). It is recorded in the committed manifest so
  `derive-release-version.sh` and CI regeneration can see it, but it is **never
  submitted**: `submit-bundle-manifest.sh` removes `co_tracked` members from the
  payload and recomputes `manifestHash` for what it sends. A declared bundle is one
  portal release; its members are requirements of it, with evidence filed under the
  core (`scripts/resolve-bundle-release.sh`)
- optional PR and commit range context
- non-release work items kept separate from real release rows
- manifest hash and generator metadata

Evidence ownership does not move to the approval envelope. The manifest creates lineage visibility, not evidence reassignment.

## Contract v2 integrity and inheritance

Bundle manifest schema version 2 is the strict producer contract. Every member includes its
original release title and an `evidenceInheritancePolicy`. The policy mode is one of:

- `all_eligible`: all source-owned evidence in the declared scopes is visible and approval-eligible
- `selected`: only the listed evidence identifiers are approval-eligible
- `none`: source evidence remains visible as historical context but cannot satisfy readiness

The manifest's execution-inheritance policy independently controls whether
source-release test executions may satisfy the approval envelope. Evidence,
iterations, and executions never change owner.

The manifest hash is SHA-256 over compact, recursively key-sorted JSON after removing
`manifestHash` and `generator.generatedAt`. The portal independently recomputes this value and
rejects a schema-v2 mismatch. Generator name, version, repository, and generated timestamp are
required.

## Which requirements an upload may name under a release (devaudit-installer#1201, #1213)

A per-REQ evidence upload names a requirement (the positional `REQ-XXX`) and a release (`--release`). Under a release that is a REQ id, CI only names that REQ and the `co_tracked` members of its declared bundle; a member's evidence is filed under its bundle's core (`scripts/resolve-bundle-release.sh`). In particular:

- `ci.yml` files each pending REQ under its own resolved release, and attaches the run's Playwright JSON to a REQ only when the JSON has an executed test tagged to it (`scripts/e2e-json-tags-req.sh`).
- The `workflow_run` E2E upload in `compliance-evidence.yml` keeps only the derived release's REQ and its members (`scripts/resolve-e2e-upload-targets.sh`), whether the REQs came from pending tickets or from the run's JSON. The release's own REQ always gets the run JSON; a member gets it only when tagged. Another pending
ticket's REQ that the run tested is filed under its own release, as in `ci.yml` (#1225); REQs read from
the run's JSON when no ticket is pending are never filed under a release of their own.

## Declared requirement scope (devaudit-installer#1209)

A release may declare which requirements it covers. The portal (metasession-dev/devaudit#962) reads `metadata.declaredRequirementIds` (a JSON array of `REQ-XXX` ids) on a direct evidence upload; the presigned upload path ignores it. Once a release has a declared scope, non-screenshot evidence for a requirement outside it (the release's own REQ, the declared ids, and bundle-member REQs) is stored without a release link, creates no matrix row, and is audited as `evidence.out_of_scope`. A release with no declaration behaves as before.

The portal **replaces** the scope on every declaration, so a sender must always send the complete list:

- `scripts/release-declared-requirements.sh <release>` prints it: the release's REQ plus the `co_tracked` members of its `BUNDLED-CHANGES-<release>.json` (pending, approved or superseded), comma-separated. A non-REQ release (bare date, `_compliance-docs`) declares nothing.
- `scripts/upload-evidence.sh --declare-requirements <ids>` sends it.
- Only the `release_registration` upload on a **push to the integration branch** sends it (`ci.yml`, Node and Python). A pull-request run (the feature E2E job of `ci.yml`), the `workflow_run` E2E upload (an older SHA) and per-REQ uploads never declare, because each can see an older or partial list and would shrink the scope.

## Authoritative lifecycle outcomes

Execution outcome and evidence completeness are separate records:

- quality-gate outcome comes from the `quality-gates` job result
- E2E outcome comes from the triggering `workflow_run.conclusion`
- production deployment and smoke are separate stage-5 test executions
- artifact upload success never changes an execution outcome
- failed, cancelled, timed-out, skipped, setup-failed, and no-artifact executions still complete a test execution
- a later passing retry explicitly resolves the earlier failed attempt without removing it

Generated workflows also report first-class required-check state through
`scripts/report-release-check.sh`. Evidence upload failures use a separate evidence-completeness
check.

## Rollout expectations

The implementation sequence is:

1. portal additive schema and tolerant APIs
2. installer contract definition
3. installer iteration and test-execution event emission
4. installer bundle-manifest generation/submission
5. portal read model and reviewer UI hardening

That order avoids generated workflows emitting data the portal cannot accept.
