#!/usr/bin/env bash
# The harness of the global mise tasks scm:worktree:{new,rm,done,ls} and agent:dispatch: plain bash, no bats.
# Source it (`. tests/helpers/scm.sh`, done by tests/helpers/bats/load.bash); it needs common.sh and scratch.sh.
#
# It builds, below one directory of the test, a world that the tasks cannot leave: a bare `origin` with the
# branches main and dev, a clone of it, a scratch MISE_CONFIG_DIR with the helper and the tasks copied from the
# source under test, a directory `bin` of links, and the environment that the tasks run in (`env -i`, nothing of
# the caller's). The tasks are never run from the repository, and never through the shims of the machine.
#
# SAFETY: the real herdr is live on the machine that runs the suite, and a close that reached it could close the
# user's workspaces and stop other agents. Nothing here ever puts it in reach: PATH is the one directory `bin`,
# whose `herdr` and `gh` are the fakes of this directory (fake-herdr, fake-gh), the environment array holds no
# HERDR_ name, and dt_scm_setup also removes the HERDR_ names from the process that calls it (tests/run.sh hides
# the secret-like names only). tests/unit/scm-worktree-harness.bats proves each of these.
#
# Provides:
#   dt_scm_setup DIR                  build the world in DIR (made if missing); sets the variables below
#   dt_scm_run [VAR=value ...] [-C DIR] COMMAND [ARGS...]
#                                     run a command under the environment array, in DIR (default DT_SCM_CWD, else the
#                                     clone), standard input from /dev/null, killed after DT_TIMEOUT seconds (120)
#   dt_scm_task [VAR=value ...] [-C DIR] TASK [ARGS...]    `mise run TASK ARGS` the same way
#   dt_scm_git ARGS...                git, the same way (`dt_scm_git -C "$path" status`)
#   dt_scm_herdr ARGS...              the fake herdr, the same way (a test reads or sets the state through it)
#   dt_scm_commit DIR FILE CONTENT [MESSAGE]
#                                     write FILE in DIR and commit it
#   dt_scm_project_var KEY VALUE      a [vars] entry of the clone's mise.toml: committed on main, pushed, trusted
#   dt_scm_project_toml TEXT          the whole mise.toml of the clone (tasks, vars): committed, pushed, trusted
#   dt_scm_global_var KEY VALUE       a [vars] entry of the scratch global config.toml
#   dt_scm_merge_into BRANCH TARGET [--no-ff] [--squash] [--push]
#                                     merge BRANCH into TARGET in the clone (fast-forward by default), and push TARGET
#   dt_scm_gh_prs JSON                the answer of the fake gh to `pr list`
#   dt_scm_calls, dt_scm_refused      the call log and the refused-call log of the fake herdr
#
# Variables set by dt_scm_setup (all inside DIR, which is made absolute and physical):
#   DT_SCM_DIR       the directory      DT_SCM_ORIGIN  the bare origin    DT_SCM_CLONE  the clone, on main
#   DT_SCM_ROOT      WORKTREES_ROOT    DT_SCM_HOME    HOME               DT_SCM_CONFIG MISE_CONFIG_DIR
#   DT_SCM_BIN       the PATH           DT_SCM_HERDR   FAKE_HERDR_DIR     DT_SCM_GH_LOG, DT_SCM_GH_PRS  the fake gh's files
#   DT_SCM_ENV       the array `env -i NAME=value ...`, to put before a command
#   DT_SCM_CWD       (optional, set by a test) where dt_scm_run starts when no -C is given
#
# The tasks come from $DOTFILES_TEST_SOURCE (the repository by default, a scratch copy for a mutant). Two
# deviations from the environment that the task list of the change names: MISE_YES is not set, because it makes
# mise install and trust whatever configuration it reaches, and a ceiling that failed once made it install the
# tools of the machine's configuration (into the scratch data directory); MISE_CEILING_PATHS is DIR, resolved.

# shellcheck source=/dev/null
. "$(dirname "${BASH_SOURCE[0]}")/scratch.sh"

