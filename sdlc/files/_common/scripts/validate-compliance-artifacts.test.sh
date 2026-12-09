#!/usr/bin/env bash
# validate-compliance-artifacts.test.sh — fixture-based tests for #232
# hardenings (regex tightening, no-RTM-row skip, SUPERSEDED handling).
#
# Builds a throwaway git repo per case, populates compliance/ files,
# runs validate-compliance-artifacts.sh against it, asserts on the exit
# code and selected log lines.
#
# Usage:
#   ./scripts/validate-compliance-artifacts.test.sh
#
# The script is hermetic: it does NOT touch the host repo; everything
# runs inside a mktemp'd directory that's torn down at the end. Suitable
# for CI invocation, no extra deps beyond bash + git + grep.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
VALIDATOR="$SCRIPT_DIR/validate-compliance-artifacts.sh"
[ -x "$VALIDATOR" ] || chmod +x "$VALIDATOR"

PASS=0
FAIL=0

# --- helpers ---

# Build a fresh git fixture under $1 and cd into it. Initial commit on
# a `base` branch, then a single feature commit on `feature` whose body
# the caller seeds via the second argument.
make_fixture() {
  local dir="$1" feat_msg="$2"
  rm -rf "$dir"
  mkdir -p "$dir"
  cd "$dir"
  git init -q --initial-branch=base
  git config user.email "test@example.com"
  git config user.name "test"
  mkdir -p compliance/pending-releases compliance/approved-releases compliance/superseded-releases compliance/evidence
  printf '# RTM\n\n| ID | Description | Status |\n| --- | --- | --- |\n' > compliance/RTM.md
  git add . && git commit -q -m "init"
  git checkout -q -b feature
  echo "feature change" > feature.txt
  git add . && git commit -q -m "feat: feature commit

$feat_msg"
}

# Run the validator against the current fixture's HEAD vs base. Captures
# stdout to $OUT_FILE and exit code to $EXIT_CODE_VAR.
run_validator() {
  set +e
  OUT_FILE=$(mktemp)
  bash "$VALIDATOR" base > "$OUT_FILE" 2>&1
  LAST_EXIT=$?
  set -e
}

assert_grep() {
  local desc="$1" pattern="$2" want_match="$3"
  if grep -qE "$pattern" "$OUT_FILE"; then
    found=1
  else
    found=0
  fi
  if [ "$found" = "$want_match" ]; then
    echo "  PASS: $desc"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: $desc (want match=$want_match, got=$found, pattern=$pattern)"
    echo "  --- output ---"
    sed 's/^/  /' "$OUT_FILE"
    echo "  ---"
    FAIL=$((FAIL + 1))
  fi
}

assert_exit() {
  local desc="$1" want="$2"
  if [ "$LAST_EXIT" = "$want" ]; then
    echo "  PASS: $desc (exit=$LAST_EXIT)"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: $desc (want=$want, got=$LAST_EXIT)"
    echo "  --- output ---"
    sed 's/^/  /' "$OUT_FILE"
    echo "  ---"
    FAIL=$((FAIL + 1))
  fi
}

WORKDIR=$(mktemp -d -t validate-compliance-test-XXXX)
trap 'rm -rf "$WORKDIR"' EXIT

# --- case 1: REQ-0XX placeholder is ignored (\d{3,} regex) ---

echo "Case 1: REQ-0XX placeholder doesn't create phantom REQ-0"
make_fixture "$WORKDIR/case1" "Ref: REQ-0XX/test-scope.md (placeholder for sub-REQs)"
run_validator
assert_grep "no phantom REQ-0 surfaced" '^Requirements found in PR commits: REQ-0\b' 0
assert_grep "skip-validation message present" 'No REQ-XXX references found' 1
assert_exit "validator exits 0 on placeholder-only commit body" 0
cd "$WORKDIR"

# --- case 2: REQ-099 mentioned but absent from RTM → INFO + skip ---

echo "Case 2: forward-reference REQ skipped when RTM row absent"
make_fixture "$WORKDIR/case2" "Ref: REQ-099 (this is a forward-reference, no RTM row)"
run_validator
assert_grep "INFO line emitted for forward-reference" 'INFO: REQ-099 is referenced.*no RTM row' 1
assert_grep "no ERROR for missing evidence dir" 'ERROR: Evidence directory missing.*REQ-099' 0
assert_exit "validator exits 0 when only forward-references present" 0
cd "$WORKDIR"

# --- case 3: SUPERSEDED RTM status is accepted ---

echo "Case 3: SUPERSEDED RTM status passes"
make_fixture "$WORKDIR/case3" "Ref: REQ-030"
# RTM with SUPERSEDED status; full evidence + ticket present
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-030 | Replaced by REQ-031 | SUPERSEDED by REQ-031 |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-030
echo "scope" > compliance/evidence/REQ-030/test-scope.md
echo "plan" > compliance/evidence/REQ-030/test-plan.md
echo "summary" > compliance/evidence/REQ-030/test-execution-summary.md
touch compliance/pending-releases/RELEASE-TICKET-REQ-030.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "RTM SUPERSEDED accepted" 'OK: RTM status is SUPERSEDED' 1
assert_exit "validator exits 0 with SUPERSEDED RTM status" 0
cd "$WORKDIR"

# --- case 4: SUPERSEDED ticket location is accepted ---

echo "Case 4: superseded-releases/ ticket location accepted"
make_fixture "$WORKDIR/case4" "Ref: REQ-031"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-031 | Successor of REQ-030 | SUPERSEDED by REQ-032 |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-031
echo "scope" > compliance/evidence/REQ-031/test-scope.md
echo "plan" > compliance/evidence/REQ-031/test-plan.md
echo "summary" > compliance/evidence/REQ-031/test-execution-summary.md
# Only the superseded location — neither pending- nor approved-releases.
touch compliance/superseded-releases/RELEASE-TICKET-REQ-031.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "ticket in superseded-releases/ accepted" 'OK: Release ticket exists' 1
assert_grep "no missing-ticket ERROR" 'ERROR: Release ticket missing' 0
assert_exit "validator exits 0 with SUPERSEDED ticket location" 0
cd "$WORKDIR"

# --- case 7: duplicate ticket in pending + approved → ERROR + exit 1 ---
#
# Regression for devaudit-installer#193: a stale pending copy left behind
# after close-out (carried back by a stale-branch merge) must be caught
# here with an actionable message, not silently pass and poison the
# evidence-completeness gate downstream (#192).

