#!/bin/bash

set -euo pipefail

# Release type: stable, prerelease or any
bash "$CONFIG_DIRECTORY/scripts/github-rpm.sh" quarto-dev/quarto-cli stable
