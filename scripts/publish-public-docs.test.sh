#!/usr/bin/env bash
# publish-public-docs.test.sh — tests for publish-public-docs.sh (DevAudit-Installer#1346), with a stub curl.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$SCRIPT_DIR/publish-public-docs.sh"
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
# curl stub: copies the --data-binary body to $BODY_COPY, logs headers and the URL, answers $FAKE_CODE with $FAKE_BODY.
cat > "$BIN/curl" <<'SH'
#!/usr/bin/env bash
out=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    -w | -m) shift 2 ;;
    -H) echo "H:$2" >> "$CURL_LOG"; shift 2 ;;
    --data-binary) cp "${2#@}" "$BODY_COPY"; shift 2 ;;
    -sS) shift ;;
    *) echo "URL:$1" >> "$CURL_LOG"; shift ;;
  esac
done
[ "${FAKE_CURL_FAIL:-}" = 1 ] && exit 28
printf '%s' "${FAKE_BODY:-}" > "$out"
printf '%s' "${FAKE_CODE:-200}"
SH
chmod +x "$BIN/curl"
export CURL_LOG="$WORK/curl.log" BODY_COPY="$WORK/body.json"

# repo <dir> <list lines...>: a repository with docs and a cli/package.json
repo() {
  local dir="$1"; shift
  rm -rf "$dir"; mkdir -p "$dir/docs" "$dir/cli"
  printf '{"name":"cli","version":"2.0.0-rc.1"}' > "$dir/cli/package.json"
  printf '# Onboarding\n\nA "quoted" line, a backslash \\ and unicode: caf\xc3\xa9.\n' > "$dir/docs/onboarding.md"
  printf 'Copyright (c) test\n' > "$dir/LICENSE"
  printf '%s\n' "$@" > "$dir/docs/public-docs.txt"
}

run() {
  : > "$CURL_LOG"; rm -f "$BODY_COPY"
  local envs=() out rc dir="$1"; shift
  while [ $# -gt 0 ]; do envs+=("$1"); shift; done
  out="$(env PATH="$BIN:$PATH" DEVAUDIT_PUBLISH_TOKEN=secret-token-123 "${envs[@]}" bash "$SCRIPT" "$dir" 2>&1)" && rc=0 || rc=$?
  printf '%s|%s' "$rc" "$out"
}

echo "success"
repo "$WORK/r1" docs/onboarding.md LICENSE
R="$(run "$WORK/r1" FAKE_CODE=200)"
check "200 exits 0" "0" "${R%%|*}"
contains "says what was published" "published 2 public document(s) for 2.0.0-rc.1 to https://devaudit.ai" "$R"
contains "posts to the docs route" "URL:https://devaudit.ai/api/docs/publish" "$(cat "$CURL_LOG")"
contains "sends the bearer token" "H:Authorization: Bearer secret-token-123" "$(cat "$CURL_LOG")"
contains "sends JSON" "H:Content-Type: application/json" "$(cat "$CURL_LOG")"
lacks "never prints the token" "secret-token-123" "$R"
check "the version is the CLI's" "2.0.0-rc.1" "$(jq -r .version "$BODY_COPY")"
check "every listed file is sent, and only those" "LICENSE,docs/onboarding.md" "$(jq -r '.files | keys | join(",")' "$BODY_COPY")"
check "file content is exact (quotes, backslash, unicode, newline)" "$(cat "$WORK/r1/docs/onboarding.md")" "$(jq -r '.files["docs/onboarding.md"]' "$BODY_COPY")"
check "a trailing newline is kept" "$(printf 'Copyright (c) test\n' | od -An -c | tr -d ' ')" "$(jq -j '.files["LICENSE"]' "$BODY_COPY" | od -An -c | tr -d ' ')"
R="$(run "$WORK/r1" FAKE_CODE=200 DEVAUDIT_PUBLISH_URL=https://portal.example/)"
contains "DEVAUDIT_PUBLISH_URL overrides the host" "URL:https://portal.example/api/docs/publish" "$(cat "$CURL_LOG")"
repo "$WORK/r2" docs/onboarding.md ""
printf 'docs/onboarding.md' > "$WORK/r2/docs/public-docs.txt"
R="$(run "$WORK/r2" FAKE_CODE=200)"
check "a list without a final newline still reads its last line" "0" "${R%%|*}"

echo "failures"
repo "$WORK/r3" docs/onboarding.md docs/missing.md
R="$(run "$WORK/r3" FAKE_CODE=200)"
check "a listed file that does not exist exits 1" "1" "${R%%|*}"
contains "it names the file" "docs/missing.md is listed in docs/public-docs.txt but does not exist" "$R"
check "and posts nothing" "" "$(cat "$CURL_LOG")"
repo "$WORK/r4"
R="$(run "$WORK/r4" FAKE_CODE=200)"
check "an empty list exits 1" "1" "${R%%|*}"
for c in 400 401 413 503; do
  R="$(run "$WORK/r1" FAKE_CODE=$c FAKE_BODY='{"error":"Not allowed: x"}')"
  check "HTTP $c exits 1" "1" "${R%%|*}"
  contains "HTTP $c prints the status and body" "(HTTP $c)" "$R"
  contains "HTTP $c shows the portal's answer" 'Not allowed: x' "$R"
done
R="$(run "$WORK/r1" FAKE_CURL_FAIL=1)"
check "an unreachable portal exits 1" "1" "${R%%|*}"
check "no token exits 2" "2" "$(env -u DEVAUDIT_PUBLISH_TOKEN PATH="$BIN:$PATH" bash "$SCRIPT" "$WORK/r1" >/dev/null 2>&1; echo $?)"
check "no list exits 1" "1" "$(rm -f "$WORK/r1/docs/public-docs.txt"; env PATH="$BIN:$PATH" DEVAUDIT_PUBLISH_TOKEN=x bash "$SCRIPT" "$WORK/r1" >/dev/null 2>&1; echo $?)"

echo "the real allowlist"
check "every path in docs/public-docs.txt exists in this repository" "" "$(cd "$SCRIPT_DIR/.." && while IFS= read -r p; do [ -z "$p" ] || [ -f "$p" ] || echo "$p"; done < docs/public-docs.txt)"

echo ""
echo "publish-public-docs.test.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
