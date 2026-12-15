#!/usr/bin/env bash
# Fast, read-only deck.json check (no audio). Prints an estimate of duration.
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

[[ $# -eq 1 && $1 != -h && $1 != --help ]] || { printf 'Usage: validate-deck.sh <deck.json>\n'; exit 0; }
ensure_tool jq jq jq
deck=$1
[[ -f $deck ]] || fail "no such file: $deck"
jq -e . "$deck" >/dev/null 2>&1 || fail "not valid JSON: $deck"
errors=$(jq -r '
    def words: [scan("\\S+")] | length;
    [ (if (.title | type) != "string" or (.title | length) == 0 then "title must be a nonempty string" else empty end),
      (if (.slides | type) != "array" or (.slides | length) == 0 then "slides must be a nonempty list" else empty end),
      (if has("speed") and ((.speed | type) != "number" or .speed < 0.75 or .speed > 1.5) then "speed must be between 0.75 and 1.5" else empty end),
      (if has("voice") and (.voice | type) != "string" then "voice must be a string" else empty end),
      ((.slides // []) | if type == "array" then
          ([.[].id] | group_by(.) | map(select(length > 1) | "duplicate slide id: \(.[0])") | .[]),
          (.[] | (.id | tostring) as $id |
              (if (.id | type) != "string" or (.id | test("^[A-Za-z0-9_-]+$") | not) then "slide ids must be unique safe strings: \($id)" else empty end),
              (if (.title | type) != "string" or (.title | length) == 0 then "slide \($id): title required" else empty end),
              (if (.narration | type) != "string" or (.narration | test("\\S") | not) then "slide \($id): empty narration"
               elif (.narration | words) > 120 then "slide \($id): \(.narration | words) words exceeds 120; split it" else empty end),
              (if has("bullets") and ((.bullets | type) != "array" or any(.bullets[]; type != "string")) then "slide \($id): bullets must be strings" else empty end),
              (if has("sources") and ((.sources | type) != "array" or any(.sources[]; type != "string")) then "slide \($id): sources must be strings" else empty end))
       else empty end)
    ] | .[]' "$deck")
if [[ -n $errors ]]; then
    printf 'INVALID %s\n%s\n' "$deck" "$(printf '%s\n' "$errors" | sed 's/^/  - /')" >&2
    exit 1
fi
jq -r '
    ([.slides[].narration | [scan("\\S+")] | length] | add) as $w
    | ($w / (140 * (.speed // 1)) * 60 | floor) as $s
    | "OK \(.slides | length) slides, \($w) words, estimated \($s / 60 | floor)m\($s % 60)s at ~140 wpm"
      + (if $w < 420 then " (WARNING: short; target 450–550 words)"
         elif $w > 980 then " (WARNING: likely over 7 minutes)" else "" end)' "$deck"
dir=$(explainer_dir "$deck")
for f in "$dir"/visuals/*.html; do
    [[ -e $f ]] || continue
    id=$(basename "$f" .html)
    jq -e --arg id "$id" 'any(.slides[]; .id == $id)' "$deck" >/dev/null \
        || info "WARNING: visuals/$id.html matches no slide id"
done
