---
name: lord
description: Drive parallel claude sessions inside tmux, viewed from Kitty / VS Code / Terminal. Every session is anchored to a slice in the slice-loop ledger. The orchestrator does not just verify plans — it improves them via option-4 corrective directives, detects mid-execution drift, and surfaces only substantive operator decisions. Use when the operator says "/lord", "manage the parallel sessions", "watch round<N>", "drive the slices", or any equivalent request to oversee concurrent claude REPLs.
allowed-tools: Bash, Read, Write
user-invocable: true
---

# /lord — parallel-session warden (v4, campaign-tracker)

## Version router (HIGHEST AUTHORITY — runs first, before any other ritual)

The harness routes `/lord <args>` to this v1 skill regardless of the first
token. If the operator's intent is a higher-generation lord (`/lord v2 …`,
`/lord v3 …`, `/lord v4 …`), this skill's only job is to re-dispatch to
that skill before any v1 boot ritual fires.

**Router contract (BINDING).** The orchestrator's first action on entry
to this skill is to inspect `ARGUMENTS`. Match the leading token
(whitespace-trimmed; case-insensitive):

| Leading token | Action | Remainder semantics |
|---|---|---|
| `v2` (followed by space, hyphen, or end) | Invoke skill `lord-v2` with the remainder as args. | passed verbatim |
| `v3` (followed by space, hyphen, or end) | Invoke skill `lord-v3` with the remainder as args. | passed verbatim |
| `v4` (followed by space, hyphen, or end) | Invoke skill `lord-v4` with the remainder as args. | passed verbatim |
| anything else (including empty) | Continue with the v1 boot ritual below. | — |

The router does NOT spawn panes, drain inboxes, render Status Blocks, or
arm Monitor when it re-dispatches — those rituals belong to the v1 boot
path only. The re-dispatched skill owns the entire turn.

**Why this rule exists.** Every operator who types `/lord v4 …` expects
v4 semantics. The harness's slash-command dispatcher does not parse the
trailing version token, so the routing must happen inside this skill.
Without this clause, `/lord v4 run <slug>` falls into the v1 boot ritual
and tries to spawn tmux panes against a v4 directive, which is always
wrong.

**Hyphen aliases.** The canonical-hyphen forms (`/lord-v2`, `/lord-v3`,
`/lord-v4`) bypass this router entirely; the harness routes them
directly to their respective skills. The router exists so that the
space form works too.

This clause precedes every other authority block below, including the v4
doctrine clause. If `ARGUMENTS` matches a higher version, do NOT read
past this section in the current turn.

---

## v4 doctrine — tracker + receipt-and-diff judge (HIGHEST AUTHORITY)

**/lord is a tracker. Workers spend the tokens. /lord judges receipts.**

See `~/.claude/skills/slice-loop/doctrine-campaigns.md` for the campaign-slice
doctrine that v4 /lord implements.

/lord (v1 and v2) does exactly four things:

1. **Spawn** worker sessions, anchored to slices in the ledger.
2. **Track** events from the inbox + slice ledger; render Status Block.
3. **Judge** worker receipts and the worker's `git diff` against the slice's
   `## Done-when receipt`. Verdict: Approve / Refine / Reject.
4. **Surface** to operator only board-class decisions (HIGH-risk slices,
   real-money / capital / cross-tenant markers, ADR ratifications).

/lord MUST NOT:

- Read source files outside the slice body and the worker's diff.
- Re-explore the repo each turn.
- Run code-review-as-orchestrator. The slice's own reviewer agent already
  did that inside the campaign.
- Edit, commit, or merge anything. Workers do all writes.

Token budget per turn should be ~5× lower than v3. If the orchestrator finds
itself reading whole files or running a full prose VM every turn, it has
violated the doctrine.

## Prose-VM use (DEMOTED — conditional, not unconditional)

The OpenProse cockpit-navigator at
`~/.claude/skills/open-prose/examples/51-cockpit-navigator/index.prose.md`
remains a useful observation surface, but it is no longer a per-turn mandate.
Run it ONLY when:

