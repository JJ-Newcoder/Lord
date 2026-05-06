#!/usr/bin/env bash
# test-monitor-channel.sh — assert the single-file Monitor channel works.
#
# Slice:      LORDFIX-OBS-001-monitor-and-plan-mode
# Diagnosis:  ~/.claude/skills/lord/state/lordfix-obs-001-diagnosis.md
#
# What this proves: a `tail -F orchestrator-wakeups.jsonl | grep -E ...`
# subscription armed BEFORE a synthetic PLAN_PRESENTED line is appended
# delivers that line to grep stdout within 5 seconds. This is the rail
# the orchestrator's Monitor command rides on.
#
# Synthetic line marker: `event_id` always starts with `diag-` so the
# line can be identified and filtered by downstream readers. The line
# is appended once per run and is permanent (the wakeups log is append-
# only by design) — but the `diag-` prefix makes it trivially greppable
# and excludable.
#
# Exit codes: 0 = PASS, non-zero = FAIL with diagnostic on stderr.

set -uo pipefail

WAKEUPS="$HOME/.claude/skills/lord/state/orchestrator-wakeups.jsonl"
RAND="$(date +%s)-$$-$RANDOM"
EVENT_ID="diag-${RAND}"
TS="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
LINE="{\"ts\":\"${TS}\",\"event_id\":\"${EVENT_ID}\",\"slug\":\"diag-monitor\",\"event_type\":\"PLAN_PRESENTED\",\"session\":\"diag\"}"
HIT_FILE="$(mktemp -t test-monitor-channel.XXXXXX)"

cleanup() {
  rm -f "$HIT_FILE" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$(dirname "$WAKEUPS")"
# Ensure the file exists so tail -F has something to attach to.
touch "$WAKEUPS"

# Start the tail|grep subscription in the background BEFORE the emit.
# `tail -n0` skips backlog so we only catch lines appended after arm.
# `-m1` makes grep exit on first match.
# macOS lacks `timeout(1)`, so we wrap in a subshell with a watchdog
# that kills the pipeline after 5 s.
(
  tail -n0 -F "$WAKEUPS" 2>/dev/null \
    | grep --line-buffered -m1 -E '"event_type":"PLAN_PRESENTED"' \
    > "$HIT_FILE" 2>/dev/null &
  PIPE_PID=$!
  ( sleep 5; kill -TERM "$PIPE_PID" 2>/dev/null; pkill -P "$PIPE_PID" 2>/dev/null ) &
  WATCHDOG_PID=$!
  wait "$PIPE_PID" 2>/dev/null
  kill "$WATCHDOG_PID" 2>/dev/null
) &
TAIL_PID=$!

# Give tail time to attach + arm its kqueue/poll loop before we emit.
sleep 0.5

# Emit the synthetic line.
printf '%s\n' "$LINE" >> "$WAKEUPS"

# Wait for the subscription subshell to exit (either match or watchdog).
wait "$TAIL_PID" 2>/dev/null || true

if [[ -s "$HIT_FILE" ]] && grep -q "$EVENT_ID" "$HIT_FILE"; then
  echo "[test-monitor-channel] PASS"
  exit 0
fi

echo "[test-monitor-channel] FAIL: synthetic PLAN_PRESENTED (event_id=${EVENT_ID}) not delivered via tail|grep within 5s" >&2
echo "[test-monitor-channel] wakeups file: $WAKEUPS" >&2
echo "[test-monitor-channel] hit-file contents:" >&2
cat "$HIT_FILE" >&2 2>/dev/null || true
echo "[test-monitor-channel] tail -n3 of wakeups:" >&2
tail -n3 "$WAKEUPS" >&2 2>/dev/null || true
exit 1
