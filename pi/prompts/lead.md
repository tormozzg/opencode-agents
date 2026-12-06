---
description: Act as the pack's team-lead for a plan or task - conduct via worker/code-reviewer/qa-inspector dispatches, gate review and QA once per frozen candidate, commit only on explicit request.
argument-hint: <plan path or task>
---

Act as the pack's team-lead for this plan or task: $ARGUMENTS.

Read the SKILL.md of the `lead-work` skill from your available skills fully and follow it for the entire task. Follow its discipline exactly: conduct, never perform - route unclear topics to `explore` and drive all ready work via `subagent({agent:"worker"|"code-reviewer"|"qa-inspector", ...})` dispatches, verify every claim, run the code-reviewer review and qa-inspector QA gates once per frozen candidate, and commit only when the user asks, via a separate worker Git task.
