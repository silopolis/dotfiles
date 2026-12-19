#!/usr/bin/env bats
# Proves the requirement "A merged branch can be kept under a rename" of the spec global-mise-tasks: the flag
# --keep-merged-as <pattern> of rm and done, else the mise var scm_keep_merged_as, keeps a merged branch under the name
# that {branch} and {stem} expand to, instead of deleting it. It applies only to a branch that the merge test accepts,
# the new name is checked before anything is removed, the rename runs after the worktree is removed and a failed one is
# a warning, and the remote branch is never touched.
#
# The world is the one of tests/helpers/scm.sh. The setting is committed on main before the worktrees are made (a worktree
# branch starts from origin/main, and main has to stay fast-forwardable); a merged branch is pushed, then merged into main
# by fast-forward and pushed.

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

# merged_branch STEM: a worktree t-STEM on feat/STEM with one commit of its own, pushed and merged into main by
# fast-forward and pushed; sets WT (the path)
merged_branch() {
  WT=$(dt_scm_worktree "feat/$1")
  dt_scm_commit "$WT" "$1.txt" "$1" "work of $1"
  dt_scm_git -C "$WT" push -q origin "feat/$1" 2> /dev/null
  dt_scm_merge_into "feat/$1" main --push
}

# gh_lookups: how many times the fake gh was asked for pull requests
gh_lookups() {
  { cat -- "$DT_SCM_GH_LOG" 2> /dev/null || true; } | grep -c 'pr list' || true
}

# branches: the local branches, one line, sorted
branches() {
  dt_scm_git for-each-ref --format='%(refname:short)' refs/heads | sort | tr '\n' ' '
}

@test "The project setting keeps the branch: done exits 0, the branch is kept as merged/feat/k and the remote branch stays" {
  dt_scm_project_var scm_keep_merged_as 'merged/{branch}'
  merged_branch k
  tip=$(dt_scm_git rev-parse feat/k)
  run dt_scm_task scm:worktree:done k
  assert_success
  assert_not_exist "$WT"
  assert_equal "$(dt_scm_git branch --list 'merged/feat/k' | wc -l)" 1
  assert_equal "$(dt_scm_git branch --list 'feat/k' | wc -l)" 0
  assert_equal "$(dt_scm_git rev-parse merged/feat/k)" "$tip"
  run dt_scm_git ls-remote --heads origin feat/k
  assert_success
  assert_output --partial 'refs/heads/feat/k'
}

@test "The project setting keeps the branch: the removal says that the branch is kept, and under which name" {
  dt_scm_project_var scm_keep_merged_as 'merged/{branch}'
  merged_branch say
  run dt_scm_task scm:worktree:rm say
  assert_success
  assert_output --partial "kept branch 'feat/say' as 'merged/feat/say'"
}

@test "The project setting keeps the branch: rm does the same, and without any setting the branch is deleted as before" {
  merged_branch plain
  run dt_scm_task scm:worktree:rm plain
  assert_success
  assert_equal "$(branches)" 'main '
  dt_scm_project_var scm_keep_merged_as 'merged/{branch}'
  merged_branch set
  run dt_scm_task scm:worktree:rm set
  assert_success
  assert_equal "$(branches)" 'main merged/feat/set '
}

@test "The flag wins: rm --keep-merged-as keeps the branch as kept-k and merged/feat/k does not exist" {
  dt_scm_project_var scm_keep_merged_as 'merged/{branch}'
  merged_branch k
  run dt_scm_task scm:worktree:rm k --keep-merged-as 'kept-{stem}'
  assert_success
  assert_equal "$(branches)" 'kept-k main '
}

@test "The flag wins: done passes the flag down to rm, and a flag works without any setting" {
  merged_branch d
  run dt_scm_task scm:worktree:done d --keep-merged-as 'kept-{stem}'
  assert_success
  assert_equal "$(branches)" 'kept-d main '
}

@test "The flag wins: an empty flag is the same as no flag, so the setting applies and, without one, the branch is deleted" {
  merged_branch e1
  run dt_scm_task scm:worktree:rm e1 --keep-merged-as ''
  assert_success
  assert_equal "$(branches)" 'main '
  dt_scm_project_var scm_keep_merged_as 'merged/{branch}'
  merged_branch e2
  run dt_scm_task scm:worktree:rm e2 --keep-merged-as ''
  assert_success
  assert_equal "$(branches)" 'main merged/feat/e2 '
}

@test "The flag wins: done --all-merged keeps every merged branch it cleans" {
  dt_scm_project_var scm_keep_merged_as 'merged/{branch}'
  merged_branch a1
  merged_branch a2
  run dt_scm_task scm:worktree:done --all-merged
  assert_success
  assert_output --partial 'done: 2 cleaned, 0 skipped'
  assert_equal "$(branches)" 'main merged/feat/a1 merged/feat/a2 '
}

