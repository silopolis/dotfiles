#!/usr/bin/env bats
# Proves the requirements "Project hooks" and "A forced removal tells the removal hooks" of the spec global-mise-tasks,
# the scenarios "A refusing pre-remove hook stops the removal" and "Order of the steps" (with the tab close and the
# workspace close of group 8) of "Removing a worktree", and "Forcing all merged is refused" of "Cleaning merged worktrees".
# The variables that the hooks receive are pinned exactly: group 4 of the change unify-worktree-tasks added WT_SOURCE to
# post-create, and WT_WORKSPACE, WT_AGENT and WT_FORCE to pre-remove and post-remove; group 8 fills WT_WORKSPACE and
# WT_AGENT (scm-worktree-close.bats proves them for an agent too).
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

@test "post-create hook runs inside the new worktree, with WT_PATH, WT_BRANCH, WT_NAME, WT_STEM, WT_REPO, WT_ENV_FILE and WT_SOURCE" {
  dt_scm_project_toml "$(hook_toml post-create)"
  run dt_scm_task scm:worktree:new feat/hooked --prefix demo
  assert_success
  assert_equal "$(grep -c '^WT_' "$out")" 7
  grep -q -x "WT_PATH=$DT_SCM_ROOT/demo-hooked" "$out"
  grep -q -x 'WT_BRANCH=feat/hooked' "$out"
  grep -q -x 'WT_NAME=demo-hooked' "$out"
  grep -q -x 'WT_STEM=hooked' "$out"
  grep -q -x 'WT_REPO=origin' "$out"
  grep -q '^WT_ENV_FILE=/' "$out"
  grep -q -x "WT_SOURCE=$DT_SCM_CLONE" "$out"
  assert_equal "$(tail -n 1 "$out")" "$DT_SCM_ROOT/demo-hooked"
}

@test "post-create knows the main checkout: WT_SOURCE is the main checkout, not the new worktree, also when new runs from a worktree" {
  dt_scm_project_toml "$(printf '[tasks."scm:worktree:hook:post-create"]\nrun = '"'"'printf %%s "$WT_SOURCE" > "%s"'"'"'\n' "$out")"
  run dt_scm_task scm:worktree:new feat/first --prefix demo
  assert_success
  assert_equal "$(cat "$out")" "$DT_SCM_CLONE"
  # run from inside a linked worktree, the source is still the main checkout
  rm -f -- "$out"
  run dt_scm_task -C "$DT_SCM_ROOT/demo-first" scm:worktree:new feat/second --prefix demo
  assert_success
  assert_equal "$(cat "$out")" "$DT_SCM_CLONE"
  [ "$(cat "$out")" != "$DT_SCM_ROOT/demo-second" ]
}

@test "post-create knows the main checkout: --help of new lists the hook variables, WT_SOURCE among them" {
  run dt_scm_task scm:worktree:new --help
  assert_success
  assert_output --partial 'WT_SOURCE'
  assert_output --partial 'WT_ENV_FILE'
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
  refute_output --partial 'hook'
  run dt_scm_task scm:worktree:rm plain
  assert_success
  refute_output --partial 'hook'
  assert_not_exist "$out"
}

@test "No hook defined: a project that defines only post-create does not trip over the missing pre-remove and post-remove" {
  dt_scm_project_toml "$(printf '[tasks."scm:worktree:hook:post-create"]\nrun = '"'"'true'"'"'\n')"
  dt_scm_worktree feat/some > /dev/null
  run dt_scm_task scm:worktree:rm some
  assert_success
  refute_output --partial 'hook'
  assert_not_exist "$DT_SCM_ROOT/t-some"
}

