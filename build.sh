#!/bin/bash
# Builds build/ctb-hook and build/ClaudeTouchBar.app with the Command Line Tools' swiftc (no Xcode project). The
# app's bundle identifier comes from scripts/config.sh (CTB_ID).
set -euo pipefail
cd "$(dirname "$0")"
source scripts/config.sh

rm -rf build
mkdir -p build/ClaudeTouchBar.app/Contents/MacOS

swiftc -O -swift-version 5 Sources/Shared/*.swift Sources/Hook/main.swift -o build/ctb-hook
swiftc -O -swift-version 5 -import-objc-header Sources/App/PrivateTouchBar.h \
  Sources/Shared/*.swift Sources/App/*.swift \
  -o build/ClaudeTouchBar.app/Contents/MacOS/ClaudeTouchBar
sed "s|__BUNDLE_ID__|$CTB_ID|" Resources/Info.plist > build/ClaudeTouchBar.app/Contents/Info.plist
# Ad-hoc signed, so it runs on Apple silicon; quiet unless it fails.
codesign --force --deep --sign - build/ClaudeTouchBar.app 2>/dev/null || codesign --force --deep --sign - build/ClaudeTouchBar.app

echo "built build/ctb-hook and build/ClaudeTouchBar.app ($CTB_ID)"
