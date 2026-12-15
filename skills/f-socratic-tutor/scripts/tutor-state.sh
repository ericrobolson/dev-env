#!/usr/bin/env bash
# Persistent skill-map state for f-socratic-tutor. Every command is idempotent
# or an explicit, recorded update; writes are atomic. Requires jq.
set -euo pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib.sh
source "$here/lib.sh"

usage() {
    cat <<'HELP'
Usage: tutor-state.sh <command> [args]

  deps                                   check/install required tools (jq)
  init <state.json> <topic> <subskill>... create state; existing state is kept
  from-explainer <explainer-dir> [state]  seed subskills from deck.json slides
                                         (default state: <dir>/tutor-state.json)
  add <state> <name> [slide-id]          add a subskill (no-op if name exists)
  level <state> <subskill> <0-5> <evidence>   record a level change
  check <state> <subskill> pass|partial|miss <note>   record one check
  focus <state> <subskill>               set the current focus
  target <state> <4|5>                   set the mastery target
  note <state> <text>                    record a misconception or coverage note
  map <state>                            render the ASCII skill map
  status <state>                         map + whether final assessment is due
  rewatch <state> <subskill>             explainer only: where to rewatch
  save <state>                           print a compact resumable block
  resume <state>                         restore from a saved block on stdin

<subskill> is an id (s1), a 1-based index, or an exact name.
HELP
}

now() { date -u '+%Y-%m-%dT%H:%M:%SZ'; }

need_state() { [[ -f $1 ]] || fail "no state file: $1 (run init or from-explainer first)"; }

# write_state <state> <jq filter> [jq args...]: atomic update of the state file.
write_state() {
    local state=$1 filter=$2; shift 2
    local tmp="$state.part"
    jq --arg now "$(now)" "$@" "$filter | .updated = \$now" "$state" > "$tmp"
    mv "$tmp" "$state"
}

