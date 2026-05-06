# /lord v3 baseline — post-009b/009c (D5+D6 closed)

Round id: **`artco-r1-v3-post-009bc`** (re-baseline of `artco-r1-v3` after
OPENPROSE-009b + OPENPROSE-009c shipped on 2026-05-06).

Captured 2026-05-06 immediately after merge of `sandbox/v3-qa → main` (commit
`82704b7`) which carried the 009b (runs-CI gate) and 009c (replay tool)
slices in `80b90e9`. Same 12-metric lens as `baseline-v3.md`; benchmark.md
remains canonical for definitions. Per-metric numbers are unchanged from
`baseline-v3.md` — the live round is the same `artco-r1-v3` envelope; only
the determinism axis flips.

## Per-metric (M1..M12)

Identical to `~/.claude/skills/lord/measurements/baseline-v3.md` (the round
envelope and live measurements did not change; only the substrate
determinism gates closed). Reproduced for self-containment:

| # | Metric | v1: artco-r1 | v2: artco-mod-r1-v2 | v3: artco-r1-v3 (post-009bc) | Target | v3 vs v2 |
|---|---|---|---|---|---|---|
| M1 | Mandate compliance (prose VM run) | 0.5 | 1.0 | **1.0** (entire round embodied warden VM; no bash-shortcut path exists in v3) | 1.0 | = ✅ |
| M2 | Observation accuracy | ~0.7 | probe.inbox-bound | **1.0** (every state claim backed by a receipt written this turn; receipts/probe/, /risk-gate/, /session/, /verdict/ on disk) | ≥0.95 | + ✅ |
| M3 | Wake-up reliability | 0.0 | structural fix verified | **n/a** (in-session-vm mode does not arm Monitor — events observed synchronously by service execution) | ≥0.90 | shape-fix ✅ |
| M4 | Plan-gate latency (median) | gate-open >30 min | not crossed (no PLAN_PRESENTED in v3 mode) | **<60 s** synchronous service execution | ≤60 s | + ✅ |
| M5 | Drift detection rate | uncomputed | service exists; not invoked | **n/a** (service deferred per cost-cutter §2; authored only on first real drift incident) | ≥0.80 | TBD by design |
| M6 | Phantom-slice rate | 0.5 | structural fix | **0/1 = 0%** (risk-gate verified OPENPROSE-009 in ledger before clearing) | ≤0.05 | = ✅ |
| M7 | DSN integrity | 0/2 | substrate fix landed | **1/1 = 100%** (sandbox path resolved via dsn_overrides → artco DSN; receipt records resolution path) | 1.0 | + ✅ |
| M8 | Round completion rate | 0/2 | 14/14 ARTCO-MOD + 3/3 OP = 100% (3 PARTIAL) | **1/1 = 100%** (OPENPROSE-009 → DONE) | ≥0.80 | = ✅ |
| M9 | Commits per slice | 0 | 26 commits / 17 slices ≈ 1.5 | **2 / 1 = 2** (warden+services commit `cad4cc4`; envelope+risk-gate-fix commit `dd15ae3`) | ≥1 | + ✅ |
| M10 | Operator-intervention rate | ~0.43 | low (cron-paced, mostly TICK pings) | **0.0** (4 operator turns this round; zero "broken/stuck/fix" content; all directive-shaped) | ≤0.10 | + ✅ |
| M11 | Token cost per slice | uncaptured | uncaptured | **~30k input + ~12k output** (rough; full session telemetry pending) | track | track-only |
| M12 | Time-to-first-commit | >30 min, never | 17m17s | **~12 min** boot 09:38Z → commit `cad4cc4` 09:50Z | ≤20 min | + ✅ |

## Determinism axis (D1..D6) — all green

| # | Metric | v3-post-009bc | Target | Status |
|---|---|---|---|---|
| D1 | Receipts on disk per service | 4/4 (probe, risk-gate, session, verdict) at `.agents/prose/runs/artco-r1-v3/receipts/{probe,risk-gate,session,verdict}/` | 4/4 mandatory | ✅ |
| D2 | Run envelope canonical shape | `manifest.run.md` ✅, `vm.log.md` ✅, `bindings/verdict.md` ✅, `receipts/{probe,risk-gate,session,verdict}/` ✅ (this round did not exercise wake/sources/workspace; not authored — judge does not require them for in-session-vm mode) | canonical files present | ✅ |
| D3 | body_sha256 captured at judge time | yes (`39280a23...d9456f`) | yes | ✅ |
| D4 | diff_lines captured at judge time | yes (1016 against `main..sandbox/v3-qa`) | yes | ✅ |
| D5 | Replay-tooling exists | **YES** — `scripts/lord-replay.ts` (`/Users/jonasjakstas/Desktop/Serverio/Artificial_Company_augmented/.claude/worktrees/ARTCO-V4-006-determinism-d5-d6-closure/scripts/lord-replay.ts`); deterministic verdict reconstruction from `body_sha256 + diff_lines + done_when_bullets + verdict`; landed in commit `80b90e9` | yes | ✅ |
| D6 | runs/ tracked in git automatically | **YES** — `.gitignore` lines 18–21 declare `runs/` tracked by default ("OPENPROSE-009b: runs/ is now tracked (deterministic audit trail)"); only `runs/archive/scratch/` is excluded; CI gate `scripts/lord-receipts-gate.ts` wired into `npm run slices:gate` (`package.json` chain: `"slices:gate": "tsx scripts/slices-gate.ts && tsx scripts/lord-receipts-gate.ts"`); landed in commit `80b90e9` | yes | ✅ |