echo "Case 7: duplicate ticket in pending + approved directories fails"
make_fixture "$WORKDIR/case7" "Ref: REQ-077"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-077 | Duplicate ticket test | TESTED - PENDING SIGN-OFF |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-077
echo "scope" > compliance/evidence/REQ-077/test-scope.md
echo "plan" > compliance/evidence/REQ-077/test-plan.md
echo "summary" > compliance/evidence/REQ-077/test-execution-summary.md
# Ticket in BOTH pending and approved — the duplicate
touch compliance/pending-releases/RELEASE-TICKET-REQ-077.md
touch compliance/approved-releases/RELEASE-TICKET-REQ-077.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "duplicate-ticket ERROR emitted" 'ERROR: RELEASE-TICKET-REQ-077 exists in more than one release directory' 1
assert_grep "no OK for duplicate ticket" 'OK: Release ticket exists' 0
assert_exit "validator exits 1 on duplicate ticket" 1
cd "$WORKDIR"

# --- case 5: bare-filename reference resolves to file at depth ≥2 ---
#
# Regression for the broken `compgen -G "**/$TF"` search: bash globstar
# is off by default, so `**` only matched depth-1 paths. A test plan
# referencing a bare filename (e.g. `inventory-service.list-by-kind.test.ts`)
# whose actual file lived at `__tests__/services/...` was reported as
# missing even though it existed. Fix uses `find -name` instead.

echo "Case 5: bare-filename reference resolves to depth-2 test file"
make_fixture "$WORKDIR/case5" "Ref: REQ-200"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-200 | Bare-filename ref test | IN PROGRESS |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-200
echo "scope" > compliance/evidence/REQ-200/test-scope.md
# Plan references the file by BARE filename (no directory prefix).
{
  echo '# Test Plan — REQ-200'
  echo
  echo '| AC | Test | Notes |'
  echo '| --- | --- | --- |'
  echo '| AC1 | `foo-service.list-by-kind.test.ts` | unit test |'
} > compliance/evidence/REQ-200/test-plan.md
# Actual test file lives at depth 2.
mkdir -p __tests__/services
echo "// stub" > __tests__/services/foo-service.list-by-kind.test.ts
echo "summary" > compliance/evidence/REQ-200/test-execution-summary.md
touch compliance/pending-releases/RELEASE-TICKET-REQ-200.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "depth-2 bare filename resolved" 'OK: All test files referenced in test-plan.md exist' 1
assert_grep "no missing-test ERROR" 'ERROR: Test file referenced in test-plan.md not found' 0
assert_exit "validator exits 0 with depth-2 bare-filename reference" 0
cd "$WORKDIR"

# --- case 6: a future REQ mentioned only in commit prose is ignored ---
# Regression for the consumer REQ-002 false positive: scraping the whole
# commit body pulled in `REQ-002` from "target close: REQ-002" and then
# ERRORed on its missing evidence dir even though REQ-002 hadn't started.
# Only `[REQ-XXX]` subject tags and `Ref:` lines count as under-change.
echo "Case 6: future REQ mentioned only in prose is not validated"
make_fixture "$WORKDIR/case6" "Implements the access-control boundary.

Dependency advisories accepted under R-001; target close: REQ-002.

Ref: REQ-001"
# REQ-002 HAS an RTM row (the trap) but no evidence dir; REQ-001 is the real
# Ref but has no RTM row, so it INFO-skips. Old code would ERROR on REQ-002.
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-002 | Dependency hardening (not started) | PLANNED |'
} > compliance/RTM.md
git add . && git commit -q -m "chore: seed RTM with future REQ-002 row"
run_validator
assert_grep "REQ-002 not pulled in from prose" 'Requirements found in PR commits:.*REQ-002' 0
assert_grep "no evidence-dir ERROR for prose-only REQ-002" 'ERROR: Evidence directory missing.*REQ-002' 0
assert_exit "validator exits 0 when future REQ is only prose-mentioned" 0
cd "$WORKDIR"

# --- case 8: tracked REQ without test-execution-summary fails ---
#
# Regression for devaudit-installer#341: tracked releases must not pass
# validation without the per-release test report that satisfies the
# portal's Test Reports gate.

echo "Case 8: tracked REQ missing test-execution-summary fails"
make_fixture "$WORKDIR/case8" "Ref: REQ-341"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-341 | Missing test summary | TESTED - PENDING SIGN-OFF |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-341
echo "scope" > compliance/evidence/REQ-341/test-scope.md
echo "plan" > compliance/evidence/REQ-341/test-plan.md
touch compliance/pending-releases/RELEASE-TICKET-REQ-341.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "missing-summary ERROR emitted" 'ERROR: Test execution summary missing: compliance/evidence/REQ-341/test-execution-summary.md' 1
assert_exit "validator exits 1 when tracked REQ lacks test-execution-summary" 1
cd "$WORKDIR"

# --- summary ---

# --- case 9: bundled release context missing from canonical artefacts fails ---
echo "Case 9: bundled release artefacts without context headings fail"
make_fixture "$WORKDIR/case9" "Ref: REQ-344"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-344 | Bundled release context missing | TESTED - PENDING SIGN-OFF |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-344
echo "scope" > compliance/evidence/REQ-344/test-scope.md
echo "plan" > compliance/evidence/REQ-344/test-plan.md
echo "summary" > compliance/evidence/REQ-344/test-execution-summary.md
echo "security" > compliance/evidence/REQ-344/security-summary.md
echo "ai note" > compliance/evidence/REQ-344/ai-use-note.md
cat > compliance/pending-releases/RELEASE-TICKET-REQ-344.md <<'EOF'
# Release Ticket — REQ-344

## Summary
Tracked release without bundle section.
EOF
echo "## Bundled Changes" > compliance/pending-releases/BUNDLED-CHANGES-REQ-344.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "missing bundled manifest is reported" "ERROR: Bundled release evidence exists but BUNDLED-CHANGES-REQ-344.json is missing" 1
assert_grep "missing structured fields on bundled evidence are reported" "ERROR: Bundled release evidence is missing bundled field '\\*\\*Core tracked release:\\*\\*'" 1
assert_grep "missing structured fields on ticket are reported" "ERROR: Release ticket is missing bundled field '\\*\\*Core tracked release:\\*\\*'" 1
assert_grep "missing bundled section on ticket is reported" "ERROR: Bundled release evidence exists but the release ticket is missing" 1
assert_grep "missing bundled section on summary is reported" "ERROR: Bundled release evidence exists but test-execution-summary.md is missing" 1
assert_grep "missing bundled section on security summary is reported" "ERROR: Bundled release evidence exists but security-summary.md is missing" 1
assert_grep "missing bundled section on ai note is reported" "ERROR: Bundled release evidence exists but ai-use-note.md is missing" 1
assert_exit "validator exits 1 when bundled artefacts lack required headings" 1
cd "$WORKDIR"

# --- case 10: bundled release context present in canonical artefacts passes ---
echo "Case 10: bundled release artefacts with context headings pass"
make_fixture "$WORKDIR/case10" "Ref: REQ-345"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-345 | Bundled release context present | TESTED - PENDING SIGN-OFF |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-345
echo "scope" > compliance/evidence/REQ-345/test-scope.md
echo "plan" > compliance/evidence/REQ-345/test-plan.md
cat > compliance/evidence/REQ-345/test-execution-summary.md <<'EOF'
# Test Execution Summary — REQ-345

