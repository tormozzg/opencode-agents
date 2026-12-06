---
description: Dispatch the pack's security-reviewer agent on a target - independent on-demand security review; relay the report verbatim with severity findings.
argument-hint: <target>
---

Dispatch the `security-reviewer` agent on: $ARGUMENTS.

Use subagent({agent:"security-reviewer", task:"..."}) with the target and scope, wait for the report, and relay it verbatim with severity findings. This review runs only because the user asked; do not dispatch security-reviewer on your own initiative.
