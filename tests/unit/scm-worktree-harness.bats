#!/usr/bin/env bats
# Proves the harness of the global tasks itself (tests/helpers/scm.sh), on the tasks as they are: that the real herdr
# and the real gh can never be reached, that nothing outside the test's directory is read or written, and that a
# worktree can be made and listed. It is the first file of the global tasks to read, because a close that reached
# the real herdr could close the workspaces and stop the agents of the user's session.
#
# The safety rests on four facts, each proved below: the tasks run under `env -i` with a PATH that holds one
# directory, whose herdr and gh are the fakes; the environment carries no HERDR_ name (the test process itself may:
# tests/run.sh hides only the secret-like names); every variable that names a place names one inside the test's
# directory; and the call log of the fake grows when a task calls herdr.

load ../helpers/bats/load

bats_require_minimum_version 1.5.0

setup() {
  require_tool usage git jq mise
  # What the user's herdr session exports, as synthetic values: the harness must not pass any of it on.
  export HERDR_ENV=1 HERDR_SOCKET_PATH=/nonexistent/herdr.sock HERDR_BIN_PATH=/nonexistent/herdr \
    HERDR_WORKSPACE_ID=w1 HERDR_TAB_ID=w1:t1 HERDR_PANE_ID=w1:p1
  setup_scratch
  dt_scm_setup "$BATS_TEST_TMPDIR/scm"
}

@test "the harness holds the fakes: herdr and gh resolve to them, from the one directory of PATH" {
  run dt_scm_run sh -c 'command -v herdr; command -v gh; printf "%s\n" "$PATH"'
  assert_success
  assert_line --index 0 "$DT_SCM_BIN/herdr"
  assert_line --index 1 "$DT_SCM_BIN/gh"
  assert_line --index 2 "$DT_SCM_BIN"
  assert_equal "$(readlink -f "$DT_SCM_BIN/herdr")" "$(readlink -f "$DT_HELPERS_DIR/fake-herdr")"
  assert_equal "$(readlink -f "$DT_SCM_BIN/gh")" "$(readlink -f "$DT_HELPERS_DIR/fake-gh")"
  # the directory holds no executable that is a herdr or a gh of the machine, and no file the tasks do not need
  local real
  for real in herdr gh; do
    [ "$(readlink -f "$DT_SCM_BIN/$real")" != "$(readlink -f "$(type -P -a "$real" | grep -v -F "$DT_SCM_BIN" | head -n 1)")" ]
  done
}

@test "no HERDR_ name is set in the harness, although the test process holds them" {
  # dt_scm_setup removed them from this process too: put them back to prove that the environment array does not pass them
  export HERDR_ENV=1 HERDR_SOCKET_PATH=/nonexistent/herdr.sock HERDR_BIN_PATH=/nonexistent/herdr
  run dt_scm_run env
  assert_success
  assert_equal "$(printf '%s\n' "$output" | cut -d= -f1 | grep -c '^HERDR' || true)" 0
  assert_equal "$(printf '%s\n' "$output" | grep -c -e nonexistent || true)" 0
}

@test "dt_scm_setup removes the HERDR_ variables of the test process itself" {
  assert_equal "$(env | cut -d= -f1 | grep -c '^HERDR_' || true)" 0
}

@test "the environment holds exactly the names of the harness, nothing of the caller's" {
  export SOME_CALLER_VARIABLE=1 EDITOR=ed
  run dt_scm_run env
  assert_success
  assert_equal "$(printf '%s\n' "$output" | cut -d= -f1 | sort | tr '\n' ' ')" \
    'FAKE_GH_LOG FAKE_GH_PRS FAKE_HERDR_DIR FAKE_HERDR_MAIN GIT_AUTHOR_EMAIL GIT_AUTHOR_NAME GIT_COMMITTER_EMAIL GIT_COMMITTER_NAME GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM HOME LANG MISE_CACHE_DIR MISE_CEILING_PATHS MISE_CONFIG_DIR MISE_DATA_DIR MISE_STATE_DIR PATH WORKTREES_ROOT '
}