## Bundled Release Context
- **Core tracked release:** REQ-345
- **Absorbed predecessor releases:** None
- **Absorbed non-release work:** housekeeping syncs only
- **Why bundled here:** housekeeping consolidation
- **Evidence impact:** core REQ proof unchanged; gate evidence covers full develop state
- **Reviewer impact:** reviewer is approving the tracked REQ plus absorbed housekeeping context
- **Security / risk impact:** None beyond core REQ
- **Reference:** compliance/pending-releases/BUNDLED-CHANGES-REQ-345.md
EOF
cat > compliance/evidence/REQ-345/security-summary.md <<'EOF'
# Security Summary — REQ-345

## Bundled Release Context
- **Core tracked release:** REQ-345
- **Absorbed predecessor releases:** None
- **Absorbed non-release work:** housekeeping syncs only
- **Why bundled here:** housekeeping consolidation
- **Evidence impact:** no extra security evidence beyond the shared gate outputs
- **Reviewer impact:** reviewer should treat the shared gate results as covering the absorbed housekeeping work too
- **Security / risk impact:** None beyond core REQ
- **Reference:** compliance/pending-releases/BUNDLED-CHANGES-REQ-345.md
EOF
cat > compliance/evidence/REQ-345/ai-use-note.md <<'EOF'
# AI Use Record — REQ-345

## Bundled Release Context
- **Core tracked release:** REQ-345
- **Absorbed predecessor releases:** None
- **Absorbed non-release work:** housekeeping syncs only
- **Why bundled here:** housekeeping consolidation
- **Evidence impact:** no AI-generated evidence split beyond the shared bundle context
- **Reviewer impact:** reviewer should read the bundle note as part of the approval scope
- **Security / risk impact:** None beyond core REQ
- **Reference:** compliance/pending-releases/BUNDLED-CHANGES-REQ-345.md
EOF
cat > compliance/pending-releases/RELEASE-TICKET-REQ-345.md <<'EOF'
# Release Ticket — REQ-345

## Summary
Tracked release with bundle section.

## Bundled Changes
- **Core tracked release:** REQ-345
- **Absorbed predecessor releases:** None
- **Absorbed non-release work:** housekeeping syncs only
- **Why bundled here:** housekeeping consolidation
- **Evidence impact:** gate evidence and release reports include the absorbed housekeeping changes
- **Reviewer impact:** approval scope is the tracked REQ plus the absorbed housekeeping context
- **Security / risk impact:** None beyond core REQ
- **Reference:** compliance/pending-releases/BUNDLED-CHANGES-REQ-345.md
EOF
cat > compliance/pending-releases/BUNDLED-CHANGES-REQ-345.md <<'EOF'
## Bundled Changes

- **Core tracked release:** `REQ-345`
- **Bundle manifest:** `BUNDLED-CHANGES-REQ-345.json`
- **Manifest hash:** `sha256:test-bundle-hash`
- **Absorbed predecessor releases:** None
- **Absorbed non-release work:** housekeeping syncs only
- **Why bundled here:** housekeeping consolidation
- **Evidence impact:** gate evidence and release reports include the absorbed housekeeping changes
- **Reviewer impact:** approval scope is the tracked REQ plus the absorbed housekeeping context
- **Security / risk impact:** None beyond core REQ
- **Reference:** commit range `abc123..HEAD`

### Absorbed Non-Release Work

- `abc123` chore: sync templates
EOF
cat > compliance/pending-releases/BUNDLED-CHANGES-REQ-345.json <<'EOF'
{
  "schemaVersion": 1,
  "approvalRelease": { "version": "REQ-345" },
  "coreRelease": { "version": "REQ-345" },
  "members": [],
  "nonReleaseWorkItems": [],
  "manifestHash": "sha256:test-bundle-hash"
}
EOF
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "bundled manifest accepted" "OK: Bundled release manifest present: compliance/pending-releases/BUNDLED-CHANGES-REQ-345.json" 1
assert_grep "bundled ticket section accepted" "OK: Release ticket documents bundled release context" 1
assert_grep "bundled test summary section accepted" "OK: test-execution-summary.md documents bundled release context" 1
assert_grep "bundled security summary section accepted" "OK: security-summary.md documents bundled release context" 1
assert_grep "bundled ai note section accepted" "OK: ai-use-note.md documents bundled release context" 1
assert_grep "structured bundled evidence accepted" "OK: Bundled release evidence carries the required structured fields" 1
assert_exit "validator exits 0 when bundled artefacts carry required headings" 0
cd "$WORKDIR"

# --- case 11: prose-only ai-use-note.md triggers a portal-parseability warning ---
#
# Regression for devaudit#799: the portal's AI Contributors panel expects
# YAML frontmatter (ai_contributors:) or a legacy "AI Tool Used: <tool>"
# line. A note with neither renders fine in the evidence list but fails
# to parse into structured contributor data — as happened for real on
# example-app REQ-098 and REQ-095, neither of which had either
# marker.

echo "Case 11: prose-only ai-use-note.md triggers a portal-parseability warning"
make_fixture "$WORKDIR/case11" "Ref: REQ-350"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-350 | Prose-only AI note | TESTED - PENDING SIGN-OFF |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-350
cat > compliance/evidence/REQ-350/ai-use-note.md <<'EOF'
# REQ-350 — AI use note

## What the AI did

- Implemented the feature end to end.
EOF
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "prose-only note flagged" "WARNING: ai-use-note.md has no YAML frontmatter \(ai_contributors:\), legacy 'AI Tool Used:' line, or '\*\*Tool:\*\*' field" 1
cd "$WORKDIR"

# --- case 12: ai-use-note.md with YAML frontmatter is accepted silently ---

echo "Case 12: ai-use-note.md with YAML frontmatter is accepted silently"
make_fixture "$WORKDIR/case12" "Ref: REQ-351"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-351 | Structured AI note | TESTED - PENDING SIGN-OFF |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-351
cat > compliance/evidence/REQ-351/ai-use-note.md <<'EOF'
---
ai_contributors:
  - tool: "Claude Sonnet 5"
    version: "claude-sonnet-5"
    session_id: "abc123"
    date_range: "2026-08-01 to 2026-08-01"
    commits: ["abc1234"]
---

# AI Use Record — REQ-351

## Summary
Implemented the feature end to end.
EOF
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "structured note not flagged" "WARNING: ai-use-note.md has no YAML frontmatter" 0
cd "$WORKDIR"

# --- case 13: prose ai-use-note.md with a **Tool:** field is accepted silently ---
#
# Regression for devaudit-installer#653 / devaudit#799: the portal's parser
# was widened to accept a "**Tool:**" bold field in an otherwise free-form
# note, not just YAML frontmatter or the legacy line. This check must not
# flag notes that use the format Step 5 now explicitly requires.

