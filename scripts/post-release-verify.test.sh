#!/usr/bin/env bash
# post-release-verify.test.sh — tests for post-release-verify.sh (DevAudit-Installer#1399 R3), with stub npm, npx, curl and gh.
set -uo pipefail
SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/post-release-verify.sh"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
PASS=0; FAIL=0
ok() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
no() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
check() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 (expected: $2, got: $3)"; fi; }
contains() { case "$3" in *"$2"*) ok "$1" ;; *) no "$1 (missing: $2 in: $3)" ;; esac; }

BIN="$WORK/bin"; mkdir -p "$BIN" "$WORK/root/docs"
printf 'docs/what-you-get.md\nLICENSE\n' > "$WORK/root/docs/public-docs.txt"
printf '# What you get with DevAudit\n\nbody\n' > "$WORK/root/docs/what-you-get.md"
printf 'Apache License\nVersion 2.0\n' > "$WORK/root/LICENSE"
cat > "$BIN/npm" <<'SH'
#!/usr/bin/env bash
spec="$2"; field="$3"
[ -n "${FAKE_NPM_MISSING:-}" ] && case "$spec" in "$FAKE_NPM_MISSING"@*) exit 1 ;; esac
case "$field" in version) echo "${spec##*@}" ;; dist.tarball) echo "https://reg.example.test/tarball/${spec%@*}.tgz" ;; esac
SH
cat > "$BIN/npx" <<'SH'
#!/usr/bin/env bash
case " $* " in
  *" --version "*) echo "${FAKE_NPX_VERSION:-9.9.9}" ;;
  *" --help "*) exit "${FAKE_HELP_EXIT:-0}" ;;
  *" install "*) case "$*" in *"--base-url https://portal.example.test"*) ;; *) echo "no --base-url: would reach production" >&2; exit 1 ;; esac
                 [ "${FAKE_INSTALL_FAIL:-}" = 1 ] && { echo "install broke" >&2; exit 1; }; echo done ;;
esac
SH
cat > "$BIN/curl" <<'SH'
#!/usr/bin/env bash
out=""; url=""
while [ $# -gt 0 ]; do case "$1" in -o) out="$2"; shift 2 ;; http*) url="$1"; shift ;; *) shift ;; esac; done
case "$url" in
  */docs/what-you-get.md) [ "${FAKE_DOCS_STALE:-}" = 1 ] && body='<h1>Something else</h1>' || body='<h1>What you get with DevAudit</h1>'; code=200 ;;
  */docs/LICENSE) body='Apache License Version 2.0'; code=200 ;;
  */tarball/*) body=''; code="${FAKE_TARBALL_CODE:-200}" ;;
  *) body=''; code=404 ;;
esac
[ -n "$out" ] && [ "$out" != /dev/null ] && printf '%s' "$body" > "$out"
printf '%s' "$code"
SH
cat > "$BIN/gh" <<'SH'
#!/usr/bin/env bash
[ "${FAKE_GH_FAIL:-}" = 1 ] && exit 1
exit 0
SH
chmod +x "$BIN"/*
run() { env PATH="$BIN:$PATH" PRV_ROOT="$WORK/root" DEVAUDIT_BASE_URL=https://portal.example.test "$@" 2>&1; }

echo "post-release-verify.sh"
out="$(run bash "$SCRIPT")"; rc=$?; check "no version is a usage error" 2 "$rc"
out="$(run bash "$SCRIPT" v1.2)"; rc=$?; check "a malformed version is a usage error" 2 "$rc"

out="$(run DEVAUDIT_RELEASE_READ_KEY=k DEVAUDIT_USER_TOKEN=mctok_x FAKE_NPX_VERSION=9.9.9 bash "$SCRIPT" 9.9.9 --record "$WORK/rec.md")"; rc=$?
check "a good release passes" 0 "$rc"
contains "reports PASS" "PASS for v9.9.9" "$out"
contains "the record is written" "Post-release record: v9.9.9" "$(cat "$WORK/rec.md")"
contains "the six packages are checked" "@metasession.co/devaudit-sdlc@9.9.9 on the registry" "$out"
contains "the docs are compared with the published files" "document docs/what-you-get.md on the portal" "$out"
case "$(cat "$WORK/rec.md")" in *k*mctok*) no "no token in the record" ;; *) ok "no token in the record" ;; esac

out="$(run DEVAUDIT_RELEASE_READ_KEY=k FAKE_NPM_MISSING=@metasession.co/devaudit-core bash "$SCRIPT" 9.9.9)"; rc=$?
check "a package missing from the registry fails" 1 "$rc"; contains "names the package" "devaudit-core@9.9.9 on the registry" "$out"

out="$(run DEVAUDIT_RELEASE_READ_KEY=k FAKE_TARBALL_CODE=404 bash "$SCRIPT" 9.9.9)"; rc=$?
check "an unreadable tarball fails" 1 "$rc"; contains "says why" "tarball answered 404" "$out"

out="$(run DEVAUDIT_RELEASE_READ_KEY=k FAKE_GH_FAIL=1 bash "$SCRIPT" 9.9.9)"; rc=$?
check "a missing GitHub release fails" 1 "$rc"

out="$(run DEVAUDIT_RELEASE_READ_KEY=k FAKE_NPX_VERSION=1.0.0 bash "$SCRIPT" 9.9.9)"; rc=$?
check "npx answering another version fails" 1 "$rc"; contains "says which" "got '1.0.0'" "$out"

out="$(run DEVAUDIT_RELEASE_READ_KEY=k FAKE_HELP_EXIT=1 bash "$SCRIPT" 9.9.9)"; rc=$?
check "a failing --help fails" 1 "$rc"

out="$(run DEVAUDIT_RELEASE_READ_KEY=k FAKE_DOCS_STALE=1 bash "$SCRIPT" 9.9.9)"; rc=$?
check "a portal page that is not the published file fails (HTTP 200 is not enough)" 1 "$rc"; contains "says why" "does not carry the first line" "$out"

out="$(run DEVAUDIT_RELEASE_READ_KEY=k DEVAUDIT_USER_TOKEN=mctok_x FAKE_INSTALL_FAIL=1 bash "$SCRIPT" 9.9.9)"; rc=$?
check "a failing install from the published package fails" 1 "$rc"

out="$(run bash "$SCRIPT" 9.9.9)"; rc=$?
check "with no read key the registry steps are skipped, not passed" 0 "$rc"; contains "the skip is listed" "SKIP: packages on the registry" "$out"

echo ""; echo "post-release-verify.test.sh: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
