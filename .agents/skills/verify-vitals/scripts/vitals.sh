#!/bin/bash
# Launch, inspect, drive and tear down Debug copies of Vitals for verification.
# Run with no arguments for usage. Works from any directory and through a symlinked skill folder.
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
root="$(git -C "$script_dir" rev-parse --show-toplevel 2>/dev/null)" || {
    echo "vitals.sh: cannot find the repository root from $script_dir" >&2; exit 1; }

verify_dir="$root/build/verify"          # Git-ignored (/build/)
runs_dir="$verify_dir/run"               # one folder per launched copy; removed by cleanup
evidence_root="$verify_dir/evidence"     # proof; never removed by this script
bin_dir="$verify_dir/bin"
ax="$bin_dir/vitals-ax"
app="$root/build/DerivedData/Build/Products/Debug/Vitals.app"
app_bin="$app/Contents/MacOS/Vitals"
fixtures="$root/Packages/VitalsCore/Tests/VitalsCoreTests/Fixtures/Diagnosis"

usage() {
    cat <<'EOF'
Usage: vitals.sh <command> [arguments]

  doctor                       Read-only: Xcode, build freshness, screen lock, permissions,
                               every running Vitals copy (ours or not) and our copies' state.
  build                        Build the Debug app into build/DerivedData (as run.sh does).
  fixtures                     List replayable fixtures with their expected verdicts.
  launch (--replay <fixture|window.json> | --live) [options]
                               Start a Debug copy, wait until it shows a verdict, print its pid.
      --history <folder>       Replay only: show history from this folder (read, never written).
      --real-history           Replay only: copy this Mac's history into the run and show it.
      --popover                Open the popover after launch (-VitalsOpenPopover).
      --expand <n>             Expand the first n resource rows (-VitalsExpandRows).
      --confirm <n>            Ask to confirm row n's Stop or Quit (-VitalsConfirmRow); never acts.
      --details [history|now]  Open the details window at launch (-VitalsOpenDetails).
      --light                  Force the light appearance.
  status <pid>                 The menu bar item's label, e.g. "Vitals: warning".
  windows <pid>                On-screen windows: id, kind (popover|window), x y w h, title.
  toggle <pid>                 Press the menu bar item (opens or closes the popover). No cursor.
  open-popover <pid>           Open the popover unless it is open, then print its window line.
  tree <pid>                   Accessibility tree of the details window (the popover is not in it).
  press <pid> <label>...       Press buttons, tabs, rows or menu items in the details window by
                               label, in order (e.g. a pop-up, then its item).
  type <pid> <text>            Set the details window's search field (Right Now tab).
  click <pid> <popover|details> <x> <y>
                               Click at (x, y) points from the window's top left; a negative value
                               counts from the right or bottom edge. Moves the real cursor for a
                               moment; refuses when locked or another window covers the point.
  menu <pid> [item]            Open the popover's settings menu (gear), list its items with their
                               checkmarks, press <item> if given, else close it. Refuses
                               "Launch at Login". Moves the real cursor for a moment.
  capture <pid> <popover|details> <name>
                               Screenshot that window into the copy's evidence folder.
  note <pid> <name> <text...>  Write a text file into the copy's evidence folder.
  evidence <pid>               Print the copy's evidence folder.
  quit <pid>                   Quit a copy this script launched; save its logs into its evidence.
  cleanup                      Quit every copy this script launched and remove run state.
                               Evidence stays in build/verify/evidence/.
EOF
}

die() { echo "vitals.sh: $*" >&2; exit 1; }

ensure_ax() {
    local source="$script_dir/vitals-ax.swift"
    if [[ ! -x "$ax" || "$source" -nt "$ax" ]]; then
        mkdir -p "$bin_dir"
        /usr/bin/xcrun swiftc -O "$source" -o "$ax" >/dev/null || die "could not compile vitals-ax"
    fi
}

