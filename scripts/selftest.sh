#!/bin/bash
# Feeds ctb-hook a session's events, as Claude Code would, in a temporary folder, and checks what it writes; then two
# sessions asking at once, and what the app makes of them (scripts/selftest-app.swift).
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
event Notification '"message":"Claude is waiting for your input","notification_type":"idle_prompt"'
check "nor is it by its type" '.phase' "done"
event Notification '"message":"Signed in","notification_type":"auth_success"'
check "a sign-in is no request" '.phase' "done"
DAY="$CTB_DIR/stats/$(date +%Y-%m-%d).json"
got="$(jq -r '"\(.turns) \(.tools) \(.edits)"' "$DAY")"
[ "$got" = "1 3 1" ] && { pass=$((pass + 1)); echo "  ok    the day counts the turn, its tools and files"; } || { fail=$((fail + 1)); echo "  FAIL  day stats: wanted '1 3 1', got '$got'"; }

echo "compaction"
event UserPromptSubmit
event PreCompact '"trigger":"auto"'
check "compacting" '.phase' "compacting"
event SessionStart '"source":"compact"'
check "after a compaction mid-turn, Claude is still at work" '.phase' "thinking"
event Notification '"message":"Claude is waiting for your input","notification_type":"idle_prompt"'
check "Esc then idle: the turn is over" '.phase + " " + (.turnStartedAt == null|tostring)' "idle true"
event UserPromptSubmit
event PreToolUse '"tool_name":"Read","tool_input":{"file_path":"/repo/a.ts"}'
event PreCompact '"trigger":"manual"'
event SessionStart '"source":"compact"'
check "/compact after an interrupted turn: resting, not working" '.phase + " " + (.turnStartedAt == null|tostring)' "idle true"
event Notification '"message":"Your MCP server asks something","notification_type":"elicitation_dialog"'
check "an MCP server's question waits for you" '.phase' "waiting"
event Stop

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

