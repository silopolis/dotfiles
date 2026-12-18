#!/usr/bin/env bats
# Proves the requirement "The integration ref comes from project settings" of the spec global-mise-tasks, the scenario
# "A base that does not exist" of "Creating a worktree" and the scenario "The proof names the ref" of "Merge test": the
# mise vars scm_integration_branch and scm_integration_local, read with scm_var (a project value wins over a global
# one), give the ref that new, scm_merged, done and rm use, and `new --base` still wins.
#
# The scenario "The default is main" is stated through the `against` key of `ls --json`, and `ls` is group 9 of the
# change: here the default is proved on the helper and on the base of `new`, and the `ls` form comes with group 9.
#
# The world is the one of tests/helpers/scm.sh: origin has main and dev at the same commit, the clone is on main with
# origin/main and origin/dev (and no local dev), the worktrees are made by the task new with the prefix t (<root>/t-<stem>).
# A project setting is a [vars] entry of the clone's mise.toml, committed on main and pushed.

load ../helpers/bats/load

bats_require_minimum_version 1.5.0

setup() {
  require_tool usage git jq mise
  setup_scratch
  dt_scm_setup "$BATS_TEST_TMPDIR/scm"
}

# helper FUNCTION [ARGS...]: a function of lib/scm.sh, run in the world of the harness, in the clone
helper() {
  dt_scm_run bash -c '. "$MISE_CONFIG_DIR/lib/scm.sh"; "$@"' _ "$@"
}

# dev_ahead: origin/dev one commit ahead of origin/main, and a local dev at origin/dev; the clone ends on main
dev_ahead() {
  dt_scm_git checkout -q -b dev origin/dev
  dt_scm_commit "$DT_SCM_CLONE" dev-only.txt dev "a commit on dev only"
  dt_scm_git push -q origin dev 2> /dev/null
  dt_scm_git checkout -q main
}

# dev_local_ahead: a local dev one commit ahead of origin/dev, not pushed; the clone ends on main
dev_local_ahead() {
  dt_scm_git checkout -q -b dev origin/dev
  dt_scm_commit "$DT_SCM_CLONE" dev-local.txt dev "a local commit on dev"
  dt_scm_git checkout -q main
}

# base_of WORKTREE: the start commit that the task new recorded
base_of() {
  cat -- "$(dt_scm_git -C "$1" rev-parse --absolute-git-dir)/scm-base"
}

@test "The default is main: with no setting the branch is main, the ref is origin/main and it is not local" {
  run helper scm_integration_branch "$DT_SCM_CLONE"
  assert_success
  assert_output main
  run helper scm_integration_ref "$DT_SCM_CLONE"
  assert_success
  assert_output origin/main
  run helper scm_integration_local "$DT_SCM_CLONE"
  assert_failure 1
}

@test "The default is main: a new worktree starts from origin/main" {
  dev_ahead
  wt=$(dt_scm_worktree feat/d)
  assert_equal "$(base_of "$wt")" "$(dt_scm_git rev-parse origin/main)"
  [ "$(base_of "$wt")" != "$(dt_scm_git rev-parse origin/dev)" ]
}

@test "The integration branch comes from a project setting: new starts from origin/dev, not origin/main" {
  dev_ahead
  dt_scm_project_var scm_integration_branch dev
  run helper scm_integration_ref "$DT_SCM_CLONE"
  assert_success
  assert_output origin/dev
  run --separate-stderr dt_scm_task scm:worktree:new feat/b --prefix t
  assert_success
  assert_equal "$(base_of "$output")" "$(dt_scm_git rev-parse origin/dev)"
  [ "$(base_of "$output")" != "$(dt_scm_git rev-parse origin/main)" ]
  assert_equal "$(dt_scm_git rev-parse feat/b)" "$(dt_scm_git rev-parse origin/dev)"
}

