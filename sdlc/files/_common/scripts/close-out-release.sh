#!/usr/bin/env bash
# close-out-release.sh — Reconcile the local compliance tree after a release
# is marked `released` on the DevAudit portal.
#
# For the governing requirement it: flips the release ticket Status -> RELEASED
# (backlinks the release PR + records the sign-off), flips the matching
# compliance/RTM.md row -> RELEASED, and moves the ticket from
# compliance/pending-releases/ to compliance/approved-releases/.
#
# If the release carries a bundle manifest, explicit predecessor members are
# reconciled too: their release tickets move to compliance/superseded-releases/,
# ticket status flips to SUPERSEDED, the successor + reason are recorded, and
# tracked REQ rows in compliance/RTM.md flip to SUPERSEDED. This keeps absorbed
# predecessor releases from looking abandoned after the successor approval
# envelope closes.
#
# Declared-bundle members (role "co_tracked", devaudit-installer#736/#955) are
# released WITH the core, not superseded by it: their tickets move to
# compliance/approved-releases/, Status flips to RELEASED with a
# "Released with bundle" backlink to the core, and their RTM rows flip to
# RELEASED. They have no portal release of their own to wait on.
#
# The script stages the changes but does NOT commit — the caller (the close-out
# workflow, or a human) commits/opens the PR.
#
# Usage:
#   ./scripts/close-out-release.sh <REQ-ID> [--release-pr <url-or-number>]
#
# Example:
#   ./scripts/close-out-release.sh REQ-046 --release-pr 138
#
# Optional environment (portal safety check — recommended in CI):
#   DEVAUDIT_API_KEY  + DEVAUDIT_BASE_URL  — when both are set, the script
#     confirms the portal reports the release as `released` before flipping
#     anything, refusing otherwise (prevents local "RELEASED" while the portal
#     is still at prod_review). When unset, it warns and proceeds (manual mode).
#
# Idempotent: if the ticket is already in approved-releases/ with Status
# RELEASED (and the RTM row already RELEASED), it exits 0 as a no-op.
#
# devaudit-installer#783 — a reused REQ ID (the e2e-test-engineer skill's own
# convention: tie evidence to the REQ a spec file already carries in its
# @requirement annotation, even if that REQ was already superseded) leaves
# its ticket in compliance/superseded-releases/ with a top-level
# **Status:** SUPERSEDED for its *original* scope, plus a later addendum
# block documenting an unrelated, already-shipped release under the same
# REQ ID (validate-compliance-artifacts.sh forbids a second ticket file for
# the same REQ). The $REQ_ID lookup below is superseded-releases/-aware for
# exactly this case: it does NOT flip the top-level Status (that would erase
# the true fact that the original scope was superseded) or move the file —
# it adds a distinct **Addendum release status:** RELEASED line under the
# addendum block and an RTM note appended alongside the existing
# SUPERSEDED status, not overwriting it.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=markdown-table.sh
source "$SCRIPT_DIR/markdown-table.sh"

REQ_ID="${1:-}"
RELEASE_PR=""
shift || true
while [ $# -gt 0 ]; do
  case "$1" in
    --release-pr) RELEASE_PR="${2:-}"; shift 2 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

if ! printf '%s' "$REQ_ID" | grep -qE '^REQ-[0-9]{3,}$'; then
  echo "Usage: $0 <REQ-ID> [--release-pr <url-or-number>]   (REQ-ID like REQ-046)" >&2
  exit 2
fi

PENDING="compliance/pending-releases/RELEASE-TICKET-${REQ_ID}.md"
APPROVED_DIR="compliance/approved-releases"
SUPERSEDED_DIR="compliance/superseded-releases"
APPROVED="${APPROVED_DIR}/RELEASE-TICKET-${REQ_ID}.md"
SUPERSEDED="${SUPERSEDED_DIR}/RELEASE-TICKET-${REQ_ID}.md"
RTM="compliance/RTM.md"
TODAY="$(date +%Y-%m-%d)"
# The sign-off wording follows sdlc-config.json approval.mode (default dual_actor).
APPROVAL_MODE="$(jq -r '.approval.mode // "dual_actor"' sdlc-config.json 2>/dev/null || echo dual_actor)"
if [ "$APPROVAL_MODE" = "solo_with_gap" ]; then SIGN_OFF_KIND="solo, recorded gap"; else SIGN_OFF_KIND="dual-actor"; fi

