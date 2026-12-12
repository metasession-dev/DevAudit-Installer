#!/usr/bin/env bash
# release-gate.sh — the pre-release gate (DevAudit-Installer#1399, R1). Gathers the evidence for every exit gate of
# docs/QA/TEST_PLAN.md section 4, fails closed, and writes the filled-in "Test record" for the release pull request.
#
#   scripts/release-gate.sh <version> [options]
#
#   --pr N                       the release pull request into main (default: the open one from develop)
#   --run-validation             run scripts/release-validation.sh all here (records the commit it validated)
#   --validation-dir DIR --validated-sha SHA
#                                or use the results of an earlier run (DIR/results.tsv), proved for that commit
#   --rehearsal-record FILE      the UAT rehearsal's record (scripts/uat-rehearsal.sh)
#   --dispositions FILE          a person's written decisions, one per line: `warn:<check>: why`, `defect:#N: why`,
#                                `dependency:<package or alert>: why`
#   --confirmed-version V        the maintainer's confirmation of the version (the procedure requires it)
#   --dispatch-legs              if the macOS and Windows legs have not run, dispatch cli.yml for develop and say so
#   --record FILE                where to write the Test record (default: release-record.md)
#   --repo OWNER/NAME            default: the repository of `origin`
#   --root DIR                   the checkout to judge (default: this repository)
#
# Each gate is `auto` (this script decides) or `person` (a person decides; the script shows what is outstanding): see
# scripts/release-gates.tsv, the one list the record and the test plan are checked against. A consumer is never named in
# the output: the release validation's results are read for counts only.
#
# Exit: 0 every gate passed; 1 a gate FAILed; 3 nothing failed but a gate is PENDING (a decision, a check still running,
# or evidence not supplied). A release is ready to tag only on 0 (and the maintainer's go / no-go on the pull request).
set -uo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SELF_DIR/.." && pwd)"
VERSION=""; PR=""; REPO=""; RUN_VAL=0; VAL_DIR=""; VAL_SHA=""; REHEARSAL=""; DISPOSITIONS=""; CONFIRMED=""; DISPATCH=0
RECORD="release-record.md"
PACKAGES=(plugin-sdk core cli sdlc plugins/devaudit-plugin-prisma plugins/devaudit-plugin-evidence-export)
# Required on a release pull request besides branch protection's own list (the procedure's Phase 3 step 3).
EXTRA_REQUIRED=("Package contents" "No consumer names in tracked files" "No links into the private portal repository")
LEG_MAC="Test (macos-latest / node 22)"; LEG_WIN="Test (windows-latest / node 22)"
FALLBACK_REQUIRED=("enforce-gitflow" "Test (linux / node 22)" "Semgrep")

die() { echo "release-gate: $*" >&2; exit 2; }
while [ $# -gt 0 ]; do
  case "$1" in
    --pr) shift; PR="${1:-}" ;;
    --run-validation) RUN_VAL=1 ;;
    --validation-dir) shift; VAL_DIR="${1:-}" ;;
    --validated-sha) shift; VAL_SHA="${1:-}" ;;
    --rehearsal-record) shift; REHEARSAL="${1:-}" ;;
    --dispositions) shift; DISPOSITIONS="${1:-}" ;;
    --confirmed-version) shift; CONFIRMED="${1:-}" ;;
    --dispatch-legs) DISPATCH=1 ;;
    --record) shift; RECORD="${1:-}" ;;
    --repo) shift; REPO="${1:-}" ;;
    --root) shift; ROOT="$(cd "${1:-}" && pwd)" || die "no such directory" ;;
    -*) die "unknown option: $1" ;;
    *) [ -z "$VERSION" ] && VERSION="$1" || die "unexpected argument: $1" ;;
  esac
  shift
done
[ -n "$VERSION" ] || die "usage: release-gate.sh <version> [options] (see the header)"
printf '%s' "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || die "the version must be x.y.z, got: $VERSION"
GATES="$SELF_DIR/release-gates.tsv"
[ -f "$GATES" ] || die "missing $GATES"
if [ -z "$REPO" ]; then REPO="$(git -C "$ROOT" remote get-url origin 2>/dev/null | sed -E 's#(git@github.com:|https://github.com/)##; s#\.git$##')"; fi
[ -n "$REPO" ] || die "cannot tell the repository: pass --repo OWNER/NAME"