# The run folder of a pid this script launched, or nothing.
run_of() {
    local pid="$1" dir
    [[ -d "$runs_dir" ]] || return 0
    for dir in "$runs_dir"/*/; do
        [[ -f "$dir/pid" && "$(cat "$dir/pid")" == "$pid" ]] && { echo "${dir%/}"; return 0; }
    done
    return 0
}

# True while pid runs this checkout's Debug binary (guards against a reused pid).
is_our_binary() {
    local command
    command="$(/bin/ps -p "$1" -o command= 2>/dev/null)" || return 1
    [[ "$command" == "$app_bin"* ]]
}

require_ours() {
    local pid="$1" run
    [[ "$pid" =~ ^[0-9]+$ ]] || die "needs a pid"
    run="$(run_of "$pid")"
    [[ -n "$run" ]] || die "pid $pid was not launched by vitals.sh; never drive or quit it"
    is_our_binary "$pid" || die "pid $pid is no longer running this checkout's Debug Vitals"
    echo "$run"
}

window_id() {
    local pid="$1" kind="$2"
    [[ "$kind" == details ]] && kind=window
    "$ax" windows "$pid" | /usr/bin/awk -v k="$kind" '$2 == k && !found { print $1; found = 1 }'
}

cmd_doctor() {
    ensure_ax
    local problems=0 version newest pid command run
    version="$(/usr/bin/xcodebuild -version 2>/dev/null | head -1 || true)"
    if [[ -n "$version" ]]; then echo "xcode: $version"; else echo "xcode: MISSING (install Xcode 27, select it with xcode-select)"; problems=1; fi

    if [[ -x "$app_bin" ]]; then
        newest="$(/usr/bin/find "$root/Vitals" "$root/Packages/VitalsCore/Sources" "$root/Vitals.xcodeproj" -type f -newer "$app_bin" 2>/dev/null | head -3 || true)"
        if [[ -n "$newest" ]]; then
            echo "build: STALE, sources changed after the last build (run: vitals.sh build):"
            echo "$newest" | sed "s|^$root/|  |"
            problems=1
        else
            echo "build: current ($(/bin/date -r "$app_bin" '+%Y-%m-%d %H:%M:%S'))"
        fi
    else
        echo "build: MISSING (run: vitals.sh build)"; problems=1
    fi

    while IFS='=' read -r key value; do
        case "$key=$value" in
            screen_locked=true) echo "screen: LOCKED (screenshots and clicks fail until the user unlocks)"; problems=1 ;;
            screen_locked=false) echo "screen: unlocked" ;;
            accessibility=false) echo "accessibility: NOT GRANTED to this terminal (status, toggle, tree, press fail)"; problems=1 ;;
            accessibility=true) echo "accessibility: granted" ;;
            screen_capture=false) echo "screen capture: NOT GRANTED to this terminal (capture fails)"; problems=1 ;;
            screen_capture=true) echo "screen capture: granted" ;;
        esac
    done < <("$ax" env)

    echo "running Vitals copies:"
    local any=0
    while read -r pid command; do
        [[ -n "$pid" ]] || continue
        any=1
        run="$(run_of "$pid")"
        if [[ -n "$run" ]]; then
            echo "  $pid OURS ($(basename "$run")): $("$ax" status "$pid" 2>/dev/null || echo 'no menu bar item yet')"
            "$ax" windows "$pid" | sed 's/^/    window /'
        else
            echo "  $pid NOT OURS, never drive or quit it: ${command%% -*}"
        fi
    done < <(/bin/ps -axo pid=,command= | /usr/bin/grep '/Vitals.app/Contents/MacOS/Vitals' | /usr/bin/grep -v grep | sed 's/^ *//')
    [[ $any == 1 ]] || echo "  none"

    if [[ -d "$runs_dir" ]]; then
        for run in "$runs_dir"/*/; do
            [[ -f "$run/pid" ]] || continue
            pid="$(cat "$run/pid")"
            is_our_binary "$pid" || echo "  stale run folder $(basename "$run") (pid $pid gone): run vitals.sh cleanup"
        done
    fi
    [[ $problems == 0 ]] && echo "doctor: OK" || { echo "doctor: PROBLEMS above"; return 1; }
}

cmd_build() {
    local pid command
    while read -r pid command; do
        [[ -n "$pid" ]] || continue
        if [[ "$command" == "$app_bin"* && -z "$(run_of "$pid")" ]]; then
            die "pid $pid runs this checkout's Debug build and was not launched by vitals.sh. Ask the user before rebuilding under it."
        fi
    done < <(/bin/ps -axo pid=,command= | sed 's/^ *//')
    echo "Building Vitals (Debug)…"
    /usr/bin/xcodebuild -quiet -project "$root/Vitals.xcodeproj" -scheme Vitals -configuration Debug \
        -destination "platform=macOS,arch=$(/usr/bin/uname -m)" -derivedDataPath "$root/build/DerivedData" \
        SDK_STAT_CACHE_ENABLE=NO build
    echo "built: $app"
}

