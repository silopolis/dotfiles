#!/usr/bin/env bats
# Proves the herdr side of the closing tasks of the spec global-mise-tasks: the scenarios "A moved worker is still
# found", "The name is gone" and "A worktree from before the change" of "A worker is recorded and found again", all
# the scenarios of "A worker is closed by id", the scenario "Order of the steps" of "Removing a worktree", and the
# part of "Cleaning merged worktrees" that closes (done passes --keep-tab and prints what each removal closed).
# Each test name starts with the title of its scenario; the tests that follow a title with a colon prove what the
# scenario leaves to the code (a herdr that fails, prints nothing or prints what is not JSON; a place that must
# never be closed).
#
# The safety rule of the change holds here: every close of these tests goes to the fake herdr of
# tests/helpers/fake-herdr, first on PATH as `herdr`, which refuses --group, worktree remove and the primary
# workspace and logs every call; the real herdr is never reached. A failing read is a test of its own: whatever a
# read of herdr does, nothing is closed that the other reads do not prove to be the worker's.
#
# The world: the primary workspace of the fake is w1 (tab w1:t1, the pane of the clone), the linked workspace that
# `new` opens is w2, the worktrees are <root>/t-<stem>, the agents are demo-<stem>.

load ../helpers/bats/load

bats_require_minimum_version 1.5.0

setup() {
  require_tool usage git jq mise
  setup_scratch
  dt_scm_setup "$BATS_TEST_TMPDIR/scm"
}

# make_worker STEM [new ARGS...]: a worktree t-STEM made by new with the given herdr flags, one commit of its own,
# merged into main and pushed. Sets WT (the path), WS (the workspace the fake holds open on it, else empty) and
# TAB (the content of its herdr-tab file, else empty), and starts the call log again.
make_worker() {
  local stem=$1
  shift
  WT=$(dt_scm_worktree "feat/$stem" "$@") || return 1
  dt_scm_commit "$WT" "$stem.txt" "$stem" "work of $stem" || return 1
  dt_scm_merge_into "feat/$stem" main --push || return 1
  WS=$(dt_scm_herdr worktree list --cwd "$DT_SCM_CLONE" | jq -r --arg p "$WT" '.result.worktrees[] | select(.path == $p) | .open_workspace_id // empty')
  TAB=$(cat -- "$(dt_scm_git -C "$WT" rev-parse --absolute-git-dir)/herdr-tab" 2> /dev/null || true)
  : > "$DT_SCM_HERDR/calls.log"
}

# fresh_world N: a world of its own directory, for a loop that needs a new worker at each turn
fresh_world() {
  dt_scm_setup "$BATS_TEST_TMPDIR/world-$1"
}

# closes: the closing calls of the log, in order
closes() {
  dt_scm_calls | grep -E '^(tab|workspace) close ' || true
}

# never_unsafe: the calls that no task may make were not made, and the fake refused nothing
never_unsafe() {
  assert_equal "$(dt_scm_calls | grep -c -E -e '--group' -e '^worktree remove' -e '^workspace close w1$' || true)" 0
  assert_not_exist "$DT_SCM_HERDR/refused.log"
}

# state_edit JQ-OPTIONS... FILTER: change the state of the fake, which is plain JSON that it rereads at each call
state_edit() {
  local filter=${*: -1} opts=("${@:1:$#-1}")
  jq -c ${opts[@]+"${opts[@]}"} "$filter" "$DT_SCM_HERDR/state.json" > "$DT_SCM_HERDR/state.tmp" \
    && mv -f -- "$DT_SCM_HERDR/state.tmp" "$DT_SCM_HERDR/state.json"
}

# forget_agent NAME: herdr lost the name of the agent (a restart), the pane and its tab stay
forget_agent() {
  state_edit --arg n "$1" '.agents |= map(select(.name != $n))'
}

# record_of WORKTREE: the worker record file
record_of() {
  printf '%s/herdr-worker' "$(dt_scm_git -C "$1" rev-parse --absolute-git-dir)"
}

# agent_pane NAME and agent_tab NAME: where the fake holds the agent now
agent_pane() { dt_scm_herdr agent get "$1" | jq -r '.result.agent.pane_id'; }
agent_tab() { dt_scm_herdr agent get "$1" | jq -r '.result.agent.tab_id'; }

# workspace_ids: the workspaces the fake holds, on one line
workspace_ids() { dt_scm_herdr workspace list | jq -r '[.result.workspaces[].workspace_id] | join(",")'; }
tab_ids() { dt_scm_herdr tab list --workspace "$1" | jq -r '[.result.tabs[].tab_id] | join(",")'; }

# --- A worker is closed by id

@test "Linked placement: rm closes the linked workspace once, with no tab close, no group and no worktree remove, and the primary stays open" {
  make_worker lk --agent-kind opencode --agent-name demo-lk
  [ -n "$WS" ]
  run dt_scm_task scm:worktree:rm lk
  assert_success
  assert_equal "$(closes)" "workspace close $WS"
  assert_not_exist "$WT"
  assert_equal "$(workspace_ids)" w1
  assert_equal "$(tab_ids w1)" w1:t1
  never_unsafe
}

