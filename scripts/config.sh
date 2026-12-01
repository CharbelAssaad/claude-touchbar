# Read by build.sh, install.sh, uninstall.sh and scripts/hooks.sh. Each value can be set in the environment instead:
#
#   CTB_ID=com.example.claude-touchbar ./install.sh
#
# The app's bundle identifier, also the LaunchAgent's label and the `defaults` domain of its settings.
CTB_ID="${CTB_ID:-io.github.claude-touchbar}"
# Claude Code's own folder: ~/.claude, unless Claude Code is pointed elsewhere with CLAUDE_CONFIG_DIR.
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
# Where the app is installed.
CTB_APP_DIR="${CTB_APP_DIR:-$HOME/Applications}"

# Derived: the hook's folder (its binary, the session files, the daily totals) and the installed pieces.
CTB_DATA="$CLAUDE_DIR/touchbar"
CTB_HOOK="$CTB_DATA/bin/ctb-hook"
CTB_APP="$CTB_APP_DIR/ClaudeTouchBar.app"
CTB_PLIST="$HOME/Library/LaunchAgents/$CTB_ID.plist"
