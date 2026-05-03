#!/usr/bin/env bash
# lord-slice-spawn — compose a slice body, register via slice-plan, return slug + body path.
#
# Usage:
#   lord-slice-spawn.sh <slug> <title> <body-file> [--paths CSV] [--adr-ref CSV] [--risk LOW|MEDIUM|HIGH] [--intent READ_ONLY|MUTATE]
#
# Output (machine-parseable, single line):
#   PLANNED <slug> <body-path> <risk>
#   BLOCKED <slug> <reason>
#
# Pre-flight: ensures DATABASE_URL points at the host-reachable Postgres.
# Body file must already exist (caller drafts it). Sections enforced by slices:gate:
#   # <title>, ## Goal, ## Scope, ## Done when, ## Next prompt
set -uo pipefail

REPO=/Users/jonasjakstas/Desktop/Serverio/Excelerator
HOST_DB=postgresql://excelerator:excelerator_dev@127.0.0.1:15432/excelerator
export DATABASE_URL="${DATABASE_URL:-$HOST_DB}"

SLUG="${1:?usage: lord-slice-spawn.sh <slug> <title> <body-file> [extra-flags]}"
TITLE="${2:?need title}"
BODY="${3:?need body file}"
shift 3

[[ -f "$BODY" ]] || { echo "BLOCKED $SLUG body-file-missing:$BODY"; exit 2; }

# Pass remaining flags through verbatim (--paths, --adr-ref, --risk, --intent, --priority, etc.)
cd "$REPO"
out=$(npx --yes tsx scripts/slice-plan.ts \
  --slug "$SLUG" \
  --title "$TITLE" \
  --body "$BODY" \
  "$@" 2>&1)
rc=$?

if [[ $rc -ne 0 ]]; then
  reason=$(echo "$out" | grep -oE 'BLOCKED[^\n]*' | head -1 | head -c 120)
  [[ -z "$reason" ]] && reason=$(echo "$out" | tail -1 | head -c 120)
  echo "BLOCKED $SLUG ${reason:-exit-$rc}"
  exit 5
fi

risk=$(echo "$out" | jq -r '.risk // "LOW"' 2>/dev/null || echo "UNKNOWN")
echo "PLANNED $SLUG $BODY $risk"
