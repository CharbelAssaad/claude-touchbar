#!/bin/bash
# Builds and installs Claude Touch Bar: the app in ~/Applications, the hook in ~/.claude/touchbar/bin, the hooks in
# ~/.claude/settings.json (backed up first), and a LaunchAgent that starts the app at login and again if it crashes.
# Locations and the identifier come from scripts/config.sh; run it again to update.
set -euo pipefail
cd "$(dirname "$0")"
source scripts/config.sh

need() { command -v "$1" >/dev/null 2>&1 || { echo "missing: $1. $2" >&2; exit 1; }; }
need swiftc "Install the Command Line Tools: xcode-select --install"
need jq "macOS 15 and later include it; before that: brew install jq"
pgrep -q TouchBarServer || echo "note: this Mac shows no Touch Bar; the app will still run in the menu bar."

./build.sh
out="$(./scripts/selftest.sh)" || {
  printf '%s\n' "$out" | grep -v '^  ok' >&2
  echo "the hook's self-test failed: nothing was installed" >&2
  exit 1
}
echo "hook self-test passed"

mkdir -p "$CTB_APP_DIR" "$(dirname "$CTB_HOOK")" "$(dirname "$CTB_PLIST")"
# The sessions hold prompts and commands: this user's alone, as Claude Code's own files are.
chmod -R go-rwx "$CTB_DATA" 2>/dev/null || echo "note: some files in $CTB_DATA belong to another user and stay as they were"
launchctl bootout "gui/$(id -u)/$CTB_ID" 2>/dev/null || true
# Swapped in whole: Claude Code may run the hook at any moment, and a signed binary overwritten in place can be
# killed by the kernel on Apple silicon.
cp build/ctb-hook "$CTB_HOOK.new"
mv -f "$CTB_HOOK.new" "$CTB_HOOK"
rm -rf "$CTB_APP"
cp -R build/ClaudeTouchBar.app "$CTB_APP"
./scripts/hooks.sh add

cat > "$CTB_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>$CTB_ID</string>
	<key>ProgramArguments</key>
	<array>
		<string>$CTB_APP/Contents/MacOS/ClaudeTouchBar</string>
	</array>
	<!-- Where the hook writes, for a Claude Code pointed elsewhere with CLAUDE_CONFIG_DIR. -->
	<key>EnvironmentVariables</key>
	<dict>
		<key>CTB_DIR</key>
		<string>$CTB_DATA</string>
	</dict>
	<key>RunAtLoad</key>
	<true/>
	<!-- Back after a crash; "Quit" in the menu (a clean exit) stays quit until the next login. -->
	<key>KeepAlive</key>
	<dict>
		<key>SuccessfulExit</key>
		<false/>
	</dict>
	<key>ProcessType</key>
	<string>Interactive</string>
</dict>
</plist>
EOF
launchctl bootstrap "gui/$(id -u)" "$CTB_PLIST"

echo "installed: the spark is in your Touch Bar's Control Strip and in the menu bar."
echo "Claude Code sessions started from now on report to it (a running one picks the hooks up after /hooks or a restart)."
