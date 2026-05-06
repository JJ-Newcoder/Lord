#!/usr/bin/env bash
# SessionStart soft-harness hook — emits a one-shot warning into pane context
# when DATABASE_URL is shadowed or unreachable for the slice_events writer.
#
# Multi-tenant fix (2026-05-04): the canonical DSN is resolved from
#   1. ~/.claude/skills/lord/state/config.json -> dsn_overrides[$REPO]
#   2. ~/.claude/skills/slice-loop/state/tenants.json -> tenants[].db_dsn where path == $REPO
# The previous hardcoded excelerator URL caused spawned panes in non-excelerator
# tenants (e.g. artco) to misread "lord-canonical" as authoritative and run psql
# against the wrong database. v1 baseline M7 = 0/2 documents the failure mode.
#
# Inputs: stdin JSON per Claude Code SessionStart spec; consumed but unused.
# Output: {"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"..."}}
# Exit 0 silently on healthy DB; non-zero is never used (soft observer).

set -u
cat >/dev/null  # drain stdin

REPO="${REPO:-}"
SLUG="${SLICE_SLUG:-}"
WARN=""

CONFIG="$HOME/.claude/skills/lord/state/config.json"
TENANTS="$HOME/.claude/skills/slice-loop/state/tenants.json"

resolve_canonical_dsn() {
  local repo="$1"
  local dsn=""
  # 1. dsn_overrides (operator-curated docker→host translation)
  if [[ -f "$CONFIG" ]]; then
    dsn=$(jq -r --arg repo "$repo" '.dsn_overrides[$repo] // empty' "$CONFIG" 2>/dev/null)
  fi
  if [[ -n "$dsn" ]]; then
    printf '%s' "$dsn"
    return 0
  fi
  # 2. tenants registry (host-reachable form for most tenants)
  if [[ -f "$TENANTS" ]]; then
    dsn=$(jq -r --arg repo "$repo" '.tenants[] | select(.path == $repo) | .db_dsn // empty' "$TENANTS" 2>/dev/null)
  fi
  printf '%s' "$dsn"
}

if [[ -z "$REPO" || ! -d "$REPO" ]]; then
  WARN="WARN: REPO not exported into pane shell — slice CLIs cannot resolve project root."
elif [[ -n "$SLUG" ]]; then
  EXPECTED=$(resolve_canonical_dsn "$REPO")
  if [[ -z "$EXPECTED" ]]; then
    WARN="WARN: REPO=$REPO is not registered in $TENANTS and has no dsn_overrides entry. Cannot assert a canonical DATABASE_URL — register the tenant before spawning slice work."
  else
    ENVDB=""
    COUNT=0
    if [[ -f "$REPO/.env" ]]; then
      # Last-write-wins per dotenv semantics — use tail to surface the effective binding.
      ENVDB=$(grep -E '^DATABASE_URL=' "$REPO/.env" | tail -1 | sed 's/^DATABASE_URL=//; s/^["'\'']//; s/["'\'']$//')
      COUNT=$(grep -cE '^DATABASE_URL=' "$REPO/.env" || true)
    fi
    if [[ "$COUNT" -gt 1 ]]; then
      WARN="WARN: DATABASE_URL shadowed by .env duplicate-key in $REPO — slice_events writes will silently fail. Use explicit DATABASE_URL=$EXPECTED before slice CLIs."
    elif [[ -n "$ENVDB" && "$ENVDB" != "$EXPECTED" ]]; then
      WARN="WARN: .env DATABASE_URL ($ENVDB) does not match the tenant-canonical DSN for $REPO ($EXPECTED). Override before invoking slice CLIs."
    else
      # Strip prisma-only query params (`?schema=…`, `&schema=…`) before psql probe;
      # libpq rejects unknown URI parameters as invalid even though Prisma uses them.
      PROBE_DSN=$(printf '%s' "$EXPECTED" | sed -E 's/[?&]schema=[^&]*//; s/\?$//; s/\?&/?/')
      PROBE=$(DATABASE_URL="$PROBE_DSN" psql "$PROBE_DSN" -At -c "SELECT 1 FROM slices LIMIT 1;" 2>&1 || true)
      if [[ "$PROBE" != "1" && "$PROBE" != "" ]]; then
        WARN="WARN: slices table probe failed against $EXPECTED — $(printf '%s' "$PROBE" | head -1)"
      fi
    fi
  fi
fi

if [[ -n "$WARN" ]]; then
  jq -nc --arg ctx "$WARN" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$ctx}}'
fi
exit 0
