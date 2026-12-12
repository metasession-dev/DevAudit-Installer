#!/usr/bin/env bash
# release-watch.test.sh — tests for release-watch.sh (DevAudit-Installer#1399 R4), with a stub gh.
set -uo pipefail
SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/release-watch.sh"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
PASS=0; FAIL=0
ok() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
no() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
check() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 (expected: $2, got: $3)"; fi; }
contains() { case "$3" in *"$2"*) ok "$1" ;; *) no "$1 (missing: $2 in: $3)" ;; esac; }
lacks() { case "$3" in *"$2"*) no "$1 (found: $2)" ;; *) ok "$1" ;; esac; }

BIN="$WORK/bin"; mkdir -p "$BIN"
cat > "$BIN/gh" <<'SH'
#!/usr/bin/env bash
echo "gh $*" >> "$LOG"
case "$1 $2" in
  "release view") [ "${FAKE_NO_RELEASE:-}" = 1 ] && exit 1; echo "${FAKE_PUBLISHED:-2026-12-10T10:00:00Z}" ;;
  "search prs") [ "${FAKE_SEARCH_FAIL:-}" = 1 ] && exit 1; case "$*" in *acme/alpha*) echo "#7 OPEN chore: update devaudit to 9.9.9" ;; esac ;;
  "search issues") case "$*" in *acme/beta*) echo "#3 OPEN update broke doctor" ;; esac ;;
  "api repos/acme/installer/issues/5/comments") [ "${FAKE_HAS_COMMENT:-}" = 1 ] && echo 4242 ;;
  "api -X") echo patched ;;
  "issue comment") echo commented ;;
esac
exit 0
SH
chmod +x "$BIN"/*
printf '# consumers\nacme/alpha node\nbeta python\n' > "$WORK/list"
run() { env PATH="$BIN:$PATH" LOG="$WORK/log" RW_CONSUMERS_FILE="$WORK/list" RW_OWNER=acme RW_REPO=acme/installer "$@" 2>&1; }

echo "release-watch.sh"
out="$(run bash "$SCRIPT")"; rc=$?; check "no version is a usage error" 2 "$rc"
out="$(run RW_CONSUMERS_FILE=/nonexistent bash "$SCRIPT" 9.9.9)"; rc=$?; check "no consumer list is an error" 2 "$rc"
out="$(run FAKE_NO_RELEASE=1 bash "$SCRIPT" 9.9.9)"; rc=$?; check "an unpublished release is an error" 1 "$rc"

: > "$WORK/log"; out="$(run bash "$SCRIPT" 9.9.9)"; rc=$?
check "a watch run succeeds" 0 "$rc"
contains "counts consumers with a pull request" "1 of 2 consumers have a pull request" "$out"
contains "shows the first pull request" "#7 OPEN chore: update devaudit to 9.9.9" "$out"
contains "shows a raised issue" "#3 OPEN update broke doctor" "$out"
contains "a bare repo name gets the owner" "--repo acme/beta" "$(cat "$WORK/log")"
lacks "never names a consumer in the output" "alpha" "$out"
lacks "never writes without --issue" "issue comment" "$(cat "$WORK/log")"

: > "$WORK/log"; out="$(run bash "$SCRIPT" 9.9.9 --issue 5)"; rc=$?
contains "--issue posts one comment when there is none" "issue comment 5" "$(cat "$WORK/log")"
: > "$WORK/log"; out="$(run FAKE_HAS_COMMENT=1 bash "$SCRIPT" 9.9.9 --issue 5)"
contains "--issue updates its own earlier comment by id" "api -X PATCH repos/acme/installer/issues/comments/4242" "$(cat "$WORK/log")"
lacks "and does not post a second one" "issue comment" "$(cat "$WORK/log")"

out="$(run FAKE_PUBLISHED=2020-01-01T00:00:00Z bash "$SCRIPT" 9.9.9 --days 14)"
contains "an old release reports the window is over" "Watch window of 14 days is over" "$out"
out="$(run FAKE_SEARCH_FAIL=1 bash "$SCRIPT" 9.9.9)"; contains "an unreadable consumer is reported, not hidden" "could not read" "$out"

echo ""; echo "release-watch.test.sh: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
