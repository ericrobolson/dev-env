#!/usr/bin/env bash
# Shared helpers for f-socratic-tutor scripts. Source, do not execute.

fail() { printf 'f-socratic-tutor: %s\n' "$*" >&2; exit 1; }

# ensure_tool <command> <brew package> <apt package>
# Idempotent: returns at once when the tool exists. Otherwise asks before
# installing when run in a terminal; non-interactive callers (agents) get the
# exact install command to show the user, and a nonzero exit.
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