- A pane has been silent ≥300 s and basic inbox-tail probes are inconclusive
  (stuck-detection escalation path).
- The operator explicitly asks for a deep cockpit observation.
- A `DRIFT_DETECTED` event needs cross-source classification before refine.

For routine status checks every turn, use the lean probe set: (1)
`slice-list --json` host-scoped, (2) `tail -n 50 state/<sess>.inbox.jsonl`,
(3) `tmux capture-pane -t <pane>` only on stuck or uncertain panes. The
prose VM is the heavy artillery, not the daily driver.

If the operator's directive demands deep observation and the VM run fails,
surface the failure — do not fall back to bash probes and pretend.


> **v3.0 — Round7 Option-A backbone (Ref: ADR-145).** A supervised long-running
> daemon (`com.lord.daemon` LaunchAgent) subscribes to the `slice_event` Postgres
> channel and appends every event to `~/.claude/skills/lord/state/<sess>.inbox.jsonl`.
> The orchestrator drains those inboxes on each operator turn. Substrate, pane
> lifecycle emission, slice lifecycle hooks, and daemon supervision details live
> in the sibling `ARCHITECTURE.md` — this file carries the boot ritual, operator
> protocol, and stop conditions only.

## Waker contract (BINDING)

**Authority: highest in this file.** This contract precedes every other ritual. Boot step 0 below runs before "Boot ritual — slice-first session creation", before the Status Block, before any inbox drain. The waker exists because every prior fix round confirmed the orchestrator going blind to spawned panes — formal gate, prose halt, idle, drift, commit — is the dominant failure mode.

### (a) Boot step 0 — arm Monitor on every `/lord` invocation

On every `/lord <directive>` (including the empty form `/lord` after `/clear` or compaction), the orchestrator's first tool call MUST be a `Monitor` arm against the single-file wakeups doorbell:

```
tail -F ~/.claude/skills/lord/state/orchestrator-wakeups.jsonl | grep --line-buffered -E '"event_type":"(PLAN_PRESENTED|DRIFT_DETECTED|CLOSED|LIFECYCLE_VIOLATION|STUCK_DETECTED|COMMIT_LANDED|STATUS_CHANGED)"'
```

Why single-file: BSD `tail -F` on macOS expands a glob ONCE at startup and never rescans the directory; per-session inbox files created after Monitor arms are silently dropped (LORDFIX-OBS-001 diagnosis, 2026-05-05). `orchestrator-wakeups.jsonl` always exists at daemon start, is append-only, and is populated for every wakeup-class event by `lord-daemon.ts`'s `emitWakeup` path — so it is immune to glob semantics. Each line carries top-level `event_type`, `slug`, and `session`; the orchestrator disambiguates from the line itself, then reads `state/<sess>.inbox.jsonl` on demand for full payload (doorbell + per-session inbox for context).

Re-arm unconditionally — never trust prior-turn Monitor state. `/clear` and conversation compaction silently drop the channel; the only correctness guarantee is unconditional re-arm. If `Monitor` is unavailable (e.g. the harness has it deferred), surface that fact to the operator and fall back to `state/orchestrator-wakeups.jsonl` polling on each turn.

### (b) Wake-up signal classes

The grep regex above matches the seven `event_type` values the daemon writes to `orchestrator-wakeups.jsonl` via `emitWakeup`:

| Class | event_type |
|---|---|
| Gate events | `PLAN_PRESENTED`, `DRIFT_DETECTED`, `CLOSED`, `LIFECYCLE_VIOLATION`, `STUCK_DETECTED` |
| State changes | `STATUS_CHANGED`, `COMMIT_LANDED` |

`LIFECYCLE_VIOLATION` is reserved; until ADR-145 ratifies the enum amendment, panes emit `DRIFT_DETECTED` with payload `reason=lifecycle_violation:*`. The wakeups log captures both surfaces. Idle thresholds, prose-halt patterns, and `awaiting_input:true` payloads no longer need separate regex alternations — the daemon's `isWakeupEvent` predicate (`lord-daemon.ts:62–67`) routes `awaiting_input:true` events through `emitWakeup`, so they appear in the wakeups log under their canonical `event_type`. Per-session `state/<sess>.inbox.jsonl` files remain authoritative for payload bodies and are read on demand after a wake.

