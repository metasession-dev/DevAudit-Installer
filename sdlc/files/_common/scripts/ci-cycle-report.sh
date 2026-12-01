#!/usr/bin/env bash
# ci-cycle-report.sh — collect the facts the `ci-cycle-time` skill analyses (DevAudit-Installer#1351).
#
# Read-only and deterministic: it calls the GitHub REST API through `gh api` and reads local files, prints ONE JSON
# document on standard output and always exits 0. A call that cannot be read becomes `null` plus a line in `notes`, so
# the skill reports what it could not measure instead of guessing.
#
# Environment:
#   REPOSITORY  owner/name (default: the repository `gh` resolves from the current directory)
#   WORKFLOW    the gating workflow file (default ci.yml; `ci-<target>.yml` for a multi-target project)
#   RUNS        how many recent completed runs of it to read (default 20)
#   CONFIG      path of sdlc-config.json (default ./sdlc-config.json)
#
# Output keys:
#   runs          per run: id, event, branch, sha, conclusion, prs, job (the longest job), queueMinutes (created to started:
#                 waiting for a runner), setupMinutes (started to the first real step: waiting in "Set up runner"),
#                 otherRunsDuringSetup (other runs of the repository active in that window; 0 with a long setup means the
#                 wait was not this repository's own), runMinutes, reportOnlyFailed (a step named "report-only" failed)
#   latestJob     the newest run's longest job with every step: minutes, share of the job, reportOnly
#   repeats       runs per workflow and the commits that ran more than once (all workflows, last 100 runs)
#   runners       name, status, busy, labels; activeWorkflows counts the repository's active workflows
#   hostServices  the runner services of the machine the script runs on (systemd units `actions.runner.*`) and the
#                 repository or organization each serves; null when systemctl is not available (not the runner host)
#   pullRequests  sampled pull requests and whether each changed only documentation or evidence
#   config        the sdlc-config.json keys that decide CI cost
#   playwright    the Playwright config found, its `workers` lines and project names
set -uo pipefail

command -v gh >/dev/null 2>&1 || { echo '{"error":"the gh CLI is missing","notes":[]}'; exit 0; }
command -v jq >/dev/null 2>&1 || { echo '{"error":"jq is missing","notes":[]}'; exit 0; }

REPOSITORY="${REPOSITORY:-$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null)}"
[ -n "$REPOSITORY" ] || { echo '{"error":"no repository: set REPOSITORY","notes":[]}'; exit 0; }
WORKFLOW="${WORKFLOW:-ci.yml}"
RUNS="${RUNS:-20}"
CONFIG="${CONFIG:-sdlc-config.json}"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
: > "$TMP/notes"
: > "$TMP/runs.ndjson"
: > "$TMP/prs.ndjson"

# api <path under repos/<repository>/>: the JSON of a GET, or null (and a note) when it cannot be read.
api() {
  local out
  if out="$(gh api "repos/${REPOSITORY}/$1" 2>/dev/null)" && printf '%s' "$out" | jq -e . >/dev/null 2>&1; then
    printf '%s' "$out"
  else
    echo "could not read $1" >> "$TMP/notes"
    printf 'null'
  fi
  return 0
}

# --- runs of the gating workflow, with the longest job of each ---------------------------------------------------
RUN_LIST="$(api "actions/workflows/${WORKFLOW}/runs?per_page=${RUNS}&status=completed" |
  jq -c '[(.workflow_runs // [])[] | {id, event, branch: .head_branch, sha: .head_sha, conclusion, prs: [.pull_requests[]?.number]}]')"

