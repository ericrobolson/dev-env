#!/usr/bin/env bash
# Validate deck.json, ensure TTS is ready, synthesize (cached) narration MP3s,
# then report measured durations. Idempotent: unchanged slides are reused.
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

[[ $# -eq 1 && $1 != -h && $1 != --help ]] || { printf 'Usage: render.sh <deck.json>\n'; exit 0; }
[[ -f $1 ]] || fail "no such file: $1"
deck=$(cd "$(dirname -- "$1")" && pwd)/$(basename -- "$1")
dir=$(dirname -- "$deck")
"$scripts_dir/validate-deck.sh" "$deck"
"$scripts_dir/setup.sh" >&2
"$tts_python" "$scripts_dir/tts.py" render "$tts_dir" "$deck"
[[ -f $dir/state.json ]] && set_stage "$dir" audio
"$scripts_dir/duration.sh" "$dir"
