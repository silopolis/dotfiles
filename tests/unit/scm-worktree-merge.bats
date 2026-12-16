#!/usr/bin/env bats
# Proves the scenarios of the spec global-mise-tasks about the merge test, the removal and the cleaning of worktrees,
# on the tasks as they are (before the change unify-worktree-tasks rewrites them): "Squash-merged branch", "Commits
# after the merge keep the branch", "No gh", "Dirty worktree is refused", "Remote branch is kept", "Fresh worktree
# survives --all-merged", "Merged worktree is cleaned by --all-merged" and "Explicit target without own commits".
# Each test name starts with the title of its scenario.
#
# A branch is merged in the scratch repository by git (fast-forward, or squash for the pull request cases), and the
# fake gh answers `pr list` from a fixture. The worktrees are made by the task `new`, prefix t: <root>/t-<stem>.

load ../helpers/bats/load

bats_require_minimum_version 1.5.0

setup() {
  require_tool usage git jq mise
  setup_scratch
  dt_scm_setup "$BATS_TEST_TMPDIR/scm"
}

# squash_merged STEM: a worktree branch feat/STEM with one commit, squash-merged into main and pushed; the fake gh
# reports a merged pull request whose head is the branch tip. Sets WT (the path) and TIP.
squash_merged() {
  WT=$(dt_scm_worktree "feat/$1")
  dt_scm_commit "$WT" "$1.txt" "$1" "add $1"
  TIP=$(dt_scm_git rev-parse "feat/$1")
  dt_scm_merge_into "feat/$1" main --squash --push
  dt_scm_gh_prs "[{\"number\":7,\"headRefOid\":\"$TIP\"}]"
}

@test "Squash-merged branch: done exits 0 and removes the worktree and its local branch, on a merged pull request" {
  squash_merged squashed
  run dt_scm_task scm:worktree:done squashed
  assert_success
  assert_output --partial 'pull request #7'
  assert_not_exist "$WT"
  assert_equal "$(dt_scm_git worktree list | wc -l)" 1
  assert_equal "$(dt_scm_git branch --list 'feat/squashed' | wc -l)" 0
  # the lookup asked for the branch, into main, merged
  grep -q -e 'pr list --head feat/squashed --base main --state merged' "$DT_SCM_GH_LOG"
}

@test "Commits after the merge keep the branch: a local commit after the merge makes done exit 1 and keeps the worktree" {
  squash_merged late
  dt_scm_commit "$WT" late-more.txt more "one more commit"
  run dt_scm_task scm:worktree:done late
  assert_failure 1
  assert_output --partial 'has no merged pull request with the same head'
  assert_exist "$WT"
  assert_equal "$(dt_scm_git worktree list | grep -c 't-late')" 1
  assert_equal "$(dt_scm_git branch --list 'feat/late' | wc -l)" 1
}

@test "No gh: with a gh that exits 1, done exits 1 and says that the pull request lookup was not available" {
  squash_merged nogh
  run dt_scm_task FAKE_GH_FAIL=1 scm:worktree:done nogh
  assert_failure 1
  assert_output --partial 'the pull request lookup was not available'
  assert_exist "$WT"
  assert_equal "$(dt_scm_git branch --list 'feat/nogh' | wc -l)" 1
}

@test "No gh: with no gh on PATH the same refusal holds" {
  squash_merged missing
  rm -- "$DT_SCM_BIN/gh"
  run dt_scm_task scm:worktree:done missing
  assert_failure 1
  assert_output --partial 'the pull request lookup was not available'
  assert_exist "$WT"
}

@test "Dirty worktree is refused: rm exits 1 on an untracked file and the worktree still exists" {
  local wt
  wt=$(dt_scm_worktree feat/dirty)
  printf 'x\n' > "$wt/untracked.txt"
  run dt_scm_task scm:worktree:rm dirty
  assert_failure 1
  assert_output --partial 'uncommitted or untracked files'
  assert_exist "$wt"
  assert_equal "$(dt_scm_git branch --list 'feat/dirty' | wc -l)" 1
  # a modified tracked file is just as dirty
  rm -- "$wt/untracked.txt"
  printf 'changed\n' > "$wt/file.txt"
  run dt_scm_task scm:worktree:rm dirty
  assert_failure 1
  assert_exist "$wt"
}

