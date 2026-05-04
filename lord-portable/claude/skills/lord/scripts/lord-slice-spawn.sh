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

SLUG="${1:?usage: lord-slice-spawn.sh <slug> <title> <body-file> [extra-flags]}"
TITLE="${2:?need title}"
BODY="${3:?need body file}"
shift 3

# LORD-001: resolve host repo + DSN before any DB or git work. Precedence
# documented in lib/resolve-host-repo.sh. The slice spawn does not own a
# session name (slug-scoped only), so cwd autodetect or env/flag drive it.
. "$(dirname "$0")/lib/resolve-host-repo.sh"
REPO="$(resolve_host_repo "$@")" || exit $?
HOST_DB="$(resolve_host_dsn "$REPO")" || exit $?
export DATABASE_URL="${DATABASE_URL:-$HOST_DB}"
echo "[lord-slice-spawn] slug=$SLUG repo=$REPO dsn=$(echo "$HOST_DB" | sed 's|://[^@]*@|://***@|')" >&2

# Strip resolver flags so they don't leak into slice-plan.ts argv.
_filtered=()
_i=1
while (( _i <= $# )); do
  _arg="${!_i}"
  case "$_arg" in
    --host-repo)   _i=$((_i+2)); continue ;;
    --host-repo=*) _i=$((_i+1)); continue ;;
  esac
  _filtered+=("$_arg")
  _i=$((_i+1))
done
set -- "${_filtered[@]}"

[[ -f "$BODY" ]] || { echo "BLOCKED $SLUG body-file-missing:$BODY"; exit 2; }

# Pass remaining flags through verbatim (--paths, --adr-ref, --risk, --intent, --priority, etc.)
cd "$REPO"

# Pre-flight (ROUND15-003): if the body lives in working tree but not in HEAD,
# commit it here so slice-plan and slice-close both see HEAD-resident content.
# slice-plan.ts performs the same check authoritatively; this is a defensive
# layer that produces a friendlier "lord pre-flight" commit subject when used.
if ! git ls-files --error-unmatch -- "$BODY" >/dev/null 2>&1 \
   || [[ -n "$(git status --porcelain -- "$BODY" 2>/dev/null)" ]]; then
  staged_other=$(git diff --cached --name-only | grep -v -F -x -- "$BODY" || true)
  if [[ -n "$staged_other" ]]; then
    echo "BLOCKED $SLUG body-uncommitted-with-staged-conflict"
    exit 5
  fi
  if ! git add -- "$BODY" 2>/dev/null \
       || ! git commit --quiet -m "chore(slice): plan $SLUG (lord pre-flight)" -- "$BODY" 2>/dev/null; then
    echo "BLOCKED $SLUG body-commit-failed"
    exit 5
  fi
fi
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