### (c) Probe-before-narrate — inference is forbidden

Every state report — Status Block, Spawn Block, "round status", any prose claim about a pane's stage — MUST be backed by a fresh probe of all three sources, in this order:

1. `slice-list --json` (host-repo–scoped) — authoritative slice status.
2. `tail -n 50 ~/.claude/skills/lord/state/<sess>.inbox.jsonl` — last events.
3. `tmux capture-pane -t <pane.tmux_target> -p -S -120` — live pane terminal.

Synthesizing state from prior-turn memory, manifest cache alone, or "last I saw" is a violation. The cost is one Bash call per source; the cost of hallucinating a pane's status is unbounded.

**v4 implementation:** under v4 (campaign-tracker doctrine) the lean probe set — `slice-list --json`, `tail inbox.jsonl`, and `tmux capture-pane` for stuck/uncertain panes only — is the orchestrator's daily driver. The cockpit-navigator prose run is reserved for the conditional cases listed under "Prose-VM use" at the top of this file (stuck escalation, drift classification, operator-requested deep observation). When the prose VM is invoked, its `bindings/inbox-reporter/inbox.md` is the canonical surface for that turn; on VM error, surface and stop — never narrate state you did not actually observe.

### (d) Prose-verdict rule — no numeric keystrokes into cooperative-rail panes

Cooperative-rail panes (the default since LORDFIX-001) halt at a bare `❯` prompt with the prose marker `Halting. Awaiting orchestrator verdict via tmux send-keys.`. Verdicts to such panes are delivered ONLY as prose via:

```
~/.claude/skills/lord/scripts/lord-tmux.sh send <tmux_target> "<prose verdict>"
```

Numeric keystrokes (`1`, `2`, `3`, `4`) are **forbidden** for cooperative-rail panes — they land in the bare prompt as literal text and the pane never resumes. Numeric keystrokes are reserved for the legacy in-pane "1/2/3/4 Approve / Refine / Reject" UX, which the PLAN_PRESENTED PreToolUse hook (`hook-plan-presented.sh`) explicitly suppresses by denying `ExitPlanMode`. If you see a `❯` halt in `tmux capture-pane`, the pane is cooperative-rail; send prose.

### Renderers (canonical Status Block / Spawn Block sources)

The orchestrator MUST use these two renderers when emitting Status / Spawn Blocks; do not hand-author equivalents:

- `~/.claude/skills/lord/scripts/lord-render-spawn-block.ts <session>` — Spawn Block markdown.
- `~/.claude/skills/lord/scripts/lord-render-status-block.ts <session>` — per-pane stage table + open-gate summary.

Both shell out to `<host_repo>/scripts/slice-list.ts --json` when present and fall back to manifest-only output otherwise. Both read `state/<sess>.inbox.jsonl` for last-event timestamps.

### Side-channel wakeups

`lord-daemon` writes one line per gate event to `state/orchestrator-wakeups.jsonl` with shape `{ts, event_id, slug, event_type, session}`, and fires a macOS `osascript` notification when `state/daemon-config.json.macosNotify === true`. This is the durable channel — survives `/clear`, survives orchestrator-process restart. Monitor is the in-session channel; the JSONL is the persistent ledger.

---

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

For the substrate map (slice-loop tables, classifier, tmux, drivers under
`~/.claude/skills/lord/scripts/`), see `ARCHITECTURE.md` § Substrate.

## Multi-tenant operation (LORD-001)

/lord substrate is host-repo-agnostic as of LORD-001. The orchestrator and its scripts no longer hardcode `~/Desktop/Serverio/Excelerator`; any tenant repo registered under `~/.claude/skills/slice-loop/state/tenants.json` can host a /lord round. The host repo for a given operation is resolved through `~/.claude/skills/lord/scripts/lib/resolve-host-repo.sh` (bash) and `lib/resolve-host-repo.ts` (TS, used by `lord-daemon`) with this precedence — first match wins:

