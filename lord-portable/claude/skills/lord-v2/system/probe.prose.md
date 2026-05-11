---
name: probe
kind: service
---

### Description

The mandatory observation layer. Every `/lord v2` turn — boot or tick —
goes through here first. The service composes cockpit-navigator's
pane-IO chain (`pane-scanner`, `pane-classifier`, `inbox-reporter`,
`orphan-body-adopter`) into a single observation surface plus the new
inbox-event delta since the last seen `event_id`.

There is no bash bypass: callers receive only the structured outputs.
Raw `tmux capture-pane` output never leaves this service.

### Requires

- `session`: tmux session name
- `host_repo`: absolute path to the tenant repo
- `mode`: `"boot"` or `"tick"` — affects which sub-services run

### Ensures

- `inbox`: list of `{pane, classification, slug_in_flight, evidence,
  actionable, last_observed_at}` from cockpit-navigator's `inbox-reporter`
- `events`: list of inbox-jsonl rows newer than `manifest.last_seen_event_id`
  (empty on `mode=boot` because there is no manifest yet)
- `adoption`: cockpit-navigator's `orphan-body-adopter` output
  (`{orphans, adopted, gated}`); only meaningful on `mode=boot`
- `probe_receipt_path`: absolute path to `probe.receipt.json` written this turn
  (M2 evidence — see `receipts.md`)
- `wake_receipt_paths`: list of `wake.receipt.json` paths written this turn,
  one per drained event with a recorded Monitor observation timestamp
  (M3 evidence)

### Errors

- `session_missing`
- `ledger_unreachable`
- `inbox_path_missing` (tick only — manifest exists but `state/<round>.inbox.jsonl` does not)

### Invariants

- The service runs cockpit-navigator with `directives=[]` — it observes,
  never sends. Sends live in `verdict` and `drift-correct`.
- The inbox-event delta is computed by `event_id` strict-greater-than the
  manifest's `last_seen_event_id`, NOT by timestamp (events can arrive
  out-of-order under load).

### Runtime

- persist: project
- model: opus

### Execution

```prose
let cockpit = run_prose
  path: "~/.claude/skills/open-prose/examples/51-cockpit-navigator/index.prose.md"
  inputs:
    session: session
    host_repo: host_repo
    directives: []
    ledger_url: resolve_ledger_url(host_repo)
    auto_adopt_orphans: false

let events = []
if mode == "tick":
  let manifest = read_manifest_for_session session: session
  events = inbox_events_since
    path: "~/.claude/skills/lord/state/" + manifest.session + ".inbox.jsonl"
    after_event_id: manifest.last_seen_event_id

# Receipt: probe.receipt.json — proves narration was evidence-bound this turn (M2)
let turn_id = now_iso_compact() + "-" + short_hash(session)
let probe_receipt = {
  schema_version: 1,
  kind: "probe",
  round_id: (mode == "tick" ? read_manifest_for_session(session).session : null),
  host_repo: host_repo,
  captured_at: now_iso(),
  producer: "probe",
  turn_id: turn_id,
  mode: mode,
  inbox_path: (mode == "tick" ? "~/.claude/skills/lord/state/" + read_manifest_for_session(session).session + ".inbox.jsonl" : null),
  events_since_last_seen: length(events),
  panes: map(cockpit.inbox, p => {
    tmux_target: p.pane,
    classification: p.classification,
    slug_in_flight: p.slug_in_flight,
    evidence_lines: p.evidence,
  }),
  monitor_attached: monitor_pid_for_round() != null,
  monitor_pid: monitor_pid_for_round(),
}
let probe_receipt_path = receipts_dir_for(session, mode) + "probe/" + turn_id + ".json"
write_json probe_receipt_path, probe_receipt

# Receipt: wake.receipt.json per drained event (M3)
# Records the latency between inbox-append and Monitor observation.
let wake_receipt_paths = []
if mode == "tick":
  for evt in events:
    let observed = monitor_observed_at(evt.event_id)
    if observed != null:
      let wake_receipt = {
        schema_version: 1,
        kind: "wake",
        round_id: read_manifest_for_session(session).session,
        host_repo: host_repo,
        captured_at: now_iso(),
        producer: "probe",
        event_id: evt.event_id,
        event_type: evt.event_type,
        slug: evt.slug,
        inbox_appended_at: evt.ts,
        monitor_observed_at: observed,
        wake_latency_ms: ms_between(evt.ts, observed),
        channel: "Monitor",
      }
      let p = receipts_dir_for(session, mode) + "wake/" + evt.event_id + ".json"
      write_json p, wake_receipt
      append wake_receipt_paths p

return {
  inbox: cockpit.inbox,
  events: events,
  adoption: cockpit.adoption,
  probe_receipt_path: probe_receipt_path,
  wake_receipt_paths: wake_receipt_paths,
}
```
