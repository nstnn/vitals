# Vitals

macOS 26 menu bar app in SwiftUI. All logic and tests live in `Packages/VitalsCore`; the `Vitals/` app target only renders UI.

`docs/` and `plan/` are Git-ignored local notes. Read them when present, but never link to or copy from them in committed files.

## Rules

- Never stop, signal, or quit a process without the user's explicit confirmation.
- No third-party dependencies. The app is intentionally not sandboxed.
- English only: UI strings, code, comments, and commit messages. UI strings go in `Vitals/Localizable.xcstrings`.
- The repo will be public. README.md and AGENTS.md are the only committed docs. Never commit secrets, Team IDs, personal paths or emails, or raw process snapshots (keep those in Git-ignored `dumps/`).

## Verify

- `cd Packages/VitalsCore && swift test` passes.
- For a visible change, run `./run.sh` and check the popover, or report it as unverified.
- Quit any Vitals copy you launched and delete temporary app bundles you created.
