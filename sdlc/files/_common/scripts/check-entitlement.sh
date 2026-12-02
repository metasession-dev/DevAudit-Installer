#!/usr/bin/env bash
# check-entitlement.sh — fail CI when the organisation has no active DevAudit subscription (DevAudit-Installer#1346 D2).
#
# Run by the `plan` job of ci.yml. Because `Quality Gates` fails when `plan` does not succeed, this is the only place
# the check lives. It reads `entitled` from GET <base url>/api/entitlement, so the portal alone decides who is entitled.
#
# Environment:
#   DEVAUDIT_API_KEY          the target's API key (the secret named by API_KEY_SECRET_NAME)
#   DEVAUDIT_BASE_URL_SECRET  the DEVAUDIT_BASE_URL secret, used only when sdlc-config.json has no devaudit.base_url
#   DEVAUDIT_BASE_URL_VAR     the repository variable DEVAUDIT_BASE_URL (deprecated, still read by register-release and
#                             check-release-approval): the last fallback, so a project that only has it keeps passing (#1361)
#   CONFIG_FILE               default sdlc-config.json
#   API_KEY_SECRET_NAME       the secret's name, for messages (default DEVAUDIT_API_KEY)
#
# Outcomes, in this order:
#   key empty                                  exit 1
#   base URL empty                             exit 1
#   host is not devaudit.ai or a subdomain      exit 0, warning: a self-hosted portal has no subscription to check (#1346)
#   HTTP 000 or 5xx                            exit 0, warning: an outage on our side never blocks a merge
#   401 or 403                                 exit 1
#   200 and entitled                           exit 0
#   200 and not entitled                       exit 1, with the portal's message
#   anything else (402, 404, other 4xx, bad JSON)  exit 1
set -uo pipefail

CONFIG_FILE="${CONFIG_FILE:-sdlc-config.json}"
API_KEY_SECRET_NAME="${API_KEY_SECRET_NAME:-DEVAUDIT_API_KEY}"
KEY="${DEVAUDIT_API_KEY:-}"

if [ -z "$KEY" ]; then
  echo "::error::The ${API_KEY_SECRET_NAME} secret is not set. DevAudit needs an active subscription: run 'devaudit install', or set the secret with 'gh secret set ${API_KEY_SECRET_NAME}'."
  exit 1
fi

BASE=""
if [ -f "$CONFIG_FILE" ]; then
  BASE="$(jq -r '.devaudit.base_url // empty' "$CONFIG_FILE" 2>/dev/null || true)"
fi
[ -n "$BASE" ] || BASE="${DEVAUDIT_BASE_URL_SECRET:-}"
[ -n "$BASE" ] || BASE="${DEVAUDIT_BASE_URL_VAR:-}"
BASE="${BASE%/}"
if [ -z "$BASE" ]; then
  echo "::error::No DevAudit base URL: set devaudit.base_url in sdlc-config.json."
  exit 1
fi

HOST="${BASE#*://}"
HOST="${HOST%%[/:]*}"
HOST="$(printf '%s' "$HOST" | tr '[:upper:]' '[:lower:]')"
case "$HOST" in
  devaudit.ai | *.devaudit.ai) ;;
  *)
    echo "::warning::The DevAudit portal at ${HOST} is self-hosted, so its subscription is not checked here. Skipping the subscription check."
    exit 0
    ;;
esac

BODY="$(mktemp)"
trap 'rm -f "$BODY"' EXIT
CODE="$(curl -sS -m 10 -o "$BODY" -w '%{http_code}' -H "Authorization: Bearer ${KEY}" "${BASE}/api/entitlement" 2>/dev/null)" || CODE="000"
[ -n "$CODE" ] || CODE="000"

case "$CODE" in
  000 | 5??)
    echo "::warning::DevAudit did not answer the subscription check (HTTP ${CODE}). Continuing; the check runs again on the next run."
    exit 0
    ;;
  401 | 403)
    echo "::error::DevAudit rejected the ${API_KEY_SECRET_NAME} key (HTTP ${CODE}): it is invalid, expired or revoked. Create a new key in DevAudit and update the secret."
    exit 1
    ;;
  200)
    ENTITLED="$(jq -r 'if (.entitled | type) == "boolean" then (.entitled | tostring) else empty end' "$BODY" 2>/dev/null || true)"
    if [ "$ENTITLED" = "true" ]; then
      PLAN="$(jq -r '.planId // "unknown"' "$BODY")"
      ORG="$(jq -r '.organisationSlug // "unknown"' "$BODY")"
      TRIAL="$(jq -r '.trialEndsAt // empty' "$BODY")"
      MSG="DevAudit subscription active (plan ${PLAN}, organisation ${ORG})."
      [ -z "$TRIAL" ] || MSG="${MSG} Trial ends ${TRIAL:0:10}."
      echo "$MSG"
      exit 0
    fi
    if [ "$ENTITLED" = "false" ]; then
      echo "::error::$(jq -r '.message // .error // "The organisation has no active DevAudit subscription."' "$BODY")"
      exit 1
    fi
    ;;
esac

echo "::error::Unexpected answer from DevAudit's subscription check (HTTP ${CODE}). Is the portal at ${BASE} up to date?"
exit 1
