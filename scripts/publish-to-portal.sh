#!/usr/bin/env bash
# publish-to-portal.sh — publish one package to the DevAudit portal's npm registry (DevAudit-Installer#1346 D5).
#
# Usage: scripts/publish-to-portal.sh <package-dir>
#
# Packs the directory with `npm pack`, refuses a tarball over 9 MB (the portal rejects larger bodies, devaudit#1060 D9)
# and POSTs the package.json and the tarball to <DEVAUDIT_PUBLISH_URL>/api/packages/publish with the publish token.
# The portal derives the dist-tag from the version (a prerelease is `next`).
#
#   200 or 201  published
#   409         already published: prints it and exits 0, so a re-run of a partly published release works
#   anything else: prints the portal's answer and exits 1
#
# Environment:
#   DEVAUDIT_PUBLISH_TOKEN  required; the bearer token of the publish route (never printed)
#   DEVAUDIT_PUBLISH_URL    default https://devaudit.ai
#
# The portal reads `manifest` as a text field, not a file upload, so it is sent with curl's `<` form (the content of
# the file as the field value); `tarball` is a file upload.
set -uo pipefail

MAX_BYTES=$((9 * 1024 * 1024))
DIR="${1:-}"
URL="${DEVAUDIT_PUBLISH_URL:-https://devaudit.ai}"
URL="${URL%/}"

[ -n "$DIR" ] || { echo "usage: publish-to-portal.sh <package-dir>" >&2; exit 2; }
[ -f "$DIR/package.json" ] || { echo "publish-to-portal: no package.json in $DIR" >&2; exit 2; }
[ -n "${DEVAUDIT_PUBLISH_TOKEN:-}" ] || { echo "publish-to-portal: DEVAUDIT_PUBLISH_TOKEN is not set" >&2; exit 2; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

NAME="$(jq -r .name "$DIR/package.json")"
VERSION="$(jq -r .version "$DIR/package.json")"

PACK="$(cd "$DIR" && npm pack --json --pack-destination "$TMP" 2>"$TMP/pack.err")" || {
  echo "publish-to-portal: npm pack failed in $DIR" >&2
  cat "$TMP/pack.err" >&2
  exit 1
}
FILE="$(printf '%s' "$PACK" | jq -r '.[0].filename // empty')"
[ -n "$FILE" ] && [ -f "$TMP/$FILE" ] || { echo "publish-to-portal: npm pack produced no tarball in $DIR" >&2; exit 1; }
SIZE="$(wc -c < "$TMP/$FILE" | tr -d ' ')"
if [ "$SIZE" -gt "$MAX_BYTES" ]; then
  echo "publish-to-portal: ${NAME}@${VERSION} is ${SIZE} bytes; the portal rejects a tarball over ${MAX_BYTES} bytes (9 MB)." >&2
  exit 1
fi

CODE="$(curl -sS -m 300 -o "$TMP/body" -w '%{http_code}' \
  -H "Authorization: Bearer ${DEVAUDIT_PUBLISH_TOKEN}" \
  -F "manifest=<${DIR}/package.json" \
  -F "tarball=@${TMP}/${FILE}" \
  "${URL}/api/packages/publish" 2>"$TMP/curl.err")" || CODE="000"
[ -n "$CODE" ] || CODE="000"

case "$CODE" in
  200 | 201)
    echo "published ${NAME}@${VERSION} (${SIZE} bytes) to ${URL}"
    exit 0
    ;;
  409)
    echo "${NAME}@${VERSION} is already published; continuing."
    exit 0
    ;;
  *)
    echo "publish-to-portal: ${NAME}@${VERSION} was not published (HTTP ${CODE})." >&2
    [ -s "$TMP/body" ] && cat "$TMP/body" >&2 && echo >&2
    [ -s "$TMP/curl.err" ] && cat "$TMP/curl.err" >&2
    exit 1
    ;;
esac
