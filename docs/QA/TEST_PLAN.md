# Test plan: DevAudit Installer

**Version:** 1.1, 2026-12-12 (the release process described as a scripted plan: §4 to §6 and §10). **Parents:** the SDLC's [Test Policy](../../sdlc/files/_common/Test_Policy.md), [Test Strategy](../../sdlc/files/_common/Test_Strategy.md) and [Test Architecture](../../sdlc/files/_common/Test_Architecture.md), and the strategy for both products, `docs/QA/TEST_STRATEGY.md` in the portal repository, which says which level proves which behaviour and which configurations are tested. This plan says how to run it for this repository.

## 1. Project

| Attribute | Value |
| --- | --- |
| Product | The `devaudit` CLI, the SDLC templates, scripts and skills; six npm packages |
| Stack | TypeScript (Node 22 or later), bash |
| Published to | The portal's registry, `https://devaudit.ai/api/npm/`, by `release.yml` on a version tag |
| Branching | `feature/*`, `fix/*` into `develop`; `develop` into `main`; `hotfix/*` from `main`; merge commits |

## 2. Suites

| Suite | Command (from the repository root) | Runs in CI |
| --- | --- | --- |
| CLI types | `(cd cli && npx tsc --noEmit && npx tsc --noEmit -p tsconfig.test.json)` | Every pull request |
| CLI unit and integration (117 files) | `(cd cli && npm test)` | Every pull request on Linux; macOS and Windows on a pull request into `main` and nightly on `develop` |
| Core types and unit (11 files) | `(cd core && npx tsc --noEmit && npm test)` | With the CLI tests |
| Synced-script tests (58) | `for t in sdlc/files/_common/scripts/*.test.sh; do bash "$t" \|\| echo "FAIL $t"; done` | Some, in `Template Lint`; all of them in release validation |
| Repository-script tests (18) | `for t in scripts/*.test.sh; do bash "$t" \|\| echo "FAIL $t"; done` | The same |
| Adapters | `node scripts/validate-adapter.cjs --all` | Release validation |
| Mock-portal lifecycle | `bash tests/release-pipeline-e2e/run.sh` | `Template Lint` and release validation |
| Package contents | `bash scripts/check-package-contents.sh` (after building) | Pull request into `main` |
| SAST | `semgrep scan --config p/typescript --error cli/src core/src plugin-sdk/src plugins` | Every pull request |
| Release validation | `scripts/release-validation.sh all` ([plan](../release-validation-plan.md)) | Not in CI; before each release |

Build `plugin-sdk` and `core` before the CLI tests (the CLI depends on both by `file:`). Run Vitest from `cli/` or `core/`, not from the root. CI type-checks the test files too.

A pull request that touches no CLI test surface passes `Test (linux / node 22)` without running the tests; the check's log says so.

## 3. Test data and environments

| Environment | Used for | Rules |
| --- | --- | --- |
| Hermetic test home, mock portals, stub `gh` | Unit and integration tests | No network, no real credentials |
| Fresh fixtures (node, python) | First sync | Built by release validation |
| Consumer clones | Update safety and regression | Read-only: push disabled, `gh` writes refused, no portal credentials. Never name a consumer in a tracked file or on a public pull request |
| Portal UAT (`https://devaudit-uat.ostendo.io`) | The cross-repository smoke | Never production data or keys |

## 4. Entry and exit criteria

**Entry to release testing:** every pull request of the release is merged to `develop`; the version is bumped and the changelog dated.

