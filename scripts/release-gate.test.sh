#!/usr/bin/env bash
# release-gate.test.sh — tests for release-gate.sh and its gate list (DevAudit-Installer#1399, R1), with stub gh and npm.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$SCRIPT_DIR/release-gate.sh"
GATES="$SCRIPT_DIR/release-gates.tsv"
PLAN="$SCRIPT_DIR/../docs/QA/TEST_PLAN.md"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
PASS=0; FAIL=0
ok() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
no() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
check() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 (expected: $2, got: $3)"; fi; }
contains() { case "$3" in *"$2"*) ok "$1" ;; *) no "$1 (missing: $2 in: $3)" ;; esac; }
lacks() { case "$3" in *"$2"*) no "$1 (found: $2)" ;; *) ok "$1" ;; esac; }

BIN="$WORK/bin"; STUB="$WORK/stub"; mkdir -p "$BIN" "$STUB"
cat > "$BIN/gh" <<'SH'
#!/usr/bin/env bash
echo "gh $*" >> "$STUB/gh.log"
args="$*"
case "$1 $2" in
  "pr list") cat "$STUB/pr_list" 2>/dev/null ;;
  "pr view") cat "$STUB/head" 2>/dev/null ;;
  "pr checks") [ -f "$STUB/checks.json" ] && cat "$STUB/checks.json" || exit 1 ;;
  "issue list") [ -f "$STUB/issues" ] && cat "$STUB/issues" || { [ -f "$STUB/issues_fail" ] && exit 1; } ;;
  "workflow run") exit 0 ;;
  "api repos/org/repo/branches/main/protection") [ -f "$STUB/protection" ] && cat "$STUB/protection" || exit 1 ;;
  *)
    case "$args" in
      *dependabot/alerts*) [ -f "$STUB/alerts" ] && cat "$STUB/alerts" || exit 1 ;;
      *) exit 1 ;;
    esac ;;
esac
exit 0
SH
cat > "$BIN/npm" <<'SH'
#!/usr/bin/env bash
case "$1" in
  view) [ -f "$STUB/npm_view" ] && cat "$STUB/npm_view" || echo "npm error code E404"; exit 0 ;;
  audit) cat "$STUB/audit.json" 2>/dev/null || echo '{"metadata":{"vulnerabilities":{"high":0,"critical":0}}}'; exit 0 ;;
