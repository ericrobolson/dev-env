# Stage: notes, verify, hand off

## notes.md
Short. Include: takeaway, assumptions, evidence/citations mapped to slide IDs,
uncertainties, calculations, source as-of dates, pronunciation substitutions,
and brief regeneration/opening instructions. Include dependency/model provenance:
https://github.com/thewh1teagle/kokoro-onnx
https://github.com/thewh1teagle/kokoro-onnx/releases/tag/model-files-v1.1
https://github.com/chrisstaite/lameenc
Record actual narration duration, file sizes, generation time and validation results.

## Git
new.sh writes `explainer/.gitignore` containing `*`, so everything under
explainer/ (including tutor-state.json with quiz answer notes) stays out of git.
Preserve it; never stage, commit or force-add explainer files, and never alter
repository-wide git rules. Never copy model files, venvs or caches into the output.

## Verify
    scripts/verify.sh <dir>

It checks deck validity, audio vs manifest, stale renders, that index.html equals a
fresh build, no network references, notes.md, a credential scan, that the explainer is git-ignored,
and a headless-browser boot test. Fix every FAIL and rerun.

Then do the manual checklist it prints in real browser tooling if available
(Start, pause/resume, Prev/Next while paused AND playing, rapid navigation,
last-slide replay, keyboard, audio failure, reduced motion, narrow layout).
If browser tooling is unavailable, say exactly which checks remain untested.

## Hand off
Give the user the file:// index.html path, measured duration and any material
limitations. Do not claim success if narration or the player is incomplete. End
by asking the user to watch it and say when they are ready to be quizzed, which
starts the Socratic stage.
