#!/bin/bash
# Install the RPM of the newest GitHub release of a project.
#
# Usage: github-rpm.sh <owner/repo> [stable|prerelease|any]
#   stable     -> latest full release
#   prerelease -> newest prerelease (betas, RCs...)
#   any        -> newest of either
#
# This reads the public release pages and not api.github.com: without a login
# the API allows 60 requests per hour and IP, and GitHub runners share their IPs.

set -euo pipefail

REPO="$1"
RELEASE_TYPE="${2:-stable}"
URL="https://github.com/${REPO}"
ASSET_SUFFIX="linux-$(uname -m).rpm"

fetch() { curl -fsSL --retry 5 --retry-all-errors "$@"; }

case "$RELEASE_TYPE" in
  stable)
    LATEST="$(fetch -I -o /dev/null -w '%{url_effective}' "${URL}/releases/latest")"
    TAGS="${LATEST##*/tag/}"
    ;;
  prerelease|any)
    # Newest first
    FEED="$(fetch "${URL}/releases.atom")"
    TAGS="$(grep -oP 'href="[^"]*/releases/tag/\K[^"]+' <<<"$FEED")"
    ;;
  *)
    echo "Invalid release type: $RELEASE_TYPE (use stable, prerelease or any)" >&2
    exit 1
    ;;
esac

for TAG in $TAGS; do
  if [[ "$RELEASE_TYPE" == "prerelease" ]]; then
    PAGE="$(fetch "${URL}/releases/tag/${TAG}")"
    grep -q 'Pre-release' <<<"$PAGE" || continue
  fi

  # Skip releases without an RPM for this architecture
  ASSETS="$(fetch "${URL}/releases/expanded_assets/${TAG}")"
  ASSET="$(grep -oP "href=\"\K[^\"]*${ASSET_SUFFIX}(?=\")" <<<"$ASSETS" | sed -n 1p)" || continue

  echo "Installing ${ASSET##*/} (${REPO} ${TAG})"
  fetch -o /tmp/github-release.rpm "https://github.com${ASSET}"
  dnf install -y /tmp/github-release.rpm
  rm -f /tmp/github-release.rpm
  exit 0
done

echo "No $RELEASE_TYPE release of $REPO found with an asset ending in $ASSET_SUFFIX" >&2
exit 1
