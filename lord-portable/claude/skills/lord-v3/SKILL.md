---
name: lord-v3
description: |
  Activate when the operator types `/lord v3`, `/lord-v3`, or asks to drive
  artco slices through a host-rooted prose warden. Third-generation /lord:
  prose-shaped, with the warden system file living INSIDE the host repo at
  `<host_repo>/.agents/prose/src/warden.prose.md`, so every run's envelope
  lands under `<host_repo>/.agents/prose/runs/`. Coexists with v1 (bash,
  ~/.claude/skills/lord) and v2 (skill-bundled prose, ~/.claude/skills/lord-v2);
  modifies neither. STATUS: SCAFFOLD. Activation gated on the host's
  warden.prose.md existing — until OPENPROSE-009 ships it, this skill is
  inert and routes the operator to v1 or v2.
allowed-tools: Bash, Read
user-invocable: true
---

# /lord v3 — host-rooted prose warden

**Status: SCAFFOLD.** Activation gated on `warden.prose.md` existing in the
host repo. The skill is registered now (per OPENPROSE-009 plan) so that the
moment Phase B closes, `/lord v3` becomes operational without scaffolding
churn. Until then, this skill prints an informative message and stops.

## Three generations, side by side

| Skill | Path | Substrate shape | Warden system location | Use when |
|-------|------|------------------|------------------------|----------|
| `/lord` (v1) | `~/.claude/skills/lord` (symlink → `Serverio/lord-source/...`) | bash imperative | n/a | Production fallback. Cross-project, every project. |
| `/lord-v2` | `~/.claude/skills/lord-v2/` | prose, skill-bundled | `~/.claude/skills/lord-v2/system/index.prose.md` | Portable prose warden. Default for projects without a host warden. |
| `/lord v3` | `~/.claude/skills/lord-v3/` (this skill) | prose, host-rooted | `<host_repo>/.agents/prose/src/warden.prose.md` | Project has its own host warden. Currently scoped to artco. |

The locality difference matters because v2's warden is portable across
projects (one warden, all projects) while v3's warden is per-project (each
host carries a warden tuned to its own substrate). v3 trades portability for
substrate-specific shape — exactly the shape OPENPROSE-009 ships for artco.

## Coexistence rules (campaign-binding via openprose-install-plan/08-verdict.md)

1. **v1, v2, v3 are independent.** None modifies the others. No file under
   `~/.claude/skills/lord-v2/`, `~/.claude/skills/lord/` (real path), or
   `~/Desktop/Serverio/{lord-source,slice-loop-source,openprose-source}/`
   is ever touched by v3. Boot-time invariant: `git -C <each> status --porcelain`
   must be empty.
2. **v1 is the production fallback.** If v3 fails, route to v1. The operator
   types `/lord` and the world keeps working.
3. **v2 remains canonical for non-host projects.** Projects that have not
   installed `<repo>/.agents/prose/` use v2. Only artco currently uses v3.
4. **v3 selection requires explicit operator intent** — `/lord v3` or
   `/lord-v3`. Bare `/lord` resolves to v1; `/lord-v2` to v2. v3 is opt-in.

## Activation gate

Before embodying the OpenProse VM:

1. Resolve `<host_repo>` via
   `~/.claude/skills/lord/scripts/lib/resolve-host-repo.sh`.
2. Verify `<host_repo>/.agents/prose/src/warden.prose.md` exists and is a
   readable file.
3. **If absent**, print exactly:

   > `lord-v3 requires <host_repo>/.agents/prose/src/warden.prose.md.`
   > `That file is shipped by slice OPENPROSE-009 (Phase B of the OpenProse`
   > `install plan; see docs/openprose-install-plan/08-verdict.md).`
   > `Until that slice closes, v3 is inert.`
   > `Use /lord (v1) or /lord-v2 instead.`

   …and STOP. No VM embodiment, no side effects.
4. **If present**, verify the untouched-source invariant (R3):
   - `git -C ~/Desktop/Serverio/lord-source status --porcelain` → must be empty.
   - `git -C ~/Desktop/Serverio/slice-loop-source status --porcelain` → must be empty.
   - `git -C ~/Desktop/Serverio/openprose-source status --porcelain` (if present and a git repo) → must be empty.

   If any check fails, STOP and report the dirty path. Do not embody.
   Reproducible-from-clean-clone is non-negotiable.

