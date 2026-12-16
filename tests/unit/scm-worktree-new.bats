#!/usr/bin/env bats
# Proves the scenarios of the spec global-mise-tasks that concern the deployment and the creation of a worktree,
# on the tasks as they are (before the change unify-worktree-tasks rewrites them): "Tasks are listed", "Aliases
# resolve", "Nothing machine-specific", "Happy path", "Duplicate branch is refused", "Repository with its own
# worktree task" and "core.worktree is reported, not fixed". Each test name starts with the title of its scenario.
#
# The tasks run through tests/helpers/scm.sh: the real git, jq, mise and usage under `env -i`, in a scratch
# directory, with the fake herdr and the fake gh first on PATH. Every repository and path here is synthetic.

load ../helpers/bats/load

bats_require_minimum_version 1.5.0

setup() {
  require_tool usage git jq mise
  setup_scratch
  dt_scm_setup "$BATS_TEST_TMPDIR/scm"
}

@test "Tasks are listed: mise tasks ls --global names the helper's five tasks, from a directory with no project config" {
  run --separate-stderr dt_scm_run -C "$DT_SCM_HOME" mise tasks ls --global --json
  assert_success
  assert_equal "$(jq -r '[.[].name] | sort | join(" ")' <<< "$output")" \
    'agent:dispatch scm:worktree:done scm:worktree:ls scm:worktree:new scm:worktree:rm'
}

@test "Aliases resolve: scm:wt:ls prints the same table as scm:worktree:ls" {
  dt_scm_worktree feat/alias > /dev/null
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr
  assert_success
  local table=$output
  assert_line --partial 'feat/alias'
  run --separate-stderr dt_scm_task scm:wt:ls --no-pr
  assert_success
  assert_equal "$output" "$table"
  # the other three aliases resolve to their tasks too
  run --separate-stderr dt_scm_run mise tasks ls --global --json
  assert_success
  assert_equal "$(jq -r '[.[] | select(.name | startswith("scm:")) | .aliases[]] | sort | join(" ")' <<< "$output")" \
    'scm:wt:done scm:wt:ls scm:wt:new scm:wt:rm'
}

@test "Nothing machine-specific: the helper and the tasks hold neither the home directory nor the user name" {
  local home user needles=() lib tasks
  home=$(dt_real_home)
  user=$(id -un)
  lib=$(dt_source_file dot_config/mise/lib)
  tasks=$(dt_source_file dot_config/mise/tasks)
  [ -n "$home" ] && needles+=(-e "$home")
  # a user name of fewer than four characters would match words: the home directory path holds it anyway
  if [ "${#user}" -ge 4 ]; then needles+=(-e "$user"); fi
  [ "${#needles[@]}" -gt 0 ] || skip "no home directory or user name to look for"
  run grep -rnF "${needles[@]}" "$lib" "$tasks"
  assert_failure 1
  assert_output ""
}

@test "Happy path: new prints the worktree path, git lists it on its branch, and the start commit is recorded" {
  run --separate-stderr dt_scm_task scm:worktree:new feat/demo --prefix demo
  assert_success
  assert_equal "$output" "$DT_SCM_ROOT/demo-demo"
  run dt_scm_git worktree list --porcelain
  assert_success
  assert_line "worktree $DT_SCM_ROOT/demo-demo"
  assert_line "branch refs/heads/feat/demo"
  local gitdir
  gitdir=$(dt_scm_git -C "$DT_SCM_ROOT/demo-demo" rev-parse --absolute-git-dir)
  assert_equal "$(cat "$gitdir/scm-base")" "$(dt_scm_git rev-parse origin/main)"
  # a task that is not asked for herdr does not call it
  assert_not_exist "$DT_SCM_HERDR/calls.log"
}

@test "Duplicate branch is refused: the second new exits 1, names the branch, and adds no worktree" {
  run dt_scm_task scm:worktree:new feat/demo --prefix demo
  assert_success
  local before
  before=$(dt_scm_git worktree list | wc -l)
  run dt_scm_task scm:worktree:new feat/demo --prefix demo
  assert_failure 1
  assert_output --partial "branch 'feat/demo' already exists"
  assert_equal "$(dt_scm_git worktree list | wc -l)" "$before"
  assert_equal "$before" 2
}

@test "Repository with its own worktree task: new exits 1 and tells to use that task or pass --generic" {
  dt_scm_project_toml '[tasks."worktree:new"]
run = "true"'
  run dt_scm_task scm:worktree:new feat/other
  assert_failure 1
  assert_output --partial "worktree:new"
  assert_output --partial "--generic"
  assert_equal "$(dt_scm_git worktree list | wc -l)" 1
  assert_equal "$(dt_scm_git branch --list 'feat/other' | wc -l)" 0
  run dt_scm_task scm:worktree:new feat/other --generic
  assert_success
  assert_equal "$(dt_scm_git worktree list | wc -l)" 2
}

