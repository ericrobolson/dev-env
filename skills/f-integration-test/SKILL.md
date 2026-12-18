---
name: f-integration-test
description: Spawn a subagent that runs the real app and integration-tests a PR, branch, feature, or behavior in Chromium or a native window, then produces one HTML page with a named video per case and screenshots with UI changes boxed in red. Use when the user says 'f-integration-test', 'integration test this', 'test this PR in the browser', or wants recorded proof that a feature works in a web app, Godot game, or native app.
---

# F Integration Test

You set up the run, hand the testing to one subagent, and report what it found. The result is a single self-contained `index.html`.

## 1. Pin down the target

Use what the user named: a PR number or URL, a branch, a feature, or a behavior. If they named nothing, test the current branch against the main branch, plus uncommitted changes. If there is no diff either, ask what to test.

Test the current checkout in place. For a PR or branch that is not checked out, have the subagent use a temporary git worktree so the user's checkout is never switched.

## 2. Create the run folder

From the root of the project under test:

```sh
RUN="$PWD/.tmp/integration-tests/$(date +%y%m%d-%H%M%S)_<PascalCaseName>"
mkdir -p "$RUN"
[ -e .tmp/.gitignore ] || echo '*' > .tmp/.gitignore
```

Everything the run produces stays in there: recordings, scripts, logs, and the report. The user can delete `.tmp/` at any time, so never put anything in it that they need to keep.

## 3. Spawn the subagent

Spawn one general-purpose subagent (it needs shell and file access) with this prompt, using absolute paths:

```
Integration-test <target> in <project root>.
First read <this skill's folder>/TESTER.md in full and follow it.
Run folder: <RUN>
What the user asked for: <their words, including any cases they listed>
What I already know: <how to start the app, test accounts, relevant files; or "nothing yet">
```

Pass on facts from this conversation, not your opinion that the feature works. If your tool cannot spawn subagents, follow TESTER.md yourself and say so.

## 4. Report back

When it finishes, check that `<RUN>/index.html` exists, then open it (`open` on macOS, `xdg-open` on Linux). Tell the user:

- failed and blocked cases first, one line each, then how many passed
- what was not covered
- the full path to `index.html`

If the subagent stopped without a report, say so and why. Do not fix failures unless the user asks.
