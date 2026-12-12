#!/usr/bin/env bash
# post-release-verify.sh — verify a published release and write the post-release record (DevAudit-Installer#1399 R3).
#
# Usage: scripts/post-release-verify.sh <version> [--record <file>]     (version without the leading v)
#
# Checks (docs/QA/TEST_PLAN.md, post-release):
#   1. the six packages are at <version> on the registry, with a readable tarball
#   2. the GitHub release v<version> exists
#   3. a clean `npx @metasession.co/devaudit-cli@<version>` answers --version with <version>, and --help works
#   4. the portal's /docs pages carry the published documents (the first line of each is on the page, not just HTTP 200)
#   5. a throwaway repository: `devaudit install --dry-run` from the PUBLISHED package completes (needs a user token)
# Fails closed: any FAIL exits 1. A step whose input is missing is SKIP, listed in the record, and never counts as a pass.
#
# Environment:
#   DEVAUDIT_BASE_URL         portal, default https://devaudit.ai (a UAT URL works for a rehearsal)
#   DEVAUDIT_RELEASE_READ_KEY a registry read token (the release workflow's DEVAUDIT_RELEASE_READ_KEY); needed for 1, 3 and 5
#   DEVAUDIT_USER_TOKEN       a personal access token (mctok_...), step 5 only
#   PRV_REPO                  GitHub repository holding the release, default: the current repository
# Values are never printed.
set -uo pipefail

ROOT="${PRV_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
VERSION="${1:-}"; shift || true
RECORD=""
while [ $# -gt 0 ]; do case "$1" in --record) RECORD="${2:-}"; shift 2 ;; *) echo "post-release-verify: unknown argument $1" >&2; exit 2 ;; esac; done
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.]+)?$ ]] || { echo "usage: post-release-verify.sh <version> [--record <file>]" >&2; exit 2; }

BASE="${DEVAUDIT_BASE_URL:-https://devaudit.ai}"; BASE="${BASE%/}"
KEY="${DEVAUDIT_RELEASE_READ_KEY:-}"
REPO_ARG=(); [ -n "${PRV_REPO:-}" ] && REPO_ARG=(--repo "$PRV_REPO")
PACKAGES=(devaudit-plugin-sdk devaudit-core devaudit-cli devaudit-plugin-prisma devaudit-plugin-evidence-export devaudit-sdlc)

