#!/usr/bin/env bash
# /lord v2.7 — tmux orchestrator. Adds `start-here` (splits into an existing
# host window with pane titles) plus target-aware `poll-target`/`capture-target`
# so the manifest can record arbitrary `<sess>:<win>.<pane>` addresses instead of
# the legacy `<sess>:0.<idx>` assumption. Older subcommands kept verbatim.
set -uo pipefail

cmd="${1:?usage: lord-tmux.sh <cmd> ...}"; shift

# Pane-state classification was retired in ROUND7-005 alongside lord-tick.sh.
# Lifecycle observation now flows through slice_events (ADR-145) → lord-daemon →
# per-session inbox; tmux capture-pane regex is no longer a source of truth.

case "$cmd" in
  start)
    sess="${1:?need session name}"; shift
    [[ $# -ge 1 ]] || { echo "need at least one prompt file"; exit 2; }
    tmux has-session -t "$sess" 2>/dev/null && { echo "session $sess exists"; exit 1; }
    first="$1"; shift
    tmux new-session -d -s "$sess" -n claude
    tmux send-keys -t "$sess:0.0" "claude \"\$(cat $first)\"" Enter
    idx=1
    for pf in "$@"; do
      tmux split-window -t "$sess:0" -h
      tmux send-keys -t "$sess:0.$idx" "claude \"\$(cat $pf)\"" Enter
      idx=$((idx+1))
    done
    tmux select-layout -t "$sess:0" tiled
    tmux list-panes -t "$sess:0" -F '#{pane_index}: #{pane_id}'
    ;;
  start-here)
    # Spawn one claude plan-mode pane per slice slug, splitting INSIDE an
    # existing tmux window (typically the operator's attached window) instead
    # of creating a new session. Sets per-pane titles and emits manifest lines.
    #
    # Usage: lord-tmux.sh start-here <host-target> <slug1> [slug2...]
    #   <host-target>: <session>:<window>  (e.g. jonasjakstas:2)
    # Output:  PANE <slug> <full-target>           (one per slice, stdout)
    host="${1:?need host target like jonasjakstas:2}"; shift
    [[ $# -ge 1 ]] || { echo "need at least one slug"; exit 2; }
    tmux has-session -t "${host%%:*}" 2>/dev/null || { echo "no host session: ${host%%:*}"; exit 1; }
    tmux list-windows -t "$host" >/dev/null 2>&1 || { echo "no host window: $host"; exit 1; }
    REPO=/Users/jonasjakstas/Desktop/Serverio/Excelerator
    extract_next_prompt() {
      awk '/^## Next prompt$/{flag=1;next} /^## /{flag=0} flag' "$1"
    }
    # Enable pane titles on the host session (idempotent).
    tmux set-option -t "${host%%:*}" pane-border-status top >/dev/null 2>&1 || true
    tmux set-option -t "${host%%:*}" pane-border-format ' #[fg=brightyellow,bold]#{pane_title} ' >/dev/null 2>&1 || true
    # Per-pane settings file with the coerced-rail Stop hook (ROUND7-004).
    SETTINGS="$HOME/.claude/skills/lord/state/spawned-settings.json"
    [[ -f "$SETTINGS" ]] || { echo "missing $SETTINGS — author it before start-here" >&2; exit 1; }
    # Cooperative-rail directive prefix injected at the top of every Next-prompt
    # body. Pairs with the Stop-hook coerced rail to give /lord both signals.
    read -r -d '' DIRECTIVE <<'DIR' || true
[lord cooperative-rail directive — binding, do not paraphrase]
This pane is anchored to slice slug "$SLICE_SLUG" (exported in your shell environment) and is observed by the /lord daemon via the slice_events Postgres channel (ADR-145). Two emissions are mandatory:

1. After every git commit you land in this slice, immediately run:
     npx tsx scripts/slice-event.ts --slug "$SLICE_SLUG" --type COMMIT_LANDED \
       --payload-json "{\"commit_sha\":\"$(git rev-parse HEAD)\",\"commit_subject\":\"$(git log -1 --pretty=%s)\"}"
   Failure to emit COMMIT_LANDED leaves the orchestrator blind to your progress.

2. When you reach a plan boundary and ExitPlanMode emits, STOP and wait for operator input. The operator decides Approve / Refine / Reject through the /lord AskUserQuestion surface — do not auto-proceed past the gate, do not re-enter plan mode unprompted, do not interpret silence as approval.

The pane Stop hook (coerced rail) emits WORK_IDLE on every turn-end automatically; you do not need to emit WORK_IDLE manually.
[end directive]

DIR
    # Spawn one pane per slug by splitting inside the host window.
    for slug in "$@"; do
      body="$REPO/.cortex-slices/${slug}.md"
      [[ -f "$body" ]] || { echo "missing body: $body — skipping" >&2; continue; }
      prompt="$(extract_next_prompt "$body")"
      [[ -z "$prompt" ]] && { echo "$slug: no Next prompt section — skipping" >&2; continue; }
      title_line="$(awk '/^# /{sub(/^# +/,""); print; exit}' "$body")"
      tmpf=$(mktemp -t lord-here-${slug})
      # Cooperative rail: prepend directive paragraph so the spawned claude sees it
      # before its slice-specific Next-prompt body.
      { printf '%s\n' "$DIRECTIVE"; printf '%s\n' "$prompt"; } > "$tmpf"
      # Capture the new pane's full id by listing panes before/after split.
      before=$(tmux list-panes -t "$host" -F '#{pane_id}' | sort -u)
      tmux split-window -t "$host" -h -c "$REPO" >/dev/null
      after=$(tmux list-panes -t "$host" -F '#{pane_id}' | sort -u)
      new_id=$(comm -13 <(printf '%s\n' "$before") <(printf '%s\n' "$after") | head -1)
      [[ -z "$new_id" ]] && { echo "split failed for $slug" >&2; continue; }
      # Resolve the new pane's display target <sess>:<win>.<idx>.
      target=$(tmux list-panes -t "$host" -F '#{session_name}:#{window_index}.#{pane_index} #{pane_id}' \
        | awk -v id="$new_id" '$2==id{print $1; exit}')
      [[ -z "$target" ]] && { echo "could not resolve target for $new_id" >&2; continue; }
      tmux select-pane -t "$target" -T "${slug} · ${title_line:-untitled}"
      # Coerced rail: export SLICE_SLUG + REPO into the pane shell so the Stop hook
      # (configured in spawned-settings.json) can resolve them; then launch claude
      # with the per-pane settings file.
      tmux send-keys -t "$target" "export SLICE_SLUG=${slug} REPO=${REPO}" Enter
      tmux send-keys -t "$target" "claude --settings ${SETTINGS} --permission-mode plan \"\$(cat $tmpf)\"" Enter
      printf 'PANE %s %s\n' "$slug" "$target"
    done
    tmux select-layout -t "$host" tiled >/dev/null
    ;;
  capture-target)
    target="${1:?need full target}"
    tmux capture-pane -t "$target" -p -S -200
    ;;
  set-title)
    target="${1:?}"; title="${2:?}"
    tmux set-option -t "${target%%:*}" pane-border-status top >/dev/null 2>&1 || true
    tmux set-option -t "${target%%:*}" pane-border-format ' #[fg=brightyellow,bold]#{pane_title} ' >/dev/null 2>&1 || true
    tmux select-pane -t "$target" -T "$title"
    ;;
  start-slice)
    # Spawn one claude pane per slice slug. Each pane runs the slice's
    # "## Next prompt" section as the launch directive in plan mode.
    sess="${1:?need session name}"; shift
    [[ $# -ge 1 ]] || { echo "need at least one slug"; exit 2; }
    tmux has-session -t "$sess" 2>/dev/null && { echo "session $sess exists"; exit 1; }
    REPO=/Users/jonasjakstas/Desktop/Serverio/Excelerator
    extract_next_prompt() {
      # Print everything after "## Next prompt" until EOF or next "## " heading.
      awk '/^## Next prompt$/{flag=1;next} /^## /{flag=0} flag' "$1"
    }
    first_slug="$1"; shift
    first_body="$REPO/.cortex-slices/${first_slug}.md"
    [[ -f "$first_body" ]] || { echo "missing body: $first_body"; exit 2; }
    first_prompt="$(extract_next_prompt "$first_body")"
    [[ -z "$first_prompt" ]] && { echo "$first_slug: no '## Next prompt' section"; exit 2; }
    tmp1=$(mktemp -t lord-slice-${first_slug})
    printf '%s\n' "$first_prompt" > "$tmp1"
    tmux new-session -d -s "$sess" -n claude
    tmux send-keys -t "$sess:0.0" "claude --permission-mode plan \"\$(cat $tmp1)\"" Enter
    idx=1
    for slug in "$@"; do
      body="$REPO/.cortex-slices/${slug}.md"
      [[ -f "$body" ]] || { echo "missing body: $body — skipping"; continue; }
      prompt="$(extract_next_prompt "$body")"
      [[ -z "$prompt" ]] && { echo "$slug: no Next prompt section — skipping"; continue; }
      tmpf=$(mktemp -t lord-slice-${slug})
      printf '%s\n' "$prompt" > "$tmpf"
      tmux split-window -t "$sess:0" -h
      tmux send-keys -t "$sess:0.$idx" "claude --permission-mode plan \"\$(cat $tmpf)\"" Enter
      idx=$((idx+1))
    done
    tmux select-layout -t "$sess:0" tiled
    tmux list-panes -t "$sess:0" -F '#{pane_index}: #{pane_id}'
    ;;
  start-plan)
    sess="${1:?need session name}"; shift
    [[ $# -ge 1 ]] || { echo "need at least one prompt file"; exit 2; }
    tmux has-session -t "$sess" 2>/dev/null && { echo "session $sess exists"; exit 1; }
    first="$1"; shift
    tmux new-session -d -s "$sess" -n claude
    tmux send-keys -t "$sess:0.0" "claude --permission-mode plan \"\$(cat $first)\"" Enter
    idx=1
    for pf in "$@"; do
      tmux split-window -t "$sess:0" -h
      tmux send-keys -t "$sess:0.$idx" "claude --permission-mode plan \"\$(cat $pf)\"" Enter
      idx=$((idx+1))
    done
    tmux select-layout -t "$sess:0" tiled
    tmux list-panes -t "$sess:0" -F '#{pane_index}: #{pane_id}'
    ;;
  resume)
    sess="${1:?need session name}"; shift
    [[ $# -ge 1 ]] || { echo "need at least one session-id"; exit 2; }
    tmux has-session -t "$sess" 2>/dev/null && { echo "session $sess exists; kill first"; exit 1; }
    first="${1%%:*}"; shift
    tmux new-session -d -s "$sess" -n claude
    tmux send-keys -t "$sess:0.0" "claude --resume $first" Enter
    idx=1
    for spec in "$@"; do
      sid="${spec%%:*}"
      tmux split-window -t "$sess:0" -h
      tmux send-keys -t "$sess:0.$idx" "claude --resume $sid" Enter
      idx=$((idx+1))
    done
    tmux select-layout -t "$sess:0" tiled
    tmux list-panes -t "$sess:0" -F '#{pane_index}: #{pane_id}'
    ;;
  list)    tmux list-panes -t "${1:?}:0" -F '#{pane_index}: #{pane_id} (#{pane_width}x#{pane_height})' ;;
  capture) tmux capture-pane -t "${1:?}:0.${2:?}" -p -S -200 ;;
  send)
    # Atomic delivery via tmux load-buffer + paste-buffer (bracketed-paste).
    # v2.7+: first arg may be either a session name (legacy `send <sess> <idx> <msg>`,
    # which addresses `<sess>:0.<idx>`) OR a full tmux target like `host:win.pane`
    # — when the first arg contains `:` we treat it as a full target and skip <idx>.
    if [[ "$1" == *:* ]]; then
      target="$1"; shift
    else
      sess="${1:?}"; idx="${2:?}"; shift 2
      target="$sess:0.$idx"
    fi
    msg="$*"
    tag="$$-$(date +%s%N | tail -c 6)"
    tmpf="/tmp/lord-send-${tag}.msg"
    printf '%s' "$msg" > "$tmpf"
    tmux load-buffer -b "lord-${tag}" "$tmpf"
    tmux paste-buffer -t "$target" -b "lord-${tag}" -p -d
    tmux send-keys -t "$target" Enter
    rm -f "$tmpf"
    # Verify: re-capture pane after 600ms; if last 240 chars do not contain the
    # directive's last 24-char tail, resend once via send-keys (legacy path).
    sleep 0.6
    tail24="${msg: -24}"
    cap="$(tmux capture-pane -t "$target" -p -S -8 | tr -d '\r' | tail -c 240)"
    if [[ -n "$tail24" && "$cap" != *"$tail24"* ]]; then
      echo "send-verify: tail not found in pane capture; resending via send-keys" >&2
      tmux send-keys -t "$target" "$msg" Enter
    fi
    echo "sent $target (len ${#msg}, paste-buffer)"
    ;;
  answer)
    # Single-key answers (1/2/3/4) are race-immune; keep direct send-keys.
    tmux send-keys -t "${1:?}:0.${2:?}" "${3:?}" Enter
    echo "answered ${1}:0.${2}: ${3}"
    ;;
  exit)
    tmux send-keys -t "${1:?}:0.${2:?}" "/exit" Enter
    echo "sent /exit to ${1}:0.${2}"
    ;;
  attach)  tmux attach -t "${1:?}" ;;
  kill)    tmux kill-session -t "${1:?}" 2>/dev/null && echo "killed ${1}" ;;
  *)       echo "unknown cmd: $cmd"; exit 2 ;;
esac
