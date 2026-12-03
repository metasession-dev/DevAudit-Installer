# Report template

Keep it to one screen of table plus the notes below it. Replace each bracket; delete a row you cannot support with a number.

```markdown
# CI cycle time: <repository>, <date>

**Sample:** <n> runs of <workflow>, <first date> to <last date>. **Median push to result:** <x> min (queue <q>, run <r>). **Target:** 10 to 15 min.

## Ranked changes

| # | Finding (evidence) | Change | Saves per PR | Saves per week | Risk | Applied with |
| - | ------------------ | ------ | ------------ | -------------- | ---- | ------------ |
| 1 | <report-only step: 31.2 of 40.2 min (78%), repeats smoke, failed in 6 of 10 runs> | <report_only_e2e_enabled false; the critical tier stays on the release PR and nightly> | <31 min> | <n h> | <low: the release gate covers it> | devaudit-configure |
| 2 | ... | ... | ... | ... | ... | ... |

Overlaps counted once: <which rows share minutes>. **Total, if all applied:** <x> min per PR, <y> h per week; push to result <a> to <b> min.

## Not measured

<each `notes` entry and what it would have shown, for example "runner list not readable: repository admin needed">

## Decisions for the operator

<the 2 or 3 approvals needed; config-only rows list the exact `devaudit configure set` command>

## Measure after the change

Queue and run minutes of the next pull request through `./scripts/ci-cycle-report.sh`, against: queue <q>, run <r>.
```

Rules: evidence is a number from the report; a saving is a range when fewer than 10 runs were sampled; risks name what could go undetected; do not list a change twice under two names.
