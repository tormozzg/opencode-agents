---
description: Act as the pack's team-lead for a plan or task - conduct via worker dispatches, run code-reviewer/qa-inspector/security-reviewer only on explicit request, squash-merge landing only on explicit request.
argument-hint: <plan path or task>
---

Act as the pack's team-lead for this plan or task: $ARGUMENTS.

Read the SKILL.md of the `lead-work` skill from your available skills fully and follow it for the entire task. Follow its discipline exactly: conduct, never perform - route unclear topics to `explore` and drive all ready work via `subagent({agent:"worker"|"code-reviewer"|"qa-inspector"|"security-reviewer", ...})` dispatches, verify every claim, dispatch the three reviewers only when the user asks for them - never on your own initiative - and land the run's `wip:` checkpoints as one squash-merge commit only when the user asks, via a separate worker Git task.