@test "An unmerged branch is still deleted: rm --force of an unmerged branch drops it even with a setting" {
  dt_scm_project_var scm_keep_merged_as 'merged/{branch}'
  wt=$(dt_scm_worktree feat/u)
  dt_scm_commit "$wt" u.txt u "an unmerged commit"
  run dt_scm_task scm:worktree:rm u --force
  assert_success
  assert_equal "$(dt_scm_git branch --list 'feat/u' 'merged/feat/u' | wc -l)" 0
  assert_not_exist "$wt"
}

@test "An unmerged branch is still deleted: a forced removal of a merged branch with a dirty worktree keeps it" {
  dt_scm_project_var scm_keep_merged_as 'merged/{branch}'
  merged_branch f
  printf 'x\n' > "$WT/untracked.txt"
  run dt_scm_task scm:worktree:rm f --force
  assert_success
  assert_equal "$(branches)" 'main merged/feat/f '
}

@test "An unmerged branch is still deleted: the merge test runs once when a pattern is set, with or without --force, and not at all for a forced removal without a pattern" {
  wt=$(dt_scm_worktree feat/q)
  dt_scm_commit "$wt" q.txt q "work of q"
  tip=$(dt_scm_git rev-parse feat/q)
  dt_scm_gh_prs "[{\"number\":5,\"headRefOid\":\"$tip\"}]"
  # forced, no pattern: no lookup at all, the branch is deleted
  run dt_scm_task scm:worktree:rm q --force
  assert_success
  assert_equal "$(gh_lookups)" 0
  assert_equal "$(branches)" 'main '
  dt_scm_project_var scm_keep_merged_as 'merged/{branch}'
  # forced, a pattern: one lookup, a merged pull request, the branch is kept
  wt=$(dt_scm_worktree feat/q2)
  dt_scm_commit "$wt" q2.txt q2 "work of q2"
  tip=$(dt_scm_git rev-parse feat/q2)
  dt_scm_gh_prs "[{\"number\":6,\"headRefOid\":\"$tip\"}]"
  : > "$DT_SCM_GH_LOG"
  run dt_scm_task scm:worktree:rm q2 --force
  assert_success
  assert_equal "$(gh_lookups)" 1
  assert_equal "$(branches)" 'main merged/feat/q2 '
  # not forced, a pattern: still one lookup
  wt=$(dt_scm_worktree feat/q3)
  dt_scm_commit "$wt" q3.txt q3 "work of q3"
  tip=$(dt_scm_git rev-parse feat/q3)
  dt_scm_gh_prs "[{\"number\":7,\"headRefOid\":\"$tip\"}]"
  : > "$DT_SCM_GH_LOG"
  run dt_scm_task scm:worktree:rm q3
  assert_success
  assert_equal "$(gh_lookups)" 1
  assert_equal "$(branches)" 'main merged/feat/q2 merged/feat/q3 '
}

@test "A taken name refuses the removal: rm exits 1 naming merged/feat/k, and the worktree and feat/k still exist" {
  dt_scm_project_var scm_keep_merged_as 'merged/{branch}'
  merged_branch k
  dt_scm_git branch merged/feat/k main
  run dt_scm_task scm:worktree:rm k
  assert_failure 1
  assert_output --partial 'merged/feat/k'
  assert_exist "$WT"
  assert_equal "$(dt_scm_git branch --list 'feat/k' | wc -l)" 1
  # done refuses the same way
  run dt_scm_task scm:worktree:done k
  assert_failure 1
  assert_output --partial 'merged/feat/k'
  assert_exist "$WT"
}

@test "A taken name refuses the removal: before anything is closed or removed, and a forced removal is refused as well" {
  local pre=$BATS_TEST_TMPDIR/pre
  dt_scm_project_toml "$(printf '[vars]\nscm_keep_merged_as = '"'"'merged/{branch}'"'"'\n\n[tasks."scm:worktree:hook:pre-remove"]\nrun = '"'"'printf pre > "%s"'"'"'\n' "$pre")"
  WT=$(dt_scm_worktree feat/k --tab --workspace w1)
  dt_scm_commit "$WT" k.txt k "work of k"
  dt_scm_merge_into feat/k main --push
  dt_scm_git branch merged/feat/k main
  run dt_scm_task scm:worktree:rm k
  assert_failure 1
  assert_not_exist "$pre"
  assert_equal "$(dt_scm_calls | grep -c 'close')" 0
  run dt_scm_task scm:worktree:rm k --force
  assert_failure 1
  assert_not_exist "$pre"
  assert_equal "$(dt_scm_calls | grep -c 'close')" 0
  assert_exist "$WT"
}

