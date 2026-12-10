#!/bin/bash
# Build this checkout's Debug app and launch it. A local launcher, not an installer.
set -euo pipefail

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
derived_data="$project_dir/build/DerivedData"
app_path="$derived_data/Build/Products/Debug/Vitals.app"

if ! /usr/bin/xcodebuild -version >/dev/null 2>&1; then
    echo "Xcode's command-line build tools are unavailable." >&2
    echo "Install Xcode, then select it with:" >&2
    echo "  sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer" >&2
    exit 1
fi

echo "Building Vitals (Debug)…"
/usr/bin/xcodebuild \
    -quiet \
    -project "$project_dir/Vitals.xcodeproj" \
    -scheme Vitals \
    -configuration Debug \
    -destination "platform=macOS,arch=$(/usr/bin/uname -m)" \
    -derivedDataPath "$derived_data" \
    SDK_STAT_CACHE_ENABLE=NO \
    build

# Quit only this checkout's Debug app and wait for it before launching the new build.
# Prints the paths of other running Vitals copies so the caller can warn about them.
others="$(/usr/bin/osascript -l JavaScript - "$app_path" <<'JXA'
ObjC.import('AppKit');
function run(argv) {
    const apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier('local.vitals.app');
    const others = [];
    for (let i = 0; i < apps.count; i++) {
        const app = apps.objectAtIndex(i);
        const path = app.bundleURL.isNil() ? '' : ObjC.unwrap(app.bundleURL.path);
        if (path !== argv[0]) { others.push(path); continue; }
        if (!app.terminate) throw new Error('Please quit Vitals, then run this command again.');
        for (let attempt = 0; attempt < 100 && !app.isTerminated; attempt++) {
            $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.1));
        }
        if (!app.isTerminated) throw new Error('Vitals has not quit yet. Quit it and try again.');
    }
    return others.join('\n');
}
JXA
)"

/usr/bin/open "$app_path"
echo "Vitals launched. Click its icon in the macOS menu bar to open the popover."
if [[ -n "$others" ]]; then
    echo "Note: another Vitals copy is also running, so the menu bar shows two icons:" >&2
    echo "$others" >&2
fi