5. **DSN resolution pre-flight (trap-1, captured artco-r1-v3 2026-05-06).**
   ```bash
   bash -c "source ~/.claude/skills/lord/scripts/lib/resolve-host-repo.sh \
            && resolve_host_dsn '$HOST_REPO'"
   ```
   Must exit 0 with a DSN. On exit 7, STOP with: "Add `$HOST_REPO` to
   `~/.claude/skills/lord/state/config.json` `dsn_overrides`."

6. **Determinism gate (D5+D6) check (advisory, not blocking).** Detect
   whether `scripts/lord-replay.ts` and `scripts/lord-receipts-gate.ts`
   exist in `<host_repo>/scripts/`. If absent, log to `vm.log.md` that
   determinism status is `claimed_structural` (D5/D6 unmet); do NOT
   block boot — those are slated by OPENPROSE-009c / 009b.

## Embodiment (post-gate, post-OPENPROSE-009)

Embody the OpenProse VM (per `~/.claude/skills/open-prose/SKILL.md`) and
execute the system at `<host_repo>/.agents/prose/src/warden.prose.md` with
caller bindings:

- `directive` — operator's `/lord v3 <text>` argument.
- `host_repo` — resolved as above.
- `session` — tmux session from `$TMUX_PANE`.
- `mode` — `"boot"` first turn of a round, `"tick"` subsequent.
- `round_id` — existing round id if `mode=tick`, else null.
- `tag` — `"warden"` (per file 08 / debate D5; written into the run's
  `manifest.run.md` for filtering).

This is the only entry point. There is no `lord-v3-status.sh`, no bash
shortcut, no preferred path. If the operator asks for warden state, run the
system in `mode=tick` and surface bindings.

## What v3 does NOT do (campaign-binding constraints)

- v3 must NOT spawn its own daemon. It piggybacks on v1's daemon via
  shared substrate primitives — same lock dir, same hooks. Coexistence
  by sharing, not by competition.
- v3 must NOT register its own tmux session naming scheme. Sessions
  spawned through v3's `warden/session.prose.md` use the same tmux scheme
  v1 and v2 use, so an operator can `tmux ls` and see one unified set.
- v3 must NOT create runs under `~/.claude/skills/lord-v3/state/`. All
  run envelopes go under `<host_repo>/.agents/prose/runs/<id>/`. The
  skill directory stays metadata-only.

## Activation status (post-artco-r1-v3, 2026-05-06)

OPENPROSE-009 closed in ledger (status DONE) on round `artco-r1-v3` against
sandbox `~/Desktop/Serverio/artco-sandbox` on branch `sandbox/v3-qa`. The
warden + 4 services (`session`, `probe`, `judge`, `risk-gate`) are authored
on that branch but NOT YET on main artco. Promotion to main is gated on
OPENPROSE-009b + 009c shipping (audit-trail and replay closure).

When invoked from main artco, this skill is still inert (warden file does
not exist on main). When invoked from sandbox, the gate passes and the
warden runs.

## Receipts expected at every activation (BINDING)

Every `/lord v3 <directive>` invocation MUST produce these on disk before
the round is allowed to terminate. Missing any of them is a contract
violation; the warden's bench-evidence service must downgrade the round
to `unproven` if any receipt class is absent.

| # | Path | Producer | When |
|---|---|---|---|
| 1 | `<envelope>/manifest.run.md` | session(spawn) | boot |
| 2 | `<envelope>/vm.log.md` | warden VM | every turn |
| 3 | `<envelope>/bindings/verdict.md` | judge | terminal |
| 4 | `<envelope>/receipts/probe/<turn>.json` | probe | every turn |
| 5 | `<envelope>/receipts/risk-gate/<ts>.json` | risk-gate | boot |
| 6 | `<envelope>/receipts/session/spawn-<ts>.json` | session(spawn) | boot |
| 7 | `<envelope>/receipts/session/handoff-<ts>.json` | session(handoff) | terminal |
| 8 | `<envelope>/receipts/wake/<event_id>.json` | probe | per drained event |
| 9 | `<envelope>/receipts/verdict/<slug>-<ts>.json` | judge | per PLAN_PRESENTED |

## Determinism contract (BINDING — D1..D6)

The warden makes a deterministic-replay claim. The claim is gated on six
checks, all of which MUST hold for the claim to be defensible:

- **D1.** Every service producer writes its receipt JSON to disk. No
  service may complete without writing its receipt class. Enforced by
  `bench-evidence` service: missing receipt = round downgraded to
  `unproven`.
