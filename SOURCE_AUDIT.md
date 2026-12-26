# Lean pack — source audit

Date: 2026-12-06
Repository: `tormozzg/opencode-agents`
Source commit: `85edc5cd01bb8c60d98e08cf696456eea502667f`
Source ref: `main` (immutable; preserved byte-for-byte under `source-snapshot/`)
Working branch: `lean-pack/v1.1`

## 1. Source integrity and inventory

- The upstream tree at the pinned commit contains 29 tracked files: 10 agent definitions, 13 skills, installer, uninstaller, OpenCode registration snippet, README, AGENTS.md, and `.gitignore`.
- All snapshot files are preserved byte-for-byte under `source-snapshot/` and verified against the Git blob SHAs and byte sizes recorded in `SOURCE_MANIFEST.md` by `scripts/validate-pack.sh`.
- One inventory row intentionally differs from the upstream tree at the pinned commit: the captured `skills/review-code/SKILL.md` was re-synced after capture (its YAML `description` was rewrapped as a folded block scalar without changing the text); its row records the re-synced blob.

## 2. Upstream behavior that survives migration

- Planning: sticky plan-only discipline, explore-delegated research, architecture consult on complex work, two-filter question policy, decision-complete plan with task-row grammar, mandatory independent plan review, stop rules.
- Implementation: delegated execution via structured dispatch prompts, wave parallelization, claim verification, pre-write language gate, scenario contract, act/verify/inspect loop, mandatory post-write review, real-surface QA, evidence-based completion.
- Independent gates: read-only diff review with blocker-vs-note verdicts; frozen-scenario QA execution with per-scenario PASS/FAIL and evidence files; discussion mode with fact-finding dispatches and user-owned decisions.
- Git safety: no destructive Git operation without an explicit ask; atomic commits; history-search and rebase golden rules; shared-history protection.

## 3. Upstream installer risks and their resolution

The upstream installer's risks, as identified at audit time, are all addressed in this pack's installers:

1. Unbacked overwrite of same-named destinations → staged install with backups of previously owned paths and refusal to touch unowned paths.
2. Overwritten agent files without per-file backup → same staging/backup mechanism, manifest-recorded.
3. Non-transactional merge → resolved by removing the merge entirely: the installer is hands-off about the config (the snippet is copied into the state dir for the user to merge manually).
4. No rollback of copied files on merge failure → with no merge step there is nothing to roll back beyond the staged files; the full rollback trap still covers files and state.
5. Uninstall assuming pack ownership of names → manifest-driven removal, restore of pre-existing originals, preservation of locally edited copies; the config is never touched (manual cleanup, snippet reference kept).
6. Hardcoded name lists drifting from docs → no lean-pack name lists in the installers (installer globs `agents/*.md` and `skills/*` and records a manifest); only the `--purge-foundation-ai` fallback keeps an exact-name list, naming the previous pack's files.

## 4. The active pack vs the snapshot

### Skills (25 active, 13 in snapshot)

**Unchanged from snapshot (1)** — byte-identical (verified with `cmp` against `source-snapshot/`):
`code-idiom`.

**Adapted from snapshot (11)** — what changed:

