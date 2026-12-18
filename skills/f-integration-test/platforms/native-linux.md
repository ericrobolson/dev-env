# Native window on Linux

Run the app on its own display so nothing else is captured. Needs `xvfb`, `xdotool`, and `ffmpeg`.

```sh
Xvfb :99 -screen 0 1280x720x24 &
DISPLAY=:99 ./app &
ffmpeg -f x11grab -video_size 1280x720 -i :99 RUN/cases/01-open-file/video.mp4 &   # stop it with SIGINT
DISPLAY=:99 xdotool mousemove 200 120 click 1
DISPLAY=:99 xdotool type 'text'
ffmpeg -f x11grab -video_size 1280x720 -i :99 -frames:v 1 RUN/cases/01-open-file/opened.png
```

- Coordinates are the same in `xdotool`, the screenshots, and `boxes`.
- If the app has a test hook, command-line flag, or scripting interface that reaches the same state, prefer it to clicking by pixel.
- An app that needs a GPU may have to run with software rendering (`LIBGL_ALWAYS_SOFTWARE=1`).