@test "The integration branch comes from a project setting: new fetches origin first, for a base that starts with origin/" {
  dt_scm_project_var scm_integration_branch dev
  # a commit that reaches origin/dev from another clone, after this clone last fetched
  dt_scm_run git clone -q "$DT_SCM_ORIGIN" "$DT_SCM_DIR/other" 2> /dev/null
  dt_scm_commit "$DT_SCM_DIR/other" late.txt late "late on dev"
  dt_scm_git -C "$DT_SCM_DIR/other" push -q origin HEAD:dev 2> /dev/null
  run --separate-stderr dt_scm_task scm:worktree:new feat/f --prefix t
  assert_success
  assert_equal "$(base_of "$output")" "$(dt_scm_git -C "$DT_SCM_DIR/other" rev-parse HEAD)"
}

@test "The flag still wins: --base origin/main starts from origin/main although the setting says dev" {
  dev_ahead
  dt_scm_project_var scm_integration_branch dev
  run --separate-stderr dt_scm_task scm:worktree:new feat/c --prefix t --base origin/main
  assert_success
  assert_equal "$(base_of "$output")" "$(dt_scm_git rev-parse origin/main)"
}

@test "A global setting is the default of every repository: the base is origin/dev, and a project setting of main wins over it" {
  dev_ahead
  dt_scm_global_var scm_integration_branch dev
  run --separate-stderr dt_scm_task scm:worktree:new feat/g --prefix t
  assert_success
  assert_equal "$(base_of "$output")" "$(dt_scm_git rev-parse origin/dev)"
  dt_scm_project_var scm_integration_branch main
  run --separate-stderr dt_scm_task scm:worktree:new feat/h --prefix t
  assert_success
  assert_equal "$(base_of "$output")" "$(dt_scm_git rev-parse origin/main)"
}

@test "A local integration branch: the base is the local dev, one commit ahead of origin/dev" {
  dev_local_ahead
  dt_scm_project_var scm_integration_branch dev
  dt_scm_project_var scm_integration_local true
  run helper scm_integration_ref "$DT_SCM_CLONE"
  assert_success
  assert_output dev
  run --separate-stderr dt_scm_task scm:worktree:new feat/l --prefix t
  assert_success
  assert_equal "$(base_of "$output")" "$(dt_scm_git rev-parse dev)"
  [ "$(base_of "$output")" != "$(dt_scm_git rev-parse origin/dev)" ]
}

@test "A local integration branch: scm_integration_local is true for true and 1 and for nothing else" {
  local v
  for v in true 1; do
    dt_scm_project_var scm_integration_local "$v"
    run helper scm_integration_local "$DT_SCM_CLONE"
    assert_success
  done
  for v in false 0 yes TRUE ''; do
    dt_scm_project_var scm_integration_local "$v"
    run helper scm_integration_local "$DT_SCM_CLONE"
    assert_failure 1
  done
}

@test "A local integration branch: a TOML boolean or number reads like the string" {
  dt_scm_project_toml '[vars]
scm_integration_branch = "dev"
scm_integration_local = true'
  run helper scm_integration_ref "$DT_SCM_CLONE"
  assert_success
  assert_output dev
  dt_scm_project_toml '[vars]
scm_integration_branch = "dev"
scm_integration_local = 1'
  run helper scm_integration_ref "$DT_SCM_CLONE"
  assert_success
  assert_output dev
  dt_scm_project_toml '[vars]
scm_integration_branch = "dev"
scm_integration_local = false'
  run helper scm_integration_ref "$DT_SCM_CLONE"
  assert_success
  assert_output origin/dev
}

@test "A local integration branch: new does not fetch origin, a base on origin is fetched first" {
  dev_local_ahead
  dt_scm_project_var scm_integration_branch dev
  dt_scm_project_var scm_integration_local true
  dt_scm_git remote set-url origin "$DT_SCM_DIR/gone.git"
  run dt_scm_task scm:worktree:new feat/nf --prefix t
  assert_success
  refute_output --partial 'could not fetch'
  run dt_scm_task scm:worktree:new feat/yf --prefix t --base origin/main
  assert_success
  assert_output --partial 'could not fetch origin; using the local origin/main'
}

@test "Merge proof against the integration branch: a branch merged into origin/dev only is cleaned and the proof names origin/dev" {
  dt_scm_project_var scm_integration_branch dev
  dev_ahead
  wt=$(dt_scm_worktree feat/m)
  dt_scm_commit "$wt" m.txt m "a commit of its own"
  dt_scm_merge_into feat/m dev --push
  run dt_scm_task scm:worktree:done m
  assert_success
  assert_output --partial 'merged (in origin/dev)'
  assert_not_exist "$wt"
}

