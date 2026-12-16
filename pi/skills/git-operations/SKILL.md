---
name: git-operations
description: "MUST USE for checkpoint commits, atomic commits, rebase/squash/fixup, the squash-merge landing, safe path-scoped reverts, and history search (blame, bisect, log -S, reflog). Load this skill before any Git operation, including any revert, restore, checkout, clean, stash, or reset. It is the worker agent's own skill, not a separately registered agent. Triggers: 'commit', 'checkpoint', 'revert', 'rollback', 'restore', 'checkout', 'clean', 'rebase', 'squash', 'who wrote', 'when was X added', 'find the commit that'."
---

# Git Operations

Use this skill when the user asks you to operate on Git history or answer a Git-history question. Be exact, conservative, and evidence-led. Read the repository state before you infer anything: run the mode gate first, then gather ground truth before acting.

## Mode Gate

Classify the request first:

| Mode | Meaning |
|------|---------|
| `COMMIT` | Stage and commit local changes. In the lead-work flow this is the single landing commit created from a squash merge (Landing). |
| `CHECKPOINT` | Commit this task's own completed work in the run's worktree as a `wip:` checkpoint - the only commit an implementation task makes (Checkpoint Mode). |
| `REBASE` | Rebase, squash, fixup, autosquash, reorder, split, or otherwise rewrite branch history. |
| `HISTORY` | Answer when, where, who, why, or which commit changed something. |
| `STATUS` | Inspect branch, diff, or working-tree state without changing it. |

Do not commit, rebase, push, force-push, reset, stash, stash-pop, or delete anything, and never discard working-tree changes tree-wide (no `git checkout .`, `git checkout -- .`, `git restore .`, `git clean`, or branch switch in a dirty tree), unless the user explicitly asked for that operation. Two things are standing exceptions inside the lead-work flow, because the pack's rules are the ask: the `wip:` checkpoint commit of Checkpoint Mode - the only commit an implementation task makes - and the path-scoped restore of a task's own uncommitted edits under Working-tree discards. The single landing commit is a separate Git task that team-lead dispatches only when the user asks, and, when the user requested those gates, only after `code-reviewer` approval and a passing `qa-inspector` run, plus a passing `security-reviewer` run when the user requested a security review. A direct user request for a Git operation is the user's own ask and by design does not require the pack's review/QA gates - the gates apply to the lead-work flow only when the user requests them. An explicit instruction from a dispatching team-lead acting within its authority is also "the ask". Push to any remote always requires the user's explicit authorization. Rebase, amend, or other history rewrites require separate explicit authorization and must obey the shared-history golden rule. If the request is only investigative, report findings and stop.

## Working-tree discards in a shared worktree

Parallel workers share one worktree, one index, and one working tree. A tree-wide discard therefore erases other workers' work, and uncommitted work is unrecoverable. Three zones, three rules:

| Zone | What it is | What you may do |
|------|-------------|-----------------|
| Committed | the checkpoints of earlier tasks | nothing - no `reset`, `rebase`, `checkout` of a commit, or `stash` inside an implementation task |
| Uncommitted, in files this task did not edit | a neighbor's work in flight | nothing - leave it exactly as it is |
| Uncommitted, in this task's own paths | your own edits in progress | revert them, by path only |

"Revert immediately" and "revert on red" always mean the third row: `git restore -- <path>` for the files this task edited, then retry with a smaller step. Never run `git checkout .`, `git checkout -- .`, `git restore .`, `git clean`, `git stash`, `git switch`, or `git checkout <branch>` in the shared worktree. Scratch cleanup means deleting the scratch files this task created, by path - never a git discard. If your own edits are lost beyond path-scoped repair, report it: the last checkpoint is the recovery point, and resetting to it is the lead's call, not yours.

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

Commit only the user's requested changes. Preserve unrelated dirty work. In the lead-work flow this mode produces the single landing commit through Landing (a squash merge) - that is the one-commit case the user asked for; checkpoints are never made in this mode.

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

## Checkpoint Mode

A checkpoint is a `wip:` commit of exactly one task's own completed work. It exists so that a later worker's mistake can never erase finished work: a tree-wide discard destroys uncommitted changes but leaves committed work untouched.

When it applies: at the end of an implementation task, after the done bar passed and before the report, and only when the dispatch names the run's harness-managed worktree (the path the run returned) as the working directory. A task that changed no file makes no checkpoint. A task running in the MAIN checkout makes none either - report commit-readiness and let the lead route it.

