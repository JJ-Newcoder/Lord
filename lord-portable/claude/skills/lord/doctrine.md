# /lord doctrine — single source of truth (v1 + v2 shared)

Authority: this document binds both `~/.claude/skills/lord/SKILL.md`
(bash-imperative skill) and `~/.claude/skills/lord-v2/system/index.prose.md`
(OpenProse system). Where either entry-point conflicts with this file, this
file wins. Last revised by LORDFIX-OBS-001 (2026-05-05).

## 1. Manifests

- One manifest per round at `~/.claude/skills/lord/state/<round_id>.json`.
- Schema: `{session, version, host_repo, policy, last_seen_event_id,
  inbox_path, monitor_armed_at, panes[]}`. v2 adds `receipt_verified`,
  `receipt_unverified`, `m7_value`.
- Manifest writes are append/update only. `slices.status` is owned by
  `slice-claim` / `slice-close`, never by /lord.
- A manifest is written ONLY after `lord-tmux.sh start-here` returns 0 —
  no half-state manifests.

## 2. Events (slice_events ledger)

- Every pane emits via `scripts/slice-event.ts --slug $SLICE_SLUG --type
  <EVENT_TYPE> --payload-json '{...}'` against the host-repo's tenant DSN.
- Canonical lifecycle:
  `CREATED → PLAN_PRESENTED → STATUS_CHANGED→IN_PROGRESS →
   [FILE_LOCK_ACQUIRED/RELEASED]* → COMMIT_LANDED+ →
   CLOSED → STATUS_CHANGED→{DONE|PARTIAL|FAILED|BLOCKED}`.
- Deviation = lifecycle violation surfaced as `DRIFT_DETECTED`
  (drift_kind=`idle_too_long` or `lifecycle_violation:*`).
- The `lord-daemon` LaunchAgent (`com.lord.daemon`) subscribes to the
  `slice_event` Postgres NOTIFY channel and:
  1. Appends every event to `state/<sess>.inbox.jsonl` (per-session inbox).
  2. For wake-up classes (see § 5), additionally appends a one-line summary
     to `state/orchestrator-wakeups.jsonl` via `emitWakeup`
     (`lord-daemon.ts:82–113`).

## 3. Hooks (Claude Code lifecycle)

Configured in `~/.claude/skills/lord/state/spawned-settings.json` and loaded
into every spawned pane via `claude --settings`:

- **SessionStart**: `hook-session-started.sh` (emits SESSION_STARTED),
  `hook-db-canary.sh` (DSN-shadow warning), `hook-context-loader.sh`
  (injects slice body + ADRs ≤ 8 KB).
- **PostToolUse Bash**: `hook-commit-observer.sh` matches `git commit`
  invocations and emits `COMMIT_LANDED` with sha + subject + ADR refs.
- **Notification**: `hook-notification-routed.sh`.
- **Stop**: emits `WORK_IDLE`, then runs `hook-lifecycle-violation.sh`
  which publishes `DRIFT_DETECTED(idle_without_claim)` /
  `DRIFT_DETECTED(idle_without_close)` when applicable.

**Decommissioned (LORDFIX-OBS-001):** the `PreToolUse / ExitPlanMode`
hook (formerly `hook-plan-presented.sh`). Claude Code 2.1.128 silently
overrides settings-tier `permissions.defaultMode: "plan"` and
`--permission-mode plan` against the user's global
`skipAutoPermissionPrompt: true`. The hook never fired in production. The
script file remains on disk for forensic reference but is no longer wired
into `spawned-settings.json`.

## 4. Plan-gate semantics (BINDING — manual-emit rail)

The plan gate exists so the orchestrator can approve or refine a worker's
approach BEFORE code is written. The implementation is the manual-emit
rail (canonical since LORDFIX-OBS-001):

1. Worker's first non-trivial reply MUST end with a fenced markdown block
   tagged `plan` containing the plan in full.
2. Immediately after rendering the block, the worker MUST run:
   ```
   DATABASE_URL=$LORD_DSN \
     npx tsx scripts/slice-event.ts --slug "$SLICE_SLUG" --type PLAN_PRESENTED \
     --payload-json '{"pane_id":"'"$TMUX_PANE"'","plan_summary":"<one-line>","emit_source":"worker_plan"}'
   ```
3. The worker then halts with the cooperative-rail marker
   `Halting. Awaiting orchestrator verdict via tmux send-keys.` and a bare
   `❯` prompt.
4. Verdicts are delivered as PROSE via
   `~/.claude/skills/lord/scripts/lord-tmux.sh send <tmux_target> "<text>"`.
   Numeric keystrokes (`1/2/3/4`) are forbidden against cooperative-rail
   panes — they land as literal text and the pane never resumes.

