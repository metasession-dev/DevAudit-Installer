#!/usr/bin/env bash
# uat-smoke.sh — release-candidate smoke against the portal's UAT deployment (DevAudit-Installer#1393).
#
# Usage:
#   scripts/uat-smoke.sh publish-rc     publish an -rc of the five packages to the UAT registry, print the rc version
#   scripts/uat-smoke.sh check [rc]     run the smoke checks against UAT (rc = the version to install; default: latest)
#
# Never production: a URL whose host is devaudit.ai or a subdomain is refused.
#
# Environment:
#   DEVAUDIT_UAT_URL          default https://devaudit-uat.ostendo.io
#   DEVAUDIT_PUBLISH_TOKEN    publish-rc only: the UAT publish token
#   DEVAUDIT_UAT_API_KEY      check: an API key of an entitled UAT project
#   DEVAUDIT_UAT_FREE_KEY     check, optional: an API key of a Free organisation's project; must answer entitled:false
#   DEVAUDIT_UAT_READ_TOKEN   check, optional: a token that reads the UAT registry; installs the rc with npx
#
# CI against UAT cannot fail on subscription (check-entitlement.sh skips hosts that are not devaudit.ai), so the
# subscription outcome is asserted from the answer of GET /api/entitlement, which is what the script reads.
set -uo pipefail

ROOT="${UAT_SMOKE_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
PUBLISH="${UAT_SMOKE_PUBLISH_SCRIPT:-$ROOT/scripts/publish-to-portal.sh}"
URL="${DEVAUDIT_UAT_URL:-https://devaudit-uat.ostendo.io}"
URL="${URL%/}"
HOST="${URL#*://}"; HOST="${HOST%%[/:]*}"; HOST="$(printf '%s' "$HOST" | tr '[:upper:]' '[:lower:]')"
case "$HOST" in
  devaudit.ai | *.devaudit.ai) echo "uat-smoke: refusing ${HOST}: this smoke runs against UAT only" >&2; exit 2 ;;
esac

FAILS=0
step() { echo "== $1"; }
pass() { echo "  PASS: $1"; }
fail() { echo "  FAIL: $1" >&2; FAILS=$((FAILS + 1)); }
code_of() { curl -sS -m 20 -o "${2:-/dev/null}" -w '%{http_code}' ${3:+-H "Authorization: Bearer $3"} "$URL$1" 2>/dev/null || echo 000; }

