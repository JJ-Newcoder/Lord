#!/usr/bin/env bash
# test-waker-end-to-end.sh — assert lord-daemon writes orchestrator-wakeups.jsonl on PLAN_PRESENTED.
#
# Skips with reason if Postgres unavailable or lord-daemon not running.

set -euo pipefail

DSN="${DATABASE_URL:-postgresql://excelerator:excelerator_dev@127.0.0.1:15432/excelerator}"
STATE_DIR="$HOME/.claude/skills/lord/state"
WAKEUPS="$STATE_DIR/orchestrator-wakeups.jsonl"
SLUG="WAKER-SMOKE-$(date +%s)-$$"
SESSION="waker-smoke-$$"
MANIFEST="$STATE_DIR/${SESSION}.json"
HOST_REPO="${LORD_HOST_REPO:-$HOME/Desktop/Serverio/Excelerator}"

skip() {
  echo "SKIP test-waker-end-to-end: $*" >&2
  exit 0
}

cleanup() {
  rm -f "$MANIFEST" "$STATE_DIR/${SESSION}.inbox.jsonl" || true
}
trap cleanup EXIT

if ! command -v psql >/dev/null 2>&1; then
  skip "psql not on PATH"
fi
if ! psql "$DSN" -tA -c 'SELECT 1' >/dev/null 2>&1; then
  skip "Postgres at $DSN unreachable"
fi
if ! launchctl print "gui/$(id -u)/com.lord.daemon" 2>/dev/null | grep -q 'state = running'; then
  skip "com.lord.daemon LaunchAgent not running"
fi
if [[ ! -d "$HOST_REPO" ]] || [[ ! -f "$HOST_REPO/scripts/slice-event.ts" ]]; then
  skip "host repo $HOST_REPO missing or has no scripts/slice-event.ts"
fi

# Synthesize a minimal manifest so the daemon's resolveSlug() finds our slug.
mkdir -p "$STATE_DIR"
cat >"$MANIFEST" <<JSON
{
  "session": "$SESSION",
  "host_repo": "$HOST_REPO",
  "panes": {
    "0": { "slice_slug": "$SLUG", "tmux_target": "irrelevant:0.0", "stage": "planning" }
  }
}
JSON

# Insert a fixture slice row directly so slice-event.ts will accept the event.
psql "$DSN" -v ON_ERROR_STOP=1 -tA <<SQL >/dev/null
INSERT INTO slices (slug, title, status, intent, risk, body_path)
VALUES ('$SLUG', 'waker smoke fixture', 'TODO', 'OBSERVE', 'LOW', '/tmp/none')
ON CONFLICT (slug) DO NOTHING;
SQL

# Fire the event.
DATABASE_URL="$DSN" \
  npx tsx "$HOST_REPO/scripts/slice-event.ts" \
  --slug "$SLUG" --type PLAN_PRESENTED \
  --payload-json '{"awaiting_input":true,"smoke":true}' >/dev/null

# Poll orchestrator-wakeups.jsonl for the slug, up to 2s.
deadline=$(( $(date +%s) + 2 ))
hit=""
while (( $(date +%s) <= deadline )); do
  if [[ -f "$WAKEUPS" ]] && grep -q "\"slug\":\"$SLUG\"" "$WAKEUPS" 2>/dev/null; then
    hit=$(grep "\"slug\":\"$SLUG\"" "$WAKEUPS" | tail -1)
    break
  fi
  sleep 0.1
done

# Tear down the fixture slice (best-effort).
psql "$DSN" -tA -c "DELETE FROM slice_events WHERE slug='$SLUG'; DELETE FROM slices WHERE slug='$SLUG';" >/dev/null 2>&1 || true

if [[ -z "$hit" ]]; then
  echo "FAIL: no wakeup record for $SLUG within 2s in $WAKEUPS" >&2
  exit 1
fi

echo "PASS: wakeup record landed: $hit"
