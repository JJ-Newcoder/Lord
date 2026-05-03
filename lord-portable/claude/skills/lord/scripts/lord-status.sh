#!/usr/bin/env bash
# lord-status — single-screen observability for the /lord substrate.
#
# Surfaces: daemon health, recent slice_events, active file-locks, inbox
# depth per session, and slice-ledger status counts. Meant to be the
# first thing the operator runs when wondering "what is /lord doing?"
#
# Authority: ADR-145 event vocabulary; ADR-143 slice-loop ledger.
set -uo pipefail

DATABASE_URL="${DATABASE_URL:-postgresql://excelerator:excelerator_dev@127.0.0.1:15432/excelerator}"
STATE="$HOME/.claude/skills/lord/state"

dim() { printf '\033[2m%s\033[0m' "$*"; }
bold() { printf '\033[1m%s\033[0m' "$*"; }
green() { printf '\033[32m%s\033[0m' "$*"; }
red() { printf '\033[31m%s\033[0m' "$*"; }
yellow() { printf '\033[33m%s\033[0m' "$*"; }

hr() { printf -- '─%.0s' {1..72}; printf '\n'; }

q() { psql "$DATABASE_URL" -tA -c "$1" 2>/dev/null; }

bold "/lord status — $(date '+%Y-%m-%d %H:%M:%S')"; printf '\n'; hr

# 1. Daemon health
printf '\n%s\n' "$(bold 'daemon')"
daemon_line=$(launchctl list 2>/dev/null | grep com.lord.daemon || true)
if [[ -n "$daemon_line" ]]; then
  pid=$(awk '{print $1}' <<<"$daemon_line")
  rc=$(awk '{print $2}' <<<"$daemon_line")
  if [[ "$pid" == "-" ]]; then
    printf '  %s last-exit=%s\n' "$(red NOT-RUNNING)" "$rc"
  else
    printf '  %s pid=%s last-exit=%s\n' "$(green RUNNING)" "$pid" "$rc"
  fi
else
  printf '  %s\n' "$(red NOT-INSTALLED)"
fi
log="$HOME/Library/Logs/lord-daemon.log"
err="$HOME/Library/Logs/lord-daemon.err.log"
[[ -f "$log" ]] && printf '  %s %s\n' "$(dim 'log:')" "$(tail -1 "$log" | head -c 100)"
if [[ -s "$err" ]]; then
  recent_err=$(tail -3 "$err" | grep -E 'fatal|Error' | tail -1 | head -c 100 || true)
  [[ -n "$recent_err" ]] && printf '  %s %s\n' "$(yellow 'err:')" "$recent_err"
fi

