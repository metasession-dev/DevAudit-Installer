# Safe Playwright worker counts and shard sizes

Used when `ci-cycle-time` finds `workers: 1` in CI (for example `workers: process.env.CI ? 1 : undefined`) on a runner with several cores, or a single serial job that dominates the pipeline. The pinned 1 usually dates from an earlier flaky period; check whether the reason still holds before raising it.

## Is the suite safe to run in parallel?

Workers run spec files at the same time, each in its own browser, against the same app and the same database. Check, in this order:

1. **Shared state between files.** Specs that create, update or delete the same rows (the same user, the same order, a counter, a cart) race. Read the seed and reset (`e2e-test-data`): per-test unique data (a run id in names) is parallel-safe; one shared fixture mutated by several files is not.
2. **Serial describes.** `test.describe.configure({ mode: 'serial' })` keeps a group in order inside one worker; it is not a reason to pin the whole run to one.
3. **Login state.** An authenticated project that reuses one stored session is safe; a spec that logs out, changes the password or rotates the session of the shared account is not.
4. **App and database limits.** A dev server compiles routes on first hit (a cold-compile latency spike with more workers hitting new routes at once; see `diagnostic-playbook.md`); a database pool smaller than workers plus the app's own connections starves; a rate limit on login or email trips.
5. **Runner headroom.** Roughly one worker per 1 to 2 cores for a dev-mode server, since the server and the browsers share the machine. 8 cores: start at 2 to 4, not 8.

## Raising it, safely

1. Set the count with a variable so it can be changed without a code edit: `workers: process.env.CI ? Number(process.env.E2E_WORKERS ?? 2) : undefined`.
2. Raise one step at a time (1, 2, 4), running the full tier **twice** at each step on the CI runner, not only locally; a result that differs from the 1-worker run, or a spec that fails in one of the two, means shared state.
3. Fix the shared-state spec (isolate its data, or mark its describe serial) before raising further; do not hide it with retries.
4. Record the minutes per step before and after (`ci-cycle-time` Phase 1), and the count that stopped helping: past a point the browsers contend for the same cores and the time rises.
5. The `e2e_regression_timeout_minutes` ceiling stays as set unless the new time needs it lower or higher.

## Shards

Shard (`--shard=i/n` inside one job, see `reliability-fixes.md`) when the tier still exceeds its budget after workers stop helping or when long-run degradation shows (the signature in `diagnostic-playbook.md`). Size by time: aim for shards of 10 to 15 minutes, which for a 30 minute suite is 2 or 3 shards, not 8. Each extra shard adds a dev-server restart and, with a database reset, its cost. A shared-database suite shards only when each shard resets or seeds its own data; otherwise shards collide the way workers do.