ROWS=""; FAILS=0; SKIPS=0
add() { ROWS+="| $1 | $2 | $3 |"$'\n'; }
pass() { echo "  PASS: $1"; add "$1" PASS "$2"; }
fail() { echo "  FAIL: $1 ($2)" >&2; add "$1" FAIL "$2"; FAILS=$((FAILS + 1)); }
skip() { echo "  SKIP: $1 ($2)"; add "$1" SKIP "$2"; SKIPS=$((SKIPS + 1)); }
norm() { tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9'; }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
NPMRC="$TMP/.npmrc"
printf '@metasession.co:registry=%s/api/npm/\n' "$BASE" > "$NPMRC"
[ -n "$KEY" ] && printf '//%s/api/npm/:_authToken=%s\n' "${BASE#*://}" "$KEY" >> "$NPMRC"

echo "== 1. Six packages at $VERSION on the registry"
if [ -z "$KEY" ]; then skip "packages on the registry" "DEVAUDIT_RELEASE_READ_KEY is not set"; else
  for p in "${PACKAGES[@]}"; do
    name="@metasession.co/$p"
    v="$(NPM_CONFIG_USERCONFIG="$NPMRC" npm view "$name@$VERSION" version --prefer-online --fetch-retries=0 2>/dev/null || true)"
    t="$(NPM_CONFIG_USERCONFIG="$NPMRC" npm view "$name@$VERSION" dist.tarball --prefer-online --fetch-retries=0 2>/dev/null || true)"
    if [ "$v" != "$VERSION" ] || [ -z "$t" ]; then fail "$name@$VERSION on the registry" "registry answered '${v:-nothing}'"; continue; fi
    code="$(curl -sS -m 30 -L -o /dev/null -I -w '%{http_code}' -H "Authorization: Bearer $KEY" "$t" 2>/dev/null || echo 000)"
    if [ "$code" = 200 ]; then pass "$name@$VERSION on the registry" "tarball readable"; else fail "$name@$VERSION on the registry" "tarball answered $code"; fi
  done
fi

echo "== 2. GitHub release v$VERSION"
if gh release view "v$VERSION" ${REPO_ARG[@]+"${REPO_ARG[@]}"} >/dev/null 2>&1; then pass "GitHub release v$VERSION" "exists"; else fail "GitHub release v$VERSION" "gh release view found none"; fi

echo "== 3. A clean npx install answers"
if [ -z "$KEY" ]; then skip "clean npx install" "DEVAUDIT_RELEASE_READ_KEY is not set"; else
  mkdir -p "$TMP/npx" && cd "$TMP/npx" || exit 2
  got="$(NPM_CONFIG_USERCONFIG="$NPMRC" npx --yes "@metasession.co/devaudit-cli@$VERSION" --version 2>&1)"; rc=$?
  last="$(printf '%s' "$got" | tail -1)"
  if [ "$rc" = 0 ] && [ "$last" = "$VERSION" ]; then pass "npx devaudit --version" "$last"; else fail "npx devaudit --version" "exit $rc, got '$(printf '%s' "$last" | head -c 120)'"; fi
  if NPM_CONFIG_USERCONFIG="$NPMRC" npx --yes "@metasession.co/devaudit-cli@$VERSION" --help >/dev/null 2>&1; then pass "npx devaudit --help" "exit 0"; else fail "npx devaudit --help" "non-zero exit"; fi
  cd "$ROOT" || exit 2
fi

echo "== 4. The portal's /docs carries the published documents"
LIST="$ROOT/docs/public-docs.txt"
if [ ! -f "$LIST" ]; then fail "published documents" "docs/public-docs.txt is missing"; else
  while IFS= read -r path || [ -n "$path" ]; do
    case "$path" in '' | '#'*) continue ;; esac
    f="$ROOT/$path"; [ -f "$f" ] || { fail "document $path" "listed but missing from the repository"; continue; }
    rel="${path#docs/}"
    body="$TMP/page.html"
    code="$(curl -sS -m 30 -L -o "$body" -w '%{http_code}' "$BASE/docs/$rel" 2>/dev/null || echo 000)"
    needle="$(grep -m1 -v '^[[:space:]]*$' "$f" | sed 's/^#* *//' | norm | head -c 30)"
    if [ "$code" != 200 ]; then fail "document $path on the portal" "HTTP $code"
    elif [ -n "$needle" ] && ! norm < "$body" | grep -qF "$needle"; then fail "document $path on the portal" "page does not carry the first line of the published file"
    else pass "document $path on the portal" "HTTP 200 and the first line is on the page"; fi
  done < "$LIST"
fi

echo "== 5. A dry-run install from the published package"
if [ -z "$KEY" ] || [ -z "${DEVAUDIT_USER_TOKEN:-}" ]; then skip "install from the published package" "DEVAUDIT_RELEASE_READ_KEY and DEVAUDIT_USER_TOKEN are both needed"; else
  r="$TMP/repo"; mkdir -p "$r" && git -C "$r" init -q && echo '{"name":"verify","version":"1.0.0","private":true}' > "$r/package.json" \
    && git -C "$r" remote add origin https://github.com/example-org/verify.git && git -C "$r" add -A && git -C "$r" -c user.email=prv@example.test -c user.name=prv commit -q -m init
  out="$(cd "$r" && HOME="$TMP/home" NPM_CONFIG_USERCONFIG="$NPMRC" npx --yes "@metasession.co/devaudit-cli@$VERSION" install "$r" --dry-run --yes --compliance none --base-url "$BASE" --token "$DEVAUDIT_USER_TOKEN" 2>&1)"; rc=$?
  if [ "$rc" = 0 ]; then pass "install --dry-run from the published package" "exit 0"; else fail "install --dry-run from the published package" "exit $rc: $(printf '%s' "$out" | tail -2 | tr '\n' ' ' | head -c 200)"; fi
fi

if [ "$FAILS" -eq 0 ]; then RESULT="PASS"; else RESULT="FAIL"; fi
REC="### Post-release record: v$VERSION

Portal: $BASE · Result: **$RESULT** ($FAILS failed, $SKIPS skipped) · $(date -u +%Y-%m-%dT%H:%MZ)

| Check | Result | Detail |
| ----- | ------ | ------ |
${ROWS}"
if [ -n "$RECORD" ]; then printf '%s\n' "$REC" > "$RECORD"; fi
echo "post-release-verify: $RESULT for v$VERSION ($FAILS failed, $SKIPS skipped)"
[ "$FAILS" -eq 0 ]