@test "the post-remove hook runs before the removal, inside the worktree, with its nine variables and no WT_FORCE" {
  dt_scm_project_toml "$(hook_toml post-remove)"
  dt_scm_worktree feat/gone demo > /dev/null
  run dt_scm_task scm:worktree:rm gone
  assert_success
  assert_equal "$(grep -c '^WT_' "$out")" 9
  grep -q -x "WT_PATH=$DT_SCM_ROOT/t-gone" "$out"
  grep -q -x 'WT_BRANCH=feat/gone' "$out"
  grep -q -x 'WT_NAME=t-gone' "$out"
  grep -q -x 'WT_STEM=gone' "$out"
  grep -q -x 'WT_REPO=origin' "$out"
  grep -q -x 'WT_REASON=rm' "$out"
  grep -q -x 'WT_TAB=' "$out"
  grep -q -x 'WT_WORKSPACE=' "$out"
  grep -q -x 'WT_AGENT=' "$out"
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

# dump_cmd FILE: a hook command that writes the sorted WT_ variables (names and values) to FILE, then the directory it runs in
dump_cmd() {
  printf 'env | grep "^WT_" | sort > "%s"; pwd -P >> "%s"' "$1" "$1"
}

# hooks_toml PRE_COMMAND POST_COMMAND: a mise.toml whose hooks pre-remove and post-remove run these shell commands
# (no single quote in a command: it sits in a TOML literal string)
hooks_toml() {
  printf '[tasks."scm:worktree:hook:pre-remove"]\nrun = '"'"'%s'"'"'\n\n[tasks."scm:worktree:hook:post-remove"]\nrun = '"'"'%s'"'"'\n' "$1" "$2"
}

# merged_worker STEM: a worktree t-STEM with a worker tab made by the fake herdr (new --tab: a worker tab in the primary
# workspace and a linked workspace), one commit of its own, merged into main and pushed. Sets WT (the path), TAB (the
# worker tab's id, as new recorded it) and WS (the linked workspace that the fake holds open on the path).
merged_worker() {
  WT=$(dt_scm_worktree "feat/$1" --tab --workspace w1)
  TAB=$(cat -- "$(dt_scm_git -C "$WT" rev-parse --absolute-git-dir)/herdr-tab")
  WS=$(dt_scm_herdr worktree list --cwd "$DT_SCM_CLONE" | jq -r --arg p "$WT" '.result.worktrees[] | select(.path == $p) | .open_workspace_id // empty')
  dt_scm_commit "$WT" "$1.txt" "$1" "work of $1"
  dt_scm_merge_into "feat/$1" main --push
}

# names_of FILE: the variable names of a dump, on one line
names_of() {
  grep '^WT_' "$1" | sed 's/=.*//' | tr '\n' ' '
}

@test "The removal hooks receive their variables: pre-remove and post-remove get the same nine, inside the worktree, and no WT_FORCE or WT_ENV_FILE" {
  # group 8 fills WT_WORKSPACE (the linked workspace that the worker has) and WT_AGENT (empty here: --tab starts no agent)
  local pre=$BATS_TEST_TMPDIR/pre post=$BATS_TEST_TMPDIR/post
  dt_scm_project_toml "$(hooks_toml "$(dump_cmd "$pre")" "$(dump_cmd "$post")")"
  merged_worker rv
  run dt_scm_task scm:worktree:rm rv
  assert_success
  local f
  for f in "$pre" "$post"; do
    assert_equal "$(names_of "$f")" 'WT_AGENT WT_BRANCH WT_NAME WT_PATH WT_REASON WT_REPO WT_STEM WT_TAB WT_WORKSPACE '
    grep -q -x "WT_PATH=$DT_SCM_ROOT/t-rv" "$f"
    grep -q -x 'WT_BRANCH=feat/rv' "$f"
    grep -q -x 'WT_NAME=t-rv' "$f"
    grep -q -x 'WT_STEM=rv' "$f"
    grep -q -x 'WT_REPO=origin' "$f"
    grep -q -x 'WT_REASON=rm' "$f"
    grep -q -x "WT_TAB=$TAB" "$f"
    [ -n "$WS" ]
    grep -q -x "WT_WORKSPACE=$WS" "$f"
    grep -q -x 'WT_AGENT=' "$f"
    assert_equal "$(tail -n 1 "$f")" "$DT_SCM_ROOT/t-rv"
  done
  assert_not_exist "$WT"
}

@test "The removal hooks receive their variables: done passes WT_REASON=done to both" {
  local pre=$BATS_TEST_TMPDIR/pre post=$BATS_TEST_TMPDIR/post
  dt_scm_project_toml "$(hooks_toml "$(dump_cmd "$pre")" "$(dump_cmd "$post")")"
  merged_worker dv
  run dt_scm_task scm:worktree:done dv
  assert_success
  grep -q -x 'WT_REASON=done' "$pre"
  grep -q -x 'WT_REASON=done' "$post"
  grep -q -x "WT_TAB=$TAB" "$pre"
}

@test "A refusing pre-remove hook stops the removal: rm exits 1 showing the hook's line, and nothing is closed or removed" {
  local post=$BATS_TEST_TMPDIR/post
  dt_scm_project_toml "$(hooks_toml 'echo "pre-remove says: export the session first" >&2; exit 1' "printf post > \"$post\"")"
  merged_worker stop
  run dt_scm_task scm:worktree:rm stop
  assert_failure 1
  assert_output --partial 'pre-remove says: export the session first'
  assert_output --partial 'pre-remove'
  assert_exist "$WT"
  assert_equal "$(dt_scm_git branch --list 'feat/stop' | wc -l)" 1
  assert_equal "$(dt_scm_git worktree list | grep -c 't-stop')" 1
  assert_equal "$(dt_scm_calls | grep -c 'close')" 0
  assert_not_exist "$post"
  # the worker tab and the record are still there
  assert_exist "$(dt_scm_git -C "$WT" rev-parse --absolute-git-dir)/herdr-tab"
}

