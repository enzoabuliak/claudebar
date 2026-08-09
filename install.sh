#!/bin/bash
# ClaudeBar installer. ClaudeBar is a headless daemon that bridges Claude Code
# into BetterTouchTool, so your existing Touch Bar setup (e.g. AquaTouch) gains
# live Claude status and one-tap permission answers.
#
#   1. installs the daemon app to ~/Applications
#   2. installs the hook relay + button helper to ~/.claudebar
#   3. registers Claude Code hooks in ~/.claude/settings.json (merged, never clobbered)
#   4. writes a starter config if you don't have one
#   5. creates ClaudeBar's Touch Bar items inside your live BetterTouchTool
#   6. launches the daemon
set -euo pipefail
cd "$(dirname "$0")"

APP_SRC="build/ClaudeBar.app"
APP_DEST="$HOME/Applications/ClaudeBar.app"
DIR="$HOME/.claudebar"
SETTINGS="$HOME/.claude/settings.json"
RELAY="$DIR/claudebar-relay.sh"

if [ ! -d "$APP_SRC" ]; then
  echo "No build found — run 'make' first." >&2
  exit 1
fi

echo "Installing daemon to $APP_DEST"
mkdir -p "$HOME/Applications" "$DIR/bin" "$HOME/.claude"
pkill -x ClaudeBar 2>/dev/null && sleep 1 || true
rm -rf "$APP_DEST"
cp -R "$APP_SRC" "$APP_DEST"

echo "Installing hook relay + button helper to $DIR"
cp hooks/claudebar-relay.sh "$RELAY"
cp bin/claudebar "$DIR/bin/claudebar"
chmod +x "$RELAY" "$DIR/bin/claudebar"

if [ ! -f "$DIR/config.json" ]; then
  echo "Writing starter config to $DIR/config.json"
  cat > "$DIR/config.json" <<'EOF'
{
  "skills": [
    { "label": "/review", "command": "/code-review" },
    { "label": "/simplify", "command": "/simplify" }
  ],
  "showUsage": true,
  "offerSkipPermissions": true,
  "readProjectCommands": true
}
EOF
fi

echo "Registering Claude Code hooks in $SETTINGS"
python3 - "$SETTINGS" "$RELAY" <<'PYEOF'
import json, os, sys

settings_path, relay = sys.argv[1], sys.argv[2]
settings = {}
if os.path.exists(settings_path):
    with open(settings_path) as f:
        settings = json.load(f)

hooks = settings.setdefault("hooks", {})
relay_hook = {"type": "command", "command": relay}
# Tool events get a "*" matcher; lifecycle events don't take one.
tool_events = ["PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest"]
plain_events = ["SessionStart", "SessionEnd", "Notification", "Stop", "UserPromptSubmit"]

def already_registered(entries):
    return any(h.get("command") == relay for e in entries for h in e.get("hooks", []))

for event in tool_events:
    entries = hooks.setdefault(event, [])
    if not already_registered(entries):
        entries.append({"matcher": "*", "hooks": [relay_hook]})

for event in plain_events:
    entries = hooks.setdefault(event, [])
    if not already_registered(entries):
        entries.append({"hooks": [relay_hook]})

with open(settings_path, "w") as f:
    json.dump(settings, f, indent=2)
    f.write("\n")
print("  hooks registered")
PYEOF

echo "Creating ClaudeBar's items in BetterTouchTool"
if pgrep -x BetterTouchTool >/dev/null 2>&1; then
  STATUS_UUID="$(python3 packaging/btt_setup.py install || true)"
  if [ -n "${STATUS_UUID:-}" ]; then
    echo "  status widget: $STATUS_UUID"
    python3 - "$DIR/config.json" "$STATUS_UUID" <<'PYEOF'
import json, sys
path, uuid = sys.argv[1], sys.argv[2]
with open(path) as f: cfg = json.load(f)
cfg["statusWidgetUUID"] = uuid
with open(path, "w") as f:
    json.dump(cfg, f, indent=2); f.write("\n")
PYEOF
  fi
else
  echo "  BetterTouchTool isn't running — start it, then run: make btt"
fi

echo
echo "Launching ClaudeBar…"
open "$APP_DEST"
echo
echo "First-run checklist:"
echo "  • Accessibility: macOS will ask so the Stop/skip/skill buttons can send"
echo "    keys to your terminal — approve ClaudeBar in System Settings > Privacy."
echo "  • Automation: the first Touch Bar action will ask to control"
echo "    BetterTouchTool — approve it."
echo "  • Start a 'claude' session in your terminal. Your Touch Bar keeps your"
echo "    AquaTouch layout and gains the ClaudeBar status + buttons."
