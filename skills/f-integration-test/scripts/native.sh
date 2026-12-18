#!/usr/bin/env bash
# Records, screenshots, and clicks one macOS app window.
#   native.sh start <pid> <out.mov>
#   native.sh stop  <out.mov>
#   native.sh shot  <pid> <out.png>
#   native.sh click <pid> <x> <y>     in pixels of the screenshot
set -euo pipefail

fail() { echo "$*" >&2; exit 1; }
[[ $(uname) == Darwin ]] || fail 'native.sh is macOS only; see platforms/native-linux.md'
here=$(cd "$(dirname "$0")" && pwd)
window() { swift "$here/window.swift" "$@"; }

case "${1:-} $#" in
    'start 3')
        bounds=$(window bounds "$2")
        read -r _ x y w h <<< "$bounds"
        mkdir -p "$(dirname "$3")"
        rm -f "$3" "$3.stdin"
        # -l<id> is ignored for video and records the whole screen, so use the
        # window's area. screencapture stops when stdin ends, so hold a FIFO open.
        mkfifo "$3.stdin"
        nohup screencapture -x -v -k "-R$x,$y,$w,$h" "$3" <> "$3.stdin" > "$3.log" 2>&1 &
        echo $! > "$3.pid"
        sleep 1
        kill -0 "$(cat "$3.pid")" 2>/dev/null || fail "Recording did not start: $(cat "$3.log")"
        ;;
    'stop 2')
        [[ -f "$2.pid" ]] || fail "No recording in progress for $2"
        pid=$(cat "$2.pid")
        kill -INT "$pid" 2>/dev/null || true
        for _ in {1..50}; do kill -0 "$pid" 2>/dev/null || break; sleep 0.2; done
        [[ -s "$2" ]] || fail "No video was written: $(cat "$2.log")"
        rm -f "$2.pid" "$2.stdin" "$2.log"
        ;;
    'shot 3')
        bounds=$(window bounds "$2")
        mkdir -p "$(dirname "$3")"
        screencapture -x -o "-l${bounds%% *}" "$3"
        ;;
    'click 4') window click "$2" "$3" "$4" ;;
    *) sed -n '2,6s/^# \{0,1\}//p' "$0" >&2; exit 1 ;;
esac
