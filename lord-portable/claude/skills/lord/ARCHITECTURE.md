# /lord — architecture reference

Companion to `SKILL.md`. The skill file carries the boot ritual, operator
protocol, and stop conditions; this file carries the substrate, pane lifecycle
contract, slice lifecycle hooks, and daemon supervision details extracted
verbatim from SKILL.md as of ROUND11-001.

## Substrate

- **Slice-loop** (ADR-143) is the lifecycle ledger. Tables `slices` + `slice_events` (migration 0078). Body files at `.cortex-slices/<SLUG>.md`. CLIs at `scripts/slice-{plan,claim,close,auto,list,session-list,payload-set}.ts`.
- **Protected-path classifier** runs inside `slice-plan.ts` via `scripts/_slice-classifier.ts`, reading the canonical manifest at `docs/Governance/protected-paths.json`. /lord calls `slice-plan`; it does not invoke the classifier directly.
- **Tmux** is the durable session host. Survives terminal close, SSH disconnect, Mac sleep.
- **Kitty / VS Code / Terminal.app** is the viewer. Operator attaches via `tmux attach -t <session>`.
- **Drivers** under `~/.claude/skills/lord/scripts/`:
  - `lord-tmux.sh` — `start-here | poll-target | capture-target | set-title | send | answer | exit | attach | kill`. Pane state derives from `slice_events` (ADR-145) — the cron-driven regex classifier (`lord-tick.sh` + `classify`/`poll`/`watch`) was retired in ROUND7-005.
  - `lord-slice-spawn.sh` — wraps `slice-plan.ts` with sensible defaults; passes `--paths` / `--adr-ref` / `--intent` / `--risk` through verbatim.
  - `lord-daemon.ts` — long-running supervised drainer for `slice_event` (ADR-145). Routes events to per-session inboxes and `tmux kill-pane` on terminal `STATUS_CHANGED`.
  - `state/<sess>.json` — per-session manifest (deps + slice slugs + tmux targets + UI stage).
  - `state/<sess>.inbox.jsonl` — daemon-write, orchestrator-read-and-truncate event ledger.

## Pane lifecycle emission — two-rail contract (v3.1, ROUND7-004)

Every pane spawned by `start-here` emits its lifecycle into `slice_events` along **two independent rails**. The rails are redundant by design: cooperation is fast and rich, coercion is dumb and unconditional. Either alone is insufficient; together they close the observation gap that the legacy `lord-tick.sh` regex classifier left open.

### Rail 1 — cooperative (directive-driven)

`start-here` injects a binding directive paragraph at the top of every Next-prompt body before piping it into the spawned `claude` process. The directive obliges the spawned session to:

- emit `COMMIT_LANDED` (via `npx tsx scripts/slice-event.ts --slug "$SLICE_SLUG" --type COMMIT_LANDED --payload-json '{"commit_sha":"...","commit_subject":"..."}'`) immediately after every `git commit` it lands inside the slice;
- halt at `ExitPlanMode` and wait for the operator's Approve / Refine / Reject verdict surfaced by /lord — silence is not assent.

The directive is prepended in-script (`lord-tmux.sh` → `start-here`) so the spawned session receives it as its first user message above its slice-specific prompt; it is not optional and not paraphrasable.

### Rail 2 — coerced (Stop hook)

`start-here` invokes claude with `--settings ~/.claude/skills/lord/state/spawned-settings.json --permission-mode plan`. That settings file declares a `Stop` hook (`type: command`) that runs unconditionally when the spawned claude finishes a turn:

```bash
cd "$REPO" && DATABASE_URL=... npx tsx scripts/slice-event.ts \
  --slug "$SLICE_SLUG" --type WORK_IDLE \
  --payload-json '{"pane_id":"<TMUX_PANE>","idle_seconds":1}'
```

