#!/usr/bin/env bash
# Open drafted PR comments in a local browser editor, then post them with gh.
set -euo pipefail

usage() {
    cat <<'HELP'
Usage: comment-builder.sh <PR> <comments.json> [--replace]
       comment-builder.sh --status
       comment-builder.sh --stop

Opens an editor page for drafted comments on <PR> (number, URL or branch;
a number needs the repo as the current directory). Each comment gets a text
box, a link to where it goes, and Post/Skip buttons. Check drafts and click
Submit all to send them together. Selected inline drafts are grouped into
one review per commit. Unchecked drafts stay in the editor.

The editor server runs in its own terminal (tmux window when inside tmux,
otherwise a new gnome-terminal/konsole/x-terminal-emulator tab on Linux or a
Terminal.app window on macOS), so this command returns at once and agents never
block on it. There is one server per PR: rerunning adds new comments to the open
editor instead of starting another. Servers stop on the page's Done button,
when their terminal closes, or after COMMENT_BUILDER_IDLE_MIN (default 30)
minutes with no open page. Drafts and posted state persist per PR in
${XDG_STATE_HOME:-~/.local/state}/comment-builder/.

  --replace   drop this PR's unposted drafts before adding the new ones
  --status    list sessions, their progress, and running servers
  --stop      stop every running server

comments.json is an array (or {"comments": [...]}) of:
  {"type": "general", "body": "..."}                      PR conversation
  {"type": "inline", "path": "src/a.ts", "line": 42,      line in the diff
   "side": "RIGHT", "start_line": 40, "body": "..."}      side/start_line optional;
                                                          LEFT = the old file
  {"type": "reply", "in_reply_to": 1234567, "body": "..."} review comment id
Inline comments may give "commit_id"; otherwise they target the PR head when
first loaded, so line numbers keep meaning what they did when drafted.

Environment: COMMENT_BUILDER_TERMINAL=auto|tmux|gnome|konsole|x|macos|background
Requires gh (authenticated) and python3 >= 3.9. Keep comment_builder.py beside
this script when copying workflows.
HELP
}
fail() { printf 'comment-builder: %s\n' "$*" >&2; exit 1; }

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
helper="$script_dir/comment_builder.py"
[[ -f "$helper" ]] || fail "missing $helper"
command -v python3 >/dev/null || fail 'python3 is required'
py() { python3 -I "$helper" "$@"; }

case "${1:-}" in
    -h|--help) usage; exit 0 ;;
    --status) py status; exit ;;
    --stop) py stop; exit ;;
    '') usage >&2; exit 2 ;;
esac

replace=
args=()
for a in "$@"; do
    case "$a" in
        --replace) replace=--replace ;;
        -*) fail "unknown option: $a" ;;
        *) args+=("$a") ;;
    esac
done
[[ ${#args[@]} -eq 2 ]] || { usage >&2; exit 2; }
pr=${args[0]}
file=${args[1]}
[[ -f "$file" ]] || fail "no such file: $file"

# Validates, resolves the PR, and reuses a running server when there is one.
out=$(py prepare "$pr" "$file" ${replace:+"$replace"})
session=${out%%$'\t'*}
mode=${out##*$'\t'}
if [[ "$mode" == live ]]; then
    printf 'Editor already running for this PR; reopened it: %s\n' "$(py url "$session")"
    exit 0
fi

# Quote the serve command once so every terminal runs it the same way. On a
# crash the terminal stays open so the error can be read.
q() { printf '%q' "$1"; }
serve="python3 -I $(q "$helper") serve $(q "$session") || { echo; read -r -p 'comment-builder failed; press Enter to close. ' _; }"
in_bash="bash -c $(q "$serve")"
title="comment-builder $(basename -- "$session")"
log="$session/server.log"

pick_terminal() {
    local t=${COMMENT_BUILDER_TERMINAL:-auto}
    [[ "$t" != auto ]] && { printf '%s' "$t"; return; }
    if [[ -n "${TMUX:-}" ]] && command -v tmux >/dev/null; then printf tmux
    elif [[ "$(uname -s)" == Darwin ]]; then printf macos
    elif [[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]] && command -v gnome-terminal >/dev/null; then printf gnome
    elif [[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]] && command -v konsole >/dev/null; then printf konsole
    elif [[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]] && command -v x-terminal-emulator >/dev/null; then printf x
    else printf background
    fi
}

term=$(pick_terminal)
case "$term" in
    tmux) tmux new-window -d -n "$title" "$in_bash" ;;
    gnome) gnome-terminal --tab --title="$title" -- bash -c "$serve" >/dev/null 2>&1 ;;
    konsole) konsole --new-tab -p tabtitle="$title" -e bash -c "$serve" >/dev/null 2>&1 & ;;
    x) x-terminal-emulator -T "$title" -e bash -c "$serve" >/dev/null 2>&1 & ;;
    macos)
        # AppleScript string: escape backslashes and double quotes.
        as_cmd=${in_bash//\\/\\\\}
        as_cmd=${as_cmd//\"/\\\"}
        osascript -e "tell application \"Terminal\" to do script \"$as_cmd\"" \
                  -e 'tell application "Terminal" to activate' >/dev/null ;;
    background)
        nohup python3 -I "$helper" serve "$session" >"$log" 2>&1 </dev/null &
        disown || true ;;
    *) fail "unknown COMMENT_BUILDER_TERMINAL: $term" ;;
esac

# Wait for the server to publish its port, then report the URL.
for _ in $(seq 1 100); do
    if [[ -s "$session/server.json" ]]; then
        printf 'Editor running (%s): %s\n' "$term" "$(py url "$session")"
        exit 0
    fi
    sleep 0.1
done
[[ "$term" == background ]] && tail -n 20 "$log" >&2 || true
fail "server did not start within 10s (terminal: $term); try COMMENT_BUILDER_TERMINAL=background"
