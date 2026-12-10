#!/bin/bash
# Build this checkout's Release app and replace the installed copy recoverably.
set -euo pipefail

usage() {
    echo "Usage: ./install.sh [--no-open]"
    echo "Build Release, replace /Applications/Vitals.app, and launch it."
    echo "The previous app goes to the Trash. --no-open installs without launching."
    echo "VITALS_INSTALL_DIR=<dir> installs somewhere else (for testing this script)."
}

open_app=1
case "${1:-}" in
    --no-open) open_app=0; shift ;;
    --help|-h) usage; exit 0 ;;
esac
[[ $# == 0 ]] || { echo "Unknown argument. Use --help." >&2; exit 1; }

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
install_dir="${VITALS_INSTALL_DIR:-/Applications}"
target_app="$install_dir/Vitals.app"
bundle_id="local.vitals.app"
lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
lock_dir="$install_dir/.Vitals-install.lock"
# Both live next to the destination, so every step of the swap is a rename on one volume.
# The previous app keeps its name inside a private folder so it shows up as Vitals.app in the Trash.
staged_app="$install_dir/.Vitals-install-$$.app"
previous_dir="$install_dir/.Vitals-previous-$$"
previous_app="$previous_dir/Vitals.app"
run_dir=""
built_app=""
helper=""
locked=0
staged=0
moved_previous=0
installed=0
committed=0

fail() { echo "install.sh: $*" >&2; exit 1; }

cleanup() {
    local result=$?
    trap - EXIT
    if [[ $committed == 0 ]]; then
        if [[ $installed == 1 && -e "$target_app" ]]; then
            "$lsregister" -u "$target_app" >/dev/null 2>&1 || true
            /bin/rm -rf "$target_app"
        fi
        if [[ $moved_previous == 1 && -e "$previous_app" ]]; then
            if [[ ! -e "$target_app" ]] && "$helper" move "$previous_app" "$target_app"; then
                "$lsregister" -f "$target_app" >/dev/null 2>&1 || true
                echo "Restored the previous app at $target_app." >&2
            else
                echo "The previous app is at: $previous_app" >&2
            fi
        fi
    fi
    [[ ! -d "$previous_dir" ]] || /bin/rmdir "$previous_dir" 2>/dev/null || true
    if [[ $staged == 1 && -e "$staged_app" ]]; then
        "$lsregister" -u "$staged_app" >/dev/null 2>&1 || true
        /bin/rm -rf "$staged_app"
    fi
    if [[ -n "$built_app" ]]; then
        "$lsregister" -u "$built_app" >/dev/null 2>&1 || true
    fi
    if [[ -n "$run_dir" ]]; then
        if [[ $result == 0 ]]; then
            /bin/rm -rf "$run_dir"
        else
            echo "Build files kept for inspection: $run_dir" >&2
        fi
    fi
    if [[ $locked == 1 ]]; then
        /bin/rmdir "$lock_dir" || result=1
    fi
    exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

[[ -d "$install_dir" && -w "$install_dir" ]] || fail "Cannot write to $install_dir."
[[ ! -L "$target_app" ]] || fail "$target_app is a symlink; leaving it untouched."
/usr/bin/xcodebuild -version >/dev/null 2>&1 || fail "Select a working Xcode installation first."
if [[ -e "$target_app" ]]; then
    installed_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$target_app/Contents/Info.plist" 2>/dev/null || true)"
    [[ "$installed_id" == "$bundle_id" ]] || fail "Unexpected app at $target_app; leaving it untouched."
fi
[[ ! -e "$staged_app" && ! -e "$previous_dir" ]] || fail "Leftover files from an earlier install are in $install_dir."
/bin/mkdir "$lock_dir" 2>/dev/null || fail "Another install is running, or $lock_dir remains from an interrupted one."
locked=1

/bin/mkdir -p "$project_dir/build"
run_dir="$(/usr/bin/mktemp -d "$project_dir/build/install.XXXXXX")"
built_app="$run_dir/DerivedData/Build/Products/Release/Vitals.app"

# AppKit helper: trash (prints the new path), move (refuses an existing
# destination instead of nesting apps, unlike mv), and stop (quits the installed
# copy and this checkout's builds; refuses if a copy from anywhere else runs).
helper="$run_dir/install-helper"
cat >"$run_dir/InstallHelper.swift" <<'SWIFT'
import AppKit

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("install.sh: " + message + "\n").utf8))
    exit(1)
}

