#!/usr/bin/env bash
# hook-session-started.sh — SessionStart on startup|resume|clear.
#
# Emits SESSION_STARTED to slice_events so the /lord orchestrator inbox proves
# the pane booted, BEFORE any subsequent hook (PreToolUse on ExitPlanMode) can
# fail. This breaks the single-point-of-failure that bit ARTCO-001 on
# 2026-05-05: when --permission-mode plan was lost (mode cycle / settings
# precedence) the harness rejected ExitPlanMode and the canonical
# PLAN_PRESENTED publisher never ran — leaving the inbox empty and the
# orchestrator blind. SESSION_STARTED is unconditional: every spawned pane
# pings the bus on first activation.
#
# Required env (exported by lord-tmux.sh start-here): SLICE_SLUG, REPO,
# DATABASE_URL.
set -e
: "${SLICE_SLUG:?SLICE_SLUG not exported by spawn shim}"
: "${REPO:?REPO not exported by spawn shim}"
DATABASE_URL="${DATABASE_URL:-postgresql://excelerator:excelerator_dev@127.0.0.1:15432/excelerator}"
LOG="$HOME/.claude/skills/lord/state/session-started-hook.log"

input=$(cat 2>/dev/null || true)
src=$(printf '%s' "$input" | jq -r '.matcher // .source // "startup"' 2>/dev/null || echo "startup")

payload=$(jq -n \
  --arg pane "${TMUX_PANE:-unknown}" \
  --arg src "$src" \
  --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  '{pane_id: $pane, source: $src, started_at: $ts}')

(
  cd "$REPO"
  DATABASE_URL="$DATABASE_URL" npx tsx scripts/slice-event.ts \
    --slug "$SLICE_SLUG" --type SESSION_STARTED \
    --payload-json "$payload"
) >> "$LOG" 2>&1 || true

# Hook is observation-only; never block the pane.
exit 0