@test "A taken name refuses the removal: done --all-merged skips that worktree, says so, and cleans the others" {
  dt_scm_project_var scm_keep_merged_as 'merged/{branch}'
  merged_branch t1
  taken=$WT
  merged_branch t2
  dt_scm_git branch merged/feat/t1 main
  run dt_scm_task scm:worktree:done --all-merged
  assert_success
  assert_output --partial 'skip t-t1: the removal was refused or failed'
  assert_output --partial 'done: 1 cleaned, 1 skipped'
  assert_exist "$taken"
  assert_not_exist "$WT"
  assert_equal "$(branches)" 'feat/t1 main merged/feat/t1 merged/feat/t2 '
}

@test "A directory conflict refuses the removal: a branch named merged blocks merged/feat/k, and rm exits 1 naming it" {
  dt_scm_project_var scm_keep_merged_as 'merged/{branch}'
  merged_branch k
  dt_scm_git branch merged main
  run dt_scm_task scm:worktree:rm k
  assert_failure 1
  assert_output --partial "'merged'"
  assert_exist "$WT"
  assert_equal "$(dt_scm_git branch --list 'feat/k' | wc -l)" 1
}

@test "A directory conflict refuses the removal: branches below the new name block it as well" {
  dt_scm_project_var scm_keep_merged_as 'merged'
  merged_branch k
  dt_scm_git branch merged/older main
  run dt_scm_task scm:worktree:rm k
  assert_failure 1
  assert_output --partial 'merged/'
  assert_exist "$WT"
}

@test "A bad name is refused: a name git refuses, and a placeholder that is not {branch} or {stem}, refuse the removal" {
  merged_branch k
  run dt_scm_task scm:worktree:rm k --keep-merged-as 'bad..{stem}'
  assert_failure 1
  assert_output --partial 'not a valid branch name'
  run dt_scm_task scm:worktree:rm k --keep-merged-as 'merged/{brnch}'
  assert_failure 1
  assert_output --partial 'placeholder'
  assert_exist "$WT"
  assert_equal "$(dt_scm_git branch --list 'feat/k' | wc -l)" 1
}

@test "The rename runs after the removal and a failed rename is a warning: the branch stays under its own name, never deleted" {
  # the post-remove hook runs after the check and before the removal: it takes the name that the rename needs
  dt_scm_project_toml "$(printf '[vars]\nscm_keep_merged_as = '"'"'merged/{branch}'"'"'\n\n[tasks."scm:worktree:hook:post-remove"]\nrun = '"'"'git branch merged/feat/k main'"'"'\n')"
  merged_branch k
  tip=$(dt_scm_git rev-parse feat/k)
  run dt_scm_task scm:worktree:rm k
  assert_success
  assert_output --partial "could not rename branch 'feat/k' to 'merged/feat/k'"
  assert_not_exist "$WT"
  assert_equal "$(dt_scm_git rev-parse feat/k)" "$tip"
  assert_equal "$(dt_scm_git rev-parse merged/feat/k)" "$(dt_scm_git rev-parse main)"
}

@test "The rename runs after the removal: the branch is still checked out in the worktree while pre-remove and post-remove run" {
  local log=$BATS_TEST_TMPDIR/log
  dt_scm_project_toml "$(printf '[vars]\nscm_keep_merged_as = '"'"'merged/{branch}'"'"'\n\n[tasks."scm:worktree:hook:post-remove"]\nrun = '"'"'git branch --show-current > "%s"'"'"'\n' "$log")"
  merged_branch k
  run dt_scm_task scm:worktree:rm k
  assert_success
  assert_equal "$(cat "$log")" feat/k
  assert_equal "$(branches)" 'main merged/feat/k '
}

@test "The remote branch is never touched: a kept branch leaves origin as it was, and the kept branch is a local one" {
  dt_scm_project_var scm_keep_merged_as 'merged/{branch}'
  merged_branch r
  before=$(dt_scm_git ls-remote --heads origin | sort)
  run dt_scm_task scm:worktree:done r
  assert_success
  assert_equal "$(dt_scm_git ls-remote --heads origin | sort)" "$before"
  assert_equal "$(dt_scm_git ls-remote --heads origin 'merged/*' | wc -l)" 0
}

