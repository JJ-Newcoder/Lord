---
name: lord
description: Drive parallel claude sessions inside tmux, viewed from Kitty / VS Code / Terminal. Every session is anchored to a slice in the slice-loop ledger. The orchestrator does not just verify plans — it improves them via option-4 corrective directives, detects mid-execution drift, and surfaces only substantive operator decisions. Use when the operator says "/lord", "manage the parallel sessions", "watch round<N>", "drive the slices", or any equivalent request to oversee concurrent claude REPLs.
allowed-tools: Bash, Read, Write
user-invocable: true
---

# /lord — parallel-session warden (v3.0, event-driven inbox-drain)

> **v3.0 — Round7 Option-A backbone (Ref: ADR-145).** A supervised long-running
> daemon (`com.lord.daemon` LaunchAgent) subscribes to the `slice_event` Postgres
> channel via `src/infra/db/slice-events-listener.ts` and appends every event to
> `~/.claude/skills/lord/state/<sess>.inbox.jsonl`. The orchestrator drains those
> inboxes on each operator turn — see "Inbox-drain protocol" below. The cron
> classifier substrate (`lord-tick.sh` + `CronCreate` + `lord-tmux.sh
> classify/poll/poll-target/watch`) was retired in ROUND7-005; lifecycle
> observation now flows exclusively through `slice_events` and the daemon kills
> a pane unconditionally on terminal `STATUS_CHANGED` (DONE / PARTIAL / FAILED
> / BLOCKED).

## Single source of truth (binding)

/lord is a thin orchestrator. It does not redefine any contract that another artifact owns. Every claim below points to the canonical authority; /lord consumes, never overrides.

| Artifact | Authority | What /lord does NOT redefine |
|---|---|---|
| Slice lifecycle (status enum, transitions, gates) | `~/.claude/skills/slice-loop/SKILL.md` + ADR-143 | Status enum, claim/close semantics, gate kinds |
| Slice CLI contract | `scripts/slice-{plan,claim,close,payload-set,list,session-list,auto}.ts` | Flag names, exit codes, output shape |
| Protected-path manifest | `docs/Governance/protected-paths.json` (also consumed by `scripts/adr-gate.ts` + `scripts/_slice-classifier.ts`) | Path patterns, ADR-ref regex, domain gates |
| ADR ledger | `docs/adr/[0-9]*.md` + `docs/adr/README.md` | Numbering, status flips |
| Tmux pane addressing | `tmux send-keys / capture-pane / new-session` | Pane index semantics |
| Doctrine (register, atoms, parallel-sessions) | `~/.claude/CLAUDE.md` + `~/.claude/doctrine/*.md` | Discourse register, atomic-decomposition floors |

When this SKILL.md disagrees with any of the above, the SKILL.md is wrong — fix it, do not work around it.

## Substrate

- **Slice-loop** (ADR-143) is the lifecycle ledger. Tables `slices` + `slice_events` (migration 0078). Body files at `.cortex-slices/<SLUG>.md`. CLIs at `scripts/slice-{plan,claim,close,auto,list,session-list,payload-set}.ts`.
- **Protected-path classifier** runs inside `slice-plan.ts` via `scripts/_slice-classifier.ts`, reading the canonical manifest at `docs/Governance/protected-paths.json`. /lord calls `slice-plan`; it does not invoke the classifier directly.
- **Tmux** is the durable session host. Survives terminal close, SSH disconnect, Mac sleep.
- **Kitty / VS Code / Terminal.app** is the viewer. Operator attaches via `tmux attach -t <session>`.
- **Drivers** under `~/.claude/skills/lord/scripts/`:
  - `lord-tmux.sh` — `start | start-here | start-plan | start-slice | resume | list | capture | capture-target | set-title | send | answer | exit | attach | kill`. (Capture/regex-classify subcommands `poll`, `poll-target`, `watch` retired in ROUND7-005; pane state derives from `slice_events` instead.)
  - `lord-slice-spawn.sh` — wraps `slice-plan.ts` with sensible defaults; passes `--paths` / `--adr-ref` / `--intent` / `--risk` through verbatim.
  - `lord-daemon.ts` — long-running supervised drainer for `slice_event` (ADR-145). Routes events to per-session inboxes and `tmux kill-pane` on terminal `STATUS_CHANGED`.
  - `state/<sess>.json` — per-session manifest (deps + slice slugs + tmux targets + UI stage).
  - `state/<sess>.inbox.jsonl` — daemon-write, orchestrator-read-and-truncate event ledger.

## Boot ritual — slice-first session creation

When the operator says `/lord <directive>` (or equivalent: "spawn three sessions to do X", "round<N>: A, B, C in parallel"):

