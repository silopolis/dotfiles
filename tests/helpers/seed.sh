#!/usr/bin/env bash
# The scratch world of the seeding tests (tests/deps.sh --from and scripts/worktree-hooks.sh): plain bash, no bats.
# Source it (`. tests/helpers/seed.sh`, done by tests/helpers/bats/load.bash); it needs common.sh and scratch.sh.
#
# It builds, below one directory of the test, two checkouts and the PATH that the code under test runs with:
#   source/  "the source checkout": tests/.lib holds two synthetic libraries, each a git repository with one commit,
#            whose directories have mode 0775 and whose files 0664 (0775 for the executable one), like a checkout
#            made under the umask of a group-writable account
#   tree/    a scratch copy of the tooling: tests/deps.sh and scripts/worktree-hooks.sh copied from this repository,
#            and a tests/deps.txt of the two libraries (https://example.invalid/<name>.git, pinned to the commits of
#            the source's repositories), with an empty tests/.lib
#   bin/     the PATH: the base utilities, a `git` that logs its calls and refuses every one that could reach a
#            network (the words clone, fetch, pull, push, ls-remote, remote and submodule, any URL, and every
#            protocol but file), and `curl`, `wget` and `ssh` that fail
# Nothing of this repository's own tests/.lib or checkout is read or written: the tree is a copy, never a link.
#
# SAFETY: tests/deps.sh replaces libraries below its own directory, so a run against the repository's tests/.lib would
# replace the libraries the suite runs on. The copy in tree/ computes its paths from where it sits, which is why every
# call goes through dt_seed_run and none runs the repository's tests/deps.sh.
#
# Provides:
#   dt_seed_setup DIR            build the world in DIR (made if missing); sets the variables below
#   dt_seed_probe BIN            the logging git and the failing curl, wget and ssh, put into the directory BIN (the
#                                world's own bin has them; a test that uses another world puts them in its bin)
#   dt_seed_run [VAR=value ...] [-C DIR] COMMAND [ARGS...]
#                                run a command under `env -i` with the PATH above, a scratch HOME, an https proxy that
#                                refuses every connection, standard input from /dev/null, in the tree (default) or DIR,
#                                with the umask of the caller
#   dt_seed_git ARGS...          git in the same environment, not logged (to build or change a repository)
#   dt_seed_pin NAME             the commit that the tree's deps.txt pins for NAME
#   dt_seed_calls                the git calls of the runs, one per line
#   dt_seed_violations           what tried to reach a network (one line per attempt; empty when nothing did)
#   dt_seed_snapshot DIR         names, inodes, types, modes, sizes and modification times below DIR, sorted
#
# Variables set by dt_seed_setup (all inside DIR, made absolute and physical):
#   DT_SEED_DIR, DT_SEED_SRC (the source checkout), DT_SEED_TREE, DT_SEED_BIN, DT_SEED_HOME,
#   DT_SEED_LOG (the git calls), DT_SEED_NET (the attempts), DT_SEED_LIBS (the array of the two names)

# shellcheck source=/dev/null
. "$(dirname "${BASH_SOURCE[0]}")/scratch.sh"

DT_SEED_LIBS=(libone libtwo)

# dt_seed_git ARGS...
dt_seed_git() {
  env -i "PATH=$DT_SEED_BIN" "HOME=$DT_SEED_HOME" LANG=C.UTF-8 GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
    "GIT_AUTHOR_NAME=Test Author" "GIT_AUTHOR_EMAIL=author-invalid" \
    "GIT_COMMITTER_NAME=Test Committer" "GIT_COMMITTER_EMAIL=committer-invalid" DT_SEED_QUIET=1 git "$@" < /dev/null
}

# _dt_seed_library DIR NAME: a repository with one commit, a subdirectory, an executable file, and the modes of the source
_dt_seed_library() {
  local dir=$1 name=$2
  mkdir -p -- "$dir/sub/deeper" || return 1
  printf 'load %s\n' "$name" > "$dir/load.bash"
  printf 'a of %s\n' "$name" > "$dir/sub/a.bash"
  printf 'b of %s\n' "$name" > "$dir/sub/deeper/b.bash"
  printf '#!/bin/sh\necho %s\n' "$name" > "$dir/sub/run"
  chmod +x -- "$dir/sub/run"
  dt_seed_git -C "$dir" init -q -b main || return 1
  dt_seed_git -C "$dir" add -A || return 1
  dt_seed_git -C "$dir" commit -q -m "library $name" || return 1
  # the modes of a checkout made under a group-writable umask; the index is left as it is, with stale
  # stat data, so a `git status` that is allowed to refresh it rewrites .git/index (a test sees that)
  find "$dir" -path "$dir/.git" -prune -o -type d -exec chmod 0775 {} +
  find "$dir" -path "$dir/.git" -prune -o -type f -perm -u+x -exec chmod 0775 {} +
  find "$dir" -path "$dir/.git" -prune -o -type f ! -perm -u+x -exec chmod 0664 {} +
}

