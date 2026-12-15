#!/usr/bin/env bash
# Socratic stage: seed an f-socratic-tutor state from this explainer (one
# subskill per slide, linked to slide start times) and print how to proceed.
# Idempotent: an existing tutor state is kept and its map shown.
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

[[ $# -eq 1 && $1 != -h && $1 != --help ]] || { printf 'Usage: quiz.sh <explainer-dir>\n'; exit 0; }
dir=$(explainer_dir "$1")
tutor=$(cd "$skill_dir/.." && pwd)/f-socratic-tutor
[[ -x $tutor/scripts/tutor-state.sh ]] || fail "f-socratic-tutor skill not found beside f-explainer ($tutor); install both skills together"
[[ -f $dir/audio-manifest.json ]] || fail "no audio-manifest.json in $dir; finish the explainer first"
"$tutor/scripts/tutor-state.sh" from-explainer "$dir"
[[ -f $dir/state.json ]] && set_stage "$dir" socratic
cat <<NEXT

NEXT: follow $tutor/SKILL.md in "Explainer mode".
  state:   $dir/tutor-state.json
  script:  $tutor/scripts/tutor-state.sh
  sources: $dir/deck.json, $dir/notes.md
When the final assessment is done, append "Quiz results" to notes.md and run:
  $scripts_dir/stage.sh $dir done
NEXT
