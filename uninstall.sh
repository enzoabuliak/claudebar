#!/bin/bash
# Removes ClaudeBar: its Touch Bar items, the daemon, and its Claude Code hooks.
# Leaves your config folder (~/.claudebar) unless you pass --purge.
set -euo pipefail
cd "$(dirname "$0")"

DIR="$HOME/.claudebar"
APP_DEST="$HOME/Applications/ClaudeBar.app"
SETTINGS="$HOME/.claude/settings.json"
RELAY="$DIR/claudebar-relay.sh"

echo "Stopping daemon"
# Remove the LaunchAgent first, or launchd would restart the daemon we kill.
launchctl bootout "gui/$(id -u)/dev.claudebar.daemon" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/dev.claudebar.daemon.plist"
pkill -x ClaudeBar 2>/dev/null || true

echo "Removing ClaudeBar's BetterTouchTool items"
if pgrep -x BetterTouchTool >/dev/null 2>&1; then
  python3 packaging/btt_setup.py uninstall || true
fi

echo "Removing Claude Code hooks from $SETTINGS"
if [ -f "$SETTINGS" ]; then
  python3 - "$SETTINGS" "$RELAY" <<'PYEOF'
import json, sys
settings_path, relay = sys.argv[1], sys.argv[2]
with open(settings_path) as f:
    settings = json.load(f)
hooks = settings.get("hooks", {})
for event, entries in list(hooks.items()):
    kept = []
    for e in entries:
        e["hooks"] = [h for h in e.get("hooks", []) if h.get("command") != relay]
        if e.get("hooks"):
            kept.append(e)
    if kept:
        hooks[event] = kept
    else:
        del hooks[event]
with open(settings_path, "w") as f:
    json.dump(settings, f, indent=2); f.write("\n")
sl = settings.get("statusLine") or {}
if sl.get("command") == relay.replace("claudebar-relay.sh", "bin/claudebar-statusline"):
    del settings["statusLine"]   # ours only; a status line you set yourself stays
    with open(settings_path, "w") as f:
        json.dump(settings, f, indent=2); f.write("\n")
print("  hooks removed")
PYEOF
fi

echo "Removing app"
rm -rf "$APP_DEST"

if [ "${1:-}" = "--purge" ]; then
  echo "Purging $DIR"
  rm -rf "$DIR"
fi

echo "Done."
