# lord-v2 receipts — proof bundle for benchmark consumption

This document is the single source of truth for the on-disk artifacts that
prove what happened in a `/lord v2` round. The benchmark (`lord-bench`) reads
receipts, never narration.

## Why receipts

OpenProse's contract layer says what *should* happen. Receipts say what *did*.
The benchmark's `claimed_structural` status converts to ✅ crossed only when
the matching receipt for a metric exists on disk and its values cross the
target band.

## Storage layout

```
~/.claude/skills/lord/state/<round_id>/
├── receipts/
│   ├── probe/
│   │   └── <turn_id>.json
│   ├── env/
│   │   └── <slug>.json                       # mirrored from <worktree>/.agents/lord-v2/env.receipt.json
│   ├── wake/
│   │   └── <event_id>.json
│   ├── plan/
│   │   └── <slug>-<event_id>.json
│   ├── drift/
│   │   └── <slug>-<event_id>.json
│   ├── commit/
│   │   └── <sha>.json
│   └── close/
│       └── <slug>.json
└── benchmark-evidence.json                   # written by bench-evidence at handoff
```

`<turn_id>` is `<iso8601>-<short-hash>` per operator turn. `<event_id>` is the
inbox-jsonl monotonic id. The directory tree is created lazily by each
producing service; receipts are append-only — never edited, never deleted.

## Schemas

All receipts share these top-level fields:

```json
{
  "schema_version": 1,
  "kind": "<receipt_kind>",
  "round_id": "<round>",
  "host_repo": "/abs/path",
  "captured_at": "2026-05-04T19:55:00Z",
  "producer": "<service-name>"
}
```

Kind-specific fields below extend that envelope.

### probe.receipt.json (M2 — observation accuracy)

```json
{
  "kind": "probe",
  "turn_id": "20260504T1955-3a8c12",
  "mode": "tick",
  "inbox_path": "~/.claude/skills/lord/state/<round>.inbox.jsonl",
  "events_since_last_seen": 3,
  "last_seen_event_id_before": 41,
  "last_seen_event_id_after": 44,
  "panes": [
    {
      "tmux_target": "jonasjakstas:1.2",
      "classification": "live-repl-idle",
      "slug_in_flight": "SLICE-001",
      "evidence_lines": ["last 3 lines of capture-pane …"]
    }
  ],
  "monitor_attached": true,
  "monitor_pid": 84421
}
```

`evidence_lines` is the smoking gun: every classification claim cites raw
`tmux capture-pane` text the orchestrator read this turn.

### env.receipt.json (M7 — DSN integrity, pane-actual)

```json
{
  "kind": "env",
  "slice_slug": "SLICE-001",
  "session_id": "<spawned-claude-session-id>",
  "cwd": "/abs/path/.claude/worktrees/SLICE-001",
  "git_root": "/abs/path/host_repo",
  "database_url_hash": "sha256:<hex>",
  "psql_dbname": "artco",
  "host_repo_marker": "/abs/path/host_repo/.cortex-slices",
  "tenant_dsn_hash_expected": "sha256:<hex>",
  "match": {
    "dsn": true,
    "git_root": true,
    "cwd_under_worktrees": true,
    "slug": true
  }
}
```

Written by the spawned pane (under `<worktree>/.agents/lord-v2/`) and mirrored
into the round's receipts dir by `env-receipt`.

### wake.receipt.json (M3 — wake-up reliability)

```json
{
  "kind": "wake",
  "event_id": 42,
  "event_type": "PLAN_PRESENTED",
  "slug": "SLICE-001",
  "inbox_appended_at": "2026-05-04T19:53:11.412Z",
  "monitor_observed_at": "2026-05-04T19:53:13.108Z",
  "wake_latency_ms": 1696,
  "channel": "Monitor"
}
```

Written when an inbox event lands AND the orchestrator's Monitor channel surfaces it.
Absent receipt for an event = wake-up failed for that event.

### plan.receipt.json (M4 — plan-gate latency)

```json
{
  "kind": "plan",
  "slug": "SLICE-001",
  "event_id": 42,
  "tmux_target": "jonasjakstas:1.2",
  "plan_presented_at": "2026-05-04T19:53:11.412Z",
  "verdict_kind": "Approve",
  "verdict_delivered_at": "2026-05-04T19:53:38.901Z",
  "latency_seconds": 27.489,
  "auto": true,
  "auto_reason": "risk_gate=cleared, deps_met"
}
```

### drift.receipt.json (M5 — drift detection)

```json
{
  "kind": "drift",
  "slug": "SLICE-002",
  "event_id": 57,
  "tmux_target": "jonasjakstas:1.3",
  "drift_reason": "lifecycle_violation:claim_skipped",
  "violated_section": "Done when",
  "corrective_directive_sent": true,
  "drift_count_after": 1,
  "drift_log_appended": true
}
```

### commit.receipt.json (M9, M12 — commits per slice + time-to-first-commit)

```json
{
  "kind": "commit",
  "slug": "SLICE-001",
  "event_id": 71,
  "sha": "abcd1234",
  "branch": "slice/SLICE-001",
  "committed_at": "2026-05-04T20:11:42.000Z",
  "round_spawn_at": "2026-05-04T19:42:00.000Z",
  "minutes_since_spawn": 29.7
}
```

### close.receipt.json (M8 — round completion)

```json
{
  "kind": "close",
  "slug": "SLICE-001",
  "verdict": "DONE",
  "closed_at": "2026-05-04T20:14:55.123Z",
  "commit_count": 4,
  "verification_command": "npx tsc --noEmit && npm run lint",
  "verification_exit_code": 0
}
```

## Producers

| Receipt | Producer service | Trigger |
|---|---|---|
| probe | `probe` | every operator turn (boot + tick) |
| env | `env-receipt` (delegates write to spawned pane) | once per pane after spawn |
| wake | `probe` | every event delta drained where Monitor observation timestamp is recorded |
| plan | `verdict` | every Approve/Refine/Reject delivered |
| drift | `drift-correct` | every DRIFT_DETECTED handled |
| commit | `bench-evidence` | derived from inbox `COMMIT_LANDED` events |
| close | `bench-evidence` | derived from inbox `STATUS_CHANGED → DONE/PARTIAL/BLOCKED/FAILED` events |

## Consumer

`bench-evidence` is the only service that writes `benchmark-evidence.json` —
the aggregated bundle the benchmark reads. The bundle is described in
`bench-evidence.prose.md`. `lord-bench`'s `normalize` service prefers
`benchmark-evidence.json` over baseline-vN.md cells; baseline-vN.md remains
the human-readable narrative but is downstream of the bundle.

## Invariants

- **Receipts are immutable.** A receipt file is written once per producing
  event. If a producer fires twice for the "same" logical event, both
  receipts land — the bundle keeps both.
- **No narration writes receipts.** Only the named producer service writes
  its receipt kind. The orchestrator's text output never substitutes for a
  missing receipt.
- **Missing = failure.** `bench-evidence` reports a metric as `missing`
  when its receipts are absent, regardless of how the orchestrator narrates
  the round.
- **Receipts contain hashes, not credentials.** `database_url_hash` is sha256
  of the DSN string; the raw DSN never appears in any receipt or report.