# Resolve a subskill reference to its id, or fail.
resolve() {
    local id
    id=$(jq -r --arg ref "$2" '
        .subskills as $s
        | ([$s[] | select(.id == $ref or .name == $ref)] +
           (if ($ref | test("^[0-9]+$")) then [$s[($ref | tonumber) - 1] // empty] else [] end))
        | first | .id // empty' "$1")
    [[ -n $id ]] || fail "unknown subskill: $2 (see: tutor-state.sh map $1)"
    printf '%s' "$id"
}

render_map() {
    jq -r '
        def bar($n; $w): ([range(0; $n)] | map("█") | join("")) + ([range($n; $w)] | map("░") | join(""));
        def pad($w): if length >= $w then .[0:$w-1] + "…" else . + (" " * ($w - length)) end;
        (.subskills | length) as $n
        | (if $n == 0 then 0 else ([.subskills[].level] | add) * 100 / ($n * 5) | floor end) as $pct
        | .focus as $focus
        | "Topic: \(.topic | pad(38)) overall: \(bar($pct / 10 | floor; 10)) \($pct)%",
          ("-" * 72),
          (.subskills[] |
            "\(.id | pad(4))\(.name | pad(30)) [\(bar(.level * 2; 10))]  \(.level)/5"
            + (if .id == $focus then "  <- current focus"
               elif .level == 5 then "  ** can teach"
               elif .level == 4 then "  * independent" else "" end)
            + (if .slide then "  (slide \(.slide))" else "" end)),
          ("-" * 72),
          "target: \(.target)/5   levels 0 unaware · 1 heard of it · 2 can follow · 3 with help · 4 independent · 5 can teach"
    ' "$1"
}

cmd=${1:-}
[[ $# -gt 0 ]] && shift
case $cmd in
    -h|--help|help|'') usage; exit 0 ;;
esac
ensure_tool jq jq jq
case $cmd in
deps)
    printf 'jq: %s\n' "$(command -v jq)" ;;
init)
    [[ $# -ge 2 ]] || fail 'usage: init <state.json> <topic> <subskill>...'
    state=$1 topic=$2; shift 2
    if [[ -f $state ]]; then
        printf 'State exists, keeping it: %s\n' "$state" >&2
    else
        mkdir -p "$(dirname -- "$state")"
        jq -n --arg topic "$topic" --arg now "$(now)" '
            {version: 1, topic: $topic, target: 4, created: $now, updated: $now,
             focus: null, subskills: [$ARGS.positional | to_entries[]
               | {id: "s\(.key + 1)", name: .value, level: 0, checks: []}],
             notes: [], history: []}' --args "$@" > "$state.part"
        mv "$state.part" "$state"
    fi
    render_map "$state" ;;
from-explainer)
    [[ $# -ge 1 && -d $1 ]] || fail 'usage: from-explainer <explainer-dir> [state.json]'
    dir=$(cd "$1" && pwd)
    state=${2:-$dir/tutor-state.json}
    [[ -f $dir/deck.json ]] || fail "no deck.json in $dir"
    if [[ -f $state ]]; then
        printf 'State exists, keeping it: %s\n' "$state" >&2
    else
        manifest=$dir/audio-manifest.json
        [[ -f $manifest ]] || manifest=/dev/null
        # Slide start times are cumulative measured durations, when available.
        jq -n --slurpfile deck "$dir/deck.json" --rawfile manifest "$manifest" \
              --arg dir "$dir" --arg now "$(now)" '
            ($deck[0]) as $d
            | (($manifest | if . == "" then {} else fromjson end).slides // []) as $audio
            | ($audio | map({key: .id, value: .duration_seconds}) | from_entries) as $dur
            | {version: 1, topic: $d.title, target: 4, created: $now, updated: $now,
               focus: null,
               source: {kind: "explainer", dir: $dir, index: ($dir + "/index.html")},
               subskills: [foreach $d.slides[] as $s ({i: 0, t: 0};
                   {i: (.i + 1), t: (.t + ($dur[$s.id] // 0)), start: .t, s: $s};
                   {id: "s\(.i)", name: (.s.title // .s.id), level: 0, checks: [],
                    slide: .s.id,
                    start_seconds: (if ($dur | length) > 0 then .start else null end)})],
               notes: [], history: []}' > "$state.part"
        mv "$state.part" "$state"
    fi
    printf 'State: %s\n' "$state"
    render_map "$state" ;;
add)
    [[ $# -ge 2 ]] || fail 'usage: add <state> <name> [slide-id]'
    need_state "$1"
    write_state "$1" '
        if any(.subskills[]; .name == $name) then .
        else .subskills += [{id: "s\((.subskills | map(.id[1:] | tonumber) | max // 0) + 1)",
                             name: $name, level: 0, checks: []}
                            + (if $slide == "" then {} else {slide: $slide} end)] end' \
        --arg name "$2" --arg slide "${3:-}"
    render_map "$1" ;;
level)
    [[ $# -eq 4 && $3 =~ ^[0-5]$ && -n ${4// } ]] || fail 'usage: level <state> <subskill> <0-5> <evidence (required)>'
    need_state "$1"
    id=$(resolve "$1" "$2")
    write_state "$1" '
        (.subskills[] | select(.id == $id) | .level) as $from
        | (.subskills[] | select(.id == $id) | .level) = ($to | tonumber)
        | if $from == ($to | tonumber) then .
          else .history += [{at: $now, subskill: $id, from: $from, to: ($to | tonumber), evidence: $ev}] end' \
        --arg id "$id" --arg to "$3" --arg ev "$4"
    render_map "$1" ;;
check)
    [[ $# -eq 4 && $3 =~ ^(pass|partial|miss)$ ]] || fail 'usage: check <state> <subskill> pass|partial|miss <note>'
    need_state "$1"
    id=$(resolve "$1" "$2")
    write_state "$1" '(.subskills[] | select(.id == $id) | .checks) += [{at: $now, result: $r, note: $n}]' \
        --arg id "$id" --arg r "$3" --arg n "$4"
    jq -r --arg id "$id" '.subskills[] | select(.id == $id)
        | "\(.id) \(.name): \(.checks | map(.result) | join(", "))"' "$1" ;;
focus)
    [[ $# -eq 2 ]] || fail 'usage: focus <state> <subskill>'
    need_state "$1"
    id=$(resolve "$1" "$2")
    write_state "$1" '.focus = $id' --arg id "$id"
    render_map "$1" ;;
target)
    [[ $# -eq 2 && $2 =~ ^[45]$ ]] || fail 'usage: target <state> <4|5>'
    need_state "$1"
    write_state "$1" '.target = ($t | tonumber)' --arg t "$2"
    render_map "$1" ;;
note)
    [[ $# -eq 2 ]] || fail 'usage: note <state> <text>'
    need_state "$1"
    write_state "$1" 'if any(.notes[]; .text == $t) then . else .notes += [{at: $now, text: $t}] end' --arg t "$2" ;;
map)
    [[ $# -eq 1 ]] || fail 'usage: map <state>'
    need_state "$1"
    render_map "$1" ;;
status)
    [[ $# -eq 1 ]] || fail 'usage: status <state>'
    need_state "$1"
    render_map "$1"
    jq -r '
        .target as $target
        | [.subskills[] | select(.level < $target)] as $todo
        | if ($todo | length) == 0 then "READY: every subskill is at target; run the final mixed assessment."
          else "IN PROGRESS: below target: " + ($todo | map("\(.id) \(.name) (\(.level))") | join("; ")) end,
          (if (.notes | length) > 0 then "notes:", (.notes[] | "  - \(.text)") else empty end)
    ' "$1" ;;
rewatch)
    [[ $# -eq 2 ]] || fail 'usage: rewatch <state> <subskill>'
    need_state "$1"
    id=$(resolve "$1" "$2")
    jq -r --arg id "$id" '
        def clock: (. // 0 | floor) as $s | "\($s / 60 | floor):\($s % 60 | tostring | if length < 2 then "0" + . else . end)";
        .source as $src | .subskills[] | select(.id == $id)
        | if ($src.kind // "") != "explainer" or (.slide | not) then "No explainer slide is linked to \(.name)."
          else "Rewatch slide \(.slide) “\(.name)”" + (if .start_seconds then " (starts at \(.start_seconds | clock))" else "" end)
               + " in file://\($src.index)" end' "$1" ;;
save)
    [[ $# -eq 1 ]] || fail 'usage: save <state>'
    need_state "$1"
    printf -- '--- socratic-tutor state (paste after "resume from:") ---\n'
    jq -c 'del(.history) | .subskills |= map(.checks |= (.[-3:]))' "$1"
    printf -- '--- end state ---\n' ;;
resume)
    [[ $# -eq 1 ]] || fail 'usage: resume <state>  (saved block on stdin)'
    block=$(grep -v '^--- ' | tr -d '\n')
    printf '%s' "$block" | jq -e 'type == "object" and (.topic | type == "string") and (.subskills | type == "array")
        and all(.subskills[]; (.level | type == "number") and .level >= 0 and .level <= 5)' >/dev/null \
        || fail 'stdin is not a saved state block'
    [[ -f $1 ]] && cp "$1" "$1.bak"
    mkdir -p "$(dirname -- "$1")"
    printf '%s' "$block" | jq '.history //= [] | .notes //= []' > "$1.part"
    mv "$1.part" "$1"
    render_map "$1" ;;
*)
    usage >&2; fail "unknown command: $cmd" ;;
esac