for id in $(printf '%s' "$RUN_LIST" | jq -r '.[].id'); do
  api "actions/runs/${id}/jobs?per_page=100" | jq -c --argjson id "$id" '
    def secs($a; $b): (($b | fromdateiso8601) - ($a | fromdateiso8601));
    [(.jobs // [])[]
      | select(.started_at != null and .completed_at != null and .conclusion != "skipped")
      | ([(.steps // [])[] | select(.name != "Set up job" and .started_at != null)] | .[0].started_at) as $first
      | {name, queue: secs(.created_at; .started_at), run: secs(.started_at; .completed_at),
         started: .started_at, setupEnd: $first, setup: (if $first == null then null else secs(.started_at; $first) end),
         steps: [(.steps // [])[] | select(.started_at != null and .completed_at != null) | {name, conclusion, seconds: secs(.started_at; .completed_at)}]}]
    | (max_by(.run)) as $j
    | {id: $id, job: $j.name, queueSeconds: $j.queue, runSeconds: $j.run, started: $j.started, setupEnd: $j.setupEnd, setupSeconds: $j.setup, steps: ($j.steps // [])}' >> "$TMP/runs.ndjson" 2>/dev/null
done

# every recent run of every workflow, with its window, to tell whether anything else of this repository ran during a setup wait
ALL_RUNS_RAW="$(api "actions/runs?per_page=100")"
ALL_WINDOWS="$(printf '%s' "$ALL_RUNS_RAW" | jq -c '[(.workflow_runs // [])[] | {id, start: .run_started_at, end: .updated_at}]')"
[ -n "$ALL_WINDOWS" ] || ALL_WINDOWS='[]'

RUN_ROWS="$(jq -s -c --argjson runs "$RUN_LIST" --argjson all "$ALL_WINDOWS" '
  def mins: if . == null then null else (. / 6 | round / 10) end;
  def reportOnly: (.name | test("report-only"; "i"));
  [.[] | . as $j | (($runs[] | select(.id == $j.id)) + {
      job: $j.job, queueMinutes: ($j.queueSeconds | mins), setupMinutes: ($j.setupSeconds | mins), runMinutes: ($j.runSeconds | mins),
      otherRunsDuringSetup: (if $j.setupEnd == null then null else ([$all[] | select(.id != $j.id and .start <= $j.setupEnd and .end >= $j.started)] | length) end),
      reportOnlyFailed: any($j.steps[]; reportOnly and .conclusion == "failure")})]' "$TMP/runs.ndjson" 2>/dev/null)"
[ -n "$RUN_ROWS" ] || RUN_ROWS='[]'

LATEST="$(jq -s -c '
  def reportOnly: (.name | test("report-only"; "i"));
  (map(select(.runSeconds != null and .runSeconds > 0)) | .[0]) as $j
  | if $j == null then null else
      {runId: $j.id, job: $j.job, runMinutes: ($j.runSeconds / 6 | round / 10),
       steps: [$j.steps[] | {name, conclusion, minutes: (.seconds / 6 | round / 10), share: (.seconds / $j.runSeconds * 100 | round / 100), reportOnly: reportOnly}]} end' "$TMP/runs.ndjson" 2>/dev/null)"
[ -n "$LATEST" ] || LATEST='null'

# --- the same commits across every workflow ---------------------------------------------------------------------
REPEATS="$(printf '%s' "$ALL_RUNS_RAW" | jq -c '
  [(.workflow_runs // [])[] | {sha: .head_sha, workflow: .name, event}] as $r
  | {sampledRuns: ($r | length),
     byWorkflow: ($r | group_by(.workflow) | map({workflow: .[0].workflow, runs: length}) | sort_by(-.runs)),
     commitsRunMoreThanOnce: ($r | group_by(.sha) | map({sha: .[0].sha[0:7], runs: length, workflows: (map(.workflow) | unique)}) | map(select(.runs >= 2)) | sort_by(-.runs) | .[0:10])}')"
[ -n "$REPEATS" ] || REPEATS='null'

# --- runners and workflows --------------------------------------------------------------------------------------
RUNNERS="$(api "actions/runners?per_page=100" | jq -c '[(.runners // [])[] | {name, status, busy, labels: [.labels[].name]}]')"
[ -n "$RUNNERS" ] || RUNNERS='[]'
ACTIVE="$(api "actions/workflows?per_page=100" | jq -c '[(.workflows // [])[] | select(.state == "active")] | length')"
[ -n "$ACTIVE" ] || ACTIVE='null'

# --- runner services on this machine ---------------------------------------------------------------------------
HOST='null'
if command -v systemctl >/dev/null 2>&1; then
  UNITS="$(systemctl list-units 'actions.runner.*' --all --no-legend --plain 2>/dev/null | awk '{print $1 " " $3 " " $4}')"
  HOST="$(printf '%s\n' "$UNITS" | jq -R -s -c '
    [split("\n")[] | select(length > 0) | split(" ") | {unit: .[0], active: .[1], sub: .[2],
       serves: (.[0] | sub("^actions\\.runner\\."; "") | sub("\\.service$"; "") | sub("\\.[^.]*$"; ""))}]')"
  [ -n "$HOST" ] || HOST='null'
fi

# --- is a sampled pull request documentation or evidence only? --------------------------------------------------
DOCS_RE='^(docs/|SDLC/|compliance/|\.devaudit/|evidence/|pending-releases/|\.github/ISSUE_TEMPLATE/)|\.md$'
for n in $(printf '%s' "$RUN_LIST" | jq -r '[.[] | select(.event == "pull_request") | .prs[]] | unique | .[0:10] | .[]'); do
  api "pulls/${n}/files?per_page=100" | jq -c --argjson n "$n" --arg re "$DOCS_RE" '
    {number: $n, docsOnly: (if type == "array" and length > 0 then all(.[]; .filename | test($re)) else null end)}' >> "$TMP/prs.ndjson" 2>/dev/null
done
PRS="$(jq -s -c '.' "$TMP/prs.ndjson" 2>/dev/null)"
[ -n "$PRS" ] || PRS='[]'

# --- what the repository configures -----------------------------------------------------------------------------
CFG='null'
WORKDIR='.'
if [ -f "$CONFIG" ]; then
  CFG="$(jq -c '{runner, working_directory, e2e_projects, report_only_e2e_enabled, report_only_e2e_projects, release_gate_tier,
    post_deploy_full_regression, scheduled_full_regression, paths_ignore, e2e_regression_timeout_minutes, e2e_data_isolation,
    test_tier_smoke, test_tier_critical, test_tier_full} | with_entries(select(.value != null))' "$CONFIG" 2>/dev/null)"
  [ -n "$CFG" ] || CFG='null'
  WORKDIR="$(jq -r '.working_directory // "."' "$CONFIG" 2>/dev/null)"
  [ -n "$WORKDIR" ] || WORKDIR='.'
else
  echo "no $CONFIG in the current directory" >> "$TMP/notes"
fi

PW='null'
for dir in "$WORKDIR" .; do
  for file in playwright.config.ts playwright.config.js playwright.config.mjs playwright.config.cjs; do
    if [ "$PW" = null ] && [ -f "$dir/$file" ]; then
      WORKERS="$(grep -nE '^[[:space:]]*workers[[:space:]]*:' "$dir/$file" | sed -E 's/^([0-9]+):[[:space:]]*/\1: /' | jq -R . | jq -s -c .)"
      PROJECTS="$(grep -oE "name:[[:space:]]*['\"][^'\"]+['\"]" "$dir/$file" | sed -E "s/^name:[[:space:]]*['\"]//; s/['\"]\$//" | jq -R . | jq -s -c .)"
      PW="$(jq -n -c --arg file "$dir/$file" --argjson workers "${WORKERS:-[]}" --argjson projects "${PROJECTS:-[]}" '{file: $file, workers: $workers, projects: $projects}')"
    fi
  done
done

jq -n -c --arg repository "$REPOSITORY" --arg workflow "$WORKFLOW" \
  --argjson runs "$RUN_ROWS" --argjson latestJob "$LATEST" --argjson repeats "$REPEATS" \
  --argjson runners "$RUNNERS" --argjson host "$HOST" --argjson active "$ACTIVE" --argjson prs "$PRS" --argjson config "$CFG" --argjson playwright "$PW" \
  --slurpfile notes <(jq -R . "$TMP/notes") '
  {repository: $repository, workflow: $workflow, runs: $runs, latestJob: $latestJob, repeats: $repeats,
   runners: {list: $runners, activeWorkflows: $active}, hostServices: $host, pullRequests: $prs, config: $config, playwright: $playwright, notes: $notes}'
exit 0