declare -A STATE DETAIL
set_gate() { STATE[$1]="$2"; DETAIL[$1]="$3"; }

# ---- the candidate ----------------------------------------------------------------------------------------------
if [ -z "$PR" ]; then PR="$(gh pr list --repo "$REPO" --base main --head develop --state open --json number --jq '.[0].number // empty' 2>/dev/null)"; fi
CAND_SHA=""
[ -n "$PR" ] && CAND_SHA="$(gh pr view "$PR" --repo "$REPO" --json headRefOid --jq .headRefOid 2>/dev/null)"
[ -n "$CAND_SHA" ] || CAND_SHA="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)"

disposition_for() { # KEY (e.g. warn:2b:approval-gate-kept): the written reason after "KEY:", or empty (also when the reason is blank)
  local line
  { [ -n "$DISPOSITIONS" ] && [ -f "$DISPOSITIONS" ]; } || return 0
  line="$(grep -F -m1 -- "$1:" "$DISPOSITIONS")" || return 0
  line="${line#*"$1":}"
  printf '%s' "$line" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//'
}

# ---- gate: version ------------------------------------------------------------------------------------------------
gate_version() {
  local d v bad="" cl="$ROOT/cli/CHANGELOG.md" out
  for d in "${PACKAGES[@]}"; do
    v="$(jq -r .version "$ROOT/$d/package.json" 2>/dev/null)"
    [ "$v" = "$VERSION" ] || bad="$bad $d($v)"
  done
  [ -z "$bad" ] || { set_gate version FAIL "packages not at $VERSION:$bad"; return; }
  [ -f "$cl" ] || { set_gate version FAIL "no cli/CHANGELOG.md"; return; }
  grep -Eq "^## \[$VERSION\] — [0-9]{4}-[0-9]{2}-[0-9]{2}\$" "$cl" || { set_gate version FAIL "cli/CHANGELOG.md has no dated '## [$VERSION] — YYYY-MM-DD' heading"; return; }
  if [ -n "$(awk '/^## \[Unreleased\]/{f=1;next} /^## \[/{f=0} f && NF' "$cl")" ]; then set_gate version FAIL "[Unreleased] in cli/CHANGELOG.md is not empty"; return; fi
  out="$(npm view "@metasession.co/devaudit-cli@$VERSION" version 2>&1)"
  if [ "$(printf '%s' "$out" | tr -d '[:space:]')" = "$VERSION" ]; then set_gate version FAIL "$VERSION is already on the registry"; return; fi
  case "$out" in
    *E404*) set_gate version PASS "six packages at $VERSION, changelog dated and [Unreleased] empty, $VERSION not on the registry" ;;
    *E401* | *E403* | *ENEEDAUTH* | *"authenticate"*) set_gate version PENDING "packages and changelog are right, but the registry cannot be checked: sign in (devaudit auth login)" ;;
    *) set_gate version PENDING "packages and changelog are right, but the registry answered: $(printf '%s' "$out" | head -1 | cut -c1-120)" ;;
  esac
}

# ---- gates: checks and legs -----------------------------------------------------------------------------------------
CHECKS_JSON=""
load_checks() {
  [ -n "$PR" ] || return 1
  CHECKS_JSON="$(gh pr checks "$PR" --repo "$REPO" --json name,state 2>/dev/null)"
  if [ -z "$CHECKS_JSON" ] || [ "$CHECKS_JSON" = "[]" ]; then return 1; fi
  return 0
}
state_of() { printf '%s' "$CHECKS_JSON" | jq -r --arg n "$1" '[.[]|select(.name==$n)][0].state // "MISSING"'; }

