# Claude Touch Bar

What Claude Code is doing, on a MacBook Pro's Touch Bar: Claude's spark in the Control Strip, animated while a prompt
runs, and a full-width dashboard a tap away with what Claude is working on and saying. Local only: no API, no key,
no network, and it adds nothing to Claude's context or usage.

> Unofficial. Not made, endorsed or supported by Anthropic. "Claude" and the spark are Anthropic's.

![A Claude Code turn on the Touch Bar: searching, thinking, editing, asking to run npm test (Allow, Deny), done with confetti](docs/demo.gif)

<sub>The demo (`./scripts/demo.sh`, with the dashboard open), recorded from the Touch Bar: a turn that edits a file, asks
to run the tests, is allowed, and ends.</sub>

## What it shows

**The spark** sits in the Control Strip, beside brightness and volume, and in the menu bar:

<img src="docs/spark.gif" width="420" alt="The spark in the Control Strip: resting, working, compacting, done">

| Spark | Means |
|---|---|
| Orange, turning, its rays breathing in a wave | Claude is working on your prompt |
| Amber, pulsing | Claude needs you (a permission, usually) |
| Violet, squeezing | The conversation is being compacted |
| Green, a burst that settles | The turn just ended |
| Orange, still and dim | Nothing running |

**Tap it** for the dashboard, across the whole Touch Bar:

