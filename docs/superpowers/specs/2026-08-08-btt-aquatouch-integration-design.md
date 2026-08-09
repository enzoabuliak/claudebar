# ClaudeBar → BetterTouchTool / AquaTouch Integration

**Date:** 2026-08-08
**Status:** Approved (build authorized)
**Fork:** github.com/enzoabuliak/claudebar (upstream: TouchMyBar/claudebar)

## Problem

ClaudeBar 0.1.0 is a standalone menu-bar app that presents its *own* system-modal
`NSTouchBar`. On a machine already running BetterTouchTool + the AquaTouch preset,
that design **competes with BTT for ownership of the Touch Bar** — only one process
can own the bar at a time. The goal is to deliver ClaudeBar's capabilities *inside*
the user's existing AquaTouch setup, and to add substantially more (the user chose
"make it do more" across all four feature clusters).

## Approach: headless daemon + BTT bridge

ClaudeBar becomes a **headless daemon** (`claudebard`). It never draws the Touch Bar.
Instead:

```
Claude Code hooks ──unix socket──▶ claudebard ──AppleScript──▶ BetterTouchTool
   (relay.sh)                       (session state)   (set vars, refresh widgets)
                                          ▲                        │
                                          │                    AquaTouch renders
                                    response FIFO               native widgets
                                          │                        │
                                    claudebar helper ◀──button tap──┘
                                       (BTT runs shell script)
```

Three channels, all validated live on the target machine (MacBookPro17,1, macOS 27,
BTT running from ~/Applications, AquaTouch v3.6.10):

1. **State into the bar.** The daemon writes a compact state file and pushes to BTT
   via `osascript … set_persistent_string_variable` + `refresh_widget`. Confirmed:
   set/get round-trip works with no shared secret. BTT script widgets also self-poll
   the state file on an interval as a liveness fallback if the daemon is down.
2. **Actions out of the bar.** BTT buttons run `claudebar <verb>`; the helper writes
   the user's decision into the pending request's response FIFO.
3. **Answering permissions for real.** Uses Claude Code's `PermissionRequest` hook
   (blocking, 600s default) whose stdout can carry
   `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"|"deny", "updatedInput":…, "permissionRules":[…]}}}`.
   No more typing `"1"`/`"2"` into the terminal.

### Why not the AquaTouch "extension" path

AquaTouch extensions (AquaPlugins) are merged manually via the project's Discord and
BTT preset blobs are not git-friendly. Instead we ship a small **importable
`.bttpreset` group** scoped to terminal bundle IDs that the user imports on top of
AquaTouch. Self-service, reversible, coexists. AquaTouch keeps rendering its own
groups; ours appears when a terminal is frontmost.

## Component model

Daemon (`Sources/ClaudeBar/`), reusing what still fits from 0.1.0:

| Unit | Role | From 0.1.0 |
|------|------|------------|
| `HookSocketServer` | unix socket; accepts hook payloads | reuse as-is |
| `HookEvent` | decode hook JSON | extend: `toolName`, `toolInput`, `toolUseId`, `notificationType`, `permissionMode`, `source` |
| `Session` / `SessionStore` | per-`session_id` state: cwd, transcript, usage, activity, pending permission, waiting flag, last-active | **new** (replaces 3 globals) |
| `UsageTracker` | per-session token parse | reuse + fix offset bug; expose latest-context and cumulative-cost separately |
| `Pricing` | per-model $/token table | **new** |
| `PermissionBroker` | hold blocked `PermissionRequest` connections; route a decision back by `tool_use_id` | **new** |
| `BTTBridge` | push vars + refresh widgets via AppleScript; debounced | **new** |
| `Renderer` | active-session state → widget payloads (status text, meter, activity, buttons) | **new** |
| `Config` | settings | extend: widget UUIDs, poll interval, pricing overrides, per-app scoping |
| `AppDelegate` / `main` | wire-up; menu-bar status + quit; frontmost-app tracking | keep menu bar, **drop** all Touch Bar UI |

