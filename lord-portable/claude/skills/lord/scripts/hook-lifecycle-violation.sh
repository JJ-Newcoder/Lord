#!/usr/bin/env bash
# hook-lifecycle-violation.sh — Stop-hook violation rail (LORDFIX-001).
#
# Emits DRIFT_DETECTED(drift_kind=idle_too_long) when a pane reaches end-of-turn
# while still in TODO (never claimed) or in IN_PROGRESS without a CLOSED event
# (never closed). One-shot per (slug, kind) via marker files under
# ~/.claude/skills/lord/state/violations/. Repurposes DRIFT_DETECTED rather
# than amending ADR-145's enum (operator directive, LORDFIX-001 review).
#
# Required env (exported by lord-tmux.sh start-here): SLICE_SLUG, REPO.
set -uo pipefail
: "${SLICE_SLUG:?SLICE_SLUG not exported by spawn shim}"
: "${REPO:?REPO not exported by spawn shim}"

DATABASE_URL="${DATABASE_URL:-postgresql://excelerator:excelerator_dev@127.0.0.1:15432/excelerator}"
LOG="$HOME/.claude/skills/lord/state/lifecycle-violation-hook.log"
MARKDIR="$HOME/.claude/skills/lord/state/violations"
mkdir -p "$MARKDIR"

# Derive current slice status from slice_events (most recent STATUS_CHANGED).
# Empty result = TODO (no STATUS_CHANGED yet). Two probes: has_claim (any
# STATUS_CHANGED→IN_PROGRESS) and has_close (any CLOSED).
psql_q() {
  PGPASSWORD="${PGPASSWORD:-}" psql "$DATABASE_URL" -tAq -c "$1" 2>>"$LOG"
}

slug_id=$(psql_q "SELECT id FROM slices WHERE slug = '${SLICE_SLUG//\'/\'\'}' LIMIT 1;")
[[ -z "$slug_id" ]] && exit 0  # slice not yet registered → nothing to police

has_claim=$(psql_q "SELECT 1 FROM slice_events WHERE slice_id = '$slug_id' AND event_type = 'STATUS_CHANGED' AND payload->>'reason' IS NOT NULL AND COALESCE(to_status,'') = 'IN_PROGRESS' LIMIT 1;")
has_close=$(psql_q "SELECT 1 FROM slice_events WHERE slice_id = '$slug_id' AND event_type = 'CLOSED' LIMIT 1;")

emit_drift() {
  local kind="$1"  # idle_without_claim | idle_without_close
  local marker="$MARKDIR/${SLICE_SLUG}.${kind}"
  [[ -f "$marker" ]] && return 0
  local payload
  payload=$(jq -n --arg pane "${TMUX_PANE:-unknown}" --arg kind "$kind" \
    '{type:"DRIFT_DETECTED",pane_id:$pane,drift_kind:"idle_too_long",evidence:("lifecycle_violation:" + $kind),severity:"MEDIUM",recommended_action:"orchestrator: surface AskUserQuestion to operator"}')
  (
    cd "$REPO"
    DATABASE_URL="$DATABASE_URL" npx tsx scripts/slice-event.ts \
      --slug "$SLICE_SLUG" --type DRIFT_DETECTED \
      --payload-json "$payload"
  ) >>"$LOG" 2>&1 && touch "$marker" || true
}

if [[ -z "$has_claim" ]]; then
  emit_drift "idle_without_claim"
elif [[ -z "$has_close" ]]; then
  # Claimed but not closed at idle. Don't emit on the very first WORK_IDLE
  # after claim (work in progress is normal) — only after the second idle
  # turn. Track via a tick file.
  tick="$MARKDIR/${SLICE_SLUG}.idle_tick"
  if [[ -f "$tick" ]]; then
    emit_drift "idle_without_close"
  else
    touch "$tick"
  fi
fi

exit 0