let args = Array(CommandLine.arguments.dropFirst())
do {
    switch (args.first ?? "", args.count) {
    case ("trash", 2):
        var destination: NSURL?
        try FileManager.default.trashItem(at: URL(fileURLWithPath: args[1]), resultingItemURL: &destination)
        guard let path = destination?.path else { fail("The Trash did not report where it put \(args[1]).") }
        print(path)
    case ("move", 3):
        try FileManager.default.moveItem(atPath: args[1], toPath: args[2])
    case ("stop", 4):
        let (installed, buildDir, bundleID) = (args[1], args[2], args[3])
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        for app in copies {
            let path = app.bundleURL?.path ?? "an unknown location"
            guard path == installed || path.hasPrefix(buildDir + "/") else {
                fail("A Vitals copy is running from \(path). Quit it, then rerun install.sh.")
            }
        }
        for app in copies {
            guard app.terminate() else { fail("Vitals refused to quit; the app was not replaced.") }
            let deadline = Date().addingTimeInterval(10)
            while !app.isTerminated && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            guard app.isTerminated else { fail("Vitals did not quit; the app was not replaced.") }
        }
    default:
        fail("Unknown helper call: \(args.joined(separator: " "))")
    }
} catch {
    fail(error.localizedDescription)
}
SWIFT
/usr/bin/xcrun swiftc -swift-version 5 -target "$(/usr/bin/uname -m)-apple-macos26.0" \
    "$run_dir/InstallHelper.swift" -o "$helper"

echo "Building Vitals (Release)…"
/usr/bin/xcodebuild -quiet \
    -project "$project_dir/Vitals.xcodeproj" -scheme Vitals \
    -configuration Release -destination "platform=macOS,arch=$(/usr/bin/uname -m)" \
    -derivedDataPath "$run_dir/DerivedData" SDK_STAT_CACHE_ENABLE=NO build \
    >"$run_dir/build.log" 2>&1 || { /usr/bin/tail -n 30 "$run_dir/build.log" >&2; fail "Build failed; the installed app was not replaced."; }

[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$built_app/Contents/Info.plist")" == "$bundle_id" ]] || fail "Unexpected build product."
/usr/bin/codesign --verify --deep --strict "$built_app"
built_hash="$(/usr/bin/shasum -a 256 "$built_app/Contents/MacOS/Vitals" | /usr/bin/awk '{print $1}')"

/bin/mkdir "$staged_app"
staged=1
/usr/bin/ditto "$built_app" "$staged_app"
/usr/bin/codesign --verify --deep --strict "$staged_app"

echo "Quitting running copies of Vitals…"
"$helper" stop "$target_app" "$project_dir/build" "$bundle_id"

if [[ -e "$target_app" ]]; then
    "$lsregister" -u "$target_app" >/dev/null 2>&1 || true
    /bin/mkdir "$previous_dir"
    "$helper" move "$target_app" "$previous_app"
    moved_previous=1
fi
"$helper" move "$staged_app" "$target_app"
staged=0
installed=1
/usr/bin/codesign --verify --deep --strict "$target_app"
[[ "$(/usr/bin/shasum -a 256 "$target_app/Contents/MacOS/Vitals" | /usr/bin/awk '{print $1}')" == "$built_hash" ]] \
    || fail "The installed executable differs from the build."
committed=1
"$lsregister" -f "$target_app" >/dev/null 2>&1 || true
echo "Installed: $target_app"

if [[ $moved_previous == 1 ]]; then
    if trashed="$("$helper" trash "$previous_app")"; then
        # Moving an app can register its new Trash path again.
        "$lsregister" -u "$trashed" >/dev/null 2>&1 || true
        echo "Previous app (recoverable): $trashed"
    else
        echo "Could not move the previous app to the Trash; it is at $previous_app" >&2
    fi
fi
if [[ $open_app == 1 ]]; then
    /usr/bin/open "$target_app" || fail "Installed, but the launch failed. Open $target_app manually."
fi