- `plan-work`: renamed references `plan` → `planner` throughout (frontmatter description and identity); plan artifacts moved from the snapshot's open-ended plan-directory wording to the project's `.opencode/plans/` (final plans and drafts, with an explicit create-and-verify rule); executor vocabulary updated — the worker is the default executor for implementation and Git operations; reviewer notes never trigger a revision on the planner's own initiative (on `[OKAY]` the plan is handed off as reviewed; the handoff sorts the notes into cosmetic / affects-verification / scope-question with a recommended handling each, attaches a ready-to-apply plan patch for the latter two, and applies approved patches only on the user's explicit yes as one revision cycle); the revise-and-re-review loop is capped at three rounds; the plan references only a `proposed`/`accepted` architecture doc - a `draft` one is an interrupted consult that the planner re-dispatches `architect` to resume (2026-12-24).
- `lead-work`: start gate extended to three modes (adds review-only mode); plan path is the project's `.opencode/plans/<plan-name>.md`; completion routes the landing to the worker via a separate Git task loading `git-operations` (no dedicated git agent) - a squash-merge landing addressed by the reviewed sha, once per candidate, after the requested gates; every task ends with a `wip:` checkpoint that the lead confirms by sha after each wave; executor vocabulary updated; the review, QA, and security gates are on demand only - dispatched solely on the user's explicit request, once per frozen candidate when requested; direct tasks bundling several small items are one candidate; team-lead is never an executor - it runs nothing itself beyond a closed list (reading, read-only Git inspection, the todo ledger, session-worktree creation), so no build/test/lint/`Verify:` command and no QA script or scenario is ever run by the lead, whose verification is read-only (report and diff against the request) while every QA run belongs to `qa-inspector`; the completion landing re-targeted to a final branch `<type>/<description>` created from `main` (Conventional Branch naming from the issue label and title; missing label asks the user once) with a Conventional Commits subject carrying an optional scope and a `Closes #<issue-id>` footer, plus a request-only publish step (push the final branch, open the pull request to `main`, compare URL reported when no forge integration) (2026-12-26).
- `execute-work`: adds the "Companion and task-specific skills" activation list (nine companions plus `git-operations`; `code-idiom` stays at its Phase 0 load and `slop-cleanup` at the post-write review step); commit flow changed — the worker makes one `wip:` checkpoint commit per completed task in the run's worktree (own paths only, by pathspec, without hooks or signing) and the single landing commit belongs to a separate Git task; reverts are path-scoped to the task's own files, never tree-wide; LOC measurement bands reworded from verdicts to review signals; 11-point review items reworded (cohesion-driven, non-mechanical inlining/renaming); evidence-file rule now names `security-reviewer` alongside `qa-inspector` for gate verdicts.
- `qa-inspect`: added FAIL failure classes (`IMPLEMENTATION_FAILURE`, `PLAN_DEFECT`, `ENVIRONMENT_BLOCKER`, `TEST_EXECUTION_ERROR`) and repeatability rules (preserve every attempt and its output; no silent retries or best-run selection); scratch cleanup is by deleting files, never a git discard; description rewrapped.
- `research-topic`: stance reworked from "evidence-demander" (hostile framing) to "evidence-first" — claims are hypotheses to verify, unverified claims are labeled as such; description updated to match; the evidence file is a durable draft written as you go (2026-12-23) - opened before the first wave with a self-describing `Status: draft` line and the TASK, extended after every wave, and set to `complete` at the end; an interrupted run's draft is resumed in place by the next dispatch of the same TASK instead of being restarted or replaced by a new file.
- `review-code`: plan path under `.opencode/plans/`; expanded checklist — intent-and-scope first, deeper correctness coverage (failure paths, idempotency, N+1/unbounded work), security check cross-references the on-demand `security-reviewer`, data-and-migrations check, ~400-changed-line review-depth guidance with explicit disclosure; no agent spawning; verification status-line vocabulary expanded (`pass`/`fail`/`partial`/`blocked`/`n-a` with reasons).
- `review-plan`: plan path under `.opencode/plans/`; executor vocabulary updated; `plan` → `planner` reference; notes disposition made explicit — a note is never a revision trigger, and the `[OKAY]` report carries a `Next` line telling the planner to hand off without edits; three verification-soundness blocker classes added as a closed check (vacuous or wrong-checkout `Verify:`/QA, unconfined destructive operation, undeclared scenario dependency) (2026-12-24).
- `discuss-work`: `plan` → `planner` (description, routing, ledger rules — since moved to `write-note`); the never-dispatch list drops the git agent and adds `security-reviewer`; the discussion conductor extended with the exit skills — two exit skills (`write-issue`, `write-note`) that the conductor loads only on the user's request, a start gate of four modes (discussion topic, directive, status/opinion question, issue or note request), and the ledger section renamed to `## Note (on demand)` (2026-12-26); the start gate's issue-request mode extended - a request for several issues, or to split the discussed work into issues, is an issue request (converge first on the split: which issues, what each covers, the edges), not a directive to `planner`, and the hard boundary now allows one or more issues plus the dependency edges `write-issue`'s Powers allow (2026-12-26).
- `architect-work`: `plan` → `planner` (identity and dispatch description); the doc is a durable draft written as you go (2026-12-23) - created before step 1 with `Status: draft`, extended after every step with the step counter in its `Status` line, and set to `proposed` only at the end of step 6; an interrupted run's `draft` is resumed in place by the next dispatch - the one exception to the never-edit-an-earlier-doc rule - instead of being restarted or superseded.
- `refactor-code`: step-loop reverts are path-scoped (the files the step edited, never a tree-wide discard); the old "never stages or commits" rule now defers to the end-of-task `wip:` checkpoint of `git-operations`.
- `slop-cleanup`: a reverted cleanup pass is reverted by path, never tree-wide.

**New in this pack (13)** — and where they were ported from:

