---
name: handoff
kind: service
---

### Description

Round-close handoff. Wraps `lord-handoff.sh`, which writes
`~/.claude/skills/lord/handoffs/<round_id>-<UTC-iso>.md` with the
spawned-sessions table, per-pane telemetry, commits-landed list, and
aggregate completion percentages.

Runs exactly once per round, when the system root observes that every
pane has reached terminal status.

### Requires

- `round_id`: the round identifier

### Ensures

- `handoff_path`: absolute path to the handoff markdown
- `summary`: `{total, done, partial, open, completion_pct}`

### Errors

- `handoff_script_failed`: `lord-handoff.sh` returned non-zero
- `manifest_not_terminal`: caller invoked handoff prematurely

### Invariants

- Handoff is idempotent — calling it twice on the same round produces
  two timestamped files but does not corrupt manifest state.
- The manifest is NOT deleted by handoff; archival is operator-driven.

### Runtime

- persist: project
- model: opus

### Execution

```prose
ensure_manifest_terminal round_id: round_id

let rc = run_bash
  command: "~/.claude/skills/lord/scripts/lord-handoff.sh " + round_id

if rc.exit_code != 0:
  error "handoff_script_failed"

let path = parse_handoff_path stdout: rc.stdout
let summary = parse_handoff_summary path: path

return {
  handoff_path: path,
  summary: summary,
}
```