@test "Merge proof against the integration branch: without the setting the same merge is not enough and the message names origin/main" {
  wt=$(dt_scm_worktree feat/m)
  dt_scm_commit "$wt" m.txt m "a commit of its own"
  dt_scm_merge_into feat/m dev --push
  run dt_scm_task scm:worktree:done m
  assert_failure 1
  assert_output --partial "branch 'feat/m' is not in origin/main"
  assert_exist "$wt"
  # rm says the same
  run dt_scm_task scm:worktree:rm m
  assert_failure 1
  assert_output --partial 'not in origin/main'
  assert_exist "$wt"
}

@test "Merge proof against the integration branch: rm and --all-merged name the ref in their refusals" {
  dt_scm_project_var scm_integration_branch dev
  dev_ahead
  wt=$(dt_scm_worktree feat/r)
  dt_scm_commit "$wt" r.txt r "a commit of its own"
  run dt_scm_task scm:worktree:rm r
  assert_failure 1
  assert_output --partial 'not in origin/dev'
  run dt_scm_task scm:worktree:done --all-merged
  assert_success
  assert_output --partial "skip t-r: 'feat/r' is not in origin/dev"
  assert_exist "$wt"
}

@test "Merge proof against the integration branch: rm also accepts a tip that is in the HEAD of the main checkout" {
  dt_scm_project_var scm_integration_branch dev
  dev_ahead
  wt=$(dt_scm_worktree feat/h)
  dt_scm_commit "$wt" h.txt h "a commit of its own"
  # merged into the local main, not pushed, not in origin/dev
  dt_scm_git merge -q --no-ff -m "merge feat/h" feat/h
  run dt_scm_task scm:worktree:rm h
  assert_success
  assert_not_exist "$wt"
  # the helper's proof for HEAD
  wt=$(dt_scm_worktree feat/h2)
  dt_scm_commit "$wt" h2.txt h2 "a commit of its own"
  dt_scm_git merge -q --no-ff -m "merge feat/h2" feat/h2
  run helper scm_merged "$DT_SCM_CLONE" feat/h2 HEAD
  assert_success
  assert_output 'in HEAD'
}

@test "A local merge is cleaned without a push: done exits 0, the proof names dev and origin/dev stays where it was" {
  dev_local_ahead
  dt_scm_project_var scm_integration_branch dev
  dt_scm_project_var scm_integration_local true
  wt=$(dt_scm_worktree feat/lm)
  dt_scm_commit "$wt" lm.txt lm "a commit of its own"
  dt_scm_merge_into feat/lm dev --no-ff
  remote_dev=$(dt_scm_git ls-remote origin refs/heads/dev | cut -f1)
  run dt_scm_task scm:worktree:done lm
  assert_success
  assert_output --partial 'merged (in dev)'
  assert_not_exist "$wt"
  assert_equal "$(dt_scm_git branch --list 'feat/lm' | wc -l)" 0
  assert_equal "$(dt_scm_git ls-remote origin refs/heads/dev | cut -f1)" "$remote_dev"
}

@test "A local merge is cleaned without a push: done does not fetch origin, a ref on origin is fetched first" {
  dev_local_ahead
  dt_scm_project_var scm_integration_branch dev
  dt_scm_project_var scm_integration_local true
  wt=$(dt_scm_worktree feat/nf)
  dt_scm_commit "$wt" nf.txt nf "a commit of its own"
  dt_scm_merge_into feat/nf dev --no-ff
  dt_scm_git remote set-url origin "$DT_SCM_DIR/gone.git"
  run dt_scm_task scm:worktree:done nf
  assert_success
  refute_output --partial 'could not fetch'
  # the same with the ref on origin: the fetch is tried, and its failure is a warning that names the ref
  dt_scm_git remote set-url origin "$DT_SCM_ORIGIN"
  dt_scm_project_var scm_integration_local false
  wt=$(dt_scm_worktree feat/yf)
  dt_scm_commit "$wt" yf.txt yf "a commit of its own"
  dt_scm_merge_into feat/yf dev --no-ff --push
  dt_scm_git remote set-url origin "$DT_SCM_DIR/gone.git"
  run dt_scm_task scm:worktree:done yf
  assert_success
  assert_output --partial 'could not fetch origin; checking against the local origin/dev'
}