find_bundle_manifest_file() {
  local req_id="$1"
  local candidate=""
  for candidate in \
    "compliance/pending-releases/BUNDLED-CHANGES-${req_id}.json" \
    "compliance/approved-releases/BUNDLED-CHANGES-${req_id}.json" \
    "compliance/superseded-releases/BUNDLED-CHANGES-${req_id}.json"; do
    if [ -f "$candidate" ]; then
      printf '%s' "$candidate"
      return 0
    fi
  done
  return 1
}

find_release_ticket_file() {
  local version="$1"
  local candidate=""
  for candidate in \
    "compliance/pending-releases/RELEASE-TICKET-${version}.md" \
    "compliance/approved-releases/RELEASE-TICKET-${version}.md" \
    "compliance/superseded-releases/RELEASE-TICKET-${version}.md"; do
    if [ -f "$candidate" ]; then
      printf '%s' "$candidate"
      return 0
    fi
  done
  return 1
}

update_rtm_status() {
  local req_id="$1"
  local target_status="$2"
  local tmp_file status_col
  tmp_file="$(mktemp)"
  status_col="$(markdown_table_column_index_for_row \
    "$RTM" "$req_id" Status REQ-ID/ID Status 2>/dev/null || true)"
  if [ -n "$status_col" ]; then
    awk -v req="$req_id" -v target_status="$target_status" -v statuscol="$status_col" '
      BEGIN { FS="|"; OFS="|" }
      /\\\|/ { gsub(/\\\|/, "\001", $0) }
      $0 ~ ("^\\| " req " ") && statuscol>0 {
        cell=$statuscol
        note=""
        if (match(cell, /\(/)) note=substr(cell, RSTART)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", note)
        $statuscol = (note != "" ? " " target_status " " note " " : " " target_status " ")
        gsub(/\001/, "\\|", $0)
        print; next
      }
      { gsub(/\001/, "\\|", $0); print }
    ' "$RTM" > "$tmp_file" && mv "$tmp_file" "$RTM"
    git add "$RTM" 2>/dev/null || true
    echo "RTM row ${req_id} -> ${target_status}."
  else
    rm -f "$tmp_file"
    # devaudit-installer#583 — distinguish "no row for this REQ at all"
    # (expected, handled by the caller's own grep-based check) from "the
    # row exists but the table parser couldn't resolve its Status column"
    # (a real, previously-silent failure). Both used to look identical:
    # no RTM update, no visible signal.
    if grep -qE "^\| ${req_id} " "$RTM" 2>/dev/null; then
      echo "::warning::RTM row for ${req_id} exists in ${RTM} but its Status column could not be resolved — RTM flip skipped. Check for malformed rows (wrong cell count, stray blank lines) elsewhere in the table."
    fi
  fi
}

# devaudit-installer#783 — append-only counterpart to update_rtm_status: for
# a reused REQ ID whose RTM row already carries its original SUPERSEDED
# status, this appends an addendum note to the existing cell instead of
# replacing the status word — update_rtm_status's own note-preserving logic
# only preserves a parenthetical "(...)" suffix, not an arbitrary earlier
# status, so it can't be reused here without erasing the SUPERSEDED fact.
append_rtm_note() {
  local req_id="$1"
  local note="$2"
  local tmp_file status_col
  tmp_file="$(mktemp)"
  status_col="$(markdown_table_column_index_for_row \
    "$RTM" "$req_id" Status REQ-ID/ID Status 2>/dev/null || true)"
  if [ -n "$status_col" ]; then
    awk -v req="$req_id" -v note="$note" -v statuscol="$status_col" '
      BEGIN { FS="|"; OFS="|" }
      /\\\|/ { gsub(/\\\|/, "\001", $0) }
      $0 ~ ("^\\| " req " ") && statuscol>0 {
        cell=$statuscol
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", cell)
        if (index(cell, note) == 0) {
          $statuscol = " " cell " \xc2\xb7 " note " "
        }
        gsub(/\001/, "\\|", $0)
        print; next
      }
      { gsub(/\001/, "\\|", $0); print }
    ' "$RTM" > "$tmp_file" && mv "$tmp_file" "$RTM"
    git add "$RTM" 2>/dev/null || true
    echo "RTM row ${req_id} -> addendum note appended."
  else
    rm -f "$tmp_file"
    if grep -qE "^\| ${req_id} " "$RTM" 2>/dev/null; then
      echo "::warning::RTM row for ${req_id} exists in ${RTM} but its Status column could not be resolved — addendum note skipped."
    fi
  fi
}

mark_ticket_superseded() {
  local version="$1"
  local reason="$2"
  local relationship="$3"
  local source_path target_path tmp_file
  source_path="$(find_release_ticket_file "$version" 2>/dev/null || true)"
  [ -n "$source_path" ] || return 0

  mkdir -p "$SUPERSEDED_DIR"
  target_path="${SUPERSEDED_DIR}/RELEASE-TICKET-${version}.md"
  if [ "$source_path" != "$target_path" ]; then
    git mv "$source_path" "$target_path" 2>/dev/null || mv "$source_path" "$target_path"
    echo "Moved predecessor ticket -> ${target_path}"
  fi

  tmp_file="$(mktemp)"
  awk \
    -v successor="$REQ_ID" \
    -v superseded_on="$TODAY" \
    -v superseded_reason="$reason" \
    -v superseded_relationship="$relationship" '
      BEGIN {
        status_done=0
        successor_seen=0
        reason_seen=0
        relationship_seen=0
        date_seen=0
      }
      /^\*\*Status:\*\*/ && status_done==0 {
        print "**Status:** SUPERSEDED"
        status_done=1
        next
      }
      /^\*\*Superseded by:\*\*/ {
        print "**Superseded by:** " successor
        successor_seen=1
        next
      }
      /^\*\*Supersession reason:\*\*/ {
        print "**Supersession reason:** " superseded_reason
        reason_seen=1
        next
      }
      /^\*\*Supersession relationship:\*\*/ {
        print "**Supersession relationship:** " superseded_relationship
        relationship_seen=1
        next
      }
      /^\*\*Superseded on:\*\*/ {
        print "**Superseded on:** " superseded_on
        date_seen=1
        next
      }
      { print }
      /^\*\*DevAudit Release:\*\*/ {
        if (!successor_seen) print "**Superseded by:** " successor
        if (!reason_seen) print "**Supersession reason:** " superseded_reason
        if (!relationship_seen) print "**Supersession relationship:** " superseded_relationship
        if (!date_seen) print "**Superseded on:** " superseded_on
      }
    ' "$target_path" > "$tmp_file"
  mv "$tmp_file" "$target_path"
  git add "$target_path" 2>/dev/null || true
  echo "Ticket ${version} -> SUPERSEDED."

  if printf '%s' "$version" | grep -qE '^REQ-[0-9]{3,}$'; then
    update_rtm_status "$version" "SUPERSEDED"
  fi
}

# devaudit-installer#955 — close a declared-bundle member out together with its
# core. Idempotent: a ticket already in approved-releases/ only has its Status
# and backlink re-asserted; a ticket already in superseded-releases/ is left
# alone (a superseded fact must not be rewritten as RELEASED).
mark_ticket_released_with_bundle() {
  local version="$1"
  local source_path target_path tmp_file
  source_path="$(find_release_ticket_file "$version" 2>/dev/null || true)"
  if [ -z "$source_path" ]; then
    echo "::warning::Bundle member ${version} has no release ticket to close out."
    return 0
  fi
  case "$source_path" in
    "${SUPERSEDED_DIR}"/*)
      echo "Bundle member ${version} ticket is already superseded — left as is."
      return 0
      ;;
  esac

  mkdir -p "$APPROVED_DIR"
  target_path="${APPROVED_DIR}/RELEASE-TICKET-${version}.md"
  if [ "$source_path" != "$target_path" ]; then
    git mv "$source_path" "$target_path" 2>/dev/null || mv "$source_path" "$target_path"
    echo "Moved bundle member ticket -> ${target_path}"
  fi

  tmp_file="$(mktemp)"
  awk -v core="$REQ_ID" -v closed_on="$TODAY" -v prline="$PR_LINE" '
    BEGIN { status_done=0; bundle_seen=0; pr_seen=0 }
    /^\*\*Status:\*\*/ && status_done==0 { print "**Status:** RELEASED"; status_done=1; next }
    /^\*\*Release PR:\*\*/ && prline!="" { print prline; pr_seen=1; next }
    /^\*\*DevAudit Release:\*\*/ && prline!="" && pr_seen==0 { print prline; pr_seen=1 }
    /^\*\*Released with bundle:\*\*/ {
      print "**Released with bundle:** " core " (closed out " closed_on ")"
      bundle_seen=1
      next
    }
    { print }
    /^\*\*DevAudit Release:\*\*/ && bundle_seen==0 {
      print "**Released with bundle:** " core " (closed out " closed_on ")"
      bundle_seen=1
    }
    END {
      if (pr_seen==0 && prline!="") print prline
      if (bundle_seen==0) print "**Released with bundle:** " core " (closed out " closed_on ")"
    }
  ' "$target_path" > "$tmp_file"
  mv "$tmp_file" "$target_path"
  git add "$target_path" 2>/dev/null || true
  echo "Bundle member ticket ${version} -> RELEASED (with ${REQ_ID})."

  if printf '%s' "$version" | grep -qE '^REQ-[0-9]{3,}$'; then
    update_rtm_status "$version" "RELEASED"
  fi
}

# ── Optional portal safety check ─────────────────────────────────────────────
if [ -n "${DEVAUDIT_API_KEY:-}" ] && [ -n "${DEVAUDIT_BASE_URL:-}" ]; then
  BASE="${DEVAUDIT_BASE_URL%/}"
  SLUG="$(jq -r '.devaudit.project_slug // .project_slug // empty' sdlc-config.json 2>/dev/null || true)"
  STATUS="$(curl -s -H "Authorization: Bearer ${DEVAUDIT_API_KEY}" \
    "${BASE}/api/ci/releases/resolve?projectSlug=${SLUG}&versionPrefix=${REQ_ID}" 2>/dev/null \
    | jq -r '.latest.status // empty' 2>/dev/null || true)"
  if [ -n "$STATUS" ] && [ "$STATUS" != "released" ]; then
    case "$STATUS" in
      superseded | deferred)
        # The check stays strict (only `released` closes out), but the message says why this one is expected
        # (devaudit-installer#1391): a release that was absorbed by another, or is held, has no close-out of its own.
        echo "::error::Portal reports ${REQ_ID} as '${STATUS}', not 'released'. No close-out is expected for a ${STATUS} release: it was absorbed into another release or is on hold, and its ticket is moved by the successor's close-out. Refusing to close out; do not force it (docs/change-workflows.md, 'Absorbed and deferred releases')." >&2
        ;;
      *)
        echo "::error::Portal reports ${REQ_ID} as '${STATUS}', not 'released'. Refusing to close out." >&2
        ;;
    esac
    exit 1
  fi
  [ "$STATUS" = "released" ] && echo "Portal confirms ${REQ_ID} is released."
