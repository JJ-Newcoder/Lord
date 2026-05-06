#!/usr/bin/env bash
# /lord v3.x — tmux orchestrator. Substrate-cleanup pruned (ROUND11-001):
# removed pre-v2.7 subcommands (start, start-plan, start-slice, resume, list,
# capture) and the legacy classify() helper. Lifecycle observation flows
# exclusively through slice_events (ADR-145) → lord-daemon → per-session inbox.
set -uo pipefail

usage() {
  cat <<'USAGE'
usage: lord-tmux.sh <cmd> ...

Commands:
  start-here [--window <host:win>] <slug1> [slug2...]
                                              spawn one claude plan-mode pane per slice. Default host:win is the
                                              caller's currently-attached window (resolved from $TMUX_PANE).
  poll-target <target>                        (reserved — pane state derives from slice_events; see ARCHITECTURE.md)
  capture-target <target>                     dump last 200 lines of a pane
  set-title <target> <title>                  set a pane title
  send <target|sess> [idx] <msg>              atomic paste-buffer delivery into a pane
  answer <sess> <idx> <key>                   single-keystroke answer (1/2/3/4)
  exit <sess> <idx>                           send /exit to a pane
  attach <sess>                               tmux attach to a session
  kill <sess>                                 tmux kill-session
USAGE
}

cmd="${1:-}"
if [[ -z "$cmd" ]]; then usage; exit 0; fi
shift

