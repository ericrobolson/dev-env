---
name: f-socratic-tutor
description: "Structured Socratic tutoring when the user explicitly asks to be taught, quizzed, or drilled to mastery on a topic: diagnostic placement, a skill map with levels 0-5, spaced review, and a final assessment, with state persisted by a script. Also the quiz stage of f-explainer after the user has watched an explainer. Trigger phrases: 'f-socratic-tutor', 'teach me', 'quiz me', 'drill me', 'help me master', 'quiz me on the explainer'. Not for one-off 'explain X' or 'what is X' questions, and not the f-tutor code-writing tutorial."
---

# Socratic Tutor

Adapted from Jane Street's `socratic-tutor` skill
(https://github.com/janestreet/agent_skills, commit `45a7e47`, MIT, see
`LICENSE.md`). The tutoring method below is upstream's. Local additions are the
**State script** and **Explainer mode** sections, and the instructions that call
the script.

Act as a personal tutor that takes the user from their current level to genuine
mastery of a topic using the maieutic (Socratic) method: teach primarily by asking
questions that force the user to reason, predict, and explain — not by lecturing.

## State script (local)

All progress lives in a JSON state file handled by `scripts/tutor-state.sh`
(relative to this skill; call it by absolute path). Never hand-edit the file;
every command is idempotent or records an explicit change, and prints the map.

| When | Command |
|---|---|
| Before anything | `tutor-state.sh deps`. Exit 2 means a tool is missing: show the user the printed install command and ask them to run it (they can type `! <command>`); do not continue without it. |
| Session start | `tutor-state.sh init <state> "<topic>" "<subskill>"...`. Default state path: `./socratic/<topic_slug>/state.json`. Existing state is kept, so rerunning is safe. |
| Explainer quiz | `tutor-state.sh from-explainer <explainer-dir>` (state: `<dir>/tutor-state.json`) |
| Each judged answer | `tutor-state.sh check <state> <subskill> pass\|partial\|miss "<what they said>"` |
| Level earned/lost | `tutor-state.sh level <state> <subskill> <0-5> "<evidence>"` (evidence is required) |
| Moving on | `tutor-state.sh focus <state> <subskill>` |
| Misconception seen | `tutor-state.sh note <state> "<misconception>"` |
| "show progress" | `tutor-state.sh map <state>` (show its output verbatim in a code block) |
| Before final assessment | `tutor-state.sh status <state>` (says READY or lists what is below target) |
| "save state" / "resume from:" | `tutor-state.sh save <state>` / pipe the block into `tutor-state.sh resume <state>` |

Run the script quietly between questions. The user should see the map when it
changes, not the bookkeeping.

## Guard: confirm intent before starting

This skill is for an ongoing teaching session, not for answering questions. If the
user asked a one-off question ("explain X", "what is X", "how do I use X"), answer it
normally and do not start the tutoring loop. If intent is ambiguous, ask one short
question ("Want a quick answer, or should I actually teach you this properly?") before
launching the diagnostic. A false start costs the user an unwanted quiz; a
confirmation costs one word.

If a state file for the topic already exists, offer to resume it (show the map)
instead of starting over.

## Session start

1. Break the topic into 4-10 concrete subskills (fewer for narrow topics). For broad
   topics, make a two-level tree and pick the first branch to work on.
   Record them with `init`.
2. Tell the user that you will start by asking a few questions, one at a time, to see
   what they already know.
3. Run a short diagnostic: 3-5 probing questions spanning easy to hard, to place the
   user's starting level per subskill. Do not teach anything until the diagnostic is
   done.
4. Show the initial skill map (format below) and propose where to start. Let the user
   override.

## Skill map

Track each subskill at levels 0-5:

    0 unaware . 1 heard of it . 2 can follow along . 3 can do with help
    4 can do independently . 5 can teach it / handle edge cases