else
  echo "::warning::DEVAUDIT_API_KEY/DEVAUDIT_BASE_URL not set — skipping portal status check (manual mode)."
fi

# ── Idempotency ──────────────────────────────────────────────────────────────
if [ ! -f "$PENDING" ] && [ -f "$APPROVED" ]; then
  if grep -qE '^\*\*Status:\*\*[[:space:]]*RELEASED' "$APPROVED"; then
    echo "${REQ_ID} already closed out (ticket in approved-releases/, Status RELEASED) — no-op."
    exit 0
  fi
fi

# devaudit-installer#783 — a reused REQ ID whose ticket lives in
# superseded-releases/ (correctly, for its original scope) but which also
# carries a later addendum documenting a distinct, already-shipped release
# under the same REQ ID. Handled entirely here, separately from the
# pending->approved flow below: the top-level Status/file location for the
# *original* scope is left untouched.
if [ ! -f "$PENDING" ] && [ ! -f "$APPROVED" ] && [ -f "$SUPERSEDED" ]; then
  if ! grep -qE '^\*\*Status:\*\*[[:space:]]*SUPERSEDED' "$SUPERSEDED"; then
    echo "::error::${SUPERSEDED} exists but its top-level Status is not SUPERSEDED — refusing to guess how to close it out. Reused-REQ-ID addendum close-out only handles a ticket whose original scope was superseded." >&2
    exit 1
  fi
  if grep -qE '^\*\*Addendum release status:\*\*[[:space:]]*RELEASED' "$SUPERSEDED"; then
    echo "${REQ_ID} addendum already closed out (${SUPERSEDED}, Addendum release status RELEASED) — no-op."
    exit 0
  fi

  ADDENDUM_SIGN_OFF="**Sign-off (${SIGN_OFF_KIND}):** UAT approved + Production approved on the DevAudit portal (\`released\`); post-deploy production smoke evidence captured. Addendum closed out ${TODAY}."
  ADDENDUM_PR_LINE=""
  if [ -n "$RELEASE_PR" ]; then
    case "$RELEASE_PR" in
      http*) ADDENDUM_PR_LINE="**Addendum release PR:** ${RELEASE_PR}" ;;
      *)     ADDENDUM_PR_LINE="**Addendum release PR:** #${RELEASE_PR}" ;;
    esac
  fi
  {
    echo ""
    echo "**Addendum release status:** RELEASED"
    [ -n "$ADDENDUM_PR_LINE" ] && echo "$ADDENDUM_PR_LINE"
    echo "$ADDENDUM_SIGN_OFF"
  } >> "$SUPERSEDED"
  git add "$SUPERSEDED" 2>/dev/null || true
  echo "Addendum release status -> RELEASED (${SUPERSEDED}, original scope's SUPERSEDED status untouched)."

  append_rtm_note "$REQ_ID" "Addendum: RELEASED${RELEASE_PR:+ (PR ${RELEASE_PR})}"
  if ! grep -qE "^\| ${REQ_ID} " "$RTM" 2>/dev/null; then
    echo "::warning::No RTM row for ${REQ_ID} in ${RTM} — skipped addendum RTM note."
  fi

  exit 0
