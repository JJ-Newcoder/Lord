#!/usr/bin/env bash
# resolve-host-repo — host-repo resolver for /lord substrate (LORD-001).
#
# Removes the hardcoded Excelerator path. Source from any /lord script:
#
#   . "$(dirname "$0")/lib/resolve-host-repo.sh"
#   REPO="$(resolve_host_repo --session "$session" "$@")" || exit $?
#   DSN="$(resolve_host_dsn "$REPO")" || exit $?
#
# Precedence (top wins):
#   1. --host-repo <path>      explicit CLI flag
#   2. LORD_HOST_REPO          env var
#   3. config.json[<session>]  ~/.claude/skills/lord/state/config.json sessions.<sess>.host_repo
#   4. cwd autodetect          $PWD has .cortex-slices/ AND
#                              (package.json scripts include "slice:plan" OR scripts/slice-plan.ts exists)
#   5. hard error              exit 7 with the four checked sources listed
#
# resolve_host_dsn <repo> reads ~/.claude/skills/slice-loop/state/tenants.json
# and returns the matching tenant's db_dsn. Fallback: $LORD_HOST_DSN env, then
# the host-reachable Excelerator DSN if --legacy-excelerator is passed (used by
# back-compat handoff path). Otherwise hard error.

# Guard against double-source.
[[ -n "${_LORD_RESOLVE_HOST_REPO_LOADED:-}" ]] && return 0
_LORD_RESOLVE_HOST_REPO_LOADED=1

_LORD_STATE_DIR="${HOME}/.claude/skills/lord/state"
_LORD_CONFIG_FILE="${_LORD_STATE_DIR}/config.json"
_LORD_TENANTS_FILE="${HOME}/.claude/skills/slice-loop/state/tenants.json"

# Internal: emit one stderr line tagged with the calling script.
_lord_log() {
  printf '[resolve-host-repo] %s\n' "$*" >&2
}

# resolve_host_repo [--session <name>] [--host-repo <path>] [<remaining args ignored>]
#
# Echoes the resolved absolute repo path. Returns 7 on hard error.
resolve_host_repo() {
  local session="" host_repo_flag=""
  # Two-pass arg scan: pull --session and --host-repo out without disturbing
  # the caller's other flags. Unknown flags are tolerated.
  local -a args=("$@")
  local i=0 n=${#args[@]}
  while (( i < n )); do
    case "${args[$i]}" in
      --session)
        session="${args[$((i+1))]:-}"; i=$((i+2)); continue ;;
      --session=*)
        session="${args[$i]#--session=}"; i=$((i+1)); continue ;;
      --host-repo)
        host_repo_flag="${args[$((i+1))]:-}"; i=$((i+2)); continue ;;
      --host-repo=*)
        host_repo_flag="${args[$i]#--host-repo=}"; i=$((i+1)); continue ;;
    esac
    i=$((i+1))
  done

  # 1. CLI flag.
  if [[ -n "$host_repo_flag" ]]; then
    [[ -d "$host_repo_flag" ]] || { _lord_log "--host-repo not a directory: $host_repo_flag"; return 7; }
    printf '%s\n' "$host_repo_flag"
    return 0
  fi

  # 2. Env var.
  if [[ -n "${LORD_HOST_REPO:-}" ]]; then
    [[ -d "$LORD_HOST_REPO" ]] || { _lord_log "LORD_HOST_REPO not a directory: $LORD_HOST_REPO"; return 7; }
    printf '%s\n' "$LORD_HOST_REPO"
    return 0
  fi

  # 3. config.json[<session>].host_repo.
  if [[ -n "$session" && -f "$_LORD_CONFIG_FILE" ]]; then
    local cfg
    cfg=$(jq -r --arg s "$session" '(.sessions // {})[$s].host_repo // empty' "$_LORD_CONFIG_FILE" 2>/dev/null || true)
    if [[ -n "$cfg" && -d "$cfg" ]]; then
      printf '%s\n' "$cfg"
      return 0
    fi
  fi

  # 4. cwd autodetect.
  if [[ -d "$PWD/.cortex-slices" ]]; then
    if [[ -f "$PWD/package.json" ]] \
        && { grep -q '"slice:plan"' "$PWD/package.json" 2>/dev/null \
             || [[ -f "$PWD/scripts/slice-plan.ts" ]]; }; then
      printf '%s\n' "$PWD"
      return 0
    fi
  fi

  # 5. Hard error — list the four sources we checked, no Excelerator fallback.
  _lord_log "could not resolve host repo. Checked (in order):"
  _lord_log "  1. --host-repo flag        (not provided)"
  _lord_log "  2. \$LORD_HOST_REPO env     (not set)"
  _lord_log "  3. config.json session=${session:-<unset>} (no entry or stale path)"
  _lord_log "  4. cwd autodetect on $PWD (missing .cortex-slices/ or slice:plan)"
  _lord_log "Resolutions: pass --host-repo, export LORD_HOST_REPO, populate $_LORD_CONFIG_FILE, or cd into a tenant root."
  return 7
}

