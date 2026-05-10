#!/usr/bin/env bash
# lord-handoff — end-of-round audit record per spawned session.
#
# Each /lord-spawned tmux pane is an "agent branch" anchored to a slice.
# This script reconstructs the full lifecycle of every pane in a round
# from the slice_events ledger + the manifest, and writes a markdown
# handoff document with a completed-checkbox per session.
#
# Usage:   lord-handoff.sh <round>      # e.g. round8
#          lord-handoff.sh round8 --dry # print to stdout, no file write
#
# Output: ~/.claude/skills/lord/handoffs/<round>-<UTC-iso>.md
#
# Authority: ADR-145 event vocabulary; ADR-143 slice-loop ledger.
set -uo pipefail

ROUND="${1:?usage: lord-handoff.sh <round> [--dry] [--json]}"
DRY=false; JSON=false
for arg in "${@:2}"; do
  [[ "$arg" == "--dry"  ]] && DRY=true
  [[ "$arg" == "--json" ]] && JSON=true
done

STATE="$HOME/.claude/skills/lord/state"
HANDOFFS="$HOME/.claude/skills/lord/handoffs"
HANDOFF_LOG="$STATE/handoff.log"
mkdir -p "$HANDOFFS"

MANIFEST="$STATE/${ROUND}.json"
[[ -f "$MANIFEST" ]] || { echo "ERR: no manifest at $MANIFEST" >&2; exit 1; }

# LORD-001: resolve host repo from manifest.host_repo (new field). Manifests
# authored before LORD-001 lack it — fall back to legacy Excelerator with a
# one-time deprecation note logged to $HANDOFF_LOG (not console).
. "$(dirname "$0")/lib/resolve-host-repo.sh"
HOST_REPO_FROM_MANIFEST=$(jq -r '.host_repo // empty' "$MANIFEST" 2>/dev/null || true)
if [[ -n "$HOST_REPO_FROM_MANIFEST" ]]; then
  REPO="$HOST_REPO_FROM_MANIFEST"
  # ARTCO-V4-PROMOTE P0 #1: handoff queries slice_events (the ledger),
  # so prefer resolve_ledger_dsn (path-independent). Fall back to per-host
  # lookup for environments that haven't configured .ledger_dsn yet.
  DATABASE_URL="${DATABASE_URL:-$(resolve_ledger_dsn 2>/dev/null || resolve_host_dsn "$REPO")}"
else
  REPO="$HOME/Desktop/Serverio/Excelerator"
  DATABASE_URL="${DATABASE_URL:-$(resolve_host_dsn "$REPO" --legacy-excelerator)}"
  printf '%s manifest=%s lacks host_repo; legacy Excelerator fallback applied\n' \
    "$(date -u +'%Y-%m-%dT%H:%M:%SZ')" "$MANIFEST" >> "$HANDOFF_LOG"
fi
export DATABASE_URL

q() { psql "$DATABASE_URL" -tA -F '|' -c "$1" 2>/dev/null; }

UPPER_ROUND=$(echo "$ROUND" | tr 'a-z' 'A-Z')
SLUG_PREFIX="${UPPER_ROUND}-"
TS=$(date -u +'%Y-%m-%dT%H:%M:%SZ')
OUT="$HANDOFFS/${ROUND}-${TS}.md"

# Collect every slug claimed by this round — pane slugs + queued slugs + DB rows
# whose slug starts with ROUND<N>-. Manifest is authoritative for pane order.
PANE_SLUGS=$(jq -r '.panes[]?.slice_slug' "$MANIFEST" 2>/dev/null)
QUEUED_SLUGS=$(jq -r '.queued_slices[]?.slug // empty' "$MANIFEST" 2>/dev/null)
DB_SLUGS=$(q "SELECT slug FROM slices WHERE slug LIKE '${SLUG_PREFIX}%' ORDER BY slug")

# De-dup, preserve manifest order first then DB-only stragglers
ALL_SLUGS=$(printf '%s\n' $PANE_SLUGS $QUEUED_SLUGS $DB_SLUGS | awk '!seen[$0]++' | grep -v '^$')

POLICY=$(jq -r '.policy // ""' "$MANIFEST")
HOST_SESSION=$(jq -r '.host_session // "(none)"' "$MANIFEST")

