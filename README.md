# OpenCode Subagents Pack

A self-contained pack for [OpenCode](https://opencode.ai) that adds ten
focused agents and 25 skills. The pack only registers agents and skills — it
does not modify anything else in your config, and nothing auto-runs. Every
plan and every code change stays under your explicit control.

Requires OpenCode **1.19.x** (the V1 configuration and Task tool — not
OpenCode 2.x syntax). See `OPENCODE_1_19_COMPATIBILITY.md` for the exact
contract.

## How the pack is used

Three flows, all started by you:

1. **A complex task.** Select `planner` and describe the goal. It researches
   via `explore`, consults `architect` for complex designs, and writes ONE
   decision-complete plan to `.opencode/plans/<name>.md` in your project.
   Every plan gets a mandatory `plan-reviewer` audit before handoff. Then
   **you** switch to `team-lead`, which runs the plan by delegating to
   `worker` and verifying every claim by reading — it never runs tests or
   QA itself.
2. **A small fix.** Select `team-lead` directly — no plan needed. It
   delegates the work to `worker` and checks what comes back against what
   it asked for — by reading, never by running tests or QA scripts itself;
   `code-reviewer` and `qa-inspector` run only when you ask for them. Each
   finished task is saved as a `wip:` checkpoint commit inside the run's
   worktree; the single clean commit happens only when you ask, as a separate
   `worker` Git task that squash-merges the run's work — never
   automatically.
3. **Thinking.** Select `discuss` to talk through a proposed change — a
   feature, a bug, a refactor, a chore — or pressure-test an idea (it
   grounds the debate via `@explore` and `@code-reviewer` and never edits
   project files), then hand the outcome to `planner`; only when you ask,
   it also files a tracker issue (`write-issue`) or saves the discussion
   as a note (`write-note`).

`code-reviewer`, `qa-inspector`, and `security-reviewer` run strictly on
demand: invoke them directly (`@code-reviewer`, `@qa-inspector`, or the
selectable `security-reviewer`) or ask `team-lead` to dispatch them —
team-lead never dispatches them on its own initiative. Inside a team-lead
flow a requested gate's verdict gates the commit: review blockers, QA
`FAIL`s, and Critical/High security findings block it; Medium security
findings need a fix or your explicit risk acceptance.

## Agents

| Agent | Mode | Variant | Description (exact frontmatter text) |
|---|---|---|---|
| `planner` | primary | high | "Planner: the pack's planner - turns a request into ONE brief, decision-complete work plan: bounded size, dependency-annotated task rows, resolved defaults recorded in the plan, acceptance criteria the executor can run. Explores before asking, delegates research to explore only, consults architect for complex designs, never dispatches worker, never implements, never starts execution. Runs a mandatory plan-reviewer audit of the written plan before handoff. Use for planning, designing, or breaking down work." |
| `team-lead` | primary | high | "Team Lead: orchestrates execution of a plan or direct task by delegating everything. Loads the lead-work skill first, routes unclear topics to explore and ready work to worker, verifies every claim, dispatches @code-reviewer, @qa-inspector, and @security-reviewer only when you ask, never writes code. Use for running a plan, coordinating waves, or driving work to completion." |
| `discuss` | all | high | "Discuss: a discussion partner that debates any proposed change - a feature, a bug, a refactor, a chore - grounds the dialogue in facts via @explore and @code-reviewer, critiques constructively, and exits, only on request, through write-issue (a tracker issue) or write-note (the discussion ledger), or hands converged outcomes to planner or team-lead. Never edits project files, never builds plans. Use for talking through a change, weighing alternatives, or pressure-testing an idea before planning." |
| `security-reviewer` | all | low | "Security reviewer: independent, on-demand security review of a change, branch, or module - threat modeling and evidence-backed findings by severity, never fixes code and never accepts risk. Runs only when the user asks: select it directly, or ask team-lead to dispatch it before a commit. Loads the security-review skill first." |
| `explore` | subagent | low | "Explore: investigates a topic across code, docs, and the web with an evidence-first stance. Cites every claim, returns numbered concise findings. Use for research, fact-finding, or grounding decisions." |
| `worker` | subagent | low | "Worker: implements delegated tasks, owns the pack's Git operations, and verifies before declaring done. Loads the execute-work discipline first, then writes code, runs diagnostics/build/tests, and reports with evidence; loads git-operations before any Git operation (end-of-task wip checkpoint in the run's worktree, squash-merge landing, safe path-scoped reverts, history search, worktree lifecycle). Use for any delegated implementation or Git work." |
| `architect` | subagent | high | "Architect: designs the architecture for complex work - a new feature spanning multiple components, a whole project from zero, or server/infrastructure changes. Consulted by the planner; analyzes constraints and non-functional requirements, weighs alternatives with trade-offs, records key decisions, risks, and rollout/operations considerations, and writes ONE architecture evidence file under .opencode/evidence/. Read-only to product code: never writes code, never writes plan task rows. Use for 'design the architecture', 'спроектируй архитектуру', or when the planner hands off a complex design." |
| `plan-reviewer` | subagent | high | "Plan reviewer: reviews draft work plans for executability and valid references. Loads the review-plan skill first, performs Momus + Metis review, returns blockers and notes. Never rewrites plans - returns blockers instead, even on request." |
| `code-reviewer` | subagent | low | "Code reviewer: reviews diffs and completed changes for correctness, quality, and plan fidelity. Loads the review-code skill first, classifies the work type, checks blockers vs notes, returns comments or approval. Never fixes code itself." |
| `qa-inspector` | subagent | low | "QA inspector: executes the plan's QA scenarios on request - COMMAND scenarios as real commands, READ scenarios as mechanically checked prose assertions - saves evidence under .opencode/evidence/<plan-name-or-task-slug>/, and returns per-scenario PASS/FAIL with an ALL PASS / N FAILED summary. Read-only to product code. Never fixes code itself. Use for 'run QA', 'QA gate', or 'прогонить QA-сценарии' requests - directly, or via team-lead before a commit, after code-reviewer approval when a review was requested too." |

Select a primary or `mode: all` agent as the active agent before typing your
message; subagents are spawned by the primaries, or invoked directly with
`@worker`, `@explore`, and so on.

## Skills

Each agent loads one paired skill on first action; the rest are loaded on
demand — by the worker via its skills, and by the `discuss` agent via
`discuss-work`:

- Paired (10): `plan-work` (planner), `lead-work` (team-lead),
  `discuss-work` (discuss), `security-review` (security-reviewer),
  `research-topic` (explore), `execute-work` (worker), `architect-work`
  (architect), `review-plan` (plan-reviewer), `review-code` (code-reviewer),
  `qa-inspect` (qa-inspector).
- Worker's second skill: `git-operations` — loaded before any Git operation.
- Discuss's trigger skill: `grill-me` — the `discuss` agent loads it when a
  message uses "grill", «прогриллить», or «прожарить» (any word form), and
  runs the grill session's question rounds until the frontier is empty.
- Discuss's exit skills: `write-issue`, `write-note` — loaded only on the
  user's request.
- Companion (11), loaded on demand per the activation list in `execute-work`:
  `code-idiom`, `refactor-code`, `refactoring`, `slop-cleanup`,
  `backend-engineering`, `backend-api-design`, `database-engineering`,
  `frontend-engineering`, `performance-optimization`,
  `technical-documentation`, `technical-writing`.

## Install

```bash
./install.sh --yes
```

Drop `--yes` for the interactive confirmation prompt. Everything installs
into `~/.config/opencode` by default; pass `--config-dir <path>` (also
`--config-dir=<path>`; a leading `~` expands to `$HOME`) to target another
config directory. The uninstaller accepts the same flags.

What the installer does:

- Copies the 10 agent files to `<config-dir>/agents/` and the 25 skill
  directories to `<config-dir>/skills/` (transactionally: collision-checked,
  staged, backed up, and rolled back completely on any failure).
- Copies `opencode.jsonc.snippet` to
  `<config-dir>/.opencode-subagents-state/snippet.json` for reference. Your
  `opencode.jsonc` is never read or written: merge the snippet's `agent`
  entries and `skills.paths` into it manually, then restart OpenCode.

## Coming from Foundation AI

Preferred: check out the old Foundation AI branch and run **its own**
uninstaller against your config directory — it knows exactly what it
installed.

Fallback (no old state available):

```bash
./uninstall.sh --purge-foundation-ai --yes
```

This removes, by exact name only: the old pack's agent files and their
`agent.<name>` config entries; its three Foundation-only skill directories
(`plan-validation`, `project-management`, `security-advisory`) and their
`skills.paths` entries; the `foundation-ai/` directory's `.md` reference
files and `opencode.jsonc.fragment` (those two directories are removed only
if now empty); and `default_agent` when it names an old-pack agent. It
leaves alone: the old `.foundation-ai-state/` backup directory, `*.bak` and
backup files, shared-name skill directories such as `lead-work`, the
`subagent_depth` key, and everything else you own. Removed items and the pre-edit
config are backed up under `.opencode-subagents-state/purge-<timestamp>/`,
and a mid-purge failure rolls everything back.

## Coming from the earlier main pack

Just install — the names you know are still there, with two changes:
`git-master` is replaced by `worker` + `git-operations` (the worker now owns
Git operations), and `plan` is renamed to `planner`. Per-agent and top-level
`"model"` keys you set by hand in your config are never touched by the
installer or uninstaller.

## Uninstall

```bash
./uninstall.sh --yes
```

Add the same `--config-dir <path>` if you installed to an alternative
directory. The uninstaller is the exact inverse of the installer: it removes
only the manifest-listed agent files and skill directories (restoring any
previously existing originals from the recorded backup) and preserves your
locally edited copies under `.opencode-subagents-state/uninstalled-current/`.
Your `opencode.jsonc` is never modified: entries you merged from the snippet
are removed manually (the snippet reference stays in the state dir for that).

## Development

Verify from the repository root:

```bash
bash -n install.sh uninstall.sh
python3 -m json.tool opencode.jsonc.snippet
bash scripts/validate-pack.sh      # needs python3 with PyYAML, and git
bash scripts/test-install.sh       # installer/uninstaller lifecycle and safety tests
```

CI (`.github/workflows/pack-validation.yml`) runs the validator and installer
tests on Ubuntu and macOS, plus a pinned OpenCode 1.19.0 CLI smoke test
(download, install, agent discovery, resolved-config checks — CI-only; it
needs the GitHub runner). Repo conventions, the permission model, and the
roster consistency invariant are documented in `AGENTS.md`.

## Changes vs the upstream snapshot

The active pack is derived from the upstream tree preserved under
`source-snapshot/` (inventory: `SOURCE_MANIFEST.md`). Skills were kept
verbatim where possible, adapted where the roster changed, and extended with
new task-scoped disciplines, the `discuss` exit skills (`write-issue`,
`write-note`), plus the `grill-me` port (upstream: Matt Pocock's
`grilling`); agents gained explicit frontmatter permission
blocks and the installer/uninstaller were hardened. The per-file breakdown —
unchanged / adapted / new, with what changed — is in `SOURCE_AUDIT.md`.
