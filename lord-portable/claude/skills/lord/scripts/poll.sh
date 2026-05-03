#!/usr/bin/env bash
# Tail a session JSONL and emit a one-word state classification.
# Usage: poll.sh <jsonl-path>
# Output: <state> | <last-assistant-summary-clipped>
set -euo pipefail
JSONL="${1:?usage: poll.sh <jsonl-path>}"
[[ -f "$JSONL" ]] || { echo "missing|$JSONL"; exit 0; }

LAST=$(tail -400 "$JSONL" | jq -c 'select(.type=="assistant")' 2>/dev/null | tail -1)
if [[ -z "$LAST" ]]; then echo "empty|"; exit 0; fi

# Detect ExitPlanMode tool use → waiting plan approval
if echo "$LAST" | jq -e '.message.content[]? | select(.type=="tool_use" and .name=="ExitPlanMode")' >/dev/null 2>&1; then
  echo "waiting_plan_approval|plan presented for approval"
  exit 0
fi

# Detect AskUserQuestion tool use → waiting on substantive question
QPAYLOAD=$(echo "$LAST" | jq -r '.message.content[]? | select(.type=="tool_use" and .name=="AskUserQuestion") | .input.questions[0].header // empty' 2>/dev/null)
if [[ -n "$QPAYLOAD" ]]; then
  echo "waiting_question|$QPAYLOAD"
  exit 0
fi

# Detect any pending tool_use (still working)
if echo "$LAST" | jq -e '.message.content[]? | select(.type=="tool_use")' >/dev/null 2>&1; then
  TOOLNAME=$(echo "$LAST" | jq -r '.message.content[]? | select(.type=="tool_use") | .name' | head -1)
  echo "working|tool:$TOOLNAME"
  exit 0
fi

# Pure text response, no tool — likely turn-end. Check growth.
LAST_TEXT=$(echo "$LAST" | jq -r '.message.content[]? | select(.type=="text") | .text' 2>/dev/null | head -c 120 | tr '\n' ' ')
echo "idle|$LAST_TEXT"
