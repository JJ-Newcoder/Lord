#!/usr/bin/env bash
# LORDFIX-003 regression: `lord-tmux.sh start-here` defaults <host:win> to the
# caller's currently-attached window via $TMUX_PANE. Override path tested via
# `--window <host:win>` flag.
#
# Strategy: spin a private tmux server (`-L lordfix003`) with a session that
# has two windows, fixture a minimal slice body + spawned-settings.json, stub
# `claude` so the spawn shim does not actually fork a REPL, and assert the new
# pane lands in the expected window.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LORD_TMUX="$SCRIPT_DIR/lord-tmux.sh"
SOCK="lordfix003-test"
SESS="harness"

cleanup() {
  tmux -L "$SOCK" kill-server 2>/dev/null || true
  rm -rf "$TMPROOT"
}
trap cleanup EXIT

TMPROOT=$(mktemp -d -t lordfix003.XXXXXX)
FAKE_REPO="$TMPROOT/repo"
mkdir -p "$FAKE_REPO/.cortex-slices"
git -C "$FAKE_REPO" init -q
git -C "$FAKE_REPO" config user.email t@t
git -C "$FAKE_REPO" config user.name t
: > "$FAKE_REPO/seed"
git -C "$FAKE_REPO" add seed
git -C "$FAKE_REPO" commit -q -m seed

mk_body() {
  local slug=$1
  cat > "$FAKE_REPO/.cortex-slices/${slug}.md" <<EOF
# ${slug} fixture

## Goal
Stub.

## Scope
In: nothing.
Out: everything.

## Done when
- Test asserts pane window.

## Next prompt
echo "fixture-prompt-${slug}"
EOF
}
mk_body SLUG-DEFAULT
mk_body SLUG-OVERRIDE

# Stub claude so the spawn shim does not launch a real REPL. Stub `tmux send-keys`
# is unnecessary — we just need PATH to find a no-op `claude` when the shim's
# send-keys eventually runs `claude …` inside a pane (it never executes here
# because we kill the server before the keystrokes process).
SETTINGS_DIR="$HOME/.claude/skills/lord/state"
SETTINGS="$SETTINGS_DIR/spawned-settings.json"
[[ -f "$SETTINGS" ]] || { echo "FATAL: missing $SETTINGS — author it before running test" >&2; exit 1; }

PATH_STUB="$TMPROOT/bin"; mkdir -p "$PATH_STUB"
cat > "$PATH_STUB/claude" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
chmod +x "$PATH_STUB/claude"
export PATH="$PATH_STUB:$PATH"

# Fresh server with two windows.
tmux -L "$SOCK" new-session -d -s "$SESS" -n win0
tmux -L "$SOCK" new-window -t "$SESS" -n win1
W0_IDX=$(tmux -L "$SOCK" list-windows -t "$SESS" -F '#{window_index} #{window_name}' | awk '$2=="win0"{print $1; exit}')
W1_IDX=$(tmux -L "$SOCK" list-windows -t "$SESS" -F '#{window_index} #{window_name}' | awk '$2=="win1"{print $1; exit}')

# ===========================================================================
# Test 1: no --window arg → should resolve to caller's window via $TMUX_PANE.
# We simulate the caller pane by selecting window 1 and capturing one of its
# pane ids, then invoking lord-tmux.sh with TMUX_PANE / TMUX env populated to
# that pane.
# ===========================================================================
CALLER_PANE=$(tmux -L "$SOCK" list-panes -t "$SESS:$W1_IDX" -F '#{pane_id}' | head -1)
TMUX_SOCK_PATH=$(tmux -L "$SOCK" display-message -p '#{socket_path}')

PANES_BEFORE_W1=$(tmux -L "$SOCK" list-panes -t "$SESS:$W1_IDX" -F '#{pane_id}' | wc -l | tr -d ' ')

env -i HOME="$HOME" PATH="$PATH" \
  TMUX="$TMUX_SOCK_PATH,0,0" TMUX_PANE="$CALLER_PANE" \
  bash "$LORD_TMUX" start-here --host-repo "$FAKE_REPO" SLUG-DEFAULT \
  > "$TMPROOT/out1.log" 2> "$TMPROOT/err1.log" || {
    echo "FAIL: default-window invocation exited non-zero" >&2
    cat "$TMPROOT/err1.log" >&2
    exit 1
  }

PANES_AFTER_W1=$(tmux -L "$SOCK" list-panes -t "$SESS:$W1_IDX" -F '#{pane_id}' | wc -l | tr -d ' ')
PANES_AFTER_W0=$(tmux -L "$SOCK" list-panes -t "$SESS:$W0_IDX" -F '#{pane_id}' | wc -l | tr -d ' ')

if (( PANES_AFTER_W1 != PANES_BEFORE_W1 + 1 )); then
  echo "FAIL: expected window $W1_IDX pane count +1; got $PANES_BEFORE_W1 → $PANES_AFTER_W1" >&2
  cat "$TMPROOT/err1.log" >&2
  exit 1
fi
if (( PANES_AFTER_W0 != 1 )); then
  echo "FAIL: window $W0_IDX should still have 1 pane; got $PANES_AFTER_W0" >&2
  exit 1
fi
echo "PASS test 1: no --window → spawned into caller's attached window ($SESS:$W1_IDX)"

# ===========================================================================
# Test 2: --window <host:win> override → spawns into the explicitly named window
# even though caller's $TMUX_PANE points elsewhere.
# ===========================================================================
PANES_BEFORE_W0=$(tmux -L "$SOCK" list-panes -t "$SESS:$W0_IDX" -F '#{pane_id}' | wc -l | tr -d ' ')

env -i HOME="$HOME" PATH="$PATH" \
  TMUX="$TMUX_SOCK_PATH,0,0" TMUX_PANE="$CALLER_PANE" \
  bash "$LORD_TMUX" start-here --window "$SESS:$W0_IDX" --host-repo "$FAKE_REPO" SLUG-OVERRIDE \
  > "$TMPROOT/out2.log" 2> "$TMPROOT/err2.log" || {
    echo "FAIL: --window override invocation exited non-zero" >&2
    cat "$TMPROOT/err2.log" >&2
    exit 1
  }

PANES_AFTER_W0=$(tmux -L "$SOCK" list-panes -t "$SESS:$W0_IDX" -F '#{pane_id}' | wc -l | tr -d ' ')
if (( PANES_AFTER_W0 != PANES_BEFORE_W0 + 1 )); then
  echo "FAIL: expected window $W0_IDX pane count +1 with --window override; got $PANES_BEFORE_W0 → $PANES_AFTER_W0" >&2
  cat "$TMPROOT/err2.log" >&2
  exit 1
fi
echo "PASS test 2: --window $SESS:$W0_IDX → spawned into override window"

echo "ALL PASS — LORDFIX-003 regression green"
