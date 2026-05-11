---
name: drift-correct
kind: service
---

### Description

Runs the drift-correction protocol when a pane emits `DRIFT_DETECTED`:
interrupt the in-flight tool turn, deliver a corrective directive citing
the violated section, append to the slice's `drift_log` payload, and
increment the manifest's `drift_count`.

Drift correction has precedence over forward progress — the system root's
execution block runs this before any new spawns or verdicts.

### Requires

- `manifest`: in-memory manifest object (the system passes its own)
- `event`: the `DRIFT_DETECTED` inbox row

### Ensures

- `directive`: the corrective text actually sent
- `escalated`: `true` iff this is the third consecutive drift on this
  pane — caller must surface to operator
- `drift_receipt_path`: absolute path to `drift.receipt.json` written this
  turn (M5 evidence — see `receipts.md`)

### Errors

- `pane_not_in_manifest`: event's slug has no matching pane
- `target_dead`: pane's `tmux_target` no longer exists

### Invariants

- The corrective directive cites slug + the violated `## Scope: In` /
  `## Goal` section explicitly. Vague "stay on track" directives are
  forbidden — the pane needs a concrete pointer to recover.
- Three consecutive drifts on the same slug → escalate to operator;
  do not loop indefinitely.
- The Escape keystroke fires before the directive — don't paste a
  corrective directive into a still-active tool call.

### Runtime

- persist: project
- model: opus

### Execution

```prose
let pane = manifest_pane_for_slug manifest: manifest, slug: event.slug
if pane is null:
  error "pane_not_in_manifest"

ensure_pane_alive target: pane.tmux_target

run_bash command: "tmux send-keys -t " + pane.tmux_target + " Escape"
sleep_ms 1000

let body = read_slice_body host_repo: manifest.host_repo, slug: event.slug
let violated = identify_violated_section event: event, body: body

let corrective = compose_corrective_directive
  slug: event.slug
  violated_section: violated
  evidence: event.payload

run_bash
  command: "~/.claude/skills/lord/scripts/lord-tmux.sh send " + pane.tmux_target + " " + shell_quote(corrective)

run_bash
  cwd: manifest.host_repo
  command: "npx tsx scripts/slice-payload-set.ts --slug " + event.slug + " --json " + shell_quote_json({
    drift_log_append: { ts: now(), violated: violated, evidence: event.payload }
  })

let new_count = pane.drift_count + 1
update_manifest_field
  manifest: manifest
  pane_index: pane.index
  field: "drift_count"
  value: new_count

let drift_receipt = {
  schema_version: 1,
  kind: "drift",
  round_id: manifest.session,
  host_repo: manifest.host_repo,
  captured_at: now_iso(),
  producer: "drift-correct",
  slug: event.slug,
  event_id: event.event_id,
  tmux_target: pane.tmux_target,
  drift_reason: event.payload.reason,
  violated_section: violated,
  corrective_directive_sent: true,
  drift_count_after: new_count,
  drift_log_appended: true,
}
let drift_receipt_path = receipts_dir_for(manifest.session, "tick") + "drift/" + event.slug + "-" + event.event_id + ".json"
write_json drift_receipt_path, drift_receipt

return {
  directive: corrective,
  escalated: (new_count >= 3),
  drift_receipt_path: drift_receipt_path,
}
```
