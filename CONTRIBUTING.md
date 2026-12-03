# Contributing

Thanks for looking. This repo holds the `devaudit` CLI, the plugin SDK, first-party plugins, and the SDLC framework templates that consumers sync. The web portal lives in a separate, private repository and is described at [devaudit.ai](https://devaudit.ai/) (formerly `META-COMPLY`; renamed during the 2026-05 repo split).

## Contribution policy

As of v1.0, the contract surface (CLI command shape, plugin SDK types, SDLC template structure) follows semver — breaking changes land as a major version bump, not silently. External pull requests are welcome.

Before sending a substantial PR:

- **Open an issue first** for anything beyond a small fix — the problem you're hitting, the change you'd propose, or a reference to a comparable tool's design. We'll confirm the change is in scope before you put in the work.
- **Security reports**: see [`SECURITY.md`](./SECURITY.md). Don't open public issues for those.
- **Questions**: open a discussion if Discussions are enabled, or an issue tagged `question` otherwise.

Small, obviously-scoped fixes (typos, docs, a clear bug with an obvious one-line fix) can go straight to a PR.

## Setting up a PR

Local setup:

```sh
git clone https://github.com/metasession-dev/DevAudit-Installer.git
cd DevAudit-Installer

# Build the SDK and the core once — the CLI and plugins depend on them via file: links.
( cd plugin-sdk && npm install --legacy-peer-deps && npm run build )
( cd core && npm install --legacy-peer-deps && npm run build )

# CLI
( cd cli && npm install --legacy-peer-deps && npm test )

# Plugins (after SDK is built)
( cd plugins/devaudit-plugin-prisma && npm install --legacy-peer-deps && npm test )
( cd plugins/devaudit-plugin-evidence-export && npm install --legacy-peer-deps && npm test )
```

The CLI tests are hermetic (devaudit-installer#1089): `cli/test/setup-hermetic-env.ts` puts a stub `gh` (answers `--version`, fails everything else at once) and a failing `npm` first on `PATH` for every test worker and removes GitHub and DevAudit credentials from the environment, so no test waits on the network or a real `gh`. A sync fixture therefore has to declare the node stack's devDependencies (use `nodeStackPackageJson()` from `cli/test/helpers-node-stack.ts`); otherwise the sync's `npm install` fails the test at once instead of hanging on the registry. A test that needs its own `gh` puts a stub earlier on `PATH`. `DEVAUDIT_DOCTOR_TIMING=1` and `DEVAUDIT_UPDATE_TIMING=1` print per-step timing on stderr when a test is slow.

Conventions:

- **Conventional commits**: `feat(cli): …`, `fix(plugin-sdk): …`, `chore(docs): …`. The same scopes that appear in `git log` already.
- **TypeScript strict**. No `any`, no `as any`. `noUncheckedIndexedAccess` is on across the board.
- **Tests before behaviour changes**. Every behaviour-changing PR adds or updates a vitest case in the same package.
- **CI matrix is mandatory**: Linux, macOS, Windows on node 22. All three must be green.
- **One PR per logical change**. Keep PRs reviewable; split refactors from behaviour changes when you can.
- **No consumer names.** Never name a project that uses DevAudit (a customer repo) in code, comments, tests, fixtures or docs; this repo is public. Use `example-app`, `example-org/example-app` or "a consumer". CI checks it (`scripts/check-no-consumer-names.sh`).
- **Co-author tags** for AI assistance. Use `Co-Authored-By:` on the commit when an AI tool contributed substantively. The `git log` history shows the current pattern.

## Branching Strategy — GitFlow

This repository uses a **GitFlow** branching model with five branch types:

### Branch roles

| Branch | Purpose | Direct push? |
|---|---|---|
| `main` | Production — stable, tagged framework versions | **No** — PR only |
| `develop` | Integration — active work merges here | **No** — PR only |
| `feature/*` | New work — branched from `develop` | Yes (to the feature branch) |
| `fix/*` | Bug fixes — branched from `develop` | Yes (to the fix branch) |
| `hotfix/*` | Production hotfixes — branched from `main` | Yes (to the hotfix branch) |

### Workflow

**Developing a feature or fix:**

1. Branch from `develop`: `git checkout develop && git pull && git checkout -b feature/<issue#>-<short-slug>`
2. Implement the change, committing with Conventional Commits
3. Open a PR into `develop`: `gh pr create --base develop --head feature/<issue#>-<short-slug>`
4. CI must pass on the PR before merging
5. Merge into `develop` (merge commits to preserve audit trail)

**Shipping a release:**

0. Run the [release validation plan](docs/release-validation-plan.md) (`scripts/release-validation.sh all <consumers...>`) on the candidate and paste its `results.md` on the release PR; a release ships only with no `FAIL`
1. Open a PR from `develop` into `main`: `gh pr create --base main --head develop`
2. CI must pass on `develop` before merging to `main`
3. Merge `develop` → `main` (merge commits)
4. Tag the release: `git tag vX.Y.Z`

**Hotfixing production:**

1. Branch from `main`: `git checkout main && git pull && git checkout -b hotfix/<issue#>-<short-slug>`
2. Implement the fix
3. Open a PR into `main`: `gh pr create --base main --head hotfix/<issue#>-<short-slug>`
4. After merge, immediately back-merge the hotfix into `develop` to keep the integration branch in sync
5. The repo automation opens a `backmerge/* -> develop` PR for reviewed hotfix merges; merge that PR before cutting the next release from `develop`

### Branch naming

- **Feature branches:** `feature/<issue#>-<short-slug>` (e.g. `feature/213-fix-terminology`)
- **Fix branches:** `fix/<issue#>-<short-slug>` (e.g. `fix/205-ci-gate-timeout`)
- **Hotfix branches:** `hotfix/<issue#>-<short-slug>` (e.g. `hotfix/301-prod-crash`)

### Commit conventions

- **Conventional Commits** for all messages: `feat(cli): …`, `fix(sdlc): …`, `docs(sdlc): …`, `chore(docs): …`
- Reference the issue number in the commit body where relevant
- Include `Co-Authored-By:` for AI-assisted commits
- CI must pass on `develop` before merging to `main`

## What lives where

| Path | Contents |
|---|---|
| `cli/` | The `devaudit` CLI source, tests, bin entry |
| `core/` | The `@metasession.co/devaudit-core` package — the pure shared core of the CLI and the portal |
| `contracts/frameworks/` | The framework registry (SOC 2, ISO 27001, ISO 29119, GDPR, EU AI Act clauses), proprietary like the rest of the repository; see [`docs/framework-registry.md`](./docs/framework-registry.md) |
| `plugin-sdk/` | The `@metasession.co/devaudit-plugin-sdk` package — plugin contract types |
| `plugins/devaudit-plugin-*/` | First-party plugins built against the SDK |
| `sdlc/` | Framework templates that get synced into consumer projects |
| `scripts/` | Helper scripts: `upload-evidence.sh` (synced into consumers; bundled into the CLI) + `validate-adapter.cjs`. Onboarding/sync live in the `devaudit` CLI (`cli/`). |
| `docs/` | Operator docs + design docs (including `devaudit-cli/` build plan + ADR) |
| `docs/ADR/` | Architectural Decision Records — immutable history |

## Publishing a release

Only a maintainer publishes, through `release.yml` on a tag (see [`docs/devaudit-release-procedure.md`](./docs/devaudit-release-procedure.md)). Packages go to the DevAudit portal's npm registry with `scripts/publish-to-portal.sh <package-dir>` (needs `DEVAUDIT_PUBLISH_TOKEN`; a stray `npm publish` also goes there, because each package's `publishConfig.registry` is the portal's, never public npm), and the public documents listed in `docs/public-docs.txt` with `scripts/publish-public-docs.sh`. Reading the registry needs `devaudit auth login`.

## Licensing of contributions

Contributions are made by Metasession Limited staff and contractors; all rights in them belong to Metasession Limited.

## Cross-repo payload contracts (#571)

This repo and the Portal (`metasession-dev/devaudit`) communicate via `repository_dispatch` events. When changing a dispatch payload (adding/removing/renaming a field), **both sides must be updated in the same PR cycle** — the sender (Portal) and the consumer (DevAudit-Installer CI templates).

### Contract file

Dispatch payload schemas are defined in [`contracts/dispatch-payloads.json`](./contracts/dispatch-payloads.json). Both repos hold a copy and must stay in sync. The `sync-evidence-contract.yml` workflow notifies this repo when the Portal updates its copy.

### Rules

1. **Never remove a field from a dispatch payload without updating the consumer workflow.** The consumer reads `github.event.client_payload.<field>` — a missing field silently produces empty strings, not errors.
2. **When adding a field, make it nullable or optional in the consumer.** The consumer workflow must handle the field being absent (e.g. `${{ github.event.client_payload.approved_sha || '' }}`).
3. **When renaming a field, add the new name first, keep the old name as an alias for one release cycle, then remove it.** This gives the consumer time to migrate.
4. **Test both sides.** The Portal has unit tests for dispatch payloads (`tests/unit/services/approval-service.test.ts`); the DevAudit-Installer has shell tests for the consumer workflows. Run both before merging.
