#!/usr/bin/env bash
# check-no-private-links.sh — fail when a tracked file links into a private repository.
#
# The portal repository (metasession-dev/devaudit) is private and has no licence, so a link into it is a 404 for
# every reader outside the organisation, including every consumer whose repository receives the synced templates
# (DevAudit-Installer#1128).
#
# This repository is private too since DevAudit-Installer#1346 (D7), so a second pattern applies to the files that
# ship to consumers, under sdlc/ and cli/src/: any link to github.com/metasession-dev/DevAudit-Installer fails. A link
# to a public document uses https://devaudit.ai/docs/<path> (docs/public-docs.txt lists them), an issue or pull
# request is written as the text `devaudit-installer#N`, and any other path is written as plain text. Exempt:
# sdlc/package.json (package metadata, not a link a reader follows).
#
# It fails when a tracked file contains `github.com/metasession-dev/devaudit` followed by /blob/,
# /tree/, /issues/, /pull/, a closing parenthesis, a quote, a space or the end of the line (a link to the
# repository root), except in:
#   - docs/issues/, docs/articles/, docs/SRS.md and cli/CHANGELOG.md (historical records);
#   - the machine references in ALLOWLIST below (contract $id URLs, a string check, the contract-sync
#     workflow, whose pull request body link is for maintainers).
#
# Usage: scripts/check-no-private-links.sh [repo-root]   (default: the repository containing this script)

set -uo pipefail

ROOT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
cd "$ROOT" || exit 2

PATTERN='github\.com/metasession-dev/devaudit(/blob/|/tree/|/issues/|/pull/|[)"'"'"' ]|$)'
# Files that ship to consumers: this repository itself must not be linked from them (#1346 D7).
SHIPPED_PATTERN='github\.com/metasession-dev/DevAudit-Installer'
SHIPPED_EXEMPT='sdlc/package.json'

# Prefixes (or exact paths) that are exempt.
EXCLUDED=(
  'docs/issues/'
  'docs/articles/'
  'docs/SRS.md'
  'cli/CHANGELOG.md'
)
ALLOWLIST=(
  'contracts/*.json'
  'cli/src/update/validation.ts'
  '.github/workflows/sync-evidence-contract.yml'
  'scripts/check-no-private-links.sh'
  'scripts/check-no-private-links.test.sh'
)

is_exempt() {
  local f="$1" p
  for p in "${EXCLUDED[@]}"; do
    case "$f" in "$p"*) return 0 ;; esac
  done
  for p in "${ALLOWLIST[@]}"; do
    # shellcheck disable=SC2254
    case "$f" in $p) return 0 ;; esac
  done
  return 1
}

FOUND=0
while IFS= read -r -d '' f; do
  is_exempt "$f" && continue
  [ -f "$f" ] || continue
  if hits="$(grep -nE -I -- "$PATTERN" "$f" 2>/dev/null)" && [ -n "$hits" ]; then
    while IFS= read -r line; do
      echo "private link: $f:$line" | cut -c1-240
    done <<< "$hits"
    FOUND=$((FOUND + 1))
  fi
  case "$f" in
    sdlc/* | cli/src/*)
      [ "$f" = "$SHIPPED_EXEMPT" ] && continue
      if hits="$(grep -nE -I -- "$SHIPPED_PATTERN" "$f" 2>/dev/null)" && [ -n "$hits" ]; then
        while IFS= read -r line; do
          echo "link to this repository in a shipped file: $f:$line" | cut -c1-240
        done <<< "$hits"
        FOUND=$((FOUND + 1))
      fi
      ;;
  esac
done < <(git ls-files -z)

if [ "$FOUND" -gt 0 ]; then
  echo "check-no-private-links: $FOUND file(s) link into a private repository. Link to https://devaudit.ai/ (a public document: https://devaudit.ai/docs/<path>) or write the path or devaudit-installer#N as plain text (DevAudit-Installer#1128, #1346)." >&2
  exit 1
fi
echo "check-no-private-links: no links into a private repository."
