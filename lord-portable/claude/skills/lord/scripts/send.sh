#!/usr/bin/env bash
# Focus VS Code terminal at index N and type a string + Return.
# Usage: send.sh <terminal-index 1..6> <text>
set -euo pipefail
N="${1:?usage: send.sh <index> <text>}"
TEXT="${2:?missing text}"
case "$N" in
  1) KC=18 ;; 2) KC=19 ;; 3) KC=20 ;; 4) KC=21 ;; 5) KC=23 ;; 6) KC=22 ;;
  *) echo "invalid index $N"; exit 2 ;;
esac
ESC=$(printf '%s' "$TEXT" | sed 's/\\/\\\\/g; s/"/\\"/g')
osascript <<OSA
tell application "Visual Studio Code" to activate
delay 0.4
tell application "System Events"
  tell process "Code"
    key code $KC using {control down, option down}
    delay 0.5
    keystroke "$ESC"
    delay 0.2
    key code 36
  end tell
end tell
OSA