# dt_scm_setup DIR
dt_scm_setup() {
  local dir=${1:?dt_scm_setup DIR} v t src name target
  mkdir -p -- "$dir" || return 1
  DT_SCM_DIR=$(cd "$dir" && pwd -P)
  # What the live herdr session exports must not reach anything of this test, not even by mistake.
  while IFS= read -r v; do
    [ -n "$v" ] && unset "$v"
  done < <(compgen -e | grep '^HERDR_' || true)

  DT_SCM_ORIGIN=$DT_SCM_DIR/origin.git
  DT_SCM_CLONE=$DT_SCM_DIR/clone
  DT_SCM_ROOT=$DT_SCM_DIR/trees
  DT_SCM_HOME=$DT_SCM_DIR/home
  DT_SCM_CONFIG=$DT_SCM_DIR/config
  DT_SCM_BIN=$DT_SCM_DIR/bin
  DT_SCM_HERDR=$DT_SCM_DIR/herdr
  DT_SCM_GH_LOG=$DT_SCM_DIR/gh.log
  DT_SCM_GH_PRS=$DT_SCM_DIR/gh-prs.json
  mkdir -p -- "$DT_SCM_ROOT" "$DT_SCM_CONFIG/lib" "$DT_SCM_CONFIG/tasks" "$DT_SCM_BIN" "$DT_SCM_HERDR" \
    "$DT_SCM_DIR/mise-data" "$DT_SCM_DIR/mise-state" "$DT_SCM_DIR/mise-cache"
  mkdir -p -- "$DT_SCM_HOME" && chmod 0700 -- "$DT_SCM_HOME"
  printf '[]\n' > "$DT_SCM_GH_PRS"

  DT_SCM_ENV=(env -i
    "PATH=$DT_SCM_BIN" "HOME=$DT_SCM_HOME" "LANG=C.UTF-8" "WORKTREES_ROOT=$DT_SCM_ROOT"
    "MISE_CONFIG_DIR=$DT_SCM_CONFIG" "MISE_DATA_DIR=$DT_SCM_DIR/mise-data" "MISE_STATE_DIR=$DT_SCM_DIR/mise-state"
    "MISE_CACHE_DIR=$DT_SCM_DIR/mise-cache" "MISE_CEILING_PATHS=$DT_SCM_DIR"
    "GIT_CONFIG_GLOBAL=/dev/null" "GIT_CONFIG_NOSYSTEM=1" "GIT_AUTHOR_NAME=Test Author" "GIT_AUTHOR_EMAIL=author-invalid"
    "GIT_COMMITTER_NAME=Test Committer" "GIT_COMMITTER_EMAIL=committer-invalid"
    "FAKE_HERDR_DIR=$DT_SCM_HERDR" "FAKE_HERDR_MAIN=$DT_SCM_CLONE" "FAKE_GH_LOG=$DT_SCM_GH_LOG" "FAKE_GH_PRS=$DT_SCM_GH_PRS")
  export DT_SCM_DIR DT_SCM_ORIGIN DT_SCM_CLONE DT_SCM_ROOT DT_SCM_HOME DT_SCM_CONFIG DT_SCM_BIN DT_SCM_HERDR DT_SCM_GH_LOG DT_SCM_GH_PRS

  # bin: the real tools the tasks call, and the two fakes under the names of the real ones
  dt_realbin "$DT_SCM_BIN"
  dt_realbin "$DT_SCM_BIN" usage mise column
  for t in git jq mise usage bash env; do
    [ -e "$DT_SCM_BIN/$t" ] || {
      printf 'dt_scm_setup: the tool %s is not installed\n' "$t" >&2
      return 1
    }
  done
  ln -sfn -- "$DT_HELPERS_DIR/fake-herdr" "$DT_SCM_BIN/herdr"
  ln -sfn -- "$DT_HELPERS_DIR/fake-gh" "$DT_SCM_BIN/gh"

  # the helper and the tasks of the source under test, as chezmoi would deploy them
  src=$(dt_source_root)/dot_config/mise
  cp -- "$src"/lib/* "$DT_SCM_CONFIG/lib/"
  while IFS= read -r t; do
    name=${t##*/}
    target=$DT_SCM_CONFIG/tasks/${t#"$src"/tasks/}
    target=${target%/*}/${name#executable_}
    mkdir -p -- "${target%/*}"
    install -m 0755 -- "$t" "$target"
  done < <(find "$src/tasks" -type f | sort)

  # origin: a bare repository with main and dev; the clone is on main
  "${DT_SCM_ENV[@]}" git init -q --bare -b main "$DT_SCM_ORIGIN" || return 1
  "${DT_SCM_ENV[@]}" git clone -q "$DT_SCM_ORIGIN" "$DT_SCM_CLONE" 2> /dev/null || return 1
  (
    cd "$DT_SCM_CLONE" || exit 1
    printf 'one\n' > file.txt
    "${DT_SCM_ENV[@]}" git add file.txt
    "${DT_SCM_ENV[@]}" git commit -q -m 'initial commit'
    "${DT_SCM_ENV[@]}" git push -q -u origin main 2> /dev/null
    "${DT_SCM_ENV[@]}" git push -q origin main:dev 2> /dev/null
  ) || return 1
}

# dt_scm_run [VAR=value ...] [-C DIR] COMMAND [ARGS...]
dt_scm_run() {
  local extra=() dir=${DT_SCM_CWD:-${DT_SCM_CLONE:?dt_scm_setup was not called}}
  while [ $# -gt 0 ]; do
    if [[ $1 =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
      extra+=("$1")
      shift
    elif [ "$1" = -C ] && [ $# -ge 2 ]; then
      dir=$2
      shift 2
    else
      break
    fi
  done
  [ $# -gt 0 ] || {
    printf 'dt_scm_run: no command\n' >&2
    return 2
  }
  (cd -- "$dir" && timeout -k 5 "${DT_TIMEOUT:-120}" "${DT_SCM_ENV[@]}" ${extra[@]+"${extra[@]}"} "$@" < /dev/null)
}

# dt_scm_task [VAR=value ...] [-C DIR] TASK [ARGS...]
dt_scm_task() {
  local lead=()
  while [ $# -gt 0 ]; do
    if [[ $1 =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
      lead+=("$1")
      shift
    elif [ "$1" = -C ] && [ $# -ge 2 ]; then
      lead+=("$1" "$2")
      shift 2
    else
      break
    fi
  done
  dt_scm_run ${lead[@]+"${lead[@]}"} mise run "$@"
}

dt_scm_git() { dt_scm_run git "$@"; }

# dt_scm_worktree BRANCH [new ARGS...]: make a worktree with the task `new` (prefix t, DT_SCM_PREFIX to change it)
# and print its path; the task's own messages go to standard error. The path is <root>/<prefix>-<stem>.
dt_scm_worktree() {
  dt_scm_task scm:worktree:new "${1:?dt_scm_worktree BRANCH}" --prefix "${DT_SCM_PREFIX:-t}" "${@:2}" 2> /dev/null
}
dt_scm_herdr() { dt_scm_run herdr "$@"; }
dt_scm_calls() { cat -- "$DT_SCM_HERDR/calls.log" 2> /dev/null || true; }
dt_scm_refused() { cat -- "$DT_SCM_HERDR/refused.log" 2> /dev/null || true; }

# dt_scm_commit DIR FILE CONTENT [MESSAGE]
dt_scm_commit() {
  local dir=${1:?dt_scm_commit DIR FILE CONTENT} file=${2:?} content=${3?}
  printf '%s\n' "$content" > "$dir/$file" || return 1
  dt_scm_run -C "$dir" git add -- "$file" || return 1
  dt_scm_run -C "$dir" git commit -q -m "${4:-change $file}"
}

# _dt_scm_set_var FILE KEY VALUE: a [vars] entry, put right below the table header whatever else the file holds
_dt_scm_set_var() {
  local file=$1 key=$2 value=$3
  [[ $key =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || {
    printf 'dt_scm: bad variable name %s\n' "$key" >&2
    return 1
  }
  [[ $value != *"'"* ]] || {
    printf 'dt_scm: a value with a single quote is not supported\n' >&2
    return 1
  }
  [ -f "$file" ] || : > "$file"
  sed -i "/^$key = /d" "$file"
  if grep -q '^\[vars\]$' "$file"; then
    sed -i "/^\[vars\]\$/a $key = '$value'" "$file"
  else
    { printf "[vars]\n%s = '%s'\n\n" "$key" "$value"; cat -- "$file"; } > "$file.new" && mv -f -- "$file.new" "$file"
  fi
}

# _dt_scm_publish MESSAGE: commit the clone's mise.toml on main, push it, trust it
_dt_scm_publish() {
  dt_scm_run git add mise.toml || return 1
  dt_scm_run git commit -q -m "$1" || return 1
  dt_scm_run git push -q origin main 2> /dev/null || return 1
  dt_scm_run mise trust "$DT_SCM_CLONE/mise.toml" > /dev/null 2>&1
}

dt_scm_project_var() { # KEY VALUE
  _dt_scm_set_var "$DT_SCM_CLONE/mise.toml" "${1:?}" "${2?}" || return 1
  _dt_scm_publish "set $1"
}

dt_scm_project_toml() { # TEXT
  printf '%s\n' "${1?}" > "$DT_SCM_CLONE/mise.toml" || return 1
  _dt_scm_publish "write mise.toml"
}

dt_scm_global_var() { # KEY VALUE
  _dt_scm_set_var "$DT_SCM_CONFIG/config.toml" "${1:?}" "${2?}"
}

dt_scm_gh_prs() { # JSON
  printf '%s\n' "${1?}" > "$DT_SCM_GH_PRS"
}

# dt_scm_merge_into BRANCH TARGET [--no-ff] [--squash] [--push]
dt_scm_merge_into() {
  local branch=${1:?dt_scm_merge_into BRANCH TARGET} target=${2:?} flag noff='' squash='' push='' back
  shift 2
  for flag in "$@"; do
    case $flag in
      --no-ff) noff=1 ;;
      --squash) squash=1 ;;
      --push) push=1 ;;
      *)
        printf 'dt_scm_merge_into: unknown option %s\n' "$flag" >&2
        return 2
        ;;
    esac
  done
  back=$(dt_scm_git branch --show-current)
  [ "$back" = "$target" ] || dt_scm_git checkout -q "$target" || return 1
  if [ -n "$squash" ]; then
    dt_scm_git merge -q --squash "$branch" > /dev/null && dt_scm_git commit -q -m "squash $branch" || return 1
  elif [ -n "$noff" ]; then
    dt_scm_git merge -q --no-ff -m "merge $branch" "$branch" > /dev/null || return 1
  else
    dt_scm_git merge -q --ff-only "$branch" > /dev/null || return 1
  fi
  if [ -n "$push" ]; then
    dt_scm_git push -q origin "$target" 2> /dev/null || return 1
  fi
  [ "$back" = "$target" ] || dt_scm_git checkout -q "$back"
}
