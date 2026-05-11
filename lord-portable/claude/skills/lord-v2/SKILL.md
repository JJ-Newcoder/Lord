---
name: lord-v2
description: Parallel-session warden, prose-shaped. v2 of /lord, expressed as an OpenProse system. Use when the operator says "/lord v2", "drive slices via prose", "lord-v2", or any equivalent request to oversee concurrent claude REPLs through the prose VM rather than v1's bash-imperative skill text. Activates the OpenProse VM and runs `system/index.prose.md` — there is no bash entry-point.
allowed-tools: Bash, Read, Write
user-invocable: true
---

# /lord v2 — prose-shaped parallel-session warden

This skill has one job: hand control to the OpenProse VM.

When activated, embody the VM (per `~/.claude/skills/open-prose/SKILL.md`)
and execute the system at:

```
~/.claude/skills/lord-v2/system/index.prose.md
```

with caller bindings:

- `directive`: the operator's `/lord <text>` argument (string)
- `host_repo`: resolved via `~/.claude/skills/lord/scripts/lib/resolve-host-repo.sh`
- `session`: tmux session name from `$TMUX_PANE`
- `mode`: `"boot"` for first turn of a round, `"tick"` for subsequent turns
- `round_id`: existing round if `mode=tick`, else null

That is the only entry point. There is no `lord-v2-status.sh`, no bash
shortcut, no "preferred path." If the operator asks for state, run the
system in `mode=tick` and surface the bindings.

Substrate (daemon, hooks, `lord-tmux.sh`, slice-event listener) inherited
from v1 unchanged — v2 wraps these as service primitives, not as
orchestrator-level commands.

For benchmark + comparison see `~/.claude/skills/lord/measurements/`.