@test "Main placement: rm closes the worker tab, then the linked workspace, and the primary workspace and its other tabs stay open" {
  make_worker mn --agent-kind opencode --agent-name demo-mn --agent-in main
  [ -n "$TAB" ]
  [[ $TAB == w1:* ]]
  run dt_scm_task scm:worktree:rm mn
  assert_success
  assert_equal "$(closes)" "$(printf 'tab close %s\nworkspace close %s' "$TAB" "$WS")"
  assert_not_exist "$WT"
  assert_equal "$(workspace_ids)" w1
  assert_equal "$(tab_ids w1)" w1:t1
  never_unsafe
}

@test "Main placement: --tab alone (a worker tab with no agent) is found by the tab of the record, closed, and its linked workspace with it" {
  make_worker tb --tab
  [ -n "$TAB" ]
  run dt_scm_task scm:worktree:rm tb
  assert_success
  assert_equal "$(closes)" "$(printf 'tab close %s\nworkspace close %s' "$TAB" "$WS")"
  assert_not_exist "$WT"
  never_unsafe
}

@test "Open only: a worker made with --open alone has a linked workspace and no tab; rm closes the workspace and searches no tab in the primary" {
  make_worker op --open
  [ -n "$WS" ]
  # a tab of the user that sits in the worktree must not be taken for the worker's
  dt_scm_herdr tab create --workspace w1 --cwd "$WT" --label users --no-focus > /dev/null
  : > "$DT_SCM_HERDR/calls.log"
  run dt_scm_task scm:worktree:rm op
  assert_success
  assert_equal "$(closes)" "workspace close $WS"
  assert_equal "$(tab_ids w1 | tr ',' '\n' | wc -l)" 2
  never_unsafe
}

@test "A working agent is refused: rm exits 1 naming the agent and its state with nothing closed, and --force closes the worker and removes the worktree" {
  make_worker wk --agent-kind opencode --agent-name demo-wk
  dt_scm_herdr fake agent demo-wk working "$WT" > /dev/null
  run dt_scm_task scm:worktree:rm wk
  assert_failure 1
  assert_output --partial 'demo-wk'
  assert_output --partial 'working'
  assert_output --partial '--force'
  assert_equal "$(closes)" ""
  assert_exist "$WT"
  assert_equal "$(dt_scm_git worktree list | grep -c 't-wk')" 1
  assert_equal "$(dt_scm_git branch --list 'feat/wk' | wc -l)" 1
  dt_scm_herdr fake agent demo-wk blocked "$WT" > /dev/null
  run dt_scm_task scm:worktree:rm wk
  assert_failure 1
  assert_output --partial 'blocked'
  assert_equal "$(closes)" ""
  run dt_scm_task scm:worktree:rm wk --force
  assert_success
  assert_equal "$(closes)" "workspace close $WS"
  assert_not_exist "$WT"
  never_unsafe
}

@test "A working agent is refused: an agent that is idle does not stop the removal, and one in a tab that is not closed does not either" {
  make_worker idle --agent-kind opencode --agent-name demo-idle
  dt_scm_herdr fake agent demo-idle idle "$WT" > /dev/null
  # an agent of another worktree, working in the primary workspace, is not a place of this worker
  dt_scm_herdr fake agent orchestrator working "$DT_SCM_CLONE" > /dev/null
  run dt_scm_task scm:worktree:rm idle
  assert_success
  assert_equal "$(closes)" "workspace close $WS"
  assert_equal "$(dt_scm_herdr agent get orchestrator | jq -r '.result.agent.agent_status')" working
}

@test "A working agent is refused: a state that is done or unknown does not stop the removal" {
  make_worker fin --agent-kind opencode --agent-name demo-fin
  dt_scm_herdr fake agent demo-fin done "$WT" > /dev/null
  run dt_scm_task scm:worktree:rm fin
  assert_success
  assert_not_exist "$WT"
}

@test "A working agent is refused: the refusal comes before any hook and before anything is removed, --keep-tab lifts it because nothing is closed" {
  local pre=$BATS_TEST_TMPDIR/pre
  dt_scm_project_toml "$(printf '[tasks."scm:worktree:hook:pre-remove"]\nrun = '"'"'printf pre > "%s"'"'"'\n' "$pre")"
  make_worker hk --agent-kind opencode --agent-name demo-hk
  dt_scm_herdr fake agent demo-hk working "$WT" > /dev/null
  run dt_scm_task scm:worktree:rm hk
  assert_failure 1
  assert_not_exist "$pre"
  assert_exist "$WT"
  run dt_scm_task scm:worktree:rm hk --keep-tab
  assert_success
  assert_equal "$(closes)" ""
  assert_not_exist "$WT"
}

@test "A working agent is refused: herdr that cannot list its agents refuses too, since whether an agent works there is unknown, and --force goes on" {
  local mode n=0
  for mode in error empty garbage; do
    n=$((n + 1))
    fresh_world "al$n"
    make_worker "al$n" --agent-kind opencode --agent-name "demo-al$n" --agent-in main
    run dt_scm_task "FAKE_HERDR_FAIL=agent list:$mode" scm:worktree:rm "al$n"
    assert_failure 1
    assert_output --partial 'agents'
    assert_equal "$(closes)" ""
    assert_exist "$WT"
    # forced: the name does not resolve, so no tab is guessed; the workspace is the one open on the path
    run dt_scm_task "FAKE_HERDR_FAIL=agent list:$mode" scm:worktree:rm "al$n" --force
    assert_success
    assert_equal "$(closes)" "workspace close $WS"
    assert_not_exist "$WT"
    never_unsafe
  done
}