@test "A refusing pre-remove hook stops the removal: --force does not lift the refusal, and done is stopped as well" {
  local post=$BATS_TEST_TMPDIR/post
  dt_scm_project_toml "$(hooks_toml 'echo "pre-remove says no" >&2; exit 1' "printf post > \"$post\"")"
  merged_worker stopf
  printf 'x\n' > "$WT/untracked.txt"
  run dt_scm_task scm:worktree:rm stopf --force
  assert_failure 1
  assert_output --partial 'pre-remove says no'
  assert_exist "$WT/untracked.txt"
  assert_equal "$(dt_scm_calls | grep -c 'close')" 0
  rm -f -- "$WT/untracked.txt"
  run dt_scm_task scm:worktree:done stopf
  assert_failure 1
  assert_output --partial 'pre-remove says no'
  assert_exist "$WT"
  assert_equal "$(dt_scm_git branch --list 'feat/stopf' | wc -l)" 1
  assert_equal "$(dt_scm_calls | grep -c 'close')" 0
  assert_not_exist "$post"
}

@test "A refusing pre-remove hook stops the removal: done --all-merged shows the hook's line and counts the worktree as skipped, not cleaned" {
  dt_scm_project_toml "$(hooks_toml 'echo "pre-remove says no" >&2; exit 1' 'true')"
  merged_worker allm
  run dt_scm_task scm:worktree:done --all-merged
  assert_success
  assert_output --partial 'pre-remove says no'
  assert_output --partial 'skip t-allm: the removal was refused or failed'
  assert_output --partial 'done: 0 cleaned, 1 skipped'
  assert_exist "$WT"
  assert_equal "$(dt_scm_calls | grep -c 'close')" 0
}

@test "Order of the steps: pre-remove runs first, then the tab close and the workspace close, then post-remove, hooks while the worktree and its branch still exist" {
  # the hooks append their names to the log of the fake herdr, so that one file holds the order of all four steps
  local log=$BATS_TEST_TMPDIR/order
  local probe='printf "%s %s %s\n" "$HOOK" "$(test -e "$WT_PATH/.git" && echo worktree-present || echo worktree-absent)" "$(git rev-parse --verify --quiet "refs/heads/$WT_BRANCH" > /dev/null && echo branch-present || echo branch-absent)" >> "'"$log"'"; echo "$HOOK" >> "'"$DT_SCM_HERDR"'/calls.log"'
  dt_scm_project_toml "$(hooks_toml "HOOK=pre-remove; $probe" "HOOK=post-remove; $probe")"
  merged_worker order
  run dt_scm_task scm:worktree:rm order
  assert_success
  assert_equal "$(cat "$log")" "$(printf 'pre-remove worktree-present branch-present\npost-remove worktree-present branch-present')"
  assert_equal "$(grep -E '^(pre-remove|post-remove|tab close|workspace close)' "$DT_SCM_HERDR/calls.log")" \
    "$(printf 'pre-remove\ntab close %s\nworkspace close %s\npost-remove' "$TAB" "$WS")"
  assert_not_exist "$WT"
  assert_equal "$(dt_scm_git branch --list 'feat/order' | wc -l)" 0
}

