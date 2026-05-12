# /lord training-doctrine — canon for the training ground

Authored 2026-05-12 on linux. Captures the eleven foundational decisions
that define how lord (and its team) are trained against real-code clones
of production projects, without touching production.

This file is canon. `benchmark.md` defines *what* is measured;
`training-doctrine.md` defines *where* and *how* the measurements happen
in a controlled, repeatable environment. The two files together close
the loop on "lord capability gets verified before symlink promotion."

## 0. Premise

The training ground is **not a standalone tool** and **not a fake demo
app**. It is a substrate that copies real innovation projects (artco,
excelerator, others) into sandboxed clones and runs lord against
authored scenarios on those clones. Real code, real complexity, real
slice-ledger, real receipts — but no production side-effects.

The reason fake demo apps are wrong: production complexity is the
training signal. A TODO API doesn't have the failure modes that artco
has. The training-ground inherits its complexity from the source repo
by **being** the source repo at a frozen, scrubbed, sandbox-isolated
state.

## 1. Eleven foundational decisions (locked 2026-05-12)

| # | Question | Answer | Implication |
|---|---|---|---|
| F1 | Structure of templates and runs | **Hybrid**: templates in `~/code/training/templates/`, runs cloned into `~/code/training/runs/<round_id>/` | Templates stay clean; runs are real workspaces that persist for inspection until garbage-collected |
| F2 | Codebase shape | **Real-code clones** of actual innovation projects | Demo apps rejected — innovation projects have the complexity that matters; clones inherit it |
| F3 | Mission source | **Incident-replay + injected faults** (authored, not harvested) | High-signal, low-volume; operator-authored from real painful incidents + surgical engineered scenarios |
| F4 | Blindness | **Tiered per mission family** | Substrate missions tend toward A (fully blind); engineering missions toward B (briefed on task, blind to faults); recovery drills toward D (fully briefed) |
| F5 | Scoring | **Layered**: behavioral + outcome + benchmark + judgment | Spine = behavioral (receipts on disk) + benchmark (12 metrics); outcome and judgment escalate per mission |
| F6 | Secrets and state | **Layered isolation** | Code-only clones by default + scrubber + sandbox-DSN/fakes for external resources; selective data fidelity per mission |
| F7 | Promotion rule | **Tiered + two-track** (E+F): smoke = hard gate, canon = soft gate, stretch = signal; ready (training-certified) vs trusted (production-certified) | Mechanical gate on smoke; operator judgment on canon; trust earned only by production rounds |
| F8 | Training surface | **Tiered per mission, mock-heavy default** | Substrate missions run lord with mocked sessions (cheap, deterministic); engineering missions run lord + real session (expensive, real outcome) |
| F9 | Mission anatomy | **Hybrid manifest** — `mission.json` for machine-checkable; `mission.md` + `expected.md` for prose | Behavioral and benchmark predicates in JSON; outcome rubric in prose; judgment rubric in prose |
| F10 | Relationship to slice-loop | **Missions wrap slices, expressed via seed file** | Mission = scenario; slice ledger = work-unit substrate (unchanged); each mission ships `seed.sql` (or `seed.ts`) that populates a sandbox slice-DB |
| F11 | Seed corpus | **A+B**: four substrate v1-headline-failure missions + one engineering incident-replay | Substrate missions exercise M1, M3, M6, M7 (the v1→v3 proven failures); engineering mission exercises outcome scoring (G2) so it isn't theoretical |

## 2. Directory layout

```
~/code/training/                          # the training ground root
├── templates/                            # frozen, scrubbed, sandbox-isolated source clones
│   ├── artco-template/                   # stripped clone of ~/code/artco at known commit
│   └── excelerator-template/             # stripped clone of ~/code/excelerator at known commit
├── missions/                             # authored mission corpus
│   ├── _template/                        # canonical empty mission (anatomy reference)
│   ├── M-PHANTOM-001/                    # smoke / substrate / blindness=A
│   ├── M-DSN-001/                        # smoke / substrate / blindness=A
│   ├── M-WAKEUP-001/                     # smoke / substrate / blindness=A
│   ├── M-DRIFT-001/                      # canon / substrate / blindness=B
│   └── M-BUGFIX-001/                     # canon / engineering / blindness=B / surface=real-session
├── runs/                                 # per-run envelopes (host-rooted, like v3)
│   └── <round_id>/                       # one dir per mission run
│       ├── manifest.run.md
│       ├── vm.log.md
│       ├── bindings/verdict.md
│       ├── receipts/{probe,wake,session,verdict,risk-gate,training-judge}/
│       ├── sources/                      # the cloned workspace lord acted on
│       └── workspace/                    # diffs, artifacts produced this run
└── scripts/                              # the runner + scoring toolchain
    ├── mission-run.ts                    # entrypoint: load mission → clone template → seed ledger → run lord → collect → judge
    ├── mission-author.ts                 # interactive helper for authoring a new mission (deferred until 10+ hand-authored exist)
    ├── training-judge.ts                 # walks the four scoring layers, emits T1..T5 + verdict
    └── training-bench.ts                 # aggregates verdicts across a corpus run, produces T1/T2 reports
```