@test "every place that the environment names is inside the test's directory, and mise reads no other configuration" {
  local line name value
  while IFS= read -r line; do
    name=${line%%=*}
    value=${line#*=}
    case $name in
      PATH) assert_equal "$value" "$DT_SCM_BIN" ;;
      GIT_CONFIG_GLOBAL) assert_equal "$value" /dev/null ;;
      FAKE_* | HOME | WORKTREES_ROOT | MISE_*) [[ $value == "$DT_SCM_DIR" || $value == "$DT_SCM_DIR"/* ]] || fail "$name names a place outside the test's directory" ;;
    esac
  done < <(dt_scm_run env)
  assert_equal "$DT_SCM_DIR" "$(cd "$DT_SCM_DIR" && pwd -P)"
  [[ $DT_SCM_DIR == "$BATS_TEST_TMPDIR"/* ]]
  dt_scm_project_var scm_worktrees_prefix demo
  dt_scm_global_var scm_integration_branch dev
  run dt_scm_run mise config ls --json
  assert_success
  assert_equal "$(jq -r '[.[].path | select(startswith("'"$DT_SCM_DIR"'/") | not)] | length' <<< "$output")" 0
  assert_equal "$(jq -r 'length' <<< "$output")" 2
}

@test "a task that calls herdr is answered by the fake, and the call log grows" {
  assert_not_exist "$DT_SCM_HERDR/calls.log"
  run dt_scm_task HERDR_ENV=1 scm:worktree:ls --no-pr
  assert_success
  assert_exist "$DT_SCM_HERDR/calls.log"
  assert_equal "$(grep -c '^agent list$' "$DT_SCM_HERDR/calls.log")" 1
  [[ $DT_SCM_HERDR == "$DT_SCM_DIR"/* ]]
  # a refusal of the fake would be a call the task must never make
  assert_not_exist "$DT_SCM_HERDR/refused.log"
}

@test "the fake refuses a close by --group and a worktree remove through the harness, and nothing else sees them" {
  run -1 dt_scm_herdr workspace close w1 --group
  run -1 dt_scm_herdr worktree remove --workspace w1
  assert_equal "$(grep -c -e '--group' -e 'worktree remove' "$DT_SCM_HERDR/calls.log")" 2
  assert_equal "$(wc -l < "$DT_SCM_HERDR/refused.log")" 2
  assert_equal "$(dt_scm_herdr workspace list | jq -r '.result.workspaces | length')" 1
}

@test "the harness starts with origin on main and dev, a clone on main, and the tasks copied without the executable_ prefix" {
  assert_equal "$(dt_scm_git -C "$DT_SCM_ORIGIN" branch --format='%(refname:short)' | sort | tr '\n' ' ')" 'dev main '
  assert_equal "$(dt_scm_git branch --show-current)" main
  assert_equal "$(dt_scm_git rev-parse origin/main)" "$(dt_scm_git rev-parse origin/dev)"
  assert_equal "$(dt_scm_git remote get-url origin)" "$DT_SCM_ORIGIN"
  local t
  for t in scm/worktree/new scm/worktree/rm scm/worktree/done scm/worktree/ls agent/dispatch; do
    [ -x "$DT_SCM_CONFIG/tasks/$t" ] || fail "the task $t is not copied or not executable"
    assert_equal "$(stat -c '%a' "$DT_SCM_CONFIG/tasks/$t")" 755
    run cmp "$DT_SCM_CONFIG/tasks/$t" "$(dt_source_file dot_config/mise/tasks/${t%/*}/executable_${t##*/})"
    assert_success
  done
  run cmp "$DT_SCM_CONFIG/lib/scm.sh" "$(dt_source_file dot_config/mise/lib/scm.sh)"
  assert_success
}

@test "a worktree is made by the task, the tasks list it, and it is gone with its branch after rm" {
  run --separate-stderr dt_scm_task scm:worktree:new feat/harness --prefix h
  assert_success
  assert_equal "$output" "$DT_SCM_ROOT/h-harness"
  assert_equal "$(dt_scm_git worktree list | grep -c 'h-harness')" 1
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(jq 'length' <<< "$output")" 2
  run dt_scm_task scm:worktree:rm harness
  assert_success
  assert_not_exist "$DT_SCM_ROOT/h-harness"
  assert_equal "$(dt_scm_git branch --list 'feat/harness' | wc -l)" 0
}