`emit_source` discipline:
- `worker_plan` — canonical (worker's own emit).
- `manual_backup` — DEPRECATED legacy fallback when the hook used to fail;
  no longer expected.
- `orchestrator_synthetic` — only used by `test-monitor-channel.sh`; the
  orchestrator never injects synthetic plan events into a live round.

## 5. Monitor wake-up contract (BINDING)

**Single-file rail.** The orchestrator's Monitor MUST tail the single
sequential file `~/.claude/skills/lord/state/orchestrator-wakeups.jsonl`,
NOT a glob over per-session inbox files. Reason: macOS BSD `tail -F`
expands a glob ONCE at startup and never rescans the directory; new
per-session inbox files created after Monitor arms are silently dropped
(LORDFIX-OBS-001 diagnosis evidence).

Canonical command:
```
tail -F ~/.claude/skills/lord/state/orchestrator-wakeups.jsonl \
  | grep --line-buffered -E '"event_type":"(PLAN_PRESENTED|DRIFT_DETECTED|CLOSED|LIFECYCLE_VIOLATION|STUCK_DETECTED|COMMIT_LANDED|STATUS_CHANGED)"'
```

Wake-up classes (the seven values above are exactly the set `emitWakeup`
publishes). `awaiting_input:true` payloads route through `emitWakeup`
under their canonical event_type — no separate regex alternation needed.

**Re-arm unconditionally.** `/clear` and conversation compaction silently
drop the channel; the only correctness guarantee is unconditional re-arm
on every `/lord` invocation. If `Monitor` is unavailable, surface that
fact to the operator and fall back to per-turn polling of
`orchestrator-wakeups.jsonl`.

**Doorbell + body.** The wakeups log is a doorbell carrying
`{ts, event_id, slug, event_type, session}`. Full payload (including
`awaiting_input` flags, `to_status`, etc.) lives in the per-session inbox
`state/<sess>.inbox.jsonl`. The orchestrator reads the per-session inbox
on demand AFTER waking from the doorbell — wake-then-fetch.

**Self-test.** `~/.claude/skills/lord/scripts/test-monitor-channel.sh`
emits a synthetic line and asserts a `tail -F | grep` subscription
delivers it within 5 s. Green = the wakeup channel is functional.

## 6. FILE_LOCK rails

Workers MUST emit `FILE_LOCK_ACQUIRED` before any write to a path declared
in the slice's `## Scope: In` section, and `FILE_LOCK_RELEASED` after the
final write to that path in the same turn. Path arguments are absolute
(prefixed with `/Users/...` or `~/...`) so the bus shows full provenance.

This rail enables:
- Cross-pane conflict detection (the daemon's risk-gate observes overlap).
- Audit trail for which pane mutated which file in a round.
- Detection of writes-without-lock (`DRIFT_DETECTED(unlocked_write)`).

## 7. Probe-before-narrate (BINDING)

Every state report MUST be backed by a fresh on-disk probe of three
sources, in this order:

1. `slice-list --json` (host-repo–scoped).
2. `tail -n 50 ~/.claude/skills/lord/state/<sess>.inbox.jsonl`.
3. `tmux capture-pane -t <pane.tmux_target> -p -S -120`
   (only on stuck or uncertain panes).

Synthesizing state from prior-turn memory or "last I saw" is a violation.

The cockpit-navigator prose VM is conditional, NOT per-turn:
- run on stuck escalation (≥300 s silence + inconclusive bash probes),
- on operator-explicit deep-observation request,
- on `DRIFT_DETECTED` cross-source classification.

## 8. Tracker doctrine (v4)

**/lord is a tracker. Workers spend the tokens. /lord judges receipts.**

/lord (v1 and v2) does exactly four things: spawn, track, judge, surface.
/lord MUST NOT read worker source files outside the slice body and the
worker's git diff. Code review happens inside the campaign by the slice's
own reviewer agent. The orchestrator's verdict is structural, not
stylistic.

Token budget per turn ~5× lower than v3. Reading whole files or running
the full prose VM every turn = doctrine violation.

## 9. Substrate paths (canonical)

| Concern | Path |
|---|---|
| Manifests | `~/.claude/skills/lord/state/<round_id>.json` |
| Per-session inbox | `~/.claude/skills/lord/state/<sess>.inbox.jsonl` |
| Wakeups doorbell | `~/.claude/skills/lord/state/orchestrator-wakeups.jsonl` |
| Daemon log | `~/.claude/skills/lord/state/daemon.log` |
| Pane settings | `~/.claude/skills/lord/state/spawned-settings.json` |
| Spawn directive template | `~/.claude/skills/lord/templates/spawn-directive.md` |
| Hooks | `~/.claude/skills/lord/scripts/hook-*.sh` |
| Daemon | `~/.claude/skills/lord/scripts/lord-daemon.ts` (LaunchAgent: `com.lord.daemon`) |
| Tmux driver | `~/.claude/skills/lord/scripts/lord-tmux.sh` |
| Renderers | `~/.claude/skills/lord/scripts/lord-render-{spawn,status}-block.ts` |

## 10. Cross-references

- v1 SKILL.md: `~/.claude/skills/lord/SKILL.md` — bash-imperative entry,
  thin router over this doctrine.
- v2 system: `~/.claude/skills/lord-v2/system/index.prose.md` —
  OpenProse-shaped entry, thin router over this doctrine.
- Skill delta (v1 vs v2 divergences resolved here):
  `~/.claude/skills/lord/state/lordfix-obs-001-skill-delta.md`.
- Campaign-slice doctrine:
  `~/.claude/skills/slice-loop/doctrine-campaigns.md`.
- ADR-145 (slice_event Postgres channel + daemon supervision): host repo.
