#!/usr/bin/env bash
# uat-rehearsal.test.sh — tests for uat-rehearsal.sh (DevAudit-Installer#1399 R2), with a stub smoke script, npx and curl.
set -uo pipefail
SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/uat-rehearsal.sh"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
PASS=0; FAIL=0
ok() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
no() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
check() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 (expected: $2, got: $3)"; fi; }
contains() { case "$3" in *"$2"*) ok "$1" ;; *) no "$1 (missing: $2 in: $3)" ;; esac; }

BIN="$WORK/bin"; mkdir -p "$BIN"
cat > "$WORK/smoke.sh" <<'SH'
#!/usr/bin/env bash
case "$1" in
  publish-rc) [ "${FAKE_PUBLISH_FAIL:-}" = 1 ] && { echo "publish broke" >&2; exit 1; }; echo "9.9.9-rc.1" ;;
  check) [ "${FAKE_CHECK_FAIL:-}" = 1 ] && { echo "  FAIL: the rc does not install" >&2; exit 1; }; echo ok ;;
esac
SH
# npx stub: the Free user's install stops (exit 1, no files); the entitled user's succeeds. The token is in the args.
cat > "$BIN/npx" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *mctok_free*) case "$*" in *--base-url\ https://uat.example.test*) ;; *) echo "no --base-url: would reach production" >&2; exit 1 ;; esac
                [ "${FAKE_FREE_WRITES:-}" = 1 ] && touch sdlc-config.json; [ "${FAKE_FREE_FAIL:-}" = 1 ] && exit 1; echo "dry run ok" ;;
  *mctok_paid*) case "$*" in *--base-url\ https://uat.example.test*) ;; *) exit 1 ;; esac
                [ "${FAKE_PAID_FAIL:-}" = 1 ] && exit 1; echo "dry run ok" ;;
esac
SH
printf '#!/usr/bin/env bash\nprintf %%s '"'"'{"status":"ok","commit":"abc123"}'"'"'\n' > "$BIN/curl"
chmod +x "$WORK/smoke.sh" "$BIN"/*
run() { env PATH="$BIN:$PATH" UAT_REHEARSAL_SMOKE="$WORK/smoke.sh" DEVAUDIT_UAT_URL=https://uat.example.test "$@" 2>&1; }
ALL="DEVAUDIT_UAT_PUBLISH_TOKEN=p DEVAUDIT_UAT_READ_TOKEN=r DEVAUDIT_UAT_FREE_TOKEN=mctok_free DEVAUDIT_UAT_USER_TOKEN=mctok_paid"

echo "uat-rehearsal.sh"
out="$(run DEVAUDIT_UAT_URL=https://devaudit.ai bash "$SCRIPT")"; rc=$?; check "production is refused" 2 "$rc"; contains "says so" "refusing devaudit.ai" "$out"
out="$(run bash "$SCRIPT" --bogus)"; rc=$?; check "an unknown flag is a usage error" 2 "$rc"

out="$(run $ALL bash "$SCRIPT" --record "$WORK/rec.md")"; rc=$?
check "a good rehearsal passes" 0 "$rc"; contains "reports PASS" "uat-rehearsal: PASS" "$out"
rec="$(cat "$WORK/rec.md")"
contains "the record names the rc" "Release candidate: 9.9.9-rc.1" "$rec"
contains "the record names the portal commit" "commit abc123" "$rec"
contains "the Free dry-run install is recorded" "a Free user's dry-run install | PASS" "$rec"
contains "the evidence push is listed as not automated" "not automated yet" "$rec"

out="$(run $ALL FAKE_PUBLISH_FAIL=1 bash "$SCRIPT")"; rc=$?; check "a failed publish fails" 1 "$rc"
out="$(run DEVAUDIT_UAT_READ_TOKEN=r bash "$SCRIPT")"; rc=$?; check "no publish token and no --rc fails" 1 "$rc"; contains "says why" "DEVAUDIT_UAT_PUBLISH_TOKEN is not set" "$out"
out="$(run $ALL FAKE_CHECK_FAIL=1 bash "$SCRIPT")"; rc=$?; check "a failed smoke check fails" 1 "$rc"
out="$(run $ALL FAKE_FREE_FAIL=1 bash "$SCRIPT")"; rc=$?; check "a Free user whose dry-run install fails fails" 1 "$rc"
out="$(run $ALL FAKE_FREE_WRITES=1 bash "$SCRIPT")"; rc=$?; check "a dry-run install that writes files fails" 1 "$rc"
out="$(run $ALL FAKE_PAID_FAIL=1 bash "$SCRIPT")"; rc=$?; check "an entitled install that fails fails" 1 "$rc"

out="$(run DEVAUDIT_UAT_READ_TOKEN=r bash "$SCRIPT" --rc 9.9.9-rc.2)"; rc=$?
check "an existing --rc skips the publish and the missing tokens are SKIP" 0 "$rc"
contains "the Free skip is listed" "SKIP: a Free user's dry-run install" "$out"

echo ""; echo "uat-rehearsal.test.sh: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