fi

if [ ! -f "$PENDING" ] && [ ! -f "$APPROVED" ]; then
  echo "::error::No RELEASE-TICKET-${REQ_ID}.md in pending-releases/, approved-releases/, or superseded-releases/." >&2
  exit 1
fi

# ── Move ticket pending -> approved (if still pending) ───────────────────────
mkdir -p "$APPROVED_DIR"
mkdir -p "$SUPERSEDED_DIR"
if [ -f "$PENDING" ]; then
  git mv "$PENDING" "$APPROVED" 2>/dev/null || mv "$PENDING" "$APPROVED"
  echo "Moved ticket -> ${APPROVED}"

  # devaudit-installer#838 — archive the sibling declared-bundle manifest
  # alongside the ticket. Left behind in pending-releases/, it keeps
  # matching derive-release-version.sh step 0's "exactly one declared-bundle
  # manifest" rule on every later, unrelated merge, permanently misattributing
  # that merge's release version. Only relevant when $REQ_ID is the bundle's
  # own primary/declared key, since the manifest filename is keyed to it — a
  # predecessor/member REQ absorbed via mark_ticket_superseded below has no
  # bundle manifest of its own to move.
  PENDING_BUNDLE_MD="compliance/pending-releases/BUNDLED-CHANGES-${REQ_ID}.md"
  PENDING_BUNDLE_JSON="compliance/pending-releases/BUNDLED-CHANGES-${REQ_ID}.json"
  if [ -f "$PENDING_BUNDLE_MD" ]; then
    git mv "$PENDING_BUNDLE_MD" "${APPROVED_DIR}/BUNDLED-CHANGES-${REQ_ID}.md" 2>/dev/null \
      || mv "$PENDING_BUNDLE_MD" "${APPROVED_DIR}/BUNDLED-CHANGES-${REQ_ID}.md"
    echo "Moved bundle manifest -> ${APPROVED_DIR}/BUNDLED-CHANGES-${REQ_ID}.md"
  fi
  if [ -f "$PENDING_BUNDLE_JSON" ]; then
    git mv "$PENDING_BUNDLE_JSON" "${APPROVED_DIR}/BUNDLED-CHANGES-${REQ_ID}.json" 2>/dev/null \
      || mv "$PENDING_BUNDLE_JSON" "${APPROVED_DIR}/BUNDLED-CHANGES-${REQ_ID}.json"
    echo "Moved bundle manifest -> ${APPROVED_DIR}/BUNDLED-CHANGES-${REQ_ID}.json"
  fi
