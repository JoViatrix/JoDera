#!/usr/bin/env bash
# Declare the .flatpak bundles that must be installed on the system.
#
# Options:
#   scope:    system (default): installed once, for everyone
#             user: installed by each user in their home folder
#   install:  list of bundles (required, can be empty), each one being either
#             - a web link: only the link and the checksum of the bundle are
#               stored in the image, the running system downloads it
#             - a file name, looked up in files/flatpak/ and copied in the image
#
# After boot (system) or login (user), the flatpak-bundles services make the
# installed flatpaks match this list:
# bundles are installed, replaced when they change, and uninstalled when they
# are no longer listed. Other flatpaks are left alone.

set -euo pipefail

MODULE="${MODULE_DIRECTORY}/flatpak_install"

die() { echo "ERROR: $*" >&2; exit 1; }

jq -e '.install | type == "array"' <<<"$1" >/dev/null || die "'install' must be a list of bundles"
SCOPE="$(jq -r '.scope // "system"' <<<"$1")"
[[ "$SCOPE" == "system" || "$SCOPE" == "user" ]] || die "'scope' must be system or user"
BUNDLES="/usr/share/flatpak-bundles/${SCOPE}"
readarray -t INSTALL < <(jq -r '.install[]' <<<"$1")

mkdir -p "$BUNDLES"
TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

for bundle in "${INSTALL[@]}"; do
  if [[ "$bundle" =~ ^https?:// ]]; then
    curl -fsSL --retry 5 --retry-all-errors -o "$TMP" "$bundle" || die "cannot download ${bundle}"
  else
    [[ -f "${CONFIG_DIRECTORY}/flatpak/${bundle}" ]] || die "files/flatpak/${bundle} not found"
    cp "${CONFIG_DIRECTORY}/flatpak/${bundle}" "$TMP"
  fi

  # The start of a bundle holds its format name and its ref, such as
  # app/org.example.App/x86_64/stable
  HEADER="$(head -c 1M "$TMP" | tr -c '[:alnum:]._/-' '\n')"
  grep -qx flatpak <<<"$HEADER" || die "${bundle} is not a .flatpak bundle"
  REF="$(grep -xE '(app|runtime)/[^/]+/[^/]+/[^/]+' <<<"$HEADER" | sed -n 1p)"
  [[ -n "$REF" ]] || die "no app found in ${bundle}"
  IFS=/ read -r _ ID ARCH _ <<<"$REF"
  [[ "$ARCH" == "$(uname -m)" ]] || die "${bundle} is built for ${ARCH}"

  # One source per app, so that the last one listed wins
  rm -f "${BUNDLES}/${ID}.flatpak"
  if [[ "$bundle" =~ ^https?:// ]]; then
    URL="$bundle"
  else
    URL="file://${BUNDLES}/${ID}.flatpak"
    install -m 0644 "$TMP" "${BUNDLES}/${ID}.flatpak"
  fi
  SUM="$(sha256sum < "$TMP" | cut -d ' ' -f 1)"
  echo "$SUM $URL" > "${BUNDLES}/${ID}.source"
  echo "Added ${REF} (${SCOPE}, ${bundle}, sha256 ${SUM})"
done

install -D -m 0755 "${MODULE}/flatpak-bundles" /usr/libexec/flatpak-bundles
# Always enable both scopes, so that a bundle moved from one to the other is
# uninstalled from the first
for scope in system user; do
  install -m 0644 "${MODULE}/${scope}/"flatpak-bundles.{service,timer} "/usr/lib/systemd/${scope}/"
done
systemctl enable flatpak-bundles.timer
systemctl enable --global flatpak-bundles.timer