- `grill-me`: ported from upstream `skills/productivity/grilling/SKILL.md` at https://github.com/mattpocock/skills, commit `1fffdf0c54d934d4cde43044cdf7477ec5284dfd` (MIT, © Matt Pocock) (2026-12-26) - the `discuss` agent's trigger skill, loaded when a message uses "grill", «прогриллить», or «прожарить» in any word form; three changes only: frontmatter `name: grill-me` with a description naming `discuss` and the trigger list, and the fact-finding sentence dispatches the `explore` sub-agent (a fresh context window) instead of a generic sub-agent; everything else verbatim; `discuss-work` routes the triggers at its start gate and exempts grill rounds from its converge-or-fork rule.
- `git-operations`: replaces the snapshot's git skill; ported and adapted from `source-snapshot/skills/git-master/SKILL.md` — no longer a dispatchable agent's skill (the worker's own skill), with the ask-gate rewritten around two commit kinds - the per-task `wip:` checkpoint (Checkpoint Mode) and the single squash-merge landing (Landing) - plus new "Worktree operations", "Exact-candidate commit check", and "Working-tree discards in a shared worktree" sections; landing re-targeted to the final branch `<type>/<description>` created from `main` (stop-and-ask when it already exists), commit template extended with an optional `(<scope>)` and an optional `Closes #<issue-id>` footer, and a request-only "Publish (push + pull request)" section added under the standing push rule (2026-12-26).
- `security-review`: ported from the previous Foundation AI pack's skill of the same name and re-targeted to an on-demand `security-reviewer`: the mandatory risk triggers became a coverage guide (the review runs only when the user asks), reporting goes to team-lead or the user, commit-gate semantics (Critical/High block, Medium needs a fix or explicit risk acceptance) are stated for delegated runs, and fixes are implemented by the worker.
- Eight task-scoped companion skills ported from the previous Foundation AI pack, with Foundation role names removed (generic "task-scoped"/worker phrasing, escalation routed to team-lead, integration sections dropped): `backend-engineering`, `backend-api-design`, `database-engineering`, `frontend-engineering`, `performance-optimization`, `refactoring`, `technical-documentation`, `technical-writing`.
- `write-issue`: new in this pack — the `discuss` agent's exit skill: on the user's explicit request, turns the converged discussion outcome into a tracker issue; loaded only through `discuss-work` (2026-12-26); batch mode added - one issue request maps to a set of 1..N issues plus 0..M dependency edges, the default N=1/M=0, several issues only on the user's explicit request (no self-initiated split); one preview (every draft, then the edge list) and one confirmation; creation in dependency order, stop at the first failed creation, created issues never deleted; the dependency power opens only for edges - add an edge when at least one of its two issues was created in the session, remove an edge added in the session, everything else in the tracker stays forbidden (2026-12-26).
- `write-note`: new in this pack — the `discuss` agent's exit skill: on the user's explicit request, records the discussion outcome into the discussion ledger; loaded only through `discuss-work` (2026-12-26).

### Agents (10 active, 10 in snapshot)

- **Adapted from snapshot (8):** each of `explore`, `worker`, `architect`, `plan-reviewer`, `code-reviewer`, `qa-inspector`, `discuss`, `team-lead` gained an explicit V1 `permission` block (task wildcard-deny with allowlists, scoped edit rules, `skill: allow`, `bash: allow`) and description/identity updates: `explore` ("evidence-first" stance), `worker` (owns Git operations, loads `git-operations`), `team-lead` (on-demand gate phrasing, `security-reviewer` in its allowlist), `qa-inspector` (on-demand wording, COMMAND and READ scenario types), `architect` (`planner` references; identity-only role paragraph and a name-only First action index)/`discuss` (`planner` references).
- **`plan` → `planner` rename:** the snapshot's plan agent file is replaced by a new `planner` agent with `mode: primary`, an edit scope of `.opencode/plans/**` only, and a task allowlist of `explore`, `architect`, `plan-reviewer`. Its role paragraph is identity-only; the research-delegation and architect-consult rules live in `plan-work` alone.
- **`security-reviewer` new:** `mode: all`, runs only on the user's explicit request, writes only under `.opencode/evidence/**` and `.opencode/tmp/**`, dispatches no one.
- **`git-master` removed:** the Git-owner role is folded into `worker` with the `git-operations` skill; the worker makes a `wip:` checkpoint per completed task, and the single landing commit (a squash merge) happens only in a separate Git task, after the independent gates when the user requested them.

### Installer, uninstaller, snippet, docs

- `install.sh`: rewritten as the staged transactional installer described in §3 (hands-off about the config: `opencode.jsonc.snippet` is copied into the state dir for manual merging; no python3 dependency).
- `uninstall.sh`: rewritten as the manifest-driven uninstaller with a preservation archive and rollback (the config is never modified), plus the `--purge-foundation-ai` fallback for the previous pack's leftovers.
- `opencode.jsonc.snippet`: re-targeted to the 10-agent roster and 25 `skills.paths` entries; no `default_agent` or `subagent_depth`.
- `README.md`, `AGENTS.md`, `OPENCODE_1_19_COMPATIBILITY.md`, `SOURCE_AUDIT.md`: rewritten for the lean pack.

## 5. Verification status

- `bash scripts/validate-pack.sh` exits 0 (counts, frontmatter, exact permission tables, snippet mirror, stale-reference scan, snapshot integrity).
- `bash scripts/test-install.sh` exits 0 (fresh install/uninstall, hands-off config on install and uninstall, unparseable-config tolerance, collision and preflight refusal, injected-failure rollbacks, symlink refusals, sandboxed-HOME check, and six purge-mode scenarios).
- `.github/workflows/pack-validation.yml` runs both scripts on Ubuntu/macOS plus the pinned OpenCode 1.19.0 CLI smoke test (CI-only). The smoke test has not yet been executed for this roster; runtime enforcement of the delegation matrix remains to be observed (see `OPENCODE_1_19_COMPATIBILITY.md`).

## 6. The pi edition (`pi/`)

Removed 2026-12-25 (issue #2): the entire `pi/` subtree — the pi-harness edition mirror (pi-subagents agents, adapted skills, prompts, the `pi-dev-guard` extension, its own installer) — together with every reference to it in the root documentation; on machines where that edition is installed, its uninstaller remains runnable from any commit earlier than this change.