echo "Case 13: prose ai-use-note.md with a **Tool:** field is accepted silently"
make_fixture "$WORKDIR/case13" "Ref: REQ-352"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-352 | Prose AI note with Tool field | TESTED - PENDING SIGN-OFF |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-352
cat > compliance/evidence/REQ-352/ai-use-note.md <<'EOF'
# REQ-352 — AI use note

**Tool:** Claude Code
**Model:** claude-sonnet-5

## What the AI did

- Implemented the feature end to end.
EOF
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "prose note with Tool field not flagged" "WARNING: ai-use-note.md has no YAML frontmatter" 0
cd "$WORKDIR"

# --- case 14: @e2e-deferred annotation must not trip the E2E-named-in-plan check ---
#
# Regression for devaudit-installer#745: \be2e\b matched inside the literal
# "@e2e-deferred:" annotation (@ and - are non-word chars, so \b is satisfied
# on both sides of "e2e"), so a plan that correctly followed
# Implementation_Plan_TEMPLATE.md's documented negative-case convention was
# treated as if it named Playwright/E2E as a verification method, then
# ERRORed for having no tagged e2e/ spec — penalizing the exact thing the
# template asks for.

echo "Case 14: @e2e-deferred annotation is not mistaken for an E2E verification claim"
make_fixture "$WORKDIR/case14" "Ref: REQ-360"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-360 | Backend-only, no UI surface | TESTED - PENDING SIGN-OFF |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-360
cat > compliance/evidence/REQ-360/implementation-plan.md <<'EOF'
# Implementation Plan — REQ-360

## 4. E2E test coverage

`@e2e-deferred: no UI-facing files touched by this REQ's diff (services/financial-report-service.ts only) — no e2e/visual-regression surface exists to test.`
EOF
echo "scope" > compliance/evidence/REQ-360/test-scope.md
echo "plan" > compliance/evidence/REQ-360/test-plan.md
echo "summary" > compliance/evidence/REQ-360/test-execution-summary.md
touch compliance/pending-releases/RELEASE-TICKET-REQ-360.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "no E2E-verification-method ERROR for a deferred plan" 'ERROR: implementation-plan.md names Playwright/E2E as a verification method' 0
assert_exit "validator does not fail on a correctly-deferred plan" 0
cd "$WORKDIR"

# Regression guard: a plan that genuinely names Playwright/E2E as its
# verification method, with no tagged spec, must still be caught.
echo "Case 15: plan naming Playwright with no tagged spec still ERRORs"
make_fixture "$WORKDIR/case15" "Ref: REQ-361"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-361 | UI change, verified via Playwright | TESTED - PENDING SIGN-OFF |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-361
cat > compliance/evidence/REQ-361/implementation-plan.md <<'EOF'
# Implementation Plan — REQ-361

## 4. E2E test coverage

Verified via Playwright end-to-end tests covering the new checkout flow.
EOF
echo "scope" > compliance/evidence/REQ-361/test-scope.md
echo "plan" > compliance/evidence/REQ-361/test-plan.md
echo "summary" > compliance/evidence/REQ-361/test-execution-summary.md
touch compliance/pending-releases/RELEASE-TICKET-REQ-361.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "E2E-verification-method ERROR still fires for a real claim" 'ERROR: implementation-plan.md names Playwright/E2E as a verification method' 1
assert_exit "validator fails when Playwright is named but no spec tags it" 1
cd "$WORKDIR"

# --- Release intent field (#955) ---
intent_case() {
  local name="$1" intent_line="$2"
  make_fixture "$WORKDIR/$name" "Ref: REQ-370"
  {
    echo '# RTM'; echo; echo '| ID | Description | Status |'; echo '| --- | --- | --- |'
    echo '| REQ-370 | Intent case | TESTED - PENDING SIGN-OFF |'
  } > compliance/RTM.md
  mkdir -p compliance/evidence/REQ-370
  for f in test-scope test-plan test-execution-summary; do echo x > compliance/evidence/REQ-370/$f.md; done
  { echo '# Release Ticket'; [ -z "$intent_line" ] || echo "$intent_line"; } > compliance/pending-releases/RELEASE-TICKET-REQ-370.md
  git add . && git commit -q --amend --no-edit
  run_validator
}

echo "Case 16: Release intent absent is accepted silently"
intent_case case16 ""
assert_grep "no intent error" 'Release intent' 0
cd "$WORKDIR"

echo "Case 17: well-formed deferred-to-next is accepted"
intent_case case17 '- **Release intent:** deferred-to-next — superseded by REQ-371, PR #44 closed unmerged'
assert_grep "intent OK line" 'OK: Release intent is well-formed' 1
assert_grep "no intent error" 'ERROR: Release ticket has a malformed' 0
cd "$WORKDIR"

echo "Case 18: malformed Release intent values fail"
intent_case case18 '- **Release intent:** deferred-to-next'
assert_grep "missing reason rejected" 'ERROR: Release ticket has a malformed' 1
assert_exit "validator fails" 1
cd "$WORKDIR"
intent_case case18b '- **Release intent:** later — PR #44 closed unmerged'
assert_grep "unknown value rejected" 'ERROR: Release ticket has a malformed' 1
cd "$WORKDIR"

echo "Case 19: DEFERRED RTM status is a valid non-terminal status (#956)"
make_fixture "$WORKDIR/case19" "Ref: REQ-040"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-040 | Parked release | DEFERRED |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-040
echo "scope" > compliance/evidence/REQ-040/test-scope.md
echo "plan" > compliance/evidence/REQ-040/test-plan.md
echo "summary" > compliance/evidence/REQ-040/test-execution-summary.md
printf '%s\n' '- **Release intent:** deferred-to-next — PR #44 closed unmerged' > compliance/pending-releases/RELEASE-TICKET-REQ-040.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "DEFERRED accepted" 'OK: RTM status is DEFERRED' 1
assert_grep "no not-TESTED warning" 'WARNING: RTM entry exists but status' 0
assert_grep "no mismatch warning when ticket declares intent" 'WARNING: RTM status is DEFERRED but' 0
assert_exit "validator exits 0 with DEFERRED RTM row and pending ticket" 0
cd "$WORKDIR"

# uat_fixture <dir> <req> <risk> — a REQ with full base evidence, an AC table in srs-alignment.md
# (AC1, AC2) and no UAT files yet.
uat_fixture() {
  local dir="$1" req="$2" risk="$3"
  make_fixture "$dir" "Ref: $req"
  {
    echo '# RTM'
    echo
    echo '| ID | Description | Risk | Status |'
    echo '| --- | --- | --- | --- |'
    echo "| $req | UAT pack check | $risk | TESTED - PENDING SIGN-OFF |"
  } > compliance/RTM.md
  mkdir -p "compliance/evidence/$req"
  echo "scope" > "compliance/evidence/$req/test-scope.md"
  echo "plan" > "compliance/evidence/$req/test-plan.md"
  echo "summary" > "compliance/evidence/$req/test-execution-summary.md"
  echo "impl" > "compliance/evidence/$req/implementation-plan.md"
  printf '%s\n' '| AC | SRS item | Status |' '| --- | --- | --- |' '| AC1 | REQ-A-001 | unchanged |' '| AC2 | REQ-A-002 | unchanged |' > "compliance/evidence/$req/srs-alignment.md"
  touch "compliance/pending-releases/RELEASE-TICKET-$req.md"
}

