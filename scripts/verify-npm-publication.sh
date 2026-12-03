#!/usr/bin/env bash
# Wait for one exact package version and its tarball to be readable from the DevAudit portal's npm registry
# (DevAudit-Installer#1346: packages are no longer on public npm).
#
# The registry needs credentials: the caller's npm config must carry the registry and its _authToken (the release
# workflow writes both, the way `devaudit auth login` does), and NPM_PUBLICATION_READ_KEY, when set, is sent as the
# bearer token of the tarball request, only to the registry's own host.
set -euo pipefail

if [ "$#" -ne 2 ]; then
  echo "Usage: $0 <package-name> <version>" >&2
  exit 64
fi

PACKAGE_NAME="$1"
EXPECTED_VERSION="$2"
REGISTRY_URL="${NPM_PUBLICATION_REGISTRY:-https://devaudit.ai/api/npm/}"
REGISTRY_ORIGIN="$(printf '%s' "$REGISTRY_URL" | sed -E 's|^(https?://[^/]+).*|\1|')"
MAX_ATTEMPTS="${NPM_PUBLICATION_VERIFY_ATTEMPTS:-20}"
INTERVAL_SECONDS="${NPM_PUBLICATION_VERIFY_INTERVAL_SECONDS:-15}"

if ! [[ "$MAX_ATTEMPTS" =~ ^[1-9][0-9]*$ ]] || ! [[ "$INTERVAL_SECONDS" =~ ^[0-9]+$ ]]; then
  echo "NPM publication verification attempts and interval must be non-negative integers." >&2
  exit 64
fi

for ((attempt = 1; attempt <= MAX_ATTEMPTS; attempt++)); do
  actual_version="$(npm view "${PACKAGE_NAME}@${EXPECTED_VERSION}" version \
    --registry="$REGISTRY_URL" --prefer-online --fetch-retries=0 2>/dev/null || true)"
  tarball_url="$(npm view "${PACKAGE_NAME}@${EXPECTED_VERSION}" dist.tarball \
    --registry="$REGISTRY_URL" --prefer-online --fetch-retries=0 2>/dev/null || true)"

  curl_auth=()
  if [ -n "${NPM_PUBLICATION_READ_KEY:-}" ] && [[ "$tarball_url" == "${REGISTRY_ORIGIN}"/* ]]; then
    curl_auth=(-H "Authorization: Bearer ${NPM_PUBLICATION_READ_KEY}")
  fi
  if [ "$actual_version" = "$EXPECTED_VERSION" ] && [ -n "$tarball_url" ] && \
    curl --fail --silent --show-error --location --head ${curl_auth[@]+"${curl_auth[@]}"} "$tarball_url" >/dev/null; then
    echo "Verified publication: ${PACKAGE_NAME}@${EXPECTED_VERSION}"
    exit 0
  fi

  echo "Waiting for publication (${attempt}/${MAX_ATTEMPTS}): ${PACKAGE_NAME}@${EXPECTED_VERSION}" >&2
  if [ "$attempt" -lt "$MAX_ATTEMPTS" ] && [ "$INTERVAL_SECONDS" -gt 0 ]; then
    sleep "$INTERVAL_SECONDS"
  fi
done

echo "Registry verification timed out: ${PACKAGE_NAME}@${EXPECTED_VERSION} was not readable from ${REGISTRY_URL}." >&2
echo "Check with: npm view ${PACKAGE_NAME}@${EXPECTED_VERSION} version --registry=${REGISTRY_URL}" >&2
exit 1