gate_checks() {
  [ -n "$PR" ] || { set_gate checks FAIL "no release pull request from develop into main"; return; }
  load_checks || { set_gate checks PENDING "pull request #$PR reports no checks yet"; return; }
  local required=() name s bad="" waiting="" protected
  protected="$(gh api "repos/$REPO/branches/main/protection" --jq '.required_status_checks.contexts[]' 2>/dev/null)"
  if [ -n "$protected" ]; then while IFS= read -r name; do required+=("$name"); done <<< "$protected"; else required=("${FALLBACK_REQUIRED[@]}"); fi
  required+=("${EXTRA_REQUIRED[@]}")
  for name in "${required[@]}"; do
    s="$(state_of "$name")"
    case "$s" in
      SUCCESS) ;;
      MISSING | PENDING | IN_PROGRESS | QUEUED | WAITING) waiting="$waiting; $name ($s)" ;;
      *) bad="$bad; $name ($s)" ;;
    esac
  done
  # Any other check that is red is a failure too.
  local others
  others="$(printf '%s' "$CHECKS_JSON" | jq -r '.[]|select(.state|IN("FAILURE","ERROR","CANCELLED","TIMED_OUT","ACTION_REQUIRED"))|"\(.name) (\(.state))"')"
  [ -n "$others" ] && bad="$bad; $(printf '%s' "$others" | tr '\n' ',')"
  if [ -n "$bad" ]; then set_gate checks FAIL "not green on #$PR:${bad#;}"; return; fi
  if [ -n "$waiting" ]; then set_gate checks PENDING "not finished or not reported on #$PR:${waiting#;}"; return; fi
  set_gate checks PASS "all ${#required[@]} required checks green on #$PR at ${CAND_SHA:0:12}"
}

gate_legs() {
  if ! load_checks; then set_gate legs PENDING "no checks to read yet"; return; fi
  local m w
  m="$(state_of "$LEG_MAC")"; w="$(state_of "$LEG_WIN")"
  if [ "$m" = SUCCESS ] && [ "$w" = SUCCESS ]; then set_gate legs PASS "macOS and Windows green on #$PR"; return; fi
  case "$m$w" in
    *FAILURE* | *ERROR* | *CANCELLED* | *TIMED_OUT*) set_gate legs FAIL "macOS: $m; Windows: $w (one rerun is allowed for a Windows timeout, and must be recorded)"; return ;;
  esac
  if [ "$DISPATCH" = 1 ] && { [ "$m" = MISSING ] || [ "$w" = MISSING ]; }; then
    if gh workflow run cli.yml --repo "$REPO" --ref develop >/dev/null 2>&1; then set_gate legs PENDING "macOS and Windows had not run: cli.yml dispatched for develop; run the gate again when it finishes"; else set_gate legs PENDING "macOS and Windows had not run and cli.yml could not be dispatched"; fi
    return
  fi
  set_gate legs PENDING "macOS: $m; Windows: $w (they run on a pull request into main; --dispatch-legs runs them now)"
}

# ---- gate: validation (and the WARNs it leaves for a person) -----------------------------------------------------
VAL_TSV=""
gate_validation() {
  if [ "$RUN_VAL" = 1 ]; then
    local script="${RG_VALIDATION_SCRIPT:-$ROOT/scripts/release-validation.sh}" out sha_before
    [ -f "$script" ] || { set_gate validation FAIL "no $script"; return; }
    sha_before="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)"
    VAL_DIR="$(mktemp -d)"
    out="$(WORK_DIR="$VAL_DIR" bash "$script" all 2>&1)"; [ -f "$VAL_DIR/results.tsv" ] || { set_gate validation FAIL "release validation produced no results: $(printf '%s' "$out" | tail -1 | cut -c1-120)"; return; }
    VAL_SHA="$sha_before"
  fi
  [ -n "$VAL_DIR" ] || { set_gate validation PENDING "not run: pass --run-validation, or --validation-dir with --validated-sha"; return; }
  VAL_TSV="$VAL_DIR/results.tsv"
  [ -f "$VAL_TSV" ] || { set_gate validation FAIL "no results.tsv in $VAL_DIR"; return; }
  [ -n "$VAL_SHA" ] || { set_gate validation PENDING "results given without --validated-sha: the commit they validated is unknown"; return; }
  if [ -n "$CAND_SHA" ] && [ "$VAL_SHA" != "$CAND_SHA" ]; then set_gate validation FAIL "validated ${VAL_SHA:0:12} but the candidate is ${CAND_SHA:0:12}: run it again on the candidate"; return; fi
  local pass warn fail consumers twob
  pass="$(awk -F'\t' '$3=="PASS"' "$VAL_TSV" | wc -l | tr -d ' ')"; warn="$(awk -F'\t' '$3=="WARN"' "$VAL_TSV" | wc -l | tr -d ' ')"; fail="$(awk -F'\t' '$3=="FAIL"' "$VAL_TSV" | wc -l | tr -d ' ')"
  consumers="$(awk -F'\t' '$1!="installer" && $1 !~ /^fixture/' "$VAL_TSV" | wc -l | tr -d ' ')"; twob="$(awk -F'\t' '$2 ~ /^2b:/' "$VAL_TSV" | wc -l | tr -d ' ')"
  if [ "$fail" -gt 0 ]; then set_gate validation FAIL "$pass PASS, $warn WARN, $fail FAIL"; return; fi
  [ "$consumers" -gt 0 ] || { set_gate validation FAIL "no consumer rows: the run did not cover any consumer ($pass PASS, $warn WARN)"; return; }
  [ "$twob" -gt 0 ] || { set_gate validation FAIL "no layer 2b rows ($pass PASS, $warn WARN)"; return; }
  set_gate validation PASS "$pass PASS, $warn WARN, 0 FAIL on ${VAL_SHA:0:12}; $consumers consumer rows and $twob layer 2b rows present"
}