@test "core.worktree is reported, not fixed: new exits 3 with the incident, creates no branch, and the setting stays" {
  dt_scm_git config core.worktree /tmp
  run dt_scm_task scm:worktree:new feat/x
  assert_failure 3
  assert_output --partial 'INCIDENT: core.worktree'
  assert_equal "$(dt_scm_git --git-dir="$DT_SCM_CLONE/.git" branch --list 'feat/x' | wc -l)" 0
  assert_equal "$(dt_scm_git config --file .git/config --get core.worktree)" /tmp
  assert_not_exist "$DT_SCM_ROOT/clone-x"
  # without HERDR_ENV the incident is not announced to herdr
  assert_not_exist "$DT_SCM_HERDR/calls.log"
}

@test "core.worktree is reported, not fixed: with HERDR_ENV=1 the incident is also a herdr notification" {
  dt_scm_git config core.worktree /tmp
  run dt_scm_task HERDR_ENV=1 scm:worktree:new feat/x
  assert_failure 3
  assert_equal "$(dt_scm_calls | grep -c '^notification show INCIDENT: core.worktree ')" 1
  assert_equal "$(dt_scm_git config --file .git/config --get core.worktree)" /tmp
}

@test "the worktree directory is <root>/<prefix>-<stem>, the prefix coming from --prefix, WORKTREES_PREFIX, the scm_worktrees_prefix variable, then the origin repository name" {
  run --separate-stderr dt_scm_task scm:worktree:new feat/p1
  assert_success
  assert_equal "$output" "$DT_SCM_ROOT/origin-p1"
  dt_scm_project_var scm_worktrees_prefix '{repo}-var'
  run --separate-stderr dt_scm_task scm:worktree:new feat/p2
  assert_success
  assert_equal "$output" "$DT_SCM_ROOT/origin-var-p2"
  dt_scm_project_var scm_worktrees_prefix '{dir}'
  run --separate-stderr dt_scm_task scm:worktree:new feat/p3
  assert_success
  assert_equal "$output" "$DT_SCM_ROOT/clone-p3"
  run --separate-stderr dt_scm_task WORKTREES_PREFIX=fromenv scm:worktree:new feat/p4
  assert_success
  assert_equal "$output" "$DT_SCM_ROOT/fromenv-p4"
  run --separate-stderr dt_scm_task WORKTREES_PREFIX=fromenv scm:worktree:new feat/p5 --prefix fromflag
  assert_success
  assert_equal "$output" "$DT_SCM_ROOT/fromflag-p5"
}

@test "a global scm_worktrees_prefix is the default of every repository, and --path names the directory itself" {
  dt_scm_global_var scm_worktrees_prefix global
  run --separate-stderr dt_scm_task scm:worktree:new feat/g1
  assert_success
  assert_equal "$output" "$DT_SCM_ROOT/global-g1"
  run --separate-stderr dt_scm_task scm:worktree:new feat/g2 --path "$DT_SCM_DIR/elsewhere/g2"
  assert_success
  assert_equal "$output" "$DT_SCM_DIR/elsewhere/g2"
  assert_equal "$(dt_scm_git worktree list | grep -c 'elsewhere/g2')" 1
}

@test "new refuses a path that exists and a base that does not exist, creating nothing" {
  mkdir -p "$DT_SCM_ROOT/origin-taken"
  run dt_scm_task scm:worktree:new feat/taken
  assert_failure 1
  assert_output --partial "path '$DT_SCM_ROOT/origin-taken' already exists"
  assert_equal "$(dt_scm_git branch --list 'feat/taken' | wc -l)" 0
  run dt_scm_task scm:worktree:new feat/based --base origin/nowhere
  assert_failure 1
  assert_output --partial "base 'origin/nowhere' does not exist"
  assert_equal "$(dt_scm_git worktree list | wc -l)" 1
}

@test "new --base starts the branch from another ref, and fetches origin first for a base that starts with origin/" {
  dt_scm_git checkout -q -b scratch
  dt_scm_commit "$DT_SCM_CLONE" scratch.txt s "only on scratch"
  dt_scm_git checkout -q main
  run --separate-stderr dt_scm_task scm:worktree:new feat/from-scratch --base scratch
  assert_success
  assert_equal "$(dt_scm_git rev-parse feat/from-scratch)" "$(dt_scm_git rev-parse scratch)"
  # a commit that reaches origin after the clone is there for the next worktree
  dt_scm_commit "$DT_SCM_CLONE" later.txt l "later"
  dt_scm_git push -q origin main 2> /dev/null
  dt_scm_git reset -q --hard HEAD~1
  dt_scm_git update-ref -d refs/remotes/origin/main
  run --separate-stderr dt_scm_task scm:worktree:new feat/after-fetch
  assert_success
  assert_equal "$(dt_scm_git rev-parse feat/after-fetch)" "$(dt_scm_git ls-remote origin refs/heads/main | cut -f1)"
}
