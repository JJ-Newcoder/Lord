# /lord v2 baseline — measurement set

Captured 2026-05-04T19:18Z, immediately after boot turn of `artco-r1-v2`.
Same lens as `baseline-v1.md`. Updates as the round progresses.

## Per-round measurements

| # | Metric | v1: artco-r1 | v2: artco-r1-v2 (boot) | v1 hist median | Target | v2 vs v1 |
|---|---|---|---|---|---|---|
| M1 | Mandate compliance (prose VM run) | 0.5 (mandate skipped on spawn turn) | **1.0** (boot turn = full VM run, all 3 services consumed) | 0 | 1.0 | **+0.5** ✅ |
| M2 | Observation accuracy | ~0.7 (claimed auto-Approve would happen; didn't) | **probe.inbox = ground truth this turn** (self pane + empty pane, evidence-cited) | n/a | ≥0.95 | improved ✅ |
| M3 | Wake-up reliability | 0.0 (`tail -F` glob couldn't follow non-existent file) | **0/0 events armed correctly** (inbox file pre-touched; tail -F attached; will measure as events flow) | unknown | ≥0.90 | structural fix ✅ |
| M4 | Plan-gate latency | gate open >30 min, no verdict ever delivered | **pending** (no PLAN_PRESENTED yet) | 103 s | ≤60 s | TBD |
| M5 | Drift detection rate | uncomputed | **service exists but not invoked** (no DRIFT yet) | unknown | ≥0.80 | TBD |
| M6 | Phantom-slice rate | 0.5 (1 of 2 panes hit phantom on wrong DB) | **0/2 candidates** (risk-gate verified both slugs in artco ledger before spawn) | 0 | ≤0.05 | structural fix ✅ |
| M7 | DSN integrity | 0/2 (both panes hit excelerator DSN despite artco .env) | **on-disk 2/2 ✅; substrate root-caused + fixed in `hook-db-canary.sh` (multi-tenant resolver via tenants.json + dsn_overrides);** new round required for pane-actual numeric crossing via env-receipt | n/a | 1.0 | substrate fix landed |
| M8 | Round completion rate | 0/2 = 0% (still TODO) | **TBD** (round in flight; both still TODO at boot) | 1.0 | ≥0.80 | TBD |
| M9 | Commits per slice | 0 | **TBD** | 4 | ≥1 | TBD |
| M10 | Operator-intervention rate | ~0.43 (3 of 7 turns) | **0/2 turns so far** (boot turn + this report; operator has not flagged anything broken) | unknown | ≤0.10 | structural shape ✅ |
| M11 | Token cost per slice | uncaptured | **boot turn ≈ 8 prose-VM Bash calls + 3 Writes** (vs. v1 boot's ~5 Bash calls); slight overhead | n/a | track | +overhead, expected |
| M12 | Time-to-first-commit | >30 min, never | **TBD** | unknown | ≤20 min | TBD |

## Structural improvements measured at boot

These are the fixes that landed regardless of how the round runs:

1. **M1 (mandate compliance) → 1.0.** The boot turn IS a prose VM run. There is no parallel bash path. The skill activation file (`~/.claude/skills/lord-v2/SKILL.md`) is 30 lines and points at the system; nothing else is reachable. Compare v1's 16 KB SKILL.md with bash sprinkled throughout.

2. **M3 (wake-up reliability) — structural fix.** v1's bug was `tail -F *.inbox.jsonl` glob expanding before the file existed. v2's spawn service pre-touches the round's inbox file before arming Monitor, so `tail -F` attaches successfully on the first event. (The substrate-level fix — `tail -F --retry` is not portable to BSD tail — is to use the ensure-touch pattern.)

3. **M6 (phantom-slice rate) — structural fix.** v1's risk-gate ran inline without verifying slug existence. v2's `risk-gate` service queries the ledger before clearing any slug, so phantom directives are caught at gate-time, not at pane-spawn-time.

4. **M10 (operator interventions) — shape fix.** v1's failure mode was "orchestrator narrates state, operator says 'broken'". v2's shape forbids narration without a fresh `probe.inbox` binding this turn. Inference is structurally absent. Whether this holds in practice depends on tick turns; boot turn has no inference shortcut.

## Honest unknowns

The metrics that depend on the spawned panes' actual behavior — M4, M5, M8,
M9, M12 — remain TBD until the round produces events.

M7 (pane-actual DSN) had been called out as "substrate bug below the prose
layer, v2 cannot fix here." That is no longer true. The substrate fix
landed at 2026-05-04T19:42Z:

- **Root cause:** `~/.claude/skills/lord/scripts/hook-db-canary.sh` line 13
  hardcoded `EXPECTED="postgresql://excelerator:excelerator_dev@127.0.0.1:15432/excelerator"`.
  The hook's SessionStart `additionalContext` told every spawned pane that
  excelerator was "lord-canonical", overriding `.env`-resolved DATABASE_URL
  for non-excelerator tenants.
- **Fix:** `EXPECTED` is now resolved per-tenant — first
  `state/config.json.dsn_overrides[$REPO]` (operator-curated docker→host
  translation), then `~/.claude/skills/slice-loop/state/tenants.json`
  `tenants[].db_dsn` matching `path == $REPO`. Unknown repos surface a
  refuse-to-assert warning instead of leaking excelerator's DSN.
- **Backup:** `hook-db-canary.sh.pre-multitenant-fix`.
- **Verification:** smoke-tested all three branches (artco, excelerator,
  unregistered repo). artco probe passes against `localhost:5432/artco`
  (after stripping prisma-only `?schema=…` param for libpq).

What remains TBD is M7's *numeric* crossing: that requires a fresh round
(post-env-receipt, post-substrate-fix) where panes write `env.receipt.json`
the orchestrator can verify against tenants.json. The artco-r1-v2 round
in flight pre-dates env-receipt; its M7 stays a structural claim. The next
round (artco-r2-v2 or any non-excelerator tenant round) will exercise the
full path end-to-end and convert M7 from `claimed_structural` → ✅.

## Cost note

Token cost (M11) is higher per turn for v2 because the prose VM walks
service-by-service with per-service workspace + bindings writes. For a
two-slice round that's tolerable; for a 16-slice round it scales linearly.
The win is in reduced operator interventions (M10) — fewer turns wasted
re-litigating misnarrated state. v2's value is end-to-end-cheaper, not
per-turn-cheaper.
