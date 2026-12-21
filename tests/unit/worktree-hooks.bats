#!/usr/bin/env bats
# Proves the requirement "A worker is closed only after its session export" of the spec spec-workflow (the hooks are
# defined, the export guard of pre-remove in its six scenarios), and the scenario "The hook seeds a new worktree" of the
# requirement "A new worktree is seeded without the network" of the spec shell-test-harness, for scripts/worktree-hooks.sh
# and the two tasks of mise.toml that call it. The scenario of the section Workflow of AGENTS.md is group 13's.
#
# SAFETY: scripts/worktree-hooks.sh post-create runs tests/deps.sh, which replaces libraries below its own directory;
# run from this repository it would replace the libraries the suite runs on. So no test runs the repository's script:
# every run is of a scratch copy that sits beside a scratch copy of tests/deps.sh (the seeding world of
# tests/helpers/seed.sh, the repository of tests/helpers/scm.sh, or a deps.sh that fails the test), and the repository's
# files are only read, by the static tests and to be copied.
# "No network call" is proved as in deps-from.bats: the PATH of the run holds a git that logs and refuses every call
# that could reach a network, and a curl, wget and ssh that fail.
#
# A `[ ... ]` on a line of its own fails the test; one in an && list does not, so the checks below are never chained.

load ../helpers/bats/load

bats_require_minimum_version 1.5.0

HOOKS_SRC=$DT_ROOT/scripts/worktree-hooks.sh

setup() {
  setup_scratch
  umask 0027
}

# ---- the guard: pre-remove in a scratch worktree of a scratch repository with a bare origin

# guard_world: the repository of the harness, a scratch copy of the script beside a deps.sh that must never run, and a
# worktree `worker` on a branch of its own, made from origin/main
guard_world() {
  require_tool usage git jq mise
  dt_scm_setup "$BATS_TEST_TMPDIR/scm"
  hookdir=$BATS_TEST_TMPDIR/hookcopy
  mkdir -p -- "$hookdir/scripts" "$hookdir/tests"
  cp -- "$HOOKS_SRC" "$hookdir/scripts/worktree-hooks.sh"
  printf '#!/bin/sh\necho "deps.sh was run" >> "%s/deps-calls"\nexit 99\n' "$hookdir" > "$hookdir/tests/deps.sh"
  chmod 0755 -- "$hookdir/scripts/worktree-hooks.sh" "$hookdir/tests/deps.sh"
  hook=$hookdir/scripts/worktree-hooks.sh
  wt=$DT_SCM_ROOT/worker
  dt_scm_git worktree add -q -b feat/worker "$wt" origin/main
}

# guard [VAR=value ...]: the hook pre-remove, run in the worktree as `rm` would, with WT_PATH
guard() { dt_scm_run -C "$wt" "WT_PATH=$wt" "$@" bash "$hook" pre-remove; }

# marker TEXT: .state/export-commit of the worktree holds TEXT and a newline
marker() {
  mkdir -p -- "$wt/.state"
  printf '%s\n' "$1" > "$wt/.state/export-commit"
}

# pushed_commit: a commit of the main checkout that is pushed to origin/main; prints its hash
pushed_commit() {
  dt_scm_commit "$DT_SCM_CLONE" export.txt 'session export' 'export the session' > /dev/null
  dt_scm_git push -q origin main 2> /dev/null
  dt_scm_git rev-parse HEAD
}

# probe: put the logging git and the failing network tools in the PATH of the harness
probe() {
  DT_SEED_LOG=$BATS_TEST_TMPDIR/git-calls.log
  DT_SEED_NET=$BATS_TEST_TMPDIR/network-attempts.log
  export DT_SEED_LOG DT_SEED_NET
  dt_seed_probe "$DT_SCM_BIN"
}

@test "No marker refuses: exit 1, the message names .state/export-commit and the value none, and says what to write" {
  guard_world
  run guard
  assert_failure 1
  assert_output --partial "$wt/.state/export-commit"
  assert_output --partial 'or the word none when this worker has nothing to export'
  assert_output --partial 'origin/main'
  assert_output --partial 'git rev-parse HEAD'
  assert_output --partial '--force does not skip this check'
  # a refusal changes nothing: no marker, no directory, nothing run, a clean worktree
  [ ! -e "$wt/.state" ]
  [ ! -e "$hookdir/deps-calls" ]
  assert_equal "$(dt_scm_git -C "$wt" status --porcelain)" ""
}