1. `--host-repo <abs-path>` flag passed to the script.
2. `LORD_HOST_REPO` exported in the calling environment.
3. `~/.claude/skills/lord/state/config.json` → `.sessions[<sess>].host_repo`.
4. cwd autodetect: `$PWD` qualifies if it has `.cortex-slices/` AND either a `slice:plan` script in `package.json` or `scripts/slice-plan.ts`.
5. Hard error — there is no Excelerator fallback in active code paths. The handoff script has a one-time deprecation fallback for legacy manifests authored before LORD-001 landed.

The `/lord` manifest written at session creation MUST include the resolved `host_repo` field at the manifest root — `lord-daemon` uses it to scope events from the matching tenant's `slice_event` channel into the correct session inbox. Manifests without `host_repo` are matched only against Excelerator with a daemon-log deprecation note.

Spawning from a non-Excelerator tenant:

```bash
cd ~/Desktop/Serverio/Artificial_Company_augmented
# /lord <directive> — orchestrator resolves cwd as host, registers slices in
# A's Postgres ledger, and spawns worktrees under A/.claude/worktrees/.
```

The daemon (`com.lord.daemon` LaunchAgent) reads `tenants.json` on startup, opens one Postgres LISTEN client per tenant via the shared listener library, and tags each inbox line with `tenant_path` for downstream attribution. DSN translation (e.g. docker-network `postgres:5432` → host-reachable `127.0.0.1:15432`) is operator-controlled via `state/config.json` `dsn_overrides` keyed by tenant path; the canonical `tenants.json` registry stays untouched.

## v1 hardening (2026-05-05 substrate pass)

Five fixes landed in lord-v1 mechanics after the openprose-r1 round, applying receipt-bound substrate findings without changing v1's bash-imperative shape:

| Fix | Where | What |
|---|---|---|
| substrate-8 | `scripts/lord-tmux.sh` `start-here` | Derives DSN per spawn from `tenants.json` keyed by `host_repo`, with `dsn_overrides` from `state/config.json` taking precedence. Hard-fails if no match. No more hardcoded Excelerator DSN in the spawn pre-directive. |
| substrate-5 | `scripts/lord-slice-spawn.sh` | Path-existence pre-check on the slice body's `## Scope` `In:` paths under `MUTATE` intent. Warns to stderr by default; `--strict-paths` escalates to BLOCKED. `CREATE` intent skips. Catches plan-vs-reality drift before spawn. |
| substrate-2 | `scripts/lord-tmux.sh` `send` | Paste-verification deadline 6 → 12 s, one paste retry, then literal `send-keys -l` fallback with warning instead of `exit 3`. Substantially reduces operator-typed `Enter` workarounds. |
| spawn-directive template | `templates/spawn-directive.md` | Single source of truth for the cooperative-rail directive. Mustache slots `{{LORD_DSN}}`, `{{HOST_REPO}}`, `{{TENANT_DB_NAME}}` rendered per spawn. Inline heredoc kept as fallback. |
| consolidate script | `scripts/lord-consolidate.sh` | Per-file checkout from named branches (instead of N-way octopus merge). Reads a `consolidation_map.json` declaring `{branch, paths}` per entry; later entries win on overlap. Codifies the per-artifact pattern proven on openprose-r1. |

Memory: `~/.claude/projects/.../memory/feedback_consolidation_via_checkout.md`. The substrate-8 fix unblocks every non-Excelerator tenant from a recurring DSN-corruption class.

## Boot ritual — slice-first session creation

When the operator says `/lord <directive>` (or equivalent: "spawn three sessions to do X", "round<N>: A, B, C in parallel"):

