# `devaudit` — the DevAudit CLI

`@metasession.co/devaudit-cli` (binary `devaudit`) installs DevAudit's SDLC into a project, keeps it in sync, and checks its health. The package bundles the framework templates (CI workflows, scripts, skills, AI rules, stage docs), so it needs nothing else at runtime. Node ≥ 22.

## Getting it

The CLI is served by the DevAudit registry (`https://devaudit.ai/api/npm/`), not by public npm, and a download needs an organisation with an active DevAudit subscription (a trial counts).

> Sign in first (`devaudit auth login`, or the two `npm config` lines in [Getting the CLI](https://devaudit.ai/docs/onboarding.md#getting-the-cli-sign-in-to-the-devaudit-registry) the first time) so npm can reach the DevAudit registry.

```bash
npx @metasession.co/devaudit-cli@latest --help            # always the latest, nothing installed
npm install -g @metasession.co/devaudit-cli               # or install once, then `devaudit <command>`
devaudit --version                                         # yours
npm view @metasession.co/devaudit-cli version              # the latest (signed in)
```

`devaudit doctor` also says when your CLI, or the CLI that last synced a project, is behind (`cli-version`).

## Commands

| Command | What it does |
| --- | --- |
| `install [path]` | Onboard a project: checks the subscription, creates the DevAudit project and its CI key, writes `sdlc-config.json`, sets GitHub secrets and branch protection, installs hooks and syncs the templates (12 steps, guided). |
| `join [path]` | A teammate on an onboarded project: hooks, skills and a personal viewer key; changes no shared secrets. |
| `update [paths...]` | Re-sync the framework templates into one or more projects; a file you changed is kept and reported as a conflict. |
| `doctor` | Read-only health check of a project (`--json`, `--fix`, `--guided`, `--explain <check>`, `--fleet` for every project your account can see). |
| `configure` | Validated changes to `sdlc-config.json` and repository secrets (`list`, `get`, `set`, `secret`; guided with no arguments). |
| `scan` | What a repository is set up to evidence for the standards you choose, from files only. |
| `auth login` · `auth logout` · `auth status` · `auth viewer-key set` | Your personal access token (and the npm registry lines), and viewer keys. |
| `release check` · `release status` | Read-only release readiness and status, with your viewer key. |
| `push` | Upload evidence (CI only: it needs the CI uploader key). |
| `status` · `uninstall` · `bootstrap-governance` · `agent-permissions apply` · `plugin …` | Project state, disconnecting a repository, governance starter templates, recommended agent deny rules, plugins. |

`devaudit <command> --help` lists every flag. The full documentation, including the SDLC itself, is published at <https://devaudit.ai/docs/onboarding.md> and in the DevAudit portal.

## Develop locally

```bash
cd cli
npm install --legacy-peer-deps
npm run build          # tsup -> dist/index.js
./bin/devaudit.js --help
npm test               # vitest; npx tsc --noEmit -p tsconfig.test.json type-checks the tests
```

`src/index.ts` registers the commands; `src/commands/` holds them, `src/install/` and `src/update/` the install and sync steps, `src/lib/` the shared pieces. The templates come from the repository's `sdlc/` folder; `npm run bundle:templates` copies them into `cli/sdlc/`, and packing the package runs it.

## Licence

Proprietary: see [`LICENSE`](./LICENSE). Use requires an active DevAudit subscription, under the platform terms at <https://devaudit.ai/terms>.
