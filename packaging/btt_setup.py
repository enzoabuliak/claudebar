#!/usr/bin/env python3
"""Create (or remove) ClaudeBar's Touch Bar items inside the user's live
BetterTouchTool — so they coexist with AquaTouch instead of fighting it for the
bar. All items are tagged by the script they run, so we can find and delete our
own on reinstall/uninstall without touching anything else.

Usage:
    btt_setup.py install     # (re)create items; prints the status widget UUID
    btt_setup.py uninstall   # remove our items

Verified against BetterTouchTool with AquaTouch v3.6.10:
  - Shell Script Widget  = BTTTriggerType 642 (BTTTouchBarShellScriptString)
  - Touch Bar Button     = BTTTriggerType 629
  - "Execute Shell Script or Task" action = BTTPredefinedActionType 206,
    with BTTShellTaskActionConfig in the ":::"-delimited form
    "<shell>:::<params>:::<name>".
"""
import json
import os
import subprocess
import sys

HELPER = "$HOME/.claudebar/bin/claudebar"
WIDGET_CAT = 'cat "$HOME/.claudebar/widget.json" 2>/dev/null || echo \'{"text":"✳"}\''
# Substrings that identify an item as ours.
MARKERS = [".claudebar/bin/claudebar", ".claudebar/widget.json"]


def osa(script: str) -> str:
    out = subprocess.run(["osascript", "-e", script], capture_output=True, text=True)
    return out.stdout.strip()


def add_trigger(trigger: dict) -> str:
    esc = json.dumps(trigger).replace("\\", "\\\\").replace('"', '\\"')
    return osa(f'tell application "BetterTouchTool" to add_new_trigger "{esc}"')


def delete_trigger(uuid: str) -> None:
    osa(f'tell application "BetterTouchTool" to delete_trigger "{uuid}"')


def is_ours(trigger: dict) -> bool:
    blob = json.dumps(trigger)
    return any(m in blob for m in MARKERS)


def remove_existing() -> int:
    raw = osa('tell application "BetterTouchTool" to get_triggers')
    try:
        triggers = json.loads(raw)
    except Exception:
        return 0
    removed = 0
    for t in triggers if isinstance(triggers, list) else []:
        if is_ours(t) and t.get("BTTUUID"):
            delete_trigger(t["BTTUUID"])
            removed += 1
    return removed


def button(name: str, script_arg: str, color: str, order: int, font_size: int = 15) -> dict:
    return {
        "BTTTriggerType": 629,
        "BTTTriggerClass": "BTTTriggerTypeTouchBar",
        "BTTTouchBarButtonName": name,
        "BTTOrder": order,
        "BTTTriggerConfig": {
            "BTTTouchBarButtonColor": color,
            "BTTTouchBarFontColor": "255,255,255,255",
            "BTTTouchBarFontSize": font_size,
        },
        "BTTActionsToExecute": [{
            "BTTPredefinedActionType": 206,
            "BTTPredefinedActionName": "Execute Shell Script  or  Task",
            "BTTShellTaskActionScript": f"{HELPER} {script_arg}",
            "BTTShellTaskActionConfig": f"/bin/bash:::-c:::claudebar {script_arg}",
        }],
    }


def status_widget(order: int) -> dict:
    return {
        "BTTTriggerType": 642,
        "BTTTriggerClass": "BTTTriggerTypeTouchBar",
        "BTTTouchBarButtonName": "ClaudeBar Status",
        "BTTOrder": order,
        "BTTTouchBarShellScriptString": WIDGET_CAT,
        "BTTTouchBarScriptUpdateInterval": 1,
        "BTTShellScriptWidgetGestureConfig": "/bin/bash:::-c",
        "BTTTriggerConfig": {
            "BTTTouchBarButtonColor": "40,40,42,255",
            "BTTTouchBarFontColor": "255,255,255,255",
            "BTTTouchBarFontSize": 14,
        },
    }


def load_config() -> dict:
    path = os.path.expanduser("~/.claudebar/config.json")
    try:
        with open(path) as f:
            return json.load(f)
    except Exception:
        return {}


def install() -> None:
    remove_existing()
    cfg = load_config()

    order = 0
    status_uuid = add_trigger(status_widget(order))
    order += 1

    for name, verb, color in [
        ("✓ Allow", "allow", "40,110,60,255"),
        ("✕ Deny", "deny", "150,50,45,255"),
        ("∞ Always", "always", "50,90,150,255"),
        ("⎋ Stop", "interrupt", "70,70,72,255"),
    ]:
        add_trigger(button(name, verb, color, order))
        order += 1

    # Optional skill buttons (label → types the command).
    for skill in (cfg.get("skills") or [])[:4]:
        if isinstance(skill, dict):
            label, command = skill.get("label", skill.get("command", "")), skill.get("command", "")
        else:
            label, command = skill, skill
        if not command:
            continue
        # skill verb carries the command as a second word-safe argument.
        add_trigger(button(label, f'skill "{command}"', "55,55,58,255", order, font_size=13))
        order += 1

    if cfg.get("offerSkipPermissions", True):
        add_trigger(button("⚡ skip", "skip", "90,70,20,255", order))
        order += 1

    # The daemon must refresh whatever UUID BTT actually assigned to the widget.
    print(status_uuid)


def uninstall() -> None:
    n = remove_existing()
    print(f"removed {n} ClaudeBar item(s)")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "install"
    if cmd == "install":
        install()
    elif cmd == "uninstall":
        uninstall()
    else:
        print(f"unknown command: {cmd}", file=sys.stderr)
        sys.exit(1)