`SLICE_SLUG` and `REPO` are `export`ed into the pane shell by the spawn shim before claude launches; `TMUX_PANE` is set by tmux itself for any process running inside a pane. The hook subprocess inherits all three. Because the harness — not claude — fires Stop hooks, this rail still emits even when claude refuses to cooperate, runs out of context, or crashes mid-turn.

### Why both

| Failure mode | Rail 1 alone | Rail 2 alone | Both |
|---|---|---|---|
| Claude ignores directive | silent | WORK_IDLE only | WORK_IDLE keeps daemon live |
| Commit without /exit | COMMIT_LANDED | silent until next turn-end | COMMIT_LANDED arrives in real time |
| Claude crashes mid-plan | silent | WORK_IDLE on harness shutdown | partial signal preserved |
| Operator kills pane externally | silent | silent (hook never fires) | silent — accepted; daemon timeouts cover this |

The two-rail contract is the sole source of truth for pane lifecycle. The cron-driven regex classifier (`lord-tick.sh` + `lord-tmux.sh classify/poll/poll-target/watch`) was deleted in ROUND7-005; do not reintroduce it.

## Slice lifecycle hooks (event-driven)

The orchestrator advances slice state during inbox drain. Triggers are inbox events, not cron ticks:

| Inbox event / operator action | Slice CLI invoked / orchestrator side-effect |
|---|---|
| Operator chose Approve in `AskUserQuestion` (after `PLAN_PRESENTED`) | `tmux send-keys -t <target> "1" Enter`; manifest stage→`plan_approved` |
| `STATUS_CHANGED → IN_PROGRESS` (slice-claim ran inside the pane) | manifest stage→`executing` |
| `STATUS_CHANGED → DONE / PARTIAL / FAILED / BLOCKED` | `lord-daemon` issues `tmux kill-pane -t <target>` automatically; orchestrator marks manifest stage→`done` |
| Operator chose Reject pre-claim | `slice-payload-set` rejection note; **no `slice-close` call** (slice stays TODO; never claimed) |
| Operator chose Reject post-claim | `slice-close --slug <slug> --blocker "rejected by operator"` (status → BLOCKED) |
| `DRIFT_DETECTED` | `slice-payload-set --slug <slug> --json '{"drift_log":[...]}'` |
| Refine in `AskUserQuestion` | `slice-payload-set --slug <slug> --json '{"refinement_log":[...]}'` |

`slice-close` has flags `--blocker REASON` and `--force-status DONE|PARTIAL|FAILED`. There is **no `--verdict` flag** and no CLI path to status `SKIPPED`. Do not invent flags.

## Daemon supervision & inbox-drain protocol (v3.0, binding)

The supervised daemon + per-session inbox is the **sole** transport for pane
lifecycle in v3.0. There is no cron-tick fallback; if the daemon is not
loaded, /lord is non-operational until it is.

### Components

| Component | Path | Role |
|---|---|---|
| LaunchAgent plist | `~/Library/LaunchAgents/com.lord.daemon.plist` (rendered from `~/.claude/skills/lord/com.lord.daemon.plist`) | Supervises the daemon; `KeepAlive=true`, `RunAtLoad=true`, throttled restart 5 s. |
| Daemon | `~/.claude/skills/lord/scripts/lord-daemon.ts` | Long-running Node process. Imports the listener lib, subscribes to `slice_event`, resolves session + pane by manifest scan, appends to inbox JSONL, and issues `tmux kill-pane -t <pane.tmux_target>` on terminal `STATUS_CHANGED` (DONE / PARTIAL / FAILED / BLOCKED). |
| Listener lib | `src/infra/db/slice-events-listener.ts` (project repo, ROUND7-002) | Raw `pg.Client` LISTEN/NOTIFY consumer; async iterator + reconnect. Override path via `LORD_LISTENER_LIB`. |
| Per-session inbox | `~/.claude/skills/lord/state/<sess>.inbox.jsonl` | Append-only ledger, one event per line. |
| Stdout / stderr logs | `~/Library/Logs/lord-daemon.log` / `lord-daemon.err.log` | One line per drained event for tail-debugging. |