1. **Decompose the directive into N slices**, one per parallel work unit. One slice = one tmux pane = one branch (typically) = one ADR (typically).
2. **For each slice, draft a body file** at `.cortex-slices/<SLUG>.md` with the five sections enforced by `slices:gate`:
   - `# <title>`
   - `## Goal` — one-line outcome
   - `## Scope` — `In:` / `Out:` lines; **list planned-path globs** (consumed by classifier)
   - `## Done when` — bullets with measurable completion criteria
   - `## Next prompt` — the launch directive that becomes the spawned claude session's first user message
3. **Register each slice via `lord-slice-spawn.sh`**:
   ```bash
   ~/.claude/skills/lord/scripts/lord-slice-spawn.sh \
     <SLUG> "<title>" .cortex-slices/<SLUG>.md \
     --paths "src/foo,src/bar" \
     --adr-ref ADR-NNN[,ADR-MMM] \
     --intent MUTATE \
     --risk LOW
   ```
   The classifier auto-promotes risk to `HIGH` and `BLOCK`s creation if a mutation slice touches a protected path without an ADR ref. Output is one line: `PLANNED <slug> <body-path> <risk>` or `BLOCKED <slug> <reason>`.
4. **Compose the /lord manifest** at `~/.claude/skills/lord/state/<sess>.json`:
   ```json
   {
     "session": "round5",
     "policy": "<free-form rationale>",
     "panes": {
       "0": { "label": "G", "slice_slug": "ROUND5-001-merge",     "depends_on": [],    "stage": "planning", "stuck_count": 0, "drift_count": 0 },
       "1": { "label": "H", "slice_slug": "ROUND5-002-allocator", "depends_on": ["0"], "stage": "planning", "stuck_count": 0, "drift_count": 0 },
       "2": { "label": "I", "slice_slug": "ROUND5-003-doctrine",  "depends_on": ["0"], "stage": "planning", "stuck_count": 0, "drift_count": 0 }
     }
   }
   ```
5. **Spawn into the operator's attached window (DEFAULT, v2.7).** Run:
   ```bash
   ~/.claude/skills/lord/scripts/lord-tmux.sh start-here <host>:<win> <slug1> <slug2> <slug3>
   ```
   `<host>:<win>` is the operator's currently-attached session and window (resolve via `tmux display-message -p '#S:#I'` from the orchestrator pane). `start-here` splits panes inside that window, runs `claude --permission-mode plan` per slice, sets each pane's title to `<slug> · <slice-title>`, and emits `PANE <slug> <full-target>` lines for the manifest. It also enables `pane-border-status top` so titles render as headers.

   The manifest MUST record `tmux_target` per pane — `lord-daemon.ts` reads this field to issue `tmux kill-pane -t <target>` when the slice closes.

   **Legacy fallback** — `start-slice <sess> <slug1>...` (creates a detached session at `<sess>:0`). Use only when the operator explicitly asks for an isolated session; default is `start-here`.