echo "Case UAT-1: a MEDIUM REQ without a UAT pack fails (#1198)"
uat_fixture "$WORKDIR/caseuat1" REQ-050 MEDIUM
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "briefing reported missing" 'ERROR: UAT pack incomplete: .*uat-briefing.md is missing' 1
assert_grep "procedure reported missing" 'ERROR: UAT pack incomplete: .*uat-test-procedure.md is missing' 1
assert_exit "validator exits 1" 1
cd "$WORKDIR"

echo "Case UAT-2: a LOW REQ needs no UAT pack (#1198)"
uat_fixture "$WORKDIR/caseuat2" REQ-051 LOW
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "no UAT pack error" 'UAT pack incomplete' 0
assert_exit "validator exits 0" 0
cd "$WORKDIR"

echo "Case UAT-3: a pack with REPLACE markers, or missing an AC, fails (#1198)"
uat_fixture "$WORKDIR/caseuat3" REQ-052 HIGH
printf '%s\n' '# Briefing' 'Background: REPLACE' > compliance/evidence/REQ-052/uat-briefing.md
printf '%s\n' '| Step | AC |' '| --- | --- |' '| 1 | AC1 |' > compliance/evidence/REQ-052/uat-test-procedure.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "REPLACE markers reported" 'uat-briefing.md still has REPLACE markers' 1
assert_grep "AC2 reported as missing" 'no step or not-testable row for: AC2' 1
assert_grep "AC1 is accounted for, not reported" 'for:.*AC1' 0
assert_exit "validator exits 1" 1
cd "$WORKDIR"

echo "Case UAT-4: a complete pack passes, and uat.human_pack: always requires it on a LOW REQ (#1198, #1215)"
uat_fixture "$WORKDIR/caseuat4" REQ-053 LOW
printf '{"uat":{"human_pack":"always"}}\n' > sdlc-config.json
printf '%s\n' '# Briefing' 'Background: a shop.' > compliance/evidence/REQ-053/uat-briefing.md
printf '%s\n' '| Step | AC |' '| --- | --- |' '| 1 | AC1 |' '' '| AC | Reason |' '| --- | --- |' '| AC2 | automated only |' > compliance/evidence/REQ-053/uat-test-procedure.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "pack accepted" 'OK: uat-test-procedure.md accounts for every AC' 1
assert_grep "no UAT error" 'ERROR: .*UAT|REPLACE markers' 0
assert_exit "validator exits 0" 0
cd "$WORKDIR"

echo "Case UAT-6: uat.human_pack: always fails a LOW REQ without a pack (#1215)"
uat_fixture "$WORKDIR/caseuat6" REQ-054 LOW
printf '{"uat":{"human_pack":"always"}}\n' > sdlc-config.json
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "pack required by always" 'UAT pack incomplete' 1
assert_exit "validator exits 1" 1
cd "$WORKDIR"

echo "Case UAT-7: uat.human_pack: never does not require a pack on a HIGH REQ (#1215)"
uat_fixture "$WORKDIR/caseuat7" REQ-055 HIGH
printf '{"uat":{"human_pack":"never"}}\n' > sdlc-config.json
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "no pack required by never" 'UAT pack incomplete' 0
assert_exit "validator exits 0" 0
cd "$WORKDIR"

echo "Case UAT-8: no Risk value warns that the requirement was not evaluated (#1215)"
uat_fixture "$WORKDIR/caseuat8" REQ-056 ""
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "missing Risk warns" 'WARNING: no Risk value for REQ-056 in compliance/RTM.md; UAT pack requirement not evaluated' 1
assert_grep "no pack error" 'UAT pack incomplete' 0
cd "$WORKDIR"

# uat_bundle <dir> <checked REQ> — REQ-070 (core, MEDIUM) and REQ-071 (co_tracked member, MEDIUM), no packs
uat_bundle() {
  local dir="$1" req="$2"
  make_fixture "$dir" "Ref: $req"
  {
    echo '# RTM'
    echo
    echo '| ID | Description | Risk | Status |'
    echo '| --- | --- | --- | --- |'
    echo '| REQ-070 | Bundle core | MEDIUM | TESTED - PENDING SIGN-OFF |'
    echo '| REQ-071 | Bundle member | MEDIUM | TESTED - PENDING SIGN-OFF |'
  } > compliance/RTM.md
  for r in REQ-070 REQ-071; do
    mkdir -p "compliance/evidence/$r"
    echo "scope" > "compliance/evidence/$r/test-scope.md"
    echo "plan" > "compliance/evidence/$r/test-plan.md"
    echo "summary" > "compliance/evidence/$r/test-execution-summary.md"
    echo "impl" > "compliance/evidence/$r/implementation-plan.md"
    touch "compliance/pending-releases/RELEASE-TICKET-$r.md"
  done
  printf '%s\n' '### Co-Tracked Bundle Members' '- `REQ-071` (co-tracked/bundled)' > compliance/pending-releases/BUNDLED-CHANGES-REQ-070.md
  printf '%s' '{"members":[{"version":"REQ-071","role":"co_tracked"}]}' > compliance/pending-releases/BUNDLED-CHANGES-REQ-070.json
  git add . && git commit -q --amend --no-edit
}

echo "Case UAT-9: a co_tracked member of a live bundle needs no UAT pack of its own (#1226)"
uat_bundle "$WORKDIR/caseuat9" REQ-071
run_validator
assert_grep "member reported as covered by the core" 'INFO: REQ-071 is a co_tracked member of REQ-070; its UAT pack is the bundle' 1
assert_grep "no pack error for the member" 'UAT pack incomplete: compliance/evidence/REQ-071' 0
cd "$WORKDIR"

echo "Case UAT-10: the bundle core still needs the pack (#1226)"
uat_bundle "$WORKDIR/caseuat10" REQ-070
run_validator
assert_grep "pack required on the core" 'UAT pack incomplete: compliance/evidence/REQ-070/uat-briefing.md is missing' 1
assert_exit "validator exits 1" 1
cd "$WORKDIR"

echo "Case UAT-11: an invalid uat.human_pack warns and falls back to risk (#1227)"
uat_fixture "$WORKDIR/caseuat11" REQ-057 HIGH
printf '{"uat":{"human_pack":"Always"}}\n' > sdlc-config.json
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "invalid value warned" 'WARNING: uat.human_pack is "Always"; expected risk, always or never' 1
assert_grep "risk rule applied (HIGH needs the pack)" 'UAT pack incomplete' 1
cd "$WORKDIR"