Dropped entirely: `TouchBarController`, `SystemModalTouchBar`, `ClaudeGlyphView`.
`KeySender` shrinks to just the interrupt (Esc) affordance and the `⚡ skip perms`
type action, kept for the helper.

Shell side:
- `hooks/claudebar-relay.sh` — for `PermissionRequest`, send event then **block
  reading one reply line** from the daemon over the same socket, print it to stdout,
  exit 0; timeout → emit nothing and exit so Claude falls back to its own prompt.
  All other events stay fire-and-forget.
- `bin/claudebar` — helper CLI: `allow|deny|always|skill <text>|interrupt|switch|skip`.
- `bttpreset/ClaudeBar.bttpreset` — importable BTT group (fixed widget UUIDs).

## The four feature clusters

Which session the bar shows: the app sees a *terminal* is frontmost but not which
tab → which session. Rule: show the session **waiting on you** first (pending
permission / idle), else **most-recently-active**; a switcher item cycles when >1.
Answering is never ambiguous — it routes over the held-open hook connection by
`tool_use_id`, not by frontmost app.

1. **Know what Claude is doing.** `PreToolUse` sets `session.activity`
   (`Bash: npm test`, `Edit UsageTracker.swift` — from `tool_input`, truncated).
   `PostToolUse`/`Stop` clear it. Status widget shows activity + elapsed; a "working"
   flag lets AquaTouch animate only while a tool runs.
2. **Richer permission prompts.** From `PermissionRequest`: show the real command/
   file; buttons **Allow / Deny / Always**. Always emits a `permissionRules` entry
   (e.g. `Bash(npm test)`). Answered via the blocking hook.
3. **Session awareness + real meters.** `SessionStore`; context-window meter =
   *latest* assistant message's `input_tokens + cache_read + cache_creation` ÷ model
   limit (NOT the 0.1.0 cumulative sum, which is wrong); cost = cumulative from
   `Pricing`. Model id read from transcript.
4. **More controls.** Mode indicator from `permission_mode`; interrupt (Esc); skill
   buttons read the frontmost session's `.claude/commands` so shortcuts change per
   repo; paging when they overflow. `{label, command}` objects in config.

Cross-cutting, folded in: fix `readOffset` to advance only to the last newline
(mid-line polls currently drop tokens); config hot-reload via file watcher; a test
target over the pure logic (usage parse, session routing, decision encoding, prompt
formatting) + `swift build`/test CI.

## Build order (each phase independently shippable)

- **P0 — spine.** Daemon skeleton, extended `HookEvent`, `SessionStore`, reworked
  relay (bidirectional), `BTTBridge`, `Renderer`, importable preset with a single
  status widget. End to end: a session's status appears on the bar.
- **P1 — permissions.** `PermissionBroker` + `PermissionRequest` hook + Allow/Deny/
  Always buttons. Highest-value visible win.
- **P2 — activity + honest working state.** PreToolUse/PostToolUse feed; elapsed.
- **P3 — meters + cost + mode.** Fixed usage math, `Pricing`, context meter, mode.
- **P4 — per-repo skills + switcher + paging.**

## Testing / verification

- Unit-testable (no Touch Bar needed): usage parsing incl. mid-line safety, session
  routing by id, permission-decision JSON encoding, prompt formatting, pricing.
- Live-testable by the daemon here: socket round-trip, FIFO answer unblocking a
  simulated blocked hook, AppleScript push to BTT (variable set + widget refresh).
- User-verified after import: physical rendering on the Touch Bar within AquaTouch,
  Accessibility/Automation permission grants.

## Risks

- **BTT AppleScript automation permission** prompts once; documented in install.
- **Preset UUID drift** — ship fixed UUIDs so daemon pushes and preset agree.
- **Pricing table staleness** — the one ongoing-maintenance item; overridable in
  config, and cost is presented as an estimate.
- **AquaTouch bar real estate** — our group must be scoped/ordered so it coexists;
  fallback is a single compact widget + a tap-to-expand group.
