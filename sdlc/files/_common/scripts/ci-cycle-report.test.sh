#!/usr/bin/env bash
# ci-cycle-report.test.sh — tests for ci-cycle-report.sh (DevAudit-Installer#1351), with a fake `gh` that answers
# `gh api` from fixture files and a fixture shaped like the case the script exists for: a gating job that queued
# 77 minutes and spent 31 of its 40 minutes in a report-only step.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

PASS=0
FAIL=0
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

check() {
  local name="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    echo "  ✓ $name"
    PASS=$((PASS + 1))
  else
    echo "  ✗ $name"
    echo "    Expected: $expected"
    echo "    Actual:   $actual"
    FAIL=$((FAIL + 1))
  fi
}

# fake gh: `gh api repos/<owner>/<name>/<path>` prints $FIXTURES/<path with every non-alphanumeric as _>.json, else fails.
BIN="$WORK/bin"
FIXTURES="$WORK/fixtures"
mkdir -p "$BIN" "$FIXTURES"
cat > "$BIN/gh" <<'SH'
#!/usr/bin/env bash
[ "$1" = api ] || exit 1
f="$FIXTURES/$(printf '%s' "${2#repos/*/*/}" | tr -c 'A-Za-z0-9' _).json"
[ -f "$f" ] && cat "$f" || exit 1
SH
chmod +x "$BIN/gh"
export FIXTURES

put() { cat > "$FIXTURES/$1.json"; }

put 'actions_workflows_ci_yml_runs_per_page_20_status_completed' <<'JSON'
{"workflow_runs":[
 {"id":101,"event":"pull_request","head_branch":"fix/x","head_sha":"aaaaaaaaaaaa","conclusion":"success","pull_requests":[{"number":7}]},
 {"id":100,"event":"push","head_branch":"develop","head_sha":"bbbbbbbbbbbb","conclusion":"success","pull_requests":[]}]}
JSON
put 'actions_runs_101_jobs_per_page_100' <<'JSON'
{"jobs":[
 {"name":"plan","created_at":"2026-12-01T15:24:00Z","started_at":"2026-12-01T15:24:10Z","completed_at":"2026-12-01T15:24:30Z","conclusion":"success","steps":[]},
 {"name":"Quality Gates","created_at":"2026-12-01T15:24:00Z","started_at":"2026-12-01T16:41:00Z","completed_at":"2026-12-01T17:21:12Z","conclusion":"success","steps":[
  {"name":"Install","conclusion":"success","started_at":"2026-12-01T16:41:00Z","completed_at":"2026-12-01T16:43:00Z"},
  {"name":"E2E Tests","conclusion":"success","started_at":"2026-12-01T16:43:00Z","completed_at":"2026-12-01T16:47:36Z"},
  {"name":"Authenticated E2E (report-only)","conclusion":"failure","started_at":"2026-12-01T16:47:36Z","completed_at":"2026-12-01T17:18:48Z"},
  {"name":"Build Check","conclusion":"success","started_at":"2026-12-01T17:18:48Z","completed_at":"2026-12-01T17:20:18Z"},
  {"name":"Skipped step","conclusion":"skipped","started_at":null,"completed_at":null}]},
 {"name":"upload","created_at":"2026-12-01T17:21:12Z","started_at":"2026-12-01T17:21:12Z","completed_at":"2026-12-01T17:21:12Z","conclusion":"skipped","steps":[]}]}
JSON
put 'actions_runs_100_jobs_per_page_100' <<'JSON'
{"jobs":[{"name":"Quality Gates","created_at":"2026-12-01T14:00:00Z","started_at":"2026-12-01T14:01:00Z","completed_at":"2026-12-01T14:21:00Z","conclusion":"success","steps":[
 {"name":"Set up job","conclusion":"success","started_at":"2026-12-01T14:01:00Z","completed_at":"2026-12-01T14:01:05Z"},
 {"name":"Authenticated E2E (report-only)","conclusion":"success","started_at":"2026-12-01T14:05:00Z","completed_at":"2026-12-01T14:15:00Z"}]}]}
JSON
put 'actions_runs_per_page_100' <<'JSON'
{"workflow_runs":[
 {"id":101,"run_started_at":"2026-12-01T15:24:00Z","updated_at":"2026-12-01T17:21:12Z","head_sha":"aaaaaaaaaaaa","name":"CI Pipeline","event":"pull_request"},
 {"id":100,"run_started_at":"2026-12-01T14:00:00Z","updated_at":"2026-12-01T14:21:00Z","head_sha":"bbbbbbbbbbbb","name":"CI Pipeline","event":"push"},
 {"id":999,"run_started_at":"2026-12-01T14:02:00Z","updated_at":"2026-12-01T14:03:00Z","head_sha":"cccccccccccc","name":"Other","event":"push"},
 {"head_sha":"aaaaaaaaaaaa","name":"Feature In-Scope E2E","event":"pull_request"},
 {"head_sha":"bbbbbbbbbbbb","name":"CI Pipeline","event":"push"}]}
JSON
put 'actions_runners_per_page_100' <<'JSON'
{"runners":[{"name":"example-runner","status":"online","busy":true,"labels":[{"name":"self-hosted"},{"name":"example-ci"}]}]}
JSON
put 'actions_workflows_per_page_100' <<'JSON'
{"workflows":[{"state":"active"},{"state":"active"},{"state":"disabled_manually"},{"state":"active"}]}
JSON
put 'pulls_7_files_per_page_100' <<'JSON'
[{"filename":"docs/guide.txt"},{"filename":"README.md"}]
JSON

REPO="$WORK/repo"
mkdir -p "$REPO"
cat > "$REPO/sdlc-config.json" <<'JSON'
{"runner":"self-hosted","e2e_projects":["smoke","critical"],"release_gate_tier":"critical","unrelated_secret_key":"x"}
JSON
cat > "$REPO/playwright.config.ts" <<'TS'
export default defineConfig({
  workers: process.env.CI ? 1 : undefined,
  projects: [{ name: 'smoke' }, { name: "critical" }],
});
TS

# fake systemctl: two runner services, of two repositories, on this host
cat > "$BIN/systemctl" <<'SH'
#!/usr/bin/env bash
echo "actions.runner.example-org-app-one.runner-a.service loaded active running GitHub Actions Runner (x)"
echo "actions.runner.example-org-app-two.runner-b.service loaded active running GitHub Actions Runner (y)"
SH
chmod +x "$BIN/systemctl"

run() { (cd "$REPO" && PATH="$BIN:$PATH" REPOSITORY=o/r "$@" bash "$SCRIPT_DIR/ci-cycle-report.sh"); }
OUT="$(run env)"

echo "ci-cycle-report.sh"
check "output is one JSON document" "true" "$(printf '%s' "$OUT" | jq -e . >/dev/null && echo true)"
check "queue minutes of the gating job" "77" "$(printf '%s' "$OUT" | jq '.runs[0].queueMinutes')"
check "the gating job is the longest job" "Quality Gates" "$(printf '%s' "$OUT" | jq -r '.runs[0].job')"
check "run minutes of the gating job" "40.2" "$(printf '%s' "$OUT" | jq '.runs[0].runMinutes')"
check "a failing report-only step is counted per run" "true,false" "$(printf '%s' "$OUT" | jq -r '[.runs[].reportOnlyFailed] | join(",")')"
check "the second run's successful report-only step is not a failure" "false" "$(printf '%s' "$OUT" | jq '.runs[1].reportOnlyFailed')"
check "the report-only step is flagged with its minutes" "31.2" "$(printf '%s' "$OUT" | jq '.latestJob.steps[] | select(.reportOnly) | .minutes')"
check "the report-only step share of the job" "0.78" "$(printf '%s' "$OUT" | jq '.latestJob.steps[] | select(.reportOnly) | .share')"
check "steps without times are left out" "4" "$(printf '%s' "$OUT" | jq '.latestJob.steps | length')"
check "waiting for a runner and waiting in setup are separate numbers" "77:0" "$(printf '%s' "$OUT" | jq -r '.runs[0] | "\(.queueMinutes):\(.setupMinutes)"')"
check "a setup wait is measured to the first step after Set up job" "1:4" "$(printf '%s' "$OUT" | jq -r '.runs[1] | "\(.queueMinutes):\(.setupMinutes)"')"
check "another run active during that wait is counted" "1" "$(printf '%s' "$OUT" | jq '.runs[1].otherRunsDuringSetup')"
check "no other run during a setup means 0" "0" "$(printf '%s' "$OUT" | jq '.runs[0].otherRunsDuringSetup')"
check "a commit run by two workflows is listed" "aaaaaaa:2" "$(printf '%s' "$OUT" | jq -r '.repeats.commitsRunMoreThanOnce[0] | "\(.sha):\(.runs)"')"
check "runner busy state and labels" "true:example-ci" "$(printf '%s' "$OUT" | jq -r '.runners.list[0] | "\(.busy):\(.labels[1])"')"
check "only active workflows are counted" "3" "$(printf '%s' "$OUT" | jq '.runners.activeWorkflows')"
check "a documentation-only pull request is recognised" "7:true" "$(printf '%s' "$OUT" | jq -r '.pullRequests[0] | "\(.number):\(.docsOnly)"')"
check "only the keys that decide CI cost are copied" "e2e_projects,release_gate_tier,runner" "$(printf '%s' "$OUT" | jq -r '.config | keys | join(",")')"
check "the Playwright workers line is reported" "2: workers: process.env.CI ? 1 : undefined," "$(printf '%s' "$OUT" | jq -r '.playwright.workers[0]')"
check "the Playwright projects are listed" "smoke,critical" "$(printf '%s' "$OUT" | jq -r '.playwright.projects | join(",")')"
check "the repositories the host's runner services serve" "example-org-app-one,example-org-app-two" "$(printf '%s' "$OUT" | jq -r '[.hostServices[].serves] | join(",")')"
check "nothing was unreadable, so no notes" "0" "$(printf '%s' "$OUT" | jq '.notes | length')"

echo "an unreadable call is a note, never a failure"
rm "$FIXTURES/actions_runners_per_page_100.json" "$REPO/playwright.config.ts"
OUT2="$(run env)"
check "exit status 0 and valid JSON" "true" "$(printf '%s' "$OUT2" | jq -e . >/dev/null && echo true)"
check "the missing call is named in notes" "could not read actions/runners?per_page=100" "$(printf '%s' "$OUT2" | jq -r '.notes[0]')"
check "the runner list is empty" "0" "$(printf '%s' "$OUT2" | jq '.runners.list | length')"
check "no Playwright config is null" "null" "$(printf '%s' "$OUT2" | jq '.playwright')"

echo "no gh, no jq"
check "a missing gh is reported as JSON" "the gh CLI is missing" "$(cd "$REPO" && PATH="/nonexistent" /bin/bash "$SCRIPT_DIR/ci-cycle-report.sh" | jq -r '.error')"

echo ""
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