0. **Pre-flight (v4):** confirm the slice rows exist (each campaign slug must already be in the ledger via `slice-plan`). If the operator's directive references a `.cortex-slices/*.md` file without a ledger row (orphan), register it via `slice-plan` first. The cockpit-navigator prose run is no longer required per spawn — invoke it only when the orphan classifier is needed for risk/intent inference on a body whose author left those out (rare).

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
4. **Compose the /lord manifest** at `~/.claude/skills/lord/state/<sess>.json`. The `host_repo` field (LORD-001, required for new manifests) pins the tenant whose Postgres ledger backs this round:
   ```json
   {
     "session": "round5",
     "host_repo": "/Users/jonasjakstas/Desktop/Serverio/Excelerator",
     "policy": "<free-form rationale>",
     "panes": {
       "0": { "label": "G", "slice_slug": "ROUND5-001-merge",     "depends_on": [],    "stage": "planning", "stuck_count": 0, "drift_count": 0 },
       "1": { "label": "H", "slice_slug": "ROUND5-002-allocator", "depends_on": ["0"], "stage": "planning", "stuck_count": 0, "drift_count": 0 },
       "2": { "label": "I", "slice_slug": "ROUND5-003-doctrine",  "depends_on": ["0"], "stage": "planning", "stuck_count": 0, "drift_count": 0 }
     }
   }
   ```
5. **Spawn into the operator's attached window (DEFAULT, v3.x — LORDFIX-003).** Run:
   ```bash
   ~/.claude/skills/lord/scripts/lord-tmux.sh start-here <slug1> <slug2> <slug3>
   ```
   The script resolves `<host>:<win>` from the caller's `$TMUX_PANE` automatically — no manual `tmux display-message` step. `start-here` splits panes inside the resolved window, runs `claude --permission-mode plan` per slice, sets each pane's title to `<slug> · <slice-title>`, and emits `PANE <slug> <full-target> <worktree>` lines for the manifest. It also enables `pane-border-status top` so titles render as headers.

   **Override (rare):** pass `--window <host:win>` only when the orchestrator is driving panes from outside the operator's attached window (e.g. `$TMUX_PANE` is unset, or a daemon spawns into a different window deliberately):
   ```bash
   ~/.claude/skills/lord/scripts/lord-tmux.sh start-here --window jonasjakstas:7 <slug1> <slug2>
   ```

   The manifest MUST record `tmux_target` per pane — `lord-daemon.ts` reads this field to issue `tmux kill-pane -t <target>` when the slice closes.
6. **Open a viewer** (only when not using `start-here`). Run:
   ```bash
   ~/.claude/skills/lord/scripts/lord-open-viewer.sh <sess>
   ```
   The helper resolves a viewer host in this order: VS Code if running (default for this operator), Terminal.app fallback, iTerm.app fallback. Do not substitute "tell the operator to attach manually". Helper non-zero → surface error plus `tmux attach -t <sess>` fallback only after the helper actually failed.
7. **Confirm the daemon is loaded.** `launchctl print gui/$(id -u)/com.lord.daemon` must report `state = running`. If not, run `~/.claude/skills/lord/scripts/install-launchd.sh` before proceeding. There is no cron fallback in v3.0.
8. **Emit the Spawn Block to the operator (BINDING).** Immediately after step 5 succeeds, the orchestrator MUST render a markdown block in its reply that gives the operator a complete map of what was just spawned. No exceptions; the operator cannot see the tmux panes from the parent claude session. Template:

   ```
   ## /lord <session> — spawned

   | Pane | Slug | Worktree | Body | Deps |
   | --- | --- | --- | --- | --- |
   | <tmux_target> | <slug> | <worktree relative to ~> | .cortex-slices/<slug>.md | <deps or —> |
   …

   - Window: `<host:win>` (attach: `tmux attach -t <host> \; select-window -t <win>`)
   - Manifest: `~/.claude/skills/lord/state/<sess>.json`
   - Inbox: `~/.claude/skills/lord/state/<sess>.inbox.jsonl` (drained on every operator turn)
   - Daemon: <RUNNING|NOT-RUNNING> (pid <n>)

   **How communication works**
   - Spawned panes emit events → daemon → inbox JSONL → orchestrator drains on each turn.
   - Operator may type into a pane directly OR answer the orchestrator's AskUserQuestion (Approve / Refine / Reject) when a plan-mode gate fires.
   - The orchestrator never edits source in this repo. It only sends keystrokes via `lord-tmux.sh send` or surfaces gates via AskUserQuestion.
   ```