echo "Case UAT-12: a record with manual front matter passes (#1246)"
uat_fixture "$WORKDIR/caseuat12" REQ-080 LOW
printf '%s\n' '---' 'execution_mode: manual' 'executed_by: A. Tester' 'tested_sha: abc1234' '---' '# UAT Execution Record' > compliance/evidence/REQ-080/uat-execution-record.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "manual mode accepted" 'OK: uat-execution-record.md execution_mode: manual' 1
assert_grep "no record error" 'ERROR: uat-execution-record.md' 0
assert_exit "validator exits 0" 0
cd "$WORKDIR"

echo "Case UAT-13: a record with no front matter reads as manual and is not an error (#1246)"
uat_fixture "$WORKDIR/caseuat13" REQ-081 LOW
printf '%s\n' '# UAT Execution Record' > compliance/evidence/REQ-081/uat-execution-record.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "legacy record noted" 'INFO: uat-execution-record.md has no front matter; read as a manual run' 1
assert_grep "no record error" 'ERROR: uat-execution-record.md' 0
assert_exit "validator exits 0" 0
cd "$WORKDIR"

echo "Case UAT-14: an unknown execution_mode fails (#1246)"
uat_fixture "$WORKDIR/caseuat14" REQ-082 LOW
printf '%s\n' '---' 'execution_mode: robot' 'executed_by: x' '---' '# UAT Execution Record' > compliance/evidence/REQ-082/uat-execution-record.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "invalid mode reported" 'execution_mode is "robot"; expected manual or agent_executed' 1
assert_exit "validator exits 1" 1
cd "$WORKDIR"

echo "Case UAT-15: an agent-executed record must name the agent (#1246)"
uat_fixture "$WORKDIR/caseuat15" REQ-083 LOW
printf '%s\n' '---' 'execution_mode: agent_executed' 'executed_by: REPLACE' '---' '# UAT Execution Record' > compliance/evidence/REQ-083/uat-execution-record.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "agent not named" 'is agent_executed but executed_by does not name the agent' 1
assert_exit "validator exits 1" 1
cd "$WORKDIR"

echo "Case UAT-16: an agent-executed record must have the evidence files it names (#1246)"
uat_fixture "$WORKDIR/caseuat16" REQ-084 LOW
printf '%s\n' '---' 'execution_mode: agent_executed' 'executed_by: example-agent 1.0' '---' '| 1 | ok | PASS | REQ-084-AC1-login.png | |' '| 2 | ok | PASS | REQ-084-AC2-page.txt | |' > compliance/evidence/REQ-084/uat-execution-record.md
mkdir -p compliance/evidence/REQ-084/uat
echo "page text" > compliance/evidence/REQ-084/uat/REQ-084-AC2-page.txt
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "the missing screenshot is named" 'not in compliance/evidence/REQ-084/uat/: REQ-084-AC1-login.png' 1
assert_grep "the present file is not reported" 'REQ-084-AC2-page.txt' 0
assert_exit "validator exits 1" 1
echo "screenshot" > compliance/evidence/REQ-084/uat/REQ-084-AC1-login.png
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "agent mode accepted when the evidence exists" 'OK: uat-execution-record.md execution_mode: agent_executed by example-agent 1.0' 1
assert_grep "no evidence error" 'names evidence files that are not' 0
assert_exit "validator exits 0" 0
cd "$WORKDIR"

echo "Case UAT-17: an invalid uat.mode warns (#1246)"
uat_fixture "$WORKDIR/caseuat17" REQ-085 LOW
printf '{"uat":{"mode":"Auto"}}\n' > sdlc-config.json
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "invalid mode warned" 'WARNING: uat.mode is "Auto"; expected manual or auto' 1
assert_exit "validator exits 0" 0
cd "$WORKDIR"

UAT_TEMPLATES="$SCRIPT_DIR/../skills/sdlc-implementer/references"

echo "Case UAT-18: a pack built from the real templates, with every body marker filled, passes (#1251)"
uat_fixture "$WORKDIR/caseuat18" REQ-086 MEDIUM
sed '/-->/,$ s/REPLACE/filled/g' "$UAT_TEMPLATES/uat-briefing.md.template" > compliance/evidence/REQ-086/uat-briefing.md
sed '/-->/,$ s/REPLACE/filled/g' "$UAT_TEMPLATES/uat-test-procedure.md.template" > compliance/evidence/REQ-086/uat-test-procedure.md
printf '%s\n' '| 3 | AC2 | x | x |' >> compliance/evidence/REQ-086/uat-test-procedure.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "the comment does not count as a marker" 'still has REPLACE markers' 0
assert_grep "pack accepted" 'OK: uat-briefing.md written' 1
assert_exit "validator exits 0" 0
cd "$WORKDIR"

echo "Case UAT-19: a marker left in the body is still reported (#1251)"
uat_fixture "$WORKDIR/caseuat19" REQ-087 MEDIUM
sed '/-->/,$ s/REPLACE/filled/g' "$UAT_TEMPLATES/uat-briefing.md.template" > compliance/evidence/REQ-087/uat-briefing.md
sed '/-->/,$ s/REPLACE/filled/g' "$UAT_TEMPLATES/uat-test-procedure.md.template" > compliance/evidence/REQ-087/uat-test-procedure.md
printf '%s\n' 'Background: REPLACE' >> compliance/evidence/REQ-087/uat-briefing.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "body marker reported" 'uat-briefing.md still has REPLACE markers' 1
assert_exit "validator exits 1" 1
cd "$WORKDIR"

echo "Case UAT-20: a single-line comment is stripped and the lines after it are still checked (#1251)"
uat_fixture "$WORKDIR/caseuat20" REQ-088 MEDIUM
printf '%s\n' '<!-- REPLACE -->' '# Briefing' 'Background: a shop.' > compliance/evidence/REQ-088/uat-briefing.md
printf '%s\n' '<!-- REPLACE -->' '| Step | AC |' '| 1 | AC1 |' '| AC2 | automated only |' > compliance/evidence/REQ-088/uat-test-procedure.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "single-line comments are ignored" 'still has REPLACE markers' 0
assert_exit "validator exits 0" 0
printf '%s\n' '<!-- note -->' 'REPLACE' > compliance/evidence/REQ-088/uat-briefing.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "a marker after a one-line comment is found" 'uat-briefing.md still has REPLACE markers' 1
cd "$WORKDIR"

echo "Case UAT-5: the UAT filenames and accepted-e2e-failure records are known artifacts (#1198)"
cd "$WORKDIR/caseuat4"
run_validator
assert_grep "the pack files are present in this fixture" 'OK: uat-briefing.md written' 1
assert_grep "no unrecognised-artifact warning for the pack" 'Unrecognized artifact filename: .*uat-' 0
cd "$WORKDIR"

