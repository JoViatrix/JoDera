#!/usr/bin/env bash
# Install akmod-* packages, to be rebuilt and signed by akmod_build.
#
# Options:
#   install:  akmod packages to install (required)
#   copr:     COPR projects ("owner/name")
#   repos:    .repo file URLs (%OS_VERSION% is replaced by the Fedora version)
#   cleanup:  remove the repos above after the install (default: true)

set -euo pipefail

die() { echo "ERROR: $*" >&2; exit 1; }

readarray -t PACKAGES < <(jq -r '.install[]?' <<<"$1")
readarray -t REPOS < <(jq -r '(.copr[]? | "https://copr.fedorainfracloud.org/coprs/\(.)/repo/fedora-%OS_VERSION%/"), .repos[]?' <<<"$1")
CLEANUP="$(jq -r 'if .cleanup == false then "false" else "true" end' <<<"$1")"
(( ${#PACKAGES[@]} )) || die "no package listed in 'install'"

KERNEL="$(rpm -q kernel-core --qf '%{VERSION}-%{RELEASE}.%{ARCH}')"
# An akmod must never pull in another kernel
EXCLUDE="--exclude=kernel,kernel-core,kernel-modules,kernel-modules-core,kernel-modules-extra"

### Build tools, with the kernel-devel of the image's kernel
if ! dnf install -y "$EXCLUDE" akmods "kernel-devel-${KERNEL}" "kernel-devel-matched-${KERNEL}"; then
  echo "kernel-devel ${KERNEL} is not in the repositories, trying Koji"
  KOJI="https://kojipkgs.fedoraproject.org/packages/kernel/$(rpm -q kernel-core --qf '%{VERSION}/%{RELEASE}/%{ARCH}')"
  dnf install -y "$EXCLUDE" akmods "${KOJI}/kernel-devel-${KERNEL}.rpm" "${KOJI}/kernel-devel-matched-${KERNEL}.rpm"
fi

### Akmods
trap 'rm -f /etc/yum.repos.d/akmod-install-*.repo' EXIT
for i in "${!REPOS[@]}"; do
  url="${REPOS[$i]//%OS_VERSION%/$OS_VERSION}"
  if [[ "$CLEANUP" == "true" ]]; then
    # Prefix the repo ids so they cannot clash with a repo already in the image
    curl -fsSL --retry 3 "$url" \
      | sed 's/^\[/[akmod-install-/' > "/etc/yum.repos.d/akmod-install-${i}.repo"
  else
    # Same file name as "dnf copr enable", so a COPR is never defined twice
    if [[ "$url" =~ ^https://copr\.fedorainfracloud\.org/coprs/([^/]+)/([^/]+)/repo/ ]]; then
      file="_copr:copr.fedorainfracloud.org:${BASH_REMATCH[1]}:${BASH_REMATCH[2]}.repo"
    else
      file="$(basename "$url")"
    fi
    curl -fsSL --retry 3 -o "/etc/yum.repos.d/${file}" "$url"
  fi
done

# noscripts: akmods build themselves when installed, which fails in an ostree
# image (build as root). akmod_build does it instead.
dnf install -y "$EXCLUDE" --setopt=tsflags=noscripts "${PACKAGES[@]}"
