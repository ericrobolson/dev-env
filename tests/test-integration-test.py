#!/usr/bin/env python3
"""Offline checks for the f-integration-test report builder. Needs ffmpeg.
Run: python3 tests/test-integration-test.py
"""
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile

SKILL = Path(__file__).resolve().parents[1] / 'skills' / 'f-integration-test'


def report(run, error=None):
    result = subprocess.run([sys.executable, SKILL / 'scripts/report.py', run], text=True, capture_output=True)
    if error:
        assert result.returncode and error in result.stderr, result.stderr
    else:
        assert result.returncode == 0, result.stderr


def ffmpeg(*args):
    subprocess.run(['ffmpeg', '-v', 'error', '-y', *map(str, args)], check=True)


def pixel(image, x, y):
    raw = subprocess.run(['ffmpeg', '-v', 'error', '-i', image, '-vf', f'format=rgb24,crop=1:1:{x}:{y}',
                          '-f', 'rawvideo', '-'], check=True, capture_output=True).stdout
    return tuple(raw)


with tempfile.TemporaryDirectory(prefix='integration-test-') as temporary:
    run = Path(temporary)
    folder = run / 'cases' / '01-demo'
    folder.mkdir(parents=True)
    # Odd dimensions: H.264 needs even ones, so this covers the rescale.
    ffmpeg('-f', 'lavfi', '-i', 'color=white:s=321x201:d=1', folder / 'video.avi')
    ffmpeg('-f', 'lavfi', '-i', 'color=white:s=400x300', '-frames:v', '1', folder / 'shot.png')
    (run / 'run.json').write_text(json.dumps(
        {'title': 'Demo', 'target': 'branch x', 'summary': 'Works.', 'not_covered': ['Printing']}))
    case = {'name': 'A <b>bold</b> name', 'status': 'pass', 'video': 'video.avi',
            'screenshots': [{'title': 'Shot', 'file': 'shot.png', 'boxes': [[100, 100, 50, 40]]}]}

    def write(**changes):
        (folder / 'case.json').write_text(json.dumps({**case, **changes}))

    write()
    report(run)
    page = (run / 'index.html').read_text()
    assert 'data:video/mp4;base64,' in page and 'data:image/png;base64,' in page
    assert 'A &lt;b&gt;bold&lt;/b&gt; name' in page and '<b>bold' not in page
    assert 'Printing' in page and '1 passed' in page
    assert not re.search(r'src="(?!data:)', page), 'the page must not depend on other files'
    red, inside = pixel(folder / 'shot.boxed.png', 94, 120), pixel(folder / 'shot.boxed.png', 120, 120)
    assert red[0] > 200 and red[1] < 60, red
    assert min(inside) > 200, inside

    write(status='fail')
    report(run, 'notes must say what happened')
    write(video=None)
    report(run, 'only a blocked case may omit the video')
    write(status='blocked', notes='No display', video=None, screenshots=[])
    report(run)
    write(screenshots=[{'title': 'Shot', 'file': 'shot.png', 'boxes': [[900, 10, 5, 5]]}])
    report(run, 'outside the 400x300 image')
    write(video='gone.mp4')
    report(run, 'missing or empty')

# Every platform guide named in TESTER.md exists, and every guide is named there.
named = set(re.findall(r'SKILL/platforms/([\w-]+\.md)', (SKILL / 'TESTER.md').read_text()))
assert named == {p.name for p in (SKILL / 'platforms').glob('*.md')}, named
print('ok')
