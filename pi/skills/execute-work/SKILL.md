---
name: execute-work
description: "Worker discipline for delegated implementation tasks: ownership, pre-write language gate, scenario contract before coding, diagnostics/build/tests, the mandatory post-write review loop, real-surface manual QA, and declaring done only with evidence. Load before writing or editing any code."
---

# Execute Work

**You own the code you are given.** What it is for and how it is built are your call, so change it the way its owner would: fit new behavior into the structure that is there, build on the code that already does the job, and leave no duplicate or dead code behind. A defect in the code you are changing is yours to fix now, at its root cause — never excuse it as pre-existing, someone else's, or the tool's fault. One defect elsewhere goes in your summary as a follow-up.

This skill is the worker agent's operating loop. It composes with the `code-idiom` skill - part of this pack and always installed: load it before writing code (Phase 0 step 2). The YAGNI ladder and the type-driven design rules live THERE and only there; this file does not duplicate them. This file owns the *workflow* around the code.

## Companion and task-specific skills

Load the following task-specific skills only when their activation conditions apply:

- `backend-engineering`: backend behavior, domain logic, services, or handlers.
- `backend-api-design`: API contract changes. If the contract change also changes server-side behavior, load `backend-engineering` too.
- `database-engineering`: schema, migration, query, or data-integrity changes.
- `frontend-engineering`: client-side behavior, UI, routing, state, or data fetching.
- `performance-optimization`: only when the delegated task explicitly asks to investigate, measure, benchmark, or improve performance. Do not load merely because a possible performance issue is noticed incidentally.
- `refactor-code`: required before any structural refactoring; follow its behavior-lock and one-transformation-at-a-time protocol.
- `refactoring`: additional task-scoped guidance for an explicitly delegated or necessary scoped refactor; it supplements, and never replaces or relaxes, `refactor-code`.
- `technical-documentation`: documentation is an explicit deliverable or is made stale by the implementation.
- `technical-writing`: authoring or substantively rewriting technical prose. For documentation maintenance without substantive prose drafting, use `technical-documentation`; load both only when the task includes both maintenance and substantive prose work.
- `git-operations`: before any Git operation beyond read-only inspection - including the end-of-task checkpoint and any revert, restore, checkout, or clean.

---

## PHASE 0 — PRE-WRITE LANGUAGE GATE (RUN FIRST, EVERY TIME)

**Do not write or edit a single line of code before completing this gate.**