echo "Case TERM-1: a RELEASED MEDIUM REQ with no pack and an unsigned block is not checked (#1210)"
uat_fixture "$WORKDIR/caseterm1" REQ-060 MEDIUM
sed -i 's/TESTED - PENDING SIGN-OFF/RELEASED/' compliance/RTM.md
printf '%s\n' '## Operator sign-off' '- [ ] a' '**Reviewer:** <operator-name>' '**Date:** <YYYY-MM-DD>' > compliance/evidence/REQ-060/architecture-decision.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "released REQ reported as not checked" 'INFO: REQ-060 is released/superseded' 1
assert_grep "no UAT pack error" 'UAT pack incomplete' 0
assert_grep "no sign-off error" 'Operator sign-off pending' 0
assert_exit "validator exits 0 for a released REQ re-checked through a close-out commit" 0
cd "$WORKDIR"

echo "Case TERM-2: a ticket in approved-releases/ is terminal even before the RTM row changes (#1210)"
uat_fixture "$WORKDIR/caseterm2" REQ-061 HIGH
git mv -q compliance/pending-releases/RELEASE-TICKET-REQ-061.md compliance/approved-releases/RELEASE-TICKET-REQ-061.md 2>/dev/null \
  || mv compliance/pending-releases/RELEASE-TICKET-REQ-061.md compliance/approved-releases/RELEASE-TICKET-REQ-061.md
printf '%s\n' '## Operator sign-off' '- [ ] a' '**Reviewer:** <operator-name>' '**Date:** <YYYY-MM-DD>' > compliance/evidence/REQ-061/risk-assessment.md
git add -A && git commit -q --amend --no-edit
run_validator
assert_grep "approved-releases ticket reported as not checked" 'INFO: REQ-061 is released/superseded' 1
assert_grep "no UAT pack error" 'UAT pack incomplete' 0
assert_grep "no sign-off error" 'Operator sign-off pending' 0
assert_exit "validator exits 0" 0
cd "$WORKDIR"

echo "Case TERM-3: an in-flight REQ is still checked (#1210)"
uat_fixture "$WORKDIR/caseterm3" REQ-062 MEDIUM
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "in-flight REQ not reported as released" 'INFO: REQ-062 is released/superseded' 0
assert_grep "pack still required" 'UAT pack incomplete' 1
assert_exit "validator exits 1" 1
cd "$WORKDIR"

echo "Case SIGNOFF-RC: a sign-off check that cannot run is an ERROR, not a silent pass (#1211)"
uat_fixture "$WORKDIR/casesignrc" REQ-063 LOW
git add . && git commit -q --amend --no-edit
# A copy of the validator next to a sign-off script that fails to run.
mkdir -p "$WORKDIR/casesignrc-scripts"
cp "$VALIDATOR" "$SCRIPT_DIR/markdown-table.sh" "$WORKDIR/casesignrc-scripts/"
printf '%s\n' '#!/usr/bin/env bash' 'echo "simulated failure" >&2' 'exit 3' > "$WORKDIR/casesignrc-scripts/check-operator-signoffs.sh"
set +e
OUT_FILE=$(mktemp)
bash "$WORKDIR/casesignrc-scripts/validate-compliance-artifacts.sh" base > "$OUT_FILE" 2>&1
LAST_EXIT=$?
set -e
assert_grep "the failed run is reported" 'ERROR: Stage 3 operator sign-off check could not run \(exit 3\)' 1
assert_exit "validator exits 1" 1
cd "$WORKDIR"

echo "Case 20: DEFERRED RTM row without ticket intent warns but does not fail"
make_fixture "$WORKDIR/case20" "Ref: REQ-041"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-041 | Parked release | DEFERRED |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-041
echo "scope" > compliance/evidence/REQ-041/test-scope.md
echo "plan" > compliance/evidence/REQ-041/test-plan.md
echo "summary" > compliance/evidence/REQ-041/test-execution-summary.md
touch compliance/pending-releases/RELEASE-TICKET-REQ-041.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "mismatch warning" 'WARNING: RTM status is DEFERRED but' 1
assert_exit "validator exits 0" 0
cd "$WORKDIR"

echo "Case 21: a pending Stage 3 operator sign-off fails the validator (#1200)"
make_fixture "$WORKDIR/case21" "Ref: REQ-042"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-042 | Sign-off check | TESTED - PENDING SIGN-OFF |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-042
echo "scope" > compliance/evidence/REQ-042/test-scope.md
echo "plan" > compliance/evidence/REQ-042/test-plan.md
echo "summary" > compliance/evidence/REQ-042/test-execution-summary.md
printf '%s\n' '## Operator sign-off' '' '- [ ] The verdict matches.' '' '**Reviewer:** <operator-name>' '**Date:** <YYYY-MM-DD>' > compliance/evidence/REQ-042/architecture-decision.md
touch compliance/pending-releases/RELEASE-TICKET-REQ-042.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "pending sign-off ERROR names the file" 'ERROR: Operator sign-off pending' 1
assert_grep "the pending file is listed" 'architecture-decision.md: 1 unticked box' 1
assert_exit "validator exits 1 with a pending sign-off" 1
cd "$WORKDIR"

echo "Case 22: a completed Stage 3 operator sign-off passes the validator (#1200)"
make_fixture "$WORKDIR/case22" "Ref: REQ-043"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-043 | Sign-off check | TESTED - PENDING SIGN-OFF |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-043
echo "scope" > compliance/evidence/REQ-043/test-scope.md
echo "plan" > compliance/evidence/REQ-043/test-plan.md
echo "summary" > compliance/evidence/REQ-043/test-execution-summary.md
printf '%s\n' '## Operator sign-off' '' '- [x] The verdict matches.' '' '**Reviewer:** alice' '**Date:** 2026-11-08' > compliance/evidence/REQ-043/architecture-decision.md
touch compliance/pending-releases/RELEASE-TICKET-REQ-043.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "no pending sign-off ERROR" 'ERROR: Operator sign-off pending' 0
assert_grep "sign-offs reported complete" 'OK: Stage 3 operator sign-offs complete' 1
assert_exit "validator exits 0 with a completed sign-off" 0
cd "$WORKDIR"

# --- cases 14-: ai-use-note.md must exist when an AI agent wrote the REQ's commits (DevAudit-Installer#1301) ---

# A fixture whose feature commit is written by an agent, with REQ $1 tracked in the RTM and no ai-use-note.md.
make_ai_fixture() {
  local dir="$1" req="$2" trailers="$3"
  make_fixture "$dir" "Ref: $req
$trailers"
  {
    echo '# RTM'
    echo
    echo '| ID | Description | Status |'
    echo '| --- | --- | --- |'
    echo "| $req | AI authored | TESTED - PENDING SIGN-OFF |"
  } > compliance/RTM.md
  mkdir -p "compliance/evidence/$req"
  git add . && git commit -q --amend --no-edit
}
SENTINEL='Sdlc-Implementer-Sentinel: {"phase":2}'
CLAUDE_TRAILER='Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>'
NOTE_WARNING='REQ-360 has commits written by an AI agent .*ai-use-note.md is missing'

