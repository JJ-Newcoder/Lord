# lord-v4 doctrine — v3-mirror with substrate-delta

Authored by ARTCO-V4-005 on artco-r2-v3-resume (2026-05-06). Companion to
`SKILL.md`. This file is the source-of-truth for v4's invariants, its
relationship to v3, and the deltas the substrate swap (Zellij + Docker +
Temporal) introduces.

## v3 invariants inherited verbatim

The following are reproduced from `~/.claude/skills/lord-v3/SKILL.md`
without modification. v4 inherits them all. Any drift is a doctrine bug.

1. **R3 catastrophic invariant.** `git -C` clean for `lord-source`,
   `slice-loop-source`, `openprose-source` (when present) before every
   boot. Boot is refused otherwise.
2. **Run envelope is host-local.** Every run produces
   `<host_repo>/.agents/prose/runs/<round_id>/` with the canonical
   envelope. No run state under `~/.claude/skills/lord-v4/state/`.
3. **Receipts are mandatory.** Each producer service writes its receipt
   kind to `<envelope>/receipts/<kind>/`. Missing receipts are a contract
   violation.
4. **Token discipline.** The warden does not read worker source files.
   Verdicts come from (a) slice's `## Done-when` section, (b) worker's
   `.slice/receipt.json`, (c) `git diff` against the slice's branch —
   plus, in v4, (d) Temporal workflow completion signal once V4-004
   closes.
5. **Evidence-bound narration.** No state claim without a fresh probe
   this turn. Inference from prior-turn memory is forbidden.
6. **Production fallback.** `/lord` (v1) never fails because of v4. v4 is
   strictly opt-in; bare `/lord` resolves to v1.
7. **Risk-gate ledger-only.** No Excelerator or external classifier
   dependency (v3 trap-2). Gate clears from slice-row state alone.
8. **DSN resolution before any ledger write** (v3 trap-1). Use
   `resolve_host_dsn` and never trust ambient `DATABASE_URL`.
9. **Slice-close uses `--force-status` when verdict ≠ DONE** (v3 trap-3).

## v4 substrate-delta clauses

These are the only doctrinal shifts vs v3. Each is justified by a
substrate property that did not exist in v3.

### Δ1. Multiplexer = Zellij (replaces tmux)

- v3's `lord-tmux.sh` produced `tmux_target = session:window.pane`.
  v4's session(spawn) produces `zellij_session = <name>` and
  `pane_id = <zellij_pane>`.
- The probe service drains `slice_events` identically (Postgres listener
  is substrate-agnostic), but the `pane_id` field now carries Zellij's
  identifier. Manifest schema accepts both for replay-tool back-compat.
- `tmux_send_keys` is forbidden in v4 services. Operator paste into a
  pane uses Zellij's `cli action write` (see V4-002 for the helper).

### Δ2. Execution = Docker devcontainer (replaces bare host)

- Each pane spawns inside a per-module Docker container (V4-003). The
  container id is recorded on the spawn receipt (D7).
- The worktree path is mounted into the container at the same absolute
  path so all `<host_repo>/...` references resolve identically inside
  and outside the container.
- Bare-host fallback is permitted ONLY while V4-003 is TODO. Once V4-003
  closes, `container_id == null` is a determinism violation (D7).

### Δ3. Workflow = Temporal (replaces inline slice flow)

- v3 dispatches verdicts inline within the warden's tick. v4 enqueues a
  Temporal workflow (`namespace=artco-v4`) keyed by slice slug. The
  judge service writes the workflow id onto each verdict receipt (D8).
- Temporal supplies the durable replay surface that closes determinism
  items D5+D6 (delivered separately by V4-006).
- Inline-dispatch fallback is permitted ONLY while V4-004 is TODO. Once
  V4-004 closes, `temporal_workflow_id == null` is a D8 violation.

### Δ4. Inline handoff (Trap-9 fix from artco-r2-v3)

- v3's session(handoff) shells out to
  `~/.claude/skills/lord/scripts/lord-handoff.sh`. v4 MUST NOT.
- v4's session(handoff) writes `<envelope>/handoff.md` directly using the
  OpenProse `write_file` primitive, then writes the handoff receipt and
  invokes `slice-close.ts` per pane.
- This decouples v4 from v1's bash substrate and removes a fragile R3
  coupling discovered in artco-r2-v3.

### Δ5. Warden-kind dual binding

- v4's activation gate accepts the warden file at either:
  - `<host_repo>/.agents/prose/src/warden-v4.prose.md` (canonical), or
  - `<experimental_root>/.agents/prose/src/warden.prose.md` (V4-001).
- This lets the V4-001 experimental track exercise v4 in a sandbox repo
  while the canonical artco repo also carries a v4 warden. Gate 2 of
  SKILL.md binds whichever exists; canonical wins on tie.

## Determinism contract: D1..D8

| # | Item | Inheritance | Status |
|---|------|-------------|--------|
| D1 | Manifest schema versioned | v3 verbatim | OK |
| D2 | Receipts append-only | v3 verbatim | OK |
| D3 | `last_seen_event_id` monotonic | v3 verbatim | OK |
| D4 | Inbox file pre-touched | v3 verbatim | OK |
| D5 | Replay tool reproduces verdict | v3 OPEN; closed in V4-006 |
| D6 | Per-round determinism receipt | v3 OPEN; closed in V4-006 |
| D7 | Spawn records Zellij + Docker | v4-only | gated on V4-002+V4-003 |
| D8 | Verdict records Temporal id | v4-only | gated on V4-004 |

D5+D6 are inherited as OPEN; v4 does not close them itself. V4-006 is the
designated slice. Until then, v4's posture on determinism is identical to
v3's. D7+D8 are vacuous while substrate gates fail.

## Trap inheritance + new traps

| Trap | Source | v4 status |
|------|--------|-----------|
| 1 — DSN resolution | v3 | inherited verbatim |
| 2 — risk-gate ledger-only | v3 | inherited verbatim |
| 3 — slice-close `--force-status` | v3 | inherited verbatim |
| 4 — runs/ tracked-by-default | v3 | inherited verbatim |
| 5 — bodyExists fails on worktree | slice-close | apply per Trap-7-of-V4-002 (`git checkout main -- .cortex-slices/<slug>.md`) |
| 9 — inline handoff (no `lord-handoff.sh`) | v4-new | enforced; see Δ4 |
| 10 — warden-kind ambiguity | v4-new | canonical wins; see Δ5 |

## v2-pattern exclusion

v2's prose-bound observation pattern (warden infers state from in-prose
narration without on-disk receipts) is forbidden in v4. Every state claim
MUST be backed by a fresh probe receipt. This matches v3 exactly.

## Promotion gate (per memory: feedback_promotion_gate)

v4 is not promoted over v3 by virtue of substrate alone. Promotion
requires:

1. Architecture claim — recorded in this doctrine.
2. Numeric benchmark — V4-009 receipt suite delivers M1..M12 across
   paired v3/v4 rounds.
3. Replayable receipt — V4-006 closes D5+D6 with deterministic replay.
4. Only then: production migration (out-of-scope here; tracked by V4-009
   and a future MIGRATION-V4-→PROD slice).

Structural fixes never count as success on their own. v4-005 ships the
artefacts; promotion is decided by V4-009's numbers, not by V4-005's
existence.
