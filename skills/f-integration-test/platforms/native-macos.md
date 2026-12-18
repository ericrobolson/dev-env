# Native window on macOS

For C++, Rust, Swift, and other apps that open their own window.

```sh
N=SKILL/scripts/native.sh
$N start <pid> RUN/cases/01-open-file/video.mov   # records only that window's area
$N shot  <pid> RUN/cases/01-open-file/opened.png  # that window only
$N click <pid> <x> <y>                            # in pixels of the shot
$N stop  RUN/cases/01-open-file/video.mov
```

- Use the PID of the app itself, not of `cargo run` or a launcher script.
- The recording covers a fixed area of the screen. Do not move or cover the window while recording, and never record the whole screen: it would capture the user's other work.
- For typing, bring the app to the front and use `osascript -e 'tell application "System Events" to keystroke "text"'`. Check that the app is in front first, or the keys go to whatever is.
- This takes over the mouse and needs Screen Recording and Accessibility permission for the terminal. If macOS refuses, mark the case `blocked` and name the missing permission.
- If the app has a test hook, command-line flag, or scripting interface that reaches the same state, prefer it to clicking by pixel.
