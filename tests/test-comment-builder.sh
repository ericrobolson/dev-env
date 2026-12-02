#!/usr/bin/env bash
# End-to-end check of comment-builder with a fake gh: nothing reaches GitHub.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP=$(mktemp -d)
CB="$ROOT/workflows/comment-builder.sh"
export XDG_STATE_HOME="$TMP/state" COMMENT_BUILDER_NO_BROWSER=1 \
       COMMENT_BUILDER_TERMINAL=background COMMENT_BUILDER_GH="$TMP/gh" \
       GH_LOG="$TMP/gh.log"
cleanup() { bash "$CB" --stop >/dev/null 2>&1 || true; rm -rf "$TMP"; }
trap cleanup EXIT
PASS=0
FAIL=0
check() {
    if "$@"; then PASS=$((PASS+1)); else printf 'FAIL: %s\n' "$*" >&2; FAIL=$((FAIL+1)); fi
}
contains() { [[ "$1" == *"$2"* ]]; }

# Fake gh: logs each call and its stdin, answers like the GitHub API.
cat >"$TMP/gh" <<'EOF'
#!/usr/bin/env bash
input=$(cat 2>/dev/null || true)
printf '%s | %s\n' "$*" "$input" >>"$GH_LOG"
case "$*" in
    "pr view"*) echo '{"number":7,"url":"https://github.com/acme/app/pull/7","headRefOid":"abc","title":"Fix auth"}' ;;
    "api repos/acme/app/pulls/comments/99") echo '{"user":{"login":"bob"},"body":"why?","html_url":"https://x/r99","path":"a.py","line":3,"diff_hunk":"@@ -1,2 +1,3 @@\n import os\n+import re\n def f():"}' ;;
    "api --paginate repos/acme/app/pulls/7/files"*)
        echo '[{"filename":"src/a.ts","patch":"@@ -40,3 +40,4 @@ fn\n a\n b\n+c\n d"}]'
        echo '[{"filename":"src/b.ts","patch":"@@ -1,3 +1,2 @@\n-x\n y\n z"},{"filename":"img.png"}]' ;;
    *"/reviews/555/comments"*) echo '[{"path":"src/a.ts","body":"Inline one","html_url":"https://x/c1"}]' ;;
    *"/reviews "*) echo '{"id":555,"html_url":"https://x/review"}' ;;
    *"/issues/7/comments "*)
        if [[ "$input" == *'"body": "Reject this"'* ]]; then
            echo 'Fake GitHub rejection' >&2
            exit 1
        fi
        echo '{"html_url":"https://x/general"}' ;;
    *) echo '{"html_url":"https://x/other"}' ;;
esac
EOF
chmod +x "$TMP/gh"

cat >"$TMP/c.json" <<'EOF'
[{"type":"general","body":"Looks good `overall`, \"quoted\""},
 {"type":"inline","path":"src/a.ts","line":42,"body":"Inline one"},
 {"type":"inline","path":"src/b.ts","start_line":1,"line":3,"side":"LEFT","body":"Inline two"},
 {"type":"reply","in_reply_to":99,"body":"Because."}]
EOF

# Usage and validation errors.
bash "$CB" >/dev/null 2>&1 && code=0 || code=$?
check test "$code" -eq 2
printf '[{"type":"inline","path":"x","body":"no line"}]' >"$TMP/bad.json"
err=$(bash "$CB" 7 "$TMP/bad.json" 2>&1) && code=0 || code=$?
check test "$code" -ne 0
check contains "$err" 'inline needs a positive integer line'

# Launch: returns promptly with a URL, one server running.
out=$(bash "$CB" 7 "$TMP/c.json")
check contains "$out" 'http://127.0.0.1:'
session="$XDG_STATE_HOME/comment-builder/acme__app__7"
check test -s "$session/server.json"
port=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["port"])' "$session/server.json")
token=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["token"])' "$session/server.json")
api() { curl -s -H "X-Token: $token" -H 'Content-Type: application/json' ${2:+-d "$2"} "http://127.0.0.1:$port$1"; }

state=$(api /api/state)
check contains "$state" '"author": "bob"'
# Snippets: inline target in the diff (hit on new line 42), LEFT range,
# reply hunk ending at the commented line; out-of-diff lines are flagged.
snip() { python3 -c 'import json,sys;s=json.load(sys.stdin);print(json.dumps(s["items"][int(sys.argv[1])]["snippet"] if int(sys.argv[1])<3 else s["items"][3]["context"]["snippet"]))' "$1" <<<"$state"; }
check contains "$(snip 1)" '"new": 42, "kind": "+", "text": "c", "hit": true'
check contains "$(snip 2)" '"old": 3, "new": 2, "kind": " ", "text": "z", "hit": true'
check contains "$(snip 3)" '"new": 3, "kind": " ", "text": "def f():", "hit": true'
printf '[{"type":"inline","path":"src/b.ts","line":1,"side":"LEFT","body":"left ok"},{"type":"inline","path":"nope.ts","line":1,"body":"x"}]' >"$TMP/left.json"
check contains "$state" "files#diff-$(printf 'src/b.ts' | sha256sum | cut -c1-64)L1-L3"
check contains "$(curl -s "http://127.0.0.1:$port/api/state")" 'bad token'