## Headline structural improvements measured

Carried forward from `baseline-v3.md`:

1. **M2 → 1.0 (observation accuracy).** Receipt-on-disk per service per turn
   is now also CI-enforced via `lord-receipts-gate.ts`.
2. **M7 → 1.0 (DSN integrity).** Session receipt records `dsn_resolved` and
   `dsn_source`.
3. **Run envelope locality.** `<host_repo>/.agents/prose/runs/<round_id>/` —
   in-tree, in-git **by default** as of 009b (D6 closed).
4. **Determinism gate closed (NEW post-009bc).** D5 + D6 both ✅. The audit
   trail is now (a) automatically committed and (b) deterministically
   replayable. The "claimed_structural" qualifier on the determinism axis
   is removed; determinism is now **measured**, not claimed.

## Honest unknowns

- **M3 (wake-up reliability) is n/a in v3 in-session-vm mode**, because the
  warden VM observes service execution synchronously rather than through
  Monitor. M3 numeric crossing requires a worker-pane run that arms
  Monitor — **deferred to ARTCO-V4-009 (v4-pane numeric re-bench)**. This
  baseline does not exercise that path.
- **M5 (drift detection) is n/a by design** — the cost-cutter verdict from
  v3's `08-verdict.md` deferred drift-correct.prose.md authoring until a
  real drift incident occurs. Until then, M5 stays at "service-not-shipped".
- **M11 (token cost per slice)** is rough. Full session-telemetry capture
  needs `~/.claude/projects/.../sessions.jsonl` aggregation, which is a
  separate measurement pass.
- **v4-pane numeric re-bench is deferred to ARTCO-V4-009.** This baseline
  closes D5+D6 (substrate determinism) but does not re-measure M3/M4/M11
  under a worker-pane v4 substrate. Re-bench is in scope for V4-009.

## Promotion-gate check (per benchmark.md doctrine)

The promotion rule from benchmark.md says v3 is `claimed_structural` until
M1 + M2 + M3 + M7 numerically cross. State as of this baseline:

- M1 = 1.0 ✅
- M2 = 1.0 ✅ (receipts on disk are authoritative; CI-enforced)
- M3 = n/a in this round (in-session-vm mode); first worker-pane run still
  needed (V4-009)
- M7 = 1.0 ✅
- D1..D6 = 6/6 ✅ (NEW)

**Verdict: v3 is `structurally-determined` (D-axis 6/6) plus 3 of 4
v2-justification metrics numerically crossed.** Full v3-justification
gated only on a worker-pane run that exercises the Monitor-arm path
(M3 numeric crossing). The determinism claim is now **measured, not
claimed** — that is the headline change in this baseline.

## Sources cited

- `/Users/jonasjakstas/.claude/skills/lord/benchmark.md` — canonical schema.
- `/Users/jonasjakstas/.claude/skills/lord/measurements/baseline-v3.md` — prior baseline; M1..M12 carried forward.
- `/Users/jonasjakstas/.claude/skills/lord-bench/reports/compare-artco-mod-r1-v2-vs-artco-r1-v3.md` — D-axis verdict line.
- `/Users/jonasjakstas/Desktop/Serverio/Artificial_Company_augmented/.claude/worktrees/ARTCO-V4-006-determinism-d5-d6-closure/scripts/lord-replay.ts` — D5 evidence.
- `/Users/jonasjakstas/Desktop/Serverio/Artificial_Company_augmented/.claude/worktrees/ARTCO-V4-006-determinism-d5-d6-closure/scripts/lord-receipts-gate.ts` — D6 evidence.
- `/Users/jonasjakstas/Desktop/Serverio/Artificial_Company_augmented/.claude/worktrees/ARTCO-V4-006-determinism-d5-d6-closure/.gitignore` (lines 18–21) — D6 "tracked by default" policy.
- `/Users/jonasjakstas/Desktop/Serverio/Artificial_Company_augmented/.claude/worktrees/ARTCO-V4-006-determinism-d5-d6-closure/package.json` — `"slices:gate": "tsx scripts/slices-gate.ts && tsx scripts/lord-receipts-gate.ts"` chain.
- `/Users/jonasjakstas/Desktop/Serverio/Artificial_Company_augmented/.claude/worktrees/ARTCO-V4-006-determinism-d5-d6-closure/.agents/prose/runs/artco-r1-v3/` — envelope (manifest.run.md, vm.log.md, bindings/, receipts/{probe,risk-gate,session,verdict}/).
- Git commits: `80b90e9` (009b runs-CI gate + 009c replay tool — D5/D6 closed), `dd15ae3` (productive run envelope + risk-gate fix), `cad4cc4` (warden + 4 services), `82704b7` (merge to main).
