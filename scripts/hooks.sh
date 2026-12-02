#!/bin/bash
# `hooks.sh add|remove`: puts ctb-hook in ~/.claude/settings.json on every event the Touch Bar needs, or takes it
# out, leaving every other setting and hook as it was. Adding twice leaves one set. A backup is kept beside it.
set -euo pipefail
source "$(dirname "$0")/config.sh"
MODE="${1:?usage: hooks.sh add|remove}"
SETTINGS="${CTB_SETTINGS:-$CLAUDE_DIR/settings.json}"
HOOK="$CTB_HOOK"
[ -f "$SETTINGS" ] || echo '{}' > "$SETTINGS"
cp "$SETTINGS" "$SETTINGS.bak-touchbar"
TMP="$(mktemp)"
jq --arg cmd "$HOOK" --arg mode "$MODE" '
  def ours: {type: "command", command: $cmd, timeout: 5};
  # Ours out first, dropping any group or event left empty.
  .hooks = ((.hooks // {})
    | with_entries(.value |= (map(.hooks |= map(select(.command != $cmd))) | map(select(.hooks | length > 0))))
    | with_entries(select(.value | length > 0)))
  | if $mode == "add" then
      reduce ("SessionStart", "UserPromptSubmit", "Notification", "PreCompact", "Stop", "SessionEnd") as $e (.; .hooks[$e] += [{hooks: [ours]}])
      | reduce ("PreToolUse", "PostToolUse") as $e (.; .hooks[$e] += [{matcher: "*", hooks: [ours]}])
      # Held open for Allow or Deny on the Touch Bar, when the app answers them: up to 590 seconds (its `answerWait`).
      | .hooks.PermissionRequest += [{matcher: "*", hooks: [ours | .timeout = 600]}]
    else . end
  | if (.hooks | length) == 0 then del(.hooks) else . end
' "$SETTINGS" > "$TMP"
jq -e . "$TMP" >/dev/null
mv "$TMP" "$SETTINGS"
echo "hooks $MODE: $SETTINGS (backup: $SETTINGS.bak-touchbar)"