@test "A linked workspace nobody recorded: rm exits 0, warns naming the workspace, closes nothing, and the worktree is gone" {
  WT=$(dt_scm_worktree feat/nr)
  dt_scm_commit "$WT" nr.txt nr "work"
  dt_scm_merge_into feat/nr main --push
  WS=$(dt_scm_herdr worktree open --workspace w1 --path "$WT" --label byhand --no-focus | jq -r '.result.workspace.workspace_id')
  : > "$DT_SCM_HERDR/calls.log"
  run dt_scm_task scm:worktree:rm nr
  assert_success
  assert_output --partial "warning: workspace $WS"
  assert_output --partial 'no record'
  assert_output --partial "herdr workspace close $WS"
  assert_equal "$(closes)" ""
  assert_not_exist "$WT"
  assert_equal "$(workspace_ids)" "w1,$WS"
  never_unsafe
}

@test "A linked workspace nobody recorded: a worktree with no workspace and no record is removed silently, and herdr that cannot answer is not a warning there" {
  dt_scm_worktree feat/pl > /dev/null
  run dt_scm_task scm:worktree:rm pl
  assert_success
  refute_output --partial 'warning'
  dt_scm_worktree feat/pl2 > /dev/null
  run dt_scm_task FAKE_HERDR_FAIL=worktree scm:worktree:rm pl2
  assert_success
  refute_output --partial 'warning'
  assert_equal "$(closes)" ""
}

@test "The task's own tab is not closed: HERDR_TAB_ID naming the worker tab keeps it, a warning says to close it by hand, and the linked workspace is closed" {
  make_worker ot --agent-kind opencode --agent-name demo-ot --agent-in main
  run dt_scm_task HERDR_TAB_ID="$TAB" HERDR_WORKSPACE_ID=w1 scm:worktree:rm ot
  assert_success
  assert_equal "$(closes)" "workspace close $WS"
  assert_output --partial "tab $TAB"
  assert_output --partial 'by hand'
  assert_not_exist "$WT"
  never_unsafe
}

@test "The task's own tab is not closed: a task that runs in the linked workspace does not close it, and says so" {
  make_worker ow --agent-kind opencode --agent-name demo-ow
  run dt_scm_task HERDR_WORKSPACE_ID="$WS" scm:worktree:rm ow
  assert_success
  assert_equal "$(closes)" ""
  assert_output --partial "workspace $WS"
  assert_output --partial 'by hand'
  assert_not_exist "$WT"
  assert_equal "$(workspace_ids)" "w1,$WS"
}

@test "The task's own tab is not closed: the tab of HERDR_TAB_ID protects its workspace too, whatever HERDR_WORKSPACE_ID says" {
  make_worker ot2 --agent-kind opencode --agent-name demo-ot2
  local tab
  tab=$(agent_tab demo-ot2)
  run dt_scm_task HERDR_TAB_ID="$tab" scm:worktree:rm ot2
  assert_success
  assert_equal "$(closes)" ""
  assert_output --partial "workspace $WS"
}

@test "The task's own tab is not closed: a pane that was moved since the task started is looked up live, not by the variables it started with" {
  make_worker mv2 --agent-kind opencode --agent-name demo-mv2
  # the pane that runs the task started in a tab of the primary workspace, then moved into the worker tab
  local made tab pane target
  made=$(dt_scm_herdr tab create --workspace w1 --cwd "$DT_SCM_CLONE" --label shell --no-focus)
  tab=$(jq -r '.result.tab.tab_id' <<< "$made")
  pane=$(jq -r '.result.root_pane.pane_id' <<< "$made")
  target=$(agent_tab demo-mv2)
  dt_scm_herdr pane move "$pane" --tab "$target" > /dev/null
  : > "$DT_SCM_HERDR/calls.log"
  run dt_scm_task HERDR_PANE_ID="$pane" HERDR_TAB_ID="$tab" HERDR_WORKSPACE_ID=w1 scm:worktree:rm mv2
  assert_success
  assert_equal "$(closes)" ""
  assert_output --partial "workspace $WS"
  assert_output --partial 'by hand'
  assert_not_exist "$WT"
}

@test "The task's own tab is not closed: a pane id that does not resolve leaves the variables to protect, and the other places are closed as usual" {
  make_worker pn --agent-kind opencode --agent-name demo-pn --agent-in main
  run dt_scm_task HERDR_PANE_ID=w9:p9 HERDR_TAB_ID="$TAB" HERDR_WORKSPACE_ID=w1 scm:worktree:rm pn
  assert_success
  assert_equal "$(closes)" "workspace close $WS"
  assert_output --partial 'by hand'
}

@test "Keep the herdr places: --keep-tab on a merged worker makes no tab close and no workspace close, and the worktree is gone" {
  make_worker kp --agent-kind opencode --agent-name demo-kp --agent-in main
  run dt_scm_task scm:worktree:rm kp --keep-tab
  assert_success
  assert_equal "$(closes)" ""
  assert_not_exist "$WT"
  assert_equal "$(workspace_ids)" "w1,$WS"
  assert_output --partial 'kept'
  assert_output --partial '--keep-tab'
}

