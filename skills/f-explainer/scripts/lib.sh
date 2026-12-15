#!/usr/bin/env bash
# Shared helpers for f-explainer scripts. Source, do not execute.

fail() { printf 'f-explainer: %s\n' "$*" >&2; exit 1; }
info() { printf '%s\n' "$*" >&2; }

scripts_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
skill_dir=$(dirname -- "$scripts_dir")
tts_dir=${EXPLAINER_TTS_DIR:-"$HOME/local-models/tts/kokoro-82m"}
tts_python="$tts_dir/venv/bin/python"
stages=(new research write audio player verified socratic done)

case "$(uname -s)" in Linux|Darwin) ;; *) fail 'supported platforms: Linux and macOS' ;; esac

# ensure_tool <command> <brew package> <apt package>
# Idempotent: returns at once when the tool exists. Otherwise asks before
# installing when run in a terminal; non-interactive callers (agents) get the
# exact install command to show the user, and exit 2.
ensure_tool() {
    local tool=$1 brew_pkg=${2:-$1} apt_pkg=${3:-$1} install answer
    command -v "$tool" >/dev/null 2>&1 && return 0
    if command -v brew >/dev/null 2>&1; then install="brew install $brew_pkg"
    elif command -v apt-get >/dev/null 2>&1; then install="sudo apt-get install -y $apt_pkg"
    elif command -v dnf >/dev/null 2>&1; then install="sudo dnf install -y $apt_pkg"
    elif command -v pacman >/dev/null 2>&1; then install="sudo pacman -S --noconfirm $apt_pkg"
    else fail "$tool is required; install it with your package manager and rerun"
    fi
    if [[ -t 0 && -t 2 ]]; then
        printf '%s is required. Install it now with: %s ? [y/N] ' "$tool" "$install" >&2
        read -r answer
        if [[ $answer == [yY]* ]]; then
            $install >&2 || fail "install failed: $install"
            command -v "$tool" >/dev/null 2>&1 && return 0
        fi
    fi
    printf 'MISSING TOOL: %s\nASK THE USER to run: %s\n' "$tool" "$install" >&2
    exit 2
}

# explainer_dir <path to dir or file inside it>: absolute explainer directory.
explainer_dir() {
    local p=${1:-}
    [[ -n $p ]] || fail 'an explainer directory is required'
    [[ -f $p ]] && p=$(dirname -- "$p")
    [[ -d $p ]] || fail "not a directory: $p"
    (cd "$p" && pwd)
}

# set_stage <dir> <stage>: record progress in state.json (atomic).
set_stage() {
    local dir=$1 stage=$2 s ok=
    for s in "${stages[@]}"; do [[ $s == "$stage" ]] && ok=1; done
    [[ -n $ok ]] || fail "unknown stage: $stage (one of: ${stages[*]})"
    [[ -f $dir/state.json ]] || fail "no state.json in $dir (run new.sh first)"
    jq --arg s "$stage" --arg now "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" \
        '.stage = $s | .updated = $now | .history += [{stage: $s, at: $now}]' \
        "$dir/state.json" > "$dir/state.json.part"
    mv "$dir/state.json.part" "$dir/state.json"
}
