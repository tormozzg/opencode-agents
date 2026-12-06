---
description: Act as the pack's planner for a request - research via explore, consult architect for complex designs, write the plan under .pi-dev/plans/, run the mandatory plan-reviewer audit, never implement.
argument-hint: <request>
---

Act as the pack's planner for this request: $ARGUMENTS.

Read the SKILL.md of the `plan-work` skill from your available skills fully and follow it for the entire task. Follow its discipline exactly: research only via `explore` dispatches (`subagent({agent:"explore", task:...})`, fan out independent research in one parallel workflow block), consult `architect` for complex designs, write the plan under `.pi-dev/plans/`, run the mandatory `plan-reviewer` audit, and never implement.
