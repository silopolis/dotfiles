#!/usr/bin/env bats
# Proves the requirement "Listing worktrees" of the spec global-mise-tasks (the scenarios "JSON listing", "Columns keep
# their order", "Counts follow the integration ref" and "A worker is listed") and the scenario "The default is main" of
# "The integration ref comes from project settings", which is stated through `ls --json` (`against`).
# The table has the columns of before and then WORKSPACE and AGAINST; the counts are taken against the integration ref
# of each repository; TAB, AGENT and WORKSPACE come from herdr when it is on PATH (one snapshot of reads for the whole
# listing, never one call per worktree), `-` when herdr is not there or the worktree has none, and `?` when a read of
# herdr failed (a lookup that failed is not an empty one). The listing never writes to herdr.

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

@test "JSON listing: each entry has the keys of before and workspace and against, with the counts against origin/main and the dirty state as a boolean" {
  local wt
  wt=$(dt_scm_worktree feat/listed)
  dt_scm_commit "$wt" listed.txt l "a commit"
  printf 'x\n' > "$wt/untracked.txt"
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(jq -r '.[0] | keys | join(",")' <<< "$output")" 'against,agent,ahead,behind,branch,dirty,name,path,pr,repo,tab,workspace'
  assert_equal "$(jq -r '.[] | select(.branch == "feat/listed") | [.name, .ahead, .behind, .dirty, .pr, .tab, .agent, .repo, .workspace, .against] | join(",")' <<< "$output")" \
    't-listed,1,0,true,-,-,-,origin,-,origin/main'
  assert_equal "$(jq -r '.[] | select(.branch == "main") | [.ahead, .behind, .dirty] | join(",")' <<< "$output")" '0,0,false'
  assert_equal "$(jq -r '.[] | select(.branch == "feat/listed") | .path' <<< "$output")" "$wt"
}