# Rerun reuses the server and skips duplicates; new drafts are added.
printf '[{"type":"general","body":"Second thought"}]' >"$TMP/more.json"
out=$(bash "$CB" 7 "$TMP/more.json" 2>&1)
check contains "$out" 'already running'
out=$(bash "$CB" 7 "$TMP/c.json" 2>&1)
check contains "$out" 'added 0 comment'
check test "$(pgrep -fc "comment_builder.py serve $session")" -eq 1
bash "$CB" 7 "$TMP/left.json" >/dev/null 2>&1
state=$(api /api/state)
check contains "$state" '"old": 1, "new": null, "kind": "-", "text": "x", "hit": true'
check contains "$state" 'nope.ts is not changed in this PR'

# Edit then post the general comment; body goes through stdin JSON intact.
api /api/edit '{"id":1,"body":"Edited `body`, \"quoted\""}' >/dev/null
state=$(api /api/post '{"id":1}')
check contains "$state" '"posted_url": "https://x/general"'
check grep -qF 'issues/7/comments --input - | {"body": "Edited `body`, \"quoted\""}' "$GH_LOG"
check contains "$(api /api/post '{"id":1}')" 'is posted, not a draft'

# Reply and the inline review.
api /api/post '{"id":4}' >/dev/null
check grep -qF 'pulls/7/comments/99/replies' "$GH_LOG"
check contains "$(api /api/post-review '{}')" 'comment(s) [7] are not on lines in the diff'
api /api/edit '{"id":7,"skip":true}' >/dev/null
state=$(api /api/post-review '{"body":"Summary"}')
check grep -qF '"commit_id": "abc"' "$GH_LOG"
check grep -qF '"start_line": 1, "start_side": "LEFT"' "$GH_LOG"
check contains "$state" '"posted_url": "https://x/c1"'
check contains "$state" '"posted_url": "https://x/review"'

# Submit selected drafts across comment types, grouping inline drafts by commit.
cat >"$TMP/batch.json" <<'EOF'
[
 {"type":"general","body":"Batch general"},
 {"type":"inline","path":"src/a.ts","line":42,"body":"Batch inline A"},
 {"type":"inline","path":"src/a.ts","line":43,"body":"Batch inline B"},
 {"type":"inline","path":"src/a.ts","line":42,"commit_id":"older","body":"Older inline"},
 {"type":"reply","in_reply_to":99,"body":"Batch reply"},
 {"type":"general","body":"Reject this"},
 {"type":"inline","path":"nope.ts","line":1,"body":"Invalid batch inline"},
 {"type":"general","body":"Leave unchecked"}
]
EOF
bash "$CB" 7 "$TMP/batch.json" >/dev/null 2>&1
state=$(api /api/submit '{"ids":[8,9,10,11,12,13,14,8]}')
status_of() {
    python3 -c 'import json,sys; print(next(i["status"] for i in json.load(sys.stdin)["items"] if i["id"] == int(sys.argv[1])))' "$1" <<<"$state"
}
for id in 8 9 10 11 12; do check test "$(status_of "$id")" = posted; done
for id in 5 13 14 15; do check test "$(status_of "$id")" = draft; done
check test "$(status_of 7)" = skipped
check contains "$state" 'Fake GitHub rejection'
check contains "$state" 'This comment is not on a line in the diff.'
check test "$(grep -c 'issues/7/comments.*Batch general' "$GH_LOG")" -eq 1
check grep -q 'pulls/7/reviews .*Batch inline A.*Batch inline B' "$GH_LOG"
check grep -q 'pulls/7/reviews .*"commit_id": "older".*Older inline' "$GH_LOG"
check grep -q 'pulls/7/comments/99/replies .*Batch reply' "$GH_LOG"
check contains "$(api /api/submit '{"ids":[8,15]}')" 'is posted, not a draft'
state=$(api /api/state)
check test "$(status_of 15)" = draft
api /api/edit '{"id":13,"body":"Retry succeeds"}' >/dev/null
state=$(api /api/submit '{"ids":[13]}')
check test "$(status_of 13)" = posted

# Done stops the server and clears server.json; state persists.
api /api/shutdown '{}' >/dev/null
for _ in $(seq 1 50); do [[ -e "$session/server.json" ]] || break; sleep 0.1; done
check test ! -e "$session/server.json"
check contains "$(bash "$CB" --status)" 'stopped'
check contains "$(bash "$CB" --status)" '3 draft, 11 posted, 1 skipped'

printf 'comment-builder: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