case "$cmd" in
  start-here)
    # Spawn one claude plan-mode pane per slice slug, splitting INSIDE an
    # existing tmux window (typically the operator's attached window) instead
    # of creating a new session. Sets per-pane titles and emits manifest lines.
    #
    # Usage: lord-tmux.sh start-here [--window <host:win>] <slug1> [slug2...]
    # Output:  PANE <slug> <full-target>           (one per slice, stdout)
    #
    # LORDFIX-003: <host:win> is resolved from the caller's $TMUX_PANE by
    # default. The manual-resolution path was a recurring footgun — orchestrator
    # panes spawned into stale windows the operator never saw. Override with
    # --window <host:win> only when the caller is not already attached to the
    # target window (e.g. a daemon driving panes from outside tmux).
    host=""
    _w_args=()
    while (( $# )); do
      case "$1" in
        --window)   host="${2:?--window needs <host:win>}"; shift 2 ;;
        --window=*) host="${1#--window=}"; shift ;;
        *)          _w_args+=("$1"); shift ;;
      esac
    done
    set -- "${_w_args[@]}"
    if [[ -z "$host" ]]; then
      [[ -n "${TMUX_PANE:-}" ]] || {
        echo "start-here: not inside tmux (\$TMUX_PANE unset) and --window not given" >&2; exit 2; }
      host="$(tmux display-message -t "$TMUX_PANE" -p '#S:#I')" || {
        echo "start-here: failed to resolve attached window from \$TMUX_PANE" >&2; exit 1; }
      echo "[lord-tmux start-here] auto-resolved window: $host (from \$TMUX_PANE)" >&2
    fi
    [[ $# -ge 1 ]] || { echo "need at least one slug"; exit 2; }
    tmux has-session -t "${host%%:*}" 2>/dev/null || { echo "no host session: ${host%%:*}"; exit 1; }
    tmux list-windows -t "$host" >/dev/null 2>&1 || { echo "no host window: $host"; exit 1; }
    # LORD-001: parameterized host repo. Precedence in lib/resolve-host-repo.sh:
    # --host-repo flag → LORD_HOST_REPO env → config.json[<sess>].host_repo →
    # cwd autodetect → hard error. NO Excelerator fallback.
    . "$(dirname "$0")/lib/resolve-host-repo.sh"
    REPO="$(resolve_host_repo --session "${host%%:*}" "$@")" || exit $?
    echo "[lord-tmux start-here] host repo: $REPO" >&2
    # substrate-8 fix: derive canonical DSN for this tenant from tenants.json
    # keyed by REPO, with dsn_overrides taking precedence. Hard-fail if no
    # match — there is no Excelerator fallback (LORD-001).
    TENANTS_JSON="$HOME/.claude/skills/slice-loop/state/tenants.json"
    LORD_CONFIG_JSON="$HOME/.claude/skills/lord/state/config.json"
    DSN=""
    if [[ -f "$LORD_CONFIG_JSON" ]]; then
      DSN="$(jq -r --arg p "$REPO" '.dsn_overrides[$p] // empty' "$LORD_CONFIG_JSON" 2>/dev/null)"
    fi
    if [[ -z "$DSN" && -f "$TENANTS_JSON" ]]; then
      DSN="$(jq -r --arg p "$REPO" '.tenants[] | select(.path == $p) | .db_dsn' "$TENANTS_JSON" 2>/dev/null)"
    fi
    if [[ -z "$DSN" || "$DSN" == "null" ]]; then
      echo "[lord-tmux start-here] no DSN for host_repo=$REPO in tenants.json or dsn_overrides — refusing to spawn" >&2
      exit 1
    fi
    echo "[lord-tmux start-here] dsn: ${DSN%%@*}@…" >&2
    # Strip --host-repo / --host-repo=... from "$@" so the slug loop below sees
    # only positional slug args.
    _filtered=()
    _i=1
    while (( _i <= $# )); do
      _arg="${!_i}"
      case "$_arg" in
        --host-repo)        _i=$((_i+2)); continue ;;
        --host-repo=*)      _i=$((_i+1)); continue ;;
      esac
      _filtered+=("$_arg")
      _i=$((_i+1))
    done
    set -- "${_filtered[@]}"
    [[ $# -ge 1 ]] || { echo "need at least one slug after flag-strip"; exit 2; }
    extract_next_prompt() {
      # LORDFIX-OBS-002 #2: relax exact-match to prefix-match so qualified
      # headings like "## Next prompt (orchestrator → next agent)" still
      # extract. Awk-portable: match "## Next prompt" followed by end-of-line
      # OR whitespace + arbitrary trailing content. Same for the skeleton variant.
      awk '/^## Next prompt([ \t].*)?$/{flag=1;next} /^## Next-prompt skeleton([ \t].*)?$/{flag=1;next} /^## /{flag=0} flag' "$1"
    }
    # Enable pane titles on the host session (idempotent).
    tmux set-option -t "${host%%:*}" pane-border-status top >/dev/null 2>&1 || true
    tmux set-option -t "${host%%:*}" pane-border-format ' #[fg=brightyellow,bold]#{pane_title} ' >/dev/null 2>&1 || true
    # Per-pane settings file with the coerced-rail Stop hook (ROUND7-004).
    SETTINGS="$HOME/.claude/skills/lord/state/spawned-settings.json"
    [[ -f "$SETTINGS" ]] || { echo "missing $SETTINGS — author it before start-here" >&2; exit 1; }
    # Cooperative-rail directive prefix injected at the top of every Next-prompt
    # body. Pairs with the Stop-hook coerced rail to give /lord both signals.
    # v3.x cleanup: template lives at templates/spawn-directive.md (single source
    # of truth); fall back to the inline heredoc only if the template is missing.
    DIRECTIVE_TEMPLATE="$(dirname "$0")/../templates/spawn-directive.md"
    if [[ -f "$DIRECTIVE_TEMPLATE" ]]; then
      DIRECTIVE="$(cat "$DIRECTIVE_TEMPLATE")"
      # Substitute mustache slots with resolved values.
      TENANT_DB_NAME="${DSN##*/}"; TENANT_DB_NAME="${TENANT_DB_NAME%%\?*}"
      DIRECTIVE="${DIRECTIVE//\{\{LORD_DSN\}\}/$DSN}"
      DIRECTIVE="${DIRECTIVE//\{\{HOST_REPO\}\}/$REPO}"
      DIRECTIVE="${DIRECTIVE//\{\{TENANT_DB_NAME\}\}/$TENANT_DB_NAME}"
    else
      echo "[lord-tmux start-here] template missing, using inline fallback: $DIRECTIVE_TEMPLATE" >&2
      read -r -d '' DIRECTIVE <<'DIR' || true
[lord cooperative-rail directive — binding, do not paraphrase]
This pane is anchored to slice slug "$SLICE_SLUG" (exported in your shell environment) and is observed by the /lord daemon via the slice_events Postgres channel (ADR-145). The full lifecycle every pane MUST traverse is:

  CREATED → PLAN_PRESENTED → STATUS_CHANGED→IN_PROGRESS → [FILE_LOCK_ACQUIRED/RELEASED]* → COMMIT_LANDED+ → CLOSED → STATUS_CHANGED→{DONE|PARTIAL|FAILED|BLOCKED}

Any deviation from this sequence is a lifecycle violation surfaced to the orchestrator as DRIFT_DETECTED (drift_kind=idle_too_long) by the Stop-hook violation rail.

1. PLAN GATE (binding). Your first non-trivial reply MUST end with the ExitPlanMode tool call carrying your full plan, then STOP. Prose-only plans bypass the PreToolUse hook and leave the orchestrator blind — they are a violation. Do NOT render any in-pane "1/2/3/4" Approve/Refine/Reject UX; the hook denies ExitPlanMode precisely so that surface never appears. The operator's verdict arrives as your next user message via tmux send-keys (never typed by you, never auto-inferred from silence).

2. CLAIM GATE. Do NOT run scripts/slice-claim.ts until the orchestrator has typed an approval keystroke into this pane (typically the literal word "approve" or a refinement directive that you re-plan against). Premature claim corrupts the ledger.

3. FILE-LOCK RAIL. Before you write to ANY path declared in this slice's "## Scope: In" list, emit FILE_LOCK_ACQUIRED for that path; after the final write to that path in your turn, emit FILE_LOCK_RELEASED:
     DATABASE_URL=__LORD_DSN__ \
       npx tsx scripts/slice-event.ts --slug "$SLICE_SLUG" --type FILE_LOCK_ACQUIRED \
       --payload-json "{\"pane_id\":\"${TMUX_PANE:-unknown}\",\"path\":\"<relpath>\"}"
   The DATABASE_URL prefix above is the canonical DSN for THIS tenant (resolved from ~/.claude/skills/slice-loop/state/tenants.json keyed by host_repo, with overrides from ~/.claude/skills/lord/state/config.json dsn_overrides). The pane's sourced .env should already export DATABASE_URL pointing at the same DSN — the inline prefix is belt-and-suspenders against shadowing.

4. COMMIT RAIL. After every git commit you land in this slice, immediately run:
     DATABASE_URL=__LORD_DSN__ \
       npx tsx scripts/slice-event.ts --slug "$SLICE_SLUG" --type COMMIT_LANDED \
       --payload-json "{\"commit_sha\":\"$(git rev-parse HEAD)\",\"commit_subject\":\"$(git log -1 --pretty=%s)\"}"
   The PostToolUse commit-observer hook also emits this; the manual call is belt-and-suspenders and is REQUIRED.

5. CLOSE GATE (mandatory last action). After your final commit, run scripts/slice-close.ts with the verdict picked by the close-judge (DONE | PARTIAL | FAILED | BLOCKED). Ending without slice-close triggers DRIFT_DETECTED(idle_too_long, evidence=idle_without_close).

The Stop hook auto-emits WORK_IDLE on every turn-end; do not emit WORK_IDLE manually. The Stop hook also auto-emits DRIFT_DETECTED if the slice is still TODO at idle (idle_without_claim) or IN_PROGRESS without CLOSED at idle (idle_without_close).
[end directive]

DIR
    fi
    # Round trunk = the branch the host repo is currently on. Slice branches
    # fork from here and (on DONE) fast-forward back here via slice-close.
    ROUND_TRUNK=$(git -C "$REPO" rev-parse --abbrev-ref HEAD 2>/dev/null || true)
    [[ -z "$ROUND_TRUNK" || "$ROUND_TRUNK" == "HEAD" ]] && {
      echo "cannot resolve round trunk in $REPO" >&2; exit 1; }
    # Spawn one pane per slug by splitting inside the host window.
    for slug in "$@"; do
      body="$REPO/.cortex-slices/${slug}.md"
      [[ -f "$body" ]] || { echo "missing body: $body — skipping" >&2; continue; }
      # LORDFIX-OBS-002 #1 (Trap-11 guard): refuse spawn when the slice body
      # is uncommitted on the trunk. A worktree branched at HEAD does NOT
      # see uncommitted parent-tree files; the spawned worker reports "body
      # missing" correctly and re-designs from scratch (cost: ~15 min refine
      # cycle + add/add merge conflicts at close). Fail loud here instead.
      if ! git -C "$REPO" ls-files --error-unmatch ".cortex-slices/${slug}.md" >/dev/null 2>&1; then
        echo "$slug: body untracked on $ROUND_TRUNK — commit before start-here (Trap-11)" >&2
        echo "  fix: cd $REPO && git add .cortex-slices/${slug}.md && git commit -m 'docs(${slug}): author slice body'" >&2
        continue
      fi
      if ! git -C "$REPO" diff --quiet HEAD -- ".cortex-slices/${slug}.md" 2>/dev/null; then
        echo "$slug: body has uncommitted changes on $ROUND_TRUNK — commit before start-here (Trap-11)" >&2
        echo "  fix: cd $REPO && git add .cortex-slices/${slug}.md && git commit -m 'docs(${slug}): refresh slice body'" >&2
        continue
      fi
      prompt="$(extract_next_prompt "$body")"
      if [[ -z "$prompt" ]]; then
        echo "$slug: no '## Next prompt' section in body — skipping (LORDFIX-OBS-002 #2)" >&2
        echo "  fix: add a '## Next prompt' heading to .cortex-slices/${slug}.md whose body is the architect's launch directive" >&2
        continue
      fi
      title_line="$(awk '/^# /{sub(/^# +/,""); print; exit}' "$body")"
      # ROUND15-001: per-slice git worktree. Spawned panes operate on
      # slice/<slug> branch in .claude/worktrees/<slug>/, isolating staging
      # state from sibling panes (regression target: round14 dbe8b36).
      WT_DIR="$REPO/.claude/worktrees/${slug}"
      WT_BRANCH="slice/${slug}"
      if [[ ! -d "$WT_DIR" ]]; then
        if git -C "$REPO" show-ref --verify --quiet "refs/heads/${WT_BRANCH}"; then
          git -C "$REPO" worktree add "$WT_DIR" "$WT_BRANCH" >/dev/null 2>&1 || {
            echo "$slug: worktree add (existing branch) failed — skipping" >&2; continue; }
        else
          git -C "$REPO" worktree add -b "$WT_BRANCH" "$WT_DIR" "$ROUND_TRUNK" >/dev/null 2>&1 || {
            echo "$slug: worktree add failed — skipping" >&2; continue; }
        fi
      fi
      # Overlay shared, gitignored runtime state so the worktree is functional
      # without copying node_modules or duplicating .env.
      [[ -d "$REPO/node_modules" && ! -e "$WT_DIR/node_modules" ]] && \
        ln -sfn "$REPO/node_modules" "$WT_DIR/node_modules"
      [[ -f "$REPO/.env" && ! -e "$WT_DIR/.env" ]] && \
        ln -sfn "$REPO/.env" "$WT_DIR/.env"
      tmpf=$(mktemp -t lord-here-${slug})
      # Cooperative rail: prepend directive paragraph so the spawned claude sees it
      # before its slice-specific Next-prompt body. Substitute __LORD_DSN__ with
      # the tenant-resolved DSN (substrate-8 fix).
      DIRECTIVE_RENDERED="${DIRECTIVE//__LORD_DSN__/$DSN}"
      { printf '%s\n' "$DIRECTIVE_RENDERED"; printf '%s\n' "$prompt"; } > "$tmpf"
      # Capture the new pane's full id by listing panes before/after split.
      before=$(tmux list-panes -t "$host" -F '#{pane_id}' | sort -u)
      tmux split-window -t "$host" -h -c "$WT_DIR" >/dev/null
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
      # with the per-pane settings file. REPO points at the worktree;
      # LORD_HOST_REPO retains the host checkout so slice-close can ff-merge back.
      tmux send-keys -t "$target" "export SLICE_SLUG=${slug} REPO=${WT_DIR} LORD_HOST_REPO=${REPO} LORD_ROUND_TRUNK=${ROUND_TRUNK}" Enter
      # Source the worktree .env so DATABASE_URL etc. land in the pane shell
      # before claude launches; otherwise slice-event/claim/close fail silently
      # and env.receipt.json captures an empty $DATABASE_URL hash.
      tmux send-keys -t "$target" "[ -f .env ] && set -a && source .env 2>/dev/null && set +a; true" Enter
      tmux send-keys -t "$target" "claude --settings ${SETTINGS} \"\$(cat $tmpf)\"" Enter
      printf 'PANE %s %s %s\n' "$slug" "$target" "$WT_DIR"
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
  send)
    # Atomic delivery via tmux load-buffer + paste-buffer (bracketed-paste).
    # First arg may be either a session name (legacy `send <sess> <idx> <msg>`,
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
    # Bracketed paste only — DO NOT send Enter yet. Enter races with the
    # bracketed-paste end marker (ESC[201~) propagating through the TUI's
    # input handler; if Enter lands first the TUI submits an empty / partial
    # message. Verified failure mode on AG-005 (round14, 2026-05-03).
    tmux paste-buffer -t "$target" -b "lord-${tag}" -p -d
    rm -f "$tmpf"
    # Poll-verify the message tail is visible in the pane capture before
    # submitting Enter. Capture includes the bottom input field, so a tail
    # match means the paste landed in the input. Strip ANSI + zero-width +
    # whitespace before comparing to dodge wrap markers and prompt glyphs.
    tail_n="${#msg}"
    (( tail_n > 64 )) && tail_n=64
    tail_n_arg="${msg: -$tail_n}"
    # Normalise tail for fuzzy comparison: collapse whitespace, drop ANSI.
    norm_tail="$(printf '%s' "$tail_n_arg" | tr -s '[:space:]' ' ')"
    poll_for_tail() {
      local deadline=$((SECONDS + ${1:-12}))
      while (( SECONDS < deadline )); do
        local cap
        cap="$(tmux capture-pane -t "$target" -p -S -12 \
                | sed $'s/\x1b\\[[0-9;]*[A-Za-z]//g' \
                | tr -d '\r' | tr -s '[:space:]' ' ' | tail -c 1200)"
        if [[ "$cap" == *"$norm_tail"* ]]; then return 0; fi
        sleep 0.15
      done
      return 1
    }
    landed=0
    if poll_for_tail 12; then landed=1; fi
    if (( landed == 0 )); then
      # Substrate-2 retry: re-load + re-paste once. TUI input handlers occasionally
      # drop the first paste during heavy render; the second usually lands.
      tmux load-buffer -b "lord-${tag}r" "/tmp/lord-send-${tag}.msg" 2>/dev/null \
        || { printf '%s' "$msg" > "/tmp/lord-send-${tag}.msg"; tmux load-buffer -b "lord-${tag}r" "/tmp/lord-send-${tag}.msg"; }
      tmux paste-buffer -t "$target" -b "lord-${tag}r" -p -d
      if poll_for_tail 8; then landed=1; echo "[lord-tmux send] retry succeeded for $target" >&2; fi
    fi
    rm -f "/tmp/lord-send-${tag}.msg" 2>/dev/null || true
    if (( landed == 1 )); then
      # Brief settle so the TUI finishes its input-render frame, then submit.
      sleep 0.1
      tmux send-keys -t "$target" Enter
      echo "sent $target (len ${#msg}, paste-buffer, verified-then-enter)"
    else
      # Both paste attempts failed to render. Last-resort: literal send-keys
      # then Enter. UTF-8 caveat from prior comment still applies — this
      # warns the operator instead of exiting 3 silently.
      echo "[lord-tmux send] WARN $target: paste-verification failed twice (20s); falling back to send-keys" >&2
      tmux send-keys -t "$target" -l "$msg"
      sleep 0.2
      tmux send-keys -t "$target" Enter
      echo "sent $target (len ${#msg}, send-keys fallback — verify multibyte rendering)"
    fi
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
  -h|--help|help) usage ;;
  *)       echo "unknown cmd: $cmd" >&2; usage >&2; exit 2 ;;
esac
