#!/bin/bash

set -ouex pipefail

# --- Configuration ---------------------
REPO="${REPO:-Heroic-Games-Launcher/HeroicGamesLauncher}"
APP_NAME="${APP_NAME:-heroic}"

# stable     -> only full releases
# prerelease -> only prereleases (betas, RCs...)
# any        -> newest of either
RELEASE_TYPE="${RELEASE_TYPE:-any}"
# ---------------------------------------

case "$RELEASE_TYPE" in
    stable|prerelease|any) ;;
    *)
        echo "Invalid RELEASE_TYPE: $RELEASE_TYPE (use stable, prerelease or any)" >&2
        exit 1
        ;;
esac

case "$(uname -m)" in
    x86_64)          ARCH="x86_64" ;;
    aarch64|arm64)   ARCH="aarch64" ;;
    *)
        echo "Unsupported architecture: $(uname -m)" >&2
        exit 1
        ;;
esac

ASSET_SUFFIX="linux-${ARCH}.rpm"

echo "Installing $APP_NAME (release type: $RELEASE_TYPE, arch: $ARCH)"

# Newest non-draft release of the requested type that has an RPM for this arch
RELEASE_DATA=$(curl -fsSL "https://api.github.com/repos/$REPO/releases?per_page=30" \
    | jq -c --arg suffix "$ASSET_SUFFIX" --arg type "$RELEASE_TYPE" '
        [ .[]
          | select(.draft == false)
          | select($type == "any"
                   or ($type == "stable"     and .prerelease == false)
                   or ($type == "prerelease" and .prerelease == true))
          | select(any(.assets[]; .name | endswith($suffix)))
        ]
        | sort_by(.published_at) | last')

if [[ -z "$RELEASE_DATA" || "$RELEASE_DATA" == "null" ]]; then
    echo "No $RELEASE_TYPE release found with an asset ending in $ASSET_SUFFIX" >&2
    exit 1
fi

TAG=$(echo "$RELEASE_DATA" | jq -r '.tag_name')
ASSET_NAME=$(echo "$RELEASE_DATA" | jq -r --arg suffix "$ASSET_SUFFIX" \
    '.assets[] | select(.name | endswith($suffix)) | .name' | head -n1)

echo "Selected release: $TAG ($ASSET_NAME)"

URL="https://github.com/$REPO/releases/download/$TAG/$ASSET_NAME"
curl -fL -o "/tmp/${APP_NAME}.rpm" "$URL"

dnf install -y "/tmp/${APP_NAME}.rpm"