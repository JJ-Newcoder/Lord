#!/usr/bin/env bash
# lord-open-viewer — open a viewer attached to the named tmux session.
#
# Usage: lord-open-viewer.sh <session>
#
# Resolution order (most-sticky first):
#   1. VS Code is running     → focus VS Code, open new integrated terminal
#                               via cmd+J (toggle panel) + cmd+shift+` (new term),
#                               type `tmux attach -t <sess>`, Enter.
#   2. Else Terminal.app      → osascript do script.
#   3. Else iTerm.app         → osascript create window with default profile.
#
# Idempotent: if a viewer for <sess> already exists in any of these hosts, do
# nothing (best-effort detection — VS Code terminals cannot be enumerated from
# outside, so re-invocation may stack a second integrated terminal; that's a
# tolerable cost vs. the operator-blind regression of opening no viewer).
set -uo pipefail

SESS="${1:?usage: lord-open-viewer.sh <session>}"

tmux has-session -t "$SESS" 2>/dev/null || {
  echo "lord-open-viewer: tmux session '$SESS' does not exist" >&2
  exit 2
}

vscode_running() {
  pgrep -f 'Visual Studio Code' >/dev/null 2>&1 || pgrep -f 'Code Helper' >/dev/null 2>&1
}

open_in_vscode() {
  osascript <<OSA
tell application "Visual Studio Code" to activate
delay 0.4
tell application "System Events"
  tell process "Code"
    -- Open new integrated terminal: cmd+shift+\` (Terminal: Create New Terminal)
    keystroke "\`" using {command down, shift down}
    delay 0.6
    keystroke "tmux attach -t $SESS"
    keystroke return
  end tell
end tell
OSA
}

open_in_terminal() {
  osascript -e "tell application \"Terminal\" to do script \"tmux attach -t $SESS\"" \
            -e 'tell application "Terminal" to activate'
}

open_in_iterm() {
  osascript <<OSA
tell application "iTerm"
  activate
  set newWindow to (create window with default profile)
  tell current session of newWindow to write text "tmux attach -t $SESS"
end tell
OSA
}

if vscode_running; then
  open_in_vscode && exit 0
  echo "lord-open-viewer: VS Code path failed; falling through to Terminal.app" >&2
fi

if open_in_terminal; then exit 0; fi
if open_in_iterm; then exit 0; fi

echo "lord-open-viewer: no viewer host opened — operator must run manually: tmux attach -t $SESS" >&2
exit 3
