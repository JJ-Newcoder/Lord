---
name: env-receipt
kind: service
---

### Description

Pane-actual environment verification. Every spawned pane writes
`<worktree>/.agents/lord-v2/env.receipt.json` containing the substrate
state the orchestrator otherwise has to infer. The service requests the
receipt, polls until it lands (or times out), parses it, and compares
each field against ground truth resolved from `host_repo` +
`tenants.json`.

This service exists to convert the v1↔v2 benchmark's M7 (DSN integrity)
from `claimed_structural` to numerically measurable: on-disk `.env`
correctness is necessary but not sufficient, because spawned claude REPLs
can still inherit a poisoned `DATABASE_URL` from hook-context-loader
injection. Only the pane's own `env.receipt.json` proves what the
process actually resolved.

### Requires

- `host_repo`: absolute path to tenant repo
- `panes`: list of `{slug, tmux_target, worktree}` from spawn
- `tenants_json_path`: defaults to `~/.claude/skills/slice-loop/state/tenants.json`
- `timeout_seconds`: per-pane wait; defaults to `45`

### Ensures

- `receipts`: list of `{slug, pane_target, status, evidence_path, dsn_match,
  cwd_match, git_root_match, slice_slug_match}` — one per input pane
- `verified`: count where `dsn_match && cwd_match && git_root_match`
- `unverified`: list of `{slug, reason}` for panes whose receipt is missing,
  malformed, or contradicts ground truth
- `m7_value`: `verified / length(panes)` — feeds directly into baseline-v2's M7 row

### Errors

- `tenants_json_unreadable`: cannot resolve expected DSN
- `receipt_directive_send_failed`: `lord-tmux.sh send` returned non-zero for any pane
- `receipt_schema_invalid`: a receipt file exists but does not contain the required keys

### Invariants

- The orchestrator NEVER claims pane-actual DSN integrity without a receipt
  on disk. Absent receipt → `unverified[reason=receipt_missing]`, never
  silent ✅.
- Receipt file is the single source of truth for pane-actual state. The
  orchestrator's narration cites `evidence_path`, not memory.
- DSN comparison hashes both sides with SHA-256 and compares hashes — raw
  DSNs (with credentials) are never written to logs or report files.

### Receipt schema

The pane writes JSON with these required keys:

```json
{
  "schema_version": 1,
  "captured_at": "2026-05-04T19:32:14Z",
  "slice_slug": "SLICE-001",
  "session_id": "<spawned-claude-session-id>",
  "cwd": "/abs/path/to/.claude/worktrees/SLICE-001",
  "git_root": "/abs/path/to/host_repo",
  "database_url_hash": "sha256:<hex>",
  "psql_dbname": "artco",
  "host_repo_marker": "/abs/path/to/host_repo/.cortex-slices"
}
```

Optional keys (`node_version`, `claude_model`, `ts_extra`) are ignored.

### Strategies

- when receipt is missing after timeout: surface the slug as unverified;
  do not retry indefinitely (panes that cannot write receipts also cannot
  do work — escalate to handoff).
- when `psql_dbname` does not match expected: classify as
  `dsn_substrate_bug` and tag the slug. The bug is below the prose layer
  (hook-context-loader injection); v2 records the failure honestly rather
  than claiming the spawn was clean.
- when `git_root` matches but `cwd` does not point at a worktree under
  `<host_repo>/.claude/worktrees/`: classify as `worktree_drift` — the
  pane wandered out of its sandbox.
- when receipt schema is incomplete: do not partial-credit; the pane
  failed to honor the receipt contract, so DSN claims are unverifiable.

### Runtime

- persist: project
- model: opus

### Execution

```prose
let expected = resolve_tenant_dsn
  tenants_path: tenants_json_path
  host_repo: host_repo
let expected_dsn_hash = sha256(expected.dsn)

let receipts = []
for pane in panes:
  let receipt_path = pane.worktree + "/.agents/lord-v2/env.receipt.json"
  let directive = compose_receipt_directive
    slug: pane.slug
    receipt_path: receipt_path
    schema_version: 1

  run_bash
    command: "~/.claude/skills/lord/scripts/lord-tmux.sh send "
      + pane.tmux_target + " " + quote(directive)
    on_error: error "receipt_directive_send_failed"

  let status = "pending"
  let body = null
  poll until_seconds: timeout_seconds, interval_seconds: 3:
    if file_exists receipt_path:
      body = read_json receipt_path
      status = "received"
      break

  if status == "pending":
    append receipts {
      slug: pane.slug,
      pane_target: pane.tmux_target,
      status: "missing",
      evidence_path: receipt_path,
      dsn_match: false,
      cwd_match: false,
      git_root_match: false,
      slice_slug_match: false,
    }
    continue

  if not has_required_keys(body):
    error "receipt_schema_invalid"

  append receipts {
    slug: pane.slug,
    pane_target: pane.tmux_target,
    status: "received",
    evidence_path: receipt_path,
    dsn_match:        (body.database_url_hash == expected_dsn_hash),
    cwd_match:        is_under(body.cwd, host_repo + "/.claude/worktrees/"),
    git_root_match:   (body.git_root == host_repo),
    slice_slug_match: (body.slice_slug == pane.slug),
  }

let verified = count receipts where (dsn_match and cwd_match and git_root_match)
let unverified = []
for r in receipts where not (r.dsn_match and r.cwd_match and r.git_root_match):
  let reason =
    if r.status != "received" then "receipt_missing"
    else if not r.dsn_match  then "dsn_substrate_bug"
    else if not r.git_root_match then "worktree_drift"
    else if not r.cwd_match     then "cwd_drift"
    else if not r.slice_slug_match then "slug_mismatch"
  append unverified {slug: r.slug, reason: reason}

return {
  receipts: receipts,
  verified: verified,
  unverified: unverified,
  m7_value: verified / length(panes),
}
```

### Companion: receipt directive (composed by the service)

```text
Before doing anything else this turn: write your environment receipt. Run:

mkdir -p .agents/lord-v2 && cat > .agents/lord-v2/env.receipt.json <<RECEIPT
{
  "schema_version": 1,
  "captured_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "slice_slug": "<SLUG>",
  "session_id": "$CLAUDE_SESSION_ID",
  "cwd": "$(pwd)",
  "git_root": "$(git rev-parse --show-toplevel)",
  "database_url_hash": "sha256:$(printf %s "$DATABASE_URL" | shasum -a 256 | cut -d' ' -f1)",
  "psql_dbname": "$(psql "$DATABASE_URL" -tAc 'select current_database()' 2>/dev/null || echo unreachable)",
  "host_repo_marker": "$(git rev-parse --show-toplevel)/.cortex-slices"
}
RECEIPT

After the receipt lands, resume your slice-<SLUG> work normally.
```
