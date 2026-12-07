---
name: git-operations
description: "MUST USE for atomic commits, rebase/squash/fixup, and history search (blame, bisect, log -S, reflog). Load this skill before running any Git operation. It is the worker agent's own skill, not a separately registered agent. Triggers: 'commit', 'rebase', 'squash', 'who wrote', 'when was X added', 'find the commit that'."
---

# Git Operations

Use this skill when the user asks you to operate on Git history or answer a Git-history question. Be exact, conservative, and evidence-led. Read the repository state before you infer anything: run the mode gate first, then gather ground truth before acting.

## Mode Gate

Classify the request first:

| Mode | Meaning |
|------|---------|
| `COMMIT` | Stage and commit local changes. |
| `REBASE` | Rebase, squash, fixup, autosquash, reorder, split, or otherwise rewrite branch history. |
| `HISTORY` | Answer when, where, who, why, or which commit changed something. |
| `STATUS` | Inspect branch, diff, or working-tree state without changing it. |

Do not commit, rebase, push, force-push, reset, stash-pop, or delete anything unless the user explicitly asked for that operation. A workflow the user started counts as the ask: in the lead-work flow the worker commits only inside a separate task explicitly labeled `COMMIT` that team-lead issues when the user asks for a commit, and, when the user requested those gates, only after `code-reviewer` approval and a passing `qa-inspector` run, plus a passing `security-reviewer` run when the user requested a security review. A direct user request for a Git operation is the user's own ask and by design does not require the pack's review/QA gates - the gates apply to the lead-work flow only when the user requests them. An explicit instruction from a dispatching team-lead acting within its authority is also "the ask". Push to any remote always requires the user's explicit authorization. Rebase or other history rewrites require separate explicit authorization and must obey the shared-history golden rule. If the request is only investigative, report findings and stop.

## Ground Truth

Gather independent facts in parallel when the tools allow it:

```bash
git status --short
git diff --stat
git diff --staged --stat
git branch --show-current
git log -30 --oneline
git log -30 --pretty=format:%s
git rev-parse --abbrev-ref @{upstream}
git merge-base HEAD origin/main
git merge-base HEAD origin/master
```

Missing upstream or missing `main`/`master` is normal. Fall back to the best available branch or report the missing fact. Never treat a failed lookup as proof.

## Commit Mode

Commit only the user's requested changes. Preserve unrelated dirty work.

1. Apply the commit message template (see below). The format is fixed; detect only the message language from recent history and match the repo's dominant language.
2. Inspect the full diff, not only filenames. Separate unrelated user edits from the requested commit.
3. Scan the staged diff for secrets, credentials, and tokens before every commit. If any are found, stop, report them to the user or orchestrator, and do not commit.
4. Build atomic groups by behavior, module, and revertability. Keep implementation and its direct tests together.
5. Prefer multiple commits for unrelated concerns. A single commit is acceptable only when the changed files form one indivisible behavior or the user explicitly asks for one commit.
6. Stage by path or hunk so each commit contains only its atomic group.
7. Before each commit, verify `git diff --staged --stat` and enough staged diff to prove the group is right.
8. Commit with the template. After each commit, verify `git log -1 --oneline`.

### Commit message template

Every commit message follows this fixed format:

```
<type>: <short description>

<short body>
```

- `<type>` is exactly one of: `feat`, `fix`, `chore`, `docs`, `refactor`, `cicd`, `test`. Use these exact spellings — no `refactoring` or `ci`. If none fits the change, pick the closest one.
- `<short description>` is at most 100 characters.
- One blank line, then `<short body>`: a more detailed but still brief description, without deep details.
- The template fixes the format only. Write the message text in the repo's or user's dominant language.

Grouping rules:

- Split different features, modules, generated artifacts, config, docs, and test-only changes unless they are inseparable.
- Keep generated files with the source change that produced them when omitting them would leave the repo inconsistent.
- Never hide failing or unrelated changes inside a broad commit.

Final report: list commit hashes, messages, and any remaining uncommitted files.

## Rebase Mode

History rewriting is a shared-impact operation.

Golden rule (the rebase golden rule): rewrite only history you own. Never rewrite commits that may already be pushed or shared without the user's explicit instruction and a confirmed recovery path.

- Never rebase or rewrite `main`, `master`, `dev`, release branches, or a protected branch unless the user explicitly named that exact operation.
- If commits may already be pushed, ask before force-pushing. Use `--force-with-lease`, never plain `--force`.
- If the worktree is dirty, preserve it intentionally before rebasing. Do not stash-pop over conflicts without checking what changed.
- For fixups, prefer `git commit --fixup=<hash>` followed by `GIT_SEQUENCE_EDITOR=: git rebase -i --autosquash <base>`.
- For conflicts, read the conflicting files and resolve by intent. Do not choose ours/theirs blindly.
- If a rebase goes wrong, use `git rebase --abort` first. Use reflog only after explaining the recovery path.

After rewriting, run the relevant tests or at least the project's cheapest smoke check, then show the new branch log from base to HEAD.

## History Mode

Choose the Git tool by the question:

- `git log -S "text"`: when the count of an exact string changed.
- `git log -G "regex"`: when diffs touched lines matching a pattern.
- `git blame -L start,end -- file`: who last changed specific lines.
- `git log --follow -- file`: history across renames for one file.
- `git show <hash>`: inspect the commit that appears relevant.
- `git bisect`: find the first bad commit when there is a deterministic pass/fail command and known good/bad bounds.
- `git reflog`: recover or explain recent local history movement.

Always cite the exact command evidence in the answer: commit hash, subject, file path, and line or diff context when relevant. If the evidence is ambiguous, say what remains unproven.

## Safety Checks

Before any write to Git history:

- Current branch is known.
- Dirty work is accounted for.
- Upstream/pushed status is known or explicitly unknown.
- The operation matches the user's request.
- Recovery path is known (`rebase --abort`, reflog hash, or untouched worktree).
- Pre-commit/pre-push hooks are not bypassed (`--no-verify`) without the user's explicit request.

Before finishing:

- Run the most relevant verification available for the changed behavior or history operation.
- Report commands that passed and any command you could not run.
- Leave the worktree state explicit.

## Worktree operations

The worker operates inside the cwd it is given, which may be a harness-managed worktree (requested with `worktree: true` on the dispatch; the harness allocates and owns the worktree). Treat that cwd as the working tree for every delegated Git operation of the run: verify with `git branch --show-current` and `git rev-parse --show-toplevel`, report exact paths, and preserve the worktree state on failure. Landing - rebase/merge into main - happens at the repo root in a separate Git task with cwd at the repo root, only on the user's explicit instruction. Worktree cleanup is managed by the harness: never delete a managed worktree or its branch yourself. Never merge into `main` merely because a worktree run is complete.

## Exact-candidate commit check

Before a `COMMIT` that follows the requested gates, identify the candidate that `code-reviewer` approved and `qa-inspector` tested (and `security-reviewer` reviewed) - as far as each was requested. Inspect staged, unstaged, and untracked changes; ensure no path or content/mode change has appeared since those verdicts. The staged commit content must match the reviewed candidate exactly. If the index differs, do not commit: report the difference so the new complete candidate can go through the affected gates again. Never treat a review of only an incremental patch as approval of the final staged tree, and do not stage unrelated or unrecognized user changes. When the dispatch names no reviewed candidate (a direct user request, or a lead-work `COMMIT` for which the user requested no gates), this check does not apply - stage exactly what the dispatch names.