@test "The word none passes: exit 0, with or without a newline, after CRLF or spaces, and with blank lines after it" {
  guard_world
  local content
  for content in 'none\n' 'none' 'none\r\n' '  none  \n' 'none\n\n\n'; do
    mkdir -p -- "$wt/.state"
    printf '%b' "$content" > "$wt/.state/export-commit"
    run guard
    assert_success
    assert_output --partial 'holds none'
  done
}

@test "A pushed export passes: a full hash, an abbreviation, capitals, and the check makes no network call" {
  guard_world
  local h
  h=$(pushed_commit)
  probe
  rm -f -- "$DT_SEED_LOG"
  for v in "$h" "${h:0:7}" "${h:0:12}" "${h^^}"; do
    marker "$v"
    run guard
    assert_success
    assert_output --partial "the export commit ${h:0:7} is in origin/main"
  done
  # the probe was in the way of the guard's git calls, and nothing reached for a network
  [ -s "$DT_SEED_LOG" ]
  [ ! -e "$DT_SEED_NET" ]
  # the control: the probe does refuse a fetch in this world
  run dt_scm_git fetch -q origin
  assert_failure 97
  [ -s "$DT_SEED_NET" ]
}

@test "A pushed export passes: a commit that origin/main has as an ancestor counts, and so does origin/main's own tip" {
  guard_world
  local first tip
  first=$(dt_scm_git rev-parse origin/main)
  tip=$(pushed_commit)
  marker "$first"
  run guard
  assert_success
  marker "$tip"
  run guard
  assert_success
}

@test "An export that is not in origin/main is refused: a commit that only the worker's branch holds" {
  guard_world
  local h
  dt_scm_commit "$wt" work.txt work 'worker commit' > /dev/null
  h=$(dt_scm_git -C "$wt" rev-parse HEAD)
  marker "$h"
  run guard
  assert_failure 1
  assert_output --partial "the export commit ${h:0:7} is not in origin/main yet"
  assert_output --partial "$wt/.state/export-commit"
}

@test "An export that is not in origin/main is refused: a commit of main that was not pushed, and one that only origin/dev holds" {
  guard_world
  local h
  dt_scm_commit "$DT_SCM_CLONE" local.txt local 'not pushed' > /dev/null
  h=$(dt_scm_git rev-parse HEAD)
  marker "$h"
  run guard
  assert_failure 1
  assert_output --partial 'is not in origin/main yet'
  dt_scm_git checkout -q -b dev-only origin/dev
  dt_scm_commit "$DT_SCM_CLONE" dev.txt dev 'dev only' > /dev/null
  dt_scm_git push -q origin dev-only:dev 2> /dev/null
  h=$(dt_scm_git rev-parse HEAD)
  dt_scm_git checkout -q main
  marker "$h"
  run guard
  assert_failure 1
  assert_output --partial 'is not in origin/main yet'
}

@test "An export that is not in origin/main is refused: a push from another clone is not seen until origin is fetched here, because the check never fetches" {
  guard_world
  local h before
  dt_scm_git clone -q "$DT_SCM_ORIGIN" "$BATS_TEST_TMPDIR/other"
  dt_scm_commit "$BATS_TEST_TMPDIR/other" other.txt other 'pushed elsewhere' > /dev/null
  dt_scm_run -C "$BATS_TEST_TMPDIR/other" git push -q origin main 2> /dev/null
  h=$(dt_scm_run -C "$BATS_TEST_TMPDIR/other" git rev-parse HEAD)
  # the objects are here (fetched by url, so no remote-tracking ref moves), origin/main is behind
  dt_scm_git fetch -q "$DT_SCM_ORIGIN" main
  [ "$(dt_scm_git rev-parse origin/main)" != "$h" ]
  before=$(dt_scm_git rev-parse origin/main)
  marker "$h"
  probe
  run guard
  assert_failure 1
  assert_output --partial 'is not in origin/main yet'
  assert_output --partial 'git fetch origin'
  assert_equal "$(dt_scm_git rev-parse origin/main)" "$before"
  [ ! -e "$DT_SEED_NET" ]
  # once it is fetched (with the real git: the probe refuses a fetch), the same marker passes
  dt_realbin "$DT_SCM_BIN" git
  dt_scm_git fetch -q origin
  run guard
  assert_success
}