# 2. slice_events last 10
printf '\n%s\n' "$(bold 'slice_events — last 10')"
q "SELECT to_char(e.created_at,'HH24:MI:SS') || '  ' ||
          rpad(event_type,16) || '  ' ||
          rpad(coalesce(s.slug,'-'),48) || '  ' ||
          coalesce(to_status,'')
   FROM slice_events e LEFT JOIN slices s ON s.id = e.slice_id
   ORDER BY e.created_at DESC LIMIT 10" \
  | while IFS= read -r row; do
      [[ -z "$row" ]] && continue
      row="${row%"${row##*[![:space:]]}"}"
      if [[ "$row" == *COMMIT_LANDED* ]]; then
        printf '  %s %s\n' "$(green '✓')" "$row"
      else
        printf '    %s\n' "$row"
      fi
    done

# 3. active file-locks
printf '\n%s\n' "$(bold 'slice_file_locks — active')"
locks=$(q "SELECT count(*) FROM slice_file_locks WHERE expires_at > now()")
if [[ "$locks" == "0" ]]; then
  printf '  %s\n' "$(dim '(none — no contention)')"
else
  q "SELECT rpad(substr(file_path,1,46),48) || '  ' ||
            rpad(slice_slug,40) || '  ' ||
            'expires ' || to_char(expires_at,'HH24:MI:SS')
     FROM slice_file_locks WHERE expires_at > now() ORDER BY acquired_at DESC LIMIT 8" \
    | while IFS= read -r row; do [[ -z "$row" ]] && continue; printf '  %s\n' "$row"; done
fi

# 4. inboxes
printf '\n%s\n' "$(bold 'session inboxes')"
shopt -s nullglob
inboxes=("$STATE"/*.inbox.jsonl)
if [[ ${#inboxes[@]} -eq 0 ]]; then
  printf '  %s\n' "$(dim '(no inbox files)')"
else
  for f in "${inboxes[@]}"; do
    sess=$(basename "$f" .inbox.jsonl)
    n=$(wc -l <"$f" | tr -d ' ')
    last=$(tail -1 "$f" 2>/dev/null | head -c 60)
    printf '  %-12s  %s events    %s%s\n' "$sess" "$n" "$(dim 'last: ')" "$last"
  done
fi

# 5. ledger summary
printf '\n%s\n' "$(bold 'slice ledger — status counts')"
q "SELECT rpad(status,12) || '  ' || count(*) FROM slices GROUP BY status ORDER BY count(*) DESC" \
  | while IFS= read -r row; do [[ -z "$row" ]] && continue; printf '  %s\n' "$row"; done

# 5b. /lord attribution — which commits came from which orchestrator-spawned slice
printf '\n%s\n' "$(bold '/lord attribution — commits per round')"
q "WITH lord_commits AS (
     SELECT DISTINCT ON (e.payload->>'commit_sha')
            substring(s.slug from '^(ROUND[0-9]+)') AS round,
            s.slug,
            e.payload->>'commit_sha' AS sha,
            substr(coalesce(e.payload->>'commit_subject',''),1,52) AS subject,
            e.created_at
       FROM slice_events e
       JOIN slices s ON s.id = e.slice_id
      WHERE e.event_type = 'COMMIT_LANDED'
        AND e.payload ? 'commit_sha'
      ORDER BY e.payload->>'commit_sha', e.created_at)
   SELECT rpad(coalesce(round,'(none)'),8) || '  ' ||
          rpad(substring(coalesce(sha,'-') from 1 for 7),8) || '  ' ||
          rpad(slug,40) || '  ' || subject
     FROM lord_commits
   ORDER BY created_at DESC LIMIT 12" \
  | while IFS= read -r row; do [[ -z "$row" ]] && continue; printf '  %s\n' "$row"; done

# 5c. attribution rollup
printf '\n%s\n' "$(bold '/lord attribution — round rollup')"
q "SELECT rpad(round,8) || '  ' ||
          rpad(commits::text,3) || ' commits   ' ||
          rpad(slices::text,3) || ' slices    ' ||
          events::text || ' events'
     FROM (
       SELECT substring(s.slug from '^(ROUND[0-9]+)') AS round,
              count(DISTINCT e.payload->>'commit_sha') FILTER (WHERE e.event_type='COMMIT_LANDED') AS commits,
              count(DISTINCT s.slug)                                                                AS slices,
              count(*)                                                                              AS events
         FROM slices s LEFT JOIN slice_events e ON e.slice_id = s.id
        WHERE s.slug LIKE 'ROUND%'
        GROUP BY round
     ) r
   ORDER BY round DESC" \
  | while IFS= read -r row; do [[ -z "$row" ]] && continue; printf '  %s\n' "$row"; done

# 6. tmux panes
printf '\n%s\n' "$(bold 'tmux work panes')"
tmux list-panes -a -F '#{session_name}:#{window_index}.#{pane_index}  #{pane_title}' 2>/dev/null \
  | grep -E '^[a-z]+:[0-9]+\.[0-9]+' | head -20 \
  | while IFS= read -r row; do printf '  %s\n' "$row"; done

hr