@test "Never the group: no scenario of the closing makes a call with --group, a worktree remove or a close of the primary workspace" {
  local placement
  for placement in linked main; do
    fresh_world "ng-$placement"
    make_worker "ng$placement" --agent-kind opencode --agent-name "demo-ng$placement" --agent-in "$placement"
    run dt_scm_task scm:worktree:rm "ng$placement"
    assert_success
    never_unsafe
    assert_equal "$(dt_scm_calls | grep -c -E '^workspace close ' || true)" 1
  done
}

@test "Never the group: a workspace that herdr says is the primary one for the path is never closed, and no call is even tried" {
  make_worker pr --agent-kind opencode --agent-name demo-pr
  state_edit --arg p "$WT" '.workspaces |= map(if .workspace_id == "w1" then .worktree = {checkout_path: $p} else . end)'
  run dt_scm_task scm:worktree:rm pr
  assert_success
  assert_equal "$(closes)" ""
  assert_output --partial 'primary'
  never_unsafe
}

@test "A worker is closed by id: the places are printed before anything is closed, with the agent and its state, and what was closed after" {
  make_worker pt --agent-kind opencode --agent-name demo-pt --agent-in main
  run dt_scm_task scm:worktree:rm pt
  assert_success
  assert_output --partial "workspace $WS"
  assert_output --partial "tab $TAB"
  assert_output --partial 'demo-pt (idle)'
  assert_output --partial "closed tab $TAB"
  assert_output --partial "closed workspace $WS"
  local held closed
  held=$(grep -n 'demo-pt (idle)' <<< "$output" | head -n 1 | cut -d: -f1)
  closed=$(grep -n "closed tab $TAB" <<< "$output" | head -n 1 | cut -d: -f1)
  [ "$held" -lt "$closed" ]
}

@test "A worker is closed by id: a closing that fails is a warning and the removal goes on, for the tab and for the workspace" {
  make_worker cf --agent-kind opencode --agent-name demo-cf --agent-in main
  run dt_scm_task "FAKE_HERDR_FAIL=tab close" scm:worktree:rm cf
  assert_success
  assert_output --partial "could not close tab $TAB"
  assert_equal "$(closes)" "$(printf 'tab close %s\nworkspace close %s' "$TAB" "$WS")"
  assert_not_exist "$WT"
  assert_equal "$(dt_scm_git branch --list 'feat/cf' | wc -l)" 0
  make_worker cf2 --agent-kind opencode --agent-name demo-cf2
  run dt_scm_task "FAKE_HERDR_FAIL=workspace close" scm:worktree:rm cf2
  assert_success
  assert_output --partial "could not close workspace $WS"
  assert_not_exist "$WT"
  assert_equal "$(dt_scm_git branch --list 'feat/cf2' | wc -l)" 0
}

@test "A worker is closed by id: herdr missing from PATH is a warning for a worker that has a record, and the removal goes on" {
  make_worker nh --agent-kind opencode --agent-name demo-nh --agent-in main
  rm -f -- "$DT_SCM_BIN/herdr"
  run dt_scm_task scm:worktree:rm nh
  assert_success
  assert_output --partial 'herdr'
  assert_output --partial 'warning'
  assert_not_exist "$WT"
}

@test "A worker is closed by id: the refusals of rm come first, so a dirty worktree and an unmerged branch make no herdr call" {
  make_worker dr --agent-kind opencode --agent-name demo-dr
  printf 'x\n' > "$WT/untracked.txt"
  run dt_scm_task scm:worktree:rm dr
  assert_failure 1
  assert_output --partial 'uncommitted or untracked files'
  assert_equal "$(dt_scm_calls | wc -l)" 0
  rm -f -- "$WT/untracked.txt"
  local un
  un=$(dt_scm_worktree feat/um --agent-kind opencode --agent-name demo-um)
  dt_scm_commit "$un" um.txt um "unmerged"
  : > "$DT_SCM_HERDR/calls.log"
  run dt_scm_task scm:worktree:rm um
  assert_failure 1
  assert_output --partial 'not in origin/main'
  assert_equal "$(dt_scm_calls | wc -l)" 0
}

# --- A worker is recorded and found again

@test "A moved worker is still found: the tab that holds the agent now is closed, not the tab stored in herdr-tab" {
  make_worker mv --agent-kind opencode --agent-name demo-mv --agent-in main
  local pane moved
  pane=$(agent_pane demo-mv)
  dt_scm_herdr pane move "$pane" --new-tab --workspace w1 --tab-label moved > /dev/null
  moved=$(agent_tab demo-mv)
  [ "$moved" != "$TAB" ]
  : > "$DT_SCM_HERDR/calls.log"
  run dt_scm_task scm:worktree:rm mv
  assert_success
  assert_equal "$(closes)" "$(printf 'tab close %s\nworkspace close %s' "$moved" "$WS")"
  assert_equal "$(dt_scm_calls | grep -c -F "tab close $TAB" || true)" 0
  assert_not_exist "$WT"
  never_unsafe
}

