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
import time

HELPER = "$HOME/.claudebar/bin/claudebar"
# What BTT runs when the status widget loads (bin/claudebar-widget). It must be a
# program that cannot fail: with no script text BTT launches "<path> -c" and
# nothing else, which is exactly what makes "/bin/bash -c" print
# "-c: option requires an argument" on the bar.
WIDGET_LAUNCHER = os.path.expanduser("~/.claudebar/bin/claudebar-widget")
STATUS_NAME = "ClaudeBar Status"
STATUS_WIDTH = 200   # points; sized for Renderer.maxStatusChars at 13pt
CONFIG_PATH = os.path.expanduser("~/.claudebar/config.json")
# We record the UUIDs we create here, so removing our items is O(our items)
# rather than scanning the user's entire bar — get_triggers can be 100+ MB on a
# big AquaTouch setup, far too slow to poll.
REGISTRY_PATH = os.path.expanduser("~/.claudebar/btt_items.json")


def osa(script: str) -> str:
    out = subprocess.run(["osascript", "-e", script], capture_output=True, text=True)
    return out.stdout.strip()


def add_trigger(trigger: dict, parent: str = "") -> str:
    esc = json.dumps(trigger).replace("\\", "\\\\").replace('"', '\\"')
    cmd = f'tell application "BetterTouchTool" to add_new_trigger "{esc}"'
    if parent:
        cmd += f' parent_uuid "{parent}"'   # nest under a group / conditional group
    return osa(cmd)


def delete_trigger(uuid: str) -> None:
    osa(f'tell application "BetterTouchTool" to delete_trigger "{uuid}"')


def trigger_exists(uuid: str) -> bool:
    return osa(f'tell application "BetterTouchTool" to get_trigger "{uuid}"').lstrip().startswith("{")


def update_existing(uuid: str, trigger: dict) -> None:
    """Update an item in place by UUID. BTT preserves the item's parent/group,
    so this keeps items wherever the user dragged them (e.g. inside the CAG)."""
    t = dict(trigger)
    t["BTTUUID"] = uuid
    esc = json.dumps(t).replace("\\", "\\\\").replace('"', '\\"')
    osa(f'tell application "BetterTouchTool" to update_trigger "{uuid}" json "{esc}"')


def is_ours(trigger: dict) -> bool:
    # get_triggers omits a widget's script string but keeps its name in
    # BTTTriggerTypeDescription, and keeps a button's shell script — both
    # contain "claudebar", so one case-insensitive check catches every item.
    return "claudebar" in json.dumps(trigger).lower()


def load_registry() -> list:
    try:
        with open(REGISTRY_PATH) as f:
            return json.load(f)
    except Exception:
        return []


def save_registry(data) -> None:
    try:
        with open(REGISTRY_PATH, "w") as f:
            json.dump(data, f)
    except OSError:
        pass


def registry_uuids(reg) -> list:
    """UUIDs from a registry that may be the current dict {slot: uuid} form or a
    legacy list."""
    if isinstance(reg, dict):
        return list(reg.values())
    return list(reg) if isinstance(reg, list) else []


def remove_existing() -> int:
    """Delete every item we previously created, by UUID from the registry."""
    uuids = registry_uuids(load_registry())
    for uuid in uuids:
        delete_trigger(uuid)
    save_registry({})
    if uuids:
        time.sleep(0.3)   # let BTT's async deletes settle before recreating
    return len(uuids)


def remove_by_scan() -> int:
    """Fallback for orphans (e.g. a lost registry): one full get_triggers pass.
    Slow on big bars — only used by `uninstall --scan`."""
    raw = osa('tell application "BetterTouchTool" to get_triggers')
    try:
        triggers = json.loads(raw)
    except Exception:
        return 0
    removed = 0
    for t in triggers if isinstance(triggers, list) else []:
        if isinstance(t, dict) and is_ours(t) and t.get("BTTUUID") and not t.get("BTTIsPureAction"):
            delete_trigger(t["BTTUUID"])
            removed += 1
    return removed


