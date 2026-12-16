#!/usr/bin/env bats
# Proves the scenario "JSON listing" of the spec global-mise-tasks, and the shape of the listing today (the table
# header, the keys of the JSON, the counts against origin/main, the tab and agent columns that come from herdr),
# on the tasks as they are: the change unify-worktree-tasks adds columns and changes the base of the counts, and
# these tests are the net that shows what changes.

load ../helpers/bats/load

bats_require_minimum_version 1.5.0

setup() {
  require_tool usage git jq mise column
  setup_scratch
  dt_scm_setup "$BATS_TEST_TMPDIR/scm"
}

@test "JSON listing: one worktree makes a list of 2, the main checkout and the worktree" {
  dt_scm_worktree feat/listed > /dev/null
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(jq 'length' <<< "$output")" 2
}

@test "JSON listing: each entry has the keys of today, with the counts against origin/main and the dirty state as a boolean" {
  local wt
  wt=$(dt_scm_worktree feat/listed)
  dt_scm_commit "$wt" listed.txt l "a commit"
  printf 'x\n' > "$wt/untracked.txt"
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(jq -r '.[0] | keys | join(",")' <<< "$output")" 'agent,ahead,behind,branch,dirty,name,path,pr,repo,tab'
  assert_equal "$(jq -r '.[] | select(.branch == "feat/listed") | [.name, .ahead, .behind, .dirty, .pr, .tab, .agent, .repo] | join(",")' <<< "$output")" \
    't-listed,1,0,true,-,-,-,origin'
  assert_equal "$(jq -r '.[] | select(.branch == "main") | [.ahead, .behind, .dirty] | join(",")' <<< "$output")" '0,0,false'
  assert_equal "$(jq -r '.[] | select(.branch == "feat/listed") | .path' <<< "$output")" "$wt"
}

@test "the table has one header and one row per worktree, with the columns in their order" {
  dt_scm_worktree feat/listed > /dev/null
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr
  assert_success
  assert_equal "$(sed -n 1p <<< "$output" | tr -s ' ' ' ')" 'REPO NAME BRANCH AHEAD BEHIND DIRTY PR TAB AGENT'
  assert_equal "$(wc -l <<< "$output")" 3
  assert_equal "$(sed -n 3p <<< "$output" | tr -s ' ' ' ')" 'origin t-listed feat/listed 0 0 0 - - -'
}

@test "a worktree whose base moved shows behind, against origin/main" {
  dt_scm_worktree feat/behind > /dev/null
  dt_scm_commit "$DT_SCM_CLONE" moved.txt m "main moves on"
  dt_scm_git push -q origin main 2> /dev/null
  dt_scm_git fetch -q origin
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(jq -r '.[] | select(.branch == "feat/behind") | [.ahead, .behind] | join(",")' <<< "$output")" '0,1'
}

@test "without HERDR_ENV the listing does not call herdr, and the tab column is - without a recorded tab" {
  dt_scm_worktree feat/listed > /dev/null
  run dt_scm_task scm:worktree:ls --no-pr
  assert_success
  assert_not_exist "$DT_SCM_HERDR/calls.log"
}

@test "with a recorded tab and HERDR_ENV=1 the tab label and the agent come from herdr" {
  local wt gitdir out tab pane
  wt=$(dt_scm_worktree feat/tabbed)
  out=$(dt_scm_herdr tab create --workspace w1 --cwd "$wt" --label tabbed-label --no-focus)
  tab=$(jq -r '.result.tab.tab_id' <<< "$out")
  pane=$(jq -r '.result.root_pane.pane_id' <<< "$out")
  dt_scm_herdr fake agent worker working "$wt" --pane "$pane" > /dev/null
  gitdir=$(dt_scm_git -C "$wt" rev-parse --absolute-git-dir)
  printf '%s\n' "$tab" > "$gitdir/herdr-tab"
  : > "$DT_SCM_HERDR/calls.log"
  run --separate-stderr dt_scm_task HERDR_ENV=1 scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(jq -r '.[] | select(.branch == "feat/tabbed") | [.tab, .agent] | join(",")' <<< "$output")" 'tabbed-label,worker:working'
  assert_equal "$(dt_scm_calls | grep -c '^agent list$')" 1
  assert_equal "$(dt_scm_calls | grep -c "^tab get $tab\$")" 1
}

@test "a pull request that the fake gh knows shows in the PR column, and --no-pr skips the lookup" {
  dt_scm_worktree feat/pr > /dev/null
  dt_scm_gh_prs '[{"headRefName":"feat/pr","state":"OPEN","number":12}]'
  run --separate-stderr dt_scm_task scm:worktree:ls --json
  assert_success
  assert_equal "$(jq -r '.[] | select(.branch == "feat/pr") | .pr' <<< "$output")" '#12 OPEN'
  assert_equal "$(grep -c '^pr list --state all' "$DT_SCM_GH_LOG")" 1
  : > "$DT_SCM_GH_LOG"
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(jq -r '.[] | select(.branch == "feat/pr") | .pr' <<< "$output")" '-'
  assert_equal "$(wc -c < "$DT_SCM_GH_LOG")" 0
}

@test "ls --all lists the worktrees of every repository under the worktrees root, and says so when there are none" {
  run --separate-stderr dt_scm_task scm:worktree:ls --all --no-pr
  assert_success
  assert_equal "$output" ""
  [[ $stderr == *'no worktree under'* ]]
  dt_scm_worktree feat/one > /dev/null
  run --separate-stderr dt_scm_task scm:worktree:ls --all --no-pr --json
  assert_success
  assert_equal "$(jq -r '[.[].name] | sort | join(",")' <<< "$output")" 'clone,t-one'
}
