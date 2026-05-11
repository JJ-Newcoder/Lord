---
name: spawn
kind: service
---

### Description

Wraps `lord-tmux.sh start-here` and the manifest-write step. Inputs are
risk-gate-cleared slugs only — the service refuses to spawn anything
that did not come through risk-gate.

The service composes the manifest, calls `start-here`, parses the
`PANE <slug> <target> <worktree>` lines, writes the final manifest
including `tmux_target` per pane and an empty `last_seen_event_id` so
the first tick turn observes everything.

### Requires

- `host_repo`: absolute path
- `session`: tmux session name
- `slugs`: list of slugs cleared by risk-gate
- `directive`: operator's text (recorded in manifest as `policy`)

### Ensures

- `round_id`: the round identifier, format `<tenant-tag>-r<n>-v2`
- `manifest_path`: `~/.claude/skills/lord/state/<round_id>.json`
- `panes`: list of `{label, slug, tmux_target, worktree}`
- `slugs`: the slugs actually spawned (may be subset of input on failure)
- `inbox_path`: pre-touched inbox file the daemon will append to
- `monitor_armed`: `true` iff a `tail -F` stream has been verified attached to
  `inbox_path` (M3 evidence — converts wake-up reliability from
  `claimed_structural` to numerically tracked)
- `receipt_summary`: passthrough of `env-receipt` service's
  `{verified, unverified, m7_value}` (M7 evidence)

### Errors

- `start_here_failed`: `lord-tmux.sh start-here` returned non-zero
- `daemon_not_listening_for_tenant`: daemon log does not show
  `tenant <host_repo> listener attached` within 60 s of spawn
- `no_panes_to_spawn`: `slugs` empty
- `monitor_arm_failed`: `tail -F` could not attach to the pre-touched inbox
  within 5 s — boot is refused (panes would emit into a void v2 cannot drain)

### Invariants

- The manifest is written ONLY after `start-here` succeeds — no half-state
  manifests on the disk that the daemon could try to drive.
- `tmux_target` is always populated before manifest is closed; v1's
  `tmux_target: null` placeholder is forbidden in v2.
- `last_seen_event_id` starts at `null`, signalling "drain everything".
- Inbox file MUST exist before Monitor is armed (v1's failure mode was
  globbing a non-existent path); the service pre-touches it.
- Monitor-arm is verified, not assumed. `monitor_armed=true` requires a
  pid + fd lookup confirming a `tail` process is reading `inbox_path`.
- Spawn does not return until env-receipt has executed — the orchestrator
  cannot enter tick loop with unmeasured pane environments.

### Runtime

- persist: project
- model: opus

### Execution

```prose
if length(slugs) == 0:
  error "no_panes_to_spawn"

let round_id = generate_round_id host_repo: host_repo, suffix: "-v2"

let spawn_output = run_bash
  command: "~/.claude/skills/lord/scripts/lord-tmux.sh start-here " + join(slugs, " ")
  cwd: host_repo

let pane_lines = grep_lines spawn_output, prefix: "PANE "
if length(pane_lines) != length(slugs):
  error "start_here_failed"

let panes = []
for line in pane_lines:
  let parts = split line, " "
  append panes
    label: chr(65 + index_of(panes))
    slug: parts[1]
    tmux_target: parts[2]
    worktree: parts[3]

let inbox_path = "~/.claude/skills/lord/state/" + round_id + ".inbox.jsonl"
run_bash command: "touch " + inbox_path
let monitor_armed = arm_monitor
  command: "tail -F " + inbox_path
  verify_within_seconds: 5
if not monitor_armed:
  error "monitor_arm_failed"

let manifest = {
  session: round_id,
  version: "v2",
  host_repo: host_repo,
  policy: directive,
  last_seen_event_id: null,
  inbox_path: inbox_path,
  monitor_armed_at: now_iso(),
  panes: index_panes(panes),
}
write_manifest path: "~/.claude/skills/lord/state/" + round_id + ".json", body: manifest

let receipt_summary = call env-receipt
  host_repo: host_repo
  panes: panes

# Persist receipt summary to manifest so tick turns can re-check unverified panes
# without re-issuing the receipt directive.
patch_manifest
  path: "~/.claude/skills/lord/state/" + round_id + ".json"
  fields: {
    receipt_verified: receipt_summary.verified,
    receipt_unverified: receipt_summary.unverified,
    m7_value: receipt_summary.m7_value,
  }

return {
  round_id: round_id,
  manifest_path: "~/.claude/skills/lord/state/" + round_id + ".json",
  panes: panes,
  slugs: map(panes, p => p.slug),
  inbox_path: inbox_path,
  monitor_armed: monitor_armed,
  receipt_summary: receipt_summary,
}
```