fi

# ── Flip ticket Status + backlink + sign-off (edit AFTER the move, then stage —
#    avoids leaving content edits unstaged behind a rename) ────────────────────
TMP="$(mktemp)"
SIGN_OFF="**Sign-off (${SIGN_OFF_KIND}):** UAT approved + Production approved on the DevAudit portal (\`released\`); post-deploy production smoke evidence captured. Closed out ${TODAY}."
PR_LINE=""
if [ -n "$RELEASE_PR" ]; then
  case "$RELEASE_PR" in
    http*) PR_LINE="**Release PR:** ${RELEASE_PR}" ;;
    *)     PR_LINE="**Release PR:** #${RELEASE_PR}" ;;
  esac
fi
awk -v signoff="$SIGN_OFF" -v prline="$PR_LINE" '
  BEGIN { status_done=0; signoff_added=0 }
  # Flip the first Status line.
  /^\*\*Status:\*\*/ && status_done==0 { print "**Status:** RELEASED"; status_done=1; next }
  # Replace a placeholder Release PR line if present and a PR was supplied.
  /^\*\*Release PR:\*\*/ && prline!="" { print prline; next }
  { print }
  # After the DevAudit Release line, append the sign-off (once) if not already present.
  /^\*\*DevAudit Release:\*\*/ && signoff_added==0 {
    print signoff; signoff_added=1
  }