@test "A moved worker is still found: a tab that holds the agent and a pane outside the worktree is not closed, and the removal goes on" {
  make_worker sh --agent-kind opencode --agent-name demo-sh --agent-in main
  local shared
  shared=$(dt_scm_herdr tab create --workspace w1 --cwd "$DT_SCM_CLONE" --label shared --no-focus | jq -r '.result.tab.tab_id')
  dt_scm_herdr pane move "$(agent_pane demo-sh)" --tab "$shared" > /dev/null
  : > "$DT_SCM_HERDR/calls.log"
  run dt_scm_task scm:worktree:rm sh
  assert_success
  assert_equal "$(closes)" "workspace close $WS"
  assert_output --partial "tab $shared"
  assert_output --partial 'not in this worktree'
  assert_not_exist "$WT"
  assert_equal "$(tab_ids w1 | tr ',' '\n' | grep -c -F "$shared" || true)" 1
}

@test "A moved worker is still found: an agent moved into another workspace is closed with its tab only when that tab holds nothing else" {
  make_worker mw --agent-kind opencode --agent-name demo-mw --agent-in main
  dt_scm_herdr fake workspace other "$DT_SCM_CLONE" > /dev/null
  local other pane
  other=$(workspace_ids | tr ',' '\n' | tail -n 1)
  pane=$(agent_pane demo-mw)
  dt_scm_herdr pane move "$pane" --new-tab --workspace "$other" --tab-label away > /dev/null
  : > "$DT_SCM_HERDR/calls.log"
  run dt_scm_task scm:worktree:rm mw
  assert_success
  assert_equal "$(closes | sed -n 1p | cut -d' ' -f1-2)" 'tab close'
  assert_equal "$(closes | tail -n 1)" "workspace close $WS"
  assert_equal "$(closes | wc -l)" 2
  never_unsafe
}

@test "A moved worker is still found: a tab that is the only tab of its workspace is not closed, since that would close a workspace nobody recorded" {
  make_worker ot3 --agent-kind opencode --agent-name demo-ot3 --agent-in main
  dt_scm_herdr pane move "$(agent_pane demo-ot3)" --new-workspace --label away > /dev/null
  local away
  away=$(agent_tab demo-ot3)
  : > "$DT_SCM_HERDR/calls.log"
  run dt_scm_task scm:worktree:rm ot3
  assert_success
  assert_equal "$(closes)" "workspace close $WS"
  assert_output --partial "tab $away"
  assert_output --partial 'only tab of workspace'
  assert_not_exist "$WT"
  never_unsafe
}

@test "The name is gone: the one tab of the primary workspace whose panes are all in the worktree is closed" {
  make_worker ng1 --agent-kind opencode --agent-name demo-ng1 --agent-in main
  forget_agent demo-ng1
  # a tab of the user that does not sit in the worktree is not a candidate
  dt_scm_herdr tab create --workspace w1 --cwd "$DT_SCM_CLONE" --label users --no-focus > /dev/null
  : > "$DT_SCM_HERDR/calls.log"
  run dt_scm_task scm:worktree:rm ng1
  assert_success
  assert_equal "$(closes)" "$(printf 'tab close %s\nworkspace close %s' "$TAB" "$WS")"
  assert_not_exist "$WT"
  never_unsafe
}

@test "The name is gone: with a second such tab no tab is closed and both are named in the message" {
  make_worker ng2 --agent-kind opencode --agent-name demo-ng2 --agent-in main
  forget_agent demo-ng2
  local second
  second=$(dt_scm_herdr tab create --workspace w1 --cwd "$WT" --label second --no-focus | jq -r '.result.tab.tab_id')
  : > "$DT_SCM_HERDR/calls.log"
  run dt_scm_task scm:worktree:rm ng2
  assert_success
  assert_equal "$(closes)" "workspace close $WS"
  assert_output --partial "$TAB"
  assert_output --partial "$second"
  assert_output --partial 'none is closed'
  assert_not_exist "$WT"
}

@test "The name is gone: a name that herdr could not look up is unknown, not gone, and the search by working directory does not run" {
  local mode n=0
  for mode in error empty garbage; do
    n=$((n + 1))
    fresh_world "nu$n"
    make_worker "nu$n" --agent-kind opencode --agent-name "demo-nu$n" --agent-in main
    run dt_scm_task "FAKE_HERDR_FAIL=agent list:$mode" scm:worktree:rm "nu$n" --force
    assert_success
    assert_equal "$(closes)" "workspace close $WS"
    assert_output --partial 'which tab'
  done
}

@test "The name is gone: a worker with no agent and a worker tab whose pane left the worktree is found by the stored tab only when its panes are in the worktree" {
  make_worker st --tab
  # the shell of the worker tab moved to another directory: nothing proves the tab is the worker's
  state_edit --arg t "$TAB" '.panes |= map(if .tab_id == $t then .cwd = "/nowhere" | .foreground_cwd = "/nowhere" else . end)'
  run dt_scm_task scm:worktree:rm st
  assert_success
  assert_equal "$(closes)" "workspace close $WS"
  assert_output --partial "tab $TAB"
  assert_output --partial 'not in this worktree'
}

