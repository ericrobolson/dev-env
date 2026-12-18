#!/usr/bin/env python3
"""Build one self-contained index.html from a run folder. See TESTER.md for the format.

Usage: report.py <run folder>      Needs ffmpeg and ffprobe, no Python packages.
"""
import base64
import html
import json
import subprocess
import sys
from pathlib import Path

STATUSES = ('pass', 'fail', 'blocked')
PADDING = 4  # keeps the rectangle off the element's own edge

CSS = """
:root { color-scheme: light dark; --line: light-dark(#ddd, #3a3a3a); --dim: light-dark(#5c5c5c, #a8a8a8);
  --pass: light-dark(#18743a, #6cc98a); --fail: light-dark(#b3201b, #ff8a80); --blocked: light-dark(#8a5a00, #e5b454); }
body { font: 16px/1.5 system-ui, sans-serif; max-width: 1000px; margin: 0 auto; padding: 32px 20px 80px;
  background: light-dark(#fff, #161616); color: light-dark(#1a1a1a, #ececec); }
h1 { margin: 0; font-size: 28px; line-height: 1.2; } h2 { margin: 0 0 4px; font-size: 20px; }
p { margin: 8px 0; max-width: 75ch; } .dim, figcaption { color: var(--dim); }
a { color: inherit; } ol { padding-left: 24px; } li { margin: 4px 0; }
.status { font-weight: 600; } .pass { color: var(--pass); } .fail { color: var(--fail); } .blocked { color: var(--blocked); }
section { border-top: 1px solid var(--line); margin-top: 40px; padding-top: 24px; scroll-margin-top: 0; }
video, img { display: block; max-width: 100%; max-height: 80vh; border: 1px solid var(--line); box-sizing: border-box; }
video { margin-top: 16px; } figure { margin: 24px 0 0; } figcaption { margin-bottom: 6px; }
pre { white-space: pre-wrap; overflow-wrap: anywhere; font-size: 13px; border: 1px solid var(--line); padding: 12px; }
"""


class Problem(Exception):
    pass


def tool(*args):
    result = subprocess.run([str(a) for a in args], capture_output=True, text=True)
    if result.returncode:
        raise Problem(f'{args[0]} failed: {result.stderr.strip()[-800:]}')
    return result.stdout


def data_uri(path, mime):
    return f'data:{mime};base64,{base64.b64encode(path.read_bytes()).decode()}'


def source(folder, name):
    path = folder / name
    if not path.is_file() or not path.stat().st_size:
        raise Problem(f'{path} is missing or empty')
    return path


def convert_video(path):
    """H.264 plays in every browser; WebM, AVI, and MOV do not."""
    out = path.with_name('video.mp4')
    staged = path.with_name('video.tmp.mp4')
    if path != out:
        tool('ffmpeg', '-v', 'error', '-y', '-i', path, '-an', '-vf',
             "scale='min(1280,iw)':-2,scale=trunc(iw/2)*2:trunc(ih/2)*2", '-c:v', 'libx264', '-crf', '26',
             '-pix_fmt', 'yuv420p', '-movflags', '+faststart', staged)
        staged.replace(out)
    if float(tool('ffprobe', '-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', out)) < 0.5:
        raise Problem(f'{path} is shorter than half a second, so it shows nothing')
    return out


def draw_boxes(path, boxes):
    if not boxes:
        return path
    size = tool('ffprobe', '-v', 'error', '-show_entries', 'stream=width,height', '-of', 'csv=p=0:s=x', path)
    width, height = map(int, size.strip().split('x')[:2])
    line = max(3, round(width / 400))
    filters = []
    for box in boxes:
        x, y, w, h = map(round, box)
        if w <= 0 or h <= 0 or x >= width or y >= height or x + w <= 0 or y + h <= 0:
            raise Problem(f'{path}: box {box} is outside the {width}x{height} image')
        left, top = max(0, x - PADDING - line), max(0, y - PADDING - line)
        right, bottom = min(width, x + w + PADDING + line), min(height, y + h + PADDING + line)
        filters.append(f'drawbox=x={left}:y={top}:w={right - left}:h={bottom - top}:color=red:t={line}')
    out = path.with_name(path.stem + '.boxed.png')
    tool('ffmpeg', '-v', 'error', '-y', '-i', path, '-vf', ','.join(['format=rgb24', *filters]), '-frames:v', '1', out)
    return out


