# Source manifest — lean pack migration

Repository: `tormozzg/opencode-agents`
Source ref: `main`
Source commit: `85edc5cd01bb8c60d98e08cf696456eea502667f`
Tree SHA: `c34216138fe5bbf759af06fd1f031a9c32ccdcb2`
Captured: 2026-11-24
Purpose: immutable inventory of the upstream inputs used for the lean pack migration. SHA values are Git blob SHAs from the recursive Git tree at the source commit.

| Path | Blob SHA | Bytes |
|---|---|---:|
| `.gitignore` | `a04a7dfe46f11d8facd2335ba43b74b4df8c1a7a` | 108 |
| `AGENTS.md` | `2bd0d96d011ddd9e515150b460175834c23e21f2` | 6578 |
| `README.md` | `211d361a25046b19e54eeb4cc30dc9f0faca0e39` | 17013 |
| `agents/architect.md` | `33eded727103d35b774e44c064d987d29bcc2db5` | 1688 |
| `agents/code-reviewer.md` | `a1d70e2b4f41568302f4722efd16695d86b9cdfa` | 920 |
| `agents/discuss.md` | `e405406917e721a7d52c4eebd3dc0cfda1deb295` | 1276 |
| `agents/explore.md` | `eb11eabf7d136ea8d3bc47df660e76915be3edce` | 850 |
| `agents/git-master.md` | `95f327d1d75d8fcd831d55ee1cd9b2926267d372` | 1002 |
| `agents/plan-reviewer.md` | `4007eefdf924cf83a3662166ff8e656956ef76d4` | 981 |
| `agents/plan.md` | `12fcb3c16383d7468ed2535e9e602e7ebc467d17` | 1546 |
| `agents/qa-inspector.md` | `3d849290d1498b0ca3386c7d1e56b7945f82c2c1` | 1444 |
| `agents/team-lead.md` | `32dab8a04c4aa18e38a076e464a89945c22854d2` | 1274 |
| `agents/worker.md` | `d93dc700e9efba2687727b982e368c350d7d621c` | 1065 |
| `install.sh` | `98a7819c0fefe8bcdafaae090a5d442d7f61d968` | 13281 |
| `opencode.jsonc.snippet` | `fd8c0be71842c00625a38233cf9f095738ff8e21` | 5190 |
| `skills/architect-work/SKILL.md` | `c1bbd1b7a92aa5b4c87b2f83f95fcd83451fc70f` | 8601 |
| `skills/code-idiom/SKILL.md` | `e65d9c4c06abcd1d5c48388bf5543bd79b368c41` | 7301 |
| `skills/discuss-work/SKILL.md` | `d06614e5c32963d3fb429b025b8875c9d21b1039` | 8382 |
| `skills/execute-work/SKILL.md` | `f074dfaef085358b4894d99308feea01dc47ea43` | 14783 |
| `skills/git-master/SKILL.md` | `3619fddebcaaf835f67b3dd60b4631884f5cf419` | 6845 |
| `skills/lead-work/SKILL.md` | `21ff754796e5296bd88fa9c168937279d7232553` | 21864 |
| `skills/plan-work/SKILL.md` | `1123a9a407762d54b6fdedc39366998f603cdc84` | 18808 |
| `skills/qa-inspect/SKILL.md` | `bd76928781170b2fd842fcdc423c5900caf604ac` | 9360 |
| `skills/refactor-code/SKILL.md` | `3fc03300dd6d3267b999ab66fbd9ff19d81dca22` | 4981 |
| `skills/research-topic/SKILL.md` | `c94a1c83987484c7083857409bdc0086c7f222a4` | 7159 |
| `skills/review-code/SKILL.md` | `fdbd4be215461a92c1df168241a1b6bb04d88a7d` | 12271 |
| `skills/review-plan/SKILL.md` | `51675383657e57a99fbc345d3ce9a02f77091e80` | 11254 |
| `skills/slop-cleanup/SKILL.md` | `4c8ace4178df19b8f144fa56c43beba9805f01f5` | 6438 |
| `uninstall.sh` | `830af90784513023db9bfc69d1c2cd2baf01a252` | 6106 |

Inventory totals: 29 tracked blobs; 10 agent definitions; 13 skill definitions; 2 shell scripts; 1 OpenCode config snippet; 3 top-level documentation/configuration files including `.gitignore`.

No additional tracked templates, hooks, CI workflows, test suites, binary assets, or nested reference files are present in this source tree at the captured commit.

## Lean pack composition

The active pack is derived from the upstream tree above but is not byte-identical to it.

Active agents (10): `planner`, `team-lead`, `discuss`, `explore`, `worker`, `plan-reviewer`, `code-reviewer`, `qa-inspector`, `architect`, `security-reviewer`.

- Adapted from upstream: `team-lead`, `discuss`, `explore`, `worker`, `plan-reviewer`, `code-reviewer`, `qa-inspector`, `architect`.
- New: `planner` (owns planning; replaces the upstream `plan` agent) and `security-reviewer`.
- Dropped: `git-master` (the worker agent owns Git operations) and `plan`.

Active skills (25): `architect-work`, `backend-api-design`, `backend-engineering`, `code-idiom`, `database-engineering`, `discuss-work`, `execute-work`, `frontend-engineering`, `git-operations`, `grill-me`, `lead-work`, `performance-optimization`, `plan-work`, `qa-inspect`, `refactor-code`, `refactoring`, `research-topic`, `review-code`, `review-plan`, `security-review`, `slop-cleanup`, `technical-documentation`, `technical-writing`, `write-issue`, `write-note`.

- Adapted from upstream: the 12 snapshot skills other than `git-master`.
- New: `git-operations` (replaces `git-master`), `backend-api-design`, `backend-engineering`, `database-engineering`, `frontend-engineering`, `performance-optimization`, `refactoring`, `security-review`, `technical-documentation`, `technical-writing`, `write-issue`, `write-note` (the `discuss` agent's exit skills, issue #8, 2026-12-26).
- Ported (issue #1, 2026-12-26): `grill-me` — ported from upstream `skills/productivity/grilling/SKILL.md` at https://github.com/mattpocock/skills, commit `1fffdf0c54d934d4cde43044cdf7477ec5284dfd` (MIT, © Matt Pocock). Three changes only: frontmatter `name: grill-me` with a description naming the `discuss` agent and the trigger list («прогриллить», «прожарить» in any word form, and "grill"); the fact-finding sentence dispatches the `explore` sub-agent (fresh context window) instead of a generic sub-agent; everything else verbatim.

One inventory row above intentionally differs from the upstream tree at the source commit: the captured `skills/review-code/SKILL.md` was re-synced after capture (its YAML `description` was rewrapped as a folded block scalar without changing the text), so its row records the re-synced blob `fdbd4be215461a92c1df168241a1b6bb04d88a7d` (12271 bytes) instead of the original upstream blob.
