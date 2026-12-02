#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
# Run a copy so a real instructions file next to the script never leaks in.
cp "$ROOT/workflows/risk-analysis.sh" "$TMP/risk-analysis.sh"
RISK="$TMP/risk-analysis.sh"
PASS=0
FAIL=0

check() {
    if "$@"; then PASS=$((PASS+1)); else printf 'FAIL: %s\n' "$*" >&2; FAIL=$((FAIL+1)); fi
}
contains() { [[ "$1" == *"$2"* ]]; }
lacks() { [[ "$1" != *"$2"* ]]; }

# Help exits cleanly.
bash "$RISK" --help >/dev/null 2>&1 && code=0 || code=$?
check test "$code" -eq 0

# No source given, empty answer: usage error.
printf '\n' | bash "$RISK" >/dev/null 2>&1 && code=0 || code=$?
check test "$code" -eq 2

# Source from arguments.
out=$(bash "$RISK" review PR 123 2>/dev/null)
check contains "$out" 'Source: review PR 123'
check contains "$out" '| ID | Location | Comment | Description | Tier | Score |'
check contains "$out" 'Classify only.'
check lacks "$out" 'Repository instructions'

# Source from the prompt; the question goes to stderr, not the printed prompt.
out=$(printf 'docs/design.md\n' | bash "$RISK" 2>/dev/null)
check contains "$out" 'Source: docs/design.md'
check lacks "$out" 'What should be ranked'

# Instructions file next to the script is appended.
printf -- '- Migrations are always T3.\n' > "$TMP/.risk-analysis-instructions.md"
out=$(bash "$RISK" something 2>/dev/null)
check contains "$out" 'Repository instructions'
check contains "$out" 'Migrations are always T3.'

printf 'risk-analysis: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