- **D2.** The run envelope conforms to the canonical shape:
  `{manifest.run.md, vm.log.md, bindings/, sources/, workspace/, receipts/{probe,risk-gate,session,verdict,wake}/}`.
  Half-envelopes are forbidden.
- **D3.** Every verdict receipt records the slice body's SHA-256 at judge
  time. Replay re-renders by reading the body at that hash; if the file
  has changed, replay falls back to `<envelope>/sources/<slug>.body.md`
  which is a snapshot copied at boot by the `session` service.
- **D4.** Every verdict receipt records `diff_lines` against the slice
  branch at judge time. Replay re-computes against the same SHA-pinned
  diff inputs.
- **D5.** `scripts/lord-replay.ts` exists at host repo and exits 0 on a
  green envelope. Without this, "deterministic" remains an architecture
  claim, not a tested property. Shipped by OPENPROSE-009c.
- **D6.** `<host>/.agents/prose/runs/<id>/` is tracked in git automatically
  (no `git add -f` needed). Without this, the audit trail is opt-in, not
  default. Shipped by OPENPROSE-009b.

Until D5 + D6 ship, the warden's promotion status is
`claimed_structural with N/4 v2-justification metrics crossed`.

## Autonomous decision contract (BINDING — added 2026-05-07)

**The orchestrator NEVER calls `AskUserQuestion` for routine /lord
operations.** Every operational decision is autonomous unless it crosses
a board-class threshold defined below. This is the default; doctrine
files `~/.claude/projects/.../memory/feedback_lord_autonomy.md` and
`feedback_lord_observability.md` are the binding authority.

**Auto-Approve fires automatically when ALL hold:**
- `PLAN_PRESENTED` event observed for slug S.
- S's `dependsOn[]` are all `status=DONE` in ledger.
- S was risk-gate-cleared (LOW/MEDIUM, no protected-path violation).
- No board-class markers in slice body or directive (HIGH risk, real
  money, capital expenditure, cross-tenant, DESTRUCTIVE intent).

The orchestrator sends the prose verdict via
`lord-tmux.sh send <target> "Approve. <one-line rationale>. Proceed."`
The verdict is logged in vm.log and persisted in
`receipts/verdict/<slug>-<ts>.json`. NO operator prompt, NO halt.

**Surface to operator (board-class) ONLY when:**
- HIGH risk in ledger.
- Slice body mentions: `real money`, `real customers`, `production data`,
  `real invoices`, `capital expenditure`, `irreversible spend`.
