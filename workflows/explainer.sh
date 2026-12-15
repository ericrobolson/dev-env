#!/usr/bin/env bash
# Compatibility wrapper: the explainer workflow now lives in skills/f-explainer.
set -euo pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
skill="${EXPLAINER_SKILL_DIR:-$here/../skills/f-explainer}/scripts"
[[ -d $skill ]] || { printf 'explainer: skill scripts not found at %s (set EXPLAINER_SKILL_DIR)\n' "$skill" >&2; exit 1; }

case "${1:-}" in
    -h|--help)
        cat <<'HELP'
Usage: explainer.sh [topic or request ...]     setup + new dir + print workflow prompt
       explainer.sh --setup-only               install/check local TTS
       explainer.sh --render /path/deck.json   synthesize cached narration
       explainer.sh --quiz /path/explainer-dir seed the Socratic quiz

Thin wrapper over skills/f-explainer/scripts/*.sh (see that SKILL.md).
HELP
        exit 0 ;;
    --setup-only) [[ $# == 1 ]] || { echo 'explainer: unexpected setup arguments' >&2; exit 1; }
                  exec "$skill/setup.sh" ;;
    --render)     [[ $# == 2 && -f $2 ]] || { echo 'explainer: --render requires an existing deck.json' >&2; exit 1; }
                  exec "$skill/render.sh" "$2" ;;
    --quiz)       [[ $# == 2 ]] || { echo 'explainer: --quiz requires an explainer directory' >&2; exit 1; }
                  exec "$skill/quiz.sh" "$2" ;;
    --*)          echo "explainer: unknown option: $1" >&2; exit 1 ;;
    *)            exec "$skill/prompt.sh" "$@" ;;
esac
