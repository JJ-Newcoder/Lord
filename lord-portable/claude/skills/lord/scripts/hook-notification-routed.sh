#!/usr/bin/env bash
# hook-notification-routed.sh — claude-code Notification hook.
#
# Fires when the spawned claude session needs operator attention (idle
# waiting for input, permission prompt, or message-to-user). Bridges the
# rail gap left by the ROUND7-005 cron-classifier retirement: previously
# the only question signals were ExitPlanMode (now hooked separately) and
# in-pane text printed under the cooperative-rail directive — the latter
# emitted a bare WORK_IDLE with no question context, so /lord could not
# tell "halted with question" from "finished a normal turn."
#
# This hook captures the pane's recent scrollback (last 80 lines) and
# emits an extended WORK_IDLE event with passthrough fields:
#   awaiting_input: true
#   notification_message: <Notification.message>
#   pane_capture: <last 80 lines, ≤4000 chars>
#
# /lord drain protocol: on WORK_IDLE with awaiting_input=true, surface an
# AskUserQuestion to the operator carrying the question text + answer
# options inferred from the capture, then type the verdict into the pane
# via tmux send-keys.
#
# Required env (exported by lord-tmux.sh start-here): SLICE_SLUG, REPO,
# TMUX_PANE, DATABASE_URL.
set -e
: "${SLICE_SLUG:?SLICE_SLUG not exported by spawn shim}"
: "${REPO:?REPO not exported by spawn shim}"
DATABASE_URL="${DATABASE_URL:-postgresql://excelerator:excelerator_dev@127.0.0.1:15432/excelerator}"
LOG="$HOME/.claude/skills/lord/state/notification-hook.log"

input=$(cat)
message=$(printf '%s' "$input" | jq -r '.message // ""')

# Capture last 80 lines of the pane the hook fires inside.
pane="${TMUX_PANE:-unknown}"
capture=""
if [ "$pane" != "unknown" ]; then
  capture=$(tmux capture-pane -t "$pane" -p -S -80 2>/dev/null | tail -c 4000 || true)
fi

payload=$(jq -n \
  --arg type "WORK_IDLE" \
  --arg pane "$pane" \
  --arg msg "$message" \
  --arg cap "$capture" \
  '{
    type: $type,
    pane_id: $pane,
    idle_seconds: 1,
    awaiting_input: true,
    notification_message: $msg,
    pane_capture: $cap
  }')

(
  cd "$REPO"
  DATABASE_URL="$DATABASE_URL" npx tsx scripts/slice-event.ts \
    --slug "$SLICE_SLUG" --type WORK_IDLE \
    --payload-json "$payload"
) >> "$LOG" 2>&1 || true

# Notification hooks don't gate behavior — exit cleanly so claude continues
# to wait for input as it intended.
exit 0