def write_status_uuid(uuid: str) -> None:
    """Point the daemon's config at the widget BTT just created, so instant
    refreshes hit the right widget after any (re)install."""
    try:
        with open(CONFIG_PATH) as f:
            cfg = json.load(f)
    except Exception:
        cfg = {}
    cfg["statusWidgetUUID"] = uuid
    try:
        with open(CONFIG_PATH, "w") as f:
            json.dump(cfg, f, indent=2)
            f.write("\n")
    except OSError:
        pass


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
    # The daemon pushes text/colour into this widget by UUID via
    # update_touch_bar_widget (BTTBridge.pushWidget). BTT also runs the widget's
    # launch path on every load/edit, so that is a program that prints the current
    # text and can't fail (see WIDGET_LAUNCHER). The interval key is
    # BTTScriptUpdateInterval; 0 = no repeating timer, pushes drive updates.
    return {
        "BTTTriggerType": 642,
        "BTTTriggerClass": "BTTTriggerTypeTouchBar",
        "BTTTouchBarButtonName": STATUS_NAME,
        "BTTOrder": order,
        "BTTShellScriptWidgetGestureConfig": f"{WIDGET_LAUNCHER}:::-c",
        "BTTScriptUpdateInterval": 0,
        "BTTTriggerConfig": {
            "BTTTouchBarButtonColor": "40,40,42,255",
            "BTTTouchBarFontColor": "255,255,255,255",
            "BTTTouchBarFontSize": 13,
            # Fixed width: the text changes, the widget doesn't, so the buttons
            # beside it never shift or get pushed off the bar. The renderer caps
            # its text (Renderer.maxStatusChars) to fit this width.
            "BTTTouchBarButtonUseFixedWidth": 1,
            "BTTTouchBarButtonWidth": STATUS_WIDTH,
            "BTTTouchBarItemIconType": 2,
            "BTTTouchBarFreeSpaceAfterButton": "5.000000",
            "BTTTouchBarButtonName": "✳",
        },
    }


def load_config() -> dict:
    path = os.path.expanduser("~/.claudebar/config.json")
    try:
        with open(path) as f:
            return json.load(f)
    except Exception:
        return {}


def desired_items(cfg: dict) -> list:
    """The items ClaudeBar wants on the bar, as (stable_slot_id, trigger) in bar
    order. Slot ids are stable across runs so we can update in place."""
    items: list = []
    order = 0
    items.append(("status", status_widget(order))); order += 1
    for name, verb, color in [
        ("✓ Allow", "allow", "40,110,60,255"),
        ("✕ Deny", "deny", "150,50,45,255"),
        ("∞ Always", "always", "50,90,150,255"),
        ("⎋ Stop", "interrupt", "70,70,72,255"),
    ]:
        items.append((verb, button(name, verb, color, order))); order += 1
    for i, skill in enumerate((cfg.get("skills") or [])[:4]):
        if isinstance(skill, dict):
            label, command = skill.get("label", skill.get("command", "")), skill.get("command", "")
        else:
            label, command = skill, skill
        if not command:
            continue
        items.append((f"skill{i}", button(label, f'skill "{command}"', "55,55,58,255", order, font_size=13)))
        order += 1
    if cfg.get("offerSkipPermissions", True):
        items.append(("skip", button("⚡ skip", "skip", "90,70,20,255", order))); order += 1
    return items


def install() -> None:
    cfg = load_config()
    # If set, nest new items under this container. CAGs have no addressable
    # UUID, so in practice the user drags items into their CAG once — and the
    # update-in-place logic below keeps them there on every later reinstall.
    parent = cfg.get("parentUUID") or ""
    items = desired_items(cfg)

    old = load_registry()
    # Migrate a legacy list registry to slot-keyed form positionally, so an
    # upgrade UPDATES the existing items (preserving their group placement)
    # instead of deleting and recreating them global.
    if isinstance(old, list):
        slots = [slot for slot, _ in items]
        old = dict(zip(slots, old)) if len(old) == len(slots) else {}
    if not isinstance(old, dict):
        old = {}

    registry: dict = {}
    status_uuid = ""
    for slot, trig in items:
        uuid = old.get(slot)
        if uuid and trigger_exists(uuid):
            update_existing(uuid, trig)        # keeps it wherever it lives (e.g. the CAG)
        else:
            uuid = add_trigger(trig, parent)   # genuinely new → create (global unless parent set)
        registry[slot] = uuid
        if slot == "status":
            status_uuid = uuid

    # Remove items whose slot is no longer wanted (e.g. a dropped skill).
    for slot, uuid in old.items():
        if slot not in registry:
            delete_trigger(uuid)

    save_registry(registry)
    write_status_uuid(status_uuid)
    print(status_uuid)


def uninstall(scan: bool = False) -> None:
    n = remove_existing()
    if scan:
        n += remove_by_scan()
    print(f"removed {n} ClaudeBar item(s)")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "install"
    if cmd == "install":
        install()
    elif cmd == "uninstall":
        uninstall(scan="--scan" in sys.argv)
    else:
        print(f"unknown command: {cmd}", file=sys.stderr)
        sys.exit(1)