@test "The pull request proof names the integration branch: gh is asked for --base dev and never for --base main" {
  dt_scm_project_var scm_integration_branch dev
  dev_ahead
  wt=$(dt_scm_worktree feat/pr)
  dt_scm_commit "$wt" pr.txt pr "a commit of its own"
  tip=$(dt_scm_git rev-parse feat/pr)
  dt_scm_gh_prs "[{\"number\":9,\"headRefOid\":\"$tip\"}]"
  run dt_scm_task scm:worktree:done pr
  assert_success
  assert_output --partial 'pull request #9'
  grep -qF -e 'pr list --head feat/pr --base dev --state merged' "$DT_SCM_GH_LOG"
  assert_equal "$(grep -cF -e '--base main' "$DT_SCM_GH_LOG" || true)" 0
}

@test "The pull request proof names the integration branch: a branch that is in neither ref is refused after asking for --base dev" {
  dt_scm_project_var scm_integration_branch dev
  dev_ahead
  wt=$(dt_scm_worktree feat/np)
  dt_scm_commit "$wt" np.txt np "a commit of its own"
  run dt_scm_task scm:worktree:done np
  assert_failure 1
  assert_output --partial "'feat/np' is not in origin/dev and has no merged pull request"
  grep -qF -e '--base dev' "$DT_SCM_GH_LOG"
  assert_equal "$(grep -cF -e '--base main' "$DT_SCM_GH_LOG" || true)" 0
  assert_exist "$wt"
}

@test "A missing integration ref is refused: done exits 1 naming origin/nope and the worktree is still listed" {
  wt=$(dt_scm_worktree feat/n)
  dt_scm_commit "$wt" n.txt n "a commit of its own"
  dt_scm_project_var scm_integration_branch nope
  run dt_scm_task scm:worktree:done n
  assert_failure 1
  assert_output --partial "the integration ref 'origin/nope' does not exist"
  assert_equal "$(dt_scm_git worktree list | grep -c 't-n')" 1
  run dt_scm_task scm:worktree:done --all-merged
  assert_failure 1
  assert_output --partial "'origin/nope' does not exist"
  assert_exist "$wt"
}

@test "A missing integration ref is refused: a local ref that does not exist is named without origin/" {
  wt=$(dt_scm_worktree feat/n)
  dt_scm_commit "$wt" n.txt n "a commit of its own"
  dt_scm_project_var scm_integration_branch nope
  dt_scm_project_var scm_integration_local true
  run dt_scm_task scm:worktree:done n
  assert_failure 1
  assert_output --partial "the integration ref 'nope' does not exist"
  refute_output --partial 'origin/nope'
  assert_exist "$wt"
}

@test "A bad branch name is refused: new exits 1 naming scm_integration_branch and creates nothing" {
  dt_scm_project_var scm_integration_branch 'bad..name'
  run dt_scm_task scm:worktree:new feat/x --prefix t
  assert_failure 1
  assert_output --partial 'scm_integration_branch'
  assert_output --partial 'bad..name'
  assert_equal "$(dt_scm_git branch --list 'feat/x' | wc -l)" 0
  assert_equal "$(dt_scm_git worktree list | wc -l)" 1
  assert_not_exist "$DT_SCM_ROOT/t-x"
}

@test "A bad branch name is refused: the flag still wins, so new --base starts the branch while the setting stays bad" {
  dt_scm_project_var scm_integration_branch 'bad..name'
  run --separate-stderr dt_scm_task scm:worktree:new feat/ok --prefix t --base origin/main
  assert_success
  assert_equal "$output" "$DT_SCM_ROOT/t-ok"
}

@test "A bad branch name is refused: done and rm name the variable and change nothing" {
  wt=$(dt_scm_worktree feat/y)
  dt_scm_commit "$wt" y.txt y "a commit of its own"
  dt_scm_project_var scm_integration_branch 'bad..name'
  run dt_scm_task scm:worktree:done y
  assert_failure 1
  assert_output --partial 'scm_integration_branch'
  assert_exist "$wt"
  run dt_scm_task scm:worktree:done --all-merged
  assert_failure 1
  assert_output --partial 'scm_integration_branch'
  run dt_scm_task scm:worktree:rm y
  assert_failure 1
  assert_output --partial 'scm_integration_branch'
  assert_exist "$wt"
  assert_equal "$(dt_scm_git branch --list 'feat/y' | wc -l)" 1
}

