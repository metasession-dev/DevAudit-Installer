# Test plan: DevAudit Installer

**Version:** 1.0, 2026-12-08. **Parents:** the SDLC's [Test Policy](../../sdlc/files/_common/Test_Policy.md), [Test Strategy](../../sdlc/files/_common/Test_Strategy.md) and [Test Architecture](../../sdlc/files/_common/Test_Architecture.md), and the strategy for both products, `docs/QA/TEST_STRATEGY.md` in the portal repository, which says which level proves which behaviour and which configurations are tested. This plan says how to run it for this repository.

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

**Exit (all must hold to tag):**

| Gate | Threshold |
| --- | --- |
| Required checks on the release pull request (`Test (linux / node 22)`, `Semgrep`, `Template Lint`, consumer names, `Enforce GitFlow`, `Package contents`) | Green on the head commit |
| macOS and Windows legs | Green. One rerun for a Windows timeout, recorded |
| Release validation | 0 FAIL; a written disposition for each WARN; consumer and layer 2b rows present |
| Layer 2b coverage | Each changed surface exercised, or its WARN explained |
| Cross-repository smoke | Every step passes |
| Dependencies | Alerts classified; `npm audit --omit=dev` has no high or critical in any package |
| Open critical defects | 0 |

## 5. Cross-repository smoke

Follow section H of the portal repository's `docs/QA/MANUAL_UAT.md`.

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

After publishing, add the post-release record: the six packages at the new version, the GitHub release, a clean `npx` run of `--version` and `--help`, and `/docs` on the portal.

## 7. Defects

A defect is a GitHub issue labelled `bug`. A fix adds a test that fails without it. A defect found after publishing is fixed forward with a new patch version: registry versions are immutable.

## 8. Known gaps

- The cross-repository smoke is automated at the API level (`scripts/uat-smoke.sh`); the install and evidence-upload steps in the sandbox repository are still by hand.
- Each onboarding preset is installed into a fixture repository by `cli/test/install.test.ts` (presets A to D); it checks the configuration kept, valid YAML and the 20,000-byte `run:` limit. Layer 2b still has no per-preset scenario.
- Synced and repository shell tests do not all run on every pull request.
- A slow host can time out some Vitest tests; rerun on a quiet host before judging them.

## 9. Review

Review this plan when a suite, a required check or the release procedure changes, and quarterly.
