#!/bin/bash
# Feeds ctb-hook a session's events, as Claude Code would, in a temporary folder, and checks what it writes.
set -uo pipefail
cd "$(dirname "$0")/.."
HOOK=build/ctb-hook
[ -x "$HOOK" ] || ./build.sh >/dev/null
export CTB_DIR="$(mktemp -d)"
trap 'rm -rf "$CTB_DIR"' EXIT
REPO="$(git -C "$(pwd)" rev-parse --show-toplevel 2>/dev/null || pwd)"
ID="11111111-2222-3333-4444-555555555555"
FILE="$CTB_DIR/sessions/$ID.json"
pass=0; fail=0

send() { printf '%s' "$1" | "$HOOK"; }
event() { send "{\"hook_event_name\":\"$1\",\"session_id\":\"$ID\",\"cwd\":\"$REPO\"${2:+,$2}}"; }
check() {
  local what="$1" filter="$2" want="$3" got
  got="$(jq -r "$filter" "$FILE" 2>/dev/null)"
  if [ "$got" = "$want" ]; then pass=$((pass + 1)); echo "  ok    $what"; else fail=$((fail + 1)); echo "  FAIL  $what: wanted '$want', got '$got'"; fi
}

echo "a turn, event by event"
event SessionStart '"source":"startup"'
check "starts idle, named after its folder" '.phase + " " + .project' "idle $(basename "$REPO")"
event UserPromptSubmit '"prompt":"fix the\ntests","transcript_path":"/tmp/t.jsonl"'
check "a prompt starts the turn" '.phase + " " + (.toolCount|tostring) + " " + (.turnStartedAt != null|tostring)' "thinking 0 true"
check "it keeps the prompt, on one line, and the transcript" '.prompt + " | " + .transcript' "fix the | /tmp/t.jsonl"
event PreToolUse '"tool_name":"Edit","tool_input":{"file_path":"/repo/src/worker.ts","old_string":"a","new_string":"b"}'
check "a tool shows its file" '.phase + " " + .tool + " " + .detail + " " + (.toolCount|tostring)' "tool Edit worker.ts 1"
event PostToolUse '"tool_name":"Edit","tool_input":{"file_path":"/repo/src/worker.ts"}'
check "after it, thinking, with the file counted" '.phase + " " + (.editedFiles|length|tostring)' "thinking 1"
event PreToolUse '"tool_name":"Bash","tool_input":{"command":"bun run   verify\nsecond line"}'
check "a command shows its first line, squeezed" '.detail' "bun run verify"
check "the turn keeps its steps" '[.recent[] | .tool + ":" + .detail] | join(", ")' "Edit:worker.ts, Bash:bun run verify"
event Notification '"message":"Claude needs your permission to use Bash"'
check "a permission request waits for you" '.phase + " | " + .message' "waiting | Claude needs your permission to use Bash"
event PostToolUse '"tool_name":"Bash","tool_input":{"command":"bun run verify"}'
check "approved, back to thinking" '.phase' "thinking"
event PreToolUse '"tool_name":"mcp__claude_ai_Gmail__search_threads","tool_input":{}'
check "an MCP tool reads server · tool" '.detail' "claude_ai_Gmail · search_threads"
event Stop
check "the turn ends, timed" '.phase + " " + (.lastTurnSeconds >= 0|tostring) + " " + (.turnStartedAt == null|tostring)' "done true true"
event Notification '"message":"Claude is waiting for your input"'
check "the idle reminder is no request" '.phase' "done"
DAY="$CTB_DIR/stats/$(date +%Y-%m-%d).json"
got="$(jq -r '"\(.turns) \(.tools) \(.edits)"' "$DAY")"
[ "$got" = "1 3 1" ] && { pass=$((pass + 1)); echo "  ok    the day counts the turn, its tools and files"; } || { fail=$((fail + 1)); echo "  FAIL  day stats: wanted '1 3 1', got '$got'"; }

echo "hooks at once"
event UserPromptSubmit
for i in $(seq 1 20); do event PreToolUse '"tool_name":"Read","tool_input":{"file_path":"/repo/a.ts"}' & done
wait
check "20 parallel tool calls count 20" '.toolCount' "20"

echo "never in Claude's way"
out="$(printf 'not json' | "$HOOK")"; code=$?
[ "$code" = 0 ] && [ -z "$out" ] && { pass=$((pass + 1)); echo "  ok    garbage in: exit 0, no output"; } || { fail=$((fail + 1)); echo "  FAIL  garbage in: exit $code, output '$out'"; }
out="$(event PreToolUse '"tool_name":"Read","tool_input":{}')"; code=$?
[ "$code" = 0 ] && [ -z "$out" ] && { pass=$((pass + 1)); echo "  ok    a normal event prints nothing, exits 0"; } || { fail=$((fail + 1)); echo "  FAIL  normal event: exit $code, output '$out'"; }
start=$(perl -MTime::HiRes=time -e 'printf "%.0f", time*1000')
for i in $(seq 1 20); do event PreToolUse '"tool_name":"Read","tool_input":{"file_path":"/repo/a.ts"}'; done
ms=$(( ($(perl -MTime::HiRes=time -e 'printf "%.0f", time*1000') - start) / 20 ))
[ "$ms" -lt 100 ] && { pass=$((pass + 1)); echo "  ok    ${ms} ms an event"; } || { fail=$((fail + 1)); echo "  FAIL  ${ms} ms an event (wanted under 100)"; }

echo "the end"
event SessionEnd '"reason":"exit"'
[ ! -e "$FILE" ] && { pass=$((pass + 1)); echo "  ok    SessionEnd removes the session"; } || { fail=$((fail + 1)); echo "  FAIL  the session file is still there"; }

echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
