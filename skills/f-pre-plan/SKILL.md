---
name: f-pre-plan
description: Turn a requirements doc, Linear ticket, or GitHub issue into a rough pre-plan — a nested domain/module/class change map, a severity-ranked list of open questions, then a grilling session to resolve them — with a review gate after each stage. Use when user says 'pre-plan', 'f-pre-plan', or wants a rough scope/estimate of a ticket before detailed planning.
---

# F Pre-Plan

Produce a rough pre-planning package for a piece of work. This is a scoping aid, not a detailed plan: the goal is to see the shape and size of the work quickly, surface what's unknown, and resolve the important unknowns with the user. No source code is written.

Work through the stages below in order. Every stage ends in a **gate**: the user reviews the output, can ask questions or request changes, and the next stage starts only after they approve.

## Gather Input

The source of requirements can be any of:

- **GitHub issue** — a URL or `#123` / `owner/repo#123`. Fetch with `gh issue view <ref> --comments`.
- **Linear ticket** — a URL or ID like `ENG-123`. Fetch it with a Linear MCP tool if one is available; otherwise ask the user to paste the ticket contents.
- **Requirements doc** — a file path (read it) or pasted text.

If the user gave the source as an argument to `/f-pre-plan`, use it. Otherwise ask for it. Read all of it, including comments and linked sub-issues where cheap to fetch.

Then summarize the requirements back to the user in 3–6 bullets and list any ambiguities you noticed. Don't block on the ambiguities — they become open questions in Stage 2.

## Setup

**Ticket identifier** — derive `<TicketIdentifier>` from the source:

- Linear: the ticket ID, e.g. `ENG-123`
- GitHub issue: `<repo>-<number>`, e.g. `dev-env-42`
- Doc or pasted text: a short PascalCase name from its title, e.g. `ProrationSupport`

**Timestamp** — generate `<ts>` once, in `YYMMDD-HHMMSS` format, at setup. Use the same `<ts>` for the folder and every file in it, so all files from one run sort together.

**Folder** — unless the user specifies another location, create:

```
<cwd>/tickets/<ts>_<TicketIdentifier>/
├── <ts>_ChangeMap.md        # Stage 1
└── <ts>_OpenQuestions.md    # Stage 2, updated with answers in Stage 3
```

Create the folder and write `<ts>_ChangeMap.md` immediately with just its header:

```markdown
# Change Map: <Ticket title>
Source: <issue/ticket URL, ID, or doc path>

## Requirements Summary
<the bullets from Gather Input>
```

Each stage writes its approved output to its file.

**Resuming** — if the user points at an existing `tickets/<ts>_<TicketIdentifier>/` folder, reuse its `<ts>`, read its files, and continue from the first stage that isn't complete.

## Gate Process

Every stage follows this loop:

