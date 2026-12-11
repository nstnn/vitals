---
name: verify-vitals
description: Launch, drive and capture evidence from the Vitals macOS menu bar app (menu bar icon, popover, settings menu, details window) using a Debug build that replays a recorded fixture or samples this Mac in an isolated scratch home. Use after any change a Vitals user can see or trigger (verdicts, metrics, resource rows, Stop/Quit, history, Right Now, Save Recording, the diagnosis log) to prove it in the running app.
---

# Verify Vitals

Vitals is a macOS 26 menu bar app. A user touches four things: the menu bar icon, the popover it opens (verdict, metrics, Using Resources rows, Other Issues, footer), the ⚙ menu in the popover footer, and the Vitals Details window (History and Right Now tabs). Developers also have the `vitals-dump` CLI (`cd Packages/VitalsCore && swift run vitals-dump --help`); `swift test` covers the logic but proves nothing about the app.

Everything below goes through one helper. From the repository root:

```bash
V=.agents/skills/verify-vitals/scripts/vitals.sh
$V help
```

**Where it runs.** Only in the user's logged-in, unlocked macOS session, with Xcode 27. The agent host's terminal needs Accessibility and Screen Recording permission. There is no menu bar in a cloud, CI or SSH-only session: there, report the change as unverified. The popover's contents are not in the accessibility tree, so the popover is read from screenshots. The details window and the ⚙ menu are read as text. Computer-use tools do not list the Debug build, because it is not an installed app. `click` and `menu` post real mouse events, so they move the user's cursor for a moment and put it back. Don't run them while the user is working on that screen without telling them.

## Modes and isolation

- **Replay** (`--replay <fixture>`) is the default for proofs. It shows a recorded window from `Packages/VitalsCore/Tests/VitalsCoreTests/Fixtures/Diagnosis/` and diagnoses it at once, without the 2-scan hysteresis. Nothing is sampled and no file is written. Stop and Quit only answer "Actions are off while Vitals shows a recording". `$V fixtures` lists each fixture with its expected level and findings. The fixtures are scrubbed, so their screenshots are safe to show.
- **Live** (`--live`) samples this Mac. It runs with a scratch home (`CFFIXED_USER_HOME=build/verify/run/<run>/home`), so its diagnosis log, history, action log and recordings stay out of the user's `~/Library`. `~/.claude/sessions` is symlinked in so session names still show. Findings appear only after hysteresis (two scans), and a history point every minute. Live screenshots, logs and recordings hold real process names, paths and session titles. They stay in Git-ignored `build/`; never commit or paste them, and summarize them instead.
- The user's installed `/Applications/Vitals.app` usually runs. Your copy runs beside it with a second menu bar icon. Every command takes the pid that `launch` printed and refuses any pid it did not launch. `doctor` marks other copies `NOT OURS`: never drive or quit them.
- Both copies share the bundle ID `local.vitals.app`, so they also share notification permission and the login item. Never turn on Launch at Login in a Debug build, because it registers the build folder's app. `menu` refuses to press it.
- Don't use `./run.sh` for verification. It quits this checkout's Debug copy, which may be the user's, and launches without the hooks or pid tracking. `$V build` refuses to rebuild under a Debug copy it did not launch. Ask the user first.
- Never Stop or Quit a real process or app (AGENTS.md). In live mode, only act on a stand-in process you started for the test, and only after the user confirms in chat.

## Launch

```bash
$V build                                            # incremental Debug build into build/DerivedData
$V launch --replay bloated-dev-server --popover     # or: $V launch --live
```

`launch` returns once the copy is usable: its menu bar item reads a verdict (`Vitals: all good`, `Vitals: warning` or `Vitals: Mac is slow`, not `Vitals: checking`). It prints `pid:`, `status:` and `evidence:`. Live mode takes a few seconds; launch fails after 30 s and prints the app log. Options:

| Option | Effect |
| --- | --- |
| `--popover` | Opens the popover 1.5 s after launch (`-VitalsOpenPopover`). |
| `--expand <n>` | Expands the first n rows each time the popover appears (`-VitalsExpandRows`). |
| `--confirm <n>` | Shows row n's Stop or Quit question as its button does (`-VitalsConfirmRow`). It never acts. |
| `--details [history\|now]` | Opens the details window on that tab (`-VitalsOpenDetails`, `-VitalsDetailsTab`). |
| `--history <folder>` / `--real-history` | Replay only. Shows history from a folder, or from a copy of this Mac's history. Nothing is written. |
| `--light` | Light appearance whatever the system uses. |

These options stand in for clicks. Prefer the real path (next section), and name each stand-in you used in your report.

Teardown: `$V quit <pid>` for one copy, `$V cleanup` for every copy this helper launched.

## Doctor

```bash
$V doctor
```

