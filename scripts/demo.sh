#!/bin/bash
# Plays a made-up Claude Code session on the Touch Bar, without touching ~/.claude: the app and the hook both read
# and write a temporary folder. `--shots DIR` also saves a Touch Bar screenshot of each step there.
set -uo pipefail
cd "$(dirname "$0")/.."
command -v jq >/dev/null || { echo "the demo needs jq: macOS 15 and later include it; before that, brew install jq" >&2; exit 1; }
[ -x build/ctb-hook ] || ./build.sh >/dev/null
SHOTS=""
[ "${1:-}" = "--shots" ] && SHOTS="${2:?--shots needs a folder}" && mkdir -p "$SHOTS"

export CTB_DIR="$(mktemp -d)"
APP_PID=""
cleanup() { [ -n "$APP_PID" ] && kill "$APP_PID" 2>/dev/null; rm -rf "$CTB_DIR"; }
trap cleanup EXIT

# Answering permissions on, for this run only (the argument domain): step 4 offers Allow and Deny.
build/ClaudeTouchBar.app/Contents/MacOS/ClaudeTouchBar -answerPermissions YES -answerWait 60 &
APP_PID=$!
sleep 1.5

hook() { printf '%s' "{\"hook_event_name\":\"$1\",\"session_id\":\"$2\",\"cwd\":\"$3\",\"transcript_path\":\"$CTB_DIR/$2.jsonl\"${4:+,$4}}" | build/ctb-hook; }
says() { # Claude "writes" a message into a session's transcript
  jq -nc --arg text "$2" --arg at "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" '{type: "assistant", timestamp: $at, message: {role: "assistant", content: [{type: "text", text: $text}]}}' >> "$CTB_DIR/$1.jsonl"
}
shot() {
  echo "• $1"
  sleep "${2:-2.5}"
  [ -n "$SHOTS" ] && screencapture -b -x "$SHOTS/$1.png"
}
tap() { # what a tap on Allow or Deny does: the answer, in a file named after the request the hook holds
  mkdir -p "$CTB_DIR/answers"
  printf '%s' "$2" > "$CTB_DIR/answers/$(jq -r .ask.id "$CTB_DIR/sessions/$1.json")"
}
backdate() { # moves a session's turn start back by $2 seconds
  local f="$CTB_DIR/sessions/$1.json"
  jq ".turnStartedAt -= $2" "$f" > "$f.tmp" && mv "$f.tmp" "$f"
}

A="aaaaaaaa-0000-0000-0000-000000000001"
B="bbbbbbbb-0000-0000-0000-000000000002"
# Two made-up projects, each on a branch.
REPO="$CTB_DIR/projects/my-app"
SITE="$CTB_DIR/projects/website"
for dir in "$REPO" "$SITE"; do mkdir -p "$dir/.git"; done
echo "ref: refs/heads/main" > "$REPO/.git/HEAD"
echo "ref: refs/heads/redesign" > "$SITE/.git/HEAD"

hook SessionStart "$B" "$SITE"
hook UserPromptSubmit "$B" "$SITE"
hook PreToolUse "$B" "$SITE" '"tool_name":"Grep","tool_input":{"pattern":"useSession"}'

hook SessionStart "$A" "$REPO"
shot 1-resting 1.5
hook UserPromptSubmit "$A" "$REPO" '"prompt":"add retries to the email worker"'
backdate "$A" 95
shot 2-thinking
says "$A" "Starting with the worker: a failed send should be retried three times with a growing delay, then reported once instead of lost."
hook PreToolUse "$A" "$REPO" '"tool_name":"Edit","tool_input":{"file_path":"'"$REPO"'/src/worker.ts"}'
shot 3-editing
hook PostToolUse "$A" "$REPO" '"tool_name":"Edit","tool_input":{"file_path":"'"$REPO"'/src/worker.ts"}'
hook PreToolUse "$A" "$REPO" '"tool_name":"Bash","tool_input":{"command":"npm test"}'
says "$A" "Running the test suite now."
# The hook holds the request until Allow or Deny, then prints the answer for Claude Code.
hook PermissionRequest "$A" "$REPO" '"tool_name":"Bash","tool_input":{"command":"npm test"}' > "$CTB_DIR/decision" &
HELD=$!
shot 4-needs-you 3
tap "$A" allow
wait "$HELD"
echo "  Allow → Claude Code gets $(cat "$CTB_DIR/decision")"
hook PostToolUse "$A" "$REPO" '"tool_name":"Bash","tool_input":{"command":"npm test"}'
backdate "$A" 120
says "$A" "Retries are in: a failed send is tried **three times** with a growing delay, then reported once. The new tests cover the delay, the give-up and a send that succeeds on its second try."
hook Stop "$A" "$REPO"
shot 5-done-confetti 1.5
shot 6-done 8
echo "done"
