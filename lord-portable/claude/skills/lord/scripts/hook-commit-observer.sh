#!/usr/bin/env bash
# PostToolUse soft-harness hook — observes successful `git commit` invocations
# from a Bash tool call and emits a COMMIT_LANDED slice_event. Pure observer:
# exits 0 with no stdout regardless of outcome so it never blocks a pane.

set -u

INPUT=$(cat)
REPO="${REPO:-}"
SLUG="${SLICE_SLUG:-}"
LOG="$HOME/.claude/skills/lord/state/commit-observer.log"

[[ -z "$REPO" || -z "$SLUG" || ! -d "$REPO" ]] && exit 0

TOOL=$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null || true)
[[ "$TOOL" != "Bash" ]] && exit 0

CMD=$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null || true)
[[ -z "$CMD" ]] && exit 0

# Match `git commit` but skip dry-runs and amends to a prior commit's message edit.
echo "$CMD" | grep -Eq '(^|[[:space:]])git[[:space:]]+(-[^[:space:]]+[[:space:]]+)*commit([[:space:]]|$)' || exit 0
echo "$CMD" | grep -Eq -- '--dry-run' && exit 0

SUCCESS=$(printf '%s' "$INPUT" | jq -r '
  .tool_response // {} |
  if type=="object" then
    (.success // .interrupted // empty) | tostring
  else "true" end' 2>/dev/null || echo "true")
[[ "$SUCCESS" == "false" ]] && exit 0

cd "$REPO" || exit 0
SHA=$(git rev-parse HEAD 2>/dev/null || true)
[[ -z "$SHA" ]] && exit 0

# Skip duplicates: only emit if HEAD differs from last-observed sha for this slug.
STAMP="$HOME/.claude/skills/lord/state/.commit-observer.$SLUG.sha"
if [[ -f "$STAMP" ]] && [[ "$(cat "$STAMP")" == "$SHA" ]]; then
  exit 0
fi
printf '%s' "$SHA" > "$STAMP"

SUBJ=$(git log -1 --pretty=%s 2>/dev/null || true)
REFS=$(git log -1 --pretty=%B 2>/dev/null | grep -oE 'ADR-[0-9]+' | sort -u | jq -R . | jq -sc . 2>/dev/null || echo '[]')

PAYLOAD=$(jq -nc --arg sha "$SHA" --arg subj "$SUBJ" --argjson refs "$REFS" \
  '{commit_sha:$sha,commit_subject:$subj,refs:$refs}')

DATABASE_URL="${DATABASE_URL:-postgresql://excelerator:excelerator_dev@127.0.0.1:15432/excelerator}" \
  npx tsx scripts/slice-event.ts --slug "$SLUG" --type COMMIT_LANDED \
  --payload-json "$PAYLOAD" >> "$LOG" 2>&1 || true

exit 0