# dt_seed_probe BIN: put into the directory BIN the git that logs and refuses, and the failing curl, wget and ssh,
# replacing whatever BIN held under those names (a link to the real tool is removed, never written through). The logs
# are DT_SEED_LOG and DT_SEED_NET as they are set now; their names are written into the scripts, because
# tests/deps.sh runs git under `env -i`, so no variable reaches them.
dt_seed_probe() {
  local bin=${1:?dt_seed_probe BIN} real t
  : "${DT_SEED_LOG:?set DT_SEED_LOG first}" "${DT_SEED_NET:?set DT_SEED_NET first}"
  real=${DT_TOOL_GIT:-$(dt_find_tool git)} || return 1
  real=$(readlink -f -- "$real")
  mkdir -p -- "$bin"
  rm -f -- "$bin/git"
  cat > "$bin/git" << EOF
#!/bin/sh
# the git of a seeding test: logs every call (but those of dt_seed_git, which set DT_SEED_QUIET) and refuses what
# could reach a network
[ -n "\${DT_SEED_QUIET:-}" ] || printf '%s\n' "\$*" >> "$DT_SEED_LOG"
for a in "\$@"; do
  case \$a in
    clone | fetch | pull | push | ls-remote | remote | submodule | *://*)
      printf 'git %s\n' "\$*" >> "$DT_SEED_NET"
      printf 'git: a network call was refused by the test: %s\n' "\$a" >&2
      exit 97
      ;;
  esac
done
GIT_ALLOW_PROTOCOL=file
export GIT_ALLOW_PROTOCOL
exec "$real" "\$@"
EOF
  chmod 0755 -- "$bin/git"
  for t in curl wget ssh; do
    rm -f -- "$bin/$t"
    cat > "$bin/$t" << EOF
#!/bin/sh
# a network tool in a seeding test: records the attempt and fails
printf '$t %s\n' "\$*" >> "$DT_SEED_NET"
exit 97
EOF
    chmod 0755 -- "$bin/$t"
  done
}

# dt_seed_setup DIR
dt_seed_setup() {
  local dir=${1:?dt_seed_setup DIR} name repo_root
  mkdir -p -- "$dir" || return 1
  DT_SEED_DIR=$(cd "$dir" && pwd -P)
  DT_SEED_SRC=$DT_SEED_DIR/source
  DT_SEED_TREE=$DT_SEED_DIR/tree
  DT_SEED_BIN=$DT_SEED_DIR/bin
  DT_SEED_HOME=$DT_SEED_DIR/home
  DT_SEED_LOG=$DT_SEED_DIR/git-calls.log
  DT_SEED_NET=$DT_SEED_DIR/network-attempts.log
  export DT_SEED_DIR DT_SEED_SRC DT_SEED_TREE DT_SEED_BIN DT_SEED_HOME DT_SEED_LOG DT_SEED_NET
  repo_root=$DT_ROOT
  mkdir -p -- "$DT_SEED_SRC/tests/.lib" "$DT_SEED_TREE/tests/.lib" "$DT_SEED_TREE/scripts" "$DT_SEED_BIN"
  mkdir -p -- "$DT_SEED_HOME" && chmod 0700 -- "$DT_SEED_HOME"

  # bin: the real base utilities, then the logging git and the three failing network tools
  dt_realbin "$DT_SEED_BIN"
  dt_seed_probe "$DT_SEED_BIN" || return 1

  # the source's two libraries, and the tree with the pins of their commits
  for name in "${DT_SEED_LIBS[@]}"; do
    _dt_seed_library "$DT_SEED_SRC/tests/.lib/$name" "$name" || return 1
  done
  cp -- "$DT_TESTS_DIR/deps.sh" "$DT_SEED_TREE/tests/deps.sh" || return 1
  chmod 0755 -- "$DT_SEED_TREE/tests/deps.sh"
  if [ -f "$repo_root/scripts/worktree-hooks.sh" ]; then
    cp -- "$repo_root/scripts/worktree-hooks.sh" "$DT_SEED_TREE/scripts/worktree-hooks.sh" || return 1
    chmod 0755 -- "$DT_SEED_TREE/scripts/worktree-hooks.sh"
  fi
  {
    printf '# synthetic libraries of a seeding test\n'
    printf 'libone https://example.invalid/libone.git v1.0.0 %s\n' "$(dt_seed_git -C "$DT_SEED_SRC/tests/.lib/libone" rev-parse HEAD)"
    printf 'libtwo https://example.invalid/libtwo.git v2.0.0 %s\n' "$(dt_seed_git -C "$DT_SEED_SRC/tests/.lib/libtwo" rev-parse HEAD)"
  } > "$DT_SEED_TREE/tests/deps.txt"
}

# dt_seed_run [VAR=value ...] [-C DIR] COMMAND [ARGS...]
dt_seed_run() {
  local extra=() dir=${DT_SEED_TREE:?dt_seed_setup was not called}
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
    printf 'dt_seed_run: no command\n' >&2
    return 2
  }
  (cd -- "$dir" && timeout -k 5 "${DT_TIMEOUT:-60}" env -i "PATH=$DT_SEED_BIN" "HOME=$DT_SEED_HOME" LANG=C.UTF-8 \
    https_proxy=http://127.0.0.1:9 ${extra[@]+"${extra[@]}"} "$@" < /dev/null)
}

# dt_seed_pin NAME
dt_seed_pin() {
  awk -v n="${1:?dt_seed_pin NAME}" '$1 == n { print $4 }' "$DT_SEED_TREE/tests/deps.txt"
}

dt_seed_calls() { cat -- "$DT_SEED_LOG" 2> /dev/null || true; }
dt_seed_violations() { cat -- "$DT_SEED_NET" 2> /dev/null || true; }

# dt_seed_snapshot DIR: everything that a read or a write of the tree would change, one line per entry
dt_seed_snapshot() {
  (cd -- "${1:?dt_seed_snapshot DIR}" && find . -printf '%p %i %y %m %s %T@\n' | LC_ALL=C sort)
}
