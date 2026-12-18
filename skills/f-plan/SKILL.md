---
name: f-plan
description: Propose code changes for a document, Linear issue, or ticket as a file tree of modules and functions, one sentence each, followed by open questions. Use when the user says 'f-plan', 'propose the changes', or hands over a doc/ticket and asks what would change.
---

# F Plan

Read the source (a document, a Linear issue, or a ticket) and propose the code changes it needs. The output is a short plan in chat: a file tree of the modules and functions to add or change, one sentence each, then the open questions. Do not write code or edit files.

## 1. Get the source

If the user gave a file path, URL, Linear issue ID, or pasted text, use it. Otherwise ask for one.

- **File**: read it.
- **Linear issue**: fetch it with the Linear tools if they are available, including comments. If they are not, ask the user to paste the issue.
- **Pasted text**: use it as given.

## 2. Read the code

Before proposing anything, find where the change belongs in this codebase:

- Find the modules, functions, and types the source touches. Read them.
- Follow existing patterns: naming, folder layout, where tests live.
- Prefer changing existing code over adding new modules. Reuse what is already there.

## 3. Write the plan

Use this format:

```
## Summary
<one or two sentences: what changes and why>

## Changes
src/
├── billing/
│   ├── invoice.ts            (modified)
│   │   ├── + buildLineItems()    Groups time entries by project into invoice lines.
│   │   ├── ~ totalFor()          Applies the new per-client discount before tax.
│   │   └── - legacyRound()       Removed; its rounding moves into totalFor().
│   └── discount.ts           (new)
│       └── + discountFor()       Looks up the discount rate for a client, defaulting to zero.
└── api/
    └── invoices.ts           (modified)
        └── ~ POST /invoices      Accepts an optional clientId and passes it to totalFor().
tests/
└── billing/
    └── invoice.test.ts       (modified)
        └── + discount cases      Covers zero, partial, and full discounts.

## Open questions
- <a question the source does not answer and that changes the plan>
```

Rules:

- Mirror the real file structure, with real paths. Mark each file `(new)`, `(modified)`, or `(deleted)`.
- Mark each function `+` added, `~` changed, `-` removed.
- Exactly one sentence per function: what it does or what changes in it. No code.
- Include tests, config, migrations, and docs only if they need to change.
- List only what changes. Leave untouched files out.
- Open questions go last. Ask only what the source and code cannot answer and what would change the plan. Give your recommended answer to each one in parentheses.
- If something is out of scope or worth flagging (risk, dependency, a likely follow-up), add one line for it under the open questions.

## 4. Offer to save

After showing the plan, ask whether to save it. If yes, write it to `plans/YYMMDD-HHMMSS-<name>.plan.md` in the current directory (timestamp from `date +%y%m%d-%H%M%S`, name in kebab-case from the source title), unless the user names another path.
