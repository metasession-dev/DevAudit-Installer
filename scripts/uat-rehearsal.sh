#!/usr/bin/env bash
# uat-rehearsal.sh — rehearse a release against the portal's UAT deployment and write the readiness record
# (DevAudit-Installer#1399 R2).
#
# Usage: scripts/uat-rehearsal.sh [--rc <version>] [--record <file>]
#
#   1. publish an -rc of the packages to the UAT registry (scripts/uat-smoke.sh publish-rc), unless --rc names one
#   2. scripts/uat-smoke.sh check <rc>: health, refusals, entitled and Free answers, npx install of the rc
#   3. the seam, in a throwaway repository, from the rc:
#        a. a Free user's PAT is accepted and `devaudit install --dry-run` completes, writing no files
#        b. an entitled user's PAT is accepted and `devaudit install --dry-run` completes, writing no files
#      A dry run does not create a project, which is where the portal's plan limit stops a Free organisation (402), so the
#      Free outcome itself is asserted by the entitlement answer in step 2 (entitled:false), not here.
#   4. the readiness record: the rc, the portal commit from /api/health, the tool versions
# Fails closed: any FAIL exits 1. A step whose credential is missing is SKIP in the record and is never a pass.
# Never production: uat-smoke.sh refuses devaudit.ai hosts, and so does this script.
#
# Environment (usually from .env.uat.local, loaded by the caller):
#   DEVAUDIT_UAT_URL, DEVAUDIT_UAT_API_KEY, DEVAUDIT_UAT_FREE_KEY, DEVAUDIT_UAT_READ_TOKEN   as for uat-smoke.sh
#   DEVAUDIT_UAT_PUBLISH_TOKEN   step 1 only (a write credential for the UAT registry)
#   DEVAUDIT_UAT_FREE_TOKEN      a Free user's personal access token (mctok_...), step 3a
#   DEVAUDIT_UAT_USER_TOKEN      an entitled user's personal access token, step 3b
# Values are never printed.
set -uo pipefail

ROOT="${UAT_REHEARSAL_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
SMOKE="${UAT_REHEARSAL_SMOKE:-$ROOT/scripts/uat-smoke.sh}"
URL="${DEVAUDIT_UAT_URL:-https://devaudit-uat.ostendo.io}"; URL="${URL%/}"
HOST="${URL#*://}"; HOST="${HOST%%[/:]*}"; HOST="$(printf '%s' "$HOST" | tr '[:upper:]' '[:lower:]')"
case "$HOST" in devaudit.ai | *.devaudit.ai) echo "uat-rehearsal: refusing ${HOST}: this rehearsal runs against UAT only" >&2; exit 2 ;; esac

RC=""; RECORD=""
while [ $# -gt 0 ]; do
  case "$1" in
    --rc) RC="${2:-}"; shift 2 ;;
    --record) RECORD="${2:-}"; shift 2 ;;
    *) echo "usage: uat-rehearsal.sh [--rc <version>] [--record <file>]" >&2; exit 2 ;;
  esac
done

ROWS=""; FAILS=0; SKIPS=0
add() { ROWS+="| $1 | $2 | $3 |"$'\n'; }
pass() { echo "  PASS: $1"; add "$1" PASS "$2"; }
fail() { echo "  FAIL: $1 ($2)" >&2; add "$1" FAIL "$2"; FAILS=$((FAILS + 1)); }
skip() { echo "  SKIP: $1 ($2)"; add "$1" SKIP "$2"; SKIPS=$((SKIPS + 1)); }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
NPMRC="$TMP/.npmrc"

echo "== 1. Publish a release candidate to UAT"
if [ -n "$RC" ]; then skip "publish an rc" "using the existing rc $RC"
elif [ -z "${DEVAUDIT_UAT_PUBLISH_TOKEN:-}" ]; then fail "publish an rc" "DEVAUDIT_UAT_PUBLISH_TOKEN is not set and no --rc was given"
else
  out="$(DEVAUDIT_PUBLISH_TOKEN="$DEVAUDIT_UAT_PUBLISH_TOKEN" bash "$SMOKE" publish-rc 2>"$TMP/publish.err")"; rc=$?
  RC="$(printf '%s' "$out" | tail -1)"
  if [ "$rc" = 0 ] && [[ "$RC" =~ -rc\. ]]; then pass "publish an rc" "$RC"; else fail "publish an rc" "exit $rc: $(tail -2 "$TMP/publish.err" | tr '\n' ' ' | head -c 200)"; RC=""; fi
fi

echo "== 2. Smoke check of the rc"
if [ -z "$RC" ]; then fail "uat-smoke check" "no rc to check"; else
  out="$(bash "$SMOKE" check "$RC" 2>&1)"; rc=$?
  if [ "$rc" = 0 ]; then pass "uat-smoke check $RC" "all checks passed"; else fail "uat-smoke check $RC" "$(printf '%s' "$out" | grep -E 'FAIL' | head -3 | tr '\n' ' ' | head -c 300)"; fi
