---
name: bench-evidence
kind: service
---

### Description

Aggregator. Walks the round's `state/<round_id>/receipts/` tree, derives
`commit.receipt.json` and `close.receipt.json` from inbox events that match
`COMMIT_LANDED` and terminal `STATUS_CHANGED`, and writes a single
machine-readable bundle: `state/<round_id>/benchmark-evidence.json`.

`lord-bench`'s `normalize` service prefers this bundle over narrative
cells in `baseline-v2.md`. The bundle is what flips
`claimed_structural` → ✅ crossed.

### Requires

- `round_id`: the round whose receipts to aggregate
- `state_root`: defaults to `~/.claude/skills/lord/state/`
- `inbox_path`: explicit path; defaults to `<state_root><round_id>.inbox.jsonl`

### Ensures

- `bundle_path`: absolute path of `benchmark-evidence.json`
- `metrics`: object keyed by metric id (`M1..M12`) with `{value, unit, evidence_paths}`
- `missing`: list of `{metric_id, reason}` for metrics with no producing receipts
- `expired`: list of `{metric_id, prior_status}` for metrics where the prior
  baseline status was `claimed_structural` AND this round was eligible to
  produce numeric crossing AND the receipts are still missing — these
  downgrade to `unproven` in the bundle (claim-expiration policy)

### Errors

- `receipts_dir_missing`: `state/<round>/receipts/` does not exist (no spawn ran)
- `inbox_unreadable`: cannot read inbox jsonl for commit/close derivation
- `bundle_write_failed`: filesystem refused write

### Invariants

- The service derives metric values **only** from receipts and inbox events.
  Orchestrator narration is never read as input.
- Commit and close receipts are derived inside this service — slice-loop
  emits the events; we materialize the receipt files so the schema set
  stays uniform.
- The bundle is rewritten in full each invocation (idempotent); per-receipt
  files remain immutable.
- Claim expiration is mechanical, not narrative: any metric flagged as
  `claimed_structural` in the input baseline that this round was eligible
  to numerically prove (env-receipt for M7, probe.receipt for M2, wake.receipt
  for M3) and that has zero receipts of the relevant kind in this round →
  `unproven`. `unproven` does NOT count as `crossed` and does NOT count as
  `regressed`; it's a third-class status that forces a re-run rather than
  letting the structural claim age into accepted truth.

### Bundle schema

```json
{
  "schema_version": 1,
  "round_id": "artco-r2-v2",
  "host_repo": "/abs/path",
  "generated_at": "2026-05-04T20:30:00Z",
  "metrics": {
    "M1":  { "value": 1.0,  "unit": "ratio",   "evidence_paths": [".agents/prose/runs/<id>/manifest.run.md"] },
    "M2":  { "value": 0.97, "unit": "ratio",   "evidence_paths": ["receipts/probe/<turn>.json", "..."] },
    "M3":  { "value": 0.93, "unit": "ratio",   "evidence_paths": ["receipts/wake/<event>.json", "..."] },
    "M4":  { "value": 42,   "unit": "seconds", "evidence_paths": ["receipts/plan/<slug>-<ev>.json"] },
    "M5":  { "value": 0.85, "unit": "ratio",   "evidence_paths": ["receipts/drift/<slug>-<ev>.json"] },
    "M6":  { "value": 0.0,  "unit": "ratio",   "evidence_paths": ["receipts/probe/<turn>.json"] },
    "M7":  { "value": 1.0,  "unit": "ratio",   "evidence_paths": ["receipts/env/<slug>.json", "..."] },
    "M8":  { "value": 1.0,  "unit": "ratio",   "evidence_paths": ["receipts/close/<slug>.json", "..."] },
    "M9":  { "value": 3,    "unit": "count",   "evidence_paths": ["receipts/commit/<sha>.json", "..."] },
    "M10": { "value": 0.05, "unit": "ratio",   "evidence_paths": ["transcript-audit-stub"] },
    "M11": { "value": null, "unit": "ktokens", "evidence_paths": [] },
    "M12": { "value": 18.4, "unit": "minutes", "evidence_paths": ["receipts/commit/<first-sha>.json"] }
  },
  "missing": [],
  "expired": []
}
```

### Strategies

- when M2 has only one probe receipt: report `value` as the single observation
  rate; do not extrapolate. A round with one tick turn is honest about that.
- when M7 has env receipts but some are `match.dsn=false`: value =
  `count(match.dsn==true) / total`. Do not silently exclude failures.
- when commit/close events are present in inbox but no receipts have been
  materialized yet: derive the receipts now, then compute. The service is
  the canonical materializer for those two kinds.
- when `bench-evidence` runs at a non-terminal moment (e.g. operator asked
  for an interim report): still write the bundle, with `metrics.M8.value =
  closed_count / total_panes` reflecting partial state. The bundle records
  whether the round was terminal.

### Runtime

- persist: project
- model: opus

### Execution