@test "A worktree from before the change: a herdr-tab file that names a tab the fake holds closes that tab, no workspace, and the worktree is gone" {
  WT=$(dt_scm_worktree feat/old)
  dt_scm_commit "$WT" old.txt old "work"
  dt_scm_merge_into feat/old main --push
  local tab
  tab=$(dt_scm_herdr tab create --workspace w1 --cwd "$WT" --label old --no-focus | jq -r '.result.tab.tab_id')
  printf '%s\n' "$tab" > "$(dt_scm_git -C "$WT" rev-parse --absolute-git-dir)/herdr-tab"
  assert_not_exist "$(record_of "$WT")"
  : > "$DT_SCM_HERDR/calls.log"
  run dt_scm_task scm:worktree:rm old
  assert_success
  assert_equal "$(closes)" "tab close $tab"
  assert_not_exist "$WT"
  never_unsafe
}

@test "A worktree from before the change: a stored tab that is gone is nothing to close, and one that is not the worker's is left with a warning" {
  WT=$(dt_scm_worktree feat/gone)
  printf 'w1:t9\n' > "$(dt_scm_git -C "$WT" rev-parse --absolute-git-dir)/herdr-tab"
  run dt_scm_task scm:worktree:rm gone
  assert_success
  assert_equal "$(closes)" ""
  assert_not_exist "$WT"
  # the primary's own tab: the stored id points at the orchestrator, whose pane sits in the main checkout
  WT=$(dt_scm_worktree feat/stale)
  printf 'w1:t1\n' > "$(dt_scm_git -C "$WT" rev-parse --absolute-git-dir)/herdr-tab"
  run dt_scm_task scm:worktree:rm stale
  assert_success
  assert_equal "$(closes)" ""
  assert_output --partial 'w1:t1'
  assert_output --partial 'not in this worktree'
  assert_equal "$(tab_ids w1)" w1:t1
  assert_not_exist "$WT"
}

@test "A worktree from before the change: the old --keep-tab still keeps the stored tab" {
  WT=$(dt_scm_worktree feat/oldkeep)
  local tab
  tab=$(dt_scm_herdr tab create --workspace w1 --cwd "$WT" --label old --no-focus | jq -r '.result.tab.tab_id')
  printf '%s\n' "$tab" > "$(dt_scm_git -C "$WT" rev-parse --absolute-git-dir)/herdr-tab"
  run dt_scm_task scm:worktree:rm oldkeep --keep-tab
  assert_success
  assert_equal "$(closes)" ""
}

# --- the ids of the record are hints

@test "The record: the workspace is the one open on the path now, not the one the record stored" {
  make_worker hn --agent-kind opencode --agent-name demo-hn
  sed -i 's/^workspace=.*/workspace=w9/' "$(record_of "$WT")"
  run dt_scm_task scm:worktree:rm hn
  assert_success
  assert_equal "$(closes)" "workspace close $WS"
  assert_equal "$(dt_scm_calls | grep -c -F 'workspace close w9' || true)" 0
}

@test "The record: a record whose workspace is empty (the tasks could not read the id back) is found by the path" {
  make_worker em --agent-kind opencode --agent-name demo-em
  sed -i 's/^workspace=.*/workspace=/' "$(record_of "$WT")"
  run dt_scm_task scm:worktree:rm em
  assert_success
  assert_equal "$(closes)" "workspace close $WS"
}

@test "The record: a workspace that is no longer open on the path is not closed, whatever the record stored" {
  make_worker nw --agent-kind opencode --agent-name demo-nw
  # the workspace of the fake is now open on another directory
  state_edit --arg w "$WS" '.workspaces |= map(if .workspace_id == $w then .worktree.checkout_path = "/elsewhere" else . end)'
  run dt_scm_task scm:worktree:rm nw
  assert_success
  assert_equal "$(closes)" ""
  assert_not_exist "$WT"
  assert_equal "$(workspace_ids)" "w1,$WS"
}

@test "The record: a workspace that the record names and herdr no longer holds is nothing to close" {
  make_worker gw --agent-kind opencode --agent-name demo-gw
  dt_scm_herdr workspace close "$WS" > /dev/null
  : > "$DT_SCM_HERDR/calls.log"
  run dt_scm_task scm:worktree:rm gw
  assert_success
  assert_equal "$(closes)" ""
  assert_not_exist "$WT"
}

# --- a read of herdr that fails: nothing is closed that the other reads do not prove

@test "A lookup that fails is not an empty one: a worktree list that fails, prints nothing or is not JSON closes no workspace, and says so" {
  local mode n=0 placement
  for placement in linked main; do
    for mode in error empty garbage; do
      n=$((n + 1))
      fresh_world "wl$n"
      make_worker "wl$n" --agent-kind opencode --agent-name "demo-wl$n" --agent-in "$placement"
      run dt_scm_task "FAKE_HERDR_FAIL=worktree list:$mode" scm:worktree:rm "wl$n"
      assert_success
      assert_equal "$(dt_scm_calls | grep -c -E '^workspace close' || true)" 0
      assert_output --partial 'which workspace'
      assert_not_exist "$WT"
      assert_equal "$(workspace_ids)" "w1,$WS"
      never_unsafe
    done
  done
}