gate_warns() {
  [ -n "$VAL_TSV" ] && [ -f "$VAL_TSV" ] || { set_gate warns PENDING "no validation results to read WARNs from"; return; }
  local checks c missing="" n=0
  checks="$(awk -F'\t' '$3=="WARN"{print $2}' "$VAL_TSV" | sort -u)"
  [ -n "$checks" ] || { set_gate warns PASS "no WARN to dispose of"; return; }
  while IFS= read -r c; do
    n=$((n + 1))
    [ -n "$(disposition_for "warn:$c")" ] || missing="$missing $c"
  done <<< "$checks"
  if [ -n "$missing" ]; then set_gate warns PENDING "$n distinct WARN check(s); no written disposition (warn:<check>: why) for:$missing"; else set_gate warns PASS "all $n distinct WARN check(s) have a written disposition"; fi
}

# ---- gate: smoke --------------------------------------------------------------------------------------------------------
gate_smoke() {
  [ -n "$REHEARSAL" ] || { set_gate smoke PENDING "no rehearsal record: run scripts/uat-rehearsal.sh --rc <rc> --record FILE and pass --rehearsal-record"; return; }
  [ -f "$REHEARSAL" ] || { set_gate smoke FAIL "$REHEARSAL does not exist"; return; }
  local result fails skips rc commit
  result="$(sed -nE 's/^Result: \*\*([A-Z]+)\*\*.*/\1/p' "$REHEARSAL" | head -1)"
  fails="$(sed -nE 's/^Result: .*\(([0-9]+) failed, ([0-9]+) skipped\).*/\1/p' "$REHEARSAL" | head -1)"
  skips="$(sed -nE 's/^Result: .*\(([0-9]+) failed, ([0-9]+) skipped\).*/\2/p' "$REHEARSAL" | head -1)"
  rc="$(sed -nE 's/^- Release candidate: (.*)$/\1/p' "$REHEARSAL" | head -1)"
  commit="$(sed -nE 's/^- Portal: .*commit ([0-9a-f]+).*$/\1/p' "$REHEARSAL" | head -1)"
  [ "$result" = PASS ] || { set_gate smoke FAIL "the rehearsal record says '${result:-nothing}', not PASS"; return; }
  case "$rc" in "$VERSION"-rc*) ;; *) set_gate smoke FAIL "the rehearsal was of '${rc:-no release candidate}', not a release candidate of $VERSION"; return ;; esac
  if [ "${skips:-0}" -gt 0 ] && [ -z "$(disposition_for smoke:skipped)" ]; then
    set_gate smoke PENDING "rehearsal of $rc passed with $skips step(s) SKIPPED (a skipped step is not a pass): write why in the dispositions file (smoke:skipped: why)"; return
  fi
  set_gate smoke PASS "release candidate $rc passed the UAT rehearsal (${fails:-0} failed, ${skips:-0} skipped${skips:+, dispositioned}; UAT portal commit ${commit:0:12})"
}

# ---- gate: dependencies ---------------------------------------------------------------------------------------------------
gate_dependencies() {
  local d out high bad="" alerts nopen
  for d in "${PACKAGES[@]}"; do
    out="$(cd "$ROOT/$d" 2>/dev/null && npm audit --omit=dev --json 2>/dev/null)"
    high="$(printf '%s' "$out" | jq -r '(.metadata.vulnerabilities.high // 0) + (.metadata.vulnerabilities.critical // 0)' 2>/dev/null)"
    [ -n "$high" ] || { set_gate dependencies PENDING "npm audit gave no answer for $d"; return; }
    [ "$high" = 0 ] || bad="$bad $d($high)"
  done
  [ -z "$bad" ] || { set_gate dependencies FAIL "high or critical advisories in runtime dependencies:$bad"; return; }
  alerts="$(gh api "repos/$REPO/dependabot/alerts?state=open&per_page=100" --jq length 2>/dev/null)"
  [ -n "$alerts" ] || { set_gate dependencies PENDING "npm audit is clean, but the Dependabot alerts cannot be read"; return; }
  if [ "$alerts" -gt 0 ] && [ -z "$(disposition_for dependency:alerts)" ]; then set_gate dependencies PENDING "npm audit is clean; $alerts open Dependabot alert(s) need a written classification (dependency:alerts: runtime or dev, and why)"; return; fi
  nopen="$alerts open Dependabot alert(s)"
  set_gate dependencies PASS "npm audit --omit=dev clean in all ${#PACKAGES[@]} packages; $nopen"
}