@test "Order of the steps: the refusals of rm come before pre-remove, so a dirty worktree and an unmerged branch never reach it" {
  local pre=$BATS_TEST_TMPDIR/pre
  dt_scm_project_toml "$(hooks_toml "$(dump_cmd "$pre")" 'true')"
  local dirty unmerged
  dirty=$(dt_scm_worktree feat/dirty)
  printf 'x\n' > "$dirty/untracked.txt"
  run dt_scm_task scm:worktree:rm dirty
  assert_failure 1
  assert_output --partial 'uncommitted or untracked files'
  unmerged=$(dt_scm_worktree feat/unmerged)
  dt_scm_commit "$unmerged" u.txt u "an unmerged commit"
  run dt_scm_task scm:worktree:rm unmerged
  assert_failure 1
  assert_output --partial 'not in origin/main'
  assert_not_exist "$pre"
  assert_exist "$dirty"
  assert_exist "$unmerged"
}

@test "Order of the steps: a worktree whose configuration is untrusted refuses before pre-remove, or skips both hooks with a warning under --force" {
  local pre=$BATS_TEST_TMPDIR/pre post=$BATS_TEST_TMPDIR/post
  dt_scm_project_toml "$(hooks_toml "printf pre > \"$pre\"" "printf post > \"$post\"")"
  local wt
  wt=$(dt_scm_worktree feat/untrusted)
  # a worktree of a trusted checkout stays trusted whatever `mise trust --untrust` says: ignoring is what makes it untrusted
  dt_scm_run mise trust --ignore "$wt" > /dev/null 2>&1
  run dt_scm_task scm:worktree:rm untrusted
  assert_failure 1
  assert_output --partial 'is not trusted'
  assert_output --partial '--force'
  assert_exist "$wt"
  assert_not_exist "$pre"
  run dt_scm_task scm:worktree:rm untrusted --force
  assert_success
  assert_output --partial 'is not trusted'
  assert_output --partial 'pre-remove'
  assert_output --partial 'post-remove'
  assert_not_exist "$pre"
  assert_not_exist "$post"
  assert_not_exist "$wt"
}

@test "A forced removal: rm --force on a dirty worktree gives WT_FORCE=1 to both removal hooks" {
  local pre=$BATS_TEST_TMPDIR/pre post=$BATS_TEST_TMPDIR/post
  dt_scm_project_toml "$(hooks_toml "printf %s \"\${WT_FORCE:-unset}\" > \"$pre\"" "printf %s \"\${WT_FORCE:-unset}\" > \"$post\"")"
  local wt
  wt=$(dt_scm_worktree feat/forced)
  printf 'x\n' > "$wt/untracked.txt"
  run dt_scm_task scm:worktree:rm forced --force
  assert_success
  assert_equal "$(cat "$pre")" 1
  assert_equal "$(cat "$post")" 1
  assert_not_exist "$wt"
}

@test "A normal removal: rm of a clean merged worktree leaves WT_FORCE unset in both removal hooks, whatever the caller's environment holds" {
  local pre=$BATS_TEST_TMPDIR/pre post=$BATS_TEST_TMPDIR/post
  dt_scm_project_toml "$(hooks_toml "printf %s \"\${WT_FORCE:-unset}\" > \"$pre\"" "printf %s \"\${WT_FORCE:-unset}\" > \"$post\"")"
  dt_scm_worktree feat/normal > /dev/null
  run dt_scm_task scm:worktree:rm normal
  assert_success
  assert_equal "$(cat "$pre")" unset
  assert_equal "$(cat "$post")" unset
  # a WT_FORCE exported by the caller (a hook of another removal, say) is not handed on
  dt_scm_worktree feat/inherit > /dev/null
  run dt_scm_task WT_FORCE=1 scm:worktree:rm inherit
  assert_success
  assert_equal "$(cat "$pre")" unset
  assert_equal "$(cat "$post")" unset
}