@test "A bad marker is refused: text that is neither none nor a commit of the repository" {
  guard_world
  local blob tree v
  blob=$(dt_scm_git rev-parse HEAD:file.txt)
  tree=$(dt_scm_git rev-parse 'HEAD^{tree}')
  for v in hello None NONE 'none none' 'none.' origin/main HEAD main abcdef -1 \
    0123456789abcdef0123456789abcdef01234567 "$blob" "$tree" "$(dt_scm_git rev-parse HEAD) extra"; do
    marker "$v"
    run guard
    assert_failure 1
    assert_output --partial "$wt/.state/export-commit"
  done
  marker hello
  run guard
  assert_output --partial 'neither none nor the hash of a commit'
  marker 0123456789abcdef0123456789abcdef01234567
  run guard
  assert_output --partial 'not a commit of this repository'
}

@test "A bad marker is refused: a branch named like an abbreviated hash does not stand for a commit, even one that origin/main holds" {
  guard_world
  # a branch `deadbee` at origin/main's tip: git resolves the name to the branch first, and the commit it gives does
  # not start with deadbee, so the marker is not the hash of that commit
  local h
  dt_scm_git branch deadbee origin/main
  h=$(dt_scm_git rev-parse deadbee)
  [ "${h:0:7}" != deadbee ]
  marker deadbee
  run guard
  assert_failure 1
  assert_output --partial 'not a commit of this repository'
}

@test "An export that is not in origin/main is refused: a repository with no origin/main cannot show that the export was pushed" {
  guard_world
  local h
  h=$(dt_scm_git rev-parse HEAD)
  dt_scm_git update-ref -d refs/remotes/origin/main
  marker "$h"
  run guard
  assert_failure 1
  assert_output --partial 'has no origin/main'
}

@test "A bad marker is refused: an empty file, a blank line, a second line, and a directory in place of the file" {
  guard_world
  mkdir -p -- "$wt/.state"
  : > "$wt/.state/export-commit"
  run guard
  assert_failure 1
  assert_output --partial 'is empty'
  printf '\n' > "$wt/.state/export-commit"
  run guard
  assert_failure 1
  assert_output --partial 'is empty'
  printf 'none\nnone\n' > "$wt/.state/export-commit"
  run guard
  assert_failure 1
  assert_output --partial 'more than one line'
  rm -f -- "$wt/.state/export-commit"
  mkdir -p -- "$wt/.state/export-commit"
  run guard
  assert_failure 1
  assert_output --partial 'is not a file'
}

@test "A forced removal does not skip the guard: WT_FORCE=1 changes nothing, with no marker, a bad one or a good one" {
  guard_world
  run guard WT_FORCE=1
  assert_failure 1
  assert_output --partial "$wt/.state/export-commit"
  marker hello
  run guard WT_FORCE=1
  assert_failure 1
  marker none
  run guard WT_FORCE=1
  assert_success
  rm -f -- "$wt/.state/export-commit"
  run guard WT_FORCE=0
  assert_failure 1
}

@test "A forced removal does not skip the guard: the script never reads WT_FORCE outside its comments" {
  run bash -c 'grep -v "^[[:space:]]*#" "$1" | grep -c WT_FORCE' _ "$HOOKS_SRC"
  assert_equal "$output" 0
}

