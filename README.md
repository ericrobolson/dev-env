# dev-env

A reproducible development environment with AI-assisted feature building tools.

## WikiWriter

Install the local wiki generator with `make install-wiki-writer`. Start a project with `wikify.sh campaign rulebook.pdf supplement.epub`, or run `wikify.sh --project wikis/campaign` to resume one. See the [WikiWriter guide](tools/wiki-writer/README.md) and [architecture](tools/wiki-writer/ARCHITECTURE.md) for setup, stages, and limits.

## Guided tutorials

`workflows/tutor.sh` turns a plan file or prompt into a resumable tutorial where
you write the code and the agent teaches, hints, and reviews. Start with
`claude "$(workflows/tutor.sh new ideas/plan.md)"` and resume any later session
with `claude "$(workflows/tutor.sh resume)"` (or the `f-tutor` skill). State lives
in `tutor/<id>/` (`TUTOR.md` protocol, `curriculum.md` checkboxes, `lessons/`,
`log.md`). Each step's starting point is a git snapshot under `refs/tutor/`, so
`tutor.sh diff` shows exactly what you changed, including uncommitted files and
mid-step commits. `tutor.sh status` and `tutor.sh list` show progress.

## Narrated explainers

Run `workflows/explainer.sh "Review the architecture of this service"` and give
its printed workflow to Claude, Codex, or OpenCode. It checks real CPU speech
synthesis on every run and automatically installs Kokoro, an isolated Python
runtime, and a mono MP3 encoder under `~/local-models/tts/kokoro-82m` (override
with `EXPLAINER_TTS_DIR`). First setup requires network access and `curl`.

The workflow targets a 3–4 minute offline browser slideshow, with playback and
slide controls, CSS animations, a transcript, and short source notes. Output goes
under the current directory's `explainer/<timestamp>_<name>_<suffix>/`. Budget
15–30 minutes for the agent's work, plus first installation. Audio uses scoped
Git LFS attributes when LFS is available, otherwise a local ignore rule.

Use `workflows/explainer.sh --setup-only` to install/check speech alone, or
`workflows/explainer.sh --render /path/to/deck.json` to regenerate cached narration.
Keep `explainer_tts.py` beside the shell script when copying workflows. The
runtime follows [kokoro-onnx](https://github.com/thewh1teagle/kokoro-onnx), its
[matched model assets](https://github.com/thewh1teagle/kokoro-onnx/releases/tag/model-files-v1.1),
and [lameenc](https://github.com/chrisstaite/lameenc).

## PR comment builder

`workflows/comment-builder.sh <PR> comments.json` opens drafted PR comments
(general, inline, or replies to review comments) in a local browser editor.
Each gets a text box, a snippet of the diff or the original comment with a link
to it on GitHub, and Post/Skip buttons. Check the drafts you want to send and
click **Submit all**. Selected inline drafts are grouped into one review per
commit, and unchecked drafts stay in the editor. The server runs in its own tmux
window or terminal tab (Terminal.app window on macOS), so agents calling the
script never block, and reruns for the same PR reuse the open editor. It stops
on **Done**, when its terminal closes, or after 30 idle minutes;
`--status` and `--stop` list and stop servers. Run `--help` for the JSON format.
Keep `comment_builder.py` beside the script. Requires `gh` and Python 3.9+.

## UML architecture diagrams

Run `workflows/uml-diagram.sh src/ "focus on the API"` and give its printed
workflow to Claude, Codex, or OpenCode. It writes
`docs/uml/<timestamp>_<Name>.md` in the current directory, embedding SVG
diagrams rendered from PlantUML sources in the sibling `<timestamp>_<Name>/`:
a context view, a component view (fields, methods/commands, relationships), and
a table citing `file:line` evidence for every arrow. With no path it diagrams
the current directory.

The script installs a pinned, checksum-verified [PlantUML](https://github.com/plantuml/plantuml)
under `~/local-tools/plantuml/<version>` (override with `UML_PLANTUML_DIR`) and
skips the download when it is already there. macOS arm64 and Linux use the native
build, so no Java or Graphviz is needed; elsewhere the jar needs Java 11+. Use
`--setup-only` to install alone, or `--render docs/uml/<file>.md` to re-render
and check a doc's diagrams after editing them.

## Subagents for Claude Code, OpenCode, and Codex

`make install-agents` (also run by `make install`) turns each `agents/<name>.md`
into a project subagent for all three tools, in the directory you call it from:
`.claude/agents/<name>.md`, `.opencode/agents/<name>.md`, and
`.codex/agents/<name>.toml`.

To install them into another project, run this from that project's root (make
switches into dev-env, but `$(PWD)` still names the directory you called from):

```sh
cd ~/dev/my-project
make -C ~/dev/dev-env install-agents                  # into ~/dev/my-project
make -C ~/dev/dev-env install-agents path=~/dev/other # or into a named directory
```

To make it part of a project's own setup, call it from that project's Makefile,
passing the project directory explicitly:

```make
WORKING_DIR=$(PWD)
DEV_ENV=~/dev/dev-env

installs:
	cp -r $(DEV_ENV)/skills .claude/ && \
	$(MAKE) -C $(DEV_ENV) install-agents path=$(WORKING_DIR)
```

Rerun it after changing `agents/` to refresh the copies. To add an agent, create `agents/f-<name>.md` with a one-line `description:` (when to use it)
in the frontmatter and the prompt as the body. Add `readonly: true` to block edits
and shell in Claude Code and OpenCode; Codex subagents inherit the parent's
sandbox, so the prompt has to ask for read-only itself. Ask for an agent by name,
for example "have the f-complexity-police subagent review this plan".
