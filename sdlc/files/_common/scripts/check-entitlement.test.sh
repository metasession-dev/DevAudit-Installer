#!/usr/bin/env bash
# check-entitlement.test.sh — tests for check-entitlement.sh (DevAudit-Installer#1346 D2), with a stubbed curl.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PASS=0
FAIL=0
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

check() {
  local name="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    echo "  ✓ $name"
    PASS=$((PASS + 1))
  else
    echo "  ✗ $name"
    echo "    Expected: $expected"
    echo "    Actual:   $actual"
    FAIL=$((FAIL + 1))
  fi
}

# Stub curl: writes $FAKE_BODY to the -o file, prints $FAKE_CODE, records the URL and Authorization header in $WORK/curl.log.
BIN="$WORK/bin"
mkdir -p "$BIN"
cat > "$BIN/curl" <<'SH'
#!/usr/bin/env bash
out=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    -H) echo "header: $2" >> "$WORK/curl.log"; shift 2 ;;
    -w|-m) shift 2 ;;
    -sS) shift ;;
    *) echo "url: $1" >> "$WORK/curl.log"; shift ;;
  esac
done
[ "${FAKE_FAIL:-}" = 1 ] && exit 28
printf '%s' "${FAKE_BODY:-}" > "$out"
printf '%s' "${FAKE_CODE:-200}"
SH
chmod +x "$BIN/curl"
export WORK

CONFIG="$WORK/sdlc-config.json"
printf '{"devaudit":{"base_url":"https://devaudit.ai/"}}' > "$CONFIG"

# run <env assignments...>: prints "<exit>|<output>"
run() {
  : > "$WORK/curl.log"
  local out rc
  out="$(env PATH="$BIN:$PATH" CONFIG_FILE="$CONFIG" API_KEY_SECRET_NAME=DEVAUDIT_API_KEY_X DEVAUDIT_API_KEY=key-1 "$@" bash "$SCRIPT_DIR/check-entitlement.sh" 2>&1)" && rc=0 || rc=$?
  printf '%s|%s' "$rc" "$out"
}

echo "check-entitlement.sh"

check "key empty fails and names the secret" \
  "1|::error::The DEVAUDIT_API_KEY_X secret is not set. DevAudit needs an active subscription: run 'devaudit install', or set the secret with 'gh secret set DEVAUDIT_API_KEY_X'." \
  "$(run DEVAUDIT_API_KEY=)"

printf '{}' > "$WORK/empty.json"
check "base URL empty fails" "1|::error::No DevAudit base URL: set devaudit.base_url in sdlc-config.json." \
  "$(run CONFIG_FILE="$WORK/empty.json" DEVAUDIT_BASE_URL_SECRET=)"

check "the base URL secret is used when the config has none" "0|DevAudit subscription active (plan pro, organisation acme)." \
  "$(run CONFIG_FILE="$WORK/empty.json" DEVAUDIT_BASE_URL_SECRET=https://devaudit.ai FAKE_BODY='{"entitled":true,"planId":"pro","organisationSlug":"acme"}')"
run CONFIG_FILE="$WORK/empty.json" DEVAUDIT_BASE_URL_SECRET=https://devaudit.ai FAKE_BODY='{"entitled":true}' >/dev/null
check "the request goes to /api/entitlement with the key" "url: https://devaudit.ai/api/entitlement header: Authorization: Bearer key-1" \
  "$(tr '\n' ' ' < "$WORK/curl.log" | sed 's/ $//' | sed 's/\(url: [^ ]*\) \(header: Authorization: Bearer key-1\)/\1 \2/; s/\(header: Authorization: Bearer key-1\) \(url: [^ ]*\)/\2 \1/')"

printf '{"devaudit":{"base_url":"https://devaudit.ai/"}}' > "$CONFIG"
check "the repository variable is the last fallback (a project that only has it keeps passing)" "0|DevAudit subscription active (plan pro, organisation acme)." \
  "$(run CONFIG_FILE="$WORK/empty.json" DEVAUDIT_BASE_URL_SECRET= DEVAUDIT_BASE_URL_VAR=https://devaudit.ai FAKE_BODY='{"entitled":true,"planId":"pro","organisationSlug":"acme"}')"