def render_case(number, folder, case):
    e = html.escape
    status = case['status']
    parts = [f'<section id="case-{number}"><h2>{number}. {e(case["name"])}</h2>',
             f'<div class="status {status}">{status.capitalize()}</div>']
    if case.get('expected'):
        parts.append(f'<p><span class="dim">Expected:</span> {e(case["expected"])}</p>')
    if case.get('notes'):
        tag = 'pre' if '\n' in case['notes'] else 'p'
        parts.append(f'<{tag}>{e(case["notes"])}</{tag}>')
    if case.get('video'):
        video = convert_video(source(folder, case['video']))
        parts.append(f'<video controls muted playsinline preload="metadata" aria-label="{e(case["name"])}" '
                     f'src="{data_uri(video, "video/mp4")}"></video>')
    for shot in case.get('screenshots', []):
        image = draw_boxes(source(folder, shot['file']), shot.get('boxes'))
        parts.append(f'<figure><figcaption>{e(shot["title"])}</figcaption>'
                     f'<img alt="{e(shot["title"])}" src="{data_uri(image, "image/png")}"></figure>')
    if case.get('errors'):
        parts.append(f'<details><summary>Browser errors ({len(case["errors"])})</summary>'
                     f'<pre>{e(chr(10).join(case["errors"]))}</pre></details>')
    return ''.join(parts) + '</section>'


def load(path):
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError) as error:
        raise Problem(f'{path}: {error}')


def check(folder, case):
    where = folder / 'case.json'
    if not case.get('name') or case.get('status') not in STATUSES:
        raise Problem(f'{where}: needs a name and a status of {", ".join(STATUSES)}')
    if case['status'] != 'blocked' and not case.get('video'):
        raise Problem(f'{where}: only a blocked case may omit the video')
    if case['status'] != 'pass' and not case.get('notes'):
        raise Problem(f'{where}: notes must say what happened')


def build(run):
    info = load(run / 'run.json')
    for key in ('title', 'target', 'summary'):
        if not info.get(key):
            raise Problem(f'run.json needs "{key}"')
    folders = sorted(p for p in (run / 'cases').glob('*') if p.is_dir())
    cases = [(folder, load(folder / 'case.json')) for folder in folders]
    if not cases:
        raise Problem(f'No cases in {run / "cases"}')
    for folder, case in cases:
        check(folder, case)

    e = html.escape
    counts = [(s, sum(c['status'] == s for _, c in cases)) for s in STATUSES]
    words = {'pass': 'passed', 'fail': 'failed', 'blocked': 'blocked'}
    tally = ', '.join(f'<span class="status {s}">{n} {words[s]}</span>' for s, n in counts if n)
    index = ''.join(f'<li><a href="#case-{i}">{e(c["name"])}</a> <span class="status {c["status"]}">'
                    f'{c["status"].capitalize()}</span></li>' for i, (_, c) in enumerate(cases, 1))
    body = ''.join(render_case(i, folder, case) for i, (folder, case) in enumerate(cases, 1))
    gaps = ''.join(f'<li>{e(gap)}</li>' for gap in info.get('not_covered', []))
    if gaps:
        body += f'<section><h2>Not covered</h2><ul>{gaps}</ul></section>'
    page = (f'<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">'
            f'<meta name="viewport" content="width=device-width, initial-scale=1"><title>{e(info["title"])}</title>'
            f'<style>{CSS}</style></head><body><h1>{e(info["title"])}</h1><div class="dim">{e(info["target"])}</div>'
            f'<p>{e(info["summary"])}</p><p>{tally}</p><ol>{index}</ol>{body}</body></html>')
    out = run / 'index.html'
    out.write_text(page)
    print(f'{out} ({out.stat().st_size / 1e6:.1f} MB, {len(cases)} cases)')


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    try:
        build(Path(sys.argv[1]).resolve())
    except Problem as problem:
        sys.exit(f'report.py: {problem}')