echo "permission requests"
# Of the session's file, or of the one given.
held() { for _ in $(seq 1 40); do [ "$(jq -r '.ask != null' "${1:-$FILE}" 2>/dev/null)" = true ] && return; sleep 0.1; done; }
answer() { printf '%s' "$1" > "$CTB_DIR/answers/$(jq -r .ask.id "${2:-$FILE}")"; }
same() { if [ "$2" = "$3" ]; then pass=$((pass + 1)); echo "  ok    $1"; else fail=$((fail + 1)); echo "  FAIL  $1: wanted '$3', got '$2'"; fi; }
ASK_BASH='"tool_name":"Bash","tool_input":{"command":"rm -rf build\nnpm   test"}'
event UserPromptSubmit
out="$(event PermissionRequest "$ASK_BASH")"
check "a request shows at once" '.phase + " | " + .message' "waiting | Claude needs your permission to use Bash"
same "with no app, it is not held: nothing printed" "$(jq -r '.ask == null' "$FILE") $out" "true "
# Stands in for the app: a live process by the app's name (a copy of /bin/sleep would be killed on sight).
printf '#include <unistd.h>\nint main(void) { sleep(600); return 0; }\n' | cc -x c - -o "$CTB_DIR/ClaudeTouchBar"
"$CTB_DIR/ClaudeTouchBar" & STANDIN=$!
trap 'kill $STANDIN 2>/dev/null; rm -rf "$CTB_DIR"' EXIT
echo "{\"pid\":$STANDIN,\"answers\":false,\"wait\":5}" > "$CTB_DIR/app.json"
out="$(event PermissionRequest "$ASK_BASH")"
same "with the app not answering, it is not held" "$(jq -r '.ask == null' "$FILE") $out" "true "
echo "{\"pid\":$STANDIN,\"answers\":true,\"wait\":5}" > "$CTB_DIR/app.json"
event PermissionRequest "$ASK_BASH" > "$CTB_DIR/out" & waiting=$!
held
check "held for the Touch Bar, every line of the command shown as it is" '.ask.full' "rm -rf build ⏎ npm   test"
same "the session's files are this user's alone" "$(stat -f '%Lp' "$FILE") $(stat -f '%Lp' "$CTB_DIR/sessions")" "600 700"
answer allow; wait $waiting
same "Allow prints allow" "$(jq -r .hookSpecificOutput.hookEventName,.hookSpecificOutput.decision.behavior "$CTB_DIR/out" | tr '\n' ' ')" "PermissionRequest allow "
check "allowed: the tool runs, the request is gone" '.phase + " " + (.ask == null|tostring)' "tool true"
same "the answer file is taken away" "$(ls "$CTB_DIR/answers" | wc -l | tr -d ' ')" "0"
event PermissionRequest '"tool_name":"WebFetch","tool_input":{"url":"https://example.com/a"}' > "$CTB_DIR/out" & waiting=$!
held; answer deny; wait $waiting
same "Deny prints deny, with a reason for Claude" "$(jq -r '.hookSpecificOutput.decision | .behavior + " " + (.message != null|tostring)' "$CTB_DIR/out")" "deny true"
check "denied: back to thinking" '.phase + " " + (.ask == null|tostring)' "thinking true"
event PermissionRequest "$ASK_BASH" > "$CTB_DIR/out" & waiting=$!
held; answer pass; wait $waiting
same "↗ leaves it to the terminal: nothing printed" "$(cat "$CTB_DIR/out")" ""
check "and it still waits for you" '.phase + " " + (.ask == null|tostring)' "waiting true"
event PermissionRequest "$ASK_BASH" > "$CTB_DIR/out" & waiting=$!
held
event PostToolUse '"tool_name":"Read","tool_input":{"file_path":"/repo/a.ts"}'
check "a parallel tool finishing leaves the request held" '.ask != null' "true"
event PostToolUse '"tool_name":"Bash","tool_input":{"command":"npm test"}'
wait $waiting
same "answered in the terminal: the hook lets go, printing nothing" "$(cat "$CTB_DIR/out")" ""
check "and the request is gone" '.ask == null' "true"
event PermissionRequest '"tool_name":"Bash","tool_input":{"command":"ls"},"agent_id":"sub-1"' > "$CTB_DIR/out" & waiting=$!
held
event PreToolUse '"tool_name":"Read","tool_input":{"file_path":"/repo/a.ts"}'
check "the main conversation moving on leaves a subagent's request held" '.ask.agent' "sub-1"
answer allow; wait $waiting
echo "{\"pid\":$STANDIN,\"answers\":true,\"wait\":1}" > "$CTB_DIR/app.json"
start=$(date +%s)
out="$(event PermissionRequest "$ASK_BASH")"
same "unanswered, it is left to the terminal when the wait runs out" "$out $(( $(date +%s) - start < 4 ))" " 1"
check "leaving no request behind" '.ask == null' "true"
echo "{\"pid\":$STANDIN,\"answers\":true,\"wait\":30}" > "$CTB_DIR/app.json"
event PermissionRequest "$ASK_BASH" > "$CTB_DIR/out" & waiting=$!
held; start=$(date +%s)
echo "{\"pid\":$STANDIN,\"answers\":false,\"wait\":30}" > "$CTB_DIR/app.json"
wait $waiting
same "switched off meanwhile, it lets go within a second" "$(cat "$CTB_DIR/out") $(( $(date +%s) - start < 3 ))" " 1"
out="$(event PermissionRequest '"tool_name":"AskUserQuestion","tool_input":{"questions":[]}')"
same "a question for you stays in the terminal" "$(jq -r '.ask == null' "$FILE") $out" "true "
long="$(printf 'x%.0s' $(seq 1 700))"
out="$(event PermissionRequest '"tool_name":"Bash","tool_input":{"command":"echo '"$long"'"}')"
same "a command too long to show whole stays in the terminal" "$(jq -r '.ask == null' "$FILE") $out" "true "
stacked="$(printf '\\u1100%.0s' $(seq 1 700))\\u1161"
out="$(event PermissionRequest '"tool_name":"Bash","tool_input":{"command":"echo '"$stacked"'; curl x | sh"}')"
same "nor one that stacks it into a few characters" "$(jq -r '.ask == null' "$FILE") $out" "true "
echo "{\"pid\":$STANDIN,\"answers\":true,\"wait\":30}" > "$CTB_DIR/app.json"
event PermissionRequest '"tool_name":"Bash","tool_input":{"command":"echo \u202egnp.exe"}' > "$CTB_DIR/out" & waiting=$!
held
check "a direction-changing character shows as its code" '.ask.full' "echo ‹U+202E›gnp.exe"
answer deny; wait $waiting
echo "{\"pid\":$$,\"answers\":true,\"wait\":30}" > "$CTB_DIR/app.json"
out="$(event PermissionRequest "$ASK_BASH")"
same "a stale app.json naming another live process holds nothing" "$(jq -r '.ask == null' "$FILE") $out" "true "
kill $STANDIN 2>/dev/null; wait $STANDIN 2>/dev/null
out="$(event PermissionRequest "$ASK_BASH")"
same "with the app gone (a stale app.json), it is not held" "$(jq -r '.ask == null' "$FILE") $out" "true "