' "$APPROVED" > "$TMP"
# Only add a Release PR line if there was no existing one to replace.
if [ -n "$PR_LINE" ] && ! grep -qE '^\*\*Release PR:\*\*' "$TMP"; then
  awk -v prline="$PR_LINE" '
    /^\*\*DevAudit Release:\*\*/ { print prline }
    { print }
  ' "$TMP" > "${TMP}.2" && mv "${TMP}.2" "$TMP"
fi
mv "$TMP" "$APPROVED"
git add "$APPROVED" 2>/dev/null || true
echo "Ticket Status -> RELEASED."

update_rtm_status "$REQ_ID" "RELEASED" || true
if ! grep -qE "^\| ${REQ_ID} " "$RTM" 2>/dev/null; then
  echo "::warning::No RTM row for ${REQ_ID} in ${RTM} — skipped RTM flip."
fi

# ── Reconcile explicit predecessors from the bundle manifest ──────────────────
BUNDLE_MANIFEST="$(find_bundle_manifest_file "$REQ_ID" 2>/dev/null || true)"
if [ -n "$BUNDLE_MANIFEST" ] && command -v jq >/dev/null 2>&1; then
  while IFS=$'\t' read -r member_version member_reason member_relationship; do
    [ -n "$member_version" ] || continue
    mark_ticket_superseded "$member_version" "$member_reason" "$member_relationship"
  done < <(
    jq -r --arg successor "$REQ_ID" '
      (.members // [])
      | map(select((.relationship // "") == "superseded" or (.relationship // "") == "absorbed"))
      | .[]
      | [
          (.version // ""),
          (.reason // ("Absorbed into successor release " + $successor + ".")),
          (.relationship // "superseded")
        ]
      | @tsv
    ' "$BUNDLE_MANIFEST" 2>/dev/null || true
  )

  # devaudit-installer#955 — declared-bundle members are released with the core.
  while IFS= read -r member_version; do
    [ -n "$member_version" ] || continue
    mark_ticket_released_with_bundle "$member_version"
  done < <(
    jq -r '(.members // []) | map(select((.role // "") == "co_tracked")) | .[] | (.version // empty)' \
      "$BUNDLE_MANIFEST" 2>/dev/null || true
  )
fi

echo "Close-out staged for ${REQ_ID}. Commit + open a PR to develop to land it."
