# ClaudeBar ✳

**Claude Code on your Touch Bar — inside the setup you already run.**

ClaudeBar is a headless daemon that bridges Claude Code into
[BetterTouchTool](https://folivora.ai). It doesn't draw its own Touch Bar, so it
coexists with your existing preset (AquaTouch, GoldenChaos, your own layout). It
adds a usage-limits widget and answer buttons that appear alongside whatever
you've already got:

```
… your AquaTouch layout …   5h 67% · wk 22%   ✓ Allow  ✕ Deny  ∞ Always  ⎋ Stop  Review
```

When Claude asks permission, the status widget turns amber and the buttons
answer it — for real, through Claude Code's permission hook, not by faking
keystrokes:

```
… your AquaTouch layout …   ⚠ Bash: rm -rf build            ✓ Allow  ✕ Deny  ∞ Always
```

## Why a bridge, not an app

The Touch Bar can only be owned by one process at a time. If ClaudeBar drew its
own bar it would fight BetterTouchTool for it. Instead, Claude Code hooks feed a
small daemon, the daemon writes state and pushes it into BTT over AppleScript,
and BTT renders it as native widgets. Button taps run a helper that calls back
into the daemon. Nothing competes for the bar.

```
claude ──hooks──▶ claudebar-relay.sh ──unix socket──▶ ClaudeBar daemon
claude ──status line──▶ claudebar-statusline ──▶ usage.json ──▶  │
                                                            │  only on change
                                       AppleScript ◀────────┤  update_touch_bar_widget
                                          │                 │
                                   BetterTouchTool          │
                                   renders widgets          │
                                          │                 │
                                    button tap ──▶ claudebar helper ──socket──┘
```

## Features

- **Real permission answers.** Allow / Deny / Always, one tap. This uses Claude
  Code's `PermissionRequest` hook, whose reply *is* the decision — so "Always"
  writes a real `permissionRules` entry, and there's no guessing which menu
  option is `1` vs `2`. Language-independent (keys off `notification_type`, not
  English text).
- **Your plan limits, and nothing else.** The status widget shows how full the
  5-hour and weekly windows are (`5h 67% · wk 22%`, the numbers `/usage` shows).
  Claude Code hands those to a status-line command, so the installer registers
  `claudebar-statusline`, which prints nothing and just records them. The widget
  changes only when the numbers do (never on a clock), has a fixed width so the
  buttons beside it stay put, and updates after each Claude response. A window
  past its reset time reads `0%`; before any session has reported it reads `–`.
  The one exception is a pending permission request, which takes the widget over
  (amber, `⚠ Bash: rm -rf build`) until you answer, so Allow / Deny are never
  blind taps. Weekly can read 1 point below the desktop app's card, which rounds
  up.
- **Starts at login.** The daemon runs under a LaunchAgent that restarts it if it
  crashes. A normal *Quit ClaudeBar* from the menu bar stays quit.
- **Multiple sessions.** Each Claude session keeps its own state. The bar shows
  the one waiting on you, else the most recently active; `⎋`/switch cycles when
  there's more than one. Answers route by `tool_use_id`, so a wrong guess about
  which terminal you're looking at never misroutes a decision.
- **More controls.** `⎋` interrupts (Esc), `⚡ skip` types
  `claude --dangerously-skip-permissions` (without Return — deliberately), and
  skill buttons type your slash commands. It can read a repo's `.claude/commands`
  so shortcuts follow the project.
- **Never breaks a session.** If the daemon is down, the relay drains stdin and
  exits 0, and Claude falls back to its own prompt.

## Requirements

- A Mac with a Touch Bar, macOS 12+
- [BetterTouchTool](https://folivora.ai) (any preset — AquaTouch, etc.)
- [Claude Code](https://code.claude.com) — terminal or the desktop app
- Xcode / Swift toolchain to build (`swift build`)

## Install

```sh
git clone https://github.com/TouchMyBar/claudebar
cd claudebar
make install
```

The installer builds the daemon, installs the relay + button helper to
`~/.claudebar`, merges Claude Code hooks into `~/.claude/settings.json` (your
existing hooks are untouched), writes a starter config, and creates ClaudeBar's
items inside your **running** BetterTouchTool.

On first use macOS asks for two things: **Accessibility** (so the Stop/skip/skill
buttons can send keys to your terminal) and **Automation** (so the daemon can
tell BetterTouchTool to refresh). Approve both in System Settings → Privacy &
Security.

## Terminal vs. the desktop app

Permission answering is driven by hooks and a decision channel, not keystrokes —
so it works wherever Claude Code fires hooks, including the Claude desktop app
(its bundle id is in the default list). The usage limits come from a status-line
command, which terminal sessions run, so they refresh while you work in a
terminal. The three keystroke extras (Stop/Esc, `⚡ skip`, skill typing) target the
frontmost app and are terminal-oriented.

## Configuration

`~/.claudebar/config.json` — every key is optional. The daemon hot-reloads it:

```json
{
  "skills": [
    { "label": "Review", "command": "/code-review" },
    "/simplify"
  ],
  "showUsage": true,
  "offerSkipPermissions": true,
  "readProjectCommands": true,
  "permissionTimeout": 90
}
```

`showUsage: false` makes the widget a plain `✳`. `skills` entries are either a bare string or `{ "label", "command" }`. After
editing skills, run `make btt` to rebuild the buttons.

## Rearranging on the bar

ClaudeBar's items are ordinary BetterTouchTool triggers. Move them, recolor
them, drop the ones you don't want, or drag them into a BTT group — it's your
bar. To scope them to terminals only, drag them into an app-specific or
conditional group in BTT. `make btt` recreates the default set; deleting an item
in BTT just removes it.

## How the pieces fit

- **`Sources/ClaudeBarCore`** — pure logic (hook decoding, session store, usage
  parsing, pricing, rendering, decision encoding), unit-tested with `swift test`.
- **`Sources/ClaudeBar`** — the daemon: unix socket, BetterTouchTool bridge,
  frontmost-app tracking, menu bar item.
- **`hooks/claudebar-relay.sh`** — forwards hook JSON to the daemon and passes a
  permission decision back on stdout.
- **`bin/claudebar`** — the button helper.
- **`bin/claudebar-statusline`** — Claude Code status-line command; writes the plan
  limits to `~/.claudebar/usage.json`.
- **`packaging/btt_setup.py`** — creates/updates/removes the BTT items in place, so
  items you've dragged into a BTT group stay there.
- **`packaging/dev.claudebar.daemon.plist`** — the LaunchAgent template.

## Uninstall

```sh
make uninstall          # removes BTT items, hooks, the LaunchAgent, and the app
./uninstall.sh --purge  # also delete ~/.claudebar
```

## License

MIT — see [LICENSE](LICENSE).