@test "A lookup that fails is not an empty one: a tab list or a pane list that fails closes no tab, and the workspace is closed as usual" {
  local read mode n=0
  for read in "tab list" "pane list"; do
    for mode in error empty garbage; do
      n=$((n + 1))
      fresh_world "tl$n"
      make_worker "tl$n" --agent-kind opencode --agent-name "demo-tl$n" --agent-in main
      run dt_scm_task "FAKE_HERDR_FAIL=$read:$mode" scm:worktree:rm "tl$n"
      assert_success
      assert_equal "$(closes)" "workspace close $WS"
      assert_output --partial 'which tab'
      assert_not_exist "$WT"
      never_unsafe
    done
  done
}

@test "A lookup that fails is not an empty one: herdr that fails on every read closes nothing, warns once for a worker that has a record, and the removal goes on" {
  make_worker fa --agent-kind opencode --agent-name demo-fa --agent-in main
  run dt_scm_task "FAKE_HERDR_FAIL=worktree,agent,tab,pane" scm:worktree:rm fa
  assert_success
  assert_equal "$(dt_scm_calls | grep -c -E '^(tab|workspace) close' || true)" 0
  assert_output --partial 'warning'
  assert_not_exist "$WT"
  never_unsafe
}

# --- Order of the steps

@test "Order of the steps: pre-remove, then the tab close, then the workspace close, then post-remove" {
  local log=$DT_SCM_HERDR/calls.log
  dt_scm_project_toml "$(printf '[tasks."scm:worktree:hook:pre-remove"]\nrun = '"'"'echo pre-remove >> "%s"'"'"'\n\n[tasks."scm:worktree:hook:post-remove"]\nrun = '"'"'echo post-remove >> "%s"'"'"'\n' "$log" "$log")"
  make_worker ord --agent-kind opencode --agent-name demo-ord --agent-in main
  run dt_scm_task scm:worktree:rm ord
  assert_success
  assert_equal "$(grep -E '^(pre-remove|post-remove|tab close|workspace close)' "$log")" \
    "$(printf 'pre-remove\ntab close %s\nworkspace close %s\npost-remove' "$TAB" "$WS")"
  assert_not_exist "$WT"
}

@test "Order of the steps: post-remove still sees the worktree, which git removes after it, and the workspace was closed before" {
  local log=$BATS_TEST_TMPDIR/order
  local probe='printf "%s %s\n" "$HOOK" "$(test -e "$WT_PATH/.git" && echo worktree-present || echo worktree-absent)" >> "'"$log"'"'
  dt_scm_project_toml "$(printf '[tasks."scm:worktree:hook:post-remove"]\nrun = '"'"'HOOK=post-remove; %s'"'"'\n' "$probe")"
  make_worker ord2 --agent-kind opencode --agent-name demo-ord2
  run dt_scm_task scm:worktree:rm ord2
  assert_success
  assert_equal "$(cat "$log")" 'post-remove worktree-present'
  assert_equal "$(closes)" "workspace close $WS"
  assert_not_exist "$WT"
}

@test "Order of the steps: a pre-remove hook that refuses closes nothing, even for a worker with a tab and a workspace" {
  dt_scm_project_toml "$(printf '[tasks."scm:worktree:hook:pre-remove"]\nrun = '"'"'echo no >&2; exit 1'"'"'\n')"
  make_worker rf --agent-kind opencode --agent-name demo-rf --agent-in main
  run dt_scm_task scm:worktree:rm rf
  assert_failure 1
  assert_equal "$(closes)" ""
  assert_exist "$WT"
}

# --- the hooks see what is closed

@test "The removal hooks receive their variables: a linked worker gives WT_WORKSPACE, WT_AGENT and WT_TAB to both hooks" {
  local pre=$BATS_TEST_TMPDIR/pre post=$BATS_TEST_TMPDIR/post
  local dump='env | grep "^WT_" | sort > "%s"'
  dt_scm_project_toml "$(printf '[tasks."scm:worktree:hook:pre-remove"]\nrun = '"'"'%s'"'"'\n\n[tasks."scm:worktree:hook:post-remove"]\nrun = '"'"'%s'"'"'\n' \
    "$(printf "$dump" "$pre")" "$(printf "$dump" "$post")")"
  make_worker wv --agent-kind opencode --agent-name demo-wv
  local tab
  tab=$(agent_tab demo-wv)
  run dt_scm_task scm:worktree:rm wv
  assert_success
  local f
  for f in "$pre" "$post"; do
    grep -q -x "WT_WORKSPACE=$WS" "$f"
    grep -q -x 'WT_AGENT=demo-wv' "$f"
    grep -q -x "WT_TAB=$tab" "$f"
  done
}

@test "The removal hooks receive their variables: a worktree with no worker gives empty WT_TAB, WT_WORKSPACE and WT_AGENT" {
  local post=$BATS_TEST_TMPDIR/post
  dt_scm_project_toml "$(printf '[tasks."scm:worktree:hook:post-remove"]\nrun = '"'"'env | grep "^WT_" | sort > "%s"'"'"'\n' "$post")"
  dt_scm_worktree feat/nw > /dev/null
  run dt_scm_task scm:worktree:rm nw
  assert_success
  grep -q -x 'WT_TAB=' "$post"
  grep -q -x 'WT_WORKSPACE=' "$post"
  grep -q -x 'WT_AGENT=' "$post"
}

