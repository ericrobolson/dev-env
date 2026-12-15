#!/usr/bin/env bash
# Build <dir>/index.html from assets/player.html + deck.json + audio-manifest.json
# + optional visuals/<slide-id>.html fragments. Deterministic and idempotent.
# --stdout writes the page to stdout instead (verify.sh uses this).
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

to_stdout=
[[ ${1:-} == --stdout ]] && { to_stdout=1; shift; }
[[ $# -eq 1 && $1 != -h && $1 != --help ]] || { printf 'Usage: build-player.sh [--stdout] <explainer-dir>\n'; exit 0; }
ensure_tool jq jq jq
dir=$(explainer_dir "$1")
deck=$dir/deck.json manifest=$dir/audio-manifest.json template=$skill_dir/assets/player.html
[[ -f $deck ]] || fail "no deck.json in $dir"
[[ -f $manifest ]] || fail "no audio-manifest.json in $dir (run render.sh first)"
"$scripts_dir/validate-deck.sh" "$deck" >/dev/null
[[ $(jq -c '[.slides[].id]' "$deck") == "$(jq -c '[.slides[].id]' "$manifest")" ]] \
    || fail "audio-manifest.json slides do not match deck.json; rerun render.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# '<' only occurs inside JSON strings, so < keeps the JSON valid and
# makes </script> impossible inside the inline data blocks.
jq -c . "$deck" | sed 's/</\\u003c/g' > "$work/deck"
jq -c . "$manifest" | sed 's/</\\u003c/g' > "$work/manifest"
: > "$work/visuals"
for id in $(jq -r '.slides[].id' "$deck"); do
    f=$dir/visuals/$id.html
    [[ -f $f ]] || continue
    # Visuals are inert markup: HTML/SVG/CSS only, no scripts, handlers or network.
    if bad=$(grep -niE '<script|<iframe|<object|<embed|</template|javascript:|[[:space:]]on[a-z]+[[:space:]]*=|(src|href)[[:space:]]*=[[:space:]]*["'\'']?(https?:)?//|url\([[:space:]]*["'\'']?(https?:)?//|@import' "$f"); then
        fail "visuals/$id.html contains disallowed markup:"$'\n'"$bad"
    fi
    { printf '<template id="visual-%s">\n' "$id"; cat "$f"; printf '\n</template>\n'; } >> "$work/visuals"
done
awk -v d="$work/deck" -v m="$work/manifest" -v v="$work/visuals" '
    function emit(file,   line) { while ((getline line < file) > 0) print line; close(file) }
    $0 == "@@DECK@@" { emit(d); next }
    $0 == "@@MANIFEST@@" { emit(m); next }
    $0 == "@@VISUALS@@" { emit(v); next }
    { print }' "$template" > "$work/index.html"
if [[ -n $to_stdout ]]; then cat "$work/index.html"; exit 0; fi
cp "$work/index.html" "$dir/index.html.part"
mv "$dir/index.html.part" "$dir/index.html"
[[ -f $dir/state.json ]] && set_stage "$dir" player
printf 'Built file://%s/index.html\n' "$dir"