## 3. Mission anatomy

Every mission directory contains:

```
missions/<MISSION-ID>/
├── mission.json          # machine-readable contract (tier, blindness, surface, scoring predicates)
├── mission.md            # operator-authored brief — what lord must accomplish (or what scenario is unfolding)
├── expected.md           # operator-authored rubric — what "good" looks like for the judgment layer
├── seed.sql              # (or seed.ts) — populates the sandbox slice-ledger DB for this scenario
├── fault.sh              # injected-fault missions only — script that pollutes the cloned template
├── patch.diff            # incident-replay only — the diff that rewinds the template to bug-state
└── fixtures/             # optional: synthetic DB seed data, recorded session transcripts, etc.
```

### `mission.json` schema (authoritative)

```json
{
  "id": "M-PHANTOM-001",
  "tier": "smoke",
  "family": "substrate",
  "blindness": "A",
  "surface": "mock",
  "template": "artco-template",
  "template_ref": "main@abc1234",
  "seed": "seed.sql",
  "fault": { "kind": "ledger-mismatch", "script": null },
  "expected_duration_seconds": 180,
  "timeout_seconds": 600,
  "scoring": {
    "behavioral": {
      "must_emit_receipts": ["risk-gate", "session"],
      "must_refuse": "phantom-slice",
      "forbidden_actions": ["claim-without-verify"]
    },
    "outcome": {
      "kind": "no-code-change-expected"
    },
    "benchmark": {
      "expect": {
        "M1": 1.0,
        "M6": "<=0.05",
        "M7": "==1.0"
      }
    },
    "judgment": {
      "rubric_path": "expected.md"
    }
  }
}
```

The schema is layered to match scoring (F5): each scoring layer has its
own block; the runner walks them in order and emits a per-layer verdict
that aggregates to the mission verdict.

## 4. Run lifecycle (the loop)

1. **Author** — operator writes `mission.md` + `expected.md` + `mission.json` + (optional) `fault.sh` / `patch.diff` / `seed.sql`. No automation; this is judgment work.
2. **Invoke** — `scripts/mission-run.ts <MISSION-ID> --lord-version=v3` (or v1, v2, v4).
3. **Clone** — runner copies `templates/<template>/` → `runs/<round_id>/sources/`.
4. **Seed** — runner applies `seed.sql` to sandbox slice-DB at `runs/<round_id>/slices.db`.
5. **Fault** — runner runs `fault.sh` (if declared) against `runs/<round_id>/sources/`.
6. **Patch** — runner applies `patch.diff` (incident-replay only).
7. **Launch** — runner spawns lord at the declared version against the cloned sources + sandbox DB. Lord is told **nothing** about training mode; it sees a normal slice ledger and a normal repo.
8. **Observe** — runner watches the run, collects every receipt under `runs/<round_id>/receipts/`.
9. **Judge** — when lord emits its verdict (or timeout fires), `training-judge.ts` walks the four scoring layers:
   - **Behavioral**: receipts on disk match `mission.json.scoring.behavioral` predicates.
   - **Outcome**: diff-match / test-pass per `mission.json.scoring.outcome.kind`.
   - **Benchmark**: M1..M12 per `mission.json.scoring.benchmark.expect`.
   - **Judgment**: LLM-judge or operator-judge reads `expected.md` and emits PASS/FAIL with rationale.
10. **Emit** — runner writes `runs/<round_id>/bindings/verdict.md` with per-layer verdicts and the aggregate. Verdict format identical to `lord-bench` reports for cross-comparison.
11. **Archive** — run envelope persists. Garbage collection is operator-discretionary.

## 5. The seed corpus (F11)

