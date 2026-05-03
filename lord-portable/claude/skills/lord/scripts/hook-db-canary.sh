#!/usr/bin/env bash
# SessionStart soft-harness hook — emits a one-shot warning into pane context
# when DATABASE_URL is shadowed or unreachable for the slice_events writer.
# Inputs: stdin JSON per Claude Code SessionStart spec; consumed but unused.
# Output: {"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"..."}}
# Exit 0 silently on healthy DB; non-zero is never used (soft observer).

set -u
cat >/dev/null  # drain stdin

REPO="${REPO:-}"
SLUG="${SLICE_SLUG:-}"
EXPECTED="postgresql://excelerator:excelerator_dev@127.0.0.1:15432/excelerator"
WARN=""

if [[ -z "$REPO" || ! -d "$REPO" ]]; then
  WARN="WARN: REPO not exported into pane shell — slice CLIs cannot resolve project root."
elif [[ -n "$SLUG" ]]; then
  ENVDB=""
  if [[ -f "$REPO/.env" ]]; then
    # Last-write-wins per dotenv semantics — use tail to surface the effective binding.
    ENVDB=$(grep -E '^DATABASE_URL=' "$REPO/.env" | tail -1 | sed 's/^DATABASE_URL=//; s/^["'\'']//; s/["'\'']$//')
  fi
  COUNT=0
  if [[ -f "$REPO/.env" ]]; then
    COUNT=$(grep -cE '^DATABASE_URL=' "$REPO/.env" || true)
  fi
  if [[ "$COUNT" -gt 1 ]]; then
    WARN="WARN: DATABASE_URL shadowed by .env duplicate-key — slice_events writes will silently fail. Use explicit DATABASE_URL=$EXPECTED before slice CLIs."
  elif [[ -n "$ENVDB" && "$ENVDB" != "$EXPECTED" ]]; then
    WARN="WARN: .env DATABASE_URL ($ENVDB) does not match the lord-canonical $EXPECTED. Override before invoking slice CLIs."
  else
    PROBE=$(DATABASE_URL="$EXPECTED" psql "$EXPECTED" -At -c "SELECT 1 FROM slices LIMIT 1;" 2>&1 || true)
    if [[ "$PROBE" != "1" && "$PROBE" != "" ]]; then
      WARN="WARN: slices table probe failed against $EXPECTED — $(printf '%s' "$PROBE" | head -1)"
    fi
  fi
fi

if [[ -n "$WARN" ]]; then
  jq -nc --arg ctx "$WARN" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$ctx}}'
fi
exit 0
