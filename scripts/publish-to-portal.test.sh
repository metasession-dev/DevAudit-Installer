#!/usr/bin/env bash
# publish-to-portal.test.sh — tests for publish-to-portal.sh (DevAudit-Installer#1346), with stub npm and curl.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$SCRIPT_DIR/publish-to-portal.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
ok() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
no() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
check() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 (expected: $2, got: $3)"; fi; }
contains() { case "$3" in *"$2"*) ok "$1" ;; *) no "$1 (missing: $2 in: $3)" ;; esac; }
lacks() { case "$3" in *"$2"*) no "$1 (unexpected: $2)" ;; *) ok "$1" ;; esac; }

BIN="$WORK/bin"
mkdir -p "$BIN"
# npm stub: `npm pack --json --pack-destination <dir>` writes <dir>/example-1.0.0.tgz of $FAKE_SIZE bytes and prints the npm JSON.
cat > "$BIN/npm" <<'SH'
#!/usr/bin/env bash
[ "${FAKE_PACK_FAIL:-}" = 1 ] && { echo "npm ERR! pack failed" >&2; exit 1; }
dest=""
while [ $# -gt 0 ]; do case "$1" in --pack-destination) dest="$2"; shift 2 ;; *) shift ;; esac; done
[ "${FAKE_PACK_NOISE:-}" = 1 ] && printf '\n> example@1.0.0 prepack\n> npm run build\nCLI Building entry: src/index.ts\n'
head -c "${FAKE_SIZE:-1000}" /dev/zero > "$dest/example-1.0.0.tgz"
printf '[{"filename":"example-1.0.0.tgz"}]'
SH
# curl stub: logs the arguments, writes $FAKE_BODY to the -o file, prints $FAKE_CODE.
cat > "$BIN/curl" <<'SH'
#!/usr/bin/env bash
out=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    -w | -m) shift 2 ;;
    -H) echo "H:$2" >> "$CURL_LOG"; shift 2 ;;
    -F) echo "F:$2" >> "$CURL_LOG"; shift 2 ;;
    -sS) shift ;;
    *) echo "URL:$1" >> "$CURL_LOG"; shift ;;
  esac
done
[ "${FAKE_CURL_FAIL:-}" = 1 ] && { echo "curl: (28) timed out" >&2; exit 28; }
printf '%s' "${FAKE_BODY:-}" > "$out"
printf '%s' "${FAKE_CODE:-201}"
SH
chmod +x "$BIN/npm" "$BIN/curl"
export CURL_LOG="$WORK/curl.log"

PKG="$WORK/pkg"
mkdir -p "$PKG"
printf '{"name":"@example/pkg","version":"1.0.0"}' > "$PKG/package.json"

# run <env...> -- <args...>: prints "<exit>|<combined output>"
run() {
  : > "$CURL_LOG"
  local envs=() out rc
  while [ $# -gt 0 ] && [ "$1" != "--" ]; do envs+=("$1"); shift; done
  [ "${1:-}" = "--" ] && shift
  out="$(env PATH="$BIN:$PATH" DEVAUDIT_PUBLISH_TOKEN=secret-token-123 "${envs[@]}" bash "$SCRIPT" "$@" 2>&1)" && rc=0 || rc=$?
  printf '%s|%s' "$rc" "$out"
}

echo "success"
R="$(run FAKE_CODE=201 -- "$PKG")"
check "201 exits 0" "0" "${R%%|*}"
contains "says what was published" "published @example/pkg@1.0.0 (1000 bytes) to https://devaudit.ai" "$R"
LOG="$(cat "$CURL_LOG")"
contains "posts to the publish route" "URL:https://devaudit.ai/api/packages/publish" "$LOG"
contains "sends the bearer token" "H:Authorization: Bearer secret-token-123" "$LOG"
contains "sends the manifest as a text field (the < form), not a file upload" "F:manifest=<${PKG}/package.json" "$LOG"
contains "sends the tarball as a file" "F:tarball=@" "$LOG"
lacks "never prints the token" "secret-token-123" "$R"
R="$(run FAKE_CODE=200 -- "$PKG")"
check "200 exits 0" "0" "${R%%|*}"
R="$(run FAKE_CODE=201 DEVAUDIT_PUBLISH_URL=https://portal.example/ -- "$PKG")"
contains "DEVAUDIT_PUBLISH_URL overrides the host, without a double slash" "URL:https://portal.example/api/packages/publish" "$(cat "$CURL_LOG")"

echo "a prepack hook that prints to stdout (#1380)"
R="$(run FAKE_PACK_NOISE=1 FAKE_CODE=201 -- "$PKG")"
check "noise before npm's output does not stop the publish" "0" "${R%%|*}"
contains "it still publishes the tarball" "published @example/pkg@1.0.0 (1000 bytes) to https://devaudit.ai" "$R"
contains "and posts the tarball" "F:tarball=@" "$(cat "$CURL_LOG")"

echo "already published"
R="$(run FAKE_CODE=409 FAKE_BODY='{"error":"That version is already published"}' -- "$PKG")"
check "409 exits 0" "0" "${R%%|*}"
contains "409 says it was already published" "@example/pkg@1.0.0 is already published; continuing." "$R"

echo "failures"
for c in 400 401 413 500 503; do
  R="$(run FAKE_CODE=$c FAKE_BODY='{"error":"portal said no"}' -- "$PKG")"
  check "HTTP $c exits 1" "1" "${R%%|*}"
  contains "HTTP $c prints the status and the portal's body" "(HTTP $c)" "$R"
  contains "HTTP $c prints the body" '{"error":"portal said no"}' "$R"
done
R="$(run FAKE_CURL_FAIL=1 -- "$PKG")"
check "an unreachable portal exits 1" "1" "${R%%|*}"
contains "an unreachable portal is HTTP 000" "(HTTP 000)" "$R"

echo "the tarball limit"
R="$(run FAKE_SIZE=$((9 * 1024 * 1024 + 1)) -- "$PKG")"
check "a tarball over 9 MB exits 1" "1" "${R%%|*}"
contains "it says why" "rejects a tarball over 9437184 bytes (9 MB)" "$R"
check "and calls the portal not at all" "" "$(cat "$CURL_LOG")"
R="$(run FAKE_SIZE=$((9 * 1024 * 1024)) FAKE_CODE=201 -- "$PKG")"
check "exactly 9 MB is allowed" "0" "${R%%|*}"

echo "usage errors"
R="$(run FAKE_PACK_FAIL=1 -- "$PKG")"
check "a failing npm pack exits 1" "1" "${R%%|*}"
contains "and says so" "npm pack failed" "$R"
check "no token exits 2" "2" "$(env -u DEVAUDIT_PUBLISH_TOKEN PATH="$BIN:$PATH" bash "$SCRIPT" "$PKG" >/dev/null 2>&1; echo $?)"
check "no directory exits 2" "2" "$(env PATH="$BIN:$PATH" DEVAUDIT_PUBLISH_TOKEN=x bash "$SCRIPT" >/dev/null 2>&1; echo $?)"
check "a directory without package.json exits 2" "2" "$(env PATH="$BIN:$PATH" DEVAUDIT_PUBLISH_TOKEN=x bash "$SCRIPT" "$WORK" >/dev/null 2>&1; echo $?)"

echo ""
echo "publish-to-portal.test.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