6. **Open a viewer.** When `start-here` was used, panes are already in the operator's attached window — no separate viewer needed. Skip step 6. When `start-slice` was used (legacy), run:
   ```bash
   ~/.claude/skills/lord/scripts/lord-open-viewer.sh <sess>
   ```
   The helper resolves a viewer host in this order:
   - **VS Code if running (default for this operator)** — focuses the existing VS Code window, opens a new integrated terminal (`cmd+shift+` `` ` ``), types `tmux attach -t <sess>`, presses Enter. The viewer lands in the same VS Code window the operator is already using, not a separate app.
   - Terminal.app fallback if VS Code is not running.
   - iTerm.app fallback if Terminal.app is unavailable.

   **Hard rules — do not relax:**
   - Skipping this step is a /lord regression. Round5 hit this; it must not recur.
   - Do not substitute "tell the operator to attach manually" — the helper opens the viewer; the operator's job is to read it, not to wire it.
   - Do not open Terminal.app when VS Code is running — operator works inside VS Code; viewer must land there.
   - The helper is idempotent enough; re-invocation on the same session may stack a second integrated terminal, which is acceptable. Opening zero viewers is not.

   If the helper exits non-zero, surface the error and the manual fallback (`tmux attach -t <sess>`) — but only after the helper has actually been invoked and has actually failed.
7. **Confirm the daemon is loaded.** Lifecycle observation depends on `lord-daemon.ts` being live — `launchctl print gui/$(id -u)/com.lord.daemon` must report `state = running`. If not, run `~/.claude/skills/lord/scripts/install-launchd.sh` before proceeding. There is no cron fallback in v3.0.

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

## Manifest stage ↔ slice status mapping

The /lord manifest tracks **operator-decision UI state**. The slice ledger tracks **work state**. They are orthogonal axes:

| Manifest stage | Slice status | Meaning |
|---|---|---|
| `planning`       | `TODO`        | Claude is researching / drafting; ExitPlanMode not yet emitted |
| `plan_queued`    | `TODO`        | ExitPlanMode shown; operator has not decided OR upstream dep not met |
| `plan_approved`  | `TODO`        | Operator approved plan; slice not yet claimed |
| `executing`      | `IN_PROGRESS` | `slice-claim --slug <slug>` ran; `STATUS_CHANGED→IN_PROGRESS` observed in inbox |
| `done`           | `DONE` / `PARTIAL` / `BLOCKED` / `FAILED` | `slice-close --slug <slug>` ran; daemon kills the pane on the terminal `STATUS_CHANGED` |

The slice CLI is the single writer to slice status. /lord writes only to the manifest. The manifest is a per-turn cache for orchestrator drain decisions; **`slices.status` is the system of record**.

## Operator surface — three first-class actions per plan

When the inbox surfaces a `PLAN_PRESENTED` event whose slice's deps are met, /lord raises an `AskUserQuestion` with three first-class options:

| Action | Pane keystroke | Slice CLI call | Manifest stage | Slice status after |
|---|---|---|---|---|
| **Approve** | `1` + Enter | (deferred to executing transition) | → `plan_approved` | TODO (then IN_PROGRESS on claim) |
| **Refine**  | `4` + Enter, then directive + Enter | `slice-payload-set --slug <slug> --json '{"refinement_log":[...]}'` (append) | stays `plan_queued` | TODO |
| **Reject**  | `3` + Enter, then `/exit` | `slice-payload-set --slug <slug> --json '{"rejected_at":"<ts>","rejected_reason":"<text>"}'` | → `done` (verdict=`rejected`) | TODO (never claimed; visible in slice-list as pending) |

**Refine is the primary correction primitive — not a fallback.** If the surfaced plan misses scope, has a resource collision, drifts from the slice's `## Goal`, or proposes work outside the slice's `## Scope`, /lord chooses Refine, drafts the corrective directive, and re-presents only after the revised plan lands. Do not Approve a plan that is "close enough."

The corrective directive should:
- Cite the slice slug + the section that was violated (`Goal` / `Scope` / `Done when`).
- Name the precise change required (renumber X→Y, drop Z, add W).
- Cite any new constraint that emerged since the plan was drafted (sibling-session collision, upstream merge, freshly-discovered ADR).

## Drift correction (mid-execution)

A pane in stage `executing` may drift — touch paths outside its slice's declared scope, attempt edits to forbidden domains, or wander into out-of-scope ADR authoring. Drift surfaces via `DRIFT_DETECTED` events on the inbox (emitted by the spawned pane's own scope check; see ADR-145). On a drift event:

1. `tmux send-keys -t <pane.tmux_target> Escape` — interrupt the in-flight tool turn.
2. Wait 1 s, then deliver a corrective directive via `lord-tmux.sh send <target> "<directive>"` citing slug + violated section.
3. `slice-payload-set --slug <slug> --json '{"drift_log":[...]}'` (append entry with timestamp + violated path).
4. Increment `manifest.panes.<i>.drift_count`. After 3 consecutive drift signals on the same pane, escalate to operator.

## STUCK detection

A pane that has not emitted any inbox event (`WORK_IDLE`, `COMMIT_LANDED`, `STATUS_CHANGED`, etc.) for >300 s is presumed stuck (hung tool call, e.g. `npm test` deadlocked). The orchestrator computes this on each turn by comparing the inbox's last-event timestamp against wall-clock. On stuck:

1. `tmux send-keys -t <pane.tmux_target> Enter` — one bare Return.
2. If the inbox stays silent for two consecutive turns, surface to operator with `tmux capture-pane -t <target> -p -S -60`.

## Soft-harness hooks (round8, ROUND8-002)

Beyond the Stop coerced rail (round7-004), `state/spawned-settings.json` registers three observation-only hooks the harness fires on every spawned pane. None block the pane — failures are swallowed.

| Hook script | Event / matcher | Role |
|---|---|---|
| `scripts/hook-db-canary.sh` | `SessionStart` (startup\|resume\|clear) | Inspects `$REPO/.env` for duplicate `DATABASE_URL=` keys or drift from the lord-canonical `postgresql://excelerator:excelerator_dev@127.0.0.1:15432/excelerator`. On warning, emits `additionalContext` so the pane sees a one-shot heads-up; otherwise silent. |
| `scripts/hook-context-loader.sh` | `SessionStart` (startup\|resume\|clear) | Reads `.cortex-slices/$SLICE_SLUG.md`, scans the body for `ADR-NNN` references, and concatenates the slice prose plus matching `docs/adr/NNN-*.md` heads into `additionalContext`, capped at 8 KB. |
| `scripts/hook-commit-observer.sh` | `PostToolUse` (matcher `Bash`) | Pattern-matches `git commit` (skipping `--dry-run`); on a fresh `HEAD`, invokes `scripts/slice-event.ts --type COMMIT_LANDED` with `{commit_sha, commit_subject, refs}`. Dedupes via `state/.commit-observer.<slug>.sha`. |

