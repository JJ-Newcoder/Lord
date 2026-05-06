# /lord benchmark — metric set for v1 ↔ v2 comparison

Authored 2026-05-04 to give the v1 → v2 rewrite a real baseline. Every metric
below has: definition, capture method, unit, direction (↓ lower-better,
↑ higher-better), and a tolerance band where applicable.

Measure on a **per-round** basis (one row per /lord round). Aggregate across
rounds for trend lines. Always cite the round id, host_repo, and timestamp
when recording a measurement.

| # | Metric | Definition | Capture method | Unit | Dir | v1 target |
|---|---|---|---|---|---|---|
| M1 | Mandate compliance | Did the orchestrator embody the OpenProse VM as required by SKILL.md before any spawn / status-block emission? | Inspect this turn's transcript for a prose run (existence of `.agents/prose/runs/{id}/bindings/inbox-reporter/inbox.md` written THIS turn). | binary per turn | ↑ | 1.0 |
| M2 | Observation accuracy | % of orchestrator's narrated pane-state claims that match `slice-list` + `tmux capture-pane` ground truth at the time of narration. | Sample 5 random Status Block emissions per round, compare each pane row to a fresh probe taken within 30 s. | % | ↑ | ≥0.95 |
| M3 | Wake-up reliability | % of slice_events landing in the round's inbox.jsonl that produced an in-session Monitor notification within 5 s. | Compare `state/<sess>.inbox.jsonl` line count to Monitor notifications observed in transcript for that round. | % | ↑ | ≥0.90 |
| M4 | Plan-gate latency | Wall-clock time from PLAN_PRESENTED in inbox.jsonl → operator (or auto-) verdict delivered to pane via `lord-tmux.sh send`. | `(verdict_ts − plan_presented_ts)` per gate. Median + p95. | seconds | ↓ | median ≤ 60 s |
| M5 | Drift detection rate | DRIFT_DETECTED events / actual scope violations. Catch rate. | Manual audit: for each commit, classify whether it touched paths outside the slice's `## Scope: In`. Compare to drift events emitted. | ratio | ↑ | ≥0.80 |
| M6 | Phantom-slice rate | Directives sent to slugs not in the ledger (per `slice-precondition.deferred[reason=phantom_slice]`). | Count `phantom_slice` deferrals in cockpit-navigator runs / total directives. | % | ↓ | ≤0.05 |
| M7 | DSN integrity | Spawned panes whose `psql $DATABASE_URL` resolves to the host_repo's tenant DSN (not a sibling tenant's). | Probe each spawned pane: `echo $DATABASE_URL`; compare to `tenants.json[host_repo].db_dsn`. | % of panes | ↑ | 1.0 |
| M8 | Round completion rate | Slices reaching DONE or PARTIAL-with-commits / total slices in manifest. | `slice-list --json` filtered to manifest slugs at `lord-handoff` time. | % | ↑ | ≥0.80 |
| M9 | Commits per slice | COMMIT_LANDED events / slices reaching IN_PROGRESS. Indicates whether work actually shipped. | Inbox event count by type, joined to manifest. | count | ↑ | median ≥1 |
| M10 | Operator interventions | Operator turns that say "broken", "stuck", "not working", "stop", "fix" / total operator turns in round. Lower = orchestrator self-corrected. | Manual audit of conversation transcript. | % | ↓ | ≤0.10 |
| M11 | Token cost per slice | Aggregate input + output tokens consumed by all spawned panes / slices closed. | `~/.claude/projects/.../sessions.jsonl` cost field, joined to round window. | ktokens | ↓ | (track only) |
| M12 | Time-to-first-commit | Round spawn → first COMMIT_LANDED across any pane in the round. | Manifest creation ts → first inbox COMMIT_LANDED. | minutes | ↓ | median ≤ 20 min |

## How to measure (operator instructions)

For any /lord round:

1. Note round id, host_repo, manifest creation ts.
2. At round close (or kill), run:
   ```bash
   ~/.claude/skills/lord/scripts/lord-handoff.sh <round>
   ```
3. From the handoff + inbox.jsonl + slice-list, fill in M3, M5, M6, M7, M8, M9, M11, M12.
4. M1, M2, M4, M10 require transcript audit — capture during the round.

## Comparing v1 → v2

Reserve a row per metric in `baseline-v1.md` and `baseline-v2.md`. Same
schema. The improvement claim is not "v2 feels better" — it is "v2 moves
metric X from v1=A to v2=B, on N comparable rounds, with effect size E."

A v2 rewrite is justified iff at least M1, M2, M3, M7 cross from v1's
median into v2's target band. Cost (M11) and latency (M4) are watch-only:
v2 may be slower per turn (the prose VM has overhead) but faster end-to-end
(less re-litigation, fewer operator interventions).