```prose
let round_dir = state_root + round_id + "/"
let receipts_dir = round_dir + "receipts/"
ensure_dir round_dir

if not exists(receipts_dir):
  error "receipts_dir_missing"

# Materialize commit + close receipts from inbox events
let inbox_lines = read_jsonl_or_empty inbox_path
for evt in inbox_lines:
  if evt.event_type == "COMMIT_LANDED":
    let path = receipts_dir + "commit/" + evt.payload.sha + ".json"
    if not exists(path):
      write_json path, derive_commit_receipt(evt, manifest_for(round_id))
  if evt.event_type == "STATUS_CHANGED" and evt.payload.new_status in ["DONE","PARTIAL","BLOCKED","FAILED"]:
    let path = receipts_dir + "close/" + evt.slug + ".json"
    if not exists(path):
      write_json path, derive_close_receipt(evt)

# Walk receipts dirs by kind
let probe_receipts  = read_all_json receipts_dir + "probe/"
let env_receipts    = read_all_json receipts_dir + "env/"
let wake_receipts   = read_all_json receipts_dir + "wake/"
let plan_receipts   = read_all_json receipts_dir + "plan/"
let drift_receipts  = read_all_json receipts_dir + "drift/"
let commit_receipts = read_all_json receipts_dir + "commit/"
let close_receipts  = read_all_json receipts_dir + "close/"

# Compute each metric
let metrics = {}

# M1 — mandate compliance: 1.0 iff this round has a prose-VM run envelope
let prose_run = find_prose_run_for_round host_repo: manifest_for(round_id).host_repo, round_id: round_id
metrics.M1 = { value: (prose_run != null ? 1.0 : 0.0), unit: "ratio",
               evidence_paths: prose_run ? [prose_run.manifest_path] : [] }

# M2 — observation accuracy: ratio of probe receipts whose pane classifications
# are evidence-bound (each panes[].evidence_lines non-empty)
let m2 = ratio_of probe_receipts where every(p.panes, pn => length(pn.evidence_lines) > 0)
metrics.M2 = { value: m2.value, unit: "ratio", evidence_paths: m2.paths }

# M3 — wake-up reliability: wake_receipts / inbox_events_drained
let drained = count_events_in inbox_lines where event_id <= manifest.last_seen_event_id
let m3 = (drained == 0 ? null : length(wake_receipts) / drained)
metrics.M3 = { value: m3, unit: "ratio", evidence_paths: paths_of(wake_receipts) }

# M4 — plan-gate latency: median of plan_receipts[].latency_seconds
metrics.M4 = { value: median(plan_receipts.latency_seconds), unit: "seconds",
               evidence_paths: paths_of(plan_receipts) }

# M5 — drift detection rate: drift_receipts / scope_violations_audited
# (audit count comes from a sidecar; if absent, value=null with reason)
let m5 = compute_drift_rate drift_receipts: drift_receipts, audit_path: round_dir + "scope-audit.json"
metrics.M5 = { value: m5.value, unit: "ratio", evidence_paths: m5.paths }

# M6 — phantom-slice rate: read from cockpit-navigator's slice-precondition output captured by probe
let phantoms = count probe_receipts where any(panes, p.classification == "phantom_slice")
let candidates = sum probe_receipts.directives_evaluated
let m6 = (candidates == 0 ? 0.0 : phantoms / candidates)
metrics.M6 = { value: m6, unit: "ratio", evidence_paths: paths_of(probe_receipts) }

# M7 — DSN integrity: env_receipts where match.dsn==true / total panes
let pane_count = length(manifest.panes)
let m7_pass = count env_receipts where match.dsn and match.git_root and match.cwd_under_worktrees
metrics.M7 = { value: (pane_count == 0 ? null : m7_pass / pane_count), unit: "ratio",
               evidence_paths: paths_of(env_receipts) }

# M8 — round completion: close_receipts where verdict in ["DONE","PARTIAL"] / pane_count
let m8_pass = count close_receipts where verdict in ["DONE","PARTIAL"]
metrics.M8 = { value: (pane_count == 0 ? null : m8_pass / pane_count), unit: "ratio",
               evidence_paths: paths_of(close_receipts) }

# M9 — commits per slice: commit_receipts grouped by slug; median count
metrics.M9 = { value: median(group_count(commit_receipts, by: "slug")), unit: "count",
               evidence_paths: paths_of(commit_receipts) }

# M10 — operator interventions: requires transcript audit stub
metrics.M10 = { value: read_or_null(round_dir + "operator-audit.json", field: "intervention_rate"),
                unit: "ratio", evidence_paths: [round_dir + "operator-audit.json"] }

# M11 — token cost per slice: cost-side aggregation, optional
metrics.M11 = { value: read_or_null(round_dir + "token-audit.json", field: "ktokens_per_slice"),
                unit: "ktokens", evidence_paths: [round_dir + "token-audit.json"] }

# M12 — time-to-first-commit
let first = earliest(commit_receipts, by: "committed_at")
metrics.M12 = { value: (first == null ? null : first.minutes_since_spawn),
                unit: "minutes",
                evidence_paths: first ? [first.evidence_path] : [] }

# Missing list — metrics with null value
let missing = []
for id in keys(metrics):
  if metrics[id].value == null:
    append missing { metric_id: id, reason: missing_reason_for(id) }

# Expired list — claim-expiration policy
# Input: prior baseline status (passed in via bindings or read from baseline-v2.md)
let prior = read_baseline_statuses path: "~/.claude/skills/lord/measurements/baseline-v2.md"
let expired = []
for id in ["M2","M3","M7"]:
  if prior[id] == "claimed_structural" and metrics[id].value == null and round_was_eligible(round_id, id):
    append expired { metric_id: id, prior_status: "claimed_structural" }

let bundle = {
  schema_version: 1,
  round_id: round_id,
  host_repo: manifest_for(round_id).host_repo,
  generated_at: now_iso(),
  metrics: metrics,
  missing: missing,
  expired: expired,
}
let bundle_path = round_dir + "benchmark-evidence.json"
write_json bundle_path, bundle

return { bundle_path, metrics, missing, expired }
```
