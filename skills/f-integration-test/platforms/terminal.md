# Terminal programs

For CLIs and TUIs. Record with [`vhs`](https://github.com/charmbracelet/vhs) (`brew install vhs`), one `.tape` file per case in `RUN/scripts/`:

```
Output /absolute/run/folder/cases/01-list-items/video.mp4
Set Width 1280
Set Height 720
Set FontSize 20
Type "./app list --json"
Enter
Sleep 2s
Screenshot /absolute/run/folder/cases/01-list-items/output.png
Sleep 1s
```

- The tape shows the behavior but asserts nothing. Run the same command in a shell as well, and check its output and exit code.
- For a TUI, send keys with `Down`, `Enter`, `Ctrl+C`, and leave a `Sleep` after each so the video can be followed.
