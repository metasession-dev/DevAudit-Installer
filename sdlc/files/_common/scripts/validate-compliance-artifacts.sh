#!/bin/bash
# validate-compliance-artifacts.sh — Validates compliance artifacts exist on PRs to main.
#
# Usage:
#   ./scripts/validate-compliance-artifacts.sh [base-branch]
#
# Checks that PRs containing tracked requirement commits have the required
# compliance artifacts (test-scope, RTM entry, release ticket, etc.).
# Designed to run as a CI job on PRs to main.
#
# Install: cp this file to your project's scripts/ directory && chmod +x scripts/validate-compliance-artifacts.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=markdown-table.sh
source "$SCRIPT_DIR/markdown-table.sh"

BASE_BRANCH="${1:-origin/main}"
EXIT_CODE=0

echo "=== Compliance Artifact Validation ==="
echo "Comparing: $BASE_BRANCH...HEAD"
echo ""

# Extract the requirement(s) THIS PR implements — from the commit subject
# tag `[REQ-XXX]` and the `Ref: REQ-XXX` trailer only, NOT from arbitrary
# prose in commit bodies. A mention like "target close: REQ-002" or
# "prereq for REQ-034" is a forward-reference, not a requirement under
# change; scraping the whole body (%B) made CI demand evidence dirs for
# work that hasn't started (DevAudit: a consumer tracker, REQ-002 false
# positive). The RTM-row guard below is a secondary safety net.
#
# Requires ≥3 digits so placeholder patterns like `REQ-0XX` don't create
# phantom IDs. The project's stable id format is REQ-001 onwards (#232).
PR_MSGS=$(git log "$BASE_BRANCH"..HEAD --format='%B' || true)
REQUIREMENTS=$(
  {
    # Subject/anywhere tag, e.g. `feat: [REQ-001] …`
    printf '%s\n' "$PR_MSGS" | grep -oP '\[\KREQ-\d{3,}(?=\])' || true
    # `Ref:` line (may list several, e.g. `Ref: REQ-001, REQ-003`)
    printf '%s\n' "$PR_MSGS" | grep -iP '^\s*Ref:' | grep -oP 'REQ-\d{3,}' || true
  } | sort -u
)

if [ -z "$REQUIREMENTS" ]; then
  echo "No REQ-XXX references found in PR commits — skipping artifact validation."
  echo "If this PR contains tracked requirements, ensure commits include 'Ref: REQ-XXX'."
  exit 0
fi

echo "Requirements found in PR commits: $REQUIREMENTS"
echo ""

# Print a file without its HTML comments (<!-- ... -->), single- or multi-line
# (DevAudit-Installer#1251): a template's own header comment may say "REPLACE" and
# must not count as an unfinished marker.
strip_html_comments() {
  awk '
    {
      line = $0; out = ""
      while (length(line) > 0) {
        if (incomment) {
          i = index(line, "-->")
          if (i == 0) { line = ""; break }
          line = substr(line, i + 3); incomment = 0
        } else {
          i = index(line, "<!--")
          if (i == 0) { out = out line; line = "" }
          else { out = out substr(line, 1, i - 1); line = substr(line, i + 4); incomment = 1 }
        }
      }
      print out
    }' "$1"
}

# DevAudit-Installer#1301 — `ai_use_note` in sdlc-config.json: off, warn (the default) or required. It decides what
# happens when a REQ's commits were written by an AI agent and its evidence directory has no ai-use-note.md.
AI_USE_NOTE_MODE=warn
if [ -f sdlc-config.json ] && command -v jq >/dev/null 2>&1; then
  AI_USE_NOTE_MODE="$(jq -r '.ai_use_note // "warn"' sdlc-config.json 2>/dev/null || echo warn)"
  case "$AI_USE_NOTE_MODE" in off|warn|required) ;; *) AI_USE_NOTE_MODE=warn ;; esac
fi

# Do the PR's commits that reference $1 (a `[REQ-XXX]` subject tag or a `Ref:` line) carry a sign of an AI agent: the
# `Sdlc-Implementer-Sentinel:` trailer the sdlc-implementer stamps on every commit, or a `Co-Authored-By:` trailer naming
# an AI tool? The list of tools is approximate; the sentinel is the reliable signal. Exit 0 when there is such a commit.
req_has_ai_commits() {
  git log "$BASE_BRANCH"..HEAD --format='%x1e%B' 2>/dev/null | awk -v req="$1" '
    BEGIN { RS = "\036"; re = req "([^0-9]|$)" }
    {
      n = split($0, lines, "\n"); ref = 0; ai = 0
      for (i = 1; i <= n; i++) {
        l = lines[i]; low = tolower(l)
        if (index(l, "[" req "]") > 0) ref = 1
        if (low ~ /^[ \t]*ref:/ && l ~ re) ref = 1
        if (l ~ /^Sdlc-Implementer-Sentinel:/) ai = 1
        if (low ~ /^co-authored-by:/ && low ~ /(claude|anthropic|copilot|cursor|gemini|openai|chatgpt|codex|windsurf|devin-ai|aider)/) ai = 1
      }
      if (ref && ai) found = 1
    }
    END { exit (found ? 0 : 1) }'
}