check "the secret wins over the variable" "url: https://devaudit.ai/api/entitlement" \
  "$(run CONFIG_FILE="$WORK/empty.json" DEVAUDIT_BASE_URL_SECRET=https://devaudit.ai DEVAUDIT_BASE_URL_VAR=https://other.example FAKE_BODY='{"entitled":true}' >/dev/null; grep '^url:' "$WORK/curl.log")"
check "the config base URL wins over the secret, and a trailing slash is dropped" "url: https://devaudit.ai/api/entitlement" \
  "$(run DEVAUDIT_BASE_URL_SECRET=https://other.example FAKE_BODY='{"entitled":true}' >/dev/null; grep '^url:' "$WORK/curl.log")"

check "a self-hosted portal is skipped with a warning" "0|::warning::The DevAudit portal at devaudit.example.com is self-hosted, so its subscription is not checked here. Skipping the subscription check." \
  "$(run CONFIG_FILE="$WORK/empty.json" DEVAUDIT_BASE_URL_SECRET=https://devaudit.example.com:8443/x)"
check "a self-hosted portal is not called" "" "$(grep -c . "$WORK/curl.log" | sed 's/^0$//')"
check "a devaudit.ai look-alike host is self-hosted" "0|::warning::The DevAudit portal at devaudit.ai.evil.example is self-hosted, so its subscription is not checked here. Skipping the subscription check." \
  "$(run CONFIG_FILE="$WORK/empty.json" DEVAUDIT_BASE_URL_SECRET=https://devaudit.ai.evil.example)"
check "a devaudit.ai subdomain is checked" "0|DevAudit subscription active (plan free, organisation o)." \
  "$(run CONFIG_FILE="$WORK/empty.json" DEVAUDIT_BASE_URL_SECRET=https://app.devaudit.ai FAKE_BODY='{"entitled":true,"planId":"free","organisationSlug":"o"}')"

check "no answer (curl fails) passes with a warning" "0|::warning::DevAudit did not answer the subscription check (HTTP 000). Continuing; the check runs again on the next run." \
  "$(run FAKE_FAIL=1)"
check "HTTP 000 passes with a warning" "0|::warning::DevAudit did not answer the subscription check (HTTP 000). Continuing; the check runs again on the next run." \
  "$(run FAKE_CODE=000)"
check "HTTP 503 passes with a warning" "0|::warning::DevAudit did not answer the subscription check (HTTP 503). Continuing; the check runs again on the next run." \
  "$(run FAKE_CODE=503)"
for c in 401 403; do
  check "HTTP $c fails: the key is rejected" "1|::error::DevAudit rejected the DEVAUDIT_API_KEY_X key (HTTP $c): it is invalid, expired or revoked. Create a new key in DevAudit and update the secret." \
    "$(run FAKE_CODE=$c)"
done

check "entitled passes and names the plan and organisation" "0|DevAudit subscription active (plan team, organisation acme)." \
  "$(run FAKE_BODY='{"entitled":true,"planId":"team","organisationSlug":"acme"}')"
check "a trial adds its end date" "0|DevAudit subscription active (plan team, organisation acme). Trial ends 2027-12-01." \
  "$(run FAKE_BODY='{"entitled":true,"planId":"team","organisationSlug":"acme","trialEndsAt":"2027-12-01T00:00:00.000Z"}')"
check "not entitled fails with the portal's message" "1|::error::Your DevAudit subscription has ended. Renew it at https://devaudit.ai/billing." \
  "$(run FAKE_BODY='{"entitled":false,"message":"Your DevAudit subscription has ended. Renew it at https://devaudit.ai/billing."}')"
check "not entitled without a message still fails" "1|::error::The organisation has no active DevAudit subscription." \
  "$(run FAKE_BODY='{"entitled":false}')"

for c in 404 402 400; do
  check "HTTP $c is an unexpected answer" "1|::error::Unexpected answer from DevAudit's subscription check (HTTP $c). Is the portal at https://devaudit.ai up to date?" \
    "$(run FAKE_CODE=$c FAKE_BODY='{"error":"x"}')"
done
check "unparseable JSON on 200 is an unexpected answer" "1|::error::Unexpected answer from DevAudit's subscription check (HTTP 200). Is the portal at https://devaudit.ai up to date?" \
  "$(run FAKE_BODY='<html>')"
check "JSON without entitled on 200 is an unexpected answer" "1|::error::Unexpected answer from DevAudit's subscription check (HTTP 200). Is the portal at https://devaudit.ai up to date?" \
  "$(run FAKE_BODY='{"planId":"x"}')"

echo ""
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