publish_rc() {
  [ -n "${DEVAUDIT_PUBLISH_TOKEN:-}" ] || { echo "uat-smoke: DEVAUDIT_PUBLISH_TOKEN is not set" >&2; exit 2; }
  local base rc
  base="$(jq -r .version "$ROOT/cli/package.json")"; base="${base%%-*}"
  rc="${base}-rc.$(date -u +%Y%m%d%H%M%S)"
  work="$(mktemp -d)"; trap 'rm -rf "${work:-}"' EXIT
  # core copies ../contracts/*.schema.json into its dist and cli bundles ../contracts/frameworks, so the copy carries contracts/ too.
  mkdir -p "$work/contracts" && cp -R "$ROOT/contracts/." "$work/contracts/"
  for d in plugin-sdk core cli plugins/devaudit-plugin-prisma plugins/devaudit-plugin-evidence-export sdlc; do
    mkdir -p "$work/$d"
    (cd "$ROOT/$d" && tar --exclude=node_modules --exclude=dist -cf - .) | (cd "$work/$d" && tar -xf -)
  done
  # The published tarballs depend on the rc, not a file: path (release.yml does the same with the release version).
  for d in $(cd "$work" && ls -d plugin-sdk core cli plugins/* sdlc); do
    jq --arg v "$rc" '.version = $v
      | if .dependencies then .dependencies |= with_entries(if (.key|startswith("@metasession.co/devaudit-")) then .value = "^" + $v else . end) else . end' \
      "$work/$d/package.json" > "$work/$d/package.json.tmp" && mv "$work/$d/package.json.tmp" "$work/$d/package.json" \
      || { echo "uat-smoke: could not set the rc version in $d/package.json" >&2; exit 1; }
  done
  for d in plugin-sdk core cli plugins/devaudit-plugin-prisma plugins/devaudit-plugin-evidence-export sdlc; do
    echo "publishing $d@$rc to $URL" >&2
    (cd "$work/$d" && { [ "$d" = sdlc ] || { npm install --legacy-peer-deps && npm run build; } >&2; }) || { echo "uat-smoke: build of $d failed" >&2; exit 1; }
    DEVAUDIT_PUBLISH_URL="$URL" bash "$PUBLISH" "$work/$d" >&2 || { echo "uat-smoke: publish of $d failed" >&2; exit 1; }
  done
  echo "$rc"
}

check() {
  local rc="${1:-latest}"; body="$(mktemp)"; trap 'rm -f "${body:-}"' EXIT
  step "UAT is up"
  [ "$(code_of /api/health "$body")" = 200 ] && pass "/api/health answers 200" || fail "/api/health did not answer 200"

  step "Unauthenticated calls are refused"
  for p in /api/entitlement /api/npm/@metasession.co%2fdevaudit-cli; do
    c="$(code_of "$p")"; case "$c" in 401 | 403) pass "$p refused ($c)" ;; *) fail "$p answered $c without a token (expected 401 or 403)" ;; esac
  done

  step "An entitled project is entitled"
  if [ -z "${DEVAUDIT_UAT_API_KEY:-}" ]; then fail "DEVAUDIT_UAT_API_KEY is not set"; else
    c="$(code_of /api/entitlement "$body" "$DEVAUDIT_UAT_API_KEY")"
    if [ "$c" = 200 ] && [ "$(jq -r '.entitled' "$body" 2>/dev/null)" = true ] && [ -n "$(jq -r '.planId // empty' "$body")" ]; then pass "entitled, plan $(jq -r .planId "$body")"; else fail "entitled project: HTTP $c, $(head -c 200 "$body")"; fi
  fi

  step "A Free organisation is not entitled"
  if [ -z "${DEVAUDIT_UAT_FREE_KEY:-}" ]; then echo "  SKIP: DEVAUDIT_UAT_FREE_KEY is not set"; else
    c="$(code_of /api/entitlement "$body" "$DEVAUDIT_UAT_FREE_KEY")"
    if [ "$c" = 200 ] && [ "$(jq -r '.entitled' "$body" 2>/dev/null)" = false ]; then pass "not entitled: $(jq -r '.message // "no message"' "$body")"; else fail "Free organisation: HTTP $c, $(head -c 200 "$body")"; fi
  fi

  step "The release candidate installs from the UAT registry"
  if [ -z "${DEVAUDIT_UAT_READ_TOKEN:-}" ]; then echo "  SKIP: DEVAUDIT_UAT_READ_TOKEN is not set"; else
    tmp="$(mktemp -d)"; npmrc="$tmp/.npmrc"
    printf '@metasession.co:registry=%s/api/npm/\n//%s/api/npm/:_authToken=%s\n' "$URL" "${URL#*://}" "$DEVAUDIT_UAT_READ_TOKEN" > "$npmrc"
    v="$(cd "$tmp" && NPM_CONFIG_USERCONFIG="$npmrc" npx --yes "@metasession.co/devaudit-cli@${rc}" --version 2>&1)" \
      && pass "devaudit --version: $v" || fail "npx install of the cli at ${rc} failed: $(printf '%s' "$v" | tail -3)"
    rm -rf "$tmp"
  fi
  [ "$FAILS" -eq 0 ] || { echo "uat-smoke: $FAILS check(s) failed" >&2; exit 1; }
  echo "uat-smoke: all checks passed against $URL"
}

case "${1:-}" in
  publish-rc) publish_rc ;;
  check) shift; check "${1:-latest}" ;;
  *) echo "usage: uat-smoke.sh publish-rc | check [rc-version]" >&2; exit 2 ;;
esac