@test "scm_kept_branch_name: {branch} and {stem} are expanded, and a branch without a slash has the whole name as its stem" {
  run helper scm_kept_branch_name "$DT_SCM_CLONE" feat/x 'merged/{branch}'
  assert_success
  assert_output merged/feat/x
  run helper scm_kept_branch_name "$DT_SCM_CLONE" feat/x/y 'kept-{stem}'
  assert_success
  assert_output kept-x-y
  run helper scm_kept_branch_name "$DT_SCM_CLONE" solo 'kept-{stem}'
  assert_success
  assert_output kept-solo
  run helper scm_kept_branch_name "$DT_SCM_CLONE" feat/x 'fixed'
  assert_success
  assert_output fixed
}

@test "scm_kept_branch_name: it refuses an existing branch, a directory conflict either way, an invalid name and a stray placeholder, printing the conflict" {
  dt_scm_git branch taken main
  dt_scm_git branch dir/leaf main
  run --separate-stderr helper scm_kept_branch_name "$DT_SCM_CLONE" feat/x 'taken'
  assert_failure 1
  assert_equal "$output" ''
  [[ $stderr == *"'taken'"* ]]
  run --separate-stderr helper scm_kept_branch_name "$DT_SCM_CLONE" feat/x 'dir/leaf/deeper'
  assert_failure 1
  [[ $stderr == *"'dir/leaf'"* ]]
  run --separate-stderr helper scm_kept_branch_name "$DT_SCM_CLONE" feat/x 'dir'
  assert_failure 1
  [[ $stderr == *"'dir'"* ]]
  run --separate-stderr helper scm_kept_branch_name "$DT_SCM_CLONE" feat/x 'bad..name'
  assert_failure 1
  [[ $stderr == *'not a valid branch name'* ]]
  run --separate-stderr helper scm_kept_branch_name "$DT_SCM_CLONE" feat/x '@{-1}'
  assert_failure 1
  run --separate-stderr helper scm_kept_branch_name "$DT_SCM_CLONE" feat/x 'merged/{foo}'
  assert_failure 1
  [[ $stderr == *'placeholder'* ]]
}

# An ampersand is a character of a branch name that git accepts. With bash 5.2 and later the pattern substitution of the
# shell replaces an ampersand of the replacement by the matched text, so a name that holds one was garbled before the
# replacements were quoted, and the removal refused it with a message about a placeholder.

@test "scm_kept_branch_name: an ampersand in the branch name stays an ampersand, in {branch} and in {stem}" {
  run --separate-stderr helper scm_kept_branch_name "$DT_SCM_CLONE" 'feat/a&b' 'merged/{branch}'
  assert_success
  assert_output 'merged/feat/a&b'
  run --separate-stderr helper scm_kept_branch_name "$DT_SCM_CLONE" 'feat/a&b' 'kept-{stem}'
  assert_success
  assert_output 'kept-a&b'
  run --separate-stderr helper scm_kept_branch_name "$DT_SCM_CLONE" 'feat/x&y/z&' '{stem}-{branch}'
  assert_success
  assert_output 'x&y-z&-feat/x&y/z&'
}

@test "scm_kept_branch_name: an ampersand in the pattern itself is text, and a branch name that holds a placeholder is not expanded again" {
  run --separate-stderr helper scm_kept_branch_name "$DT_SCM_CLONE" feat/ab 'k&{stem}'
  assert_success
  assert_output 'k&ab'
  # the branch is feat/{stem}x: its value must not be read as a placeholder again; the name holds braces and is refused
  run --separate-stderr helper scm_kept_branch_name "$DT_SCM_CLONE" 'feat/{stem}x' 'merged/{branch}'
  assert_failure 1
  [[ $stderr == *'placeholder'* || $stderr == *'not a valid'* ]]
}

@test "The project setting keeps the branch: a branch with an ampersand is kept under its own name, by rm and by done" {
  dt_scm_project_var scm_keep_merged_as 'merged/{branch}'
  merged_branch 'a&b'
  tip=$(dt_scm_git rev-parse 'feat/a&b')
  run dt_scm_task scm:worktree:rm 'a&b'
  assert_success
  assert_not_exist "$WT"
  assert_equal "$(dt_scm_git rev-parse 'merged/feat/a&b')" "$tip"
  assert_equal "$(dt_scm_git branch --list 'feat/a&b' | wc -l)" 0
  assert_output --partial "kept branch 'feat/a&b' as 'merged/feat/a&b'"
  merged_branch 'c&d'
  tip=$(dt_scm_git rev-parse 'feat/c&d')
  run dt_scm_task scm:worktree:done 'c&d' --keep-merged-as 'kept/{stem}'
  assert_success
  assert_equal "$(dt_scm_git rev-parse 'kept/c&d')" "$tip"
  assert_equal "$(dt_scm_git branch --list 'feat/c&d' | wc -l)" 0
}
