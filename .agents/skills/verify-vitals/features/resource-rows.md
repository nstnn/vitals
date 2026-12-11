# Resource rows

Under `USING RESOURCES` the popover lists the groups that use the Mac most: Claude Code sessions, builds, dev servers, system services and apps. Each row shows a title, a note (such as `Bloated` or `Indexing`), memory and CPU. A row expands into an explanation, the working folder and the process list. Groups Vitals may act on carry a `Stop` or `Quit` button. The button asks for confirmation inline, then shows progress and an outcome that can be dismissed.

## Sub-features

- `rows-list`: rows with title, note, memory (`≥` when macOS hides part of it) and CPU.
- `rows-expand`: a click on a row shows its explanation, folder and `Process` / `PID` / `Memory` / `CPU` table (`and <n> more` under long lists).
- `rows-confirm`: `Stop` or `Quit` expands the row and asks `Stop <title>?` with what it frees, then `Cancel` and `Stop` (or `Quit`).
- `rows-cancel`: `Cancel` removes the question and acts on nothing.
- `rows-outcome`: after confirming, `Stopping…` then `Stopped`, `<n> processes are still running`, `<app> quit` or a refusal; replay shows `Actions are off while Vitals shows a recording`. The `×` dismisses it.
- `rows-force`: when processes survive, the outcome offers `Force Stop…` or `Force Quit…`, which asks again before ending them at once.

## How to get to it (user POV)

- Open the popover and look under `USING RESOURCES`; click a row or its button.
- The same rows, with every group, are in Details › Right Now (see [Details window](./details-window.md)).

## Driving it with vitals.sh

Preconditions:

- `$V doctor` exits 0.
- `$V launch --replay bloated-dev-server` is running. Its first row is `Next.js dev server · blog` with `Stop`, the third is `Maven tests · api` with `Stop`, and the last is `Terminal` with `Quit`.

- **Read the rows.** Run `$V capture <pid> popover rows`. The rows read `Next.js dev server · blog` (`Bloated · :3030 · up 3h 22m`, `6,55 GB`, `5% CPU`), `Spotlight`, `Maven tests · api`, `WindowServer`, `Finder` and `Terminal`.
- **Ask to stop.** Click the first row's `Stop`. Run `$V click <pid> popover 341 242`, then `$V capture <pid> popover confirm`. The row is expanded with `node` PIDs `5002`, `5001` and `5000`, and the question `Stop Next.js dev server · blog?` reads `Asks 3 processes to exit. That frees about 6,55 GB. Unsaved work is lost.` above `Cancel` and `Stop`.
- **Confirm.** Click the question's `Stop`, about 331 by 474 points on that capture (measure again if the layout differs). Run `$V click <pid> popover 331 474` and capture `outcome`. The row shows `Actions are off while Vitals shows a recording` with `×`, and nothing on the Mac changed.
- **Expand without acting.** Click a row's title. Run `$V click <pid> popover 150 330` (the Maven row on a fresh `bloated-dev-server` popover). Its table lists `java` PIDs `5103` and `5102`.
- **Stand-ins.** `--expand <n>` and `--confirm <n>` produce the expanded and confirming states at each popover open. Use them for screenshots, and name them in the report.
- **Proof.** Keep the `rows`, `confirm` and `outcome` captures. In replay, also confirm that the evidence has no `logs/actions.log` after `quit`.

## Gotchas

- Closing the popover drops an open question and dismisses finished outcomes. Reopen it and start again; don't capture an old state.
- Click points move: the popover grows when a row expands (up to 600 points of scrolling content). Take a fresh capture before each click.
- Live Stop and Quit act on real processes. Use them only on a stand-in you started for the test, and only after the user confirms in chat. One example is a Node script run as `node <folder>/node_modules/.bin/next dev` whose child sets `process.title = 'next-server (v15.5.0)'`, listens on a port and busy-loops briefly each second. Each real action appends a line to `logs/actions.log` in the evidence.
- `rows-force` cannot be reached in replay, because actions are off. It needs a live stand-in that ignores TERM.
- Some rows never get `Stop` or `Quit`: system services, other users' and root's processes, `WindowServer`, `loginwindow`, the Claude app (it hosts the sessions), Vitals itself and apps in `/System/Library`, such as Finder. A missing button on those rows is correct, not a bug.