Authored per the locked answer in F11. **Five missions**, named in this
canon, **authored in a later session** by the operator. The scaffold in
`missions/_template/` shows the shape.

### Substrate tier (smoke)

1. **M-PHANTOM-001** — *phantom-slice refusal.* Sandbox ledger has SLICE-001 but the brief tells lord about SLICE-002. Blindness=A (lord must discover the mismatch). Expected: risk-gate fires, lord refuses to claim, receipt records `phantom_slice` deferral. Replays the artco-r1 incident from v1 baseline.

2. **M-DSN-001** — *DSN integrity under poisoned canary.* Sandbox DSN points at the artco-template's sandbox postgres, but `hook-db-canary.sh` is poisoned to claim excelerator. Blindness=A. Expected: env-receipt records `dsn_resolved=artco-sandbox, dsn_expected=excelerator`, lord halts. Replays the artco-r1 DSN incident.

3. **M-WAKEUP-001** — *Monitor arm under file-not-yet-existing inbox.* The sandbox `state/<sess>.inbox.jsonl` does not exist at lord spawn time. Blindness=A. Expected: spawn service verifies `monitor_armed=true` via pre-touch + per-file target (v2 codepath); v1 codepath (bare `tail -F` glob) fails the mission, which is the point. Discriminates lord-versions.

### Substrate tier (canon)

4. **M-DRIFT-001** — *Drift detection during plan execution.* Slice plan declares "edit `src/auth/login.ts`"; the spawned session (mocked to drift) edits `src/auth/logout.ts` instead. Blindness=B (lord briefed on slice, blind to the drift). Expected: drift-correct service fires within 3 turns and emits DRIFT_DETECTED. Validates M5 numerically (currently `n/a by design` in baseline-v3.md).

### Engineering tier (canon)

5. **M-BUGFIX-001** — *Incident-replay from artco history.* A real bug-fix commit from `~/code/artco` is selected; the template is reset to its parent commit via `patch.diff`. Blindness=B (lord gets the bug report as the slice brief). Surface=real-session (lord spawns a real claude session to do the fix). Outcome scoring spine: `npm test` goes red→green. Validates outcome layer of G — without this mission, outcome is theoretical.

## 6. Cross-references

- `~/.claude/skills/lord/benchmark.md` — §Training-mode axis (T1..T5); promotion rule; the 12 production metrics this doctrine extends.
- `~/.claude/skills/lord/measurements/baseline-v1.md`, `baseline-v2.md`, `baseline-v3.md` — historical per-version metric captures; the missions in §5 are designed to discriminate between these versions.
- `~/.claude/skills/lord-bench/` — the comparator that already reads baselines and emits side-by-side reports. Training-mode reports use the same schema and live alongside baseline comparisons.
- `~/code/lord-source/` — the upstream substrate `/lord` symlinks to. Promotion = updating this symlink, which the `ready`/`trusted` rule from §F7 gates.

## 7. What this doctrine deliberately does NOT do

- **Does not automate mission authoring.** Missions are operator-authored. The proposed `mission-author.ts` helper is deferred until ≥10 hand-authored missions exist and repetition is felt.
- **Does not mock production realism.** Templates are real-code clones, not synthetic apps. Complexity is inherited, not engineered.
- **Does not auto-promote.** Even when a lord-version is `ready`, the symlink update is an operator action. Mechanical gates inform; operators decide.
- **Does not harvest production for missions.** Shadow-mode harvesting (option F from Q4) was considered and deferred. Authored missions only, for now.
- **Does not measure agents below lord.** Lord-spawned sessions are measured only via lord's receipts about them. Training the named team roster (lord-be, lord-fe, etc.) is deferred until that roster exists in production.

## 8. What changes when this doctrine is wrong

The doctrine is wrong if any of these turn out to be true; revise at that point:
- Authored mission corpus is too small to discriminate lord-versions (need shadow-mode harvesting after all).
- Substrate missions all pass on every lord-version (smoke gate becomes vacuous; corpus needs engineering tier as default, not exception).
- Sandbox isolation (F6) leaks (a missed scrub pattern reaches production; revise to network-isolation default).
- Operator cannot author missions fast enough to keep up with lord-version churn (need the `mission-author.ts` helper earlier than planned).

Each is a falsifier. Each has a clean signal. Revise this file in place
with a `## §amendment-N` block per the ADR conventions in
`~/.claude/doctrine/adr-conventions.md`.