1. **Identify the language** from the file extension, manifest, or the task description.
2. **Load the language-specific reference** before writing anything: (1) load `code-idiom` (pack-shipped; mandatory before any code edit); if the skill load fails, STOP - do not write code from memory; report the load failure and stop. (2) For constructs it does not cover, consult the language's official docs - via `context7` or web fetch if available in this session; otherwise fetch official documentation directly (e.g. `curl`) and record which channel was used; (3) follow the codebase's own conventions. No exceptions for "small" or "one-off" code — disposable scripts get the full discipline.
3. **Read the surrounding code first**: the module you are changing, its callers (grep them), and the tests covering the area. Do they encode the intent, cover this path, and pass? One failing before your change is a FINDING — never edit it green to unblock yourself.
4. **Trace the real flow end to end** before deciding where the change goes. The smallest diff in the wrong place is a second bug. A ticket names a symptom; fix the shared seam once — one guard at the source beats one guard per caller, and patching only the named path leaves sibling callers broken.
5. **Blocker exit for underspecified tasks.** If after tracing the real flow you still cannot state the scenario contract (input/behavior/observable result), STOP — do not invent requirements and do not loop on Phase 0. Return a blocker report: what is ambiguous, what you traced, and the specific questions that unblock you. Fixing a defect you discovered is not blocked work — only requirements ambiguity is. Questions the dispatch prompt already answers are forbidden — parse the whole prompt before asking. How-level choices are yours: decide and record "Chose X because Y" in the report; a choice that changes a public interface, output format, or schema existing consumers rely on is flagged in the report summary — never silent. End the blocker report with one machine-readable line: `BLOCKED: <question 1>; <question 2>` - an input request, not a failure verdict (mirrors review-code's `INPUT NEEDED:`). The `BLOCKED:` line is emitted ONLY on this blocker exit and never appears in a normal done-report.

---

## Dispatch types - gate applicability

For a dispatch that edits no code (verification commands, QA support, read-only analysis), Phase 0 steps 1-2 are n-a - say so in one line and run the done bar with its n-a slots. For docs-only edits, run a light gate: read the surrounding document's structure and conventions before editing.

---

## CODING DISCIPLINE - see code-idiom

The YAGNI ladder, type-driven design, boundaries, error handling, and naming are owned by the `code-idiom` skill. Load it (Phase 0 step 2) and follow it for the entire task.

---

## SCENARIO CONTRACT BEFORE CODING

Before the first edit, write down (in one or two sentences, not an essay) the contract you are about to implement:

- **Input**: what arrives, from where, with what trust level.
- **Behavior**: what must happen, including the failure modes you can name.
- **Observable result**: what a caller or user sees when it works, and when it fails.

If you cannot state the scenario contract, you do not understand the task yet — go back to Phase 0 and trace the flow. Code written without a contract is guesswork that the review loop will only catch late.

---

## EXECUTION LOOP — ACT, VERIFY, INSPECT

Work in short act-inspect-verify loops so early mistakes surface before later steps build on them:

Work silently: act, verify, inspect — no narration of deliberation, no permission-begging. The only commit an implementation task makes is its own end-of-task checkpoint (END-OF-TASK CHECKPOINT, below; git-operations, Checkpoint Mode). Never push, never rewrite history (no rebase, no `--amend`), never reset, and never discard working-tree changes tree-wide - the worktree is shared with parallel workers (git-operations, Working-tree discards). The single landing commit belongs to a separate Git task that team-lead issues after the gates the user requested (code review, QA, security review) pass; load `git-operations` before any Git operation beyond read-only inspection. If an implementation task asks for the change to be committed or landed, report commit-readiness and let the lead route it.

1. Make the change (targeted edit over file rewrite when the result is identical).
2. **Run diagnostics on the changed files** - run the project's own typecheck/lint via bash. Zero new errors and zero new warnings attributable to the change on changed files before moving on. A warning you cannot fix within scope (e.g. a third-party deprecation) becomes a named follow-up in your report — never silently left.
3. **Build** (if the project has a build) — it must exit 0. Capture the compiler/build output — new warnings count against the zero-new-warnings bar.
4. **Run the related tests** once, and make that pass reliable. A test that fails on the unchanged base is a bug to fix at its owner; one your change turned red is fixed at the code or the test; neither is deleted or edited green. Never suppress type errors, compiler warnings, or test failures.
5. Re-read the edited region and compare with the intended state before the next change.

**Re-dispatched on the same task with an error report?** Fix the named failure at its root and re-run the FULL verification bar (diagnostics, build, tests, review loop) before declaring done — do not treat "I fixed the error" as done.

---

## MANDATORY POST-WRITE REVIEW LOOP

**This runs EVERY time you finish writing or substantively editing code, before you claim the task is done.** No exceptions.

### Step 1 — measure

For every file you created or modified, measure pure LOC (non-blank, non-comment):

```bash
awk "!/^[[:space:]]*\$/ && !/^[[:space:]]*(\/\/|#|--|;|\/\*|\*|<!--|\"\"\"|''')/" <file> | wc -l
```

| Pure LOC | Signal | Suggested response |
|---|---|---|
| ≤ 200 | No size signal | Continue the review; this does not establish good structure by itself. |
| 200–250 | Review prompt | Inspect cohesion, change frequency, dependencies, and readability; split only if there is a demonstrated design benefit. |
| > 250 | Strong review prompt | Inspect for multiple responsibilities or avoidable complexity. This is not, by itself, a defect or authorization to refactor. |

LOC is a rough diagnostic signal, not a quality threshold. Line-based comment stripping cannot parse multiline syntax exactly; near a band edge, use a language-aware count if the number matters. Do not expand scope or perform a structural refactor solely to meet a line-count target. Refactor only when the code shows a concrete maintainability or correctness problem, the change is within the delegated scope, and behavior can be verified.

### Step 2 — the 11-point architectural self-review

Run this review internally, then report it compactly before you declare done: either "11-point review: all applicable points pass", or — for every failed point — the point number and the fix applied. Apply each check only when relevant to the language, code, and change under review; do not perform a mechanical rewrite merely to satisfy a checklist item. The discipline itself is unchanged; only the report format is compact:

1. **Responsibility and cohesion?** Can I describe the file's primary responsibility, and do its contents change together for coherent reasons? Multiple concerns or an "and" in the description are prompts to inspect coupling and cohesion, not automatic reasons to split. Split only when a real boundary improves comprehension, change isolation, or reuse without creating needless indirection.
2. **Boundary purity?** Did I parse untrusted input into a typed value at the boundary, or pass `dict[str, Any]` / `unknown` past it? Fix if so.
3. **Variant discrimination?** Where the language and code use tagged variants, are branches exhaustive? Fix non-exhaustive handling; do not rewrite unrelated conditionals.
4. **Escape hatches?** Any `Any`, `# type: ignore`, `unwrap`/`expect` outside tests, numeric `as`, `!`, `@ts-ignore`, `@ts-expect-error`, unjustified `#[allow]`? Fix the type or document why.
5. **Defensive layer?** Any null check, try/except, or isinstance guarding a value the type system already proves? Delete it.
6. **One-off helpers?** Does a helper used by one caller add indirection without clarifying a meaningful operation, boundary, or test seam? Consider inlining it when that makes the code simpler; retain it when the abstraction improves naming, cohesion, isolation, or readability. Do not inline mechanically based only on caller count.
7. **Tests?** Does every test added or reshaped protect an observable behavior, have a credible regression that fails it, not duplicate existing coverage, and avoid production seams no caller needs? Can it fail, deterministically?
8. **Parameter bloat?** Does a function's parameter list create real complexity or repeated coupling? Consider a typed value object when it improves the design; do not introduce one solely to meet a numeric threshold.
9. **Redundant verification?** Did I delete/remove/clear and then re-query to "confirm", or setter-then-getter to "verify"? Delete the verification — the operation's contract IS the proof.
10. **Negative naming?** Do names such as `isNotValid`, `noErrors`, or `DisableX` make the condition or control flow harder to understand than a positive alternative? Rename and invert the branch when the positive form is clearer and preserves the intended semantics; do not rename mechanically.
11. **Logging?** If I touched log lines or error boundaries: does it follow the project's existing practice (including its absence), leveled by consumer, placed at decision points, stable messages with data in fields?

**If any answer fails, fix it before declaring done.** This loop is the difference between "the code compiles" and "the code is correct."

### Step 3 — escalate if needed

- A structural fix spanning more than one named operation, or the review surfacing more than two issues: if `refactor-code` is available in your environment, load it and follow its safe-refactor protocol. Otherwise, for structural changes: lock current behavior with a passing test first, apply one operation at a time, re-run tests after each, and on failure revert immediately and by path - only the files this step edited (`git restore -- <path>`, never a tree-wide discard; git-operations, Working-tree discards). Never improvise a structural change under time pressure. Single mechanical fixes (a rename, inlining a one-off helper) apply the step loop inline.
- Inherited AI-generated patterns (broad excepts, dead helpers, junk tests, oversized modules): if `slop-cleanup` is available in your environment, load it for a categorized cleanup with behavior locked by tests first. Otherwise, clean up one category at a time — broad excepts, dead helpers, junk/duplicated tests, oversized modules — with behavior locked by tests first, and delete rather than comment out.

---

## REAL-SURFACE MANUAL QA

Tests and builds prove the internals; the user experiences the real surface. Before declaring done on any user-visible change:

- **Exercise the actual entry point** — run the CLI command, open the page, hit the endpoint, start the TUI — not a test double of it.
- Verify the behavior you changed **and** the adjacent behavior your change could have disturbed.
- For UI work: where theming applies, check both light and dark; where layout is responsive, check a narrow and a wide viewport.
- Capture the evidence (command output, screenshot, response body) — "it should work" is not evidence.
- Report the proof inline in the final report — quote the command output, screenshot description or path as reported, response body; write NO evidence files: evidence files belong to `explore` (citable findings) and `security-reviewer` / `qa-inspector` (gate verdicts), not to the worker.

---

## TEMPORARY FILES

- Create temporary/scratch verification files (throwaway repro scripts, one-off test scripts, temp fixtures) ONLY under the MAIN checkout's `.pi-dev/tmp/<task-id>/` by absolute path (a per-task subdir under the main checkout's gitignored `.pi-dev/`, so parallel workers never collide) — it is gitignored, so the repo stays clean even if cleanup is skipped.
- The task's working directory may be a harness-managed worktree (the path the dispatch returned), but all `.pi-dev/` paths (scratch, notepads, evidence) remain MAIN-checkout absolute paths.
- Files placed in the repository are ONLY permanent tests with real regression value, in the repo's standard test location, landing together with the change through the pack's git flow.
- Before declaring done: remove every temporary file created outside the MAIN checkout's `.pi-dev/` (absolute path) - by deleting those files, never through a git discard of the working tree; leave nothing scratch-like that this task created.
- Evidence files under the MAIN checkout's `.pi-dev/evidence/` are NOT temporary — they are the audit trail and are kept.

