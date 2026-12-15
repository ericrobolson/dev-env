#!/usr/bin/env bash
# Show or set an explainer's stage, and the next command to run.
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

if [[ ${1:-} == -h || ${1:-} == --help || $# -lt 1 ]]; then
    printf 'Usage: stage.sh <explainer-dir> [stage]\nStages: %s\n' "${stages[*]}"; exit 0
fi
ensure_tool jq jq jq
dir=$(explainer_dir "$1")
[[ $# -ge 2 ]] && set_stage "$dir" "$2"
[[ -f $dir/state.json ]] || fail "no state.json in $dir (run new.sh first)"
stage=$(jq -r .stage "$dir/state.json")
s="$scripts_dir"
case $stage in
    new)      next="Research: read references/research.md, then: $s/stage.sh $dir research" ;;
    research) next="Write deck.json (references/writing.md), then: $s/validate-deck.sh $dir/deck.json && $s/stage.sh $dir write" ;;
    write)    next="$s/render.sh $dir/deck.json" ;;
    audio)    next="Optional visuals/<id>.html (references/player.md), then: $s/build-player.sh $dir" ;;
    player)   next="Write notes.md, then: $s/verify.sh $dir, then test in a browser" ;;
    verified) next="Hand off index.html; after the user watches: $s/quiz.sh $dir" ;;
    socratic) next="Continue the f-socratic-tutor session; state: $dir/tutor-state.json" ;;
    done)     next="Nothing left. Quiz results are in notes.md" ;;
esac
printf 'request: %s\nstage:   %s\nnext:    %s\n' "$(jq -r .request "$dir/state.json")" "$stage" "$next"
