#!/usr/bin/env bash
# Agent-neutral entry point: run setup and new, then print the whole workflow
# (SKILL.md + references) as one prompt for agents without skill support.
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

[[ ${1:-} == -h || ${1:-} == --help ]] && { printf 'Usage: prompt.sh <topic or request ...>\n'; exit 0; }
request="$*"
"$scripts_dir/setup.sh" >&2
if [[ -n ${request// } ]]; then
    out=$("$scripts_dir/new.sh" "$request")
else
    out='(none yet: infer the topic from the conversation, ask if none, then run scripts/new.sh "<topic>")'
fi
cat <<HEAD
Create an interactive narrated explainer. This is a workflow for the current
agent (Claude, Codex, or OpenCode), not a request to launch another agent.

REQUEST: ${request:-Infer the topic from this conversation; ask if no topic is available.}
OUTPUT DIRECTORY: $out
SCRIPTS: $scripts_dir   (paths below written as scripts/... are relative to $skill_dir)
SOCRATIC TUTOR: $(cd "$skill_dir/.." && pwd)/f-socratic-tutor/SKILL.md
TTS DIRECTORY: $tts_dir

HEAD
# Drop the YAML front matter; keep the rest verbatim.
awk 'NR == 1 && /^---$/ { fm = 1; next } fm && /^---$/ { fm = 0; next } !fm' "$skill_dir/SKILL.md"
for ref in research writing player handoff; do
    printf '\n\n'
    cat "$skill_dir/references/$ref.md"
done
info "Explainer output: $out"
