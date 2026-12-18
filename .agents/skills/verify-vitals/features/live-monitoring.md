# Live monitoring

Vitals measures the Mac from launch, without waiting for the popover. It classifies processes into groups and diagnoses them. Findings are steadied: a finding shows after 2 scans and goes after 3. Each change of the shown findings is written to the diagnosis log, and one history point is kept per minute for 7 days. The menu bar icon follows the shown level.

## Sub-features

- `live-first-verdict`: the icon reads `Vitals: checking` until the first measurement, then a level.
- `live-hysteresis`: findings appear only after a second scan, so the first verdict can be `all good` before a lasting warning shows.
- `live-diagnosis-log`: `Library/Logs/Vitals/diagnosis.log` gets a `start` line at launch, then one line per change: UTC time, level, each finding with its values, plus pressure, swap, memory used and CPU idle.
- `live-history`: `Library/Application Support/Vitals/History/<day>.jsonl` gets a point a minute; the History tab draws them.
- `live-idle-cost`: with the popover and the details window closed, Vitals stays under 1% CPU, also after both have been open.
- `live-sessions`: Claude Code session rows are named from `~/.claude/sessions` (linked read-only into the scratch home).

## How to get to it (user POV)

- Launch Vitals and leave it running; look at the icon or open the popover.
- Read the logs under `~/Library/Logs/Vitals/` (installed app) or in the evidence folder (verification copy).

## Driving it with vitals.sh

Preconditions:

- `$V doctor` exits 0.
- Remember that the verdict depends on this Mac at that moment, so assert the shape of the output, not specific values.

- **Launch live.** Run `$V launch --live`. It prints a level after the first measurement, within a few seconds.
- **Watch it settle.** Wait 15 s, then run `$V status <pid>` and `$V capture <pid> popover live`. The capture shows this Mac's memory, CPU, disk, battery or thermal, and its largest groups.
- **History point.** Keep the copy running for at least 70 s, so the first history point is written.
- **Idle cost.** Open the popover and the details window, then close both (see `details-reopen` in [Details window](./details-window.md)). Run `ps -o time= -p <pid>` twice, 60 s apart. The CPU time grows by less than 0.6 s.
- **Quit and collect.** Run `$V quit <pid>`. The evidence holds `logs/diagnosis.log` with a `start` line at the launch time followed by level lines, and `history/<today>.jsonl` with at least one point.
- **Isolation.** Run `grep -c "<launch minute in UTC>.*start" ~/Library/Logs/Vitals/diagnosis.log` (for example `21:28:4`). It prints `0`: the copy did not write into the user's log.
- **Proof.** Keep `launch.txt`, the capture and the copied logs. Quote only level and finding kinds from them in a report, never process names or paths.

## Gotchas

- The installed app writes to the user's real log meanwhile. A line there at your launch time is its own, unless it is a `start` line.
- A live run cannot reproduce a specific incident. Use a replay fixture, or record one with `cd Packages/VitalsCore && swift run vitals-dump --record <seconds> --out ../../dumps/recordings`.
- A copy whose popover never opened always looks cheap. Measure `live-idle-cost` only after opening and closing both.
- Idle-session and Spotlight findings need minutes of history. A short live run won't show them; that is not a failure.
- The scratch home links `.claude/sessions` to the real folder. `quit` copies only logs and history into the evidence, and `cleanup` deletes the whole scratch home, link included.
