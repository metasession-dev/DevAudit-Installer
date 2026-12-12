#!/usr/bin/env bash
# release-watch.sh — watch each consumer's first update to a new release (DevAudit-Installer#1399 R4).
#
# Usage: scripts/release-watch.sh <version> [--issue <number>] [--days <n>]
#
# For every consumer in the consumer list, finds pull requests and issues created since the release that mention the
# version, and prints a table. With --issue it posts the table as ONE comment on that tracking issue and updates it on
# later runs. Without --days it never stops by itself; with --days N it reports "watch window over" once the release is
# older than N days (a scheduled workflow uses that to stop commenting). Read-only on consumers.
#
# Consumers are never named in this repository (DevAudit-Installer#1042): the list is read from RW_CONSUMERS_FILE
# (default scripts/release-validation/consumers.local, gitignored; one `owner/repo [stack]` or `repo [stack]` per line;
# a bare repo name gets RW_OWNER, default metasession-dev).
#
# Environment: GH_TOKEN (read access to the consumers), RW_CONSUMERS_FILE, RW_OWNER, RW_REPO (the installer repo, for the release date)
set -uo pipefail

ROOT="${RW_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
VERSION="${1:-}"; shift || true
ISSUE=""; DAYS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --issue) ISSUE="${2:-}"; shift 2 ;;
    --days) DAYS="${2:-}"; shift 2 ;;
    *) echo "release-watch: unknown argument $1" >&2; exit 2 ;;
  esac
done
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "usage: release-watch.sh <version> [--issue N] [--days N]" >&2; exit 2; }
[ -z "$ISSUE" ] || [[ "$ISSUE" =~ ^[0-9]+$ ]] || { echo "release-watch: --issue must be a number" >&2; exit 2; }
[ -z "$DAYS" ] || [[ "$DAYS" =~ ^[0-9]+$ ]] || { echo "release-watch: --days must be a number" >&2; exit 2; }

FILE="${RW_CONSUMERS_FILE:-$ROOT/scripts/release-validation/consumers.local}"
OWNER="${RW_OWNER:-metasession-dev}"
MARK="<!-- release-watch:v$VERSION -->"
[ -f "$FILE" ] || { echo "release-watch: no consumer list at $FILE (set RW_CONSUMERS_FILE); nothing to watch" >&2; exit 2; }

RELEASE_REPO=(); [ -n "${RW_REPO:-}" ] && RELEASE_REPO=(--repo "$RW_REPO")
published="$(gh release view "v$VERSION" ${RELEASE_REPO[@]+"${RELEASE_REPO[@]}"} --json publishedAt --jq .publishedAt 2>/dev/null || true)"
[ -n "$published" ] || { echo "release-watch: release v$VERSION is not published" >&2; exit 1; }
since="${published%%T*}"

over=""
if [ -n "$DAYS" ]; then
  age=$(( ( $(date -u +%s) - $(date -u -d "$published" +%s) ) / 86400 ))
  [ "$age" -ge "$DAYS" ] && over=" Watch window of $DAYS days is over."
fi

rows=""; seen=0; raised=0; n=0
while read -r repo _; do
  [ -n "$repo" ] || continue
  case "$repo" in */*) ;; *) repo="$OWNER/$repo" ;; esac
  n=$((n + 1))
  prs="$(gh search prs "$VERSION" --repo "$repo" --created ">=$since" --json number,title,state,url --jq '.[] | "#\(.number) \(.state) \(.title)"' 2>/dev/null || echo "?")"
  iss="$(gh search issues "$VERSION" --repo "$repo" --created ">=$since" --json number,title,state --jq '.[] | "#\(.number) \(.state) \(.title)"' 2>/dev/null || echo "?")"
  if [ "$prs" = "?" ] || [ "$iss" = "?" ]; then
    rows+="| consumer $n | could not read | |"$'\n'; continue
  fi
  first="$(printf '%s' "$prs" | head -1)"; first="${first:-none yet}"
  extra="$(printf '%s' "$iss" | head -3 | tr '\n' ';')"
  [ -n "$prs" ] && seen=$((seen + 1))
  [ -n "$iss" ] && raised=$((raised + 1))
  rows+="| consumer $n | ${first//|/\\|} | ${extra:-none} |"$'\n'
done < <(awk '!/^[[:space:]]*(#|$)/ { print $1 }' "$FILE")

# Rows say "consumer N", never the repository name: the table goes on a public issue (DevAudit-Installer#1042).
BODY="$MARK
### Release watch: v$VERSION

Since $since: $seen of $n consumers have a pull request or issue that mentions $VERSION; $raised have an issue.$over

| Consumer | First pull request | Issues |
| -------- | ------------------ | ------ |
${rows}"
printf '%s\n' "$BODY"

if [ -n "$ISSUE" ]; then
  slug="${RW_REPO:-$(gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null || true)}"
  [ -n "$slug" ] || { echo "release-watch: cannot tell which repository holds issue $ISSUE (set RW_REPO)" >&2; exit 1; }
  cid="$(gh api "repos/$slug/issues/$ISSUE/comments" --paginate --jq "[.[] | select(.body | contains(\"$MARK\"))] | last | .id // empty" 2>/dev/null || true)"
  if [ -n "$cid" ]; then
    gh api -X PATCH "repos/$slug/issues/comments/$cid" -f body="$BODY" >/dev/null || { echo "release-watch: could not update comment $cid" >&2; exit 1; }
  else
    gh issue comment "$ISSUE" --repo "$slug" --body "$BODY" >/dev/null || { echo "release-watch: could not comment on issue $ISSUE" >&2; exit 1; }
  fi
fi
exit 0