### Install / uninstall

```bash
~/.claude/skills/lord/scripts/install-launchd.sh    # bootstrap (idempotent)
~/.claude/skills/lord/scripts/uninstall-launchd.sh  # bootout + remove plist
launchctl print gui/$(id -u)/com.lord.daemon        # status
```

The install script renders `__HOME__` in the plist template, calls
`launchctl bootout` if a prior agent is loaded, then `bootstrap` + `kickstart`.

### Inbox line shape (binding)

```json
{"ts":"<iso>","event_type":"<ADR-145 type>","slug":"<slice-slug>","to_status":"<status|null>","payload":{...},"event_id":<int>}
```

Event-type vocabulary is owned by ADR-145 (`CREATED`, `STATUS_CHANGED`,
`PLAN_PRESENTED`, `OPERATOR_DECISION`, `WORK_STARTED`, `COMMIT_LANDED`,
`DRIFT_DETECTED`, `WORK_IDLE`). The daemon does not interpret types — it only
routes by slug → session.

### Session resolution

The daemon scans every `~/.claude/skills/lord/state/*.json` manifest and writes
to the inbox of the manifest whose `panes[*].slice_slug` matches the event's
slug. Events whose slug is not claimed by any manifest are logged and dropped.

### Inbox-drain protocol (binding)

On every operator turn that touches /lord:

1. **Read** the active session's inbox: `~/.claude/skills/lord/state/<sess>.inbox.jsonl`. Each line is one ADR-145 event in the shape above.
2. **Process** lines in order. For each event type, take the operator-surface action defined by ADR-145:
   - `PLAN_PRESENTED` → fetch latest plan (`ls -lt ~/.claude/plans/ | head -3`), compare against `.cortex-slices/<slug>.md` (Goal / Scope / Done when), surface an `AskUserQuestion` with first-class options Approve(1) / Refine(4) / Reject(3). Apply the keystroke + slice-CLI side-effects from "Operator surface" above.
   - `OPERATOR_DECISION` → if the payload's decision is **resolved** (operator already chose via this orchestrator), log only. If the decision is **unresolved** — emitted by a sibling pane awaiting a board-class verdict from the operator — surface it immediately via `AskUserQuestion`, presenting the slug, the question text from `payload.question`, and the offered options from `payload.options`. Record the operator's choice with `slice-payload-set --slug <slug> --json '{"operator_decision":{"event_id":<id>,"choice":"<text>","ts":"<iso>"}}'`.
   - `DRIFT_DETECTED` → surface drift evidence (slug + violated section + offending path); apply the Drift-correction protocol above.
   - `WORK_IDLE` → update last-activity timestamp; apply STUCK detection if the gap exceeds 300 s.
   - `STATUS_CHANGED` → update `manifest.panes.<i>.stage` per the mapping above. Terminal statuses (DONE / PARTIAL / FAILED / BLOCKED) trigger the daemon's `tmux kill-pane` automatically — no orchestrator action needed beyond manifest write. When every pane in the manifest reaches terminal, emit the per-pane summary (commit hashes + final status) to the operator.
   - `CREATED`, `WORK_STARTED`, `COMMIT_LANDED` → log only.
3. **Truncate** processed lines once every line above the high-water mark has been handled (`: > <sess>.inbox.jsonl` or rewrite tail). Keep unhandled lines for the next turn.
4. **Never** write to the inbox from the orchestrator — it is daemon-write, orchestrator-read-and-truncate.

The daemon is append-only and crash-safe; the inbox survives orchestrator
restarts. If `launchctl print gui/$(id -u)/com.lord.daemon` exits non-zero,
/lord must surface the missing daemon to the operator and refuse further
lifecycle action — there is no cron fallback in v3.0.
