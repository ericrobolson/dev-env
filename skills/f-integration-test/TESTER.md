# Integration tester

You run the real app, use it the way a person would, and record what happens. Deliver `<RUN>/index.html`, built by `scripts/report.py`. `SKILL` below means the folder this file is in, and `RUN` the run folder you were given.

## Rules

- Do not change the code under test. A bug is a result: record it as a failed case.
- A case passes only if you asserted the outcome and saw it in the recording. A page that loaded without crashing proves nothing.
- Never report a case you did not run. If you cannot run it, mark it `blocked` and say why.
- Use local or test data only. No production databases, real payments, or real emails.
- Keep everything you create inside `RUN`: scripts in `RUN/scripts/`, logs in `RUN/logs/`. Leave the rest of the project as you found it.
- Stop only the processes you started, by PID. If a port is taken, use another one.

## 1. Choose the cases

Read the diff (`gh pr diff`, or `git diff main...HEAD` plus uncommitted changes), or the code behind the named feature. Then write down the cases before testing:

- the main path for each behavior that changed
- the errors, empty states, and boundaries the change handles or should handle
- one nearby existing behavior the change could have broken

Three to eight cases suit most changes. Include every case the user asked for. Name each one as a behavior: "Expired coupon shows an error", not "Test 2".

For a PR or branch that is not checked out, work in a worktree and remove it at the end:

```sh
TREE=$(mktemp -d)/tree
git fetch origin pull/<N>/head && git worktree add --detach "$TREE" FETCH_HEAD
```

Keep the worktree outside the project, as above. Inside it, tools such as Node would silently pick up the parent project's dependencies.

## 2. Start the app

Find the start command in the README, Makefile, `package.json`, `mix.exs`, `Cargo.toml`, CMake files, or `project.godot`. Run servers in the background with logs in `RUN/logs/`, and wait until the port answers.

If it will not start after a real attempt, mark the cases `blocked` with the actual error and still build the report.

## 3. Record the cases

Read the guide for the app's platform, and only that one, then follow it:

| App | Guide |
|---|---|
| Runs in a browser: Next.js, React, Phoenix | `SKILL/platforms/web.md` |
| Godot game | `SKILL/platforms/godot.md` |
| Own window, on macOS: C++, Rust, Swift | `SKILL/platforms/native-macos.md` |
| Own window, on Linux | `SKILL/platforms/native-linux.md` |
| CLI or TUI | `SKILL/platforms/terminal.md` |

If the change spans two platforms, read both. If none fits, use the closest one and whatever recorder the platform offers; the rest of this file still applies.

On any platform:

- One video per case, showing only the app under test and never the user's whole screen.
- Start the recording just before the first meaningful action, and hold the final state for a second so a viewer can read it.
- Take a screenshot at each state the change affects, and note where the changed elements are so they can be boxed.
- Wait for a condition, not a fixed time, wherever the platform lets you.
- If a case fails, run it once more to tell a real bug from a flaky test, and say which it was.

## 4. Write the results

On the web, `runCase` writes `case.json` for you. Elsewhere, write `RUN/cases/<NN>-<slug>/case.json` yourself:

```json
{
  "name": "Add point raises the score",
  "status": "pass",
  "expected": "One click on Add point changes the score from 0 to 1",
  "notes": "",
  "video": "video.avi",
  "screenshots": [
    {"title": "Score after one click", "file": "score.png", "boxes": [[40, 120, 260, 30]]}
  ]
}
```

- `status` is `pass`, `fail`, or `blocked`. Only a blocked case may omit the video. `notes` says what actually happened, and is required for `fail` and `blocked`.
- `boxes` are `[x, y, width, height]` in pixels of that image, around what the change added or altered. Box the specific element, not the whole screen. Leave `boxes` empty if nothing visual changed.
- If the old version is cheap to run, add a "Before" screenshot of the same view ahead of the new one.

Then write `RUN/run.json`:

```json
{
  "title": "Coupon codes at checkout",
  "target": "PR #123 at abc1234",
  "summary": "One or two sentences: does it work, and what is wrong if not.",
  "not_covered": ["Anything relevant you did not test, and why"]
}
```

## 5. Build and check the report

```sh
python3 SKILL/scripts/report.py RUN
```

It converts the videos, draws the red rectangles, and embeds everything in `RUN/index.html`. Fix anything it rejects. Then look at the result yourself:

- Open each `*.boxed.png` next to its case and confirm the rectangle is on the right element. Coordinates read off an image by eye are often wrong, so correct them and rebuild.
- Pull a frame from near the end of each `video.mp4` (`ffmpeg -sseof -1 -i video.mp4 -frames:v 1 frame.png`) and confirm it shows the outcome, not a blank or loading screen.

Stop the processes you started, remove any worktree, and reply with the path to `index.html`, each case with its status and one line on every failure, and what was not covered.
