# Vitals

A macOS menu bar app that tells you whether your Mac is OK and, when it is slow, what is causing it: Claude Code sessions, builds, dev servers, or apps. It suggests fixes and never stops anything on its own. A details window shows the last 7 days and every running process group; history stays on your Mac.

Early development. Requires macOS 26 and Xcode 27. There is no notarized download yet, so build it yourself:

```bash
./run.sh                               # build and launch
cd Packages/VitalsCore && swift test   # run tests
./install.sh                           # install to /Applications
```

`install.sh` builds a Release copy, quits the running Vitals, moves the previous `/Applications/Vitals.app` to the Trash, then installs and launches the new one (`--no-open` skips the launch).

## Privacy

Vitals sends nothing over the network. To tell what is slowing your Mac down, it reads the command lines, working folders and listening ports of your own processes, and the names of running Claude Code sessions from `~/.claude/sessions` (never the conversations). It keeps its files on your Mac:

- `~/Library/Application Support/Vitals/History`: a week of per-minute history, naming apps, commands and project folders, but no command lines or paths.
- `~/Library/Logs/Vitals/diagnosis.log` and `actions.log`: when the verdict changed, and what you stopped or quit.
- `~/Library/Logs/Vitals/Recordings`: written only when you choose Save Recording (hold Option in the ⚙ menu). A recording holds real command lines, paths and session names. Before attaching one to an issue, scrub it with `swift run vitals-dump --fixture <recording> --out <folder>` in `Packages/VitalsCore`, then read what it wrote.