gate_defects() {
  local list n missing="" line
  list="$(gh issue list --repo "$REPO" --state open --label bug --json number --jq '.[].number' 2>/dev/null)"
  if [ $? -ne 0 ]; then set_gate defects PENDING "open defects could not be listed"; return; fi
  if [ -z "$list" ]; then set_gate defects PASS "no open bug issue"; return; fi
  n="$(printf '%s\n' "$list" | grep -c .)"
  while IFS= read -r line; do [ -n "$(disposition_for "defect:#$line")" ] || missing="$missing #$line"; done <<< "$list"
  if [ -n "$missing" ]; then set_gate defects PENDING "$n open bug issue(s); no written disposition (defect:#N: why) for:$missing"; else set_gate defects PASS "$n open bug issue(s), each dispositioned"; fi
}

gate_confirm() {
  if [ "$CONFIRMED" = "$VERSION" ]; then set_gate confirm PASS "the maintainer confirmed $VERSION (the go / no-go is recorded on the pull request)"; else set_gate confirm PENDING "the maintainer confirms the version (--confirmed-version $VERSION), then records go / no-go on the pull request"; fi
}

gate_version; gate_checks; gate_legs; gate_validation; gate_warns; gate_smoke; gate_dependencies; gate_defects; gate_confirm

# ---- report -------------------------------------------------------------------------------------------------------------------------
fails=0; pends=0
echo "release-gate: $VERSION on ${CAND_SHA:0:12} ($REPO${PR:+, pull request #$PR})"
while IFS=$'\t' read -r id kind label row; do
  case "$id" in '' | '#'*) continue ;; esac
  s="${STATE[$id]:-PENDING}"; d="${DETAIL[$id]:-gate not evaluated}"
  printf '  [%-7s] %-12s (%s) %s\n' "$s" "$id" "$kind" "$d"
  [ "$s" = FAIL ] && fails=$((fails + 1))
  [ "$s" = PENDING ] && pends=$((pends + 1))
done < "$GATES"

{
  echo "## Test record"
  echo ""
  echo "**Release $VERSION**, candidate \`${CAND_SHA:0:12}\`, gate run $(date -u +%Y-%m-%dT%H:%MZ). Written by \`scripts/release-gate.sh\`; the decisions marked *person* are a person's."
  echo ""
  last="$(git -C "$ROOT" describe --tags --abbrev=0 2>/dev/null)"
  if [ -n "$last" ]; then
    echo "**Release test plan** (surfaces changed since \`$last\`): $(git -C "$ROOT" diff --name-only "$last"..HEAD 2>/dev/null | awk -F/ '{print $1}' | sort -u | tr '\n' ' ')"
  else
    echo "**Release test plan** (surfaces changed since the last tag): no tag found."
  fi
  echo ""
  echo "| Record | Result | Note |"
  echo "| --- | --- | --- |"
  while IFS=$'\t' read -r id kind label row; do
    case "$id" in '' | '#'*) continue ;; esac
    printf '| %s | %s | %s |\n' "$row" "${STATE[$id]:-PENDING}$([ "$kind" = person ] && echo ' (person)')" "${DETAIL[$id]//|/\\|}"
  done < "$GATES"
  echo ""
  echo "**Go / no-go:**"
} > "$RECORD"
echo "release-gate: record written to $RECORD"
if [ "$fails" -gt 0 ]; then echo "release-gate: NOT READY: $fails gate(s) failed"; exit 1; fi
if [ "$pends" -gt 0 ]; then echo "release-gate: NOT READY: $pends gate(s) pending"; exit 3; fi
echo "release-gate: every gate passed; the go / no-go is the maintainer's, on the pull request"
exit 0
