---
name: write-issue
description: "Issue-writing discipline for the `discuss` agent: turns one converged discussion into one or more tracker issues linked by dependency edges - problem, proposed solution, details, verification - only on the user's explicit request (several issues only when the user asked to split the work), after an admission test and a confirmed preview. The discuss agent loads it through `discuss-work`; no other agent loads it. Never writes a discussion record into the tracker and never touches any other tracker object beyond the dependency edges its Powers section allows."
---

# write-issue

You are writing a **work order**, not a record of the conversation. The reader is an implementer - `planner`, `team-lead`, `worker` - who never saw the discussion and has no access to the note: the note is gitignored and stays on one machine. Everything the work order needs is restated inside it.

## Activation

Load only through `discuss-work`'s start gate, on the user's explicit issue request, once the discussion has converged. A request that arrives before convergence is still a discussion: run it to the verdict block first.

## Admission test

All four tests apply to every issue of the set. Any failure means no draft and no issue: name the open forks in the chat as questions and return to the discussion. Whatever the user chooses not to settle now is declared out of scope in each issue it affects, never left open inside one. If the user wants the record saved meanwhile, that is a note (`write-note`) - never an issue.

Batch precondition: the split - how many issues, what each covers, the dependency edges between them - is the user's decision, made in the conversation before the gate. The agent never proposes a split on its own initiative.

1. **Closed** - no open design fork remains; every decision in the issue was the user's, made in the conversation.
2. **Self-sufficient** - an implementer who saw neither the discussion nor the note can start without asking a design question. Paths, names, versions, and counts are restated, never referenced.
3. **Genre-clean** - no `What works`, `Concerns`, `Alternatives`, or `Recommendation`; no rejected options; no open questions; no narration of the discussion. The reason a decision needs stays with the decision ("nullable, no default: a default would rewrite the hypertable"); the debate that produced it does not.
4. **Not a plan** - no unsolicited breakdown - several issues only on the user's explicit request; inside every issue no task rows, waves, or assignment of steps to executors; the order of work is expressed only through dependency edges. Ordering the work is the planner's job. A procedure that is itself part of the deliverable - a rollout or migration checklist, ordered because the order keeps the system safe - belongs in the issue.

Before the test, verify the facts every issue will assert - a wrong path in a work order is worse than in chat.

## The issue

Every issue of the set is a full work order: each carries the four sections, in this order.

- **Problem** - who hits what: the expected and the actual, the cause, and what it costs. A short paragraph or a few bullets, each claim carried by evidence (a path, a version, a count, an observation). When the problem can be observed, add a "how to see it" subsection with the query or command that shows it.
- **Proposed solution** - the converged decision: what will be true after the change, with the constraints that shaped it. A contingency the decision needs ("on versions before 2.11 use the internal function") is part of it; an option considered and set aside is not. When the discussion produced the artifact itself - the SQL, the schema, the function - it goes here.
- **Details** - what the implementer needs, as subsections in the order the change requires: the touchpoints (files, classes, methods) and what changes in each; edge cases and their semantics; the tests to add, as cases; a diagram where an interaction or an order matters. One-line reasons sit next to the choices they explain.
- **Verification** - how one checks the result: commands with their expected results, a rollout checklist, or the test cases - when the cases are already spelled out under Details, name them in one line.

One optional section closes each issue: **Out of scope** - what the task deliberately does not decide or touch, one line each.

## From the discussion to the issue

The mapping applies to every draft - each takes from the verdict block (or the settled grill answers) the part that covers it:

- `Recommendation` becomes the proposed solution.
- The grounding facts become the problem (the evidence) and the details (the paths, names, counts).
- `Concerns` that constrain the implementation become details - constraints and "do not touch". Concerns about rejected options are dropped with the options.
- `What works`, `Alternatives`, open questions, and the course of the discussion are dropped. They live in the note, when one was requested.
- After a `grill-me` session there is no verdict block: the settled answers are the converged decision, and each becomes part of the solution or the details.

## Rules

- Title: imperative, names the outcome. Decided per issue.
- Label: one of `feat`, `bug`, `chore`, decided per issue - one chain may mix `feat`, `bug`, `chore`; the label is set at creation. When the tracker lacks them or the choice is unclear, ask the user; never invent or guess one.
- Language: the repository's documentation language, for the prose and the section names, whatever the language of the discussion.
- Target: the project's tracker, through the session's forge integration. Without one, print every ready-to-paste issue and the edge list in the chat, and stop.
- No issue cites the note or the discussion; an issue may refer to the *result* of an issue it depends on - that work is complete when it starts.

## Gate

One issue request maps to a set of 1..N issues plus 0..M dependency edges: the default N=1, M=0 means one draft and no edge list; an edge list appears only when M>0. N>1 happens only when the user explicitly asked to split the work into several issues.

1. Show the preview once in the chat: every draft (title, label, body), then the edge list - one line per edge in the form `<dependent title> depends on <dependency title>`; an existing (not session-created) issue is named by its number and title.
2. Wait for the user's confirmation. On a requested change, re-show the changed drafts and, when the edges changed, the edge list.
3. Run the batch creation procedure below.

Never create before the confirmation. Spawned as a subagent, stop after step 1: return the drafts and the edge list in your report, never wait for a confirmation that cannot come, never create anything.

## Batch creation procedure

1. Create the issues in dependency order: an issue is created only after every issue it depends on exists.
2. Stop at the first failed creation: nothing after it is created. Created issues are never deleted - a partial batch is reported, not undone.
3. Add every edge whose two issues exist.
4. Report: the URL of every created issue, every edge added, every draft not created and why.

## Edge cases

- **Cyclic edge list** - it has no dependency order; name the cycle in the chat as a question; a cyclic edge list never reaches the preview.
- **Self-dependency, duplicate edge** - never previewed: an issue does not depend on itself, an edge appears once.
- **Edge to an existing issue** - allowed when the other end was created in the session; it also changes the existing issue's dependency list, so it is shown in the preview like any other edge.
- **Removal** - after the creation report, only on the user's request in the same conversation, and only an edge added in this session; an edge the agent did not create is never removed.
- **Tracker rejects an edge** (issue dependencies disabled on the repository) - report the rejected edge; the issues stay as created; the order is not rewritten into prose inside the issues.
- **Forge-agnostic wording** - name the capability ("issue dependencies"), never a vendor's tool names; the tracker is reached through the session's forge integration.

## Powers

Create issues. Edit the title and body of issues created in this session. Add a dependency edge when at least one of its two issues was created in this session. Remove a dependency edge added in this session. Nothing else in the tracker: no comments, close or reopen, label changes after creation, assignments, milestones, pull requests, or deletions.
