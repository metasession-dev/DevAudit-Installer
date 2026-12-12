#!/usr/bin/env bash
# uat-smoke.test.sh — tests for uat-smoke.sh (DevAudit-Installer#1393), with stub curl, npm, npx and publish script.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$SCRIPT_DIR/uat-smoke.sh"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
PASS=0; FAIL=0
ok() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
no() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
check() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 (expected: $2, got: $3)"; fi; }
contains() { case "$3" in *"$2"*) ok "$1" ;; *) no "$1 (missing: $2 in: $3)" ;; esac; }

BIN="$WORK/bin"; mkdir -p "$BIN"
# curl stub: the answer for a path comes from $ANSWERS/<path with / as _>: first line the status, the rest the body.
cat > "$BIN/curl" <<'SH'
#!/usr/bin/env bash
out=""; url=""; auth=""
while [ $# -gt 0 ]; do case "$1" in -o) out="$2"; shift 2 ;; -H) auth="$2"; shift 2 ;; http*) url="$1"; shift ;; *) shift ;; esac; done
p="${url#*://}"; p="/${p#*/}"; key="$(printf '%s' "$p" | tr '/%@' '___')"
case "$auth" in *"Bearer free"*) key="${key}_free" ;; *"Bearer ok"*) key="${key}_ok" ;; esac
f="$ANSWERS/$key"
if [ -f "$f" ]; then head -1 "$f" | tr -d '\n'; [ -n "$out" ] && [ "$out" != /dev/null ] && tail -n +2 "$f" > "$out"; else printf 000; fi
exit 0
SH
printf '#!/usr/bin/env bash\necho "npm $*" >> "$LOG"\n' > "$BIN/npm"
printf '#!/usr/bin/env bash\nif [ "${FAKE_NPX_FAIL:-}" = 1 ]; then echo "E404" >&2; exit 1; fi\necho 2.0.1-rc.1\n' > "$BIN/npx"
chmod +x "$BIN"/*
ANSWERS="$WORK/answers"; mkdir -p "$ANSWERS"
answer() { printf '%s\n%s' "$2" "$3" > "$ANSWERS/$1"; }
answer _api_health 200 '{"status":"ok"}'
answer _api_entitlement 401 '{}'
answer _api_npm__metasession.co_2fdevaudit-cli 401 '{}'
answer _api_entitlement_ok 200 '{"entitled":true,"organisationSlug":"acme","planId":"team"}'
answer _api_entitlement_free 200 '{"entitled":false,"message":"Upgrade."}'
run() { env PATH="$BIN:$PATH" ANSWERS="$ANSWERS" LOG="$WORK/log" DEVAUDIT_UAT_URL=https://uat.example.test "$@" 2>&1; }

echo "uat-smoke.sh"
out="$(run DEVAUDIT_UAT_URL=https://devaudit.ai bash "$SCRIPT" check)"; contains "production host is refused" "refusing devaudit.ai" "$out"
out="$(run DEVAUDIT_UAT_URL=https://app.devaudit.ai bash "$SCRIPT" check)"; contains "a devaudit.ai subdomain is refused" "refusing app.devaudit.ai" "$out"
out="$(run bash "$SCRIPT" nothing)"; contains "unknown mode prints usage" "usage: uat-smoke.sh" "$out"

out="$(run DEVAUDIT_UAT_API_KEY=ok DEVAUDIT_UAT_FREE_KEY=free DEVAUDIT_UAT_READ_TOKEN=t bash "$SCRIPT" check 2.0.1-rc.1)"; rc=$?
contains "all checks pass" "all checks passed" "$out"
contains "the entitled project names its plan" "entitled, plan team" "$out"
contains "the Free organisation is not entitled" "not entitled: Upgrade." "$out"
contains "the rc installs from the registry" "devaudit --version: 2.0.1-rc.1" "$out"

out="$(run DEVAUDIT_UAT_API_KEY=ok bash "$SCRIPT" check)"; rc=$?
check "optional steps skipped still pass" 0 "$rc"; contains "the Free step is skipped, not passed" "SKIP: DEVAUDIT_UAT_FREE_KEY" "$out"

answer _api_entitlement_ok 200 '{"entitled":false,"message":"no"}'
out="$(run DEVAUDIT_UAT_API_KEY=ok bash "$SCRIPT" check)"; rc=$?
check "an entitled project that is not entitled fails" 1 "$rc"; contains "the failure names the answer" "entitled project: HTTP 200" "$out"
answer _api_entitlement_ok 200 '{"entitled":true,"organisationSlug":"acme","planId":"team"}'

answer _api_entitlement 200 '{"entitled":true}'
out="$(run DEVAUDIT_UAT_API_KEY=ok bash "$SCRIPT" check)"; rc=$?
check "an open entitlement route fails" 1 "$rc"; contains "it says the route answered without a token" "answered 200 without a token" "$out"
answer _api_entitlement 401 '{}'

out="$(run DEVAUDIT_UAT_API_KEY=ok DEVAUDIT_UAT_READ_TOKEN=t FAKE_NPX_FAIL=1 bash "$SCRIPT" check rc9)"; rc=$?
check "a failed install fails the smoke" 1 "$rc"

out="$(run bash "$SCRIPT" publish-rc)"; rc=$?; check "publish-rc needs the publish token" 2 "$rc"
# publish-rc on a small fixture tree, with a recording publish script
FIX="$WORK/repo"; mkdir -p "$FIX"
for d in plugin-sdk core cli plugins/devaudit-plugin-prisma plugins/devaudit-plugin-evidence-export sdlc; do mkdir -p "$FIX/$d"; echo "{\"name\":\"@metasession.co/devaudit-${d##*/}\",\"version\":\"2.0.0\",\"dependencies\":{\"@metasession.co/devaudit-core\":\"file:../core\",\"left-pad\":\"1.0.0\"}}" > "$FIX/$d/package.json"; done
# plugin-sdk and sdlc have no "dependencies" at all: the version rewrite must still work (the first live run caught this).
for d in plugin-sdk sdlc; do echo "{\"name\":\"@metasession.co/devaudit-$d\",\"version\":\"2.0.0\"}" > "$FIX/$d/package.json"; done
cat > "$WORK/pub.sh" <<'SH'
#!/usr/bin/env bash
echo "$DEVAUDIT_PUBLISH_URL $(jq -r .version "$1/package.json") core=$(jq -r '.dependencies["@metasession.co/devaudit-core"] // "-"' "$1/package.json") left-pad=$(jq -r '.dependencies["left-pad"] // "-"' "$1/package.json")" >> "$LOG"
SH
out="$(run UAT_SMOKE_ROOT="$FIX" UAT_SMOKE_PUBLISH_SCRIPT="$WORK/pub.sh" DEVAUDIT_PUBLISH_TOKEN=t bash "$SCRIPT" publish-rc)"; rc=$?
check "publish-rc succeeds" 0 "$rc"
RC="$(printf '%s' "$out" | tail -1)"
case "$RC" in 2.0.0-rc.*) ok "it prints an rc version of the base version" ;; *) no "rc version (got: $RC)" ;; esac
log="$(cat "$WORK/log")"
contains "every package is published to the UAT URL at the rc version" "https://uat.example.test $RC" "$log"
check "six packages are published" 6 "$(grep -c '^https://uat.example.test' "$WORK/log")"
check "all six are published at the rc version, none at the base version" 6 "$(grep -c "^https://uat.example.test $RC " "$WORK/log")"
contains "internal dependencies are pinned to the rc, not a file: path" "core=^$RC" "$log"
contains "other dependencies are untouched" "left-pad=1.0.0" "$log"
echo ""; echo "Results: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
