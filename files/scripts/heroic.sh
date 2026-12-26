#!/bin/bash

set -euo pipefail

# Release type: stable, prerelease or any
bash "$CONFIG_DIRECTORY/scripts/github-rpm.sh" Heroic-Games-Launcher/HeroicGamesLauncher any