cmd_fixtures() {
    local dir
    for dir in "$fixtures"/*/; do
        echo "$(basename "$dir"): $(/usr/bin/plutil -extract level raw -o - "$dir/expected.json" 2>/dev/null)" \
            "$(/usr/bin/grep -o '"kind" *: *"[a-zA-Z]*"' "$dir/expected.json" | sed 's/.*"\([a-zA-Z]*\)"$/\1/' | tr '\n' ' ')"
    done
}

cmd_launch() {
    ensure_ax
    [[ -x "$app_bin" ]] || die "no Debug build; run: vitals.sh build"
    local mode="" replay="" history="" real_history=0 popover=0 expand="" confirm="" details="" light=0
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --replay) mode=replay; replay="${2:?--replay needs a fixture name or window.json}"; shift ;;
            --live) mode=live ;;
            --history) history="${2:?--history needs a folder}"; shift ;;
            --real-history) real_history=1 ;;
            --popover) popover=1 ;;
            --expand) expand="${2:?--expand needs a number}"; shift ;;
            --confirm) confirm="${2:?--confirm needs a row number}"; shift ;;
            --details) details=history; if [[ "${2:-}" == history || "${2:-}" == now ]]; then details="$2"; shift; fi ;;
            --light) light=1 ;;
            *) die "unknown launch option $1" ;;
        esac
        shift
    done
    [[ -n "$mode" ]] || die "launch needs --replay <fixture|window.json> or --live"

    local stamp label run evidence
    stamp="$(/bin/date '+%Y%m%d-%H%M%S')"
    if [[ $mode == replay ]]; then
        if [[ -f "$fixtures/$replay/window.json" ]]; then replay="$fixtures/$replay/window.json"; fi
        [[ -f "$replay" ]] || die "no fixture or file '$replay' (see: vitals.sh fixtures)"
        replay="$(cd "$(dirname "$replay")" && pwd)/$(basename "$replay")"
        label="replay-$(basename "$(dirname "$replay")")"
    else
        [[ -z "$history" && $real_history == 0 ]] || die "--history and --real-history only work with --replay; live history goes to the run's scratch home"
        label="live"
    fi
    run="$runs_dir/$stamp-$label"
    evidence="$evidence_root/$stamp-$label"
    mkdir -p "$run" "$evidence"

    local args=()
    if [[ $mode == replay ]]; then
        args+=(-VitalsReplay "$replay")
        if [[ $real_history == 1 ]]; then
            history="$run/history"
            mkdir -p "$history"
            cp -R "$HOME/Library/Application Support/Vitals/History/." "$history/" 2>/dev/null || true
        fi
        [[ -z "$history" ]] || args+=(-VitalsHistory "$history")
    fi
    [[ $popover == 0 ]] || args+=(-VitalsOpenPopover YES)
    [[ -z "$expand" ]] || args+=(-VitalsExpandRows "$expand")
    [[ -z "$confirm" ]] || args+=(-VitalsConfirmRow "$confirm")
    [[ -z "$details" ]] || args+=(-VitalsOpenDetails YES -VitalsDetailsTab "$details")
    [[ $light == 0 ]] || args+=(-NSRequiresAquaSystemAppearance YES)

    local pid
    if [[ $mode == live ]]; then
        # A scratch home keeps this copy's diagnosis log, history and action log apart from the
        # installed app's. Claude Code's session files stay readable, so session names still show.
        mkdir -p "$run/home/.claude"
        [[ ! -d "$HOME/.claude/sessions" ]] || ln -s "$HOME/.claude/sessions" "$run/home/.claude/sessions"
        CFFIXED_USER_HOME="$run/home" "$app_bin" ${args[@]+"${args[@]}"} </dev/null >"$run/app.log" 2>&1 &
    else
        "$app_bin" ${args[@]+"${args[@]}"} </dev/null >"$run/app.log" 2>&1 &
    fi
    pid=$!
    echo "$pid" >"$run/pid"
    echo "$evidence" >"$run/evidence"
    {
        echo "mode: $mode"
        [[ -z "$replay" ]] || echo "replay: ${replay#$root/}"
        [[ -z "$history" ]] || echo "history: ${history#$root/}"
        echo "arguments: ${args[*]:-none}" | sed "s|$root/||g"
        echo "commit: $(git -C "$root" rev-parse --short HEAD)$(git -C "$root" diff --quiet HEAD -- Vitals Packages || echo ' + uncommitted changes')"
        echo "build: $(/bin/date -r "$app_bin" '+%Y-%m-%d %H:%M:%S')"
        echo "launched: $(/bin/date '+%Y-%m-%d %H:%M:%S') pid $pid"
    } >"$evidence/launch.txt"

    # Ready = the menu bar item shows a verdict, not "Vitals: checking".
    local status="" i
    for i in $(seq 1 120); do
        kill -0 "$pid" 2>/dev/null || { cat "$run/app.log" >&2; die "Vitals exited during launch (log above)"; }
        status="$("$ax" status "$pid" 2>/dev/null || true)"
        [[ -z "$status" || "$status" == "Vitals: checking" ]] || break
        sleep 0.25
    done
    [[ -n "$status" && "$status" != "Vitals: checking" ]] || die "pid $pid showed no verdict within 30 s (status: '${status:-none}')"
    if [[ $popover == 1 ]]; then
        for i in $(seq 1 40); do [[ -n "$(window_id "$pid" popover)" ]] && break; sleep 0.25; done
        [[ -n "$(window_id "$pid" popover)" ]] || echo "warning: the popover did not open; try: vitals.sh open-popover $pid" >&2
    fi
    if [[ -n "$details" ]]; then
        for i in $(seq 1 40); do [[ -n "$(window_id "$pid" details)" ]] && break; sleep 0.25; done
        [[ -n "$(window_id "$pid" details)" ]] || echo "warning: the details window did not open" >&2
    fi
    echo "status at launch: $status" >>"$evidence/launch.txt"
    echo "pid: $pid"
    echo "status: $status"
    echo "evidence: $evidence"
}

cmd_open_popover() {
    ensure_ax
    local pid="$1" i
    require_ours "$pid" >/dev/null
    if [[ -z "$(window_id "$pid" popover)" ]]; then
        "$ax" toggle "$pid"
        for i in $(seq 1 20); do [[ -n "$(window_id "$pid" popover)" ]] && break; sleep 0.25; done
        sleep 0.4  # let it finish drawing
    fi
    "$ax" windows "$pid" | /usr/bin/awk '$2 == "popover"' | /usr/bin/grep . || die "the popover did not open"
}

cmd_click() {
    ensure_ax
    local pid="$1" kind="$2" x="$3" y="$4" id
    require_ours "$pid" >/dev/null
    # Any click elsewhere on the Mac closes the popover, so reopen it first.
    [[ "$kind" != popover ]] || cmd_open_popover "$pid" >/dev/null
    id="$(window_id "$pid" "$kind")"
    [[ -n "$id" ]] || die "no $kind window on screen for pid $pid"
    "$ax" click "$pid" "$id" "$x" "$y"
}

cmd_menu() {
    ensure_ax
    local pid="$1" id
    shift
    require_ours "$pid" >/dev/null
    cmd_open_popover "$pid" >/dev/null
    id="$(window_id "$pid" popover)"
    [[ -n "$id" ]] || die "no popover on screen for pid $pid"
    # The gear sits 295 points from the popover's left edge, 21.5 above its bottom edge.
    "$ax" menu "$pid" "$id" 295 -21.5 "$@"
}

cmd_capture() {
    ensure_ax
    local pid="$1" kind="$2" name="$3" run evidence id file width
    run="$(require_ours "$pid")"
    evidence="$(cat "$run/evidence")"
    [[ "$kind" != popover ]] || cmd_open_popover "$pid" >/dev/null
    id="$(window_id "$pid" "$kind")"
    [[ -n "$id" ]] || die "no $kind window on screen for pid $pid"
    file="$evidence/$name.png"
    /usr/sbin/screencapture -x -o -l "$id" "$file" || die "screencapture failed (screen locked or no screen capture permission? run doctor)"
    width="$("$ax" windows "$pid" | /usr/bin/awk -v id="$id" '$1 == id { print $5 }')"
    echo "$file"
    echo "scale: $(( $(/usr/bin/sips -g pixelWidth "$file" | /usr/bin/awk '/pixelWidth/ { print $2 }') / width )) image pixels per point (divide pixel positions by it for click)"
}

cmd_note() {
    local pid="$1" name="$2" run
    shift 2
    run="$(run_of "$pid")"
    [[ -n "$run" ]] || die "pid $pid was not launched by vitals.sh"
    printf '%s\n' "$*" >"$(cat "$run/evidence")/$name.txt"
    echo "$(cat "$run/evidence")/$name.txt"
}

# Quits a copy we launched and keeps its logs as evidence. Never touches other copies.
quit_run() {
    local run="$1" pid evidence i
    pid="$(cat "$run/pid")"
    evidence="$(cat "$run/evidence")"
    if is_our_binary "$pid"; then
        /usr/bin/osascript -l JavaScript - "$pid" >/dev/null <<'JXA' || true
ObjC.import('AppKit');
function run(argv) {
    const app = $.NSRunningApplication.runningApplicationWithProcessIdentifier(parseInt(argv[0]));
    if (!app.isNil()) app.terminate;
}
JXA
        for i in $(seq 1 40); do is_our_binary "$pid" || break; sleep 0.25; done
        if is_our_binary "$pid"; then
            kill -TERM "$pid" 2>/dev/null || true
            for i in $(seq 1 20); do is_our_binary "$pid" || break; sleep 0.25; done
        fi
        is_our_binary "$pid" && { echo "vitals.sh: pid $pid did not quit; ask the user" >&2; return 1; }
        echo "quit pid $pid"
    fi
    mkdir -p "$evidence"
    [[ ! -s "$run/app.log" ]] || cp "$run/app.log" "$evidence/app.log"
    if [[ -d "$run/home/Library/Logs/Vitals" ]]; then
        mkdir -p "$evidence/logs" && cp -R "$run/home/Library/Logs/Vitals/." "$evidence/logs/"
    fi
    if [[ -d "$run/home/Library/Application Support/Vitals/History" ]]; then
        mkdir -p "$evidence/history" && cp -R "$run/home/Library/Application Support/Vitals/History/." "$evidence/history/"
    fi
    echo "quit: $(/bin/date '+%Y-%m-%d %H:%M:%S')" >>"$evidence/launch.txt"
    rm -rf "$run"
    echo "evidence: $evidence"
}

cmd_quit() {
    local run
    run="$(run_of "${1:?quit needs a pid}")"
    [[ -n "$run" ]] || die "pid $1 was not launched by vitals.sh; never quit it"
    quit_run "$run"
}

cmd_cleanup() {
    local run failed=0
    if [[ -d "$runs_dir" ]]; then
        for run in "$runs_dir"/*/; do
            [[ -f "${run%/}/pid" ]] || { rm -rf "$run"; continue; }
            quit_run "${run%/}" || failed=1
        done
        rmdir "$runs_dir" 2>/dev/null || true
    fi
    echo "evidence kept in: $evidence_root"
    return $failed
}

