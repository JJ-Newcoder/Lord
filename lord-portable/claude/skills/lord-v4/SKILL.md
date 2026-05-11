---
name: lord-v4
description: |
  Activate when the operator types `/lord v4`, `/lord-v4`, or asks to drive
  artco slices through a host-rooted prose warden running on a Zellij + Docker
  + Temporal substrate. Fourth-generation /lord: prose-shaped (like v3),
  host-rooted (like v3), but with Zellij replacing tmux for multiplexing,
  Docker devcontainers replacing bare-host execution, and Temporal workflows
  replacing inline slice flow. Coexists with v1 (bash, ~/.claude/skills/lord),
  v2 (skill-bundled prose), and v3 (host-rooted prose, tmux/bare/inline);
  modifies none. STATUS: OPERATIONAL-WHEN-GATES-PASS. Activation gated on
  (a) host warden file resolvable at `<host>/.agents/prose/src/warden-v4.prose.md`
  OR `<experimental_root>/.agents/prose/src/warden.prose.md` (V4-001),
  (b) Zellij+Docker+Temporal binaries on PATH, (c) ARTCO-V4-001..V4-004
  closed in slice ledger. Until those land, v4 routes the operator to v3 or v1.
allowed-tools: Bash, Read
user-invocable: true
---

# /lord v4 — host-rooted prose warden on Zellij + Docker + Temporal

**Status: OPERATIONAL-WHEN-GATES-PASS.** Skill bundle ships full embodiment
logic (this file + `doctrine.md` + warden-v4 system + 4 services in the host
repo). Activation is gated by R3, host-warden presence, DSN resolvability,
substrate binaries, and the closure of ARTCO-V4-001..V4-004. While any gate
fails, `/lord v4` prints a routing message and exits without side effects.
The shape is operational; the runtime is gated.

## Four generations, side by side

| Skill | Path | Multiplexer | Execution | Workflow | Use when |
|-------|------|-------------|-----------|----------|----------|
| `/lord` (v1) | `~/.claude/skills/lord` (symlink → lord-source) | tmux | bare host | inline | Production fallback. Cross-project. |
| `/lord-v2` | `~/.claude/skills/lord-v2/` | tmux | bare host | inline | Portable prose warden. Default for non-host projects. |
| `/lord v3` | `~/.claude/skills/lord-v3/` | tmux | bare host | inline | Host-rooted prose warden. artco-only. |
| `/lord v4` | `~/.claude/skills/lord-v4/` (this skill) | **Zellij** | **Docker** | **Temporal** | Host-rooted v3-mirror with substrate swap. artco-only, opt-in. |

Shape difference vs v3 is purely substrate. Warden-shape, host-rooted run
envelope, receipts contract, operator ergonomics (`/lord v4 <directive>`),
and R3 invariant are identical to v3.

## Coexistence rules (BINDING)

1. **v1, v2, v3, v4 are independent.** None modifies the others. Boot-time
   invariant: `git -C` clean for `lord-source`, `slice-loop-source`, and
   `openprose-source` when present (R3).
2. **v1 is the production fallback.** v4 failure → operator types `/lord`.
3. **v3 remains canonical for host-rooted artco work** until v4 substrates
   close. v4 is opt-in via explicit `/lord v4`.
4. **v4 selection requires explicit operator intent** — `/lord v4` or
   `/lord-v4`. Bare `/lord` resolves to v1.

## Host-warden artefact resolution (NEW vs scaffold)

The v4 warden-system file may live in either of two locations, both valid:

- **Canonical (this slice's deliverable):**
  `<host_repo>/.agents/prose/src/warden-v4.prose.md`
  Use when the host repo (`Serverio/Artificial_Company_augmented`) carries the
  v4 warden directly alongside v3's `warden.prose.md`.
- **Experimental-track (V4-001's deliverable):**
  `<experimental_root>/.agents/prose/src/warden.prose.md`
  Use when the operator routes v4 work through the parallel sandbox repo
  established by ARTCO-V4-001 (`Serverio/artco-experimental/`).

The activation gate probes both, in that order, and binds whichever exists
to `host_repo` for the run. If both exist, the canonical path wins
(operator can override via `--experimental` flag — reserved, not yet wired).

## Activation gate (BINDING — checked at every boot, in order)

Before embodying the OpenProse VM:

1. **R3 invariant.** As v3:
   - `git -C ~/code/lord-source status --porcelain` empty.
   - `git -C ~/code/slice-loop-source status --porcelain` empty.
   - `git -C ~/code/openprose-source status --porcelain` empty
     (skip if path is not a git repo or absent).
   Any failure → STOP, report dirty path. Do not embody.

2. **Host-warden artefact resolution.** Resolve `<host_repo>` via the v1+v3
   shared helper at `~/.claude/skills/lord/scripts/lib/resolve-host-repo.sh`.
   Then probe (in order):
     a. `<host_repo>/.agents/prose/src/warden-v4.prose.md` — bind
        `warden_kind="canonical"`, `warden_path` to this file.
     b. `<experimental_root>/.agents/prose/src/warden.prose.md` where
        `<experimental_root> = ~/code/artco-experimental` — bind
        `warden_kind="experimental"`, override `host_repo` to
        `<experimental_root>`, bind `warden_path` to this file.
   If neither file is readable, STOP with:

   > `lord-v4 requires either <host_repo>/.agents/prose/src/warden-v4.prose.md`
   > `(canonical) or <experimental_root>/.agents/prose/src/warden.prose.md`
   > `(via ARTCO-V4-001). Until one exists, v4 is inert. Use /lord (v1),`
   > `/lord-v2, or /lord v3 instead.`

3. **Ledger-DSN resolution pre-flight (trap-1, split from warden-host per
   ARTCO-V4-PROMOTE P0 #1).**
   ```bash
   bash -c "source ~/.claude/skills/lord/scripts/lib/resolve-host-repo.sh \
            && resolve_ledger_dsn"
   ```
   Must exit 0 with a DSN. The slice ledger is logically singleton; this
   call is path-independent so v4 rounds whose warden lives at
   `<experimental_root>` no longer require a per-path `dsn_overrides`
   entry. Exit 7 → STOP with: "Add `.ledger_dsn` to
   `~/.claude/skills/lord/state/config.json`, export `$LORD_LEDGER_DSN`,
   or ensure tenants.json has an artco entry."

4. **Substrate gates (v4 only).** All three must pass:
   - **G-zellij.** `command -v zellij >/dev/null 2>&1`. Fail → STOP with
     "lord-v4 requires Zellij; install via ARTCO-V4-002 or use /lord v3."
   - **G-docker.** `docker info >/dev/null 2>&1`. Fail → STOP with
     "lord-v4 requires a running Docker daemon; install via ARTCO-V4-003
     or use /lord v3."
   - **G-temporal.** `command -v temporal >/dev/null 2>&1` AND
     `temporal --help >/dev/null 2>&1`. Fail → STOP with
     "lord-v4 requires the Temporal CLI; install via ARTCO-V4-004 or
     use /lord v3."

5. **Slice deps closed.** Query the artco slice ledger:
   ```bash
   DATABASE_URL=$(resolve_host_dsn "$HOST_REPO") \
     npx tsx "$HOST_REPO/scripts/slice-list.ts" --json \
     | python3 -c "import sys,json; d=json.load(sys.stdin); \
       deps=['ARTCO-V4-001-experimental-track-host-rooted', \
             'ARTCO-V4-002-zellij-cockpit-navigator', \
             'ARTCO-V4-003-docker-devcontainer-per-module', \
             'ARTCO-V4-004-temporal-local-single-binary']; \
       bad=[x['slug'] for x in d if x['slug'] in deps and x['status']!='DONE']; \
       sys.exit(1 if bad else 0)"
   ```
   Any non-DONE dep → STOP with the failing slug printed.

Until all five gates pass, `/lord v4` is inert. The artefacts in this
bundle remain valid; only the runtime is gated.

## Embodiment (post-gate)

Embody the OpenProse VM (per `~/.claude/skills/open-prose/SKILL.md`) and
execute the warden system at `<warden_path>` resolved by gate 2 with caller
bindings:

- `directive` — operator's `/lord v4 <text>` argument.
- `host_repo` — resolved per gate 2 (canonical or experimental).
- `warden_kind` — `"canonical"` or `"experimental"`.
- `multiplexer` — `"zellij"` (constant for v4).
- `execution` — `"docker"` (constant for v4).
- `workflow` — `"temporal"` (constant for v4).
- `mode` — `"boot"` (first turn) or `"tick"` (subsequent).
- `round_id` — existing round id if `mode=tick`, else null.
- `tag` — `"warden-v4"` (written into `manifest.run.md` for filtering).

This is the only entry point. No bash shortcut, no `lord-v4-status.sh`. If
the operator asks for warden state, run `mode=tick` and surface bindings.

### Trap-9 (inherited from artco-r2-v3): inline handoff

The v3 `session(handoff)` service shells out to
`~/.claude/skills/lord/scripts/lord-handoff.sh`. That script lives under the
R3-locked `lord-source` repo and is a fragile coupling between v4 and v1's
bash substrate. v4 MUST NOT depend on it.

The v4 `session(handoff)` writes the terminal record inline:

1. Build the terminal record from the live manifest (round id, panes,
   per-pane terminal status, last verdict per pane, Zellij session,
   container ids, Temporal workflow ids).
2. Write `<envelope>/handoff.md` directly via the OpenProse `write_file`
   primitive — no bash shell-out.
3. Write the handoff receipt under `<envelope>/receipts/session/handoff-<ts>.json`.
4. Set the slice ledger to terminal status via `slice-close.ts` (per-slice).

The service body in `<host>/.agents/prose/src/services/warden-v4/session.prose.md`
implements this contract. v4 boot does not require `lord-handoff.sh` to
exist or to be executable.

## What v4 does NOT do (campaign-binding constraints)

- v4 must NOT spawn its own daemon. It piggybacks on v1's daemon via
  shared substrate primitives.
- v4 must NOT use the v3 warden file (`warden.prose.md` at the canonical
  location); it has its own (`warden-v4.prose.md`) so v3 and v4 envelopes
  never collide. The experimental-track exception (V4-001) is read-only
  re-binding, not a write to the v3 file.
- v4 must NOT create runs under `~/.claude/skills/lord-v4/state/`. All run
  envelopes go under `<host_repo>/.agents/prose/runs/<id>/` like v3. The
  skill directory stays metadata-only.
- v4 must NOT override v3's manifest schema; it adds optional fields
  (`zellij_session`, `container_id`, `temporal_workflow_id`) and stays
  backward-compatible so the v3 replay tool can read v4 envelopes
  read-only.
- v4 must NOT call `lord-handoff.sh` (Trap-9); handoff is inline.

## Receipts expected at every activation (BINDING — mirrors v3 + D7/D8)

| # | Path | Producer | When | Notes |
|---|---|---|---|---|
| 1 | `<envelope>/manifest.run.md` | session(spawn) | boot | includes multiplexer/execution/workflow + warden_kind |
| 2 | `<envelope>/vm.log.md` | warden VM | every turn | |
| 3 | `<envelope>/bindings/verdict.md` | judge | terminal | |
| 4 | `<envelope>/receipts/probe/<turn>.json` | probe | every turn | |
| 5 | `<envelope>/receipts/risk-gate/<ts>.json` | risk-gate | boot | |
| 6 | `<envelope>/receipts/session/spawn-<ts>.json` | session(spawn) | boot | **D7** records `zellij_session` + `container_id` |
| 7 | `<envelope>/receipts/session/handoff-<ts>.json` | session(handoff) | terminal | written inline (Trap-9) |
| 8 | `<envelope>/receipts/wake/<event_id>.json` | probe | per drained event | |
| 9 | `<envelope>/receipts/verdict/<slug>-<ts>.json` | judge | per PLAN_PRESENTED | **D8** records `temporal_workflow_id` |
| 10 | `<envelope>/receipts/worker/{start,ready,drain}-<ts>.json` | worker | per lifecycle phase | P1 #5 closure |
| 11 | `<envelope>/receipts/author/<basename>-<ts>.json` | author | per TS file written | P0 #4 compile guard |
| 12 | `<envelope>/receipts/auto-track/<kind>-<ts>.json` | auto-tracker | every event kind (D6) | spawn + wake + verdict + handoff |
| 13 | `<envelope>/receipts/temporal/<workflow_id>.history.json` | temporal | terminal | full event history (D5 replay source) |
| 14 | `<envelope>/receipts/replay/<round_id>.json` | replay | terminal | D5 deterministic-replay score (target 1.0) |

## Determinism contract (BINDING — D1..D8)

D1..D6 inherited verbatim from v3 (see `~/.claude/skills/lord-v3/SKILL.md`).
v4 adds:

- **D7.** Spawn receipts record `zellij_session` (string) and `container_id`
  (string-or-null). `null` is permitted only when execution falls back to
  bare-host during transition; once V4-003 closes, `container_id` MUST be
  non-null.
- **D8.** Verdict receipts record `temporal_workflow_id` (string-or-null).
  `null` is permitted only when workflow execution is inline during
  transition; once V4-004 closes, `temporal_workflow_id` MUST be non-null.

D7+D8 are advisory until V4-002+V4-003+V4-004 ship; an OPERATIONAL-WHEN-GATES-PASS
boot satisfies them vacuously while gates fail.

## Mistake-trap pre-flight (inherited from v3, plus v4-specific)

The four v3 traps (DSN resolution, no Excelerator dep in risk-gate,
slice-close `--force-status`, runs/ tracked-by-default) carry over verbatim
because the warden shape is unchanged. v4-specific traps:

- **Trap-9 (artco-r2-v3 closure).** The v4 `session(handoff)` MUST NOT
  shell out to `lord-handoff.sh`. Write the terminal record inline. See
  "Trap-9: inline handoff" above.
- **Trap-10 (warden-kind ambiguity).** When both canonical and
  experimental warden files exist, gate 2 binds canonical. The
  `--experimental` operator flag is reserved for explicit override.

## Files

- `SKILL.md` — this file.
- `doctrine.md` — v3-mirror invariants + v4 substrate-delta + D7/D8 + Trap-9.
- (No `system/` directory.) The warden system lives in the host repo at
  `<host_repo>/.agents/prose/src/warden-v4.prose.md` (canonical) or
  `<experimental_root>/.agents/prose/src/warden.prose.md` (V4-001).
- (No service directory.) Service primitives live alongside the warden at
  `<host_repo>/.agents/prose/src/services/warden-v4/{session,probe,judge,risk-gate}.prose.md`.

## Activation status (post-V4-005, 2026-05-06)

ARTCO-V4-005 closed DONE on artco-r2-v3-resume: full skill bundle ships
operational, gated only by V4-001..V4-004 substrate closure. When all four
land, this skill activates without further authoring work — the substrate
slices fill in their bindings against the stable schema in `doctrine.md`.
