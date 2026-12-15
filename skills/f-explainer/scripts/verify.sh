#!/usr/bin/env bash
# Automated checks before handoff. Read-only except for marking the stage
# "verified" when everything passes. Prints the manual browser checklist.
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

[[ $# -eq 1 && $1 != -h && $1 != --help ]] || { printf 'Usage: verify.sh <explainer-dir>\n'; exit 0; }
ensure_tool jq jq jq
dir=$(explainer_dir "$1")
failures=0 warnings=0
pass() { printf '  ok    %s\n' "$*"; }
bad()  { printf '  FAIL  %s\n' "$*"; failures=$((failures + 1)); }
warn() { printf '  warn  %s\n' "$*"; warnings=$((warnings + 1)); }
sha() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

printf 'Verifying %s\n' "$dir"
if "$scripts_dir/validate-deck.sh" "$dir/deck.json" >/dev/null 2>"$dir/.verify-err"; then pass 'deck.json is valid'
else bad "deck.json: $(tr '\n' ' ' < "$dir/.verify-err")"; fi
rm -f "$dir/.verify-err"

manifest=$dir/audio-manifest.json
if [[ ! -f $manifest ]]; then bad 'audio-manifest.json missing (run render.sh)'
else
    [[ $(jq -c '[.slides[].id]' "$dir/deck.json" 2>/dev/null) == "$(jq -c '[.slides[].id]' "$manifest")" ]] \
        && pass 'manifest slide order matches deck' || bad 'manifest slides differ from deck (rerun render.sh)'
    [[ $dir/deck.json -nt $manifest ]] && bad 'deck.json changed after the last render (rerun render.sh)'
    while IFS=$'\t' read -r file want; do
        if [[ ! -s $dir/$file ]]; then bad "missing or empty audio: $file"
        elif [[ $(sha "$dir/$file") != "$want" ]]; then bad "audio does not match manifest: $file (rerun render.sh)"
        fi
    done < <(jq -r '.slides[] | [.file, .audio_sha256] | @tsv' "$manifest")
    [[ $failures -eq 0 ]] && pass "all $(jq '.slides | length' "$manifest") audio files present and match manifest"
    total=$(jq '[.slides[].duration_seconds] | add | floor' "$manifest")
    if (( total < 180 || total > 420 )); then warn "duration ${total}s is outside 3–7 minutes"
    else pass "duration ${total}s"; fi
fi

page=$dir/index.html
if [[ ! -f $page ]]; then bad 'index.html missing (run build-player.sh)'
elif [[ -f $manifest ]]; then
    if cmp -s "$page" <("$scripts_dir/build-player.sh" --stdout "$dir" 2>/dev/null); then pass 'index.html is current with deck, audio and visuals'
    else bad 'index.html is stale or hand-edited (rerun build-player.sh; put custom visuals in visuals/<id>.html)'; fi
    if grep -nE '(src|href)[[:space:]]*=[[:space:]]*["'\'']?(https?:)?//|url\([[:space:]]*["'\'']?(https?:)?//|@import|fetch\(|XMLHttpRequest|type="module"' "$page" >/dev/null; then
        bad 'index.html references the network'
    else pass 'no network references in index.html'; fi
fi

[[ -s $dir/notes.md ]] && pass 'notes.md present' || bad 'notes.md missing or empty'

# Credentials / private data scan over everything that ships.
secret_re='AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|sk-[A-Za-z0-9_-]{20,}|xox[abpr]-[A-Za-z0-9-]{10,}|(password|passwd|secret|api[_-]?key|token)["'\'' ]*[:=][[:space:]]*["'\'']?[^[:space:]"'\'']{8,}'
hits=$(cd "$dir" && grep -nIEi "$secret_re" deck.json notes.md visuals/*.html 2>/dev/null || true)
[[ -z $hits ]] && pass 'no credential-like strings' || bad "possible secrets:"$'\n'"$(printf '%s\n' "$hits" | sed 's/^/        /')"

if ! git -C "$dir" rev-parse >/dev/null 2>&1 || git -C "$dir" check-ignore -q "$dir/deck.json"; then pass 'explainer is git-ignored (or not in a git repo)'
else bad 'explainer is not git-ignored; rerun new.sh with the same request to restore explainer/.gitignore'; fi

# Headless smoke test: page boots and renders slide 1 (no audio playback).
browser=$(command -v google-chrome || command -v chromium || command -v chromium-browser || true)
if [[ -z $browser && -x "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" ]]; then browser="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"; fi
if [[ -n $browser && -f $page ]]; then
    profile=$(mktemp -d)
    dom=$(timeout 60 "$browser" --headless=new --disable-gpu --no-first-run --user-data-dir="$profile" \
          --virtual-time-budget=3000 --dump-dom "file://$page" 2>/dev/null || true)
    rm -rf "$profile"
    expected="1 / $(jq '.slides | length' "$dir/deck.json")"
    if grep -q "id=\"counter\"[^>]*>$expected<" <<<"$dom"; then pass "headless browser rendered slide 1 ($expected)"
    else bad 'headless browser did not render the player (script error?) — open the page and check the console'; fi
else
    warn 'no Chrome/Chromium found: headless smoke test skipped'
fi

printf '\n%s failure(s), %s warning(s)\n' "$failures" "$warnings"
cat <<'CHECKLIST'

Manual browser checks (open the file:// page; report any you could not run):
  [ ] Start plays slide 1; nothing plays before Start
  [ ] Pause/resume; visual animations freeze with audio
  [ ] Prev/Next while paused stays paused; while playing keeps playing
  [ ] Rapid Next/Prev never overlaps speech
  [ ] Slides advance on audio end; last slide shows Replay
  [ ] Space / ← / → work; Space on a focused button only clicks it
  [ ] Rename one audio/*.mp3 → visible error with Retry + transcript; restore it
  [ ] Transcript and Sources panels; reduced-motion shows all content
  [ ] Desktop and narrow (~380px) layouts; visible focus rings
CHECKLIST
(( failures == 0 )) || exit 1
[[ -f $dir/state.json ]] && set_stage "$dir" verified
exit 0