![The dashboard: ✕, the Editing pill, worker.ts, Claude's latest words, the clock and counts, a dot for another session, ↗ my-app](docs/dashboard.png)

- **the pill**: the tool's verb ("Editing", "Running", "Searching", "Browsing", "Delegating"…), or a musing between
  tools ("Pondering…", "Noodling…", "Percolating…"); tap it to cycle through your sessions (while any of them is
  asking for you, through those asking);
- **what the tool is working on**, with an emoji per tool: ⚡️ the command, 📖 or ✏️ the file, 🔎 the search,
  🌐 the page, 🤖 the subagent, 🔌 the MCP server and tool;
- **a ticker** across the rest of the bar, scrolling when it is long: Claude's latest words in this turn, read from the
  session's transcript (its text only, never its thinking); before it has said anything, your prompt and the turn's
  steps so far (`↳ fix the tests · 📖 a.ts → ⚡️ npm test → ✏️ a.ts`); when the turn ends, its answer;
- **the turn's numbers**: its clock, tool calls and the files it edited;
- **a dot per other session**, in its colour; while a request waits for you, how many more are asking
  (`+1 waiting`);
- **↗ project**: brings that session forward: in Terminal or iTerm2, its very tab (macOS asks once to let Claude Touch
  Bar control them); elsewhere (VS Code, Ghostty, Warp…), the app;
- **✕** folds the dashboard back into the spark.

When Claude **needs you**, the dashboard opens by itself with the request ("Claude needs your permission to use
Bash") and folds away once you have answered.

**Allow or Deny from the Touch Bar**, once switched on ("Allow or Deny on the Touch Bar" in the menu bar, or
`answerPermissions` below):

![Needs you: npm test, "Claude needs your permission to use Bash · npm test", Deny, Allow, ↗ my-app](docs/allow-deny.png)

- the request shows the moment Claude asks, with all of what it would do: the whole command (every line of it, with
  any hidden or direction-changing character shown as its code), the URL, an MCP tool's input; for an edit, the
  file's path (the change itself is in the terminal). A request too long to show whole stays in the terminal;
- **Allow** lets the tool run, once; **Deny** tells Claude you said no, and it carries on without it. "Always allow"
  stays in the terminal;
- the two take no tap for their first second on the bar, as it can open under fingers on the number row;
- with several sessions asking, the first to ask comes first, with `+1 waiting` beside it; answer it and the next
  takes its place at once, the dashboard staying open (its buttons, too, wait out their second). The pill shows
  another one first;
- Claude Code's own prompt is up in the terminal all along: answer there instead and the buttons go away. **↗** also
  leaves it to the terminal;
- questions and plans (`AskUserQuestion`, `ExitPlanMode`) are not yes-or-no: they stay in the terminal.

When a turn **ends**, it shows "Done in 3m 12s" with the answer; a turn of two minutes or more gets a few seconds of
confetti. With nothing running, it shows your day: turns, time with Claude, tools, files and your longest turn.

## Requirements

- A MacBook Pro with a Touch Bar (2017 – 2022) on macOS 13.5 or later, with the Control Strip showing: System
  Settings → Keyboard → Touch Bar Settings → "Show Control Strip" on.
- The Xcode Command Line Tools, 15 or later (Swift 5.9): `xcode-select --install`.
- `jq`: included in macOS 15 and later; before that, `brew install jq`.
- Claude Code.

## Install

```sh
git clone https://github.com/CharbelAssaad/claude-touchbar.git
cd claude-touchbar
./install.sh
```

It checks the requirements, builds, runs the hook's self-test and installs:

- `~/Applications/ClaudeTouchBar.app`, started at login by a LaunchAgent, and again if it crashes ("Quit" from the menu
  bar stays quit until the next login);
- `~/.claude/touchbar/bin/ctb-hook`, registered in `~/.claude/settings.json` on nine events, next to your other
  settings and hooks (a backup is kept as `settings.json.bak-touchbar`).

Claude Code sessions started afterwards report to it, in any project; a running one picks the hooks up after `/hooks`
or a restart. Run `./install.sh` again after pulling changes. `./uninstall.sh` takes all of it out again, your other
hooks and settings left as they were; sessions still running then call the removed hook until `/hooks` or a restart.

## Configure

**At install**, in the environment (defaults in `scripts/config.sh`):

| Variable | Default | What |
|---|---|---|
| `CTB_ID` | `io.github.claude-touchbar` | The app's bundle identifier, LaunchAgent label and settings domain |
| `CLAUDE_CONFIG_DIR` | `~/.claude` | Claude Code's folder, if you point Claude Code elsewhere |
| `CTB_APP_DIR` | `~/Applications` | Where the app goes |

```sh
CTB_ID=com.example.claude-touchbar ./install.sh
```

Use the same values for `./uninstall.sh`.

**Any time**, with `defaults` (the domain is `CTB_ID`):

| Setting | Default | What |
|---|---|---|
| `autoExpand` | `true` | Open the dashboard by itself when Claude needs you (also a switch in the menu bar) |
| `confettiAfter` | `120` | Seconds a turn must last to end with confetti; `0` turns it off |
| `rowWidth` | `988` | The dashboard's width in points; about `1060` suits the earlier Touch Bars with a virtual Esc key. Read at launch |
| `answerPermissions` | `false` | Allow and Deny on the Touch Bar for permission requests (also a switch in the menu bar) |
| `answerWait` | `300` | Seconds Allow and Deny stay on offer, at most `590`; the terminal's prompt is there throughout |

```sh
defaults write io.github.claude-touchbar confettiAfter -float 300
```

## Try it without Claude Code

```sh
pkill -x ClaudeTouchBar               # the installed app, so the two do not share the Touch Bar
./scripts/demo.sh                     # a made-up session plays on the Touch Bar for about 20 seconds, Allow included
CTB_PRESENT=1 ./scripts/demo.sh       # the same with the dashboard open throughout
./scripts/demo.sh --shots DIR         # also saves a Touch Bar screenshot of each step in DIR
launchctl kickstart "gui/$(id -u)/io.github.claude-touchbar"   # the installed app again
```

The demo uses a temporary folder; it never touches `~/.claude`.

## How it works

```
Claude Code ──hook event (JSON on stdin)──▶ ctb-hook ──▶ ~/.claude/touchbar/sessions/<id>.json
                                                          ~/.claude/touchbar/stats/<day>.json
ClaudeTouchBar.app ◀── reads them twice a second ──────────┘  (and the tail of the session's transcript)
```

- **`ctb-hook`** runs on `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PermissionRequest`, `PostToolUse`,
  `Notification`, `PreCompact`, `Stop` and `SessionEnd`. It takes about 10 ms, prints nothing and always exits 0, so
  it can never block or slow Claude, nor add to its context. The one exception is a permission request while the app
  answers them: then it holds the request, beside Claude Code's own prompt, until Allow or Deny (written to
  `answers/<id>`), the conversation moving on (answered in the terminal: the tool runs, or the next step begins), Esc
  (Claude Code stops the hook), ↗ or `answerWait`, and prints Allow or Deny as Claude Code expects. It holds nothing unless the app is running with
  the switch on: the app says so in `app.json`. What the hook and the app write is readable by your user alone, as
  Claude Code's own files are. Parallel tool calls run their hooks at once; a lock on each session's
  file keeps the counts right. The branch is read from `.git/HEAD`, and the app to jump to from the hook's parent
  processes (read from the kernel's process table, which also answers for Terminal's `login`, run as root), with the
  session's terminal device to find its tab.
- **The app** is an agent (no Dock icon). It uses the private Touch Bar API that MTMR and Pock use, to put an item in
  the Control Strip and open a bar over whichever app is in front; so it is for building from source, not the App
  Store. It reads only the last half megabyte of a transcript, and only when the file has grown. The spark is drawn at
  15 frames a second while it moves, and twice a second otherwise. A session that stops sending events (Esc, a closed
  terminal) falls back to idle after a while, one waiting on you included unless the hook holds its request; a file
  left by a session that never ended is removed after six hours.
- **`scripts/selftest.sh`** feeds the hook a whole session in a temporary folder and checks each step, 20 parallel tool
  calls, garbage input, its speed, and permission requests: held, allowed, denied, answered in the terminal, timed
  out, too long to show, and never held when the app is off; notifications by type, and the files' permissions;
  then two sessions asking at once, each answer reaching its own, with the app's own code reading them
  (`scripts/selftest-app.swift`): which comes first, the pill, and the next taking the place of the one answered.
  `install.sh` runs it first, and installs nothing if it fails.

## Troubleshooting

- **No spark in the Touch Bar.** Check "Show Control Strip" (Requirements), and that the app runs:
  `launchctl print "gui/$(id -u)/io.github.claude-touchbar" | grep state`. It is also in the menu bar.
- **The spark never moves.** Only sessions started after the install report: restart Claude Code, or open `/hooks` in
  it once. `ls ~/.claude/touchbar/sessions` should list a file per session.
- **↗ is greyed out, or brings the app but not the tab.** Sessions report their app and tab on their next event. For
  the tab, Claude Touch Bar needs to control Terminal or iTerm2: System Settings → Privacy & Security → Automation.
  Each new build asks again.
- **The dashboard is cut off or leaves a gap.** Set `rowWidth` (Configure) and relaunch the app.

## Files

```
Sources/Shared/State.swift   the session file and the day's totals, shared by both
Sources/Hook/main.swift      ctb-hook
Sources/App/                 the app: Face (what to show), Spark (the animation), Ticker, Transcript, TouchBar,
                             MenuBar, Store, DFR
scripts/                     config.sh, hooks.sh (add or remove the hooks), selftest.sh, demo.sh
docs/                        the recordings and screenshots above, taken from the Touch Bar while the demo ran
build.sh install.sh uninstall.sh
```

## License

MIT, see [LICENSE](LICENSE).
