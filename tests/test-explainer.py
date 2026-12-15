#!/usr/bin/env python3
"""Integration checks for skills/f-explainer and skills/f-socratic-tutor.
First run auto-installs TTS under ~/local-models (or $EXPLAINER_TTS_DIR).
Run: python3 tests/test-explainer.py
"""
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / 'skills' / 'f-explainer' / 'scripts'
TUTOR = ROOT / 'skills' / 'f-socratic-tutor' / 'scripts' / 'tutor-state.sh'
WRAPPER = ROOT / 'workflows' / 'explainer.sh'


def run(command, *args, cwd, success=True, stdin=None):
    result = subprocess.run([str(command), *map(str, args)], cwd=cwd, text=True,
                            capture_output=True, input=stdin)
    assert (result.returncode == 0) == success, (command, args, result.stdout, result.stderr)
    return result


def script(name, *args, **kwargs):
    return run(SCRIPTS / name, *args, **kwargs)


with tempfile.TemporaryDirectory(prefix='explainer-test-') as temporary:
    root = Path(temporary)
    subprocess.run(['git', 'init', '-q', str(root)], check=True)

    # Wrapper prompt: setup + new + full workflow text.
    prompt = run(WRAPPER, 'Review architecture', cwd=root)
    outputs = [p for p in (root / 'explainer').iterdir() if p.is_dir()]
    assert len(outputs) == 1
    output = outputs[0]
    assert str(output) in prompt.stdout
    for phrase in ('file://', 'reduced-motion', 'quiz.sh', 'f-socratic-tutor', 'deck.json'):
        assert phrase in prompt.stdout, phrase
    assert (root / 'explainer' / '.gitignore').read_text() == '*\n'
    assert subprocess.run(['git', '-C', str(root), 'status', '--porcelain'], capture_output=True, text=True).stdout == ''

    # new.sh is idempotent for the same request; --fresh makes another.
    again = script('new.sh', 'Review architecture', cwd=root)
    assert again.stdout.strip() == str(output)
    assert len([p for p in (root / 'explainer').iterdir() if p.is_dir()]) == 1
    fresh = script('new.sh', '--fresh', 'Review architecture', cwd=root)
    assert fresh.stdout.strip() != str(output)
    assert 'stage:   new' in script('stage.sh', output, cwd=root).stdout

    # Validation catches bad decks without touching audio.
    path = output / 'deck.json'
    path.write_text(json.dumps({'title': 'T', 'slides': [
        {'id': '../x', 'title': 'a', 'narration': ''}]}))
    bad = script('validate-deck.sh', path, cwd=root, success=False)
    assert 'unique safe strings' in bad.stderr and 'empty narration' in bad.stderr

    deck = {'title': 'Test <deck>', 'slides': [
        {'id': '01', 'title': 'Orders', 'narration': 'This service turns incoming orders into confirmed deliveries.',
         'bullets': ['Orders in', 'Deliveries out'], 'sources': ['src/app.py:10']},
        {'id': '02', 'title': 'Queue', 'narration': 'A queue allows workers to retry failed requests safely.'},
    ]}
    path.write_text(json.dumps(deck))
    assert 'OK 2 slides' in script('validate-deck.sh', path, cwd=root).stdout

    # Render: real MP3s, manifest, cache, partial rerender, repair.
    rendered = script('render.sh', path, cwd=root)
    assert 'TOTAL' in rendered.stdout
    manifest = json.loads((output / 'audio-manifest.json').read_text())
    assert len(manifest['slides']) == 2 and manifest['total_duration_seconds'] > 0
    assert manifest['channels'] == 1 and manifest['bitrate_kbps'] == 64
    audio = output / 'audio' / '01.mp3'
    assert audio.stat().st_size > 100
    first_modified = audio.stat().st_mtime_ns
    cached = script('render.sh', path, cwd=root)
    assert 'Cached 01' in cached.stderr and 'Cached 02' in cached.stderr
    assert audio.stat().st_mtime_ns == first_modified
    deck['slides'][1]['narration'] = 'The queue also absorbs sudden peaks in demand.'
    path.write_text(json.dumps(deck))
    changed = script('render.sh', path, cwd=root)
    assert 'Cached 01' in changed.stderr and 'Generated 02' in changed.stderr
    assert audio.stat().st_mtime_ns == first_modified
    audio.write_bytes(b'broken audio')
    repaired = script('render.sh', path, cwd=root)
    assert 'Generated 01' in repaired.stderr and audio.stat().st_size > 100
    assert json.loads((output / 'state.json').read_text())['stage'] == 'audio'

    # Player: unsafe visuals rejected; safe build embeds escaped data.
    (output / 'visuals' / '01.html').write_text('<img src="https://example.com/x.png">')
    script('build-player.sh', output, cwd=root, success=False)
    (output / 'visuals' / '01.html').write_text(
        '<svg role="img" aria-label="flow"><rect data-at="0.5" width="10" height="10"/></svg>')
    script('build-player.sh', output, cwd=root)
    page = (output / 'index.html').read_text()
    assert '@@' not in page and 'id="visual-01"' in page
    assert 'Test \\u003cdeck>' in page and 'Test <deck>' not in page
    before = page
    script('build-player.sh', output, cwd=root)
    assert (output / 'index.html').read_text() == before

    # Verify: fails without notes, passes with them, catches hand edits/secrets.
    failed = script('verify.sh', output, cwd=root, success=False)
    assert 'notes.md missing' in failed.stdout
    (output / 'notes.md').write_text('# Notes\nTakeaway: queues absorb load.\n')
    verified = script('verify.sh', output, cwd=root)
    assert 'FAIL' not in verified.stdout and 'Manual browser checks' in verified.stdout
    assert json.loads((output / 'state.json').read_text())['stage'] == 'verified'
    (output / 'index.html').write_text(before.replace('Explainer', 'Edited'))
    assert 'stale or hand-edited' in script('verify.sh', output, cwd=root, success=False).stdout
    script('build-player.sh', output, cwd=root)
    (output / 'notes.md').write_text('api_key = "abcd1234efgh5678"\n')
    assert 'possible secrets' in script('verify.sh', output, cwd=root, success=False).stdout
    (output / 'notes.md').write_text('# Notes\n')

    # Socratic stage: seeded from slides, idempotent, rewatch directive.
    quiz = run(WRAPPER, '--quiz', output, cwd=root)
    state_path = output / 'tutor-state.json'
    state = json.loads(state_path.read_text())
    assert [s['slide'] for s in state['subskills']] == ['01', '02']
    assert state['subskills'][1]['start_seconds'] > 0
    assert 'Explainer mode' in quiz.stdout
    run(TUTOR, 'check', state_path, 's2', 'miss', 'confused queue with cache', cwd=root)
    run(TUTOR, 'level', state_path, 'Queue', '3', 'explained retries unprompted', cwd=root)
    run(TUTOR, 'level', state_path, 's1', '9', 'x', cwd=root, success=False)
    rewatch = run(TUTOR, 'rewatch', state_path, 's2', cwd=root).stdout
    assert 'Rewatch slide 02' in rewatch and 'starts at 0:0' in rewatch and 'index.html' in rewatch
    script('quiz.sh', output, cwd=root)
    assert json.loads(state_path.read_text())['subskills'][1]['level'] == 3
    saved = run(TUTOR, 'save', state_path, cwd=root).stdout
    run(TUTOR, 'resume', root / 'resumed.json', cwd=root, stdin=saved)
    assert json.loads((root / 'resumed.json').read_text())['subskills'][1]['level'] == 3
    assert 'READY' not in run(TUTOR, 'status', state_path, cwd=root).stdout
    assert 'stage:   socratic' in script('stage.sh', output, cwd=root).stdout
    print('PASS: wrapper, idempotent dirs, validation, MP3 render/cache/repair, '
          'templated player, verify, Socratic quiz state')
