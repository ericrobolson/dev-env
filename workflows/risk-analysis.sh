#!/usr/bin/env bash
set -euo pipefail

# Print a prompt that has the agent split a source (PR comments, a design doc,
# a diff, a plan, a pasted list) into items and rank them by risk in a table.
# It only classifies: the agent changes nothing, so the table can be worked
# through by hand or fed into further orchestration.
# Extra instructions live in .risk-analysis-instructions.md next to this script.

usage() {
    cat >&2 <<'USAGE'
Usage: risk-analysis.sh [source...]

The source can be a PR number or URL, a file path, or free text. With no
arguments, it is read from a prompt.

Example: claude "$(risk-analysis.sh https://github.com/owner/repo/pull/123)"
USAGE
}

case "${1:-}" in
    -h|--help) usage; exit 0 ;;
esac

source_text="$*"
if [[ -z "${source_text//[[:space:]]/}" ]]; then
    printf 'What should be ranked (PR, file, or description)? ' >&2
    IFS= read -r source_text || true
fi
if [[ -z "${source_text//[[:space:]]/}" ]]; then
    usage
    exit 2
fi

cat <<PROMPT
Risk analysis

Source: $source_text

Classify only. Do not edit files, apply fixes, reply to or resolve comments,
push, or run anything with side effects. Read what you need to classify, then
stop after producing the table.

1. Extract items
Split the source into separate items to rank:
- PR comments: each comment thread is one item (fetch them with gh if needed,
  including review comments, not just the top-level conversation).
- Design docs: each decision, assumption, open question, or proposed change.
- Diffs or plans: each change or planned action.
- Free text or lists: each point.
Number items R1, R2, ... in source order. Keep IDs stable; do not renumber
after sorting.

2. Score each item
Score each category 0 (not involved), 1 (touches it), or 2 (changes it):
- Architecture: public interfaces, module boundaries, build or CI config.
- Security: auth, permissions, secrets, crypto, input validation, trust boundaries.
- Dependencies: adding, removing, or upgrading packages, lockfiles, toolchain.
- Data: schemas, migrations, persisted or serialized formats, PII, retention.
- Destructive: deletion, force pushes, history rewrites, dropping or overwriting
  data, deploys, publishing, or other external side effects.
Then score two modifiers:
- Reversibility: 0 trivially undone, 1 hard to undo, 2 cannot be undone.
- Blast radius: 0 local, 1 one module, 2 whole system, 3 users or
  external systems.
Score = the sum of all seven (0 to 15).

3. Assign a tier
- T3 Stop: Security, Dependencies, Data, or Destructive is 2.
- T2 Decide: Security, Dependencies, Data, or Destructive is 1; or Architecture
  is 2; or the item removes, skips, or loosens tests, or changes scope.
- T1 Notable: Architecture is 1, or a local logic change or refactor.
- T0 Routine: tests, docs, wording, formatting, nits, local fixes.
Raise the tier by one (maximum T3) when Reversibility is 2 or Blast radius is
3. When unsure between two tiers, pick the higher one. Updating or adding tests
is routine; weakening them to make something pass is not.

4. Output
Print one Markdown table, sorted by tier (highest first), then score (highest
first), then ID:

| ID | Location | Comment | Description | Tier | Score | Architecture | Security | Dependencies | Data | Destructive | Reversibility | Blast radius |
|----|----------|---------|-------------|------|-------|--------------|----------|--------------|------|-------------|---------------|--------------|

- Location: path/to/file.ext:42 (or a line range) where the item applies; for
  a design doc, the doc path and line or section heading; "-" if none. If the
  source is a GitHub PR, make it a Markdown link to that line in the PR diff,
  e.g. [path/to/file.ext:42](https://github.com/owner/repo/pull/123/files#diff-<sha256 of path>R42).
- Comment: a Markdown link to the GitHub comment or thread
  (e.g. [comment](https://github.com/owner/repo/pull/123#discussion_r123456)),
  or "-" if the item is not a comment.
- Description: one short sentence saying what the item asks for or changes.
- Tier: T0, T1, T2, or T3.

Under the table, for each T2 and T3 item only, add one line:
"R<n> (T<tier>): <why it got this tier>. Decision needed: <the question for me>."

Then give counts per tier on one line.

5. Save
Save the complete output as Markdown in .tmp/<timestamp>_<InferredName>_risk.md
(create .tmp if needed; use a sortable timestamp such as \$(date +%y%m%d-%H%M%S)
and infer a concise name from the source). Print the saved path last.
PROMPT

instructions_file="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/.risk-analysis-instructions.md"
if [[ -r "$instructions_file" ]]; then
    printf '\n=== Repository instructions (%s) ===\n' "$instructions_file"
    printf 'Follow these repository-specific instructions in addition to the steps above; where they conflict, these take precedence.\n\n'
    cat "$instructions_file"
    printf '\n'
fi