@test "Columns keep their order: the first line is REPO NAME BRANCH AHEAD BEHIND DIRTY PR TAB AGENT WORKSPACE AGAINST, and one row per worktree follows" {
  dt_scm_worktree feat/listed > /dev/null
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr
  assert_success
  assert_equal "$(sed -n 1p <<< "$output" | tr -s ' ' ' ')" 'REPO NAME BRANCH AHEAD BEHIND DIRTY PR TAB AGENT WORKSPACE AGAINST'
  assert_equal "$(wc -l <<< "$output")" 3
  assert_equal "$(sed -n 3p <<< "$output" | tr -s ' ' ' ')" 'origin t-listed feat/listed 0 0 0 - - - - origin/main'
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

@test "A worker is listed: without herdr on PATH the listing calls nothing, and TAB, AGENT and WORKSPACE are -, whatever HERDR_ENV says" {
  dt_scm_worktree feat/listed --open > /dev/null
  rm -f -- "$DT_SCM_BIN/herdr"
  : > "$DT_SCM_HERDR/calls.log"
  run --separate-stderr dt_scm_task HERDR_ENV=1 scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(jq -r '.[] | select(.branch == "feat/listed") | [.tab, .agent, .workspace] | join(",")' <<< "$output")" '-,-,-'
  assert_equal "$(wc -c < "$DT_SCM_HERDR/calls.log")" 0
}

@test "A worker is listed: a worktree that has only a stored tab shows the tab label and the agent of that tab, as before, from one snapshot" {
  local wt gitdir out tab pane
  wt=$(dt_scm_worktree feat/tabbed)
  out=$(dt_scm_herdr tab create --workspace w1 --cwd "$wt" --label tabbed-label --no-focus)
  tab=$(jq -r '.result.tab.tab_id' <<< "$out")
  pane=$(jq -r '.result.root_pane.pane_id' <<< "$out")
  dt_scm_herdr fake agent worker working "$wt" --pane "$pane" > /dev/null
  gitdir=$(dt_scm_git -C "$wt" rev-parse --absolute-git-dir)
  printf '%s\n' "$tab" > "$gitdir/herdr-tab"
  : > "$DT_SCM_HERDR/calls.log"
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(jq -r '.[] | select(.branch == "feat/tabbed") | [.tab, .agent, .workspace] | join(",")' <<< "$output")" 'tabbed-label,worker:working,-'
  assert_equal "$(dt_scm_calls | grep -c '^agent list$')" 1
  assert_equal "$(dt_scm_calls | grep -c '^tab list$')" 1
  assert_equal "$(dt_scm_calls | grep -c '^pane list$')" 1
  assert_equal "$(dt_scm_calls | grep -c '^worktree list ')" 1
  assert_equal "$(dt_scm_calls | grep -c -E '^(tab get|agent get)' || true)" 0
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

# --- The integration ref

# advance_dev: origin/dev is one commit ahead of origin/main (the clone stays on main)
advance_dev() {
  dt_scm_git checkout -q -B dev origin/dev
  dt_scm_commit "$DT_SCM_CLONE" dev.txt dev "dev moves"
  dt_scm_git push -q origin dev 2> /dev/null
  dt_scm_git checkout -q main
  dt_scm_git fetch -q origin
}

# against_of BRANCH: the against, ahead and behind of the row of a branch, from the JSON in $output
against_of() {
  jq -r --arg b "$1" '.[] | select(.branch == $b) | [.against, .ahead, .behind] | join(",")' <<< "$output"
}

@test "The default is main: with no setting every row has against equal to origin/main" {
  dt_scm_worktree feat/one > /dev/null
  dt_scm_worktree feat/two > /dev/null
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(jq -r '[.[].against] | unique | join(",")' <<< "$output")" 'origin/main'
  assert_equal "$(jq -r 'length' <<< "$output")" 3
}

@test "Counts follow the integration ref: with scm_integration_branch = dev the row counts against origin/dev and says so" {
  advance_dev
  dt_scm_project_var scm_integration_branch dev
  local wt
  wt=$(dt_scm_worktree feat/d)
  dt_scm_commit "$wt" d.txt d "a commit on dev"
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(against_of feat/d)" 'origin/dev,1,0'
  # the main checkout has the commit of the setting that origin/dev lacks, and lacks the one that dev moved on
  assert_equal "$(jq -r '.[] | select(.branch == "main") | [.against, .ahead, .behind] | join(",")' <<< "$output")" 'origin/dev,1,1'
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr
  assert_success
  assert_equal "$(sed -n 3p <<< "$output" | tr -s ' ' ' ' | awk '{print $NF}')" 'origin/dev'
}

@test "Counts follow the integration ref: a local integration branch is counted against the local branch" {
  advance_dev
  dt_scm_project_toml "$(printf "[vars]\nscm_integration_branch = 'dev'\nscm_integration_local = 'true'\n")"
  local wt
  wt=$(dt_scm_worktree feat/l)
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  # the local dev is the branch that the clone made, one commit ahead of origin/main
  assert_equal "$(jq -r '.[] | select(.branch == "feat/l") | .against' <<< "$output")" 'dev'
  assert_equal "$(jq -r '.[] | select(.branch == "feat/l") | [.ahead, .behind] | join(",")' <<< "$output")" '0,0'
}

@test "Counts follow the integration ref: ls --all resolves the ref with each repository's own main checkout" {
  advance_dev
  dt_scm_worktree feat/first > /dev/null
  # a second repository under the worktrees root, whose own setting is dev
  dt_scm_run git clone -q "$DT_SCM_ORIGIN" "$DT_SCM_ROOT/second" 2> /dev/null
  printf "[vars]\nscm_integration_branch = 'dev'\n" > "$DT_SCM_ROOT/second/mise.toml"
  dt_scm_run mise trust "$DT_SCM_ROOT/second/mise.toml" > /dev/null 2>&1
  run --separate-stderr dt_scm_task scm:worktree:ls --all --no-pr --json
  assert_success
  assert_equal "$(jq -r --arg p "$DT_SCM_ROOT/second" '.[] | select(.path == $p) | .against' <<< "$output")" 'origin/dev'
  assert_equal "$(jq -r --arg p "$DT_SCM_ROOT/t-first" '.[] | select(.path == $p) | .against' <<< "$output")" 'origin/main'
  assert_equal "$(jq -r --arg p "$DT_SCM_CLONE" '.[] | select(.path == $p) | .against' <<< "$output")" 'origin/main'
}

@test "Counts follow the integration ref: a setting that is not a branch name is named in a warning, its rows have unknown counts and no ref, and the listing goes on" {
  dt_scm_worktree feat/b > /dev/null
  dt_scm_project_var scm_integration_branch 'bad..name'
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  [[ $stderr == *scm_integration_branch* ]]
  assert_equal "$(jq -r '.[] | select(.branch == "feat/b") | [.against, (.ahead | tostring), (.behind | tostring)] | join(",")' <<< "$output")" '-,null,null'
  assert_equal "$(jq -r 'length' <<< "$output")" 2
}

@test "Counts follow the integration ref: a ref that does not exist has unknown counts and is still named" {
  dt_scm_worktree feat/n > /dev/null
  dt_scm_project_var scm_integration_branch nope
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(jq -r '.[] | select(.branch == "feat/n") | [.against, (.ahead | tostring)] | join(",")' <<< "$output")" 'origin/nope,null'
}

# --- Workers

# fields_of BRANCH: the tab, the agent and the workspace of the row of a branch in the JSON of ls ($output), on one line
fields_of() {
  jq -r --arg b "$1" '.[] | select(.branch == $b) | [.tab, .agent, .workspace] | join(",")' <<< "$output"
}

@test "A worker is listed: a linked worker has its workspace, the tab of its agent and the agent with its state" {
  local ws
  dt_scm_worktree feat/w --agent-kind opencode --agent-name demo-w > /dev/null
  ws=$(dt_scm_herdr worktree list --cwd "$DT_SCM_CLONE" | jq -r '.result.worktrees[] | select(.branch == "feat/w") | .open_workspace_id')
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(jq -r '.[] | select(.branch == "feat/w") | .workspace' <<< "$output")" "$ws"
  [[ $(jq -r '.[] | select(.branch == "feat/w") | .agent' <<< "$output") == demo-w* ]]
  assert_equal "$(fields_of feat/w)" "t-w,demo-w:idle,$ws"
  # the main checkout row has the primary workspace and no worker
  assert_equal "$(jq -r '.[] | select(.branch == "main") | [.tab, .agent, .workspace] | join(",")' <<< "$output")" '-,-,w1'
}

@test "A worker is listed: the state of the agent is the live one" {
  local wt
  wt=$(dt_scm_worktree feat/w --agent-kind opencode --agent-name demo-w)
  dt_scm_herdr fake agent demo-w working "$wt" > /dev/null
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(jq -r '.[] | select(.branch == "feat/w") | .agent' <<< "$output")" 'demo-w:working'
}

@test "A worker is listed: a worker moved to another tab is found by its agent name, not by the stored tab" {
  local wt moved
  wt=$(dt_scm_worktree feat/m --agent-kind opencode --agent-name demo-m --agent-in main)
  dt_scm_herdr pane move "$(dt_scm_herdr agent get demo-m | jq -r '.result.agent.pane_id')" --new-tab --workspace w1 --tab-label moved-label > /dev/null
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(jq -r '.[] | select(.branch == "feat/m") | [.tab, .agent] | join(",")' <<< "$output")" 'moved-label,demo-m:idle'
}

@test "A worker is listed: when the name is gone the one tab of the primary workspace that sits in the worktree is the worker tab, with no agent" {
  local wt
  wt=$(dt_scm_worktree feat/g --agent-kind opencode --agent-name demo-g --agent-in main)
  jq -c '.agents |= map(select(.name != "demo-g"))' "$DT_SCM_HERDR/state.json" > "$DT_SCM_HERDR/s.tmp" && mv -f -- "$DT_SCM_HERDR/s.tmp" "$DT_SCM_HERDR/state.json"
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(jq -r '.[] | select(.branch == "feat/g") | [.tab, .agent] | join(",")' <<< "$output")" 't-g,-'
}

@test "A worker is listed: a workspace opened by hand on a worktree with no record shows in WORKSPACE, with no tab and no agent" {
  local wt ws
  wt=$(dt_scm_worktree feat/h)
  ws=$(dt_scm_herdr worktree open --workspace w1 --path "$wt" --label byhand --no-focus | jq -r '.result.workspace.workspace_id')
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(fields_of feat/h)" "-,-,$ws"
}

@test "A worker is listed: the whole listing makes one read of each list, whatever the number of worktrees, and writes nothing" {
  dt_scm_worktree feat/a --agent-kind opencode --agent-name demo-a > /dev/null
  dt_scm_worktree feat/b --agent-kind opencode --agent-name demo-b --agent-in main > /dev/null
  dt_scm_worktree feat/c > /dev/null
  : > "$DT_SCM_HERDR/calls.log"
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr
  assert_success
  assert_equal "$(dt_scm_calls | wc -l)" 4
  assert_equal "$(dt_scm_calls | grep -c -E '^(agent list|tab list|pane list|worktree list --cwd )' || true)" 4
  assert_equal "$(dt_scm_calls | grep -c -E '^(worktree open|tab create|tab close|workspace close|agent start|agent prompt|pane move)' || true)" 0
  assert_not_exist "$DT_SCM_HERDR/refused.log"
}

@test "A worker is listed: a herdr session whose lists are longer than an argument of a command (128 KB) is read whole" {
  dt_scm_worktree feat/big --agent-kind opencode --agent-name demo-big > /dev/null
  # 700 panes of about 450 bytes each in the pane list, which the snapshot holds
  jq -c '.panes += [range(0; 700) | {pane_id: "w1:p\(1000 + .)", tab_id: "w1:t1", workspace_id: "w1", cwd: ("/pad/" + ("x" * 200)), foreground_cwd: ("/pad/" + ("x" * 200)), _env: []}]' \
    "$DT_SCM_HERDR/state.json" > "$DT_SCM_HERDR/s.tmp" && mv -f -- "$DT_SCM_HERDR/s.tmp" "$DT_SCM_HERDR/state.json"
  [ "$(dt_scm_herdr pane list | wc -c)" -gt 200000 ]
  run --separate-stderr dt_scm_task scm:worktree:ls --no-pr --json
  assert_success
  assert_equal "$(fields_of feat/big)" "t-big,demo-big:idle,w2"
}

@test "A worker is listed: ls --all reads the worktree list of each repository and the other lists once" {
  dt_scm_worktree feat/a --open > /dev/null
  dt_scm_run git clone -q "$DT_SCM_ORIGIN" "$DT_SCM_ROOT/second" 2> /dev/null
  : > "$DT_SCM_HERDR/calls.log"
  run --separate-stderr dt_scm_task scm:worktree:ls --all --no-pr
  assert_success
  assert_equal "$(dt_scm_calls | grep -c '^agent list$')" 1
  assert_equal "$(dt_scm_calls | grep -c '^tab list$')" 1
  assert_equal "$(dt_scm_calls | grep -c '^pane list$')" 1
  assert_equal "$(dt_scm_calls | grep -c '^worktree list ')" 2
}

@test "A lookup that fails is not an empty one: a read of herdr that fails, prints nothing or prints garbage shows ? where the answer would have been, and the listing goes on" {
  local mode wt ws read
  wt=$(dt_scm_worktree feat/f --agent-kind opencode --agent-name demo-f --agent-in main)
  ws=$(dt_scm_herdr worktree list --cwd "$DT_SCM_CLONE" | jq -r '.result.worktrees[] | select(.branch == "feat/f") | .open_workspace_id')
  for mode in error empty garbage; do
    run --separate-stderr dt_scm_task "FAKE_HERDR_FAIL=worktree list:$mode" scm:worktree:ls --no-pr --json
    assert_success
    assert_equal "$(fields_of feat/f)" "t-f,demo-f:idle,?"
    assert_equal "$(jq -r 'length' <<< "$output")" 2
    run --separate-stderr dt_scm_task "FAKE_HERDR_FAIL=agent list:$mode" scm:worktree:ls --no-pr --json
    assert_success
    assert_equal "$(fields_of feat/f)" "?,?,$ws"
    for read in "tab list" "pane list"; do
      run --separate-stderr dt_scm_task "FAKE_HERDR_FAIL=$read:$mode" scm:worktree:ls --no-pr --json
      assert_success
      assert_equal "$(fields_of feat/f)" "?,demo-f:idle,$ws"
    done
    run --separate-stderr dt_scm_task "FAKE_HERDR_FAIL=worktree list:$mode,agent list:$mode,tab list:$mode,pane list:$mode" scm:worktree:ls --no-pr --json
    assert_success
    assert_equal "$(fields_of feat/f)" '?,?,?'
    assert_equal "$(jq -r '.[] | select(.branch == "main") | [.tab, .agent, .workspace] | join(",")' <<< "$output")" '?,?,?'
  done
  assert_equal "$(dt_scm_calls | grep -c -E '^(tab close|workspace close)' || true)" 0
}