esac
exit 0
SH
chmod +x "$BIN"/*

SHA="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
REPO_DIR="$WORK/repo"; VAL="$WORK/val"; REH="$WORK/rehearsal.json"; DISP="$WORK/dispositions.md"; REC="$WORK/record.md"
PKGS="plugin-sdk core cli sdlc plugins/devaudit-plugin-prisma plugins/devaudit-plugin-evidence-export"

rehearsal() { # rc result fails skips: a record as scripts/uat-rehearsal.sh writes it
  printf '### Environment and data readiness: UAT rehearsal\n\nResult: **%s** (%s failed, %s skipped) · 2026-12-15T10:00Z\n\n- Release candidate: %s\n- Portal: https://uat.example.test, commit bbbbbbbbbbbbbbbb\n' "$2" "$3" "$4" "$1" > "$REH"
}

reset() {
  rm -rf "$REPO_DIR" "$VAL" "$STUB"; mkdir -p "$REPO_DIR" "$VAL" "$STUB"
  git -C "$REPO_DIR" init -q; git -C "$REPO_DIR" config user.email t@example.test; git -C "$REPO_DIR" config user.name t
  for d in $PKGS; do mkdir -p "$REPO_DIR/$d"; printf '{"name":"x","version":"2.1.0"}\n' > "$REPO_DIR/$d/package.json"; done
  printf '# Changelog\n\n## [Unreleased]\n\n## [2.1.0] — 2026-12-15\n\n- a change\n' > "$REPO_DIR/cli/CHANGELOG.md"
  git -C "$REPO_DIR" add -A; git -C "$REPO_DIR" commit -qm init
  printf '7\n' > "$STUB/pr_list"; printf '%s\n' "$SHA" > "$STUB/head"
  printf 'enforce-gitflow\nTest (linux / node 22)\nSemgrep\n' > "$STUB/protection"
  jq -n '[ "enforce-gitflow","Test (linux / node 22)","Semgrep","Package contents","No consumer names in tracked files","No links into the private portal repository","Test (macos-latest / node 22)","Test (windows-latest / node 22)","Template Lint" ] | map({name: ., state: "SUCCESS"})' > "$STUB/checks.json"
  printf '0\n' > "$STUB/alerts"
  printf 'npm error code E404\n' > "$STUB/npm_view"
  : > "$STUB/issues"
  printf 'target\tcheck\tresult\tdetail\ninstaller\tvitest\tPASS\tok\ninstaller\tpackage-contents\tPASS\tok\nfixture:node\tfirst-sync\tPASS\tok\nsecretconsumer\tworkflows-parse\tPASS\tok\nsecretconsumer\t2b:approval-gate\tPASS\tok\n' > "$VAL/results.tsv"
  rehearsal 2.1.0-rc.20261215100000 PASS 0 0
  : > "$DISP"
}
run() { env PATH="$BIN:$PATH" STUB="$STUB" bash "$SCRIPT" "$@" --root "$REPO_DIR" --repo org/repo --record "$REC" 2>&1; }
good() { run 2.1.0 --pr 7 --validation-dir "$VAL" --validated-sha "$SHA" --rehearsal-record "$REH" --dispositions "$DISP" --confirmed-version 2.1.0 "$@"; }
gate_line() { printf '%s\n' "$1" | grep -E "^  \[[A-Z ]+\] +$2 " | head -1; }

echo "release-gate.sh: the happy path"
reset
out="$(good)"; rc=$?
check "every gate passes: exit 0" "0" "$rc"
contains "it says what is left for the maintainer" "go / no-go is the maintainer's" "$out"
rec="$(cat "$REC")"
contains "the record has the table" "| Record | Result | Note |" "$rec"
contains "the record fills the validation row" "| Release validation (PASS / WARN / FAIL) | PASS |" "$rec"
contains "the record ends with the go / no-go for a person" "**Go / no-go:**" "$rec"
lacks "no consumer is named in the output" "secretconsumer" "$out"
lacks "no consumer is named in the record" "secretconsumer" "$rec"

echo "release-gate.sh: arguments"
reset; out="$(run)"; rc=$?; check "no version is a usage error" "2" "$rc"
out="$(run 2.1)"; rc=$?; check "a version that is not x.y.z is a usage error" "2" "$rc"
out="$(run 2.1.0 --nonsense)"; rc=$?; check "an unknown option is a usage error" "2" "$rc"

echo "release-gate.sh: version and changelog"
reset; printf '{"version":"2.0.0"}\n' > "$REPO_DIR/core/package.json"
out="$(good)"; rc=$?; check "a package at the wrong version: exit 1" "1" "$rc"; contains "it names the package" "core(2.0.0)" "$out"
reset; printf '# C\n\n## [Unreleased]\n\n## [2.1.0]\n' > "$REPO_DIR/cli/CHANGELOG.md"
out="$(good)"; rc=$?; check "an undated changelog heading fails" "1" "$rc"; contains "and says so" "no dated" "$out"
reset; printf '# C\n\n## [Unreleased]\n\n- not moved yet\n\n## [2.1.0] — 2026-12-15\n' > "$REPO_DIR/cli/CHANGELOG.md"
out="$(good)"; rc=$?; check "[Unreleased] that is not empty fails" "1" "$rc"; contains "and says so" "[Unreleased]" "$out"
reset; printf '2.1.0\n' > "$STUB/npm_view"
out="$(good)"; rc=$?; check "a version already on the registry fails" "1" "$rc"; contains "and says so" "already on the registry" "$out"
reset; printf 'npm error code E401\nUnable to authenticate\n' > "$STUB/npm_view"
out="$(good)"; rc=$?; check "a registry that cannot be read is pending, not a pass: exit 3" "3" "$rc"; contains "and says to sign in" "sign in" "$out"

echo "release-gate.sh: required checks"
reset; rm -f "$STUB/pr_list"
out="$(run 2.1.0 --validation-dir "$VAL" --validated-sha "$SHA")"; rc=$?; check "no release pull request fails" "1" "$rc"; contains "and says so" "no release pull request" "$out"
reset; jq 'map(select(.name!="Package contents"))' "$STUB/checks.json" > "$STUB/c" && mv "$STUB/c" "$STUB/checks.json"
out="$(good)"; rc=$?; check "a required check that has not reported is pending: exit 3" "3" "$rc"; contains "and is named" "Package contents (MISSING)" "$out"
reset; jq 'map(if .name=="Semgrep" then .state="FAILURE" else . end)' "$STUB/checks.json" > "$STUB/c" && mv "$STUB/c" "$STUB/checks.json"
out="$(good)"; rc=$?; check "a failing required check fails" "1" "$rc"; contains "and is named" "Semgrep (FAILURE)" "$out"
reset; jq 'map(if .name=="Template Lint" then .state="FAILURE" else . end)' "$STUB/checks.json" > "$STUB/c" && mv "$STUB/c" "$STUB/checks.json"
out="$(good)"; rc=$?; check "any other red check fails too" "1" "$rc"
reset; jq 'map(if .name=="Test (linux / node 22)" then .state="PENDING" else . end)' "$STUB/checks.json" > "$STUB/c" && mv "$STUB/c" "$STUB/checks.json"
out="$(good)"; rc=$?; check "a check still running is pending" "3" "$rc"
reset; rm -f "$STUB/protection"
out="$(good)"; rc=$?; check "branch protection that cannot be read falls back to the known list" "0" "$rc"

echo "release-gate.sh: macOS and Windows"
reset; jq 'map(select(.name|test("macos|windows")|not))' "$STUB/checks.json" > "$STUB/c" && mv "$STUB/c" "$STUB/checks.json"
out="$(good)"; rc=$?; check "legs that have not run are pending" "3" "$rc"; contains "and it says how to run them" "--dispatch-legs" "$out"
out="$(good --dispatch-legs)"; check "--dispatch-legs dispatches cli.yml for develop" "1" "$(grep -c 'workflow run cli.yml --repo org/repo --ref develop' "$STUB/gh.log")"
reset; jq 'map(if .name|test("windows") then .state="FAILURE" else . end)' "$STUB/checks.json" > "$STUB/c" && mv "$STUB/c" "$STUB/checks.json"
out="$(good)"; rc=$?; check "a red leg fails" "1" "$rc"; contains "and the rerun allowance is mentioned" "one rerun" "$out"

echo "release-gate.sh: release validation"
reset; out="$(good --validated-sha bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb)"; rc=$?; check "results for another commit fail" "1" "$rc"; contains "and say so" "run it again on the candidate" "$out"
reset; printf 'installer\tvitest\tFAIL\tbroken\ninstaller\t2b:x\tPASS\tok\nsecretconsumer\ty\tPASS\tok\n' > "$VAL/results.tsv"
out="$(good)"; rc=$?; check "a FAIL row fails" "1" "$rc"
reset; printf 'installer\tvitest\tPASS\tok\nfixture:node\tfirst-sync\tPASS\tok\n' > "$VAL/results.tsv"
out="$(good)"; rc=$?; check "no consumer or layer 2b rows fails" "1" "$rc"; contains "and says so" "no consumer rows" "$out"
reset; printf 'installer\tvitest\tPASS\tok\nsecretconsumer\tworkflows-parse\tPASS\tok\n' > "$VAL/results.tsv"
out="$(good)"; rc=$?; check "no layer 2b rows fails" "1" "$rc"; contains "and says so" "no layer 2b rows" "$out"
reset; out="$(run 2.1.0 --pr 7 --rehearsal-record "$REH" --dispositions "$DISP" --confirmed-version 2.1.0)"; rc=$?; check "validation not run is pending" "3" "$rc"
reset; out="$(run 2.1.0 --pr 7 --validation-dir "$VAL" --rehearsal-record "$REH" --dispositions "$DISP" --confirmed-version 2.1.0)"; rc=$?; check "results without the commit they validated are pending" "3" "$rc"
reset
cat > "$WORK/fake-validation.sh" <<'SH'
#!/usr/bin/env bash
printf 'target\tcheck\tresult\tdetail\ninstaller\tvitest\tPASS\tok\nsecretconsumer\tworkflows-parse\tPASS\tok\nsecretconsumer\t2b:gate\tPASS\tok\n' > "$WORK_DIR/results.tsv"
SH
git -C "$REPO_DIR" rev-parse HEAD > "$WORK/head-of-repo"
printf '%s\n' "$(cat "$WORK/head-of-repo")" > "$STUB/head"
out="$(env RG_VALIDATION_SCRIPT="$WORK/fake-validation.sh" PATH="$BIN:$PATH" STUB="$STUB" bash "$SCRIPT" 2.1.0 --pr 7 --run-validation --rehearsal-record "$REH" --dispositions "$DISP" --confirmed-version 2.1.0 --root "$REPO_DIR" --repo org/repo --record "$REC" 2>&1)"; rc=$?
check "--run-validation runs it and proves the commit it validated" "0" "$rc"

echo "release-gate.sh: WARNs are a person's"
reset; printf 'secretconsumer\t2b:approval-gate-kept\tWARN\tkept\n' >> "$VAL/results.tsv"
out="$(good)"; rc=$?; check "a WARN with no written disposition is pending: exit 3" "3" "$rc"; contains "and the check is named, not the consumer" "2b:approval-gate-kept" "$out"; lacks "the consumer is not named" "secretconsumer" "$out"
printf 'warn:2b:approval-gate-kept: the clone keeps its own older gate; the candidate passes\n' > "$DISP"
out="$(good)"; rc=$?; check "with a written disposition it passes" "0" "$rc"
printf 'warn:2b:approval-gate-kept:\n' > "$DISP"
out="$(good)"; rc=$?; check "a blank reason is not a disposition" "3" "$rc"

echo "release-gate.sh: the UAT rehearsal"
reset; out="$(run 2.1.0 --pr 7 --validation-dir "$VAL" --validated-sha "$SHA" --dispositions "$DISP" --confirmed-version 2.1.0)"; rc=$?; check "no rehearsal record is pending" "3" "$rc"
reset; rehearsal 2.1.0-rc.1 FAIL 1 0; out="$(good)"; rc=$?; check "a failed rehearsal fails" "1" "$rc"
reset; rehearsal 2.0.0-rc.1 PASS 0 0; out="$(good)"; rc=$?; check "a rehearsal of another version's candidate fails" "1" "$rc"

reset; rehearsal 2.1.0-rc.20261215100000 PASS 0 1; out="$(good)"; rc=$?; check "a rehearsal with a skipped step and no reason is pending" "3" "$rc"; contains "and says a skip is not a pass" "not a pass" "$out"
printf 'smoke:skipped: the evidence-push step is not automated yet (#1399)\n' > "$DISP"; out="$(good)"; rc=$?; check "with the reason written it passes" "0" "$rc"

echo "release-gate.sh: dependencies and defects"
reset; printf '{"metadata":{"vulnerabilities":{"high":1,"critical":0}}}\n' > "$STUB/audit.json"
out="$(good)"; rc=$?; check "a high advisory in a runtime dependency fails" "1" "$rc"
reset; printf '3\n' > "$STUB/alerts"; out="$(good)"; rc=$?; check "open Dependabot alerts with no classification are pending" "3" "$rc"
printf 'dependency:alerts: all three are dev-only tooling\n' > "$DISP"; out="$(good)"; rc=$?; check "classified, they pass" "0" "$rc"
reset; rm -f "$STUB/alerts"; out="$(good)"; rc=$?; check "alerts that cannot be read are pending" "3" "$rc"
reset; printf '1384\n1374\n' > "$STUB/issues"; out="$(good)"; rc=$?; check "open bugs with no disposition are pending" "3" "$rc"; contains "and are named" "#1384" "$out"
printf 'defect:#1384: seen on 2.0.0 in a consumer; not a regression of this release\ndefect:#1374: a validation WARN, not a product defect\n' > "$DISP"
out="$(good)"; rc=$?; check "dispositioned, they pass" "0" "$rc"
reset; printf 'defect:#13: x\n' > "$DISP"; printf '1384\n' > "$STUB/issues"; out="$(good)"; rc=$?; check "a disposition for #13 does not cover #1384" "3" "$rc"

echo "release-gate.sh: the maintainer"
reset; out="$(run 2.1.0 --pr 7 --validation-dir "$VAL" --validated-sha "$SHA" --rehearsal-record "$REH" --dispositions "$DISP")"; rc=$?; check "an unconfirmed version is pending" "3" "$rc"; contains "and says who decides" "maintainer confirms" "$out"

echo "release-gates.tsv and the test plan agree"
plan_labels="$(awk '/^## 4\./{f=1;next} /^## 5\./{f=0} f && /^\| / && !/^\| Gate/ && !/^\| ---/ {n=index($0,"|"); rest=substr($0,n+1); m=index(rest," | "); print substr(rest,2,m-2)}' "$PLAN" | sort)"
tsv_labels="$(awk -F'\t' '!/^#/ && NF>=4 {print $3}' "$GATES" | sort)"
check "every gate in the list is a row of the plan's table, and the reverse" "$tsv_labels" "$plan_labels"
check "every gate has a kind of auto or person" "0" "$(awk -F'\t' '!/^#/ && NF>=4 && $2!="auto" && $2!="person"' "$GATES" | wc -l | tr -d ' ')"
check "every gate id has a function in the script" "0" "$(awk -F'\t' '!/^#/ && NF>=4 {print $1}' "$GATES" | while read -r id; do case "$id" in checks | legs | validation | warns | smoke | dependencies | defects | version | confirm) ;; *) echo "$id" ;; esac; done | wc -l | tr -d ' ')"

echo ""
echo "Result: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
