# Verdict popover

The menu bar icon shows the Mac's level as a coloured dot. Clicking it opens the popover. The popover shows one verdict sentence with its cause or advice, the key metrics, the remaining findings under Other Issues, and a footer with the measurement time, Details, ⚙ and Quit. When the Mac turns red, Vitals also posts a notification.

## Sub-features

- `verdict-icon`: the menu bar item's level (`Vitals: checking`, `all good`, `warning`, `Mac is slow`).
- `verdict-open`: clicking the icon opens the popover; clicking again closes it.
- `verdict-headline`: the first finding as a title and a detail line, or `All good` / `Nothing is slowing your Mac down`.
- `verdict-metrics`: Memory (pressure, swap), CPU (load), Disk (available of total), and Thermal or Battery.
- `verdict-warnings`: every finding after the first, under `OTHER ISSUES`.
- `verdict-footer`: `Updated just now` or `Updated <time> ago`, `Details`, ⚙, `Quit`.
- `verdict-reopen`: the popover does not update while closed, and shows current data as soon as it opens again.
- `verdict-alert`: a notification with the red finding's title and detail when the level turns critical.

## How to get to it (user POV)

- Click the Vitals icon in the menu bar.
- Click a Vitals notification, which opens the popover.

## Driving it with vitals.sh

Preconditions:

- `$V doctor` exits 0.
- Know the expected verdict: `$V fixtures` prints each fixture's level and finding kinds in order. The first kind is the headline and the rest are Other Issues. Their sentences are in `Vitals/MenuBar/Wording.swift`.

- **Launch a known state.** Run `$V launch --replay bloated-dev-server`. It prints `status: Vitals: warning`. For the other levels, `healthy` prints `Vitals: all good` and `parallel-next-builds` prints `Vitals: Mac is slow`.
- **Open from the icon.** Click the icon. Run `$V open-popover <pid>`. It prints a `popover` window line (380 points wide).
- **Read the verdict.** Run `$V capture <pid> popover verdict` and read the PNG. For `bloated-dev-server` it shows the title `Dev server :3030 is bloated` and the detail `6,55 GB after 3h 22m. Restart it to free the memory.` (the decimal mark follows the system locale). It shows Memory, CPU, Disk and Thermal rows, `OTHER ISSUES` with `Spotlight is indexing new files`, and the footer.
- **All good.** Run `$V launch --replay healthy` and `$V capture <pid> popover all-good`. The capture shows `All good` and `Nothing is slowing your Mac down`, with no `OTHER ISSUES` section.
- **Red level.** Run `$V launch --replay parallel-next-builds` and capture it. The title is `Out of memory, swapping` and `OTHER ISSUES` lists `CPU overloaded` and `3 Next.js builds running in parallel`. `status` prints `Vitals: Mac is slow`.
- **Close from the icon.** Run `$V toggle <pid>`, then `$V windows <pid>`. No `popover` line remains.
- **Reopen.** In a live copy, close the popover, wait a minute, then run `$V open-popover <pid>` and capture it. The footer reads `Updated just now` and the metrics match the Mac now.
- **Proof.** For each state, keep the capture, the `status` line (`$V note <pid> status "$($V status <pid>)"`) and the fixture name from `launch.txt`.

## Gotchas

- A replay shows `Updated 2 days ago` (or older): the time comes from the fixture, not from now.
- The popover closes when the user clicks anywhere else. `capture` reopens it, but a capture taken while it was closed fails with `no popover window`.
- Live popovers change height as rows come and go. Measure click points on a fresh capture.
- `verdict-alert` cannot be read by `vitals.sh`: the banner belongs to Notification Center, not to Vitals. Replaying `parallel-next-builds` posts it at once. Proving it takes a look at the screen, so report it as unverified or ask the user to confirm the banner. Notification permission is shared with the installed app; Vitals asks at first launch and the answer belongs to the user.
- Two Vitals icons sit in the menu bar while the installed app runs. `status`, `toggle` and `open-popover` act only on your pid's icon; a person looking at the screen must tell them apart.
