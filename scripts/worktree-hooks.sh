#!/usr/bin/env bash
# The project hooks of this repository for the global worktree tasks. The tasks scm:worktree:new, rm and done run the
# project task scm:worktree:hook:<name> when mise.toml defines it, and the two tasks of mise.toml call this script:
#
#   scripts/worktree-hooks.sh post-create   seed the test libraries of a new worktree
#   scripts/worktree-hooks.sh pre-remove    refuse to remove a worktree whose session was not exported
#
# post-create runs in the new worktree, with WT_SOURCE set to the main checkout: it runs
# `tests/deps.sh --from "$WT_SOURCE"`, which copies the libraries of tests/.lib that sit there at the commits that
# tests/deps.txt pins, with no network, and leaves the others to `mise run test:deps`. It does nothing when WT_SOURCE
# is unset or empty, which is what the tasks deployed before WT_SOURCE existed give it. Its exit status is that of
# tests/deps.sh: 0 whether it seeded some libraries or none, so that the creation of the worktree goes on.
#
# pre-remove is the export guard. It runs in the worktree that is being removed (WT_PATH, else the work tree that
# holds the current directory) before anything is closed, and it refuses the removal (exit 1, the worktree untouched)
# unless <worktree>/.state/export-commit holds one word on one line:
#   - none, for a worker that has nothing to export, or
#   - the hash (7 to 40 hexadecimal digits) of a commit of this repository that is an ancestor of origin/main.
# The orchestrator writes it after the worker's session is exported, committed and pushed. The refusal says what to
# write. The check reads this repository only and makes no network call: it never fetches, so an origin/main that is
# behind refuses a commit that was pushed from another clone until `git fetch origin` has been run here.
# No variable of the removal gives way to it: writing none is the deliberate way out.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)

usage() {
  printf 'usage: scripts/worktree-hooks.sh post-create|pre-remove\n' >&2
  exit 2
}

post_create() {
  [ -n "${WT_SOURCE:-}" ] || return 0
  "$here/../tests/deps.sh" --from "$WT_SOURCE"
}

wt=''
marker=''

# refuse WHY: say why the removal is refused and what to write, then exit 1.
refuse() {
  {
    printf 'pre-remove: refusing to remove %s: %s\n' "$wt" "$1"
    printf '  The session of the agent that worked here must be exported, committed and pushed to origin/main first.\n'
    printf '  Then write into %s\n' "$marker"
    printf '  the hash of the commit that holds the export (git rev-parse HEAD, in the checkout where it was pushed),\n'
    printf '  or the word none when this worker has nothing to export.\n'
    printf '  --force does not skip this check; writing none is the way out.\n'
  } >&2
  exit 1
}

pre_remove() {
  local line='' rest value full
  if [ -n "${WT_PATH:-}" ]; then
    wt=$WT_PATH
  elif ! wt=$(git rev-parse --show-toplevel 2> /dev/null); then
    printf 'pre-remove: WT_PATH is not set and the current directory is not in a git work tree: the worktree to remove is unknown\n' >&2
    exit 1
  fi
  marker=$wt/.state/export-commit

  [ -e "$marker" ] || refuse "$marker does not exist"
  [ -f "$marker" ] || refuse "$marker is not a file"
  IFS= read -r line < "$marker" || true
  rest=$(tail -n +2 -- "$marker" | tr -d '[:space:]')
  [ -z "$rest" ] || refuse "$marker holds more than one line"
  value=${line#"${line%%[![:space:]]*}"}
  value=${value%"${value##*[![:space:]]}"}
  [ -n "$value" ] || refuse "$marker is empty"

  if [ "$value" = none ]; then
    printf 'pre-remove: %s holds none\n' "$marker" >&2
    return 0
  fi
  [[ $value =~ ^[0-9a-fA-F]{7,40}$ ]] || refuse "$marker holds '${value:0:60}', which is neither none nor the hash of a commit"
  value=${value,,}
  full=$(git -C "$wt" rev-parse --verify --quiet "$value^{commit}" 2> /dev/null) || full=''
  [[ -n $full && $full == "$value"* ]] || refuse "$marker holds $value, which is not a commit of this repository"
  git -C "$wt" rev-parse --verify --quiet refs/remotes/origin/main > /dev/null 2>&1 \
    || refuse "this repository has no origin/main, so the export commit ${full:0:7} cannot be shown to be pushed"
  git -C "$wt" merge-base --is-ancestor "$full" refs/remotes/origin/main 2> /dev/null \
    || refuse "the export commit ${full:0:7} is not in origin/main yet (this check never fetches: push it, then run git fetch origin here if it was pushed from another clone)"
  printf 'pre-remove: the export commit %s is in origin/main\n' "${full:0:7}" >&2
}

case ${1:-} in
  post-create)
    [ $# -eq 1 ] || usage
    post_create
    ;;
  pre-remove)
    [ $# -eq 1 ] || usage
    pre_remove
    ;;
  *) usage ;;
esac
