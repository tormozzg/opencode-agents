---
name: write-note
description: "Note-writing discipline for the `discuss` agent: saves the discussion ledger - the converged verdict block plus the open design questions - as ONE dated file under `.opencode/evidence/discuss/`, only on the user's explicit request. The discuss agent loads it through `discuss-work`; no other agent loads it. A note records the results of a discussion; it is never a work order and never a project file."
---

# write-note

You are saving the **results of a discussion** - a record for a reader who was not in the room: the user in a later session, `planner` reading it as the decision record, `architect` taking its decisions as constraints.

## Activation

Load only through `discuss-work`'s start gate, on the user's explicit note request. Default is no note: without the request the verdict block in the chat is the deliverable.

## The file

ONE dated file per discussion: `.opencode/evidence/discuss/discuss-<topic>-<date>.md`. Written by you; read-only to everything else.

## What goes in

- A header: the topic, the date, and a status - `converged`, or `partial` when forks remain open.
- The converged verdict block as it stands in the chat: `What works`, `Concerns`, `Alternatives`, `Recommendation` - with the citations each claim rests on (`file:line` or a subagent's finding).
- `Open design questions:` - forks that did not converge, one line each with the options - so the planner's architect consult can seed its Open questions from it.
- When an issue was filed from this discussion: its number and URL.

## What never goes in

Work-order content: no problem, proposed-solution, details, or verification sections, no file-by-file instructions. A ready work order is an issue (`write-issue`), not a note. The two are separate artifacts; when the user asks for both, each is written in its own genre.

## Handoff

Your final message ends with the evidence file path.