For the two-rail (cooperative directive + coerced Stop hook) emission contract
that every spawned pane honours, see `ARCHITECTURE.md` § Pane lifecycle emission.

## Operator visibility (BINDING — every turn while a round is active)

The operator works from the parent claude session. They cannot see the spawned tmux panes unless they switch tmux clients. Therefore the orchestrator MUST, on **every** operator turn while at least one /lord round has open panes, render a Status Block in its reply BEFORE doing anything else.

The Status Block has three required parts:

1. **Lean inbox tail (default).** Drain the per-session inbox via `tail -n 50 ~/.claude/skills/lord/state/<sess>.inbox.jsonl` plus a `slice-list --json` snapshot. Render the per-pane stage table from those two sources. The cockpit-navigator prose run is **not required per turn** under v4 — invoke it only on stuck-detection escalation, drift classification, or operator-requested deep observation (see "Prose-VM use" at the top of this file).
2. **Per-pane stage table** (rendered from the manifest + inbox tail):

   | Pane | Slug | Stage | Last event | Awaiting input? | Plan gate open? |
   | --- | --- | --- | --- | --- | --- |
   | … | … | … | <event_type @ HH:MM> | yes/no | yes/no |

   - `Stage` is the manifest's `panes.<i>.stage` value, refreshed by the drain loop.
   - `Last event` is the most recent inbox row for that slug.
   - `Awaiting input?` is `payload.awaiting_input == true` from the most recent WORK_IDLE — surface immediately if true.
   - `Plan gate open?` is `event_type == 'PLAN_PRESENTED'` with no subsequent decision recorded.

3. **Open gates summary.** For every pane with `Plan gate open? = yes` AND deps met, the orchestrator MUST raise an `AskUserQuestion` with Approve / Refine / Reject (see the Operator surface section). Gates with unmet deps are listed as `held` with the blocking slug(s).

Skipping the Status Block leaves the operator blind. The cost of rendering it is one Bash call and ~30 lines of text — far cheaper than an unattended drift or a missed plan gate.

**When to skip:** only when the operator's current turn is itself a `/lord stop` / `cancel` / round-tear-down request, or when no /lord manifest has any pane with stage ≠ `done`. In every other case, render.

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

A pane in stage `executing` may drift — touch paths outside its slice's declared scope, attempt edits to forbidden domains, or wander into out-of-scope ADR authoring. Drift surfaces via `DRIFT_DETECTED` events on the inbox. On a drift event:

1. `tmux send-keys -t <pane.tmux_target> Escape` — interrupt the in-flight tool turn.
2. Wait 1 s, then deliver a corrective directive via `lord-tmux.sh send <target> "<directive>"` citing slug + violated section.
3. `slice-payload-set --slug <slug> --json '{"drift_log":[...]}'` (append entry with timestamp + violated path).
4. Increment `manifest.panes.<i>.drift_count`. After 3 consecutive drift signals on the same pane, escalate to operator.

## STUCK detection

A pane that has not emitted any inbox event (`WORK_IDLE`, `COMMIT_LANDED`, `STATUS_CHANGED`, etc.) for >300 s is presumed stuck (hung tool call, e.g. `npm test` deadlocked). The orchestrator computes this on each turn by comparing the inbox's last-event timestamp against wall-clock. On stuck:

1. `tmux send-keys -t <pane.tmux_target> Enter` — one bare Return.
2. If the inbox stays silent for two consecutive turns, surface to operator with `tmux capture-pane -t <target> -p -S -60`.

## Soft-harness hooks (round8, ROUND8-002)

Beyond the Stop coerced rail, `state/spawned-settings.json` registers three observation-only hooks the harness fires on every spawned pane. None block the pane — failures are swallowed.