@test "The marker is the worktree's own: the main checkout's marker and a sibling's do not count, and WT_PATH wins over the directory the hook runs in" {
  guard_world
  mkdir -p -- "$DT_SCM_CLONE/.state"
  printf 'none\n' > "$DT_SCM_CLONE/.state/export-commit"
  dt_scm_git worktree add -q -b feat/sibling "$DT_SCM_ROOT/sibling" origin/main
  mkdir -p -- "$DT_SCM_ROOT/sibling/.state"
  printf 'none\n' > "$DT_SCM_ROOT/sibling/.state/export-commit"
  run guard
  assert_failure 1
  # run in the main checkout, WT_PATH names the worktree: the worktree's marker is read
  run dt_scm_run -C "$DT_SCM_CLONE" "WT_PATH=$wt" bash "$hook" pre-remove
  assert_failure 1
  marker none
  run dt_scm_run -C "$DT_SCM_CLONE" "WT_PATH=$wt" bash "$hook" pre-remove
  assert_success
}

@test "The marker is the worktree's own: without WT_PATH the work tree that holds the current directory is the worktree, from a subdirectory too" {
  guard_world
  mkdir -p -- "$wt/sub/deeper"
  run dt_scm_run -C "$wt/sub/deeper" bash "$hook" pre-remove
  assert_failure 1
  assert_output --partial "$wt/.state/export-commit"
  marker none
  run dt_scm_run -C "$wt/sub/deeper" bash "$hook" pre-remove
  assert_success
}

@test "The marker is the worktree's own: no WT_PATH outside a git work tree, and a WT_PATH that is not a directory, are refused" {
  guard_world
  mkdir -p -- "$BATS_TEST_TMPDIR/plain"
  run dt_scm_run "GIT_CEILING_DIRECTORIES=$BATS_TEST_TMPDIR" -C "$BATS_TEST_TMPDIR/plain" bash "$hook" pre-remove
  assert_failure 1
  assert_output --partial 'WT_PATH is not set'
  run dt_scm_run "WT_PATH=$BATS_TEST_TMPDIR/missing" bash "$hook" pre-remove
  assert_failure 1
  assert_output --partial 'does not exist'
}

@test "A bad call is refused: no argument, an unknown hook and an extra argument exit 2 with a usage line, and nothing runs" {
  guard_world
  run dt_scm_run bash "$hook"
  assert_failure 2
  assert_output --partial 'usage: scripts/worktree-hooks.sh post-create|pre-remove'
  run dt_scm_run bash "$hook" frobnicate
  assert_failure 2
  run dt_scm_run bash "$hook" pre-remove extra
  assert_failure 2
  run dt_scm_run WT_SOURCE="$DT_SCM_CLONE" bash "$hook" post-create extra
  assert_failure 2
  [ ! -e "$hookdir/deps-calls" ]
}

# ---- post-create: the seeding world of tests/helpers/seed.sh (a scratch tree with a scratch deps.sh)

seed_world() {
  require_tool git
  dt_seed_setup "$BATS_TEST_TMPDIR/seed"
  src=$DT_SEED_SRC
  tree=$DT_SEED_TREE
  lib=$tree/tests/.lib
  seedhook=$tree/scripts/worktree-hooks.sh
}

head_of() { dt_seed_git -C "$1" rev-parse HEAD; }

@test "The hook seeds a new worktree: tests/.lib of the copy holds the pinned libraries, and the run made no network call" {
  seed_world
  local n
  run dt_seed_run "WT_SOURCE=$src" "$seedhook" post-create
  assert_success
  assert_line --regexp '^libone .*: seeded'
  assert_line --regexp '^libtwo .*: seeded'
  for n in libone libtwo; do
    assert_equal "$(head_of "$lib/$n")" "$(dt_seed_pin "$n")"
  done
  # git ran (so the probe was in the way), and nothing reached for a network
  [ -n "$(dt_seed_calls)" ]
  [ ! -e "$DT_SEED_NET" ]
}

@test "The hook seeds a new worktree: it finds tests/deps.sh beside itself, whatever directory it runs from" {
  seed_world
  mkdir -p -- "$BATS_TEST_TMPDIR/elsewhere"
  run dt_seed_run -C "$BATS_TEST_TMPDIR/elsewhere" "WT_SOURCE=$src" "$seedhook" post-create
  assert_success
  assert_line --regexp '^libone .*: seeded'
  assert_equal "$(head_of "$lib/libone")" "$(dt_seed_pin libone)"
  [ ! -e "$BATS_TEST_TMPDIR/elsewhere/tests" ]
}