echo "Case 14: agent commits with no ai-use-note.md: a warning by default, not an error"
make_ai_fixture "$WORKDIR/case14" REQ-360 "$SENTINEL"
run_validator
assert_grep "sentinel commit without a note is warned about" "WARNING: $NOTE_WARNING" 1
assert_grep "the warning is not an error" "ERROR: REQ-360 has commits written by an AI agent" 0
cd "$WORKDIR"

echo "Case 15: a Co-Authored-By AI trailer is the same signal"
make_ai_fixture "$WORKDIR/case15" REQ-360 "$CLAUDE_TRAILER"
run_validator
assert_grep "AI co-author trailer without a note is warned about" "WARNING: $NOTE_WARNING" 1
cd "$WORKDIR"

echo "Case 16: ai_use_note required makes the missing note an error"
make_ai_fixture "$WORKDIR/case16" REQ-360 "$SENTINEL"
echo '{"ai_use_note":"required"}' > sdlc-config.json
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "required: the missing note is an ERROR" "ERROR: REQ-360 has commits written by an AI agent .*ai-use-note.md is missing \(ai_use_note: required\)" 1
assert_exit "required: the validator exits 1" 1
cd "$WORKDIR"

echo "Case 17: the note present: nothing is said"
make_ai_fixture "$WORKDIR/case17" REQ-360 "$SENTINEL"
echo '{"ai_use_note":"required"}' > sdlc-config.json
printf '# REQ-360 AI use note\n\n**Tool:** Claude Code\n' > compliance/evidence/REQ-360/ai-use-note.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "a present note is not reported missing" "ai-use-note.md is missing" 0
cd "$WORKDIR"

echo "Case 18: no AI signal: nothing is said, even when required"
make_ai_fixture "$WORKDIR/case18" REQ-360 "Co-Authored-By: Alice Example <alice@example.com>"
echo '{"ai_use_note":"required"}' > sdlc-config.json
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "a human co-author is not an AI signal" "ai-use-note.md is missing" 0
cd "$WORKDIR"

echo "Case 19: ai_use_note off skips the check; an unknown value falls back to warn"
make_ai_fixture "$WORKDIR/case19" REQ-360 "$SENTINEL"
echo '{"ai_use_note":"off"}' > sdlc-config.json
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "off: no warning" "ai-use-note.md is missing" 0
echo '{"ai_use_note":"loudly"}' > sdlc-config.json
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "an unknown value is treated as warn" "WARNING: $NOTE_WARNING" 1
cd "$WORKDIR"

echo "Case 20: the signal must be on a commit of this REQ"
make_ai_fixture "$WORKDIR/case20" REQ-361 "$SENTINEL"
git checkout -q base
git checkout -q feature
echo "other" > other.txt
git add other.txt && git commit -q -m "chore: human work

Ref: REQ-362"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-361 | AI authored | TESTED - PENDING SIGN-OFF |'
  echo '| REQ-362 | Human authored | TESTED - PENDING SIGN-OFF |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-362
git add . && git commit -q -m "docs: rtm"
run_validator
assert_grep "the agent's REQ is warned about" "WARNING: REQ-361 has commits written by an AI agent" 1
assert_grep "the human's REQ is not" "WARNING: REQ-362 has commits written by an AI agent" 0
cd "$WORKDIR"

echo "Case 21: REQ-36 is not matched by commits of REQ-360 (whole id only)"
make_ai_fixture "$WORKDIR/case21" REQ-360 "$SENTINEL"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-360 | AI authored | TESTED - PENDING SIGN-OFF |'
  echo '| REQ-361 | Human, ref in subject only | TESTED - PENDING SIGN-OFF |'
} > compliance/RTM.md
mkdir -p compliance/evidence/REQ-361
git add . && git commit -q -m "docs: rtm

Ref: REQ-361"
run_validator
assert_grep "the id match is exact" "WARNING: REQ-361 has commits written by an AI agent" 0
cd "$WORKDIR"

echo "Case 22: a released REQ is not re-checked"
make_ai_fixture "$WORKDIR/case22" REQ-360 "$SENTINEL"
{
  echo '# RTM'
  echo
  echo '| ID | Description | Status |'
  echo '| --- | --- | --- |'
  echo '| REQ-360 | AI authored | APPROVED - DEPLOYED |'
} > compliance/RTM.md
echo '{"ai_use_note":"required"}' > sdlc-config.json
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "a released REQ is not asked for a note" "ai-use-note.md is missing" 0
cd "$WORKDIR"

echo "Case TECH-1: a HIGH REQ needs a test design technique for every AC (#1395)"
uat_fixture "$WORKDIR/casetech1" REQ-370 HIGH
printf '%s\n' '| AC | Description | SRS | Technique |' '| --- | --- | --- | --- |' '| AC1 | a | REQ-A-001 | boundary values |' '| AC2 | b | REQ-A-002 | n/a — covered by AC1 |' > compliance/evidence/REQ-370/test-scope.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "techniques accepted" 'every AC in test-scope.md has a test design technique' 1
assert_grep "no technique error" 'no valid test design technique' 0
cd "$WORKDIR"

echo "Case TECH-2: a blank or unknown technique on a HIGH REQ fails (#1395)"
uat_fixture "$WORKDIR/casetech2" REQ-371 HIGH
printf '%s\n' '| AC | Description | SRS | Technique |' '| --- | --- | --- | --- |' '| AC1 | a | REQ-A-001 | state transition |' '| AC2 | b | REQ-A-002 |  |' '| AC3 | c | REQ-A-003 | vibes |' > compliance/evidence/REQ-371/test-scope.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "the blank and the unknown are named" 'no valid test design technique for AC2, AC3' 1
cd "$WORKDIR"

echo "Case TECH-3: no Technique column warns on a HIGH REQ, and a MEDIUM REQ is not asked (#1395)"
uat_fixture "$WORKDIR/casetech3" REQ-372 HIGH
printf '%s\n' '| AC | Description | SRS |' '| --- | --- | --- |' '| AC1 | a | REQ-A-001 |' > compliance/evidence/REQ-372/test-scope.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "absent column is a warning" 'has no Technique column per AC' 1
assert_grep "absent column is not an error" 'no valid test design technique' 0
assert_grep "a missing readiness section is a warning" "has no '## Environment and data readiness' section" 1
cd "$WORKDIR"
uat_fixture "$WORKDIR/casetech4" REQ-373 MEDIUM
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "MEDIUM is not checked for a technique" 'Technique column' 0
cd "$WORKDIR"

echo "Case TECH-4: a readiness section satisfies the HIGH check (#1395)"
uat_fixture "$WORKDIR/casetech5" REQ-374 HIGH
printf '%s\n' '# Summary' '' '## Environment and data readiness' '' 'ready' > compliance/evidence/REQ-374/test-execution-summary.md
git add . && git commit -q --amend --no-edit
run_validator
assert_grep "no readiness warning" 'Environment and data readiness' 0
cd "$WORKDIR"

echo
echo "=== validate-compliance-artifacts.test.sh: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
