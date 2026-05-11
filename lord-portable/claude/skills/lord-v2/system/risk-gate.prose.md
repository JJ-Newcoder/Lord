---
name: risk-gate
kind: service
---

### Description

Classifies each candidate slice into `cleared` (autonomous-eligible) vs
`surfaced` (requires operator HITL). Reuses the marker-parsing logic
already shipped in `cockpit-navigator/orphan-body-adopter` so v1 and v2
gate identically.

The gate fires at directive time, before any pane is spawned. v1's
failure mode was deferring the gate to the in-pane Stop hook; v2 moves
it earlier so dangerous slices never reach a worktree.

### Requires

- `directive`: operator's text (used to extract slug references when not
  given explicitly)
- `host_repo`: absolute path
- `orphans`: optional pre-computed `orphan-body-adopter` output, reused
  to avoid re-parsing bodies

### Ensures

- `cleared`: list of slugs autonomous-eligible (LOW + MUTATE + no
  real-money / capital / cross-tenant markers)
- `surfaced`: list of `{slug, reason}` requiring operator surface;
  reasons from closed enum (`risk_high`, `intent_destructive`,
  `body_real_money`, `capital_expenditure`, `cross_tenant`)
- `surface_required`: `true` iff `surfaced` is non-empty

### Errors

- `directive_unparseable`: cannot extract slug references from `directive`

### Invariants

- A slice with operator-stated `risk: LOW` but body markers indicating
  real money or destructive ops is classified `surfaced`. Observable
  risk overrides declared risk.
- The gate emits no events; classification is pure.
- A slug already in `cleared` cannot also appear in `surfaced`.

### Runtime

- persist: project
- model: opus

### Execution

```prose
let candidates = extract_slugs_from_directive directive: directive, host_repo: host_repo
let cleared = []
let surfaced = []

for slug in candidates:
  let body = read_slice_body host_repo: host_repo, slug: slug
  let parsed = parse_slice_body body: body

  let blocker = null
  if parsed.risk == "HIGH":                           blocker = "risk_high"
  else if parsed.intent == "DESTRUCTIVE":             blocker = "intent_destructive"
  else if body_mentions_real_money(parsed.text):      blocker = "body_real_money"
  else if body_mentions_capital(parsed.text):         blocker = "capital_expenditure"
  else if body_mentions_cross_tenant(parsed.text):    blocker = "cross_tenant"

  if blocker is null:
    append cleared slug
  else:
    append surfaced { slug: slug, reason: blocker }

return {
  cleared: cleared,
  surfaced: surfaced,
  surface_required: (length(surfaced) > 0),
}
```