command="${1:-}"
[[ $# -gt 0 ]] && shift
case "$command" in
    doctor) cmd_doctor ;;
    build) cmd_build ;;
    fixtures) cmd_fixtures ;;
    launch) cmd_launch "$@" ;;
    status) ensure_ax; require_ours "${1:-}" >/dev/null; "$ax" status "$1" ;;
    windows) ensure_ax; require_ours "${1:-}" >/dev/null; "$ax" windows "$1" ;;
    toggle) ensure_ax; require_ours "${1:-}" >/dev/null; "$ax" toggle "$1" ;;
    open-popover) cmd_open_popover "${1:?open-popover needs a pid}" ;;
    tree) ensure_ax; require_ours "${1:-}" >/dev/null; "$ax" tree "$1" ;;
    press) ensure_ax; require_ours "${1:-}" >/dev/null; [[ $# -ge 2 ]] || die "press needs a label"; "$ax" press "$@" ;;
    type) ensure_ax; require_ours "${1:-}" >/dev/null; "$ax" type "$1" "${2?type needs text}" ;;
    click) [[ $# == 4 ]] || die "usage: click <pid> <popover|details> <x> <y>"; cmd_click "$@" ;;
    menu) [[ $# -ge 1 ]] || die "usage: menu <pid> [item]"; cmd_menu "$@" ;;
    capture) [[ $# == 3 ]] || die "usage: capture <pid> <popover|details> <name>"; cmd_capture "$@" ;;
    note) [[ $# -ge 3 ]] || die "usage: note <pid> <name> <text...>"; cmd_note "$@" ;;
    evidence) run="$(run_of "${1:?evidence needs a pid}")"; [[ -n "$run" ]] || die "pid $1 was not launched by vitals.sh"; cat "$run/evidence" ;;
    quit) cmd_quit "$@" ;;
    cleanup) cmd_cleanup ;;
    ""|help|-h|--help) usage ;;
    *) usage >&2; exit 64 ;;
esac