# Helpers — per-slug derivations from slice_events
events_count() { q "SELECT count(*) FROM slice_events e JOIN slices s ON s.id = e.slice_id WHERE s.slug = '$1'"; }
commits_for()  { q "SELECT DISTINCT e.payload->>'commit_sha' FROM slice_events e JOIN slices s ON s.id = e.slice_id WHERE s.slug = '$1' AND e.event_type='COMMIT_LANDED' AND e.payload ? 'commit_sha'"; }
commit_subject() { git -C "$REPO" log -1 --pretty=%s "$1" 2>/dev/null | head -c 60; }
denies_for()   { q "SELECT count(*) FROM slice_events e JOIN slices s ON s.id = e.slice_id WHERE s.slug = '$1' AND e.event_type='FILE_LOCK_DENIED'"; }
acquires_for() { q "SELECT count(*) FROM slice_events e JOIN slices s ON s.id = e.slice_id WHERE s.slug = '$1' AND e.event_type='FILE_LOCK_ACQUIRED'"; }
status_of()    { q "SELECT status FROM slices WHERE slug = '$1'"; }
started_at()   { q "SELECT to_char(min(e.created_at) AT TIME ZONE 'UTC','HH24:MI:SS') FROM slice_events e JOIN slices s ON s.id = e.slice_id WHERE s.slug = '$1' AND e.event_type IN ('CREATED','WORK_STARTED','STATUS_CHANGED')"; }
ended_at()     { q "SELECT to_char(max(e.created_at) AT TIME ZONE 'UTC','HH24:MI:SS') FROM slice_events e JOIN slices s ON s.id = e.slice_id WHERE s.slug = '$1'"; }

# Completion semantics — three-state checkbox:
#   [x] DONE    — slice.status = DONE OR (PARTIAL with ≥1 COMMIT_LANDED)
#   [-] PARTIAL — slice.status = PARTIAL with no commits, or BLOCKED/FAILED
#   [ ] OPEN    — slice.status in (TODO, IN_PROGRESS), or no row yet
checkbox_for() {
  local slug="$1" st cs
  st=$(status_of "$slug"); cs=$(commits_for "$slug" | grep -v '^$' | wc -l | tr -d ' ')
  case "$st" in
    DONE)                                printf '[x]' ;;
    PARTIAL) [[ "$cs" -gt 0 ]] && printf '[x]' || printf '[-]' ;;
    BLOCKED|FAILED|SKIPPED)              printf '[-]' ;;
    TODO|IN_PROGRESS|"")                 printf '[ ]' ;;
    *)                                   printf '[?]' ;;
  esac
}

if $JSON; then
  slices_json='[]'
  for slug in $ALL_SLUGS; do
    st=$(status_of "$slug")
    case "$(checkbox_for "$slug")" in '[x]') cs=done;; '[-]') cs=partial;; '[ ]') cs=open;; *) cs=unknown;; esac
    ev=$(events_count "$slug"); aq=$(acquires_for "$slug"); dn=$(denies_for "$slug")
    sa=$(started_at "$slug"); ea=$(ended_at "$slug")
    commits_arr='[]'
    for sha in $(commits_for "$slug" | grep -v '^$'); do
      sub=$(commit_subject "$sha")
      commits_arr=$(jq --arg s "$sha" --arg sub "$sub" '.+[{sha:$s,subject:$sub}]' <<<"$commits_arr")
    done
    slices_json=$(jq --arg slug "$slug" --arg status "${st:-}" --arg cs "$cs" \
      --argjson ev "${ev:-0}" --argjson aq "${aq:-0}" --argjson dn "${dn:-0}" \
      --arg sa "${sa:-}" --arg ea "${ea:-}" --argjson commits "$commits_arr" \
      '.+[{slug:$slug,status:$status,completion_state:$cs,events_count:$ev,commits:$commits,locks_acquired:$aq,locks_denied:$dn,started:$sa,ended:$ea}]' <<<"$slices_json")
  done
  t=$(jq 'length' <<<"$slices_json")
  d=$(jq '[.[]|select(.completion_state=="done")]|length' <<<"$slices_json")
  p=$(jq '[.[]|select(.completion_state=="partial")]|length' <<<"$slices_json")
  o=$(jq '[.[]|select(.completion_state=="open")]|length' <<<"$slices_json")
  pct=0; [[ "$t" -gt 0 ]] && pct=$(( d * 100 / t ))
  jq -n --arg round "$UPPER_ROUND" --arg host "$HOST_SESSION" --arg policy "$POLICY" \
    --arg ts "$TS" --argjson slices "$slices_json" \
    --argjson t "$t" --argjson d "$d" --argjson p "$p" --argjson o "$o" --argjson pct "$pct" \
    '{round:$round,host_session:$host,policy:$policy,generated_at:$ts,slices:$slices,aggregate:{total:$t,done:$d,partial:$p,open:$o,completion_pct:$pct}}'
  exit 0
