# Settings menu

The ⚙ button in the popover footer opens a small menu. `Launch at Login` toggles starting Vitals at login, with a checkmark when it is on. `Allow in Login Items…` appears when macOS waits for approval. `Show Action Log` opens the list of processes Vitals stopped and apps it quit, and is disabled until that log exists. Holding Option turns it into `Save Recording`, which saves the last 11 minutes of measurements and the shown verdict, then reveals the folder in Finder.

## Sub-features

- `menu-open`: the ⚙ button opens the menu.
- `menu-login`: `Launch at Login` with its checkmark, and `Allow in Login Items…` when approval is pending.
- `menu-action-log`: `Show Action Log`, disabled while no action has been logged.
- `menu-save-recording`: `Save Recording` (Option) writes `window.json` and `shown.json` into a dated folder under `Library/Logs/Vitals/Recordings/`.

## How to get to it (user POV)

- Open the popover and click ⚙ in the footer; hold Option for `Save Recording`.

## Driving it with vitals.sh

Preconditions:

- `$V doctor` exits 0 and the screen is not in use by the user (`menu` moves the cursor for a moment).
- `Save Recording` needs a live copy: `$V launch --live`. A replay copy has no samples to save.

- **Open and read.** Run `$V menu <pid>`. It prints `item: Launch at Login` (with `[✓]` when on), `item: Show Action Log (disabled)` on a fresh scratch home, and `item: Save Recording`, then closes the menu. The popover stays open.
- **Save a recording.** Run `$V menu <pid> "Save Recording"`. It prints `pressed menu item: Save Recording`. A Finder window opens on the new folder. After `$V quit <pid>`, the evidence holds `logs/Recordings/<date time>/window.json` and `shown.json`, and the user's real `~/Library/Logs/Vitals/Recordings/` gained nothing.
- **Action log.** After a confirmed live action on a stand-in, `$V menu <pid>` lists `Show Action Log` enabled, and the evidence has `logs/actions.log`. Choosing it opens the log in the default text app.
- **Proof.** Save the `menu` output with `$V note <pid> menu "$($V menu <pid>)"` and list the recording folder from the evidence.

## Gotchas

- Never choose `Launch at Login` in a Debug build. It registers the build folder's app as a login item, shared by bundle ID with the installed app. `menu` refuses it. Read its checkmark only.
- `Save Recording` is the Option alternate of `Show Action Log`. Accessibility lists both, so `menu` can choose it without holding Option. That skips the Option gesture itself, which only a person can confirm.
- `Save Recording` reveals the folder in Finder, a window the user sees and closes. Recordings hold raw process snapshots: they stay in the Git-ignored evidence, never in fixtures without scrubbing (`swift run vitals-dump --fixture`).
- A plain `click` on ⚙ (rather than `menu`) can release the mouse over an item and choose it. Use `menu`.