find_first_match() {
  local pattern="$1"
  local match=""
  match=$(compgen -G "$pattern" | head -1 || true)
  [ -n "$match" ] && printf '%s' "$match"
  return 0
}

require_bundled_fields() {
  local file="$1"
  local label="$2"
  local missing=0
  shift 2
  for field in "$@"; do
    if ! grep -qF "**${field}:**" "$file" 2>/dev/null; then
      echo "  ERROR: ${label} is missing bundled field '**${field}:**'"
      missing=1
    fi
  done
  return $missing
}

for REQ in $REQUIREMENTS; do
  echo "--- Checking $REQ ---"

  # Skip REQs that have no RTM row — they're forward-references or
  # design-discussion mentions in commit bodies, not tracked
  # requirements for this release. Two practical cases (#232):
  #   - "REQ-033 is a prereq for REQ-034" — REQ-034 hasn't started.
  #   - REQ scaffolded then descoped — RTM row removed but old
  #     `Ref: REQ-XXX` commits still grep-match.
  # The `| $REQ ` pattern (leading pipe + trailing space) matches the
  # markdown table row used in RTM, so a substring elsewhere doesn't
  # accidentally satisfy it.
  RTM_STATUS="$(markdown_table_cell \
    compliance/RTM.md "$REQ" Status REQ-ID/ID Status 2>/dev/null || true)"
  if [ -z "$RTM_STATUS" ]; then
    echo "  INFO: $REQ is referenced in commits but has no RTM row — skipping (forward-reference, not a tracked requirement for this release)"
    continue
  fi

  # DevAudit-Installer#1210: a REQ already released, superseded or abandoned
  # is re-checked whenever one of its commits is in range (close-out commits
  # carry `Ref: <REQ>`). Checks added after it shipped (the UAT pack, the
  # Stage 3 sign-offs) apply to in-flight REQs only.
  REQ_TERMINAL=false
  if printf '%s' "$RTM_STATUS" | grep -qE 'APPROVED|RELEASED|SUPERSEDED|ABANDONED' \
     || compgen -G "compliance/approved-releases/RELEASE-TICKET-${REQ}*" > /dev/null 2>&1 \
     || compgen -G "compliance/superseded-releases/RELEASE-TICKET-${REQ}*" > /dev/null 2>&1; then
    REQ_TERMINAL=true
    echo "  INFO: $REQ is released/superseded — UAT pack and sign-off checks apply to in-flight REQs only"
  fi

  # Check evidence directory exists
  if [ ! -d "compliance/evidence/$REQ" ]; then
    echo "  ERROR: Evidence directory missing: compliance/evidence/$REQ/"
    EXIT_CODE=1
    continue
  fi
  echo "  OK: Evidence directory exists"

  # Check for unrecognized .md filenames in the evidence directory
  # (DevAudit-Installer#205). The CI upload pipeline now skips unknown
  # filenames with a warning — this check surfaces the issue at PR
  # time so the operator can rename or add routing before merge.
  KNOWN_ARTIFACTS="test-scope.md test-plan.md test-execution-summary.md test-summary-report.md implementation-plan.md srs-alignment.md architecture-decision.md risk-assessment.md e2e-scope-decision.md uat-briefing.md uat-test-procedure.md uat-execution-record.md security-summary.md ai-use-note.md ai-prompts.md ai-agent-handoff.md"
  for ARTIFACT in compliance/evidence/$REQ/*.md; do
    [ -f "$ARTIFACT" ] || continue
    ARTIFACT_BASE=$(basename "$ARTIFACT")
    case "$ARTIFACT_BASE" in accepted-e2e-failure-*.md) continue ;; esac
    if ! echo " $KNOWN_ARTIFACTS " | grep -q " $ARTIFACT_BASE "; then
      echo "  WARNING: Unrecognized artifact filename: compliance/evidence/$REQ/$ARTIFACT_BASE — CI upload will skip this file. Use a known filename or add routing in compliance-evidence.yml. (DevAudit-Installer#205)"
    fi
  done

  # Stage 3 operator sign-offs (DevAudit-Installer#1200): the four per-REQ
  # artefacts end in an `## Operator sign-off` block that sdlc-implementer
  # Phase 3 step 5d collects from the operator. A pending block fails the
  # release PR so it cannot ship unsigned.
  if [ "$REQ_TERMINAL" = "false" ] && [ -f "$SCRIPT_DIR/check-operator-signoffs.sh" ]; then
    SIGNOFF_RC=0
    SIGNOFF_OUT="$(bash "$SCRIPT_DIR/check-operator-signoffs.sh" "$REQ" 2>&1)" || SIGNOFF_RC=$?
    if [ "$SIGNOFF_RC" -eq 1 ]; then
      echo "  ERROR: Operator sign-off pending (sdlc-implementer Phase 3 step 5d collects it):"
      printf '%s\n' "$SIGNOFF_OUT" | sed 's/^/    /'
      EXIT_CODE=1
    elif [ "$SIGNOFF_RC" -eq 0 ]; then
      echo "  OK: Stage 3 operator sign-offs complete"
    else
      # Never a silent pass (DevAudit-Installer#1211): a check that could not run is a failure.
      echo "  ERROR: Stage 3 operator sign-off check could not run (exit ${SIGNOFF_RC}):"
      printf '%s\n' "$SIGNOFF_OUT" | sed 's/^/    /'
      EXIT_CODE=1
    fi
  fi

  # Check test-scope.md exists
  if [ ! -f "compliance/evidence/$REQ/test-scope.md" ]; then
    echo "  ERROR: Test scope missing: compliance/evidence/$REQ/test-scope.md"
    EXIT_CODE=1
  else
    echo "  OK: test-scope.md exists"
  fi

  # Check test-plan.md exists
  if [ ! -f "compliance/evidence/$REQ/test-plan.md" ]; then
    echo "  ERROR: Test plan missing: compliance/evidence/$REQ/test-plan.md"
    EXIT_CODE=1
  else
    echo "  OK: test-plan.md exists"

    # Verify test files referenced in test-plan.md exist in the tree.
    # Two alternatives: directory-prefixed paths (captured whole), and bare
    # filenames containing .test. / .spec. (captured from the stem, not the
    # dot — without the leading [\w./-]+ the match would start at `.test.`
    # and drop the filename entirely). See DevAudit #133.
    #
    # mapfile + quoted expansion: without this, tokens like `__tests__/**`
    # get pathname-expanded by the for-loop and produce phantom "missing"
    # errors for every real subdirectory. See DevAudit #137.
    mapfile -t TEST_FILES < <(
      grep -oP '(?:__tests__/|tests?/|e2e/|spec/)\S+|[\w./-]+\.(?:test|spec)\.\S+' \
        "compliance/evidence/$REQ/test-plan.md" 2>/dev/null \
        | sed 's/[`),.;:]*$//' | grep -v '/$' | sort -u || true
    )
    if [ "${#TEST_FILES[@]}" -gt 0 ]; then
      MISSING_TESTS=0
      for TF in "${TEST_FILES[@]}"; do
        # Prose glob references like `__tests__/**` describe a directory
        # set, not a specific file — skip instead of treating as missing.
        if [[ "$TF" == *[*?]* ]]; then
          echo "  INFO: Skipping glob reference (not a file path): $TF"
          continue
        fi
        # Try exact path; otherwise search the repo by basename, skipping
        # node_modules and build/coverage outputs. The previous
        # `compgen -G "**/X"` form relied on bash globstar to recurse,
        # but globstar is OFF by default — `**` collapsed to a single
        # `*` (depth-1 wildcard), so any bare-filename reference whose
        # actual file lived at depth ≥2 was falsely reported as missing.
        if [ ! -f "$TF" ] && ! find . \
             -type d \( -name node_modules -o -name .next -o -name .git \
                        -o -name playwright-report -o -name coverage \
                        -o -name dist -o -name build -o -name 'test-results' \) -prune \
             -o -type f -name "$(basename "$TF")" -print 2>/dev/null \
             | grep -q .; then
          echo "  ERROR: Test file referenced in test-plan.md not found: $TF"
          MISSING_TESTS=$((MISSING_TESTS + 1))
        fi
      done
      if [ "$MISSING_TESTS" -gt 0 ]; then
        echo "  ERROR: $MISSING_TESTS test file(s) from test-plan.md missing — tests must be written before merge"
        EXIT_CODE=1
      else
        echo "  OK: All test files referenced in test-plan.md exist"
      fi
    fi
  fi

  # Check test-execution-summary.md exists. For tracked REQs this is a
  # hard requirement: the file is the per-release test report that
  # satisfies the portal's Test Reports gate. Housekeeping flows never
  # reach this loop because they have no REQ refs in the validated
  # commits, so the stricter behavior remains scoped to tracked work.
  if [ ! -f "compliance/evidence/$REQ/test-execution-summary.md" ]; then
    echo "  ERROR: Test execution summary missing: compliance/evidence/$REQ/test-execution-summary.md"
    EXIT_CODE=1
  else
    echo "  OK: test-execution-summary.md exists"
  fi

  # Check RTM entry exists and has an accepted terminal status. Accepts
  # SUPERSEDED as a valid terminal state — used when a REQ is replaced
  # by a successor (e.g. REQ-030 superseded by REQ-031). Without this
  # branch every PR with a commit referencing a SUPERSEDED REQ blocks
  # CI (#232).
  if [ -n "$RTM_STATUS" ]; then
    if printf '%s' "$RTM_STATUS" | grep -q "TESTED - PENDING SIGN-OFF"; then
      echo "  OK: RTM status is TESTED - PENDING SIGN-OFF"
    elif printf '%s' "$RTM_STATUS" | grep -q "APPROVED"; then
      echo "  OK: RTM status is APPROVED"
    elif printf '%s' "$RTM_STATUS" | grep -q "SUPERSEDED"; then
      echo "  OK: RTM status is SUPERSEDED"
    elif printf '%s' "$RTM_STATUS" | grep -q "DEFERRED"; then
      # devaudit-installer#956 — a parked release (its release PR was closed
      # without releasing). Valid status, NOT terminal: the ticket stays in
      # pending-releases/ and the REQ ships only when a later release lists it
      # under 'Absorbed predecessor releases'. Never flagged as unresolved.
      echo "  OK: RTM status is DEFERRED (parked; ticket stays in pending-releases/)"
    else
      echo "  WARNING: RTM entry exists but status is not TESTED - PENDING SIGN-OFF"
    fi
  else
    echo "  ERROR: No RTM entry found for $REQ in compliance/RTM.md"
    EXIT_CODE=1
  fi

  # Check release ticket exists. Accepts the superseded-releases/
  # location as a valid terminal home (mirrors pending- and
  # approved-releases/) so SUPERSEDED REQs don't block CI (#232).
  TICKET_PATTERN="compliance/pending-releases/RELEASE-TICKET-${REQ}*"
  APPROVED_PATTERN="compliance/approved-releases/RELEASE-TICKET-${REQ}*"
  SUPERSEDED_PATTERN="compliance/superseded-releases/RELEASE-TICKET-${REQ}*"

  # devaudit-installer#193 — duplicate-ticket guard. A ticket must live
  # in exactly ONE release directory. A pending copy left behind after
  # close-out (e.g. carried back by a stale-branch merge) poisons the
  # evidence-completeness gate for unrelated REQs (#192). Fail fast with
  # an actionable message instead of letting the duplicate surface as an
  # opaque gate failure downstream.
  LOCATIONS=0
  compgen -G "$TICKET_PATTERN"     > /dev/null 2>&1 && LOCATIONS=$((LOCATIONS+1))
  compgen -G "$APPROVED_PATTERN"   > /dev/null 2>&1 && LOCATIONS=$((LOCATIONS+1))
  compgen -G "$SUPERSEDED_PATTERN" > /dev/null 2>&1 && LOCATIONS=$((LOCATIONS+1))
  TICKET_FILE=""
  if [ "$LOCATIONS" -gt 1 ]; then
    echo "  ERROR: RELEASE-TICKET-${REQ} exists in more than one release directory (pending/approved/superseded). Remove the stale pending copy — it will break the evidence-completeness gate (#192)."
    EXIT_CODE=1
  elif [ "$LOCATIONS" -eq 1 ]; then
    echo "  OK: Release ticket exists"
    TICKET_FILE=$(find_first_match "$TICKET_PATTERN" || true)
    [ -z "$TICKET_FILE" ] && TICKET_FILE=$(find_first_match "$APPROVED_PATTERN" || true)
    [ -z "$TICKET_FILE" ] && TICKET_FILE=$(find_first_match "$SUPERSEDED_PATTERN" || true)
  else
    echo "  ERROR: Release ticket missing: compliance/pending-releases/RELEASE-TICKET-${REQ}.md"
    EXIT_CODE=1
  fi

  # devaudit-installer#955 — optional release-ticket field:
  #   - **Release intent:** deferred-to-next — <reason, PR #N closed unmerged>
  # Absent = no declared intent. Present = must be well-formed.
  if [ -n "$TICKET_FILE" ]; then
    INTENT_LINE=$(grep -m1 '^\- \*\*Release intent:\*\*' "$TICKET_FILE" 2>/dev/null || true)
    if [ -n "$INTENT_LINE" ]; then
      if printf '%s' "$INTENT_LINE" | grep -qE '^- \*\*Release intent:\*\* +deferred-to-next +(—|–|--|-) +[^[:space:]]'; then
        echo "  OK: Release intent is well-formed (deferred-to-next)"
      else
        echo "  ERROR: Release ticket has a malformed '**Release intent:**' — expected '- **Release intent:** deferred-to-next — <reason, PR #N closed unmerged>' (omit the line when there is no declared intent)"
        EXIT_CODE=1
      fi
    elif printf '%s' "${RTM_STATUS:-}" | grep -q "DEFERRED"; then
      # The ticket field is the sole declaration of deferral (#956); an RTM
      # DEFERRED row without it is a mismatch worth surfacing, not a failure.
      echo "  WARNING: RTM status is DEFERRED but the release ticket has no '**Release intent:** deferred-to-next' line — the ticket field is the sole declaration of deferral"
    fi
  fi

  BUNDLED_FILE=""
  for BUNDLED_PATTERN in \
    "compliance/pending-releases/BUNDLED-CHANGES-${REQ}.md" \
    "compliance/approved-releases/BUNDLED-CHANGES-${REQ}.md" \
    "compliance/superseded-releases/BUNDLED-CHANGES-${REQ}.md"; do
    BUNDLED_FILE=$(find_first_match "$BUNDLED_PATTERN" || true)
    [ -n "$BUNDLED_FILE" ] && break
  done
  if [ -n "$BUNDLED_FILE" ]; then
    echo "  OK: Bundled release evidence present: ${BUNDLED_FILE}"
    BUNDLED_MANIFEST=""
    for MANIFEST_PATTERN in \
      "compliance/pending-releases/BUNDLED-CHANGES-${REQ}.json" \
      "compliance/approved-releases/BUNDLED-CHANGES-${REQ}.json" \
      "compliance/superseded-releases/BUNDLED-CHANGES-${REQ}.json"; do
      BUNDLED_MANIFEST=$(find_first_match "$MANIFEST_PATTERN" || true)
      [ -n "$BUNDLED_MANIFEST" ] && break
    done
    if [ -n "$BUNDLED_MANIFEST" ]; then
      echo "  OK: Bundled release manifest present: ${BUNDLED_MANIFEST}"
    else
      echo "  ERROR: Bundled release evidence exists but BUNDLED-CHANGES-${REQ}.json is missing"
      EXIT_CODE=1
    fi
    if grep -q '^## Bundled Changes' "$BUNDLED_FILE"; then
      echo "  OK: Bundled release evidence has canonical heading"
    else
      echo "  ERROR: Bundled release evidence is missing '## Bundled Changes'"
      EXIT_CODE=1
    fi
    if ! require_bundled_fields \
      "$BUNDLED_FILE" \
      "Bundled release evidence" \
      "Core tracked release" \
      "Bundle manifest" \
      "Manifest hash" \
      "Absorbed predecessor releases" \
      "Absorbed non-release work" \
      "Why bundled here" \
      "Evidence impact" \
      "Reviewer impact" \
      "Security / risk impact" \
      "Reference"; then
      EXIT_CODE=1
    else
      echo "  OK: Bundled release evidence carries the required structured fields"
    fi
    if [ -n "$TICKET_FILE" ] && grep -qE '^## (Bundled Changes|Absorbed Predecessor Releases)' "$TICKET_FILE"; then
      echo "  OK: Release ticket documents bundled release context"
    else
      echo "  ERROR: Bundled release evidence exists but the release ticket is missing '## Bundled Changes' or '## Absorbed Predecessor Releases'"
      EXIT_CODE=1
    fi
    if [ -n "$TICKET_FILE" ]; then
      if ! require_bundled_fields \
        "$TICKET_FILE" \
        "Release ticket" \
        "Core tracked release" \
        "Absorbed predecessor releases" \
        "Absorbed non-release work" \
        "Why bundled here" \
        "Evidence impact" \
        "Reviewer impact" \
        "Security / risk impact" \
        "Reference"; then
        EXIT_CODE=1
      else
        echo "  OK: Release ticket carries the required bundled fields"
      fi
    fi
    if grep -q '^## Bundled Release Context' "compliance/evidence/$REQ/test-execution-summary.md" 2>/dev/null; then
      echo "  OK: test-execution-summary.md documents bundled release context"
    else
      echo "  ERROR: Bundled release evidence exists but test-execution-summary.md is missing '## Bundled Release Context'"
      EXIT_CODE=1
    fi
    if ! require_bundled_fields \
      "compliance/evidence/$REQ/test-execution-summary.md" \
      "test-execution-summary.md" \
      "Core tracked release" \
      "Absorbed predecessor releases" \
      "Absorbed non-release work" \
      "Why bundled here" \
      "Evidence impact" \
      "Reviewer impact" \
      "Security / risk impact" \
      "Reference"; then
      EXIT_CODE=1
    else
      echo "  OK: test-execution-summary.md carries the required bundled fields"
    fi
    if grep -q '^## Bundled Release Context' "compliance/evidence/$REQ/security-summary.md" 2>/dev/null; then
      echo "  OK: security-summary.md documents bundled release context"
    else
      echo "  ERROR: Bundled release evidence exists but security-summary.md is missing '## Bundled Release Context'"
      EXIT_CODE=1
    fi
    if ! require_bundled_fields \
      "compliance/evidence/$REQ/security-summary.md" \
      "security-summary.md" \
      "Core tracked release" \
      "Absorbed predecessor releases" \
      "Absorbed non-release work" \
      "Why bundled here" \
      "Evidence impact" \
      "Reviewer impact" \
      "Security / risk impact" \
      "Reference"; then
      EXIT_CODE=1
    else
      echo "  OK: security-summary.md carries the required bundled fields"
    fi
    if [ -f "compliance/evidence/$REQ/ai-use-note.md" ]; then
      if grep -q '^## Bundled Release Context' "compliance/evidence/$REQ/ai-use-note.md"; then
        echo "  OK: ai-use-note.md documents bundled release context"
      else
        echo "  ERROR: Bundled release evidence exists but ai-use-note.md is missing '## Bundled Release Context'"
        EXIT_CODE=1
      fi
      if ! require_bundled_fields \
        "compliance/evidence/$REQ/ai-use-note.md" \
        "ai-use-note.md" \
        "Core tracked release" \
        "Absorbed predecessor releases" \
        "Absorbed non-release work" \
        "Why bundled here" \
        "Evidence impact" \
        "Reviewer impact" \
        "Security / risk impact" \
        "Reference"; then
        EXIT_CODE=1
      else
        echo "  OK: ai-use-note.md carries the required bundled fields"
      fi
    fi
  fi

  # DevAudit-Installer#1395 — HIGH risk: a test design technique for every AC, and an environment and data
  # readiness section. A column or section that is absent is a warning (a REQ planned before the template had it);
  # a technique that is blank or unknown is an error.
  if printf '%s' "$(markdown_table_cell compliance/RTM.md "$REQ" Risk REQ-ID/ID Risk 2>/dev/null || true)" | grep -qiE 'HIGH'; then
    TS="compliance/evidence/$REQ/test-scope.md"
    if [ -f "$TS" ]; then
      TECH_RESULT="$(awk -F'|' '
        function trim(x) { gsub(/^[ \t]+|[ \t]+$/, "", x); return x }
        /^\|/ {
          if (!intable) {
            c = 0
            for (i = 2; i < NF; i++) if (tolower(trim($i)) == "technique") c = i
            h = tolower(trim($2)); if (c > 0 && h == "ac") { intable = 1; found = 1 }
            next
          }
          if ($0 ~ /^\|[-: |]+\|?$/) next
          id = trim($2)
          if (id ~ /^AC[0-9]+/) {
            t = tolower(trim($c))
            if (t !~ /^(equivalence|boundary|state|decision|error guessing|risk|n\/a)/) bad = bad (bad == "" ? "" : ", ") id
          }
          next
        }
        { intable = 0 }
        END { if (!found) print "ABSENT"; else if (bad != "") print "BAD " bad; else print "OK" }
      ' "$TS")"
      case "$TECH_RESULT" in
        OK) echo "  OK: every AC in test-scope.md has a test design technique (HIGH risk)" ;;
        BAD*) echo "  ERROR: HIGH-risk $REQ: no valid test design technique for ${TECH_RESULT#BAD } in $TS (equivalence partitioning, boundary values, state transition, decision table, error guessing, risk-based, or n/a — <reason>)"; EXIT_CODE=1 ;;
        *) echo "  WARNING: HIGH-risk $REQ: $TS has no Technique column per AC (DevAudit-Installer#1395); add it from the Implementation Plan template" ;;
      esac
    fi
    TES="compliance/evidence/$REQ/test-execution-summary.md"
    if [ -f "$TES" ] && ! grep -qi '^## Environment and data readiness' "$TES"; then
      echo "  WARNING: HIGH-risk $REQ: $TES has no '## Environment and data readiness' section (DevAudit-Installer#1395; references/readiness-record.md.template)"
    fi
  fi

  # Check implementation-plan.md for MEDIUM/HIGH risk (check RTM for risk level)
  RTM_RISK="$(markdown_table_cell \
    compliance/RTM.md "$REQ" Risk REQ-ID/ID Risk 2>/dev/null || true)"
  if printf '%s' "$RTM_RISK" | grep -qiE 'MEDIUM|HIGH'; then
    if [ ! -f "compliance/evidence/$REQ/implementation-plan.md" ]; then
      echo "  ERROR: Implementation plan missing for MEDIUM/HIGH risk: compliance/evidence/$REQ/implementation-plan.md"
      EXIT_CODE=1
    else
      echo "  OK: implementation-plan.md exists (MEDIUM/HIGH risk)"
    fi

    # Check AI prompt log for MEDIUM/HIGH with AI involvement
    if [ -f "compliance/evidence/$REQ/ai-use-note.md" ] && [ ! -f "compliance/evidence/$REQ/ai-prompts.md" ]; then
      echo "  WARNING: AI use noted but ai-prompts.md missing for MEDIUM/HIGH risk"
    fi
  fi

  # Human UAT pack (DevAudit-Installer#1198): required per `uat.human_pack`
  # (#1215; default: MEDIUM and above). The briefing and the procedure must
  # be written (no REPLACE markers left) and the procedure must account for
  # every AC id from srs-alignment.md (or, failing that, the implementation
  # plan): a step row or a row in its "not testable by a human" table.
  # `uat.human_pack` (DevAudit-Installer#1215): risk (default: MEDIUM and above),
  # always, or never.
  UAT_PACK_MODE=risk
  if [ -f sdlc-config.json ] && command -v jq >/dev/null 2>&1; then
    UAT_PACK_MODE="$(jq -r '.uat.human_pack // "risk"' sdlc-config.json 2>/dev/null || echo risk)"
  fi
  case "$UAT_PACK_MODE" in
    risk|always|never) ;;
    *)
      echo "  WARNING: uat.human_pack is \"$UAT_PACK_MODE\"; expected risk, always or never — using risk (DevAudit-Installer#1227)"
      UAT_PACK_MODE=risk
      ;;
  esac
  UAT_REQUIRED=false
  case "$UAT_PACK_MODE" in
    always) UAT_REQUIRED=true ;;
    never) ;;
    *)
      if printf '%s' "$RTM_RISK" | grep -qiE 'MEDIUM|HIGH|CRITICAL'; then
        UAT_REQUIRED=true
      elif [ -z "$RTM_RISK" ] && [ "$REQ_TERMINAL" = "false" ]; then
        echo "  WARNING: no Risk value for $REQ in compliance/RTM.md; UAT pack requirement not evaluated (set the Risk cell, or uat.human_pack: always|never)"
      fi
      ;;
  esac
  [ "$REQ_TERMINAL" = "true" ] && UAT_REQUIRED=false
  # DevAudit-Installer#1226: a declared bundle has one UAT, so its pack lives on
  # the core; a co_tracked member of a live bundle needs none of its own.
  if [ "$UAT_REQUIRED" = "true" ] && [ -f "$SCRIPT_DIR/resolve-bundle-release.sh" ]; then
    UAT_CORE="$(bash "$SCRIPT_DIR/resolve-bundle-release.sh" "$REQ" 2>/dev/null || echo "$REQ")"
    if [ -n "$UAT_CORE" ] && [ "$UAT_CORE" != "$REQ" ]; then
      echo "  INFO: $REQ is a co_tracked member of $UAT_CORE; its UAT pack is the bundle's, on $UAT_CORE"
      UAT_REQUIRED=false
    fi
  fi
  if [ "$UAT_REQUIRED" = "true" ]; then
    for UAT_FILE in uat-briefing.md uat-test-procedure.md; do
      if [ ! -f "compliance/evidence/$REQ/$UAT_FILE" ]; then
        echo "  ERROR: UAT pack incomplete: compliance/evidence/$REQ/$UAT_FILE is missing (templates in the sdlc-implementer skill's references/)"
        EXIT_CODE=1
      elif strip_html_comments "compliance/evidence/$REQ/$UAT_FILE" | grep -q 'REPLACE'; then
        echo "  ERROR: compliance/evidence/$REQ/$UAT_FILE still has REPLACE markers"
        EXIT_CODE=1
      else
        echo "  OK: $UAT_FILE written"
      fi
    done
    AC_SOURCE=""
    for CANDIDATE in "compliance/evidence/$REQ/srs-alignment.md" "compliance/evidence/$REQ/implementation-plan.md"; do
      if [ -f "$CANDIDATE" ] && grep -qE '^\| *AC[0-9]+ *\|' "$CANDIDATE"; then AC_SOURCE="$CANDIDATE"; break; fi
    done
    if [ -n "$AC_SOURCE" ] && [ -f "compliance/evidence/$REQ/uat-test-procedure.md" ]; then
      UAT_MISSING=""
      for AC_ID in $(grep -oE '^\| *AC[0-9]+ *\|' "$AC_SOURCE" | grep -oE 'AC[0-9]+' | sort -u); do
        if ! grep -qE "(^|[^A-Za-z0-9])${AC_ID}([^0-9]|$)" "compliance/evidence/$REQ/uat-test-procedure.md"; then
          UAT_MISSING="$UAT_MISSING $AC_ID"
        fi
      done
      if [ -n "$UAT_MISSING" ]; then
        echo "  ERROR: uat-test-procedure.md has no step or not-testable row for:${UAT_MISSING} (ACs from $AC_SOURCE)"
        EXIT_CODE=1
      else
        echo "  OK: uat-test-procedure.md accounts for every AC in $AC_SOURCE"
      fi
    fi
  fi

  # UAT execution record front matter (DevAudit-Installer#1246). The record
  # opens with YAML front matter that says who executed the run:
  # `execution_mode` manual (a tester) or agent_executed (the agent, reviewed
  # by a human; `uat.mode: auto`), `executed_by`, `tested_sha`. The portal
  # reads it from the first bytes of the file. It describes the run that
  # happened, so it is not compared with the `uat.mode` setting, which can
  # change after a run. A record without it (written before #1246) reads as
  # manual. For an agent-executed run, `executed_by` must name the agent and
  # every evidence file the record names must exist under
  # compliance/evidence/$REQ/uat/.
  UAT_MODE_CFG=manual
  if [ -f sdlc-config.json ] && command -v jq >/dev/null 2>&1; then
    UAT_MODE_CFG="$(jq -r '.uat.mode // "manual"' sdlc-config.json 2>/dev/null || echo manual)"
  fi
  case "$UAT_MODE_CFG" in
    manual|auto) ;;
    *) echo "  WARNING: uat.mode is \"$UAT_MODE_CFG\"; expected manual or auto — using manual (DevAudit-Installer#1246)" ;;
  esac
  UAT_RECORD="compliance/evidence/$REQ/uat-execution-record.md"
  if [ -f "$UAT_RECORD" ] && [ "$REQ_TERMINAL" != "true" ]; then
    if [ "$(head -n 1 "$UAT_RECORD" | tr -d '\r')" = "---" ]; then
      UAT_FM="$(sed -n '2,/^---[[:space:]]*$/p' "$UAT_RECORD" | tr -d '\r')"
      UAT_EXEC_MODE="$(printf '%s\n' "$UAT_FM" | sed -n 's/^execution_mode:[[:space:]]*//p' | head -n 1 | sed 's/[[:space:]]*$//')"
      UAT_EXEC_BY="$(printf '%s\n' "$UAT_FM" | sed -n 's/^executed_by:[[:space:]]*//p' | head -n 1 | sed 's/[[:space:]]*$//')"
      case "$UAT_EXEC_MODE" in
        manual)
          echo "  OK: uat-execution-record.md execution_mode: manual"
          ;;
        agent_executed)
          if [ -z "$UAT_EXEC_BY" ] || [ "$UAT_EXEC_BY" = "REPLACE" ]; then
            echo "  ERROR: uat-execution-record.md is agent_executed but executed_by does not name the agent and its version"
            EXIT_CODE=1
          else
            echo "  OK: uat-execution-record.md execution_mode: agent_executed by $UAT_EXEC_BY"
          fi
          UAT_EV_MISSING=""
          for UAT_EV in $(grep -oE 'REQ-[A-Za-z0-9-]*AC[0-9]+-[A-Za-z0-9._-]+\.(png|jpe?g|webp|txt|html)' "$UAT_RECORD" | sort -u); do
            [ -f "compliance/evidence/$REQ/uat/$UAT_EV" ] || UAT_EV_MISSING="$UAT_EV_MISSING $UAT_EV"
          done
          if [ -n "$UAT_EV_MISSING" ]; then
            echo "  ERROR: uat-execution-record.md names evidence files that are not in compliance/evidence/$REQ/uat/:${UAT_EV_MISSING}"
            EXIT_CODE=1
          fi
          ;;
        *)
          echo "  ERROR: uat-execution-record.md front matter execution_mode is \"$UAT_EXEC_MODE\"; expected manual or agent_executed"
          EXIT_CODE=1
          ;;
      esac
    else
      echo "  INFO: uat-execution-record.md has no front matter; read as a manual run"
    fi
  fi

  # Check ai-use-note.md is machine-parseable by the portal's AI Contributors
  # panel (devaudit#799) — the panel expects YAML frontmatter (an
  # `ai_contributors:` key), a legacy `AI Tool Used: <tool>` line, or a
  # `**Tool:**` bold field (the portal's parser was widened in devaudit#799
  # to accept narrative-prose notes carrying that one field — see Step 5's
  # "Non-negotiable, regardless of format" note, devaudit-installer#653). A
  # note with none of these renders fine in the evidence list but fails to
  # parse into structured contributor data, exactly as happened on
  # example-app REQ-098 and REQ-095. Applies regardless of risk tier,
  # since ai-use-note.md is created whenever AI was involved, not just for
  # MEDIUM/HIGH.
  if [ -f "compliance/evidence/$REQ/ai-use-note.md" ] \
     && ! grep -qE '^ai_contributors:|AI Tool Used:|\*\*Tool:\*\*' "compliance/evidence/$REQ/ai-use-note.md"; then
    echo "  WARNING: ai-use-note.md has no YAML frontmatter (ai_contributors:), legacy 'AI Tool Used:' line, or '**Tool:**' field — the portal's AI Contributors panel will fail to parse it (devaudit#799)"
  fi

  # DevAudit-Installer#1301 — presence. An AI agent wrote this REQ's commits, so the AI Contributors panel of the
  # release needs ai-use-note.md. "If AI was used" is not the author's call when the commits carry the agent's own
  # sentinel or co-author trailer. A REQ already released is not re-checked (its evidence cannot change in this PR).
  if [ "$AI_USE_NOTE_MODE" != off ] && [ "$REQ_TERMINAL" != true ] \
     && [ ! -f "compliance/evidence/$REQ/ai-use-note.md" ] && req_has_ai_commits "$REQ"; then
    if [ "$AI_USE_NOTE_MODE" = required ]; then
      echo "  ERROR: $REQ has commits written by an AI agent (Sdlc-Implementer-Sentinel or an AI Co-Authored-By trailer) but compliance/evidence/$REQ/ai-use-note.md is missing (ai_use_note: required). Write it (tool, model, session, commits, human reviewer) before the release PR."
      EXIT_CODE=1
    else
      echo "  WARNING: $REQ has commits written by an AI agent (Sdlc-Implementer-Sentinel or an AI Co-Authored-By trailer) but compliance/evidence/$REQ/ai-use-note.md is missing; the release page will show \"No AI use note uploaded\". Set ai_use_note to required in sdlc-config.json to fail instead."
    fi
  fi

  # Check E2E coverage matches what implementation-plan.md scoped
  # (devaudit-installer#578). A plan can name Playwright/E2E as the
  # verification method for a surface and ship zero of it — a stale,
  # unrelated Playwright run (or a --no-verify bypass of the pre-push hook)
  # would otherwise let this reach Stage 3 evidence compilation unnoticed,
  # exactly as happened on example-app REQ-095. This is the CI-side
  # mirror of sdlc-implementer Phase 2 step 5b's plan <-> spec cross-check,
  # catching any path that skips the husky hook.
  # A plan carrying `@e2e-deferred: <rationale>` (Implementation_Plan_TEMPLATE.md's
  # documented negative-case annotation) has already answered the "is E2E
  # needed" question — skip the verification-method scan entirely rather
  # than stripping just the annotation line, since the template's own §4
  # heading ("## 4. E2E test coverage") and boilerplate prose also contain
  # the bare word "e2e" and would otherwise still trip \be2e\b
  # (devaudit-installer#745).
  if [ -f "compliance/evidence/$REQ/implementation-plan.md" ] \
     && ! grep -qiE '@e2e-deferred' "compliance/evidence/$REQ/implementation-plan.md" \
     && grep -qiE 'playwright|end-to-end|\be2e\b' "compliance/evidence/$REQ/implementation-plan.md"; then
    if grep -rlE "@requirement $REQ|tagTest\(['\"]${REQ}['\"]" e2e/ --include="*.spec.ts" >/dev/null 2>&1; then
      echo "  OK: implementation-plan.md names Playwright/E2E coverage and a spec tags $REQ"
    else
      echo "  ERROR: implementation-plan.md names Playwright/E2E as a verification method for $REQ, but no spec under e2e/ tags it (tagTest('$REQ', ...) / @requirement $REQ). Write and run the planned coverage via e2e-test-engineer."
      EXIT_CODE=1
    fi
  fi

  echo ""
done

# Check that RTM was updated in this PR
if git diff --name-only "$BASE_BRANCH"...HEAD | grep -q 'compliance/RTM.md'; then
  echo "OK: compliance/RTM.md was updated in this PR"
else
  echo "WARNING: compliance/RTM.md was not modified in this PR"
fi

echo ""
if [ $EXIT_CODE -eq 0 ]; then
  echo "=== All compliance artifact checks passed ==="
else
  echo "=== FAILED: Missing required compliance artifacts ==="
fi

exit $EXIT_CODE
