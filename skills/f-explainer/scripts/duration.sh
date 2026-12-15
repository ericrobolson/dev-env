#!/usr/bin/env bash
# Report per-slide start/duration and total from audio-manifest.json.
# --strict exits 3 when the total is outside 3–7 minutes.
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

strict=
[[ ${1:-} == --strict ]] && { strict=1; shift; }
[[ $# -eq 1 && $1 != -h && $1 != --help ]] || { printf 'Usage: duration.sh [--strict] <explainer-dir>\n'; exit 0; }
ensure_tool jq jq jq
dir=$(explainer_dir "$1")
manifest=$dir/audio-manifest.json
[[ -f $manifest ]] || fail "no audio-manifest.json in $dir (run render.sh)"
jq -r '
    def clock: floor as $s | "\($s / 60 | floor):\($s % 60 | tostring | if length < 2 then "0" + . else . end)";
    (reduce .slides[] as $s ({t: 0, rows: []};
        .rows += ["  \($s.id | . + (" " * (8 - length)))start \(.t | clock)  length \($s.duration_seconds | clock)  (\($s.duration_seconds)s)"]
        | .t += $s.duration_seconds)) as $r
    | "slide   timing", $r.rows[], "TOTAL \($r.t | clock) (\($r.t | floor)s)"' "$manifest"
total=$(jq '[.slides[].duration_seconds] | add | floor' "$manifest")
if (( total < 180 || total > 420 )); then
    info "WARNING: total ${total}s is outside the 3–7 minute range (ideal 3–4); revise narration and rerun render.sh"
    [[ -n $strict ]] && exit 3
elif (( total > 240 )); then
    info "Note: ${total}s is within range but above the ideal 3–4 minutes"
fi
exit 0