@test "Dirty worktree is refused: a clean one on an unmerged branch is refused too, and --force removes either" {
  local wt
  wt=$(dt_scm_worktree feat/unmerged)
  dt_scm_commit "$wt" unmerged.txt u "an unmerged commit"
  run dt_scm_task scm:worktree:rm unmerged
  assert_failure 1
  assert_output --partial 'not in origin/main'
  assert_exist "$wt"
  run dt_scm_task scm:worktree:rm unmerged --force
  assert_success
  assert_not_exist "$wt"
  assert_equal "$(dt_scm_git branch --list 'feat/unmerged' | wc -l)" 0
}

@test "Remote branch is kept: rm of a pushed and merged branch exits 0, deletes the local branch, and the remote keeps it" {
  local wt
  wt=$(dt_scm_worktree feat/pushed)
  dt_scm_commit "$wt" pushed.txt p "a pushed commit"
  dt_scm_git -C "$wt" push -q origin feat/pushed 2> /dev/null
  dt_scm_merge_into feat/pushed main --push
  run dt_scm_task scm:worktree:rm pushed
  assert_success
  assert_not_exist "$wt"
  assert_equal "$(dt_scm_git branch --list 'feat/pushed' | wc -l)" 0
  run dt_scm_git ls-remote --heads origin feat/pushed
  assert_success
  assert_output --partial 'refs/heads/feat/pushed'
}

@test "Fresh worktree survives --all-merged: it is skipped for having no commits of its own, and is still listed" {
  local wt
  wt=$(dt_scm_task scm:worktree:new feat/fresh --prefix t 2> /dev/null)
  run dt_scm_task scm:worktree:done --all-merged
  assert_success
  assert_output --partial "skip t-fresh: 'feat/fresh' has no commits of its own"
  assert_output --partial 'done: 0 cleaned, 1 skipped'
  assert_exist "$wt"
  assert_equal "$(dt_scm_git worktree list | grep -c 't-fresh')" 1
}

@test "Merged worktree is cleaned by --all-merged: a merged branch with a commit of its own is reported cleaned and gone" {
  local wt
  wt=$(dt_scm_worktree feat/merged)
  dt_scm_commit "$wt" merged.txt m "a merged commit"
  dt_scm_merge_into feat/merged main --push
  run dt_scm_task scm:worktree:done --all-merged
  assert_success
  assert_output --partial 't-merged: merged (in origin/main)'
  assert_output --partial 'done: 1 cleaned, 0 skipped'
  assert_not_exist "$wt"
  assert_equal "$(dt_scm_git branch --list 'feat/merged' | wc -l)" 0
}

@test "Merged worktree is cleaned by --all-merged: a dirty worktree and an unmerged branch are skipped with their reason" {
  local clean dirty
  clean=$(dt_scm_worktree feat/unmerged)
  dt_scm_commit "$clean" unmerged.txt u "an unmerged commit"
  dirty=$(dt_scm_worktree feat/dirty)
  dt_scm_commit "$dirty" dirty.txt d "a commit"
  dt_scm_merge_into feat/dirty main --push
  printf 'x\n' > "$dirty/untracked.txt"
  run dt_scm_task scm:worktree:done --all-merged
  assert_success
  assert_output --partial "skip t-dirty: uncommitted or untracked files"
  assert_output --partial "skip t-unmerged: 'feat/unmerged' is not in origin/main"
  assert_output --partial 'done: 0 cleaned, 2 skipped'
  assert_exist "$clean"
  assert_exist "$dirty"
}

@test "Explicit target without own commits: done on a fresh worktree exits 1 and names scm:worktree:rm" {
  local wt
  wt=$(dt_scm_task scm:worktree:new feat/fresh --prefix t 2> /dev/null)
  run dt_scm_task scm:worktree:done fresh
  assert_failure 1
  assert_output --partial 'scm:worktree:rm'
  assert_output --partial 'no commits of its own'
  assert_exist "$wt"
  assert_equal "$(dt_scm_git branch --list 'feat/fresh' | wc -l)" 1
}

@test "Explicit target without own commits: done refuses a target that matches no worktree, and --all-merged with a target" {
  run dt_scm_task scm:worktree:done nothing
  assert_failure 1
  assert_output --partial "no worktree matches 'nothing'"
  run dt_scm_task scm:worktree:done fresh --all-merged
  assert_failure 1
  assert_output --partial 'not both'
}
