#!/usr/bin/env bash
# lord-consolidate — codify the per-file checkout consolidation pattern.
#
# When a /lord round produces N parallel slice/* branches that each touch some
# shared files (e.g. multiple slices write to the same index.prose.md), an
# octopus merge fights over hash-comparison winners. The right consolidation
# is per-artifact: explicitly name which branch owns each file, run
# `git checkout slice/<slug> -- <file>` in dependency order (later wins on
# overlap), then commit.
#
# Memory: ~/.claude/projects/.../memory/feedback_consolidation_via_checkout.md
# Author validated openprose-r1 round 2026-05-04.
#
# Usage:
#   lord-consolidate.sh <map-json> [--message "<commit subject>"] [--repo <abs-path>] [--dry-run] [--no-commit]
#
# Map JSON shape (see examples/ section below):
#   {
#     "round":   "openprose-r1",
#     "trunk":   "main",
#     "checkouts": [
#       { "branch": "slice/OPENPROSE-001-skeleton", "paths": [".agents/prose/agents/.gitkeep"] },
#       { "branch": "slice/OPENPROSE-003-deps",     "paths": [".agents/prose/src/index.prose.md"] },
#       { "branch": "slice/OPENPROSE-004-install",  "paths": [".agents/prose/prose.lock"] },
#       { "branch": "slice/OPENPROSE-006-services", "paths": [".agents/prose/src/services/"] },
#       { "branch": "slice/OPENPROSE-007-claudemd", "paths": ["CLAUDE.md"] }
#     ]
#   }
#
# `checkouts[]` order is the application order: later entries win on overlap
# (e.g. if 003 and 005 both touch index.prose.md, list 005 second).
#
# Behaviour:
#   - Reads map from <map-json>; expands ~ and resolves relative paths against
#     the map file's directory.
#   - cd's into <repo> (or `.repo` field in map, or cwd) and verifies each
#     branch exists locally.
#   - For each checkout entry, runs `git checkout <branch> -- <path>` per path.
#   - After all checkouts, stages everything checked out and commits with the
#     supplied --message (or a generated default).
#   - --dry-run prints the git commands without executing.
#   - --no-commit applies checkouts but skips the commit (operator squashes
#     manually).
set -euo pipefail

usage() {
  sed -n '2,/^set -euo/p' "$0" | sed 's/^# \{0,1\}//' | head -40
}

[[ $# -ge 1 ]] || { usage; exit 2; }

MAP_JSON=""
MESSAGE=""
REPO=""
DRY=0
NO_COMMIT=0
while (( $# )); do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --message)   MESSAGE="${2:?--message needs a string}"; shift 2 ;;
    --message=*) MESSAGE="${1#--message=}"; shift ;;
    --repo)      REPO="${2:?--repo needs a path}"; shift 2 ;;
    --repo=*)    REPO="${1#--repo=}"; shift ;;
    --dry-run)   DRY=1; shift ;;
    --no-commit) NO_COMMIT=1; shift ;;
    *)
      [[ -z "$MAP_JSON" ]] && { MAP_JSON="$1"; shift; continue; }
      echo "unexpected arg: $1" >&2; exit 2 ;;
  esac
done
[[ -n "$MAP_JSON" ]] || { echo "map JSON required" >&2; usage >&2; exit 2; }
[[ -f "$MAP_JSON" ]] || { echo "map not found: $MAP_JSON" >&2; exit 1; }

# Resolve repo: --repo flag → map.repo → cwd
if [[ -z "$REPO" ]]; then
  REPO="$(jq -r '.repo // empty' "$MAP_JSON")"
fi
[[ -z "$REPO" ]] && REPO="$PWD"
[[ -d "$REPO/.git" ]] || { echo "not a git repo: $REPO" >&2; exit 1; }

ROUND="$(jq -r '.round // "unnamed-round"' "$MAP_JSON")"
TRUNK="$(jq -r '.trunk // empty' "$MAP_JSON")"
[[ -z "$TRUNK" ]] && TRUNK="$(git -C "$REPO" rev-parse --abbrev-ref HEAD)"

echo "[lord-consolidate] round=$ROUND repo=$REPO trunk=$TRUNK dry=$DRY"

# Validate every branch exists.
mapfile -t BRANCHES < <(jq -r '.checkouts[].branch' "$MAP_JSON")
for b in "${BRANCHES[@]}"; do
  git -C "$REPO" rev-parse --verify "$b" >/dev/null 2>&1 \
    || { echo "[lord-consolidate] missing branch: $b" >&2; exit 4; }
done

# Verify on trunk (or willing to switch).
cur="$(git -C "$REPO" rev-parse --abbrev-ref HEAD)"
if [[ "$cur" != "$TRUNK" ]]; then
  echo "[lord-consolidate] currently on '$cur', expected trunk '$TRUNK'" >&2
  echo "[lord-consolidate] run \`git -C $REPO checkout $TRUNK\` first, or pass a map with a different .trunk" >&2
  exit 4
fi

# Working tree must be clean (no uncommitted changes that could be clobbered).
if [[ -n "$(git -C "$REPO" status --porcelain)" ]]; then
  echo "[lord-consolidate] working tree dirty in $REPO — commit or stash first" >&2
  exit 4
fi

run() {
  if (( DRY == 1 )); then
    echo "+ $*"
  else
    echo "+ $*" >&2
    "$@"
  fi
}

# Apply checkouts in declared order.
n_entries=$(jq -r '.checkouts | length' "$MAP_JSON")
for ((i=0; i<n_entries; i++)); do
  branch=$(jq -r ".checkouts[$i].branch" "$MAP_JSON")
  mapfile -t paths < <(jq -r ".checkouts[$i].paths[]" "$MAP_JSON")
  for p in "${paths[@]}"; do
    [[ -z "$p" ]] && continue
    run git -C "$REPO" checkout "$branch" -- "$p"
  done
done

if (( DRY == 1 )); then
  echo "[lord-consolidate] dry-run complete — no changes applied"
  exit 0
fi

if (( NO_COMMIT == 1 )); then
  echo "[lord-consolidate] checkouts applied; --no-commit set, skipping commit"
  git -C "$REPO" status --short
  exit 0
fi

# Commit. Default message names the round and the count.
if [[ -z "$MESSAGE" ]]; then
  MESSAGE="consolidate $ROUND — $n_entries branches, per-file checkout"
fi
git -C "$REPO" add -A
if [[ -z "$(git -C "$REPO" diff --cached --name-only)" ]]; then
  echo "[lord-consolidate] nothing to commit (every checkout matched trunk's content)"
  exit 0
fi
git -C "$REPO" commit -m "$MESSAGE"
git -C "$REPO" log -1 --oneline
echo "[lord-consolidate] done — $ROUND consolidated to $TRUNK"