@test "The hook seeds a new worktree: a source with one library seeds it, leaves the other and exits 0 so the creation goes on" {
  seed_world
  rm -rf -- "$src/tests/.lib/libone"
  run dt_seed_run "WT_SOURCE=$src" "$seedhook" post-create
  assert_success
  assert_line --regexp '^libone .*left'
  assert_line --regexp '^libtwo .*: seeded'
  assert_output --partial 'mise run test:deps'
}

@test "The hook seeds a new worktree: a WT_SOURCE that is not a directory is the usage error of tests/deps.sh, passed on as exit 1" {
  seed_world
  run dt_seed_run "WT_SOURCE=$BATS_TEST_TMPDIR/missing" "$seedhook" post-create
  assert_failure 1
  assert_output --partial 'is not a directory'
}

@test "post-create does nothing without WT_SOURCE: unset or empty, no output, no git call, no library" {
  seed_world
  run dt_seed_run "$seedhook" post-create
  assert_success
  assert_output ""
  run dt_seed_run WT_SOURCE= "$seedhook" post-create
  assert_success
  assert_output ""
  [ ! -e "$DT_SEED_LOG" ]
  [ ! -e "$DT_SEED_NET" ]
  assert_equal "$(find "$lib" -mindepth 1 | wc -l)" 0
}

# ---- the two tasks of mise.toml, and the whole chain through the real tasks of the harness

# stripped_mise_toml: this repository's mise.toml without its [tools] table (a run that installs tools needs a network)
stripped_mise_toml() {
  awk '/^\[tools\]$/ { skip = 1; next } /^\[/ { skip = 0 } !skip' "$DT_ROOT/mise.toml"
}

# chain_world: a scratch repository with this repository's tooling (the hook script, tests/deps.sh, a deps.txt of the
# synthetic libraries, mise.toml without its tools), whose main checkout holds the libraries
chain_world() {
  require_tool usage git jq mise
  dt_seed_setup "$BATS_TEST_TMPDIR/seed"
  dt_scm_setup "$BATS_TEST_TMPDIR/scm"
  mkdir -p -- "$DT_SCM_CLONE/scripts" "$DT_SCM_CLONE/tests"
  cp -- "$HOOKS_SRC" "$DT_SCM_CLONE/scripts/worktree-hooks.sh"
  cp -- "$DT_TESTS_DIR/deps.sh" "$DT_SCM_CLONE/tests/deps.sh"
  cp -- "$DT_SEED_TREE/tests/deps.txt" "$DT_SCM_CLONE/tests/deps.txt"
  chmod 0755 -- "$DT_SCM_CLONE/scripts/worktree-hooks.sh" "$DT_SCM_CLONE/tests/deps.sh"
  printf '.state/\ntests/.lib/\n' > "$DT_SCM_CLONE/.gitignore"
  cp -R -- "$DT_SEED_SRC/tests/.lib" "$DT_SCM_CLONE/tests/.lib"
  dt_scm_git add .gitignore scripts tests
  dt_scm_git commit -q -m 'the tooling'
  dt_scm_git push -q origin main 2> /dev/null
  dt_scm_project_toml "$(stripped_mise_toml)"
}

@test "The hooks are defined: mise tasks ls lists both hook tasks, and each calls scripts/worktree-hooks.sh" {
  chain_world
  run --separate-stderr dt_scm_run mise tasks ls --json
  assert_success
  assert_equal "$(jq -r '[.[] | select(.name | startswith("scm:worktree:hook:")) | .name] | sort | join(" ")' <<< "$output")" \
    'scm:worktree:hook:post-create scm:worktree:hook:pre-remove'
  assert_equal "$(jq -r '.[] | select(.name == "scm:worktree:hook:post-create") | .run | join(" ")' <<< "$output")" \
    'scripts/worktree-hooks.sh post-create'
  assert_equal "$(jq -r '.[] | select(.name == "scm:worktree:hook:pre-remove") | .run | join(" ")' <<< "$output")" \
    'scripts/worktree-hooks.sh pre-remove'
}