| Hook script | Event / matcher | Role |
|---|---|---|
| `scripts/hook-db-canary.sh` | `SessionStart` (startup\|resume\|clear) | Inspects `$REPO/.env` for duplicate `DATABASE_URL=` keys or drift from the lord-canonical `postgresql://excelerator:excelerator_dev@127.0.0.1:15432/excelerator`. On warning, emits `additionalContext`; otherwise silent. |
| `scripts/hook-context-loader.sh` | `SessionStart` (startup\|resume\|clear) | Reads `.cortex-slices/$SLICE_SLUG.md`, scans the body for `ADR-NNN` references, concatenates slice prose + matching `docs/adr/NNN-*.md` heads into `additionalContext`, capped at 8 KB. |
| `scripts/hook-commit-observer.sh` | `PostToolUse` (matcher `Bash`) | Pattern-matches `git commit` (skipping `--dry-run`); on a fresh `HEAD`, invokes `scripts/slice-event.ts --type COMMIT_LANDED` with `{commit_sha, commit_subject, refs}`. Dedupes via `state/.commit-observer.<slug>.sha`. |

All three honour `SLICE_SLUG` and `REPO` exported by the spawn shim and inherit `DATABASE_URL`.

For the lifecycle-hook table that maps inbox events → slice CLI calls, see
`ARCHITECTURE.md` § Slice lifecycle hooks. For daemon supervision, install
scripts, inbox line shape, session resolution, and the inbox-drain protocol,
see `ARCHITECTURE.md` § Daemon supervision & inbox-drain protocol — that is
the binding source.

## Pane lifecycle (BINDING — LORDFIX-001)

Every pane spawned via `lord-tmux.sh start-here` is structurally compelled to traverse the full lifecycle below. The cooperative-rail directive (in `lord-tmux.sh`) and the Stop-hook violation rail (`hook-lifecycle-violation.sh`) are paired enforcers — a pane that skips a stage is surfaced to the orchestrator as `DRIFT_DETECTED(drift_kind=idle_too_long)`.

```
CREATED → PLAN_PRESENTED → STATUS_CHANGED→IN_PROGRESS → [FILE_LOCK_ACQUIRED/RELEASED]* → COMMIT_LANDED+ → CLOSED → STATUS_CHANGED→{DONE|PARTIAL|FAILED|BLOCKED}
```

Stage contracts:

- **PLAN_PRESENTED** — first non-trivial reply MUST end with `ExitPlanMode`. The PreToolUse hook (`hook-plan-presented.sh`) emits `PLAN_PRESENTED` to slice_events and **denies** the tool so the in-pane "1/2/3/4" UX never renders. Operator verdict arrives via `tmux send-keys` only — never typed by the implementer, never auto-inferred from silence.
- **STATUS_CHANGED→IN_PROGRESS** — emitted by `slice-claim`. `slice-claim` must NOT run until the orchestrator types an approval keystroke.
- **FILE_LOCK_ACQUIRED / FILE_LOCK_RELEASED** — emitted manually around any write to a path declared in the slice's `## Scope: In` list. Use `scripts/slice-event.ts` with the canonical `DATABASE_URL` prefix (`.env` shadows the env var via duplicate-key — without the prefix, writes silently fail).
- **COMMIT_LANDED** — emitted both by the PostToolUse `commit-observer` hook AND by a manual `slice-event.ts --type COMMIT_LANDED` call after every commit. Belt-and-suspenders.
- **CLOSED + STATUS_CHANGED→{verdict}** — emitted by `slice-close`. Mandatory final action; close-judge selects the verdict.
- **DRIFT_DETECTED(idle_too_long)** — Stop-hook violation rail emits this when a pane reaches WORK_IDLE without ever claiming (`evidence=lifecycle_violation:idle_without_claim`) or after claim without closing across two consecutive idle ticks (`evidence=lifecycle_violation:idle_without_close`). One-shot per (slug, kind).

The operator-decision channel is the orchestrator's `AskUserQuestion` surface bridged to the pane via `lord-tmux.sh send <target> "<verdict>"`. There is **no** in-pane self-approval path.

## Risk gate at directive time (binding)

Before any pane is spawned, the orchestrator MUST classify each slice's
risk-and-intent and refuse to autonomously launch the dangerous ones. The
gate fires on first directive, not on first commit:

| Trigger in slice body or `--risk` flag | Action |
|---|---|
| `risk=HIGH` declared | Surface to operator with the slice's full body before spawn |
| `intent=DESTRUCTIVE` (drop site, DROP TABLE, rm -rf, force-push) | Surface to operator before spawn |
| Body mentions `real money`, `real customers`, `production data`, `real invoices` | Surface to operator before spawn — observable risk overrides declared risk |
| Capital expenditure (new infrastructure, paid services, irreversible spend) | Surface to operator before spawn |
| Cross-tenant operation (touches another tenant's repo or DB) | Surface to operator before spawn |

For all other slices (`risk ∈ {LOW, MEDIUM}`, `intent ∈ {MUTATE, DOCUMENT,
TEST}`, no real-money / capital / cross-tenant markers), the orchestrator
proceeds autonomously per doctrine.

The classifier in `cockpit-navigator/orphan-body-adopter.prose.md` already
parses these markers; reuse it rather than re-implementing. The gate is at
the boot ritual — once the pane is live and claimed, the in-pane Stop hook
and `slices:gate` take over.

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

Every spawned tmux pane is an **agent branch** anchored to a slice. The slice_events ledger plus `slice.status` plus the manifest fully reconstruct each branch's lifecycle, but the orchestrator must **emit a handoff record** at round close.

When the event-driven `lord-daemon` observes that every pane in a manifest has reached terminal status (the binding source for `ALL_DONE <round>`), the orchestrator runs:

```bash
~/.claude/skills/lord/scripts/lord-handoff.sh <round>
```

This writes `~/.claude/skills/lord/handoffs/<round>-<UTC-iso>.md` with:

1. **Spawned sessions table** — per-slice row with a three-state completion checkbox:
   - `[x]` DONE — `slice.status = DONE`, OR `PARTIAL` with ≥1 `COMMIT_LANDED` event recorded.
   - `[-]` PARTIAL — `slice.status = PARTIAL` with no commits, or `BLOCKED` / `FAILED` / `SKIPPED`.
   - `[ ]` OPEN — `slice.status ∈ {TODO, IN_PROGRESS}` or no row.
2. **Per-pane telemetry** — events count, commits count, `FILE_LOCK_ACQUIRED` / `FILE_LOCK_DENIED` counts, start/end timestamps.
3. **Commits landed** — two rails: primary `COMMIT_LANDED` slice_events with `payload.commit_sha`; fallback `git log --grep="<ROUND>-"`.
4. **Aggregate** — total / DONE / PARTIAL / OPEN counts plus completion percentage.

If a round is killed before terminal (operator says "stop", session crashes, etc.), run `lord-handoff.sh <round>` anyway on the next `/lord` invocation. Completion percentages reflect partial state; that is the point.

## Stop conditions

- All tracked panes reach `done` AND corresponding slices are `DONE` / `PARTIAL` / `BLOCKED` / `FAILED` (or stay TODO with rejection payload note).
- Operator says "stop", "/lord stop", "cancel", or kills the tmux session.
- Same STUCK pane on 3 consecutive operator turns with no resolution path → escalate.
- Same DRIFT pane on 3 consecutive `DRIFT_DETECTED` events → escalate; do not loop indefinitely.

## Why slice-first

- **Lifecycle audit** — every session has a DB row; failures are queryable.
- **Pre-flight governance** — the protected-path classifier runs before the session spawns, not after wasted work.
- **Resumable** — if a session dies (Mac shutdown, network glitch), the slice is in the ledger; `slice-claim` re-acquires.
- **Composable** — slices chain via `depends_on` in both the slice ledger and /lord's manifest.
- **Auditable refinements + drift** — every Refine and drift event is recorded in the slice's CREATED-event payload via `slice-payload-set`. The audit lives next to the work.

---

## Doctrine cross-link

> See `~/.claude/skills/lord/doctrine.md` for binding contracts (manifests, events, hooks, plan-gate semantics, Monitor wake-up contract, FILE_LOCK rails). v1 SKILL.md is a thin router over the shared doctrine.
