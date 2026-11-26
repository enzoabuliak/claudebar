# ClaudeBar → BTT/AquaTouch — verified findings

Live-tested on MacBookPro17,1 (M1), macOS 27, BTT running from ~/Applications,
AquaTouch v3.6.10, Claude Code 2.1.220.

## BetterTouchTool control (all confirmed live)
- AppleScript bridge works with NO shared secret; the HTTP server on port 12345
  is configured but not actually serving (curl → connection refused). Use
  AppleScript.
- `set_persistent_string_variable` / `get_string_variable`: round-trip OK.
- `add_new_trigger "<json>"` returns the created trigger's UUID. It **honored a
  requested BTTUUID for a 642 widget** but **reassigned its own UUID for a 629
  button** — so always use the returned UUID; the installer writes the status
  widget's returned UUID into config.
- `delete_trigger "<uuid>"`, `get_trigger`, `get_triggers` all work.
- `execute_assigned_actions_for_trigger "<uuid>"` DOES run a 629 button's shell
  action (once the target script exists) — used it to answer a live hook.

## Trigger JSON (from AquaTouch's own triggers — ground truth)
- Shell Script Widget: `BTTTriggerType 642`, `BTTTouchBarShellScriptString`,
  `BTTTouchBarScriptUpdateInterval` (seconds). BTT parses JSON stdout for
  `text` / `background_color` / `font_color`.
- Touch Bar Button: `BTTTriggerType 629`.
- "Execute Shell Script or Task" action: `BTTPredefinedActionType 206` (NOT 94
  — 94 is Show Color Picker; the web doc was wrong). Fields:
  `BTTShellTaskActionScript` (the script) and `BTTShellTaskActionConfig` in the
  `:::`-delimited form `"/bin/bash:::-c:::<name>"`.

## Claude Code hooks
- `PermissionRequest` is a dedicated, blocking event with `tool_name`,
  `tool_input`, `tool_use_id`; its stdout decides the prompt via
  `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow|deny","permissionRules":[…]}}}`.
- `Notification` carries `notification_type` (`permission_prompt`, …) — key off
  that, not English substring.
- `PreToolUse` fires for every tool call; `PostToolUse`/`Stop` end activity.
- Transcript usage: current context = latest assistant message's
  `input_tokens + cache_read + cache_creation` (goes up/down); cumulative buckets
  are for cost only. 0.1.0 summed input → wrong.

## Socket protocol
- macOS `nc -U <sock>` (no flags): sends stdin, holds the connection, prints the
  daemon's reply, exits 0. `-N` is unsupported (errors). The daemon detects a
  complete request by decoding a whole JSON object (not by EOF), so a plain nc
  works for both fire-and-forget and the blocking permission round-trip.

## End-to-end proven
- SessionStart/PreToolUse → widget.json updates (working state, activity, elapsed).
- PermissionRequest → amber prompt; hook blocks; `claudebar allow|deny|always`
  → correct decision JSON back to the blocked hook; SessionEnd/timeout → empty
  reply → Claude falls back to its own prompt.
- A real BTT 629 button fired via BTT answered a live blocked hook.

## Not done / boundaries
- Paging of skill buttons: skills are capped (first 4) rather than paged.
- Auto-hiding the buttons only during a prompt would need a BTT conditional
  activation group (base64 predicates) — left to the user to arrange; default is
  always-visible compact buttons.
- Physical finger-tap on the bar and desktop-app PermissionRequest emission are
  the only two things not machine-verifiable here — user-verified.
