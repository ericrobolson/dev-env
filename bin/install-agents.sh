#!/usr/bin/env bash
# Installs every agents/<name>.md as a project subagent for Claude Code, OpenCode,
# and Codex: <project>/.claude/agents, .opencode/agents, and .codex/agents.
#
# Source format: frontmatter, then the prompt as the body. The file name is the
# agent name. Frontmatter keys (one line each, unquoted):
#   description: when to use the agent (required)
#   readonly: true       blocks edits and shell where the tool allows it
#                        (Codex can't enforce this; the prompt must say so)
# Other keys, such as source:, are ignored.
#
# Usage: install-agents.sh [project]   project defaults to the current directory
# AGENTS_DIR overrides the source folder (used by tests).
set -euo pipefail
shopt -s nullglob

src_dir="${AGENTS_DIR:-$(cd "$(dirname "$0")/.." && pwd)/agents}"
root="${1:-$PWD}"
claude_dir="$root/.claude/agents"
opencode_dir="$root/.opencode/agents"
codex_dir="$root/.codex/agents"

field() { awk -v key="$1" 'NR == 1 { next } /^---$/ { exit } index($0, key ": ") == 1 { print substr($0, length(key) + 3); exit }' "$2"; }
body() { awk 'n >= 2 { print; next } /^---$/ { n++ }' "$1" | sed '/./,$!d'; }
fail() { printf '%s: %s\n' "$1" "$2" >&2; exit 1; }

files=("$src_dir"/*.md)
[[ ${#files[@]} -gt 0 ]] || { printf 'No agents found in %s\n' "$src_dir" >&2; exit 0; }
mkdir -p "$claude_dir" "$opencode_dir" "$codex_dir"

for file in "${files[@]}"; do
    name=$(basename "$file" .md)
    [[ $(head -n 1 "$file") == --- ]] || fail "$file" 'must start with --- frontmatter'
    description=$(field description "$file")
    [[ -n $description ]] || fail "$file" 'needs a description: line'
    prompt=$(body "$file")
    [[ -n $prompt ]] || fail "$file" 'has no prompt after the frontmatter'
    [[ $prompt != *"'''"* ]] || fail "$file" "prompt can't contain ''' (it breaks the Codex TOML)"

    claude_extra='' opencode_extra=''
    if [[ $(field readonly "$file") == true ]]; then
        claude_extra=$'tools: Read, Grep, Glob\n'
        opencode_extra=$'permission:\n  edit: deny\n  bash: deny\n'
    fi
    toml_description=${description//\\/\\\\}
    toml_description=${toml_description//\"/\\\"}

    printf -- '---\nname: %s\ndescription: %s\n%s---\n\n%s\n' \
        "$name" "$description" "$claude_extra" "$prompt" > "$claude_dir/$name.md"
    printf -- '---\ndescription: %s\nmode: subagent\n%s---\n\n%s\n' \
        "$description" "$opencode_extra" "$prompt" > "$opencode_dir/$name.md"
    printf "name = \"%s\"\ndescription = \"%s\"\ndeveloper_instructions = '''\n%s\n'''\n" \
        "$name" "$toml_description" "$prompt" > "$codex_dir/$name.toml"
    printf 'Installed agent %s\n' "$name"
done
printf 'Agents written to %s, %s, %s\n' "$claude_dir" "$opencode_dir" "$codex_dir"