fi

{
  echo "# /lord handoff — ${UPPER_ROUND}"
  echo
  echo "- generated: \`${TS}\`"
  echo "- host tmux session: \`${HOST_SESSION}\`"
  echo "- manifest: \`${MANIFEST}\`"
  echo "- inbox: \`${STATE}/${ROUND}.inbox.jsonl\`"
  if [[ -n "$POLICY" ]]; then echo; echo "**Policy.** ${POLICY}"; fi
  echo
  echo "## Spawned sessions (agent branches)"
  echo
  echo "| ✓ | slug | status | events | commits | locks acq/deny | start | end |"
  echo "|---|---|---|---:|---:|---:|---|---|"
  for slug in $ALL_SLUGS; do
    cb=$(checkbox_for "$slug")
    st=$(status_of "$slug"); st="${st:-(no row)}"
    ev=$(events_count "$slug"); ev="${ev:-0}"
    cs_count=$(commits_for "$slug" | grep -v '^$' | wc -l | tr -d ' ')
    aq=$(acquires_for "$slug"); aq="${aq:-0}"
    dn=$(denies_for "$slug"); dn="${dn:-0}"
    sa=$(started_at "$slug"); sa="${sa:-—}"
    ea=$(ended_at "$slug"); ea="${ea:-—}"
    echo "| ${cb} | \`${slug}\` | ${st} | ${ev} | ${cs_count} | ${aq}/${dn} | ${sa} | ${ea} |"
  done
  echo
  echo "## Commits landed by this round"
  echo
  echo "_From COMMIT_LANDED slice_events (post-round7-004):_"
  echo
  any=false
  declare -A SEEN_SHA
  for slug in $ALL_SLUGS; do
    for sha in $(commits_for "$slug" | grep -v '^$'); do
      [[ -z "$sha" || "${#sha}" -lt 7 ]] && continue
      SEEN_SHA["${sha:0:7}"]=1
      sub=$(commit_subject "$sha")
      [[ -z "$sub" ]] && sub='(commit not in working tree)'
      printf -- '- `%s` · %s · %s\n' "${sha:0:7}" "$slug" "$sub"
      any=true
    done
  done
  $any || echo "_(no COMMIT_LANDED events recorded)_"
  echo
  echo "_Git-log fallback (subject mentions \`${UPPER_ROUND}-\`):_"
  echo
  any2=false
  while IFS=$'\t' read -r sha sub; do
    [[ -z "$sha" ]] && continue
    short="${sha:0:7}"
    [[ -n "${SEEN_SHA[$short]:-}" ]] && continue
    matched_slug=$(echo "$sub" | grep -oE "${UPPER_ROUND}-[a-zA-Z0-9-]+" | head -1)
    matched_slug="${matched_slug:-(round-tagged)}"
    printf -- '- `%s` · %s · %s\n' "$short" "$matched_slug" "${sub:0:60}"
    any2=true
  done < <(git -C "$REPO" log --pretty=$'%H\t%s' --grep="${UPPER_ROUND}-" 2>/dev/null)
  $any2 || echo "_(no git-log fallback matches)_"
  echo
  echo "## Aggregate"
  total=$(echo "$ALL_SLUGS" | wc -l | tr -d ' ')
  done_=0; partial=0; open_=0
  for slug in $ALL_SLUGS; do
    case $(checkbox_for "$slug") in
      '[x]') done_=$((done_+1)) ;;
      '[-]') partial=$((partial+1)) ;;
      '[ ]') open_=$((open_+1)) ;;
    esac
  done
  echo
  echo "- total slices in round: **${total}**"
  echo "- DONE (committed work): **${done_}**"
  echo "- PARTIAL / blocked: **${partial}**"
  echo "- OPEN: **${open_}**"
  comp_pct=0; [[ "$total" -gt 0 ]] && comp_pct=$(( (done_ * 100) / total ))
  echo "- completion: **${comp_pct}%**"
  echo
  echo "---"
  echo "_End of /lord handoff for ${UPPER_ROUND}._"
} > "$OUT"

if $DRY; then
  cat "$OUT"
  rm -f "$OUT"
else
  echo "wrote: $OUT"
  echo
  cat "$OUT"
fi
