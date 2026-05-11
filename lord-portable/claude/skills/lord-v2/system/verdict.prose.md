---
name: verdict
kind: service
---

### Description

Sends a prose verdict to a cooperative-rail pane. Wraps `lord-tmux.sh send`.
Numeric keystrokes (`1`/`2`/`3`/`4`) are forbidden — cooperative-rail panes
halt at a bare `❯` prompt; numerics land as literal text and the pane
never resumes.

### Requires

- `target`: full tmux target (e.g. `jonasjakstas:1.2`)
- `verdict`: prose string — `"Approve"`, `"Refine: …"`, `"Reject: …"`
- `slug`: slug being decided (logged for audit)
- `event_id`: the PLAN_PRESENTED event id this verdict resolves
- `plan_presented_at`: ISO timestamp from the inbox row (for latency calc)
- `auto`: bool — was this an auto-Approve (risk-gate cleared, deps met)?
- `auto_reason`: short string when auto=true; null otherwise

### Ensures

- `delivered`: `true` iff `lord-tmux.sh send` returned 0
- `target`: echoed for caller correlation
- `verdict`: echoed
- `plan_receipt_path`: absolute path to `plan.receipt.json` written this turn
  (M4 evidence — see `receipts.md`)

### Errors

- `pane_dead`: target does not exist in `tmux list-panes -a`
- `send_failed`: `lord-tmux.sh send` returned non-zero

### Invariants

- The pane's classification — read this turn from `probe.inbox` — must
  be `live-repl-idle` or `live-repl-working`. The service refuses to send
  to `paste-mangled`, `dead-zsh`, `unknown`, or `self`.
- The verdict text is delivered as a single paste-buffer payload (atomic);
  multi-line verdicts use `lord-tmux.sh send` paste mode, never raw
  `send-keys`.

### Runtime

- persist: project
- model: opus

### Execution

```prose
ensure_pane_alive target: target

let probe = current_probe_inbox()
let row = find_inbox_row probe, pane: target
if row is null:
  error "pane_dead"
if row.classification not in ["live-repl-idle", "live-repl-working"]:
  error "pane_dead"

let rc = run_bash
  command: "~/.claude/skills/lord/scripts/lord-tmux.sh send " + target + " " + shell_quote(verdict)

if rc.exit_code != 0:
  error "send_failed"

let delivered_at = now_iso()
let plan_receipt = {
  schema_version: 1,
  kind: "plan",
  round_id: current_round_id(),
  host_repo: current_host_repo(),
  captured_at: delivered_at,
  producer: "verdict",
  slug: slug,
  event_id: event_id,
  tmux_target: target,
  plan_presented_at: plan_presented_at,
  verdict_kind: verdict_kind_of(verdict),
  verdict_delivered_at: delivered_at,
  latency_seconds: seconds_between(plan_presented_at, delivered_at),
  auto: auto,
  auto_reason: auto_reason,
}
let plan_receipt_path = receipts_dir_for(current_round_id(), "tick") + "plan/" + slug + "-" + event_id + ".json"
write_json plan_receipt_path, plan_receipt

return { delivered: true, target: target, verdict: verdict, plan_receipt_path: plan_receipt_path }
```
