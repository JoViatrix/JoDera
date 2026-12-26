#!/usr/bin/env bash
# Load kernel modules at boot.
#
# Option:
#   load:  kernel modules to load (required)

set -euo pipefail

readarray -t LOAD < <(jq -r '.load[]?' <<<"$1")
(( ${#LOAD[@]} )) || { echo "ERROR: no module listed in 'load'" >&2; exit 1; }

mkdir -p /etc/modules-load.d
for module in "${LOAD[@]}"; do
  echo "$module" > "/etc/modules-load.d/${module}.conf"
  echo "${module} will be loaded at boot"
done
