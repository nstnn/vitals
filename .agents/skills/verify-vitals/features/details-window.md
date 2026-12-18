# Details window

The Vitals Details window answers two questions. History shows how the Mac did over the last hour, 24 hours or 7 days: charts for memory, CPU and swap, a status strip, and the problems Vitals showed. Right Now lists every running group, largest first, with search and the same Stop and Quit actions as the popover. History stays on the Mac.

## Sub-features

- `details-open`: the popover's `Details` button opens the window titled `Vitals Details` and brings it to the front.
- `details-tabs`: the `History` / `Right Now` segmented control in the toolbar.
- `history-range`: the `Last 24 Hours` pop-up, with the options `Last Hour`, `Last 24 Hours` and `Last 7 Days`.
- `history-charts`: `Memory used`, `CPU in use` (with `peak`), `Swap used` and the `Status` strip.
- `history-problems`: the `PROBLEMS` list with `Show <n> more`, or `None in this time`.
- `history-empty`: `No history yet` and `Vitals adds a point every minute while it runs and keeps them for 7 days on this Mac.`
- `now-list`: every group under `LARGEST FIRST`, then `Show <n> small groups`.
- `now-search`: the toolbar search field (`Name, folder or PID`) filters the list.
- `details-reopen`: the window does not update while closed, and shows current data as soon as it opens again.
- `now-actions`: a row's `Stop <title>` or `Quit <title>` asks and acts as in the popover (see [Resource rows](./resource-rows.md)).

## How to get to it (user POV)

- Open the popover and click `Details` in its footer.
- Inside the window, click the `History` or `Right Now` tab.

## Driving it with vitals.sh

Preconditions:

- `$V doctor` exits 0.
- For history, launch with `--real-history` (a read-only copy of this Mac's history) or `--history <folder>`. Without either, a replay copy shows `history-empty`.

- **Open from the popover.** Run `$V launch --replay bloated-dev-server`, then `$V click <pid> popover 243 -22`. `$V windows <pid>` lists a `window` line ending in `Vitals Details`, 720 by 680 points.
- **Empty history.** Run `$V tree <pid>`. It shows `AXPopUpButton: Last 24 Hours | Range`, `No history yet`, and `AXRadioButton: 1 | History` (1 marks the selected tab).
- **Right Now.** Run `$V press <pid> "Right Now"`, then `$V tree <pid>`. It shows `AXHeading: LARGEST FIRST`, then one `AXButton` per group, such as `Next.js dev server · blog, Bloated, …, 6,55 GB, 5% CPU`, followed by `Stop Next.js dev server · blog`, and ends with `Show 1 small group`. Run `$V capture <pid> details right-now`.
- **Search.** Run `$V type <pid> maven`, then `$V tree <pid>`. Only `Maven tests · api` and `Stop Maven tests · api` remain, and the text field reads `maven`.
- **Row action.** Run `$V press <pid> "Stop Maven tests · api"`. `tree` shows the row's processes (`java` `5103`, `5102`), `Stop Maven tests · api?`, `Asks 2 processes to exit. …`, `Cancel` and `Stop`. Pressing `Stop` in replay ends in `Actions are off while Vitals shows a recording`.
- **History with data.** Run `$V launch --replay healthy --real-history --details history`. `tree` shows the charts (`Memory used`, `CPU in use`, `Swap used`, `Status`) and `AXHeading: PROBLEMS`.
- **Change the range.** Run `$V press <pid> "Last 24 Hours" "Last 7 Days"`. `tree` then shows `AXPopUpButton: Last 7 Days | Range`.
- **Close and reopen.** In a live copy with the window on History and `Last Hour`, close the popover with `$V toggle <pid>` and the window with its close button, `$V press <pid> AXCloseButton`. `$V windows <pid>` prints nothing. Wait two minutes, then run `$V click <pid> popover 243 -22` and `$V tree <pid>`. The readout shows the last full minute, and a capture shows lines without a gap for the closed time. On Right Now, a process started while the window was closed is in the list at once.
- **Proof.** Keep the `tree` output (`$V note <pid> right-now "$($V tree <pid>)"`) and a capture of each tab.

## Gotchas

- `--details` opens the window without the `Details` button: it stands in for the click and does not prove `details-open`.
- Open the pop-up and choose its item in one `press` call. The menu can close between two separate calls.
- `--real-history` copies this Mac's history, which names real apps and groups. Keep those captures out of commits, as with live evidence.
- A live copy shows only the history it wrote into its scratch home: `No history yet` for the first minute.
- `type` replaces the whole field. Send `""` to clear it.
- In replay, Right Now lists the fixture's groups, not this Mac's; the PIDs come from the fixture.
