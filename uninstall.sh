#!/bin/bash
# Removes everything install.sh put in place: the LaunchAgent, the app, the hooks (other settings and hooks are kept),
# the app's settings and the hook's folder, session files and daily totals included.
set -euo pipefail
cd "$(dirname "$0")"
source scripts/config.sh

launchctl bootout "gui/$(id -u)/$CTB_ID" 2>/dev/null || true
rm -f "$CTB_PLIST"
./scripts/hooks.sh remove
rm -rf "$CTB_APP" "$CTB_DATA"
defaults delete "$CTB_ID" 2>/dev/null || true

echo "uninstalled"
