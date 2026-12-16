# pi edition of the opencode-subagents pack

This `pi/` subtree is the same lean pack as the repo root, adapted to the
[pi coding agent](https://docs.pi.dev) (`pi`, npm `@earendil-works/pi-coding-agent`)
and the [pi-subagents](https://github.com/nicobailon/pi-subagents) extension.
Same 10 roles, same 22 skills, same discipline: planner and team-lead conduct,
worker implements and owns Git operations, the review, QA, and security gates
stay independent and run only when you ask, and every flow starts on your
explicit request.

What ships here:

- `agents/*.md` — 10 pi-subagents agent definitions: planner, team-lead,
  discuss, security-reviewer, explore, worker, architect, plan-reviewer,
  code-reviewer, qa-inspector.
- `skills/<name>/SKILL.md` — the same 22 skills as the root edition,
  re-targeted to pi's dispatch syntax and paths.
- `prompts/*.md` — 4 main-session templates: `/plan`, `/lead`, `/discuss`,
  `/security`.
- `extensions/pi-dev-guard/` — a guard extension that technically enforces
  each role's write scope.
- `settings.json` — the installer's settings-merge snippet (installs the
  pi-subagents extension as a package).
- `install.sh` / `uninstall.sh` — transactional installer and surgical
  uninstaller; `scripts/` holds the validator, the guard tests, and the
  installer tests.

## How it differs from the OpenCode edition

Roles, skills, and workflow rules are the same; the harness plumbing differs:

| Concern | OpenCode edition (repo root) | pi edition (this subtree) |
|---|---|---|
| Role separation | `permission` blocks in agent frontmatter | `tools` allowlists + `systemPromptMode: replace` + the `pi-dev-guard` extension blocking out-of-scope `edit`/`write` calls |
| Judgment budget | per-agent `variant` (high/low) | per-agent `thinking` level (low/high) |
| Delegation | OpenCode's Task tool (`subagent_type`) | the pi-subagents `subagent` tool: `subagent({agent, task})`; independent dispatches fan out in one `subagent({workflow: "parallel", args: {tasks: [...]}})` block |
| Worktree isolation | worker-managed `git worktree add` under `.worktrees/` | harness-managed: `worktree: true` on the dispatch; the harness allocates, journals, and cleans the worktree up |
| Runtime dirs | `.opencode/plans\|evidence\|tmp/` | `.pi-dev/plans\|evidence\|tmp/` |
| Static analysis | review-code always kicks off a Qodana scan first | conditional: the check runs only when a static-analysis channel is actually configured in the session; otherwise the report records `static analysis channel absent` |

## Requirements

- [pi](https://docs.pi.dev) itself: package `@earendil-works/pi-coding-agent`,
  binary `pi` (pi-subagents needs Pi 1.2.0 or newer; Node.js per pi's install
  docs).
- The pi-subagents extension — the installer adds it for you by merging
  `settings.json`; it is pinned to `npm:pi-subagents@0.90.0`.
- Web research (`explore`'s docs/web lanes) needs a web-access MCP — e.g.
  `pi install npm:pi-web-access` — if you want that lane; without one, explore
  degrades gracefully to code and locally fetchable docs and records which
  channel it used.

Two defaults are ours, not pi's, and both are one-line changes after install:

- `subagents.disableBuiltins` is currently `true`: pi-subagents' builtin
  agents (scout, researcher, worker, reviewer, oracle, ...) are disabled so
  only this pack's roster answers to dispatches. Flip it to `false` in
  `pi/settings.json` (or in the installed `<agent-dir>/settings.json`) to
  keep the builtins alongside the pack.
- The `npm:pi-subagents@0.90.0` pin: bump to 0.91 when it is released — 0.91's
  dispatch tool is much cheaper per request (pi-subagents measures ~440
  tokens/request before delegation on Claude, vs several thousand in 0.90).
  Change the version in `pi/settings.json` and reinstall; the merge matches
  the entry by source prefix and replaces it in place.

## Install

From the repo root:

```bash
bash pi/install.sh --yes
```

- Target: the pi agent directory — `~/.pi/agent` by default; override with
  `--agent-dir PATH` (also `--agent-dir=PATH`; a leading `~` expands to
  `$HOME`) or the `PI_CODING_AGENT_DIR` environment variable. Drop `--yes`
  for the interactive confirmation prompt.
- What lands where: 10 agent files to `<agent-dir>/agents/`, 4 prompts to
  `<agent-dir>/prompts/`, 22 skill directories to `<agent-dir>/skills/`, and
  the guard to `<agent-dir>/extensions/pi-dev-guard/`.
- Settings: `settings.json` is merged per-key into
  `<agent-dir>/settings.json` (created when absent). Your other keys —
  including foreign `packages` entries and other `subagents.*` keys —
  survive; an existing settings file is backed up to
  `<file>.backup-<timestamp>` first.
- Safety: every path is collision-checked and staged before anything moves;
  previously owned paths are backed up under
  `<agent-dir>/.pi-dev-pack-state/`; any failure (including the merge) rolls
  the agent dir back to its exact pre-install state.
- Restart pi afterwards — agents, prompts, and settings are read at startup.

## Uninstall

```bash
bash pi/uninstall.sh --yes
```

Same flags as the installer. It removes exactly the manifest-listed paths,
restores previously existing originals from the recorded backup, preserves
your current installed files (including local edits) under
`.pi-dev-pack-state/uninstalled-current/<timestamp>/`, and edits the settings
surgically: the pack's `packages` entry is removed by source match (foreign
entries stay) and `subagents.disableBuiltins` is deleted only if it still
equals what the pack wrote — a user-modified value is kept and reported.

## Using the pack

The four prompt templates start the flows in the main session; plain language
works too ("use worker to ...", "plan this", "run QA").

- `/plan <request>` — role takeover in the main session: act as the planner.
  Research is delegated to `explore` dispatches, `architect` is consulted for
  complex designs, ONE decision-complete plan is written under
  `.pi-dev/plans/<name>.md`, and the mandatory `plan-reviewer` audit runs
  before handoff. The planner never implements.
- `/lead <plan path or task>` — role takeover: act as the team-lead. All work
  is dispatched — `worker` implements, `explore` researches — and every claim
  is verified on return by reading — the lead never runs tests or QA scripts
  itself. `code-reviewer`, `qa-inspector`, and
  `security-reviewer` run only when you ask for them — never on the lead's
  own initiative. Each finished task is saved as a `wip:` checkpoint commit
  inside the run's worktree; the single clean commit happens only when you
  ask, as a separate worker Git task that squash-merges the run's work —
  never automatically.
- `/discuss <topic>` — role takeover: act as the discussion partner. Claims
  are grounded before opining, with `explore` and `code-reviewer` dispatched
  only as `discuss-work` directs; it never edits files and hands converged
  outcomes to `/plan` or `/lead`.
- `/security <target>` — dispatches the `security-reviewer` child and relays
  its report verbatim with severity findings. It runs only because you asked;
  no agent dispatches it on its own initiative.

Subagents (`explore`, `worker`, `architect`, `plan-reviewer`, `code-reviewer`,
`qa-inspector`, `security-reviewer`) are dispatched by the leads above; you
can also ask for them in plain language from the main session.

## Development

From the repo root:

```bash
bash pi/scripts/validate-pack.sh   # structure: counts, frontmatter contracts, description
                                   #   parity, settings, prompts, stale refs, guard test, bash -n
node pi/scripts/test-guard.mjs     # guard unit + real-git integration tests
bash pi/scripts/test-install.sh    # installer/uninstaller lifecycle tests (self-sandboxing)
bash -n pi/install.sh pi/uninstall.sh
```

The `pi-dev-guard` extension enforces write scopes for pack agents only. It
recognizes a pack agent by the `You are the **<role>**` identity line in its
system prompt, maps the role to an allowed scope set (`.pi-dev/plans/**` for
planner, `.pi-dev/**` for team-lead, evidence/tmp scopes for the evidence
writers, no writes at all for the reviewers and discuss, unrestricted for
worker), and blocks out-of-scope `edit`/`write` calls relative to the main
repo root — resolved from the git common dir, so harness-managed worktrees
are handled. Its limits, by design: bash writes (`echo >`, `tee`, `sed -i`)
are instruction-level discipline and not intercepted, and the guard fails
open — unknown agents are never interfered with and any internal error allows
the call. Disabling it is one settings entry.

Roster consistency: adding, renaming, or removing an agent or skill must
touch both editions — see the consistency invariant in the repo root's
`AGENTS.md`.