It is read-only and exits 0 when the setup is worth driving. It checks Xcode, whether the build is current (it lists source files newer than the binary), screen lock, the Accessibility and Screen Recording permissions, and every running Vitals copy, marking it `OURS` (with its menu bar label and windows) or `NOT OURS`. Run it first, and again whenever a command fails. On `screen: LOCKED`, screenshots and clicks fail: ask the user to unlock. On `build: STALE`, run `$V build`.

## Drive

| User action | Command | Path |
| --- | --- | --- |
| Look at the menu bar icon | `$V status <pid>` → `Vitals: warning` | real (AX label) |
| Click the icon to open or close the popover | `$V open-popover <pid>`, `$V toggle <pid>` | real (AX press, no cursor) |
| Read the popover | `$V capture <pid> popover <name>`, then read the PNG | real |
| Click in the popover | `$V click <pid> popover <x> <y>` | real (cursor) |
| Open the ⚙ menu, read or choose an item | `$V menu <pid> [item]` | real (cursor) |
| Read the details window | `$V tree <pid>` (full text), `$V capture <pid> details <name>` | real |
| Click a tab, row, button or menu item there | `$V press <pid> "<label>" ["<label>"...]` | real (AX press) |
| Type in its search field | `$V type <pid> "<text>"` | real (AX value) |

- The popover closes whenever the user clicks elsewhere. `capture`, `click` and `menu` reopen it first through the menu bar item.
- Popover coordinates are points: screenshot pixels divided by the `scale` that `capture` prints (2 on Retina). Live popovers change height between samples, so measure from the bottom for the footer, which is always 380 points wide: Details `243 -22`, ⚙ `295 -22`, Quit `339 -22` (Quit ends your copy). Take a fresh capture right before clicking anything else.
- In the details window, buttons are labelled as the user hears them: `History`, `Right Now`, `Last 24 Hours` (range pop-up; then `Last Hour` or `Last 7 Days`), `Show <n> more`, a row's summary (it expands the row), `Stop <title>` or `Quit <title>`, then `Cancel`, `Stop` or `Quit`. Run `tree` to see the current labels.

## Evidence

Each launch gets `build/verify/evidence/<date>-<time>-<replay-fixture|live>/`. It holds:

- `launch.txt`: mode, fixture, arguments, commit (flags uncommitted changes), build time, pid, the status at launch, and the quit time.
- Your captures (`<name>.png`) and notes (`$V note <pid> <name> <text>`, for `tree` output or `status` lines).
- After quit: `app.log`. For live copies, also `logs/` (`diagnosis.log`, `actions.log`, `Recordings/`) and `history/*.jsonl`, copied from the scratch home.

Proof standards:

- Take the real user path first: the icon via `open-popover`, Details via `click`, tabs and buttons via `press`. A launch option counts as proof only of what it stands in for; say so.
- Capture the action and the result. Take a capture or `tree` before and after each step, not only the final screen.
- Compare with the source of truth. A replayed popover must show the fixture's expected level and findings (`$V fixtures`) in the words of `Vitals/MenuBar/Wording.swift`. The menu bar label must match the level.
- Check side effects. Live: a `diagnosis.log` line for each change of the shown findings, history points, an `actions.log` line for a performed action, a recording folder for Save Recording, all in the evidence. Replay: no `logs/` folder, which shows that nothing was written. A real `~/Library/Logs/Vitals/diagnosis.log` with no `start` line at your launch time shows that the scratch home held.
- Report each file of evidence and what it shows. Report anything you could not drive as unverified, with the reason.

## Cleanup

```bash
$V cleanup
$V doctor        # no OURS copy left
```

`cleanup` quits only the copies this helper launched. It checks each pid's binary path, asks the app to quit, and sends TERM only to its own pid if needed. It then copies their logs into the evidence and deletes `build/verify/run/` (scratch homes and copied history). It keeps `build/verify/evidence/` and `build/DerivedData`. Never kill by name. If a copy does not quit, ask the user. Delete old evidence folders only when asked. If Save Recording ran, a Finder window it opened stays open for the user to close.

## Helpers

- `.agents/skills/verify-vitals/scripts/vitals.sh` is the entry point (`help` lists every command). It finds the repository root through Git from its own folder, so it works from any directory and through a symlinked skill folder. State lives in `build/verify/`.
- `.agents/skills/verify-vitals/scripts/vitals-ax.swift` does the accessibility reads and presses, the window list, and the guarded mouse events. `vitals.sh` compiles it into `build/verify/bin/vitals-ax` on first use or after an edit (about 10 s). Don't call the binary directly: `vitals.sh` adds the pid guards.

## Feature map

[`features/README.md`](features/README.md) indexes the user-facing features, each with how to reach it, how to drive it with `vitals.sh`, and what proves it. When a feature changes, update its file in the same change.
