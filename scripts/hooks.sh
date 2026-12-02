#!/bin/bash
# `hooks.sh add|remove`: puts ctb-hook in ~/.claude/settings.json on every event the Touch Bar needs, or takes it
# out, leaving every other setting and hook as it was. Adding twice leaves one set. A backup is kept beside it.
# CTB_SETTINGS points it at another settings file (the self-test's, or a project's).
set -euo pipefail
source "$(dirname "$0")/config.sh"
MODE="${1:?usage: hooks.sh add|remove}"
SETTINGS="${CTB_SETTINGS:-$CLAUDE_DIR/settings.json}"
HOOK="$CTB_HOOK"
if [ ! -f "$SETTINGS" ]; then
  [ "$MODE" = remove ] && { echo "hooks remove: no $SETTINGS, nothing to do"; exit 0; }
  mkdir -p "$(dirname "$SETTINGS")"
  (umask 077; echo '{}' > "$SETTINGS")
fi
cp "$SETTINGS" "$SETTINGS.bak-touchbar"
# Replaced in one rename, so Claude Code (which watches the file) never reads half of it; through a symlink (into a
# dotfiles repository), the file it points to is the one replaced.
TARGET="$(realpath "$SETTINGS")"
TMP="$(mktemp "$(dirname "$TARGET")/.settings.json.XXXXXX")"
trap 'rm -f "$TMP"' EXIT
jq --arg cmd "$HOOK" --arg mode "$MODE" '
  # Quoted, as Claude Code runs it through the shell: a folder name with a space must not split it.
  def ours: {type: "command", command: ($cmd | @sh), timeout: 5};
  # Ours out first (quoted, or unquoted as earlier versions wrote it), dropping any group or event left empty.
  .hooks = ((.hooks // {})
    | with_entries(.value |= (map(.hooks |= map(select(.command != $cmd and .command != ($cmd | @sh)))) | map(select(.hooks | length > 0))))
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
mv "$TMP" "$TARGET"
echo "hooks $MODE: $SETTINGS (backup: $SETTINGS.bak-touchbar)"
