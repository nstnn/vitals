# Vitals verification map

This folder is the maintained source for verifying what a Vitals user sees and triggers. Read this index before driving the app, then use the matching feature file as the recipe. `V` below means `.agents/skills/verify-vitals/scripts/vitals.sh`, run from the repository root.

## Baseline preconditions

- `$V doctor` exits 0: Xcode present, build current, screen unlocked, Accessibility and Screen Recording granted.
- Each recipe starts its own copy with `$V launch` and uses the pid it prints. Never drive a copy `doctor` marks `NOT OURS`.
- Replay fixtures live in `Packages/VitalsCore/Tests/VitalsCoreTests/Fixtures/Diagnosis/`; `$V fixtures` lists their expected levels and findings.
- Live recipes run with the scratch home `launch --live` sets up. They need no seed data, but their verdict depends on this Mac.

## Driving conventions

- Prefer the real path: `open-popover` (the icon), `click` and `menu` in the popover, `press` and `type` in the details window. Launch options (`--popover`, `--expand`, `--confirm`, `--details`) stand in for clicks; name them in the report when used.
- Address the details window and the ⚙ menu by accessible label (`tree` and `menu` print them). The popover has no accessible labels: read it from `capture`, and click it by points measured on a fresh capture (the footer from the bottom edge).
- Treat labels and commands as literal. Labels with a count or a name (`Show 2 more`, `Stop Maven tests · api`) come from the current data; read them with `tree` first.
- Replay never writes files and never acts. Live copies write only into their scratch home. Stop and Quit only reach real processes in live mode: use a stand-in you started, and only after the user confirms.

## Proof and skip reporting

- Capture the action and the resulting state: a capture or `tree` before and after.
- UI proof is a capture with the Vitals window visible, plus `tree` text where the window has one. The menu bar label (`status`) proves the icon's level.
- Side-effect proof is the file in the evidence folder (`logs/diagnosis.log`, `logs/actions.log`, `logs/Recordings/…`, `history/*.jsonl`), not the UI alone.
- Name the feature ID and the entry point used next to each artifact (`$V note` works).
- Report an entry point you could not reach with the command tried and the unmet precondition. Don't report it verified through another path.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph on the user-visible behavior, then exactly four H2 sections in this order:

1. `Sub-features`: short IDs, one line each.
2. `How to get to it (user POV)`: every user entry point.
3. `Driving it with vitals.sh`: starts with `Preconditions:`, then labeled bullets pairing each user action with an exact command and the observable result.
4. `Gotchas`: traps that waste or invalidate a run.

Keep implementation details out: only user paths, stable labels, required state, commands and observable proof.

## Features

- [Verdict popover](./verdict-popover.md): the menu bar icon's level, the verdict, metrics, Other Issues, the footer, and the red notification.
- [Resource rows](./resource-rows.md): Using Resources rows, expanding them, and Stop or Quit with confirmation and outcome.
- [Details window](./details-window.md): opening it, History (range, charts, problems) and Right Now (every group, search, row actions).
- [Settings menu](./settings-menu.md): Launch at Login, Show Action Log and Save Recording.
- [Live monitoring](./live-monitoring.md): sampling this Mac, hysteresis, the diagnosis log and history points.
