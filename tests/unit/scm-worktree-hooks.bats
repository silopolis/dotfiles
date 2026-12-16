#!/usr/bin/env bats
# Proves the scenario "post-create hook runs" of the spec global-mise-tasks, and the variables that the project
# hooks receive today, on the tasks as they are: the later groups of the change unify-worktree-tasks add variables
# (WT_SOURCE, WT_TAB, WT_WORKSPACE, WT_AGENT, WT_FORCE), and these tests are the net that shows what changes.
#
# A hook is a mise task of the scratch repository's mise.toml, committed on main, pushed and trusted; it writes
# what it sees into a file of the test's directory.

load ../helpers/bats/load

bats_require_minimum_version 1.5.0

setup() {
  require_tool usage git jq mise
  setup_scratch
  dt_scm_setup "$BATS_TEST_TMPDIR/scm"
  out=$BATS_TEST_TMPDIR/hook-out
}

# hook_toml HOOK: a mise.toml whose hook task HOOK writes the names and values of its WT_ variables to $out
hook_toml() {
  printf '[tasks."scm:worktree:hook:%s"]\nrun = '"'"'env | grep "^WT_" | sort > "%s"; pwd -P >> "%s"'"'"'\n' "$1" "$out" "$out"
}

@test "post-create hook runs: the hook writes WT_STEM into a file of the test" {
  dt_scm_project_toml "$(printf '[tasks."scm:worktree:hook:post-create"]\nrun = '"'"'printf %%s "$WT_STEM" > "%s"'"'"'\n' "$out")"
  run dt_scm_task scm:worktree:new feat/hooked --prefix demo
  assert_success
  assert_equal "$(cat "$out")" hooked
}

@test "post-create hook runs inside the new worktree, with WT_PATH, WT_BRANCH, WT_NAME, WT_STEM, WT_REPO and WT_ENV_FILE" {
  dt_scm_project_toml "$(hook_toml post-create)"
  run dt_scm_task scm:worktree:new feat/hooked --prefix demo
  assert_success
  assert_equal "$(grep -c '^WT_' "$out")" 6
  grep -q -x "WT_PATH=$DT_SCM_ROOT/demo-hooked" "$out"
  grep -q -x 'WT_BRANCH=feat/hooked' "$out"
  grep -q -x 'WT_NAME=demo-hooked' "$out"
  grep -q -x 'WT_STEM=hooked' "$out"
  grep -q -x 'WT_REPO=origin' "$out"
  grep -q '^WT_ENV_FILE=/' "$out"
  assert_equal "$(tail -n 1 "$out")" "$DT_SCM_ROOT/demo-hooked"
}

@test "post-create hook runs: a --env pair reaches the hook, and a failing hook leaves the worktree and says how to remove it" {
  dt_scm_project_toml "$(printf '[tasks."scm:worktree:hook:post-create"]\nrun = '"'"'printf %%s "$MARK" > "%s"; exit 3'"'"'\n' "$out")"
  run dt_scm_task scm:worktree:new feat/hooked --prefix demo --env MARK=seen
  assert_failure 1
  assert_equal "$(cat "$out")" seen
  assert_output --partial 'post-create hook failed'
  assert_output --partial 'scm:worktree:rm hooked --force'
  assert_exist "$DT_SCM_ROOT/demo-hooked"
}

@test "No hook defined: new and rm do nothing more when the project defines no hook" {
  run dt_scm_task scm:worktree:new feat/plain --prefix demo
  assert_success
  run dt_scm_task scm:worktree:rm plain
  assert_success
  assert_not_exist "$out"
}

@test "the post-remove hook runs before the removal, inside the worktree, with the variables of rm today" {
  dt_scm_project_toml "$(hook_toml post-remove)"
  dt_scm_worktree feat/gone demo > /dev/null
  run dt_scm_task scm:worktree:rm gone
  assert_success
  assert_equal "$(grep -c '^WT_' "$out")" 7
  grep -q -x "WT_PATH=$DT_SCM_ROOT/t-gone" "$out"
  grep -q -x 'WT_BRANCH=feat/gone' "$out"
  grep -q -x 'WT_NAME=t-gone' "$out"
  grep -q -x 'WT_STEM=gone' "$out"
  grep -q -x 'WT_REPO=origin' "$out"
  grep -q -x 'WT_REASON=rm' "$out"
  grep -q -x 'WT_TAB=' "$out"
  assert_equal "$(tail -n 1 "$out")" "$DT_SCM_ROOT/t-gone"
  assert_not_exist "$DT_SCM_ROOT/t-gone"
}

@test "the post-remove hook of done gets WT_REASON=done" {
  dt_scm_project_toml "$(hook_toml post-remove)"
  local wt
  wt=$(dt_scm_worktree feat/shipped)
  dt_scm_commit "$wt" shipped.txt shipped > /dev/null
  dt_scm_merge_into feat/shipped main --push
  run dt_scm_task scm:worktree:done shipped
  assert_success
  grep -q -x 'WT_REASON=done' "$out"
}