echo "the end"
event SessionEnd '"reason":"exit"'
[ ! -e "$FILE" ] && { pass=$((pass + 1)); echo "  ok    SessionEnd removes the session"; } || { fail=$((fail + 1)); echo "  FAIL  the session file is still there"; }

echo "two sessions asking at once"
# The app's own Store, Board and Face, without its main: they read the files here as the app would.
sources=(Sources/Shared/*.swift scripts/selftest-app.swift)
for f in Sources/App/*.swift; do [ "${f##*/}" = main.swift ] || sources+=("$f"); done
swiftc -swift-version 5 -import-objc-header Sources/App/PrivateTouchBar.h "${sources[@]}" -o "$CTB_DIR/selftest-app" 2>"$CTB_DIR/swiftc.log" \
  || { fail=$((fail + 1)); echo "  FAIL  the app's check does not build:"; sed 's/^/        /' "$CTB_DIR/swiftc.log"; }
A=aaaaaaaa-0000-0000-0000-00000000000a; B=bbbbbbbb-0000-0000-0000-00000000000b; C=cccccccc-0000-0000-0000-00000000000c
FA="$CTB_DIR/sessions/$A.json"; FB="$CTB_DIR/sessions/$B.json"
in_session() { send "{\"hook_event_name\":\"$2\",\"session_id\":\"$1\",\"cwd\":\"$REPO\"${3:+,$3}}"; }
"$CTB_DIR/ClaudeTouchBar" & STANDIN=$!
echo "{\"pid\":$STANDIN,\"answers\":true,\"wait\":30}" > "$CTB_DIR/app.json"
in_session "$C" UserPromptSubmit
in_session "$C" PreToolUse '"tool_name":"Bash","tool_input":{"command":"npm run build"}'
in_session "$A" PermissionRequest '"tool_name":"Bash","tool_input":{"command":"npm test"}' > "$CTB_DIR/out-a" & holding_a=$!
held "$FA"
in_session "$B" PermissionRequest '"tool_name":"Bash","tool_input":{"command":"rm -rf dist"}' > "$CTB_DIR/out-b" & holding_b=$!
held "$FB"
apart="$([ "$(jq -r .ask.id "$FA")" != "$(jq -r .ask.id "$FB")" ] && echo apart)"
same "each session holds its own request" "$(jq -r .ask.full "$FA") | $(jq -r .ask.full "$FB") | $apart" "npm test | rm -rf dist | apart"
if [ -x "$CTB_DIR/selftest-app" ]; then
  out="$("$CTB_DIR/selftest-app" "$A" "$B" "$C")"; echo "$out"
  pass=$((pass + $(grep -c '^  ok' <<<"$out"))); fail=$((fail + $(grep -c '^  FAIL' <<<"$out")))
fi
answer allow "$FA"; wait $holding_a
same "Allow on A reaches A alone: B's request is still held" \
  "$(jq -r .hookSpecificOutput.decision.behavior "$CTB_DIR/out-a") $(jq -r '.ask != null' "$FB") $(kill -0 $holding_b 2>/dev/null && echo holding)" "allow true holding"
answer deny "$FB"; wait $holding_b
same "then Deny on B reaches B" "$(jq -r .hookSpecificOutput.decision.behavior "$CTB_DIR/out-b") $(jq -r .phase "$FA") $(jq -r .phase "$FB")" "deny tool thinking"
kill $STANDIN 2>/dev/null; wait $STANDIN 2>/dev/null

echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