1. List the paths this task created, modified, or deleted - your own paths, nothing else.
2. Add the new ones: `git add -- <new paths>`. A pathspec commit fails on a new path that was never added; modified and deleted tracked paths need no `git add` - the pathspec commit in step 4 takes their working-tree state.
3. The hooks that would catch a secret are bypassed in step 4, so scan yourself: if the repository's pre-commit configuration (`.pre-commit-config.yaml`, `.gitleaks.toml`, or `.git/hooks/pre-commit`) names a secret scanner, run only that scanner's own command on your changed paths - never the whole hook suite; otherwise grep `git diff HEAD -- <your paths>` for private keys, API tokens, passwords, and `.env`-style assignments. If any are found, stop, report them, and do not commit.
4. Commit only your own paths, by pathspec, without hooks or signing: `git commit --no-verify --no-gpg-sign -m "wip: <plan row> - <task summary>" -- <all your paths>`. The pathspec is what keeps parallel workers safe: whatever a neighbor has staged in the shared index stays staged and out of your commit.
5. If git fails on `index.lock`, wait five seconds and retry, at most three times; never delete the lock file. Any other failure, or a fourth lock failure: stop and report the exact error - no checkpoint sha means the task is not done.
6. Verify `git log -1 --format='%h %s'` shows your `wip:` subject, and put that sha in the `state` slot of your `Verified:` line.

`<plan row>` is the task's number in the plan; for a direct task use the task summary alone. A checkpoint never replaces verification, and a fix after a failed verification or gate is a NEW checkpoint - never `--amend`, never a rebase.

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
- Pre-commit/pre-push hooks are not bypassed (`--no-verify`) without the user's explicit request. The one standing exception is the `wip:` checkpoint of Checkpoint Mode; the landing commit always runs the hooks.

Before finishing:

- Run the most relevant verification available for the changed behavior or history operation.
- Report commands that passed and any command you could not run.
- Leave the worktree state explicit.

## Worktree operations

The worker operates inside the cwd it is given, which may be a harness-managed worktree (requested with `worktree: true` on the dispatch; the harness allocates and owns the worktree). Treat that cwd as the working tree for every delegated Git operation of the run: verify with `git branch --show-current` and `git rev-parse --show-toplevel`, report exact paths, and preserve the worktree state on failure. Landing - the squash merge below, into main - happens at the repo root in a separate Git task with cwd at the repo root, only on the user's explicit instruction. Worktree cleanup is managed by the harness: never delete a managed worktree or its branch yourself. Never merge into `main` merely because a worktree run is complete.

## Landing (squash merge)

Landing turns the run's checkpoints into ONE commit on the target branch. It is a separate Git task that team-lead dispatches only when the user asks, after every requested gate passed on the frozen candidate. The history of the worktree's branch is never rewritten: the checkpoints stay on it as the recovery record.

The dispatch names the reviewed candidate: the worktree path and the reviewed sha (HEAD of the worktree when the gates ran). Run every command with cwd at the target checkout - the MAIN checkout, on the branch the user named.

1. Nothing staged: `git diff --cached --quiet` exits 0. Anything else, stop and report - a staged change here would be silently folded into the landing commit.
2. Candidate unchanged: `git -C <worktree path> rev-parse HEAD` equals the reviewed sha. Anything else, stop and report - a checkpoint landed after the gates, so the new candidate goes through the affected gates again.
3. `git merge --squash <reviewed sha>`. A nonzero exit means the target branch conflicts with the candidate: run `git reset --merge` (never `git reset --hard`; never `git merge --abort` - it fails on a squash merge), confirm with `git status --short` that only the user's pre-existing entries remain, and report the conflict. Do not resolve it yourself.
4. Tree equality: `git diff --cached --quiet <reviewed sha>` exits 0. Anything else: `git reset --merge` and report - the index does not match what was reviewed.
5. Commit exactly the index with the message template - hooks and signing run as usual, no `--no-verify` - then verify `git log -1 --format='%h %s'` and `git show --stat --format= HEAD`.

## Exact-candidate commit check

The candidate is identified by a sha: the worktree HEAD when the requested gates ran. Every requested gate (`code-reviewer`, `qa-inspector`, `security-reviewer` - as far as each was requested) approved that sha. Before the landing commit, two checks hold:

- The worktree still ends at that sha (Landing step 2). A new checkpoint after the verdicts is a new candidate and goes through the affected gates again; an incremental review of a later patch never counts as approval of it.
- The tree being committed equals that sha's tree (Landing step 4).

Either check failing means do not commit: report the difference. When the dispatch names no reviewed sha (a direct user request outside the lead-work flow), neither check applies - stage exactly what the dispatch names, and never stage unrelated or unrecognized user changes.