# resolve_host_dsn <repo-path> [--legacy-excelerator]
#
# Echoes the host-reachable Postgres DSN for the given tenant repo.
resolve_host_dsn() {
  local repo="${1:?resolve_host_dsn: need repo path}"
  local legacy=0
  [[ "${2:-}" == "--legacy-excelerator" ]] && legacy=1

  # 1. tenants.json lookup.
  if [[ -f "$_LORD_TENANTS_FILE" ]]; then
    local dsn
    dsn=$(jq -r --arg p "$repo" '.tenants[]? | select(.path==$p) | .db_dsn // empty' "$_LORD_TENANTS_FILE" 2>/dev/null || true)
    # Apply config.json[<repo>].dsn_override if present (operator's host-translation map).
    if [[ -f "$_LORD_CONFIG_FILE" ]]; then
      local override
      override=$(jq -r --arg p "$repo" '(.dsn_overrides // {})[$p] // empty' "$_LORD_CONFIG_FILE" 2>/dev/null || true)
      [[ -n "$override" ]] && dsn="$override"
    fi
    if [[ -n "$dsn" ]]; then
      printf '%s\n' "$dsn"
      return 0
    fi
  fi

  # 2. LORD_HOST_DSN env.
  if [[ -n "${LORD_HOST_DSN:-}" ]]; then
    printf '%s\n' "$LORD_HOST_DSN"
    return 0
  fi

  # 3. Legacy Excelerator fallback (handoff back-compat only).
  if (( legacy == 1 )); then
    _lord_log "DSN fallback to legacy Excelerator (deprecated; populate tenants.json)"
    printf 'postgresql://excelerator:excelerator_dev@127.0.0.1:15432/excelerator\n'
    return 0
  fi

  _lord_log "could not resolve host DSN for repo: $repo"
  _lord_log "  1. tenants.json $_LORD_TENANTS_FILE (no matching entry, or db_dsn missing)"
  _lord_log "  2. \$LORD_HOST_DSN env (not set)"
  return 7
}

# resolve_warden_host [<args forwarded to resolve_host_repo>]
#
# Pure-filesystem resolution of the warden-host repo path. No DB lookup.
# Thin alias over resolve_host_repo, kept distinct so v4 gate-2 / future
# warden-only call-sites don't accidentally couple to ledger lookup.
# Returns 7 on hard error.
resolve_warden_host() {
  resolve_host_repo "$@"
}

# resolve_ledger_dsn
#
# Echoes the slice-ledger DSN. The slice ledger is logically singleton per
# operator (one Postgres holding the slices/slice_events tables). Decoupled
# from warden-host: a v4 round whose warden file lives at experimental_root
# still talks to the canonical artco ledger.
#
# Precedence (top wins):
#   1. $LORD_LEDGER_DSN env
#   2. config.json .ledger_dsn
#   3. resolve_host_dsn against any known canonical artco repo path
#   4. exit 7
resolve_ledger_dsn() {
  if [[ -n "${LORD_LEDGER_DSN:-}" ]]; then
    printf '%s\n' "$LORD_LEDGER_DSN"
    return 0
  fi
  if [[ -f "$_LORD_CONFIG_FILE" ]]; then
    local cfg
    cfg=$(jq -r '.ledger_dsn // empty' "$_LORD_CONFIG_FILE" 2>/dev/null || true)
    if [[ -n "$cfg" && "$cfg" != "null" ]]; then
      printf '%s\n' "$cfg"
      return 0
    fi
  fi
  local p dsn
  for p in \
    "/home/canon/code/Artificial_Company_augmented" \
    "/Users/jonasjakstas/Desktop/Serverio/Artificial_Company_augmented"
  do
    if [[ -d "$p" ]]; then
      dsn=$(resolve_host_dsn "$p" 2>/dev/null) || true
      if [[ -n "$dsn" ]]; then
        printf '%s\n' "$dsn"
        return 0
      fi
    fi
  done
  _lord_log "could not resolve slice-ledger DSN. Checked:"
  _lord_log "  1. \$LORD_LEDGER_DSN env (not set)"
  _lord_log "  2. $_LORD_CONFIG_FILE .ledger_dsn (not set)"
  _lord_log "  3. resolve_host_dsn against known artco repo paths (no match)"
  _lord_log "Resolutions: export LORD_LEDGER_DSN, set .ledger_dsn in $_LORD_CONFIG_FILE, or ensure tenants.json/dsn_overrides has an artco entry."
  return 7
}
