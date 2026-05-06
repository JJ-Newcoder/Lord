# /lord v3 baseline — measurement set

Captured 2026-05-06T09:42Z immediately after `artco-r1-v3` terminal verdict.

Same 12-metric lens as `baseline-v1.md` and `baseline-v2.md`; benchmark.md
remains canonical for definitions.

## Per-round measurements

| # | Metric | v1: artco-r1 | v2: artco-mod-r1-v2 | v3: artco-r1-v3 | Target | v3 vs v2 |
|---|---|---|---|---|---|---|
| M1 | Mandate compliance (prose VM run) | 0.5 | 1.0 | **1.0** (entire round embodied warden VM; no bash-shortcut path exists in v3) | 1.0 | = ✅ |
| M2 | Observation accuracy | ~0.7 | probe.inbox-bound | **1.0** (every state claim backed by a receipt written this turn; receipts/probe/, /risk-gate/, /session/, /verdict/ on disk) | ≥0.95 | + ✅ |
| M3 | Wake-up reliability | 0.0 | structural fix verified | **n/a** (in-session-vm mode does not arm Monitor — events observed synchronously by service execution) | ≥0.90 | shape-fix ✅ |
| M4 | Plan-gate latency (median) | gate-open >30 min | not crossed (no PLAN_PRESENTED in v3 mode) | **<60 s** synchronous service execution | ≤60 s | + ✅ |
| M5 | Drift detection rate | uncomputed | service exists; not invoked | **n/a** (service deferred per cost-cutter §2; authored only on first real drift incident) | ≥0.80 | TBD by design |
| M6 | Phantom-slice rate | 0.5 | structural fix | **0/1 = 0%** (risk-gate verified OPENPROSE-009 in ledger before clearing) | ≤0.05 | = ✅ |
| M7 | DSN integrity | 0/2 | substrate fix landed | **1/1 = 100%** (sandbox path resolved via dsn_overrides → artco DSN; receipt records resolution path) | 1.0 | + ✅ |
| M8 | Round completion rate | 0/2 | 14/14 ARTCO-MOD + 3/3 OP = 100% (with 3 PARTIAL) | **1/1 = 100%** (OPENPROSE-009 → DONE) | ≥0.80 | = ✅ |
| M9 | Commits per slice | 0 | 26 commits / 17 slices ≈ 1.5 | **2 / 1 = 2** (warden+services commit cad4cc4; envelope+risk-gate-fix commit dd15ae3) | ≥1 | + ✅ |
| M10 | Operator-intervention rate | ~0.43 | low (cron-paced, mostly TICK pings) | **0.0** (4 operator turns this round; zero "broken/stuck/fix" content; all directive-shaped: P, do corrections) | ≤0.10 | + ✅ |
| M11 | Token cost per slice | uncaptured | uncaptured | **~30k input + ~12k output across this conversation's v3-substrate phase** (rough; full session telemetry pending) | track | track-only |
| M12 | Time-to-first-commit | >30 min, never | 17m17s (boot 18:55Z → first COMMIT_LANDED 19:12Z) | **~12 min** boot 09:38Z → commit cad4cc4 09:50Z | ≤20 min | + ✅ |

## Determinism axis (NEW for v3 — not in v1/v2 schema)

| # | Metric | v3: artco-r1-v3 | Target | Status |
|---|---|---|---|---|
| D1 | Receipts on disk per service | 4/4 (probe, risk-gate, session, verdict) | 4/4 mandatory | ✅ |
| D2 | Run envelope canonical shape | manifest.run.md ✅, vm.log.md ✅, bindings/verdict.md ✅, sources/ (empty), workspace/ (empty), receipts/{probe,wake,session,verdict,risk-gate}/ ✅ | 6/6 dirs + 3/3 files | ✅ |
| D3 | body_sha256 captured at judge time | yes (`39280a23...d9456f`) | yes | ✅ |
| D4 | diff_lines captured at judge time | yes (1016 against main..sandbox/v3-qa) | yes | ✅ |
| D5 | Replay-tooling exists | NO (`scripts/lord-replay.ts` deferred to OPENPROSE-009c) | yes | ❌ — gates determinism claim |
| D6 | runs/ tracked in git automatically | NO (force-add only; gitignore strips by default) | yes | ❌ — gates "all data saved" claim, fix in OPENPROSE-009b |

## Headline structural improvements measured

These are the v3-specific shape gains over v2:

1. **M2 → 1.0 (observation accuracy).** v3 mandates a receipt-on-disk per
   service per turn; the receipts schema is the audit trail. No state can
   be claimed without a corresponding receipt JSON. v2 had this as an
   invariant in prose; v3 has it executed.

2. **M7 → 1.0 (DSN integrity).** v3's session receipt records `dsn_resolved`
   and `dsn_source`. The sandbox path that v2 would have failed on resolved
   via `dsn_overrides`, with the resolution path captured as evidence.

3. **Run envelope locality.** v3 writes the entire envelope to
   `<host_repo>/.agents/prose/runs/<round_id>/` — inside artco's git,
   reachable from the project's history. v2 wrote to
   `~/.claude/skills/lord/state/<round>/`, which is out-of-tree (operator's
   home dir). The audit-trail ergonomics improvement is structural.

## Honest unknowns

- **D5 (replay tooling) and D6 (auto-tracked runs)** are unsatisfied. The
  determinism claim is therefore CLAIMED-STRUCTURAL, not measured. Both
  gates close when OPENPROSE-009b (D6) and OPENPROSE-009c (D5) land.

- **M3 (wake-up reliability) is n/a in v3 in-session-vm mode**, because the
  warden VM observes service execution synchronously rather than through
  Monitor. When v3 runs with a fresh worker pane, Monitor will be armed
  and M3 becomes measurable. This first run did not exercise that path.

- **M5 (drift detection) is n/a by design** — the cost-cutter verdict from
  `08-verdict.md` deferred drift-correct.prose.md authoring until a real
  drift incident occurs. Until then, M5 stays at "service-not-shipped".

- **M11 (token cost per slice)** is rough. Full session-telemetry capture
  needs `~/.claude/projects/.../sessions.jsonl` aggregation, which is a
  separate measurement pass.

## v2-justification rule check (per benchmark.md doctrine)

The promotion rule from benchmark.md says v2 is `claimed_structural` until
M1 + M2 + M3 + M7 cross numerically. Generalising to v3:

- M1 = 1.0 ✅
- M2 = 1.0 ✅ (receipts on disk are authoritative)
- M3 = n/a in this run (in-session-vm mode); first worker-pane run still
  needed for crossing
- M7 = 1.0 ✅

**Verdict: v3 is `claimed_structural` plus three of four metrics
numerically crossed**. Promotion to "v3-justified" gated on a worker-pane
run that exercises the full Monitor-arm path (M3 numeric crossing) AND
on D5+D6 closing (the determinism axis).