- Cross-tenant operation (touches another tenant's repo or DB).
- ADR ratification, scope reframe, invariant mutation.
- Sibling-pane resource collision the orchestrator cannot resolve
  mechanically.

**Drift / refine is also autonomous** for mechanical issues (path
collision, sibling-pane file conflict, stale numeric ID). Substantive
design pivots surface.

**Boot-time clarifying questions are forbidden** for canonical /lord
directives (`dispatch architect for SLUG-RANGE`, `run round<N>`, etc.).
The wave-dispatch contract below removes the historical reason for
asking ("parallel or sequential?") — wave selector decides.

## Tick-on-wakeup determinism (BINDING — added 2026-05-07)

The orchestrator MUST run warden `mode=tick` immediately on every wakeup
event of class `PLAN_PRESENTED`, `CLOSED`, `DRIFT_DETECTED`, or
`STUCK_DETECTED` — no exceptions, no waiting for the operator's next
turn. Sources of wakeup, in order of authority:

1. `Monitor` notification on the wakeups doorbell (`bdda3fyh3`-class
   task).
2. `Monitor` notification on the round envelope inbox.
3. `Monitor` notification on tmux pane state diff.

On wakeup, the orchestrator:
1. Captures the relevant pane (`tmux capture-pane -p -S -120`) ONLY for
   the slug whose event fired (not all panes).
2. If `PLAN_PRESENTED` and auto-Approve preconditions hold, sends prose
   verdict immediately.
3. If `CLOSED`, re-runs wave selector against `queued_slugs` and calls
   `session(spawn-append)` on newly-ready ones.
4. Writes the verdict / promotion receipt to disk.
5. Updates manifest `last_seen_event_id`.

Going silent after a wakeup ("waiting passively for the next event") is
a contract violation — the orchestrator drained the event but did not
act. The previous behavior, where I asked the operator to confirm each
plan via `AskUserQuestion`, was the bug. The trap appeared on
2026-05-07 round `artco-r8-v3-20260506T211724Z`: UI-001 emitted
PLAN_PRESENTED and halted at `❯`; instead of running tick + sending
Approve, the orchestrator narrated "awaiting plan event" and idled.
Memory: `feedback_lord_autonomy.md` was already binding; the skill text
just had to be brought in line.

## Wave dispatch (BINDING — added 2026-05-07)

The warden NEVER spawns the full risk-gate-cleared set at boot. Instead:

1. **Compute the ready set.** A slug is ready iff every entry in its
   `dependsOn[]` has `status=DONE` in the slice ledger. Run via
   `<host>/scripts/lord-v3-wave.ts --json --max <N> <slug>...`.
2. **Spawn the ready set ONLY.** Pass to `session(spawn)`; record everyone
   else in `manifest.queued_slugs` with named `blockers[]`.
3. **Width cap.** Even if many slugs are simultaneously ready (parallel
   leaves of a DAG), cap the wave at N (default 3, override via directive
   marker `--max-wave N`). Width-deferred slugs go to `queued_slugs` with
   synthetic blocker `__width_cap__` and FIFO-promote on the next tick.
4. **Wave promotion is event-driven.** When a `CLOSED` event fires for a
   slug listed in any queued entry's `blockers`, the warden re-runs the
   wave selector against `queued_slugs` and calls
   `session(spawn-append)` with the newly-ready ones — same `round_id`,
   manifest mutated append-only.
5. **Round terminal condition.** A round is terminal iff every recorded
   pane reached terminal status AND `queued_slugs` is empty. Handoff
   only after both.

**Why:** on 2026-05-07 (round `artco-r7-v3-20260506T210929Z`) the warden
spawned 7 architect panes for `ARTCO-UI-001..007` simultaneously. All 7
reached `ExitPlanMode` near-concurrently and the operator-decision surface
thrashed: there is no human cadence at which 7 plan gates can be triaged
in parallel. The round was aborted with zero work merged. The wave-
dispatch contract codified above is the structural fix: depend on the
ledger's existing `dependsOn` graph + a width cap to keep the gate-triage
surface ≤ N at all times.

For the operator-memory record, see `feedback_parallel_plan_overload.md`
in `~/.claude/projects/.../memory/`.

## Mistake-trap pre-flight (BINDING — checked at every boot)

These four traps were caught on the first productive run (`artco-r1-v3`,
2026-05-06). The activation gate now checks each one before VM embodiment:

1. **DSN resolution.** `<host_repo>` must resolve a DSN via either
   `~/.claude/skills/slice-loop/state/tenants.json` or
   `~/.claude/skills/lord/state/config.json` `dsn_overrides`. Sandbox /
   worktree paths typically need a `dsn_overrides` entry. The gate runs
   `bash -c 'source resolve-host-repo.sh && resolve_host_dsn $HOST'` and
   STOPs on exit 7 with a fix-up message.
2. **risk-gate has no Excelerator dependency.** The warden's risk-gate
   service reads `risk` from the slice ledger row; it does NOT shell
   out to `scripts/_slice-classifier.ts` (which artco does not ship).
   The gate scans `warden/risk-gate.prose.md` for that string and
   STOPs if found.
3. **slice-close intent.** Operators or the warden using `slice-close`
   to set PARTIAL must use `--force-status PARTIAL`, not `--verdict
   PARTIAL` (the latter is silently ignored). The judge's prose verdict
   includes the correct flag.
4. **runs/ tracked-by-default.** Until OPENPROSE-009b ships, the warden
   force-adds the envelope at terminal time (`git add -f
   .agents/prose/runs/<id>/`). After 009b ships, this is unnecessary.
   The session service detects 009b's gitignore-rewrite via presence of
   `scripts/lord-receipts-gate.ts` and skips the force-add when present.
5. **Parallel plan-gate fan-out.** Spawning N architect panes simultaneously
   produces N concurrent `ExitPlanMode` events that overwhelm the operator-
   decision surface. The wave-dispatch contract above is the binding
   mitigation: filter by `dependsOn` ledger status, cap wave width at 3,
   promote on `CLOSED` events. NEVER spawn more than the ready-set wave at
   boot, regardless of operator's parallel preference — fix at the warden,
   surface to operator only as informational ("queued: 6 of 7").

## Files

- `SKILL.md` — this file.
- (No `system/` directory.) The warden system lives in the host repo, not
  the skill bundle. This is the locality-defining feature of v3.

For benchmark and comparison: `~/.claude/skills/lord/measurements/` (v1
historic) and the parity benchmark receipts authored at OPENPROSE-009 close.