All three honour `SLICE_SLUG` and `REPO` exported by the spawn shim and inherit `DATABASE_URL` (default falls back to the canonical lord URL).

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

## Hard boundaries (binding)

- /lord does not edit source code in the parent repo.
- /lord does not commit, push, or merge — those happen INSIDE the panes.
- /lord does not write to `slices.status` directly; only `slice-claim` / `slice-close` may.
- /lord does not duplicate the protected-path manifest; it lives at `docs/Governance/protected-paths.json`.
- /lord does not invent CLI flags. If the canonical CLI does not support an action, surface to operator instead of working around it.
- /lord does not auto-decide ADR ratifications, capital-rubric changes, scope reframes, or invariant mutations — all surface to operator.
- /lord does not Approve a plan that drifts from its slice — it Refines until the plan matches the slice contract, or surfaces the divergence.
- /lord may compose corrective directives autonomously **only** for mechanical issues (number collisions, file-path renames, sibling-session boundary clarifications). Substantive design changes always surface.

## End-of-round handoff (binding, v3.2)

Every spawned tmux pane is an **agent branch** anchored to a slice. The slice_events ledger plus `slice.status` plus the manifest fully reconstruct each branch's lifecycle, but the orchestrator must **emit a handoff record** at round close so the multi-session work is documented and auditable beyond the DB.

### Protocol

When `lord-tick.sh` (or its event-driven successor in `lord-daemon`) emits `ALL_DONE <round>`, the orchestrator runs:

```bash
~/.claude/skills/lord/scripts/lord-handoff.sh <round>
```

This writes `~/.claude/skills/lord/handoffs/<round>-<UTC-iso>.md` with:

1. **Spawned sessions table** — per-slice row with a three-state completion checkbox:
   - `[x]` DONE — `slice.status = DONE`, OR `PARTIAL` with ≥1 `COMMIT_LANDED` event recorded.
   - `[-]` PARTIAL — `slice.status = PARTIAL` with no commits, or `BLOCKED` / `FAILED` / `SKIPPED`.
   - `[ ]` OPEN — `slice.status ∈ {TODO, IN_PROGRESS}` or no row.
2. **Per-pane telemetry** — events count, commits count, `FILE_LOCK_ACQUIRED` / `FILE_LOCK_DENIED` counts, start/end timestamps.
3. **Commits landed** — two rails:
   - **Primary**: `COMMIT_LANDED` slice_events with `payload.commit_sha` (binding from round7-004 onward; pre-r7-004 rounds may show empty here).
   - **Fallback**: `git log --grep="<ROUND>-"` for commits whose subject mentions the round prefix.
4. **Aggregate** — total / DONE / PARTIAL / OPEN counts plus completion percentage.

The handoff document is the **per-round audit deliverable**. It survives the manifest, the inbox file, and the tmux session.

### Why this is binding

Without the handoff step, multi-session work scatters across (a) git history, (b) the `slice_events` table, (c) the manifest JSON, and (d) the inbox JSONL. Operators trying to verify "did /lord actually do work this round?" had no single document. The handoff joins these signals into one auditable record per round.

### Skipped or aborted rounds

If a round is killed before `ALL_DONE` (operator says "stop", session crashes, etc.), the orchestrator runs `lord-handoff.sh <round>` anyway on the next `/lord` invocation. The completion percentages reflect partial state; that's the point.

## Stop conditions

- All tracked panes reach `done` AND corresponding slices are `DONE` / `PARTIAL` / `BLOCKED` / `FAILED` (or stay TODO with rejection payload note).
- Operator says "stop", "/lord stop", "cancel", or kills the tmux session.
- Same STUCK pane on 3 consecutive operator turns with no resolution path → escalate.
- Same DRIFT pane on 3 consecutive `DRIFT_DETECTED` events → escalate; do not loop indefinitely.

## Why slice-first

- **Lifecycle audit** — every session has a DB row; failures are queryable.
- **Pre-flight governance** — the protected-path classifier runs before the session spawns, not after wasted work.
- **Resumable** — if a session dies (Mac shutdown, network glitch), the slice is in the ledger; `slice-claim` re-acquires.
- **Composable** — slices chain via `depends_on` in both the slice ledger and /lord's manifest. Operator's "G first, then H and I" preference becomes data, not prose.
- **Auditable refinements + drift** — every Refine and drift event is recorded in the slice's CREATED-event payload via `slice-payload-set`. The audit lives next to the work.