@test "The hooks are defined: the project sets the agent pattern chezmoi-{role} and no integration, placement or label setting" {
  chain_world
  run --separate-stderr dt_scm_run mise vars --json
  assert_success
  assert_equal "$(jq -r '.scm_agent_pattern' <<< "$output")" 'chezmoi-{role}'
  assert_equal "$(jq -r 'keys | join(" ")' <<< "$output")" 'scm_agent_pattern'
}

@test "The hook seeds a new worktree: scm:worktree:new runs the post-create task, and the new worktree holds the libraries at their pins" {
  chain_world
  local n
  run dt_scm_task scm:worktree:new feat/seeded --prefix demo
  assert_success
  assert_output --partial 'libone'
  assert_output --partial ': seeded'
  for n in libone libtwo; do
    assert_equal "$(dt_scm_git -C "$DT_SCM_ROOT/demo-seeded/tests/.lib/$n" rev-parse HEAD)" "$(dt_seed_pin "$n")"
  done
  # the libraries are ignored by git, so the new worktree is clean
  assert_equal "$(dt_scm_git -C "$DT_SCM_ROOT/demo-seeded" status --porcelain)" ""
}

@test "A worker is closed only after its session export: rm of a worktree with no marker is refused by the hook, none lets it through, WT_FORCE or --force changes nothing" {
  chain_world
  local wtp=$DT_SCM_ROOT/demo-closed
  run dt_scm_task scm:worktree:new feat/closed --prefix demo
  assert_success
  # --force passes the refusals of rm and sets WT_FORCE for the hooks: the guard still refuses, and nothing is removed
  run dt_scm_task scm:worktree:rm closed --force
  assert_failure
  assert_output --partial 'pre-remove: refusing to remove'
  assert_output --partial "$wtp/.state/export-commit"
  [ -d "$wtp" ]
  assert_equal "$(dt_scm_git -C "$DT_SCM_CLONE" branch --list feat/closed | wc -l)" 1
  mkdir -p -- "$wtp/.state"
  printf 'none\n' > "$wtp/.state/export-commit"
  run dt_scm_task scm:worktree:rm closed --force
  assert_success
  [ ! -e "$wtp" ]
}

@test "A worker is closed only after its session export: done of a merged worktree is stopped by the same hook, and a pushed export lets it through" {
  chain_world
  local wtp=$DT_SCM_ROOT/demo-merged h
  run dt_scm_task scm:worktree:new feat/merged --prefix demo
  assert_success
  dt_scm_commit "$wtp" merged.txt merged 'work of the worker' > /dev/null
  dt_scm_merge_into feat/merged main --push
  run dt_scm_task scm:worktree:done merged
  assert_failure
  assert_output --partial 'pre-remove: refusing to remove'
  [ -d "$wtp" ]
  # the export: a commit of the main checkout, pushed, whose hash the orchestrator writes
  h=$(pushed_commit)
  mkdir -p -- "$wtp/.state"
  printf '%s\n' "$h" > "$wtp/.state/export-commit"
  run dt_scm_task scm:worktree:done merged
  assert_success
  [ ! -e "$wtp" ]
}

# ---- static

@test "shellcheck: scripts/worktree-hooks.sh and tests/helpers/seed.sh are clean, and the script is bash with a first line that says so" {
  require_tool shellcheck
  assert_equal "$(head -n 1 "$HOOKS_SRC")" '#!/usr/bin/env bash'
  run bash -n "$HOOKS_SRC"
  assert_success
  run "$DT_TOOL_SHELLCHECK" -x "$HOOKS_SRC" "$DT_HELPERS_DIR/seed.sh"
  assert_success
  assert_output ""
}

@test "the script holds no e-mail address, no token-looking string and no absolute home path, and is executable" {
  run grep -nE -e '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' -e '(ghp|gho|ghs|github_pat)_[A-Za-z0-9_]{10,}' -e '/home/[a-z]|/Users/[A-Za-z]' "$HOOKS_SRC"
  assert_failure 1
  assert_output ""
  [ -x "$HOOKS_SRC" ]
}
