# OpenCode 1.19 compatibility contract

Status: contract carried over from the validated prior pack and re-targeted to this pack's roster; the pinned-CLI smoke test runs in CI and has not yet been executed against this worktree locally.
Target: OpenCode 1.19.x (V1 configuration and Task tool, not OpenCode 2.x).

## Version-specific choices

The pack intentionally uses the OpenCode V1 shape:

- Markdown agent frontmatter uses singular `permission:` and the V1 permission map.
- Nested delegation uses the V1 `task` permission/action.
- Agent `mode` values are `primary`, `all`, and `subagent`.
- Agent `variant` values are `high` and `low`, set in each agent file's frontmatter.
- Skills live under the config dir as `skills/<name>/SKILL.md`; the V1 `skill` tool is explicitly allowed (`skill: allow`) in every agent's permission map.
- The pack's `opencode.jsonc.snippet` sets only two top-level keys: `agent` (one entry per agent) and `skills.paths`. It deliberately does **not** set `default_agent` or `subagent_depth`: the user selects `planner` or `team-lead` as the active agent, and OpenCode's V1 defaults govern nesting.

Do NOT silently convert this configuration to OpenCode 2.x syntax. In particular, do not replace V1 `permission.task` with the V2 `permissions[]` / `subagent` form, and do not move nesting to `experimental.subagent_depth`.

## Delegation matrix

| Caller | Allowed Task children |
|---|---|
| `planner` | `explore`, `architect`, `plan-reviewer` |
| `team-lead` | `explore`, `worker`, `code-reviewer`, `qa-inspector`, `security-reviewer` |
| `discuss` | `explore`, `code-reviewer` |
| `security-reviewer` and all other subagents | None |

Every agent's V1 permission map starts with `"*": "deny"` for `task`, then adds exact allowed child IDs. All subagents explicitly deny all `task` dispatch. This matters because nesting depth does not define which child agent a parent may call — the allowlist does, and the runtime enforces it.

## Modes

- `planner`, `team-lead`: `primary` — user-selectable entry points; neither is spawnable.
- `discuss`, `security-reviewer`: `all` — user-selectable and callable as subagents (`security-reviewer` only on the user's explicit request).
- `explore`, `worker`, `architect`, `plan-reviewer`, `code-reviewer`, `qa-inspector`: `subagent` — child-only.

## Config snippet

`install.sh` never reads or writes the user's config. It copies
`opencode.jsonc.snippet` (pure JSON) to
`<config-dir>/.opencode-subagents-state/snippet.json`, and the user merges it
manually: per-agent entries under `agent` and the pack's `skills.paths`
entries (a de-duplicated union with any existing paths). No other keys are
added, changed, or removed, and the uninstaller leaves the config untouched.

## Evidence and runtime validation

The OpenCode V1 mechanics were checked against the immutable `v1.19.0` source tag (tag commit `add9b4ba5adfb895934cb1bf46f590342cec68d2`). The key schema and CLI source files are `packages/core/src/v1/config/config.ts`, `packages/core/src/v1/config/agent.ts`, `packages/core/src/v1/config/permission.ts`, and `packages/opencode/src/cli/cmd/agent.ts`. These confirm V1 agent modes (`all`, `primary`, `subagent`), singular `permission`, and the `task`, `edit`, and `skill` permission keys. See:
- https://github.com/ecmwf/ecmwf-multi-agents/blob/main/docs/research/opencode-v1.md
- https://github.com/anomalyco/opencode/tree/v1.19.0

The OpenCode V1 docs also describe `permission.task` allowlists and `mode` behavior:
- https://opencode.ai/docs/agents/
- https://opencode.ai/docs/config/

The pinned OpenCode 1.19.0 CLI smoke test in `.github/workflows/pack-validation.yml` verifies agent discovery, permission parsing, and the resolved configuration for this roster. Before relying on runtime enforcement, run the remaining end-to-end checks against the exact target version:
1. `opencode --version` reports 1.19.x.
2. `opencode agent list` shows all ten agents with their expected modes.
3. The config sets no `default_agent`; both primaries are user-selectable.
4. `planner` can dispatch only `explore`, `architect`, and `plan-reviewer`.
5. `team-lead` can dispatch only its five allowed children.
6. `discuss` can dispatch only `explore` and `code-reviewer`.
7. `security-reviewer` and all other subagents have no Task children.
8. All 22 skills are discoverable and load by exact name.
9. Invalid or disallowed dispatches are rejected by the runtime, not merely discouraged by prompts.

Do not mark OpenCode 1.19 compatibility as fully verified until this runtime checklist passes.
