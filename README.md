# Vitals

A macOS menu bar app that tells you whether your Mac is OK and, when it is slow, what is causing it: Claude Code sessions, builds, dev servers, or apps. It suggests fixes and never stops anything on its own. A details window shows the last 7 days and every running process group; history stays on your Mac.

Early development. Requires macOS 26 and Xcode 27.

```bash
./run.sh                               # build and launch
cd Packages/VitalsCore && swift test   # run tests
./install.sh                           # install to /Applications
```
