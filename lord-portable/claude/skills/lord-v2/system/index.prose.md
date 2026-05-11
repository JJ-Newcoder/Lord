---
name: lord
kind: system
---

### Description

Parallel-session warden, v4 (campaign-tracker). One round = one tmux window
with N panes, each anchored to a *campaign slice* in the host repo's
slice-loop ledger (see `~/.claude/skills/slice-loop/doctrine-campaigns.md`).
Every operator turn re-invokes this system with `mode=tick`; the system
drains the inbox, dispatches verdicts / drift-corrections / spawns as needed,
and returns the round's current state.

**v4 doctrine — tracker + receipt-and-diff judge.** /lord-v2 spends
minimal tokens. It does not read worker source files. It judges the
worker's receipt and `git diff` against the slice's `## Done-when receipt`
section. Code review happens inside the campaign (the slice's own reviewer
agent does it); the orchestrator's verdict is structural, not stylistic.

The system replaces v1's imperative SKILL.md. v1's bash substrate (daemon,
hooks, `lord-tmux.sh`, slice-event listener) survives as service-level
primitives — services call into them. There is no bash entry point above
the prose layer.

### Services

- `probe`
- `risk-gate`
- `spawn`
- `env-receipt`
- `verdict`
- `drift-correct`
- `bench-evidence`
- `handoff`

### Requires

- `directive`: operator's `/lord <text>` argument; null on tick turns
- `host_repo`: absolute path to the tenant repo whose ledger backs this round
- `session`: tmux session name (e.g. `jonasjakstas`)
- `mode`: `"boot"` (first turn of a round) or `"tick"` (subsequent turns)
- `round_id`: existing round identifier on tick; null on boot

### Ensures

- `round_id`: the round's identifier, written into the manifest at boot
- `manifest_path`: `~/.claude/skills/lord/state/<round_id>.json`
- `inbox`: cockpit-navigator `inbox-reporter` output (per-pane state)
- `actions`: list of dispatched actions this turn (`spawn`, `verdict`,
  `drift_correct`, `handoff`)
- `gates_open`: list of `{slug, kind, reason}` for open plan gates that
  could not be auto-Approved (deps unmet, risk-gate refused)
- `terminal`: `true` iff every pane in the manifest has reached terminal
  status; the orchestrator runs `handoff` and stops re-invoking when true

### Errors

- `directive_required`: `mode=boot` invoked with null directive
- `host_repo_unresolved`: cannot identify host repo from inputs
- `daemon_down`: `com.lord.daemon` LaunchAgent is not running — boot is
  refused because spawned panes would emit events into the void
- `risk_gate_blocked`: at least one slice required HITL surfacing; system
  returns with `gates_open` populated and does not spawn

### Invariants

- The system is the **only** orchestrator-visible surface. Bash calls
  exist only inside service `### Execution` blocks.
- Manifest writes are append/update only — `slices.status` is owned by
  `slice-claim` / `slice-close`, never by /lord.
- Each tick turn drains every inbox event newer than the last seen
  `event_id` recorded in the manifest. No event is processed twice.
- A pane is never written to without a fresh `probe` result this turn —
  the probe is the consent layer for any verdict / drift-correct action.