@test "A normal removal: post-create and incident hooks never get WT_FORCE either, whatever the caller's environment holds" {
  local created=$BATS_TEST_TMPDIR/created incident=$BATS_TEST_TMPDIR/incident
  dt_scm_project_toml "$(printf '[tasks."scm:worktree:hook:post-create"]\nrun = '"'"'printf %%s "${WT_FORCE:-unset}" > "%s"'"'"'\n\n[tasks."scm:worktree:hook:incident"]\nrun = '"'"'env | grep "^WT_" | sort > "%s"'"'"'\n' "$created" "$incident")"
  run dt_scm_task WT_FORCE=1 scm:worktree:new feat/created --prefix demo
  assert_success
  assert_equal "$(cat "$created")" unset
  dt_scm_git config core.worktree /tmp
  run dt_scm_task WT_FORCE=1 scm:worktree:rm created --force
  assert_failure 3
  assert_output --partial 'INCIDENT: core.worktree'
  assert_equal "$(names_of "$incident")" 'WT_INCIDENT WT_INCIDENT_VALUE WT_SOURCE '
}

@test "done --force: both hooks see WT_FORCE=1 on a dirty worktree and the post-remove hook sees WT_REASON=done" {
  local pre=$BATS_TEST_TMPDIR/pre post=$BATS_TEST_TMPDIR/post
  dt_scm_project_toml "$(hooks_toml "printf %s \"\${WT_FORCE:-unset}\" > \"$pre\"" "printf '%s %s' \"\${WT_FORCE:-unset}\" \"\$WT_REASON\" > \"$post\"" | sed "s/printf '%s %s'/printf %s-%s/")"
  local wt
  wt=$(dt_scm_worktree feat/shipforce)
  printf 'x\n' > "$wt/untracked.txt"
  run dt_scm_task scm:worktree:done shipforce --force
  assert_success
  assert_equal "$(cat "$pre")" 1
  assert_equal "$(cat "$post")" 1-done
  assert_not_exist "$wt"
}

@test "done --force: a done without --force leaves WT_FORCE unset" {
  local pre=$BATS_TEST_TMPDIR/pre post=$BATS_TEST_TMPDIR/post
  dt_scm_project_toml "$(hooks_toml "printf %s \"\${WT_FORCE:-unset}\" > \"$pre\"" "printf %s \"\${WT_FORCE:-unset}\" > \"$post\"")"
  merged_worker plain
  run dt_scm_task scm:worktree:done plain
  assert_success
  assert_equal "$(cat "$pre")" unset
  assert_equal "$(cat "$post")" unset
}

@test "Forcing all merged is refused: done --all-merged --force exits 1 naming both options, before any hook, and the worktree stays" {
  local pre=$BATS_TEST_TMPDIR/pre
  dt_scm_project_toml "$(hooks_toml "printf pre > \"$pre\"" 'true')"
  merged_worker forceall
  run dt_scm_task scm:worktree:done --all-merged --force
  assert_failure 1
  assert_output --partial '--all-merged'
  assert_output --partial '--force'
  assert_exist "$WT"
  assert_equal "$(dt_scm_git worktree list | grep -c 't-forceall')" 1
  assert_not_exist "$pre"
  assert_equal "$(dt_scm_calls | grep -c 'close')" 0
}

@test "Forcing all merged is refused: the help of --force says what it passes" {
  run dt_scm_task scm:worktree:rm --help
  assert_success
  assert_output --partial 'WT_FORCE'
  run dt_scm_task scm:worktree:done --help
  assert_success
  assert_output --partial 'WT_FORCE'
  assert_output --partial '--all-merged'
}