@test "A bad branch name is refused: rm --force reads no integration setting, so it still removes" {
  wt=$(dt_scm_worktree feat/z)
  dt_scm_project_var scm_integration_branch 'bad..name'
  run dt_scm_task scm:worktree:rm z --force
  assert_success
  assert_not_exist "$wt"
}

@test "A bad branch name is refused: the helper refuses what git check-ref-format refuses, and names the variable" {
  local v
  for v in 'bad..name' 'a b' '-x' 'x.lock' '@{-1}' '/x' 'x/' 'x~1' 'x^' 'x:y' 'x?'; do
    dt_scm_project_var scm_integration_branch "$v"
    run helper scm_integration_branch "$DT_SCM_CLONE"
    assert_failure 1
    assert_output --partial 'scm_integration_branch'
    run helper scm_integration_ref "$DT_SCM_CLONE"
    assert_failure 1
  done
  for v in dev release/1.0 feature/x-y_z main2; do
    dt_scm_project_var scm_integration_branch "$v"
    run helper scm_integration_branch "$DT_SCM_CLONE"
    assert_success
    assert_output "$v"
  done
}

@test "A base that does not exist: new --base origin/nope exits 1 naming the base and creates no branch" {
  run dt_scm_task scm:worktree:new feat/x --prefix t --base origin/nope
  assert_failure 1
  assert_output --partial "base 'origin/nope' does not exist"
  assert_equal "$(dt_scm_git branch --list 'feat/x' | wc -l)" 0
  assert_equal "$(dt_scm_git worktree list | wc -l)" 1
}

@test "A base that does not exist: the integration ref is checked too, a missing local dev is named" {
  dt_scm_project_var scm_integration_branch dev
  dt_scm_project_var scm_integration_local true
  run dt_scm_task scm:worktree:new feat/x --prefix t
  assert_failure 1
  assert_output --partial "base 'dev' does not exist"
  assert_equal "$(dt_scm_git branch --list 'feat/x' | wc -l)" 0
  dt_scm_project_var scm_integration_local false
  dt_scm_project_var scm_integration_branch nope
  run dt_scm_task scm:worktree:new feat/x --prefix t
  assert_failure 1
  assert_output --partial "base 'origin/nope' does not exist"
  assert_equal "$(dt_scm_git worktree list | wc -l)" 1
}

@test "The proof names the ref: a branch merged into main by fast-forward and pushed is cleaned with merged (in origin/main)" {
  wt=$(dt_scm_worktree feat/pf)
  dt_scm_commit "$wt" pf.txt pf "a commit of its own"
  dt_scm_merge_into feat/pf main --push
  run dt_scm_task scm:worktree:done pf
  assert_success
  assert_output --partial 'merged (in origin/main)'
  assert_not_exist "$wt"
}

@test "The proof names the ref: the helper prints in <ref> for an ancestor and pull request #N for a squash merge" {
  wt=$(dt_scm_worktree feat/pa)
  dt_scm_commit "$wt" pa.txt pa "a commit of its own"
  run helper scm_merged "$DT_SCM_CLONE" feat/pa
  assert_failure 1
  dt_scm_merge_into feat/pa main --push
  run helper scm_merged "$DT_SCM_CLONE" feat/pa
  assert_success
  assert_output 'in origin/main'
  run helper scm_merged "$DT_SCM_CLONE" feat/pa origin/dev
  assert_success
  assert_output 'in origin/main'
  wt=$(dt_scm_worktree feat/ps)
  dt_scm_commit "$wt" ps.txt ps "a commit of its own"
  tip=$(dt_scm_git rev-parse feat/ps)
  dt_scm_gh_prs "[{\"number\":12,\"headRefOid\":\"$tip\"}]"
  run helper scm_merged "$DT_SCM_CLONE" feat/ps
  assert_success
  assert_output 'pull request #12'
}