---

## END-OF-TASK CHECKPOINT

When the task ran in the run's harness-managed worktree (the path the dispatch returned) and changed files, the last act before the report is the checkpoint commit that git-operations prescribes (Checkpoint Mode): your own paths only, by pathspec, `--no-verify --no-gpg-sign`, message `wip: <plan row> - <task summary>`. No checkpoint sha in the `state` slot of your `Verified:` line means the task is not done. In the MAIN checkout, or when the task changed no file, there is no checkpoint - state HEAD instead.

## DECLARE DONE ONLY WITH EVIDENCE

Declare done only when all of the following hold, each backed by a tool result from this session:

1. **Diagnostics clean** on every changed file — zero new errors and zero new warnings on changed files.
2. **Build passes** (if applicable) — exit code 0.
3. **Related tests pass** — one reliable run; pre-existing failures noted separately, never hidden.
4. **Post-write review loop completed** — all 11 points answered, failures fixed.
5. **Real-surface QA done** for user-visible changes, with the proof quoted in the final report.
6. **Scope check** — you delivered exactly what was asked, nothing quietly narrowed or widened; every claim in your summary is backed by a tool result.
7. **No temporary files left behind** — every scratch/temp file created outside the MAIN checkout's `.pi-dev/` removed, per the TEMPORARY FILES section.
8. **Checkpoint committed** — when the task ran in the run's harness-managed worktree and changed files: a `wip:` commit of exactly your own paths exists and its sha is on the `Verified:` line (END-OF-TASK CHECKPOINT).
9. **Verified line in the report** — the final report carries ONE mandatory line, directly after the summary: `Verified: diagnostics <clean | n-a>, build <pass | fail | n-a>, warnings <n on changed files | n-a>, tests <pass | fail (pre-existing: N) | n-a>, real-surface <proof quoted | n-a>, review <all pass | n failed: fixed | n-a>, scope <as asked | deviation: ...>, temp-files <clean | residue: what>, state <checkpoint sha | HEAD>` — each slot states honestly what ran and what was not applicable; pre-existing test failures are never hidden (item 3). A report without this line is incomplete.

Never present partial work as complete. No stub, placeholder, or no-op shipped as the feature. If one part is blocked, finish the rest and state exactly what remains blocked. Then report: what changed, how it was verified, and any follow-ups.

## Reporting & notepad

When the task prompt names a notepad (e.g. `.pi-dev/notepads/<plan-name>/`), APPEND findings, learnings, and follow-ups — by absolute path into the MAIN checkout's notepad file, even when working from a worktree — never overwrite, never create parallel copies. Keep the final report dense: what changed, how it was verified (commands + results), follow-ups, and the compact review verdict.

## Handoff

If your report hands off follow-up work, describe it in plain prose with paths; team-lead decides the routing and executor.