@test "nothing outside the test's directory is written: the real worktrees root, the real mise state and the real repository are as they were" {
  local real_home tag before_status before_trees tree_names
  real_home=$(dt_real_home)
  tag=dtscm$$$RANDOM
  before_status=$(git -C "$DT_ROOT" status --short 2> /dev/null || true)
  before_trees=$(git -C "$DT_ROOT" worktree list 2> /dev/null | grep -c "$tag" || true)
  dt_scm_project_var scm_worktrees_prefix "$tag"
  run dt_scm_task scm:worktree:new "feat/$tag"
  assert_success
  run dt_scm_task scm:worktree:ls --no-pr
  assert_success
  run dt_scm_task scm:worktree:rm "$tag"
  assert_success
  run dt_scm_task HERDR_ENV=1 scm:worktree:ls --no-pr
  assert_success
  # the real places a task could write: the worktrees root (its default is below the real home), the state of mise,
  # the configuration of mise and the repository that holds the suite
  tree_names=$(find "$real_home/Work/trees" -maxdepth 1 -name "*$tag*" 2> /dev/null | wc -l)
  assert_equal "$tree_names" 0
  assert_equal "$(find "$real_home/.local/state/mise" -lname "*$tag*" 2> /dev/null | wc -l)" 0
  assert_equal "$(grep -rl -F -e "$tag" "$real_home/.config/mise" "$real_home/.local/state/mise" 2> /dev/null | wc -l)" 0
  assert_equal "$(git -C "$DT_ROOT" status --short 2> /dev/null || true)" "$before_status"
  assert_equal "$(git -C "$DT_ROOT" worktree list 2> /dev/null | grep -c "$tag" || true)" "$before_trees"
  assert_equal "$(git -C "$DT_ROOT" branch --list "*$tag*" 2> /dev/null | wc -l)" 0
}

@test "the tasks are copied from DOTFILES_TEST_SOURCE, so that a mutant runs what it changed" {
  local src=$BATS_TEST_TMPDIR/src root=state
  mkdir -p "$src/$root/dot_config"
  printf '%s\n' "$root" > "$src/.chezmoiroot"
  cp -a "$(dt_source_file dot_config/mise)" "$src/$root/dot_config/mise"
  printf '\necho MUTANT-RAN\n' >> "$src/$root/dot_config/mise/tasks/scm/worktree/executable_ls"
  DOTFILES_TEST_SOURCE=$src dt_scm_setup "$BATS_TEST_TMPDIR/scm-mutant"
  run dt_scm_task scm:worktree:ls --no-pr
  assert_success
  assert_output --partial MUTANT-RAN
}

@test "a missing tool skips: a test file of the global tasks (this one, copied) run with a PATH that has no usage is skipped, naming usage" {
  require_tool bats
  local copy=$BATS_TEST_TMPDIR/suite dir p kept=() count
  dt_suite_copy "$copy"
  cp -- "$BATS_TEST_FILENAME" "$copy/tests/unit/scm-worktree-copy.bats"
  count=$(grep -c '^@test ' "$copy/tests/unit/scm-worktree-copy.bats")
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    [ -x "$p/usage" ] || kept+=("$p")
  done < <(printf '%s\n' "$PATH" | tr ':' '\n')
  dir=$(
    IFS=:
    printf '%s' "${kept[*]}"
  )
  run env -i PATH="$dir" HOME="$DT_HOME" DT_TOOL_BATS="$DT_TOOL_BATS" DOTFILES_TEST_TMPDIR="$BATS_TEST_TMPDIR" \
    DOTFILES_TEST_SOURCE="$DOTFILES_TEST_SOURCE" "$copy/tests/run.sh"
  assert_success
  assert_output --partial 'skip tool usage is not installed'
  assert_output --partial "tests: $count, failures: 0, skipped: $count"
}