# --- done

@test "Keep the herdr places: done closes the worker like rm, and --keep-tab keeps the tab and the workspace" {
  make_worker dn --agent-kind opencode --agent-name demo-dn --agent-in main
  run dt_scm_task scm:worktree:done dn
  assert_success
  assert_equal "$(closes)" "$(printf 'tab close %s\nworkspace close %s' "$TAB" "$WS")"
  assert_not_exist "$WT"
  never_unsafe
  make_worker dk --agent-kind opencode --agent-name demo-dk --agent-in main
  run dt_scm_task scm:worktree:done dk --keep-tab
  assert_success
  assert_equal "$(closes)" ""
  assert_not_exist "$WT"
}

@test "Keep the herdr places: done --all-merged prints what each removal closed" {
  make_worker am1 --agent-kind opencode --agent-name demo-am1
  local ws1=$WS
  make_worker am2 --agent-kind opencode --agent-name demo-am2 --agent-in main
  local ws2=$WS tab2=$TAB
  run dt_scm_task scm:worktree:done --all-merged
  assert_success
  assert_output --partial "closed workspace $ws1"
  assert_output --partial "closed tab $tab2"
  assert_output --partial "closed workspace $ws2"
  assert_output --partial 'done: 2 cleaned, 0 skipped'
  assert_equal "$(closes | wc -l)" 3
  never_unsafe
}

@test "Keep the herdr places: done --all-merged skips a worktree whose agent is working, with the reason, and closes nothing for it" {
  make_worker aw --agent-kind opencode --agent-name demo-aw
  dt_scm_herdr fake agent demo-aw working "$WT" > /dev/null
  run dt_scm_task scm:worktree:done --all-merged
  assert_success
  assert_output --partial 'skip t-aw'
  assert_output --partial 'demo-aw'
  assert_output --partial 'done: 0 cleaned, 1 skipped'
  assert_equal "$(closes)" ""
  assert_exist "$WT"
}

@test "Keep the herdr places: the help of rm and done says that --keep-tab keeps the tab and the workspace" {
  run dt_scm_task scm:worktree:rm --help
  assert_success
  assert_output --partial 'the linked workspace'
  run dt_scm_task scm:worktree:done --help
  assert_success
  assert_output --partial 'the linked workspace'
}

# --- the helper

# find_keys PATH KEY...: scm_worker_find on the worktree at PATH, then each key as key=value
find_keys() {
  dt_scm_run bash -c '. "$MISE_CONFIG_DIR/lib/scm.sh"; declare -A w=(); scm_worker_find w "$1" "$2"; rc=$?; shift 2
    for k; do printf "%s=%s\n" "$k" "${w[$k]-}"; done; exit $rc' _ "$DT_SCM_CLONE" "$@"
}

@test "scm_worker_find: a linked worker is found by the record, the workspace by its path and the agent by its name" {
  make_worker fd --agent-kind opencode --agent-name demo-fd
  run --separate-stderr find_keys "$WT" record placement agent agent_state agent_status workspace_state workspace tab_state close_workspace close_tab wt_agent wt_workspace herdr
  assert_success
  assert_line 'record=1'
  assert_line 'placement=linked'
  assert_line 'agent=demo-fd'
  assert_line 'agent_state=found'
  assert_line 'agent_status=idle'
  assert_line 'workspace_state=found'
  assert_line "workspace=$WS"
  assert_line "close_workspace=$WS"
  assert_line 'close_tab='
  assert_line 'wt_agent=demo-fd'
  assert_line "wt_workspace=$WS"
  assert_line 'herdr=ok'
}

@test "scm_worker_find: a worktree with nothing recorded and no workspace has nothing to close, and makes only reads" {
  WT=$(dt_scm_worktree feat/nf)
  : > "$DT_SCM_HERDR/calls.log"
  run --separate-stderr find_keys "$WT" record workspace_state close_workspace close_tab notes
  assert_success
  assert_line 'record='
  assert_line 'workspace_state=none'
  assert_line 'close_workspace='
  assert_line 'close_tab='
  assert_equal "$(dt_scm_calls | grep -c -v -E '^(worktree list|agent list|tab list|pane list)' || true)" 0
}

@test "scm_worker_find: a herdr that is not on PATH is reported, with nothing to close" {
  make_worker mh --agent-kind opencode --agent-name demo-mh
  rm -f -- "$DT_SCM_BIN/herdr"
  run --separate-stderr find_keys "$WT" herdr close_workspace close_tab
  assert_success
  assert_line 'herdr=missing'
  assert_line 'close_workspace='
  assert_line 'close_tab='
}

@test "scm_worker_describe: prints the workspace, its tabs and panes and its agents with their states" {
  make_worker ds --agent-kind opencode --agent-name demo-ds
  run --separate-stderr dt_scm_run bash -c '. "$MISE_CONFIG_DIR/lib/scm.sh"; declare -A w=(); scm_worker_find w "$1" "$2"; scm_worker_describe w' _ "$DT_SCM_CLONE" "$WT"
  assert_success
  assert_output --partial "workspace $WS"
  assert_output --partial 'demo-ds (idle)'
}
