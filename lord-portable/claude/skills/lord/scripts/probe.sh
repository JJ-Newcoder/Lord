#!/usr/bin/env bash
# Send bare newline to focused terminal; emit the JSONL whose mtime advanced.
# Bash-3.2 compatible (macOS default).
# Usage: probe.sh <jsonl1> <jsonl2> ...
set -uo pipefail
[[ $# -eq 0 ]] && { echo "no candidates"; exit 2; }

TMP=$(mktemp -t lord-probe)
trap 'rm -f "$TMP"' EXIT
for j in "$@"; do
  printf '%s %s\n' "$(stat -f%m "$j" 2>/dev/null || echo 0)" "$j" >> "$TMP"
done

osascript >/dev/null 2>&1 <<OSA
tell application "Visual Studio Code" to activate
delay 0.3
tell application "System Events"
  tell process "Code"
    key code 36
  end tell
end tell
OSA

for _ in 1 2 3 4 5 6; do
  sleep 0.5
  while IFS=' ' read -r BASE J; do
    NOW=$(stat -f%m "$J" 2>/dev/null || echo 0)
    if [[ "$NOW" -gt "$BASE" ]]; then
      echo "$J"
      exit 0
    fi
  done < "$TMP"
done
echo ""
