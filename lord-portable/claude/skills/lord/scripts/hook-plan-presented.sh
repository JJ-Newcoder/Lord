#!/usr/bin/env bash
# DEPRECATED 2026-05-05 by LORDFIX-OBS-001: ExitPlanMode rail abandoned; manual slice-event PLAN_PRESENTED emit is canonical. See state/lordfix-obs-001-diagnosis.md.
# hook-plan-presented.sh — PreToolUse on ExitPlanMode.
#
# Routes the spawned session's plan through /lord instead of the native
# Claude Code numbered-prompt UI:
#   1. emits PLAN_PRESENTED to slice_events with the plan body in the payload
#      so the lord daemon drains it into the per-session inbox.
#   2. denies the ExitPlanMode call so the in-pane "1/2/3/4" prompt never
#      renders. Claude's turn ends, the Stop hook fires WORK_IDLE, and the
#      orchestrator surfaces an AskUserQuestion (Approve/Refine/Reject) to
#      the operator. The verdict is typed back into the pane via
#      `tmux send-keys` — never typed manually.
#
# Required env (exported by lord-tmux.sh start-here): SLICE_SLUG, REPO,
# DATABASE_URL (falls back to the canonical lord URL).
set -e
: "${SLICE_SLUG:?SLICE_SLUG not exported by spawn shim}"
: "${REPO:?REPO not exported by spawn shim}"
DATABASE_URL="${DATABASE_URL:-postgresql://excelerator:excelerator_dev@127.0.0.1:15432/excelerator}"
LOG="$HOME/.claude/skills/lord/state/plan-presented-hook.log"

input=$(cat)
plan_full=$(printf '%s' "$input" | jq -r '.tool_input.plan // ""')

# Schema cap is 2000 chars on plan_summary; truncate with marker if longer.
plan_summary=$(printf '%s' "$plan_full" | head -c 1900)
if [ "${#plan_full}" -gt 1900 ]; then
  plan_summary="${plan_summary}

...[truncated; full plan in pane scrollback]"
fi

payload=$(jq -n \
  --arg type "PLAN_PRESENTED" \
  --arg pane "${TMUX_PANE:-unknown}" \
  --arg summary "$plan_summary" \
  '{type: $type, pane_id: $pane, plan_summary: $summary}')

(
  cd "$REPO"
  DATABASE_URL="$DATABASE_URL" npx tsx scripts/slice-event.ts \
    --slug "$SLICE_SLUG" --type PLAN_PRESENTED \
    --payload-json "$payload"
) >> "$LOG" 2>&1 || true

jq -n '{
  hookSpecificOutput: {
    hookEventName: "PreToolUse",
    permissionDecision: "deny",
    permissionDecisionReason: "Plan routed to /lord orchestrator. Halt this turn — do not retry ExitPlanMode. The operator verdict (Approve / Refine / Reject) will arrive as your next user message via tmux send-keys. While waiting, do nothing."
  }
}'
