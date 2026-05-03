#!/usr/bin/env bash
# SessionStart soft-harness hook — injects the slice body file plus any cited
# ADR bodies into pane context, capped at 8 KB. Soft observer; failures are
# swallowed so a broken loader never blocks a pane.
# Output: {"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"..."}}

set -u
cat >/dev/null

REPO="${REPO:-}"
SLUG="${SLICE_SLUG:-}"

[[ -z "$REPO" || -z "$SLUG" || ! -d "$REPO" ]] && exit 0

BODY="$REPO/.cortex-slices/$SLUG.md"
[[ ! -f "$BODY" ]] && exit 0

CAP=8192
BUF=$'## Slice body\n'
BUF+=$(cat "$BODY")
BUF+=$'\n'

# Extract ADR refs (e.g. ADR-145) and append matching docs.
SEEN=""
while IFS= read -r ADR; do
  [[ -z "$ADR" ]] && continue
  case " $SEEN " in *" $ADR "*) continue ;; esac
  SEEN="$SEEN $ADR"
  NUM=$(printf '%s' "$ADR" | sed 's/ADR-//')
  MATCH=$(ls "$REPO/docs/adr/"${NUM}*.md 2>/dev/null | head -1 || true)
  if [[ -n "$MATCH" ]]; then
    BUF+=$'\n## '"$ADR"$' ('"$(basename "$MATCH")"$')\n'
    BUF+=$(head -120 "$MATCH")
    BUF+=$'\n'
  fi
done < <(grep -oE 'ADR-[0-9]+' "$BODY" | sort -u)

# Cap to 8 KB to respect Claude Code context-injection limits.
LEN=${#BUF}
if (( LEN > CAP )); then
  BUF="${BUF:0:CAP}"$'\n…(truncated at 8KB)'
fi

jq -nc --arg ctx "$BUF" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$ctx}}'
exit 0
