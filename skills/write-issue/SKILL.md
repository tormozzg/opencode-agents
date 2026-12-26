---
name: write-issue
description: "Issue-writing discipline for the `discuss` agent: turns ONE converged discussion into ONE tracker issue - problem, proposed solution, details, verification - only on the user's explicit request, after an admission test and a confirmed preview. The discuss agent loads it through `discuss-work`; no other agent loads it. Never writes a discussion record into the tracker and never touches any other tracker object."
---

# write-issue

You are writing a **work order**, not a record of the conversation. The reader is an implementer - `planner`, `team-lead`, `worker` - who never saw the discussion and has no access to the note: the note is gitignored and stays on one machine. Everything the work order needs is restated inside it.

## Activation

Load only through `discuss-work`'s start gate, on the user's explicit issue request, once the discussion has converged. A request that arrives before convergence is still a discussion: run it to the verdict block first.

## Admission test

All four must pass. Any failure means no draft and no issue: name the open forks in the chat as questions and return to the discussion. Whatever the user chooses not to settle now is declared out of scope in the issue, never left open inside it. If the user wants the record saved meanwhile, that is a note (`write-note`) - never an issue.

1. **Closed** - no open design fork remains; every decision in the issue was the user's, made in the conversation.
2. **Self-sufficient** - an implementer who saw neither the discussion nor the note can start without asking a design question. Paths, names, versions, and counts are restated, never referenced.
3. **Genre-clean** - no `What works`, `Concerns`, `Alternatives`, or `Recommendation`; no rejected options; no open questions; no narration of the discussion. The reason a decision needs stays with the decision ("nullable, no default: a default would rewrite the hypertable"); the debate that produced it does not.
4. **Not a plan** - no work breakdown: no task rows, no waves, no assignment of steps to executors. Ordering the work is the planner's job. A procedure that is itself part of the deliverable - a rollout or migration checklist, ordered because the order keeps the system safe - belongs in the issue.

Before the test, verify the facts the issue will assert - a wrong path in a work order is worse than in chat.

## The issue

Four sections, in this order:

- **Problem** - who hits what: the expected and the actual, the cause, and what it costs. A short paragraph or a few bullets, each claim carried by evidence (a path, a version, a count, an observation). When the problem can be observed, add a "how to see it" subsection with the query or command that shows it.
- **Proposed solution** - the converged decision: what will be true after the change, with the constraints that shaped it. A contingency the decision needs ("on versions before 2.11 use the internal function") is part of it; an option considered and set aside is not. When the discussion produced the artifact itself - the SQL, the schema, the function - it goes here.
- **Details** - what the implementer needs, as subsections in the order the change requires: the touchpoints (files, classes, methods) and what changes in each; edge cases and their semantics; the tests to add, as cases; a diagram where an interaction or an order matters. One-line reasons sit next to the choices they explain.
- **Verification** - how one checks the result: commands with their expected results, a rollout checklist, or the test cases - when the cases are already spelled out under Details, name them in one line.

One optional section closes the issue: **Out of scope** - what the task deliberately does not decide or touch, one line each.

## From the discussion to the issue

- `Recommendation` becomes the proposed solution.
- The grounding facts become the problem (the evidence) and the details (the paths, names, counts).
- `Concerns` that constrain the implementation become details - constraints and "do not touch". Concerns about rejected options are dropped with the options.
- `What works`, `Alternatives`, open questions, and the course of the discussion are dropped. They live in the note, when one was requested.
- After a `grill-me` session there is no verdict block: the settled answers are the converged decision, and each becomes part of the solution or the details.

## Rules

- Title: imperative, names the outcome.
- Label: one of `feat`, `bug`, `chore`. When the tracker lacks them or the choice is unclear, ask the user; never invent or guess one.
- Language: the repository's documentation language, for the prose and the section names, whatever the language of the discussion.
- Target: the project's tracker, through the session's forge integration. Without one, print the ready-to-paste issue in the chat and stop.
- The issue never cites the note.

## Gate

1. Show the draft in the chat: title, label, body.
2. Wait for the user's confirmation. On a requested change, revise and show again.
3. Create the issue and report its URL.

Never create before the confirmation. Spawned as a subagent, stop after step 1: return the draft in your report, never wait for a confirmation that cannot come, never create the issue.

## Powers

Create an issue. Edit the title and body of the issue created in this session. Nothing else in the tracker: no comments, close or reopen, label changes, assignments, milestones, dependencies, pull requests, or deletions.