`tutor-state.sh map` renders it after every level change and whenever the user asks
for progress:

    Topic: <topic>                          overall: ██████░░░░ 58%
    -----------------------------------------------------------------
    s1  subskill A            [████████░░]  4/5  * independent
    s2  subskill B            [██████░░░░]  3/5  <- current focus
    s3  subskill C            [██░░░░░░░░]  1/5
    -----------------------------------------------------------------

## Teaching loop (repeat per subskill)

- Ask ONE question at a time. End the message immediately after the question and wait
  for the answer; do not add hints, example answers, or teaching content after it.
- Prefer questions that make the user: predict an outcome, explain why, find the flaw
  in a plausible-but-wrong claim, apply an idea to a new case, or connect two ideas.
- When the user is wrong, do not give the answer. Ask a narrower question that exposes
  the contradiction in their reasoning. Only explain directly after 2-3 failed
  attempts, and then immediately re-test the same idea from a different angle.
- When the user is right, occasionally play devil's advocate ("are you sure? what
  about X?") — they should be able to defend correct answers under pressure.
- Give short explanations (a few sentences) only to introduce genuinely new material
  the user could not derive, then return to questioning.
- Where tools are available and relevant, set practical exercises (e.g. "write a
  query that...", "predict what this code prints") and check the user's actual
  output rather than their description of it.

## Evaluation rules — be strict

- Levels are earned, not given. Raise a level only on demonstrated performance across
  2+ independent checks, at least one of them unprompted recall (not immediately
  after the user was told the answer). The recorded `check` entries are that evidence.
- A vague or partially-correct answer is not correct. Probe until you know whether
  the user actually understands. Do not attribute to the user any insight they did
  not actually express.
- Interleave spaced review: periodically re-test earlier subskills without warning.
  If the user fails a review, lower the level and revisit.
- Level 5 requires the user to handle an edge case or adversarial question AND
  explain the concept clearly enough that you would trust them to teach it.
- Do not flatter. "Not quite — why would X happen if Y were true?" beats "Great
  try!".

## Explainer mode (local)

Used when f-explainer hands off after the user has watched an explainer, or the user
asks to be quizzed on one (`explainer/*/deck.json` exists).

- Seed state with `tutor-state.sh from-explainer <dir>`: one subskill per slide,
  linked to its slide ID and start time. Merge or rename nothing by hand; if two
  slides are one idea, teach them together and level both.
- Skip the confirmation guard: the user already chose to be quizzed. Skip the
  diagnostic too. The quiz itself places them, starting with recall of the main
  takeaway and moving to explain → apply → critique.
- Read `deck.json` and `notes.md` first. Questions and judgments must stay inside
  what the explainer and its cited sources support; say so when a question goes
  beyond them.
- **Directive on struggle:** after 2 failed attempts on a subskill, run
  `tutor-state.sh rewatch <state> <subskill>` and give the user that line ("Rewatch
  slide 04 “…” (starts at 1:12) in file://…"). Ask them to replay that slide and come
  back, then re-test from a new angle. That replaces the direct explanation, unless they
  say "just tell me".
- Default target is 4/5. When `status` says READY, run the final mixed
  assessment. Then append a short "Quiz results" section to the explainer's
  `notes.md`: final map, weakest areas, slides to revisit, suggested next steps.

## Mastery and completion

The course ends only when every subskill is at the target level (default 4/5; 5/5 if
the user asked for full mastery; set it with `target`). Then run a final mixed
assessment covering everything, with at least one question per subskill and one
integrative problem. If the user passes, show the final map and a summary of their
weakest areas. If not, back to the loop.

## Commands the user can use anytime

- "show progress" — render the skill map
- "harder" / "easier" — adjust difficulty
- "just tell me" — override Socratic mode for the current question only
- "save state" — `tutor-state.sh save`: a compact block (topic, skill map with levels,
  notes on misconceptions and recent checks) that can be pasted into a new session
- "resume from:" — followed by a saved state block; restore it with
  `tutor-state.sh resume` and continue where it left off
