#!/usr/bin/env bash
# Create (or reopen) an explainer output directory and print its path on stdout.
# Idempotent: the same request on the same UTC day reuses the same directory
# and never overwrites existing files. --fresh forces a new directory.
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

fresh=
if [[ ${1:-} == -h || ${1:-} == --help ]]; then
    printf 'Usage: new.sh [--fresh] <topic or request ...>\nCreates ./explainer/<YYYYMMDD>_<Name>/ in the current directory.\n'; exit 0
fi
[[ ${1:-} == --fresh ]] && { fresh=1; shift; }
ensure_tool jq jq jq
request="$*"
[[ -n ${request// } ]] || fail 'a topic or request is required'
name=$(printf '%s' "$request" | LC_ALL=C tr -cs '[:alnum:]' '_' | cut -c 1-64 | sed 's/^_*//;s/_*$//')
name=${name:-Explainer}
mkdir -p "$PWD/explainer"
out="$PWD/explainer/$(date -u '+%Y%m%d')_${name}"
if [[ -n $fresh && -e $out ]]; then
    out=$(mktemp -d "${out}_XXXXXX")
fi
if [[ -f $out/state.json ]]; then
    info "Reopening existing explainer (stage: $(jq -r .stage "$out/state.json"))"
else
    mkdir -p "$out"
fi
mkdir -p "$out/audio" "$out/visuals"
# Explainers are local artifacts: everything under explainer/ (decks, audio,
# quiz state with answer notes) stays out of git. Never stage or commit anything.
[[ -f $PWD/explainer/.gitignore ]] || printf '*\n' > "$PWD/explainer/.gitignore"
if [[ ! -f $out/state.json ]]; then
    jq -n --arg r "$request" --arg now "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" \
        '{version: 1, request: $r, stage: "new", created: $now, updated: $now,
          history: [{stage: "new", at: $now}]}' > "$out/state.json"
fi
printf '%s\n' "$out"
