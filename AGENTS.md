# Vitals

macOS 26 menu bar app in SwiftUI. All logic and tests live in `Packages/VitalsCore`; the `Vitals/` app target only renders UI.

`docs/` and `plan/` are Git-ignored local notes. Read them when present, but never link to or copy from them in committed files.

## Rules

- Never stop, signal, or quit a process without the user's explicit confirmation.
- No third-party dependencies. The app is intentionally not sandboxed.
- English only: UI strings, code, comments, and commit messages. UI strings go in `Vitals/Localizable.xcstrings`.
- The repo will be public. README.md, AGENTS.md and the verification skill in `.agents/skills/` are the only committed docs. Never commit secrets, Team IDs, personal paths or emails, or raw process snapshots (keep those in Git-ignored `dumps/`).

## Verification

- `cd Packages/VitalsCore && swift test` passes.
- After changing anything a Vitals user can see or trigger (the menu bar icon, its popover and menus, the details window, notifications, or the files Vitals writes), follow `.agents/skills/verify-vitals/SKILL.md` for the affected features and include the evidence. Do this without being asked.
- No evidence means the change is not done. If verification cannot run (no unlocked macOS session, for example), report the change as unverified and say why.
- Adding or changing a feature updates `.agents/skills/verify-vitals/features/` in the same change.
- Quit any Vitals copy you launched and delete temporary app bundles you created.