fi

# npx of the rc from the UAT registry, in a clean HOME.
cli() { # <dir> <args...>
  local d="$1"; shift
  # install ignores the DEVAUDIT_BASE_URL variable and defaults to production, so --base-url is always passed.
  (cd "$d" && HOME="$TMP/home" NPM_CONFIG_USERCONFIG="$NPMRC" npx --yes "@metasession.co/devaudit-cli@${RC}" "$@" 2>&1)
}
# A throwaway repository that install can detect: a stack file and a GitHub-shaped remote (nothing is contacted).
repo() {
  local r="$TMP/$1"; mkdir -p "$r"; git -C "$r" init -q
  echo '{"name":"rehearsal","version":"1.0.0","private":true}' > "$r/package.json"
  git -C "$r" remote add origin https://github.com/example-org/rehearsal.git
  git -C "$r" add -A; git -C "$r" -c user.email=rehearsal@example.test -c user.name=rehearsal commit -q -m init; echo "$r"
}

echo "== 3. The seam: install against UAT, in a throwaway repository"
if [ -z "$RC" ] || [ -z "${DEVAUDIT_UAT_READ_TOKEN:-}" ]; then
  skip "seam: install" "needs the rc and DEVAUDIT_UAT_READ_TOKEN"
else
  printf '@metasession.co:registry=%s/api/npm/\n//%s/api/npm/:_authToken=%s\n' "$URL" "${URL#*://}" "$DEVAUDIT_UAT_READ_TOKEN" > "$NPMRC"
  if [ -z "${DEVAUDIT_UAT_FREE_TOKEN:-}" ]; then skip "a Free user's dry-run install" "DEVAUDIT_UAT_FREE_TOKEN is not set"; else
    r="$(repo free)"
    out="$(cli "$r" install "$r" --dry-run --yes --compliance none --base-url "$URL" --token "$DEVAUDIT_UAT_FREE_TOKEN")"; rc=$?
    written="$(cd "$r" && git status --porcelain | wc -l | tr -d ' ')"
    if [ "$rc" = 0 ] && [ "$written" = 0 ]; then pass "a Free user's dry-run install" "PAT accepted, exit 0, no files written"
    else fail "a Free user's dry-run install" "exit $rc, $written file(s) written: $(printf '%s' "$out" | grep -v 'npm notice' | tail -2 | tr '\n' ' ' | head -c 200)"; fi
  fi
  if [ -z "${DEVAUDIT_UAT_USER_TOKEN:-}" ]; then skip "an entitled user's dry-run install" "DEVAUDIT_UAT_USER_TOKEN is not set"; else
    r="$(repo entitled)"
    out="$(cli "$r" install "$r" --dry-run --yes --compliance none --base-url "$URL" --token "$DEVAUDIT_UAT_USER_TOKEN")"; rc=$?
    written="$(cd "$r" && git status --porcelain | wc -l | tr -d ' ')"
    if [ "$rc" = 0 ] && [ "$written" = 0 ]; then pass "an entitled user's dry-run install" "PAT accepted, exit 0, no files written"
    else fail "an entitled user's dry-run install" "exit $rc, $written file(s) written: $(printf '%s' "$out" | grep -v 'npm notice' | tail -2 | tr '\n' ' ' | head -c 200)"; fi
  fi
fi
skip "push of one evidence file appears on a UAT release" "not automated yet: needs a UAT project and requirement fixture (DevAudit-Installer#1399 follow-up)"

echo "== 4. Readiness record"
body="$(curl -sS -m 20 "$URL/api/health" 2>/dev/null || true)"
PORTAL_COMMIT="$(printf '%s' "$body" | jq -r '.commit // empty' 2>/dev/null)"
if [ -n "$PORTAL_COMMIT" ]; then pass "portal commit under test" "$PORTAL_COMMIT"; else fail "portal commit under test" "/api/health did not report a commit"; fi

if [ "$FAILS" -eq 0 ]; then RESULT="PASS"; else RESULT="FAIL"; fi
REC="### Environment and data readiness: UAT rehearsal

Result: **$RESULT** ($FAILS failed, $SKIPS skipped) · $(date -u +%Y-%m-%dT%H:%MZ)

- Release candidate: ${RC:-none}
- Portal: $URL, commit ${PORTAL_COMMIT:-unknown}
- Tools: node $(node --version 2>/dev/null || echo ?), npm $(npm --version 2>/dev/null || echo ?), git $(git --version 2>/dev/null | awk '{print $3}')

| Step | Result | Detail |
| ---- | ------ | ------ |
${ROWS}"
[ -n "$RECORD" ] && printf '%s\n' "$REC" > "$RECORD"
echo "uat-rehearsal: $RESULT ($FAILS failed, $SKIPS skipped)"
[ "$FAILS" -eq 0 ]
