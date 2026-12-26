# AGENTS.md

## What this repo is

Installable OpenCode pack: 10 agents in `agents/*.md` plus 25 skills in `skills/<name>/SKILL.md`, installed into
the OpenCode config dir by `install.sh`. Verification tooling: `scripts/validate-pack.sh` (structure) and
`scripts/test-install.sh` (installer lifecycle), both also run by CI in `.github/workflows/pack-validation.yml`.

| Agent (`agents/*.md`) | Mode | Skill (`skills/*/SKILL.md`) |
|---|---|---|
| `planner` | primary | `plan-work` |
| `team-lead` | primary | `lead-work` |
| `discuss` | all | `discuss-work` |
| `security-reviewer` | all | `security-review` |
| `explore` | subagent | `research-topic` |
| `worker` | subagent | `execute-work` (+ `git-operations`) |
| `architect` | subagent | `architect-work` |
| `plan-reviewer` | subagent | `review-plan` |
| `code-reviewer` | subagent | `review-code` |
| `qa-inspector` | subagent | `qa-inspect` |

Primary agents are `planner` and `team-lead` — select one as the active agent; neither is spawnable. `mode: all`
agents are `discuss` and `security-reviewer` — user-selectable and spawnable (team-lead's allowlist includes
both; `security-reviewer` only ever runs on the user's explicit request). The rest are subagents (`@worker`, …).

The other **15** skills have no agent of their own: `git-operations` (the worker's second skill, loaded before
any Git operation beyond read-only inspection), `grill-me` (the `discuss` agent's trigger skill — loaded when a
message uses "grill", «прогриллить», or «прожарить» in any word form; runs grill question rounds until the
frontier is empty), `write-issue` and `write-note` (the `discuss` agent's exit skills — loaded only on the
user's request through `discuss-work`) and 11 companions the worker loads on demand as
`skills/execute-work/SKILL.md` directs (its activation list, the Phase 0 `code-idiom` load, the post-write
`slop-cleanup` step) — `code-idiom`, `refactor-code`, `refactoring`, `slop-cleanup`, `backend-engineering`,
`backend-api-design`, `database-engineering`, `frontend-engineering`, `performance-optimization`,
`technical-documentation`, `technical-writing`.

## Consistency invariant

Adding, renaming, or removing an agent or skill must touch every place that encodes the roster:

1. `agents/<name>.md` — frontmatter `description`, `mode`, `variant`, `permission`.
2. `skills/<name>/SKILL.md` — frontmatter `name` (must equal the directory).
3. `opencode.jsonc.snippet` — the `agent.<name>` entry plus the matching `skills.paths` entry.
4. `scripts/validate-pack.sh` — the exact-values `expected` table (each agent's mode, variant, task allowlist,
   edit rule) and the 10/25 count assertions.
5. `install.sh` / `uninstall.sh` — no lean-pack name lists: the installer globs `agents/*.md` and `skills/*` and
   records a manifest; the uninstaller removes exactly that manifest. Only `--purge-foundation-ai` hardcodes names.
6. `README.md` and this file — the tables and quoted descriptions.
7. `SOURCE_MANIFEST.md` — the inventory rows for `source-snapshot/`.

## Agent file structure

Each `agents/<name>.md` is deliberately minimal — frontmatter, a 1–2 sentence role paragraph, and a
`## First action` section mandating that the agent load its skill first and follow it for the entire turn. All
procedural discipline (gates, routing rules, delegation templates, verification bars) lives ONLY in the paired
`skills/<name>/SKILL.md`; a rule duplicated into an agent file drifts, so never copy instruction sections there.

The `permission` block is role separation enforced technically, not just by prompt. Every agent sets
`skill: allow`, `bash: allow`, and `task: {"*": deny}`, then adds exactly its allowlist:

| Agent | mode | variant | task allowlist (beyond `"*": deny`) | edit rule |
|---|---|---|---|---|
| `planner` | primary | high | `explore`, `architect`, `plan-reviewer` | `.opencode/plans/**` only |
| `team-lead` | primary | high | `explore`, `worker`, `code-reviewer`, `qa-inspector`, `security-reviewer` | `.opencode/**` |
| `discuss` | all | high | `explore`, `code-reviewer` | `.opencode/evidence/discuss/**` only |
| `security-reviewer` | all | low | — | `.opencode/evidence/**`, `.opencode/tmp/**` |
| `explore` | subagent | low | — | `.opencode/evidence/**` only |
| `worker` | subagent | low | — | `allow` (implements; owns Git ops) |
| `architect` | subagent | high | — | `.opencode/evidence/**` only |
| `plan-reviewer` | subagent | high | — | `deny` |
| `code-reviewer` | subagent | low | — | `deny` |
| `qa-inspector` | subagent | low | — | `.opencode/evidence/**`, `.opencode/tmp/**` |

Rationale: reviewers cannot edit (`edit: deny` on `plan-reviewer` and `code-reviewer`); each primary spawns only
its allowlist; `worker` alone has unrestricted `edit` and runs Git operations (via `git-operations`). `variant`
(per-agent frontmatter) is `high` for judgment-heavy roles, `low` for the rest.

## Install / verify

```bash
bash -n install.sh uninstall.sh                # shell syntax
python3 -m json.tool opencode.jsonc.snippet    # snippet is pure JSON
bash scripts/validate-pack.sh                  # structure (needs python3+PyYAML, git)
bash scripts/test-install.sh                   # installer lifecycle (self-sandboxing)
```

Installer flags: `--yes` (skip the interactive prompt) and `--config-dir PATH` (also `--config-dir=PATH`; a
leading `~` expands to `$HOME`; default `~/.config/opencode`). Uninstaller flags: the same two plus
`--purge-foundation-ai` (fallback cleanup of the previous pack's leftovers, accepted at most once). Unknown
flags or empty values exit 2 before anything happens; both scripts refuse to run when `HOME` is unset and no
`--config-dir` was given.

Installer behavior (verified against `install.sh`, echoed by the tests): staged, transactional install —
collision-checked and staged before anything moves; unowned existing paths abort; previously owned paths are
backed up under `<config-dir>/.opencode-subagents-state/`; any failure rolls the config dir back to its exact
pre-install state. The installer is fully hands-off about the config: it never reads or writes `opencode.jsonc`
(no python3 dependency) and instead copies `opencode.jsonc.snippet` to
`<config-dir>/.opencode-subagents-state/snippet.json` for the user to merge manually (agent entries under
`agent` and a `skills.paths` union).

Uninstaller behavior: normal mode removes exactly the manifest-listed paths, restores previously existing
originals from the recorded backup, preserves current installed files (including local edits) under
`.opencode-subagents-state/uninstalled-current/`, and never touches the config (entries the user merged from
the snippet are removed manually; the snippet reference stays in the state dir).
`--purge-foundation-ai` removes the previous pack's files and config keys by
exact name — leaving its state dir, backups, shared-name skills, and everything else in place — with its own
backup and rollback.

Tests MUST only use disposable `--config-dir` targets — never the real config. `scripts/test-install.sh`
already sandboxes `HOME`; ad-hoc runs should pass an explicit throwaway `--config-dir`.

## Repo conventions

- Plan artifacts live under the project's gitignored `.opencode/plans/**` (final plans at
  `.opencode/plans/<name>.md`, drafts under `.opencode/plans/drafts/`); only `planner` writes there. Evidence
  lives under `.opencode/evidence/<plan-name-or-task-slug>/` (one file per run, written by `explore`,
  `architect`, `discuss`, `qa-inspector`, `security-reviewer`; the worker quotes proof inline), scratch under
  `.opencode/tmp/**`, notepads under `.opencode/notepads/` — all gitignored, always in the main checkout.
  Worktrees live under `.worktrees/`. The branch flow is two-stage: the working branch `wt/<name>` in
  `.worktrees/<name>` holds the worker's `wip:` checkpoints and is never pushed; at landing the final branch
  `<type>/<description>` (Conventional Branch — type from the issue label: `feat`→`feat`, `bug`→`fix`,
  `chore`→`chore`; a kebab-case slug of the issue title, no scope and no issue number; a missing or ambiguous
  label means one question to the user) is created from `main` and receives the single squash commit
  `<type>(<scope>): <description>` with one `Closes #<issue-id>` line per issue (Conventional Commits). Pushing
  the final branch and opening a pull request to `main` happen only when the user asks (PR title = commit
  subject, PR body = commit body); with no forge integration in the session, the compare URL is reported
  instead.
- `source-snapshot/` is the byte-for-byte upstream reference, never edited; adaptations live in `skills/` and
  agent frontmatter, tracked in `SOURCE_MANIFEST.md` / `SOURCE_AUDIT.md`.
- Installer changes must preserve unowned user files, support rollback, and be tested with disposable config
  dirs; never silently rewrite a user's active `opencode.jsonc`. Keep `opencode.jsonc.snippet` pure JSON so
  `python3 -m json.tool` keeps passing.
