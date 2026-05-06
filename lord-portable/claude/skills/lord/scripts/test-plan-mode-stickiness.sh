#!/usr/bin/env bash
# test-plan-mode-stickiness.sh — DRAFT, manual procedure (NOT auto-runnable).
#
# Slice:      LORDFIX-OBS-001-monitor-and-plan-mode
# Diagnosis:  ~/.claude/skills/lord/state/lordfix-obs-001-diagnosis.md
#
# CONTEXT
# -------
# Failure 2 root cause (per diagnosis): Claude Code 2.1.128 does NOT honor
# settings-tier or `--permission-mode plan` flags against the user's runtime
# permission-mode state machine when global skipAutoPermissionPrompt:true is
# set. The PreToolUse / ExitPlanMode hook rail is therefore decommissioned;
# the canonical PLAN_PRESENTED rail is the manual-emit form documented in
# templates/spawn-directive.md § 1a.
#
# This means the literal acceptance criterion in the slice body —
#   "PLAN_PRESENTED arrives at the bus via the hook (emit_source != manual_backup)"
# is NOT achievable on the current harness. The rewritten acceptance — encoded
# in spawned-settings.json + spawn-directive.md as of 2026-05-05 — is:
#   "PLAN_PRESENTED arrives at the bus via the manual-emit rail with
#    emit_source == 'worker_plan' (NOT 'manual_backup' which was the legacy
#    fallback when the hook silently failed)."
#
# This script documents the manual procedure operators can follow against a
# live tmux session to prove the rewritten acceptance.
#
# DRAFT — full execution gated on live session. Do not run as part of CI.
# To execute manually, set RUN_LIVE=1 and supply SLICE_SLUG / TMUX_TARGET.
#
# EXIT CODES
# ----------
#   0  PASS — manual-emit rail produced PLAN_PRESENTED with emit_source=worker_plan
#   1  FAIL — no PLAN_PRESENTED in inbox, OR emit_source=manual_backup, OR pane never halted at ❯
#   2  SKIP — RUN_LIVE not set; printed procedure only
#
# PROCEDURE (when RUN_LIVE=1)
# ---------------------------
#   1. Operator picks an idle slice slug in the host repo's ledger.
#   2. Operator spawns a sentinel pane via:
#        ~/.claude/skills/lord/scripts/lord-tmux.sh start-here "$SLICE_SLUG"
#      (this script does NOT spawn — operator-driven, this is a smoke
#       harness against an already-running live pane).
#   3. After 30 s, capture-pane checks:
#        a) prompt shows bare `❯` halt
#        b) capture text contains the cooperative-rail halt marker
#           "Halting. Awaiting orchestrator verdict via tmux send-keys."
#   4. Inbox check: tail of state/<round>.inbox.jsonl shows a PLAN_PRESENTED
#      event with payload.emit_source == "worker_plan".
#   5. PASS iff all four checks succeed.

set -uo pipefail

if [[ "${RUN_LIVE:-0}" != "1" ]]; then
  cat <<'EOF' >&2
[test-plan-mode-stickiness] DRAFT — RUN_LIVE!=1, printing procedure only.

This test is gated on a live tmux session because plan-mode stickiness
under Claude Code 2.1.128 cannot be verified in isolation — the harness's
runtime permission-mode state machine only exists once a claude REPL has
booted and rendered its first user-message turn.

To execute against a live pane:
  RUN_LIVE=1 \
  SLICE_SLUG=<slug> \
  TMUX_TARGET=<sess:win.pane> \
  INBOX=~/.claude/skills/lord/state/<round>.inbox.jsonl \
  ~/.claude/skills/lord/scripts/test-plan-mode-stickiness.sh

Expected when green:
  [test-plan-mode-stickiness] PASS: emit_source=worker_plan, halted at ❯
EOF
  exit 2
fi

: "${SLICE_SLUG:?SLICE_SLUG required when RUN_LIVE=1}"
: "${TMUX_TARGET:?TMUX_TARGET required when RUN_LIVE=1}"
: "${INBOX:?INBOX path required when RUN_LIVE=1}"

# Wait 30s then probe.
sleep 30

CAPTURE="$(tmux capture-pane -t "$TMUX_TARGET" -p -S -120 2>/dev/null || true)"

if ! grep -q '❯' <<<"$CAPTURE"; then
  echo "[test-plan-mode-stickiness] FAIL: pane $TMUX_TARGET never reached bare ❯ halt" >&2
  exit 1
fi

if ! grep -q 'Halting. Awaiting orchestrator verdict via tmux send-keys.' <<<"$CAPTURE"; then
  echo "[test-plan-mode-stickiness] FAIL: pane $TMUX_TARGET reached ❯ but cooperative-rail halt marker missing" >&2
  exit 1
fi

if ! [[ -f "$INBOX" ]]; then
  echo "[test-plan-mode-stickiness] FAIL: inbox $INBOX does not exist" >&2
  exit 1
fi

LAST_PLAN="$(grep '"event_type":"PLAN_PRESENTED"' "$INBOX" | grep "\"slug\":\"$SLICE_SLUG\"" | tail -n1)"

if [[ -z "$LAST_PLAN" ]]; then
  echo "[test-plan-mode-stickiness] FAIL: no PLAN_PRESENTED for $SLICE_SLUG in $INBOX" >&2
  exit 1
fi

if grep -q '"emit_source":"manual_backup"' <<<"$LAST_PLAN"; then
  echo "[test-plan-mode-stickiness] FAIL: emit_source=manual_backup (legacy fallback rail, not the canonical manual-emit)" >&2
  exit 1
fi

if ! grep -q '"emit_source":"worker_plan"' <<<"$LAST_PLAN"; then
  echo "[test-plan-mode-stickiness] FAIL: emit_source not 'worker_plan' — got: $LAST_PLAN" >&2
  exit 1
fi

echo "[test-plan-mode-stickiness] PASS: emit_source=worker_plan, halted at ❯"
exit 0