- **v4 token discipline.** The orchestrator does not read worker source
  files. The `verdict` service judges by (a) the slice's `## Done-when
  receipt` section, (b) the worker's receipt artefact, and (c) `git diff`
  against the slice's branch. Reading whole files is forbidden — code
  review happens inside the campaign, by the slice's reviewer agent.
- **Evidence-bound narration (BINDING).** The orchestrator MUST NOT claim
  any pane-state value (DSN integrity, wake-up reliability, observation
  accuracy) without a fresh on-disk artifact this turn:
  - M2 (observation accuracy): `probe.inbox` binding written this turn —
    no narration from prior-turn memory.
  - M3 (wake-up reliability): `monitor_armed=true` from `spawn` for boot,
    or a Monitor wake-event line from `state/orchestrator-wakeups.jsonl`
    for tick. No event count ≠ wake-up working; ✅ only with at least
    one drained event citing the Monitor channel.
  - M7 (DSN integrity): pane's `env.receipt.json` from `env-receipt`
    service. On-disk `.env` correctness is necessary but not sufficient.
- **Promotion rule.** v2 is `claimed_structural` until `lord-bench`
  re-run flips it. The system never asserts `v2_justified` from inside
  prose narration; only `lord-bench`'s normalize service can issue that
  verdict, and only when M1 + M2 + M3 + M7 are all numerically crossed.
- **Receipts are mandatory, not optional.** Each producer service
  (`probe`, `verdict`, `drift-correct`, `env-receipt`) MUST write its
  receipt kind to `state/<round>/receipts/<kind>/` per the schemas in
  `receipts.md`. A producing service that doesn't write its receipt is
  a contract violation. The bundle written by `bench-evidence` is the
  benchmark's input — narration is never read.
- **Claim expiration.** `claimed_structural` is a transient state. After
  one fresh round eligible to produce numeric crossing for a given
  metric, `bench-evidence` downgrades the metric to `unproven` if the
  producing receipts are absent. `unproven` is not partial credit; it
  forces a re-run, preventing structural fixes from aging into accepted
  truth without proof.

### Strategies

- when `mode=boot` and the directive references slugs already in the
  ledger: skip orphan adoption, go straight to risk-gate + spawn.
- when `mode=boot` and one or more directive slugs are orphan bodies:
  delegate to `probe` (which calls cockpit-navigator's
  `orphan-body-adopter`); auto-adopt LOW + MUTATE only; surface the rest.
- when `mode=tick` and `inbox` is empty since the last seen event: return
  unchanged state with `actions=[]`. The operator turn is a no-op.
- when `mode=tick` and a `PLAN_PRESENTED` gate fires with deps met AND
  risk-gate auto-eligible: emit verdict `Approve` immediately; do not
  surface to operator.
- when `mode=tick` and a `DRIFT_DETECTED` event lands: dispatch
  `drift-correct` before any new spawns — drift correction has
  precedence over forward progress.
- when every pane reaches terminal status: dispatch `handoff` and set
  `terminal=true`.

### Runtime

- persist: project
- model: opus

### Execution

```prose
ensure_dir host_repo + "/.cortex-slices"
ensure_running daemon: "com.lord.daemon"

let probe_result = call probe
  session: session
  host_repo: host_repo
  mode: mode

if mode == "boot":
  let gate_result = call risk-gate
    directive: directive
    host_repo: host_repo
    orphans: probe_result.adoption.orphans

  if gate_result.surface_required:
    return {
      round_id: null,
      manifest_path: null,
      inbox: probe_result.inbox,
      actions: [],
      gates_open: gate_result.surfaced,
      terminal: false,
    }

  let spawned = call spawn
    host_repo: host_repo
    session: session
    slugs: gate_result.cleared
    directive: directive

  return {
    round_id: spawned.round_id,
    manifest_path: spawned.manifest_path,
    inbox: probe_result.inbox,
    actions: [{kind: "spawn", slugs: spawned.slugs, panes: spawned.panes}],
    gates_open: [],
    terminal: false,
  }

# mode == "tick"
let actions = []
let manifest = read_manifest round_id: round_id

# Drift first — correction has precedence over forward progress.
for evt in probe_result.events:
  if evt.event_type == "DRIFT_DETECTED":
    let dc = call drift-correct
      manifest: manifest
      event: evt
    append actions {kind: "drift_correct", slug: evt.slug, sent: dc.directive}

# Plan gates with deps met.
let gates_open = []
for evt in probe_result.events:
  if evt.event_type == "PLAN_PRESENTED":
    let pane = manifest_pane_for_slug(manifest, evt.slug)
    let deps_met = deps_satisfied(manifest, pane)
    if not deps_met:
      append gates_open {slug: evt.slug, kind: "plan", reason: "deps_unmet"}
      continue

    let auto_ok = risk_gate_for_slug(host_repo, evt.slug)
    if auto_ok.cleared:
      let v = call verdict
        target: pane.tmux_target
        verdict: "Approve"
        slug: evt.slug
      append actions {kind: "verdict", slug: evt.slug, sent: "Approve"}
    else:
      append gates_open {slug: evt.slug, kind: "plan", reason: auto_ok.reason}

# Terminal check.
let terminal = manifest_all_panes_terminal(manifest, probe_result.inbox)
if terminal:
  # Aggregate receipts → benchmark-evidence.json BEFORE handoff so the bundle
  # is part of the round's terminal state, not a post-hoc reconstruction.
  let evidence = call bench-evidence
    round_id: round_id
  append actions {kind: "bench_evidence", path: evidence.bundle_path,
                  missing: evidence.missing, expired: evidence.expired}

  let h = call handoff
    round_id: round_id
    bundle_path: evidence.bundle_path
  append actions {kind: "handoff", path: h.handoff_path}

return {
  round_id: round_id,
  manifest_path: "~/.claude/skills/lord/state/" + round_id + ".json",
  inbox: probe_result.inbox,
  actions: actions,
  gates_open: gates_open,
  terminal: terminal,
}
```

---

> See `~/.claude/skills/lord/doctrine.md` for binding contracts.
