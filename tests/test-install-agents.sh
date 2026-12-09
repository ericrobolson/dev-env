#!/usr/bin/env bash
# Tests for bin/install-agents.sh: installs into a temp project and checks each
# tool's file format. Nothing touches the real home directory.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/bin/install-agents.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PASS=0
FAIL=0

check() {
    if "$@"; then PASS=$((PASS+1)); else printf 'FAIL: %s\n' "$*" >&2; FAIL=$((FAIL+1)); fi
}
has_line() { grep -qxF -- "$2" "$1"; }
lacks_line() { ! grep -qxF -- "$2" "$1"; }
toml_ok() { python3 -I -c 'import sys, tomllib; d = tomllib.load(open(sys.argv[1], "rb")); assert d["name"] and d["description"] and d["developer_instructions"].strip()' "$1"; }
toml_field() { python3 -I -c 'import sys, tomllib; print(tomllib.load(open(sys.argv[1], "rb"))[sys.argv[2]], end="")' "$1" "$2"; }

# With no argument it installs into the current directory.
mkdir -p "$TMP/cwd"
(cd "$TMP/cwd" && /bin/bash "$SCRIPT" >/dev/null)
check [ -n "$(ls "$TMP/cwd/.claude/agents")" ]

# Every real agent installs for all three tools with valid files.
/bin/bash "$SCRIPT" "$TMP/proj" >/dev/null
for src in "$ROOT"/agents/*.md; do
    name=$(basename "$src" .md)
    claude="$TMP/proj/.claude/agents/$name.md"
    opencode="$TMP/proj/.opencode/agents/$name.md"
    codex="$TMP/proj/.codex/agents/$name.toml"
    check has_line "$claude" "name: $name"
    check grep -q '^description: .' "$claude"
    check has_line "$opencode" 'mode: subagent'
    check lacks_line "$opencode" "name: $name"
    check toml_ok "$codex"
done

# Fixtures: a read-only agent with quotes and backslashes, and a writable one.
mkdir -p "$TMP/src"
cat > "$TMP/src/ro.md" <<'EOF'
---
description: Says "hi" with a \ backslash
readonly: true
source: https://example.com
---

Line one.
Line "two" with \n kept literally.
EOF
cat > "$TMP/src/rw.md" <<'EOF'
---
description: Can edit
---
Edit things.
EOF
AGENTS_DIR="$TMP/src" /bin/bash "$SCRIPT" "$TMP/fx" >/dev/null
check has_line "$TMP/fx/.claude/agents/ro.md" 'tools: Read, Grep, Glob'
check has_line "$TMP/fx/.opencode/agents/ro.md" '  edit: deny'
check has_line "$TMP/fx/.opencode/agents/ro.md" '  bash: deny'
check lacks_line "$TMP/fx/.claude/agents/ro.md" 'source: https://example.com'
check lacks_line "$TMP/fx/.claude/agents/rw.md" 'tools: Read, Grep, Glob'
check lacks_line "$TMP/fx/.opencode/agents/rw.md" 'permission:'
check toml_ok "$TMP/fx/.codex/agents/ro.toml"
check [ "$(toml_field "$TMP/fx/.codex/agents/ro.toml" description)" = 'Says "hi" with a \ backslash' ]
check [ "$(toml_field "$TMP/fx/.codex/agents/ro.toml" developer_instructions)" = $'Line one.\nLine "two" with \\n kept literally.' ]
check has_line "$TMP/fx/.claude/agents/ro.md" 'Line "two" with \n kept literally.'

# Bad sources make the install fail.
bad() {
    rm -rf "$TMP/bad" && mkdir -p "$TMP/bad"
    printf '%s' "$1" > "$TMP/bad/x.md"
    ! AGENTS_DIR="$TMP/bad" /bin/bash "$SCRIPT" "$TMP/badroot" 2>/dev/null
}
check bad $'no frontmatter\n'
check bad $'---\nreadonly: true\n---\nbody\n'
check bad $'---\ndescription: d\n---\n'
check bad $'---\ndescription: d\n---\nhas \'\'\' quotes\n'

printf '%d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