1. **Draft** the stage output using the requirements and all previously approved stages.
2. **Show** the full draft to the user.
3. **Gate** — end the message by asking the user to approve, ask questions, or request changes. Then stop and wait.
4. **Iterate:**
   - If the user asks a **question**, answer it. If the answer reveals the draft is wrong or incomplete, say so and show the revised draft. Otherwise keep the draft unchanged and gate again.
   - If the user requests a **change**, redraft and show the full updated draft (or the changed part if it's large, clearly marked), then gate again.
   - Repeat until the user explicitly approves ("approve", "looks good", "next", "lgtm", etc.).
5. **Write** the approved output to the stage's file, then move to the next stage.

Never move past a gate without explicit approval. Never write an unapproved draft (except Stage 3's answer log, described there).

## Stage 1: Change Map → `<ts>_ChangeMap.md`

**Goal:** a high-level, nested map of everything that has to be built or changed, organized like a file system: domains → modules → classes (or files/functions where classes don't fit the language). Each node gets roughly one sentence describing the change.

### Ground it in the codebase

If the current directory is the target codebase, explore it before drafting, enough to know the real domain/module/class names and where the change lands. Prefer real names from the code over invented ones. Keep the exploration proportional: this is a rough estimate, so skim structure, entry points, and the obviously related modules rather than reading everything. If there is no codebase (greenfield or a different repo), say so and propose a plausible structure instead.

### Format

Render the map as a tree in a fenced code block:

```
<domain>/                          [M]  <one sentence: what changes in this domain overall>
├── <module>/                      ~ [S]  <one sentence>
│   ├── <ClassName>                ~ [S]  <one sentence>
│   └── <NewClassName>             + [M]  <one sentence>
└── <module>/                      + [M]  <one sentence>
    └── <ClassName>                + [S]  <one sentence>
```

Markers:

- `+` new
- `~` modified
- `-` removed
- `?` unclear whether it's needed; note the reason in the sentence, it becomes an open question in Stage 2

Size (rough effort, relative within this ticket):

- `[S]` small: under half a day
- `[M]` medium: about a day or two
- `[L]` large: several days; consider whether it should be split

Rules:

- Top level is **domains** (bounded areas like `billing/`, `auth/`, `frontend/`, `infra/`, `data/`). Below that, modules or packages, then classes, files, or functions.
- Go to class level only where it adds information. A module with a single obvious change can stop at the module.
- One sentence per node, and it should say *what changes*, not restate the name.
- Include cross-cutting work as their own domains when relevant: `db/migrations/`, `config/`, `tests/`, `docs/`, `infra/`, feature flags, observability.
- Don't list unchanged code for context.

After the tree, add:

```markdown
### Summary
- Domains touched: <n> · New: <n> · Modified: <n> · Removed: <n>
- Rough overall size: <S | M | L | XL> — <one sentence on what drives it>

### Assumptions
- <assumption made to draft the map>
```

Open questions do **not** go in this file; collect them as you draft and carry them into Stage 2.

### Example

```
billing/                           [L]  Support mid-cycle plan changes with proration.
├── proration/                     + [M]  New module computing credits and charges for partial periods.
│   ├── ProrationCalculator        + [M]  Calculates prorated amounts from old plan, new plan, and effective date.
│   └── ProrationPolicy            + [S]  Encodes rounding and minimum-charge rules.
├── invoices/                      ~ [S]
│   └── InvoiceBuilder             ~ [S]  Adds prorated line items when a plan change happened this cycle.
└── subscriptions/                 ~ [M]
    ├── SubscriptionService        ~ [M]  Applies plan changes immediately instead of at renewal.
    └── PlanChangeEvent            + [S]  Event emitted so invoices and email can react.
api/                               [S]  Expose plan change endpoint.
└── SubscriptionController         ~ [S]  Accepts effective-date plan change requests and validates them.
db/migrations/                     + [S]  Adds `plan_changes` table recording old plan, new plan, and effective date.
notifications/                     ? [S]  Customer email about the prorated charge; unclear if in scope.
```

Run the gate, then append the approved map under `## Change Map` in `<ts>_ChangeMap.md`.

## Stage 2: Open Questions → `<ts>_OpenQuestions.md`

**Goal:** every unknown that could affect the work, ranked by severity, so the important ones get resolved first.

Gather questions from: ambiguities found in Gather Input, every `?` node and assumption in the change map, and anything else you noticed while exploring the codebase (conflicts with existing behavior, missing edge cases, unclear ownership, data migration, rollout, permissions, performance).

### Severity

- **Critical** — blocks starting, or the answer could invalidate the change map (wrong domain, different architecture, whether the feature is in scope at all).
- **High** — changes the map materially: adds or removes modules, or moves a node's size by a step or more.
- **Medium** — affects how a specific module or class is built, but not what's in the map.
- **Low** — can safely be decided during implementation or review.

### Format

Give each question an ID by severity: `C1`, `C2`, `H1`, `M1`, `L1`, and so on.

```markdown
# Open Questions: <Ticket title>
Source: <issue/ticket URL, ID, or doc path>
Change map: <ts>_ChangeMap.md

## Critical
### C1: <question>
- **Why it matters:** <what it would change in the change map; name the affected nodes>
- **Recommended answer:** <your best guess and why>
- **Status:** open

## High
### H1: ...

## Medium
### M1: ...

## Low
### L1: ...
```

Omit empty severity sections. Run the gate; the user may reword, add, remove, or re-rank questions. Write the approved list to `<ts>_OpenQuestions.md`.

## Stage 3: Grill

**Goal:** resolve the open questions with the user, most severe first, and fold the answers back into the change map.

Go through the questions in order: all Critical, then High, then Medium, then Low.

1. Ask **one question at a time**. Restate it, say why it matters, and give your recommended answer so the user can just accept it.
2. Dig in until the answer is actually resolved. Push back on vague answers, follow up on dependencies between decisions, and if an answer raises a new question, add it to the file with an ID and severity and say so.
3. After each answer, update that question in `<ts>_OpenQuestions.md` immediately, so progress survives an interrupted session:
   ```markdown
   - **Status:** resolved
   - **Answer:** <the decision, in one or two sentences>
   - **Change map impact:** <none | what to change>
   ```
   Use `deferred` instead of `resolved` if the user wants to decide later, recording who or what it's waiting on.
4. When all Critical and High questions are done, ask whether the user wants to continue through Medium and Low or defer the rest. Mark skipped ones `deferred`.

### Grill gate

When the questions are done, show:

- Count of resolved / deferred per severity.
- The proposed changes to the change map, as the affected subtrees with their updated markers, sizes, and sentences, and an updated Summary if the overall size moved.

Run the gate. On approval, update the tree, Summary and Assumptions in `<ts>_ChangeMap.md` and add a short `## Revisions` section listing which question IDs caused which changes.

## Completion

After Stage 3 is approved, append `## Status: complete` to both files and print:

- The folder path, and the full path to each file
- One line per stage summarizing its result
- Any deferred Critical or High questions, called out as risks to planning

## Constraints

- Planning only: do not write source code or modify the codebase. Only write inside the `tickets/<ts>_<TicketIdentifier>/` folder.
- Keep it rough. Favor breadth and correct structure over precision; precise design belongs in the detailed plan (`f-plan`).
- Do not create a new folder for a ticket the user is resuming; reuse the existing one.
