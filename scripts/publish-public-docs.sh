#!/usr/bin/env bash
# publish-public-docs.sh — publish the public documents to the DevAudit portal (DevAudit-Installer#1346 D6).
#
# Reads docs/public-docs.txt (one path per line) and POSTs { "version": <cli/package.json version>, "files": { path: content } }
# to <DEVAUDIT_PUBLISH_URL>/api/docs/publish with the publish token. The portal replaces every stored file with this set,
# so the published documents always equal the allowlist at the released version. A listed file that does not exist fails.
#
# Usage: scripts/publish-public-docs.sh [repo-root]   (default: the repository containing this script)
#
# Environment:
#   DEVAUDIT_PUBLISH_TOKEN  required (never printed)
#   DEVAUDIT_PUBLISH_URL    default https://devaudit.ai
set -uo pipefail

ROOT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
URL="${DEVAUDIT_PUBLISH_URL:-https://devaudit.ai}"
URL="${URL%/}"
LIST="$ROOT/docs/public-docs.txt"

[ -n "${DEVAUDIT_PUBLISH_TOKEN:-}" ] || { echo "publish-public-docs: DEVAUDIT_PUBLISH_TOKEN is not set" >&2; exit 2; }
[ -f "$LIST" ] || { echo "publish-public-docs: $LIST does not exist" >&2; exit 1; }
VERSION="$(jq -r .version "$ROOT/cli/package.json")"
[ -n "$VERSION" ] && [ "$VERSION" != null ] || { echo "publish-public-docs: no version in cli/package.json" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
jq -n --arg version "$VERSION" '{version: $version, files: {}}' > "$TMP/body.json"

COUNT=0
while IFS= read -r path || [ -n "$path" ]; do
  [ -n "$path" ] || continue
  if [ ! -f "$ROOT/$path" ]; then
    echo "publish-public-docs: $path is listed in docs/public-docs.txt but does not exist" >&2
    exit 1
  fi
  jq --arg p "$path" --rawfile c "$ROOT/$path" '.files[$p] = $c' "$TMP/body.json" > "$TMP/next.json" || exit 1
  mv "$TMP/next.json" "$TMP/body.json"
  COUNT=$((COUNT + 1))
done < "$LIST"
[ "$COUNT" -gt 0 ] || { echo "publish-public-docs: docs/public-docs.txt lists nothing" >&2; exit 1; }

CODE="$(curl -sS -m 120 -o "$TMP/answer" -w '%{http_code}' \
  -H "Authorization: Bearer ${DEVAUDIT_PUBLISH_TOKEN}" \
  -H 'Content-Type: application/json' \
  --data-binary "@${TMP}/body.json" \
  "${URL}/api/docs/publish" 2>"$TMP/curl.err")" || CODE="000"
[ -n "$CODE" ] || CODE="000"

case "$CODE" in
  200 | 201)
    echo "published ${COUNT} public document(s) for ${VERSION} to ${URL}"
    exit 0
    ;;
  *)
    echo "publish-public-docs: the documents were not published (HTTP ${CODE})." >&2
    [ -s "$TMP/answer" ] && cat "$TMP/answer" >&2 && echo >&2
    [ -s "$TMP/curl.err" ] && cat "$TMP/curl.err" >&2
    exit 1
    ;;
esac