**Exit (all must hold to tag).** Each gate has a threshold, the thing that produces its evidence, and who decides. A script gathers the evidence and a person decides only what is marked so. "Today" is what is true now; "Target" is the automation tracked in [#1399](https://github.com/metasession-dev/DevAudit-Installer/issues/1399) (R1 to R7), whose status here is updated in the same pull request that lands each script.

| Gate | Threshold | Today | Target (issue) | Decided by |
| --- | --- | --- | --- | --- |
| Required checks on the release pull request (`Test (linux / node 22)`, `Semgrep`, `Template Lint`, consumer names, `Enforce GitFlow`, `Package contents`) | Green on the head commit, newest run | `release-gate.sh` reads the checks of the release pull request and fails on any red check or any required check not reported (**scripted, R1**) | unchanged | the script |
| macOS and Windows legs | Green. One rerun for a Windows timeout, recorded | `release-gate.sh` reads them from the pull request; `--dispatch-legs` dispatches `cli.yml` for `develop` when they have not run, and the gate is run again when it finishes (**scripted, R1**) | unchanged | the script |
| Release validation | 0 FAIL; a written disposition for each WARN; consumer and layer 2b rows present | `release-gate.sh --run-validation` runs it, or `--validation-dir` with `--validated-sha` reads an earlier run proved for the candidate commit; it checks the counts and the consumer and layer 2b rows (**scripted, R1**) | unchanged | the script for FAIL; **a person for each WARN's disposition** |
| Layer 2b coverage | Each changed surface exercised, or its WARN explained | as above | as above | a person for an explained WARN |
| Cross-repository smoke | Every step passes | `scripts/uat-rehearsal.sh` publishes a release candidate to UAT, runs the smoke, then the install (entitled), Free-answer and `doctor` steps in a throwaway repository, and writes the readiness record (**scripted, R2**). Not automated yet: pushing one evidence file onto a UAT release (needs a UAT project and requirement fixture); that step is SKIP in the record and `release-gate.sh` needs a written reason for it. The Free stop is asserted by the entitlement answer, as a dry run cannot prove it | the evidence-push step (#1399 follow-up) | the script |
| Dependencies | Alerts classified; `npm audit --omit=dev` has no high or critical in any package | `release-gate.sh` runs `npm audit --omit=dev` in each package and reads the open Dependabot alerts; the classification is a written line `dependency:alerts: why` (**scripted, R1**) | unchanged | the script for the audit; **a person for the classification** |
| Open defects | None critical; each open `bug` issue dispositioned | `release-gate.sh` lists the open `bug` issues and needs a written disposition for each (**scripted, R1**) | unchanged | a person |
| Version and changelog | The six packages share the version, the changelog is dated with `[Unreleased]` empty, the version is not already on the registry | `release-gate.sh` checks the six packages, the dated changelog heading, the empty `[Unreleased]` and the registry (**scripted, R1**) | unchanged | the script |
| The version, and go / no-go | Confirmed by the maintainer; recorded on the pull request | by hand, by design | unchanged: publishes are immutable, so a person confirms | **a person** |

## 5. Cross-repository smoke

The steps are section H of the portal repository's `docs/QA/MANUAL_UAT.md`. **R2 (landed):** `scripts/uat-rehearsal.sh` does them without a person, against UAT only: it publishes a release candidate, runs `scripts/uat-smoke.sh check <rc>`, then in a throwaway repository installs with an entitled organisation (files are written), installs with a Free organisation (it stops with the portal's message), runs `doctor`, and pushes one evidence file that must appear on a UAT release; it writes a readiness record (the release candidate, the UAT portal commit from `/api/health`, the tool versions). The UAT-only credentials are minted by the portal's `scripts/uat-mint-installer-smoke-credentials.mjs` and loaded into this repository's secrets by `scripts/load-uat-smoke-secrets.sh` (R7). The evidence-push step is not automated yet.

**What it cannot prove:** the CI subscription check (`check-entitlement.sh`) runs only against `devaudit.ai` hosts and passes with a warning anywhere else. A lapsed organisation failing CI is therefore proven by that script's shell tests, not against UAT.

**Which packages it uses:** a release candidate. Run `scripts/uat-smoke.sh publish-rc` (or the `UAT smoke` workflow with `publish_rc`) to publish an `-rc` of the five packages to the UAT registry, then `scripts/uat-smoke.sh check <rc>`: UAT is up, unauthenticated calls are refused, an entitled project is entitled, a Free organisation is not, and the rc installs from the UAT registry with `npx`. The `UAT smoke` workflow also runs the checks nightly against the packages already on UAT once `UAT_SMOKE_ENABLED` is `true`. Still by hand (section H of the portal's `MANUAL_UAT.md`): `devaudit install` stopping in the sandbox repository, and an evidence upload appearing on a UAT release.

## 6. A release, and its record

The steps are in [`devaudit-release-procedure.md`](../devaudit-release-procedure.md). Put this in the release pull request's description:

```markdown
## Test record

**Release test plan** (surfaces changed since the last tag, configurations touched):

- ...

| Record                                      | Result | Note |
| ------------------------------------------- | ------ | ---- |
| Required checks on the head commit          |        |      |
| macOS and Windows legs                      |        |      |
| Release validation (PASS / WARN / FAIL)     |        |      |
| WARN dispositions                           |        |      |
| Cross-repository smoke (who, when)          |        |      |
| Dependency and security step                |        |      |

**Go / no-go:**
```

The table above is what `release-gate.sh` writes (R1, landed): rows are filled from the gates and the *Go / no-go* line is left for the maintainer. The release's tracking issue is generated from the changelog and the gate state (R5).

**After publishing, the post-release checks and the record** (portal strategy §12.2). `post-release-verify.sh` runs when a release is published, does checks 1 to 4 and posts the record on the tracking issue (R3, landed); `release-watch.sh` does 6 (R4, landed). They need the repository's `DEVAUDIT_RELEASE_READ_KEY` (and `RELEASE_WATCH_TOKEN` for 6); a step whose input is missing is SKIP in the record, never a pass.

| # | Check | Today | Target (issue) |
| --- | --- | --- | --- |
| 1 | `release.yml` is green; each of the six packages answers `npm view` at the new version; `gh release view` shows the release | `release.yml` verifies installability per package; `post-release-verify.sh` does the rest (R3, scripted) | unchanged |
| 2 | A clean `npx @metasession.co/devaudit-cli@<version> --version` and `--help` in a temporary directory | `post-release-verify.sh` (R3, scripted) | unchanged |
| 3 | `/docs` on the portal carries the release's documents (checked against the published files, not only an HTTP 200) | `post-release-verify.sh` (R3, scripted) | unchanged |
| 4 | `devaudit update` on a throwaway repository from the **published** package, then its `doctor` | `post-release-verify.sh` (R3, scripted) | unchanged |
| 5 | Back-merge `main` into `develop`; close the issues by hand | `hotfix-backmerge.yml` and by hand | unchanged |
| 6 | Watch the first consumer updates: each consumer's first pull request with the new version, and any issue they raise | `release-watch.sh` (R4, scripted) | unchanged |

A failure is fixed forward with a new patch version.

## 7. Defects

A defect is a GitHub issue labelled `bug`. A fix adds a test that fails without it. A defect found after publishing is fixed forward with a new patch version: registry versions are immutable.

## 8. Known gaps

- The cross-repository smoke is automated at the API level (`scripts/uat-smoke.sh`); the install and evidence-upload steps in the sandbox repository are still by hand.
- Each onboarding preset is installed into a fixture repository by `cli/test/install.test.ts` (presets A to D); it checks the configuration kept, valid YAML and the 20,000-byte `run:` limit. Layer 2b still has no per-preset scenario.
- Synced and repository shell tests do not all run on every pull request.
- A slow host can time out some Vitest tests; rerun on a quiet host before judging them.

## 9. Review

Review this plan when a suite, a required check or the release procedure changes, and quarterly.

## 10. How this plan stays true

- **One list of gates.** The gates of §4 and the post-release checks of §6 are listed once, with an id, in `scripts/release-gates.tsv` (R1; it lists the §4 gates today, and the §6 post-release checks follow with R6). `release-gate.sh` runs from it, the pull request's test record is rendered from it, and a contract test fails when a gate in this plan has no entry there or the reverse. A gate cannot be added or dropped from the process without the plan changing.
- **Documents change with the scripts.** Each pull request that lands a script updates this plan (the status of its gates), the release procedure and the portal's strategy in the same change; the contract tests for the release procedure (`release-procedure-contract.test.sh` and the others) pin the rest.
- **The tools are tested.** Each script has a shell test with stubbed `gh`, `npm` and `curl`, including its fail-closed cases, registered in `template-lint.yml`.
- **No session needed.** The gate runs as a workflow on the promotion pull request; the post-release verification runs when a release is published.
- **Self-governance.** The records are written in a stable format so they can be uploaded to the audit instance as evidence once it exists ([#1400](https://github.com/metasession-dev/DevAudit-Installer/issues/1400), DevAudit on DevAudit; decided 2026-12-12 to proceed in parallel with releasing, not before it). Until then the record is the pull request's test record, the go / no-go and the tracking issue.
