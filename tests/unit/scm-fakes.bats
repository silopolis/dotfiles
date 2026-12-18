#!/usr/bin/env bats
# Proves the two fakes that the tests of the global tasks put first on PATH: tests/helpers/fake-herdr and
# tests/helpers/fake-gh (the requirement "The global tasks are tested" of the spec shell-test-harness).
# They run under `env -i` with a PATH that holds the utilities and the fakes only, in a scratch directory; the
# real herdr and the real gh are never on that PATH. Every repository, workspace and path here is synthetic.

load ../helpers/bats/load

bats_require_minimum_version 1.5.0

setup() {
  setup_scratch
  require_tool jq git
  work=$BATS_TEST_TMPDIR/w
  mkdir -p "$work/bin" "$work/fake"
  dt_realbin "$work/bin"
  ln -s "$DT_HELPERS_DIR/fake-herdr" "$work/bin/herdr"
  ln -s "$DT_HELPERS_DIR/fake-gh" "$work/bin/gh"
  main=$work/proj
  mkdir -p "$main"
  g -C "$main" init -q -b main
  g -C "$main" commit -q --allow-empty -m init
  FH_EXTRA=()
}

g() {
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t-invalid \
    GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t-invalid git "$@"
}

# fh ARGS...: the fake herdr as a task sees it, under env -i; FH_EXTRA holds VAR=value entries for the call.
fh() {
  DT_PATH=$work/bin dt_clean FAKE_HERDR_DIR="$work/fake" FAKE_HERDR_MAIN="$main" "${FH_EXTRA[@]}" -- herdr "$@"
}

# fq FILTER ARGS...: run the fake and print what jq selects from its standard output
fq() {
  local filter=$1
  shift
  fh "$@" | jq -r "$filter"
}

calls() { cat "$work/fake/calls.log"; }
refused() { cat "$work/fake/refused.log" 2> /dev/null || true; }

# A linked worktree of the synthetic repository, made by git, as the tasks make one.
make_worktree() { # branch -> prints the path
  local path=$work/wt-${1//\//-}
  g -C "$main" worktree add -q -b "$1" "$path" > /dev/null 2>&1
  printf '%s\n' "$path"
}

# --- the fake herdr

@test "The fake refuses what the tasks must never do: workspace close --group and worktree remove exit 1 and are logged" {
  run fh workspace list
  assert_success
  run --separate-stderr fh workspace close w1 --group
  assert_failure 1
  run --separate-stderr fh worktree remove --path /x
  assert_failure 1
  assert_equal "$(calls | grep -c -e 'workspace close w1 --group' -e 'worktree remove --path /x')" 2
  assert_equal "$(refused | grep -c -e 'workspace close w1 --group' -e 'worktree remove --path /x')" 2
  assert_equal "$(fq '.result.workspaces | length' workspace list)" 1
}

@test "the fake refuses a close of the primary workspace, with the group error when linked workspaces hang under it" {
  run --separate-stderr fh workspace close w1
  assert_failure 1
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" fake_primary_close_refused
  local wt
  wt=$(make_worktree feat/one)
  run fh worktree open --workspace w1 --path "$wt" --label one --no-focus
  assert_success
  run --separate-stderr fh workspace close w1
  assert_failure 1
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" workspace_group_close_required
  assert_equal "$(fq '.result.workspaces | length' workspace list)" 2
  assert_equal "$(refused | wc -l)" 2
}

@test "the fake refuses to close the last tab of the primary workspace, which would close the workspace" {
  run --separate-stderr fh tab close w1:t1
  assert_failure 1
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" fake_primary_close_refused
  assert_equal "$(fq '.result.tabs | length' tab list)" 1
  assert_equal "$(refused | wc -l)" 1
}

@test "the fake refuses an unsupported subcommand and an unknown option, and logs the call as refused" {
  run --separate-stderr fh server stop
  assert_failure 2
  run --separate-stderr fh tab create --nonsense
  assert_failure 2
  assert_equal "$(refused | wc -l)" 2
  assert_equal "$(calls | wc -l)" 2
}

@test "the fake needs FAKE_HERDR_DIR and writes nothing without it" {
  run env -i PATH="$work/bin" HOME="$DT_HOME" herdr workspace list
  assert_failure 2
  assert_output --partial FAKE_HERDR_DIR
  assert_equal "$(find "$DT_HOME" -mindepth 1 | wc -l)" 0
}

@test "the log has one line per call, in order, with the arguments as given, and a control call is not logged" {
  fh workspace list > /dev/null
  fh agent get nobody > /dev/null 2>&1 || true
  fh tab create --workspace w1 --cwd "$main" --label "two words" --no-focus > /dev/null
  fh fake agent probe idle "$main" > /dev/null
  assert_equal "$(calls | wc -l)" 3
  assert_equal "$(calls | sed -n 1p)" 'workspace list'
  assert_equal "$(calls | sed -n 2p)" 'agent get nobody'
  assert_equal "$(calls | sed -n 3p)" 'tab create --workspace w1 --cwd '"$main"' --label two words --no-focus'
}

@test "a new state holds the primary workspace, open on the main checkout, with one tab and one pane" {
  assert_equal "$(fq '.result.workspaces | length' workspace list)" 1
  assert_equal "$(fq '.result.workspaces[0].workspace_id' workspace list)" w1
  assert_equal "$(fq '.result.workspaces[0].label' workspace list)" proj
  assert_equal "$(fq '.result.workspaces[0] | [.tab_count, .pane_count] | join(",")' workspace list)" 1,1
  assert_equal "$(fq '.result.type' workspace list)" workspace_list
  assert_equal "$(fq '.result.workspace.workspace_id' workspace get w1)" w1
  assert_equal "$(fq '.result.tabs | length' tab list)" 1
  assert_equal "$(fq '.result.panes[0].cwd' pane list)" "$main"
  assert_equal "$(fq '.result.source | [.source_workspace_id, .source_checkout_path] | join(",")' worktree list --cwd "$main")" "w1,$main"
  assert_equal "$(fq '.result.worktrees | map(select(.is_linked_worktree)) | length' worktree list --cwd "$main")" 0
  assert_equal "$(fq '.result.worktrees[0].open_workspace_id' worktree list --cwd "$main")" w1
}

@test "FAKE_HERDR_NO_PRIMARY=1 starts with no workspace and an empty source" {
  FH_EXTRA=(FAKE_HERDR_NO_PRIMARY=1)
  assert_equal "$(fq '.result.workspaces | length' workspace list)" 0
  assert_equal "$(fq '.result.source.source_workspace_id | tostring' worktree list --cwd "$main")" null
  assert_equal "$(fq '.result.worktrees[0].open_workspace_id | tostring' worktree list --cwd "$main")" null
}

@test "no key that starts with an underscore leaves the fake" {
  local wt
  wt=$(make_worktree feat/one)
  fh worktree open --workspace w1 --path "$wt" --label one --no-focus > /dev/null
  fh tab create --workspace w1 --cwd "$wt" --env A=1 --no-focus > /dev/null
  fh fake agent probe idle "$wt" > /dev/null
  local out
  for out in "workspace list" "tab list" "pane list" "agent list" "worktree list --cwd $main"; do
    # shellcheck disable=SC2086  # the words of $out are the arguments
    run -0 fh $out
    refute_output --partial '"_'
  done
}

@test "tab create adds a tab and a root pane in the workspace and answers with their ids" {
  run fh tab create --workspace w1 --cwd "$main" --label worker --env A=1 --env B=two --no-focus
  assert_success
  local tab pane
  tab=$(printf '%s' "$output" | jq -r '.result.tab.tab_id')
  pane=$(printf '%s' "$output" | jq -r '.result.root_pane.pane_id')
  [[ $tab == w1:t* ]]
  [[ $pane == w1:p* ]]
  assert_equal "$(fq '.result.tabs | length' tab list --workspace w1)" 2
  assert_equal "$(fq '.result.tab.label' tab get "$tab")" worker
  assert_equal "$(fq '.result.pane.cwd' pane get "$pane")" "$main"
  assert_equal "$(fq '.result.pane.tab_id' pane get "$pane")" "$tab"
  assert_equal "$(jq -r --arg p "$pane" '.panes[] | select(.pane_id == $p) | ._env | join(" ")' "$work/fake/state.json")" "A=1 B=two"
  assert_equal "$(fq '.result.workspace | [.tab_count, .pane_count] | join(",")' workspace get w1)" 2,2
}

@test "tab create in a workspace that does not exist fails and changes nothing" {
  run --separate-stderr fh tab create --workspace w9 --cwd "$main"
  assert_failure 1
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" workspace_not_found
  assert_equal "$(fq '.result.tabs | length' tab list)" 1
}

@test "tab close removes the tab, its panes and its agents; the last tab of a workspace takes the workspace with it" {
  local out tab pane wt
  wt=$(make_worktree feat/one)
  run fh worktree open --workspace w1 --path "$wt" --label one --no-focus
  assert_success
  out=$(fh tab create --workspace w1 --cwd "$main" --no-focus)
  tab=$(jq -r '.result.tab.tab_id' <<< "$out")
  pane=$(jq -r '.result.root_pane.pane_id' <<< "$out")
  fh fake agent probe idle "$main" --pane "$pane" > /dev/null
  assert_equal "$(fq '.result.agents | length' agent list)" 1
  run fh tab close "$tab"
  assert_success
  assert_equal "$(fq '.result.tabs | map(select(.workspace_id == "w1")) | length' tab list)" 1
  assert_equal "$(fq '.result.agents | length' agent list)" 0
  run --separate-stderr fh tab close "$tab"
  assert_failure 1
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" tab_not_found
  local linked_tab
  linked_tab=$(fq '.result.tabs | map(select(.workspace_id != "w1")) | .[0].tab_id' tab list)
  run fh tab close "$linked_tab"
  assert_success
  assert_equal "$(fq '.result.workspaces | length' workspace list)" 1
}

@test "worktree open makes a linked workspace with one tab and one pane on the path, and the list shows it open" {
  local wt out ws
  wt=$(make_worktree feat/one)
  assert_equal "$(fq '.result.worktrees | map(select(.path == "'"$wt"'")) | .[0].open_workspace_id | tostring' worktree list --cwd "$main")" null
  out=$(fh worktree open --workspace w1 --path "$wt" --label "my label" --no-focus)
  ws=$(fq '.result.worktrees | map(select(.path == "'"$wt"'")) | .[0].open_workspace_id' worktree list --cwd "$main")
  [[ $ws == w* ]]
  [ "$ws" != w1 ]
  assert_equal "$(fq '.result.workspace.label' workspace get "$ws")" "my label"
  assert_equal "$(fq '.result.workspace.worktree | [.checkout_path, .is_linked_worktree] | join(",")' workspace get "$ws")" "$wt,true"
  assert_equal "$(fq '.result.workspace | [.tab_count, .pane_count] | join(",")' workspace get "$ws")" 1,1
  assert_equal "$(fq '.result.tabs | map(select(.workspace_id == "'"$ws"'")) | .[0].label' tab list)" 1
  assert_equal "$(fq '.result.panes | map(select(.workspace_id == "'"$ws"'")) | .[0].cwd' pane list)" "$wt"
  assert_equal "$(fq '.result.worktrees | map(select(.path == "'"$wt"'")) | .[0] | [.branch, .is_linked_worktree, .label] | join(",")' worktree list --cwd "$main")" "feat/one,true,my label"
  assert_equal "$(printf '%s' "$out" | jq -r '.result.type')" worktree_opened
}

@test "worktree open refuses a path that is already open, an unknown workspace and a path that is no worktree" {
  local wt
  wt=$(make_worktree feat/one)
  run fh worktree open --workspace w1 --path "$wt" --label one --no-focus
  assert_success
  run --separate-stderr fh worktree open --workspace w1 --path "$wt" --label again --no-focus
  assert_failure 1
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" worktree_already_open
  run --separate-stderr fh worktree open --workspace w9 --path "$(make_worktree feat/two)" --no-focus
  assert_failure 1
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" workspace_not_found
  run --separate-stderr fh worktree open --workspace w1 --path "$work/nowhere" --no-focus
  assert_failure 1
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" not_git_worktree
  assert_equal "$(fq '.result.workspaces | length' workspace list)" 2
}

@test "workspace close removes the linked workspace, its tabs, panes and agents, and the worktree is no longer open" {
  local wt ws pane
  wt=$(make_worktree feat/one)
  fh worktree open --workspace w1 --path "$wt" --label one --no-focus > /dev/null
  ws=$(fq '.result.worktrees | map(select(.path == "'"$wt"'")) | .[0].open_workspace_id' worktree list --cwd "$main")
  pane=$(fq '.result.panes | map(select(.workspace_id == "'"$ws"'")) | .[0].pane_id' pane list)
  fh fake agent probe working "$wt" --pane "$pane" > /dev/null
  run fh workspace close "$ws"
  assert_success
  assert_equal "$(fq '.result.workspaces | length' workspace list)" 1
  assert_equal "$(fq '.result.tabs | length' tab list)" 1
  assert_equal "$(fq '.result.panes | length' pane list)" 1
  assert_equal "$(fq '.result.agents | length' agent list)" 0
  assert_equal "$(fq '.result.worktrees | map(select(.path == "'"$wt"'")) | .[0].open_workspace_id | tostring' worktree list --cwd "$main")" null
  run --separate-stderr fh workspace close "$ws"
  assert_failure 1
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" workspace_not_found
  assert_equal "$(refused | wc -l)" 0
}

@test "pane move takes a pane, and the agent that follows it, to another tab; an emptied tab disappears" {
  local out tab pane
  out=$(fh tab create --workspace w1 --cwd "$main" --label worker --no-focus)
  tab=$(jq -r '.result.tab.tab_id' <<< "$out")
  pane=$(jq -r '.result.root_pane.pane_id' <<< "$out")
  fh fake agent probe idle "$main" --pane "$pane" > /dev/null
  assert_equal "$(fq '.result.agent.tab_id' agent get probe)" "$tab"
  local first
  first=$(fq '.result.tabs | map(select(.tab_id != "'"$tab"'")) | .[0].tab_id' tab list)
  run fh pane move "$pane" --tab "$first"
  assert_success
  assert_equal "$(fq '.result.pane.tab_id' pane get "$pane")" "$first"
  assert_equal "$(fq '.result.agent.tab_id' agent get probe)" "$first"
  assert_equal "$(fq '.result.tabs | map(select(.tab_id == "'"$tab"'")) | length' tab list)" 0
  assert_equal "$(fq '.result.tabs | length' tab list)" 1
  assert_equal "$(fq '.result.panes | length' pane list)" 2
}

@test "pane move with --new-tab and --workspace makes a tab of its own in that workspace" {
  local wt out pane ws
  wt=$(make_worktree feat/one)
  fh worktree open --workspace w1 --path "$wt" --label one --no-focus > /dev/null
  ws=$(fq '.result.worktrees | map(select(.path == "'"$wt"'")) | .[0].open_workspace_id' worktree list --cwd "$main")
  out=$(fh tab create --workspace w1 --cwd "$main" --no-focus)
  pane=$(jq -r '.result.root_pane.pane_id' <<< "$out")
  run fh pane move "$pane" --new-tab --workspace "$ws" --tab-label moved --no-focus
  assert_success
  assert_equal "$(fq '.result.pane.workspace_id' pane get "$pane")" "$ws"
  assert_equal "$(fq '.result.tabs | map(select(.workspace_id == "'"$ws"'")) | length' tab list)" 2
  assert_equal "$(fq '.result.tabs | map(select(.label == "moved")) | length' tab list)" 1
  assert_equal "$(fq '.result.tabs | map(select(.workspace_id == "w1")) | length' tab list)" 1
}

@test "a test sets an agent's name, state and working directory, and agent list and get answer with the measured keys" {
  run fh fake agent probe blocked "$main"
  assert_success
  assert_equal "$(fq '.result.agents | length' agent list)" 1
  assert_equal "$(fq '.result.agents[0] | [.name, .agent_status, .cwd, .foreground_cwd] | join(",")' agent list)" "probe,blocked,$main,$main"
  assert_equal "$(fq '.result.agent | keys | join(",")' agent get probe)" \
    'agent,agent_status,cwd,focused,foreground_cwd,name,pane_id,tab_id,workspace_id'
  assert_equal "$(fq '.result.type' agent get probe)" agent_info
  fh fake agent probe working "$work" > /dev/null
  assert_equal "$(fq '.result.agents | length' agent list)" 1
  assert_equal "$(fq '.result.agent | [.agent_status, .cwd] | join(",")' agent get probe)" "working,$work"
}

@test "agent get on an unknown name fails with agent_not_found on standard error and nothing on standard output" {
  run --separate-stderr fh agent get nobody
  assert_failure 1
  assert_equal "$output" ""
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" agent_not_found
}

@test "agent start puts an agent in a pane, refuses a taken name and a busy pane, and agent prompt records the text" {
  local out pane
  out=$(fh tab create --workspace w1 --cwd "$main" --no-focus)
  pane=$(jq -r '.result.root_pane.pane_id' <<< "$out")
  run fh agent start worker --kind opencode --pane "$pane" -- --agent plan
  assert_success
  assert_equal "$(fq '.result.agent | [.name, .pane_id, .agent_status] | join(",")' agent get worker)" "worker,$pane,idle"
  run --separate-stderr fh agent start worker --kind opencode --pane "$pane"
  assert_failure 1
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" agent_name_taken
  run --separate-stderr fh agent start other --kind opencode --pane "$pane"
  assert_failure 1
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" agent_pane_busy
  run --separate-stderr fh agent start third --kind opencode --pane w9:p9
  assert_failure 1
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" pane_not_found
  run fh agent prompt worker "do the thing" --wait --until working --timeout 20000
  assert_success
  assert_equal "$(jq -r '.prompts[0] | [.name, .text] | join(": ")' "$work/fake/state.json")" "worker: do the thing"
  run --separate-stderr fh agent prompt nobody "x"
  assert_failure 1
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" agent_not_found
}

@test "notification show is logged and answers" {
  run fh notification show "INCIDENT: x" --body "set on /y" --sound request
  assert_success
  assert_equal "$(calls)" 'notification show INCIDENT: x --body set on /y --sound request'
}

@test "FAKE_HERDR_FAIL fails the named subcommand with a JSON error, changes nothing, and leaves the others alone" {
  local out tab
  out=$(fh tab create --workspace w1 --cwd "$main" --no-focus)
  tab=$(jq -r '.result.tab.tab_id' <<< "$out")
  FH_EXTRA=(FAKE_HERDR_FAIL="tab close")
  run --separate-stderr fh tab close "$tab"
  assert_failure 1
  assert_equal "$output" ""
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" fake_failure
  FH_EXTRA=()
  assert_equal "$(fq '.result.tabs | length' tab list)" 2
  FH_EXTRA=(FAKE_HERDR_FAIL="tab close")
  run fh tab list
  assert_success
  run fh tab get "$tab"
  assert_success
}

@test "FAKE_HERDR_FAIL takes a mode: empty prints nothing and succeeds, garbage prints what is not JSON, error=CODE names the code" {
  FH_EXTRA=(FAKE_HERDR_FAIL="workspace list:empty,tab list:garbage,agent get:error=agent_not_found")
  run fh workspace list
  assert_success
  assert_equal "$output" ""
  run fh tab list
  assert_success
  assert_equal "$output" "this is not json"
  run ! jq -e . <<< "$output"
  run --separate-stderr fh agent get anything
  assert_failure 1
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" agent_not_found
  run fh pane list
  assert_success
  assert_equal "$(printf '%s' "$output" | jq -r '.result.type')" pane_list
}

@test "FAKE_HERDR_FAIL with a group alone fails every subcommand of the group, and a failed call is still logged" {
  FH_EXTRA=(FAKE_HERDR_FAIL=tab)
  run fh tab list
  assert_failure 1
  run fh tab create --workspace w1
  assert_failure 1
  run fh workspace list
  assert_success
  assert_equal "$(calls | wc -l)" 3
  assert_equal "$(fq '.result.tabs | length' tab list)" ""
}

@test "FAKE_HERDR_FAIL takes a count: after=N lets the first N matching calls through, and only the calls that match are counted" {
  FH_EXTRA=(FAKE_HERDR_FAIL="workspace list:garbage:after=2")
  run fh workspace list
  assert_equal "$(jq -r '.result.type' <<< "$output")" workspace_list
  run fh tab list
  assert_success
  run fh workspace list
  assert_equal "$(jq -r '.result.type' <<< "$output")" workspace_list
  run fh workspace list
  assert_success
  assert_equal "$output" "this is not json"
  run fh workspace list
  assert_equal "$output" "this is not json"
  # the mode keeps its meaning: an error with a code is still an error with that code, after the count
  FH_EXTRA=(FAKE_HERDR_FAIL="agent get:error=custom_code:after=1")
  run --separate-stderr fh agent get nobody
  assert_failure 1
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" agent_not_found
  run --separate-stderr fh agent get nobody
  assert_failure 1
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" custom_code
}

@test "FAKE_HERDR_FAIL takes a count: times=N fails the first N matching calls and lets the next ones through" {
  FH_EXTRA=(FAKE_HERDR_FAIL="workspace list:error:times=2")
  run fh workspace list
  assert_failure 1
  run fh workspace list
  assert_failure 1
  run fh workspace list
  assert_success
  assert_equal "$(jq -r '.result.type' <<< "$output")" workspace_list
  # every item has its own count
  FH_EXTRA=(FAKE_HERDR_FAIL="tab list:empty:times=1,pane list:error:after=1")
  run fh pane list
  assert_success
  run fh tab list
  assert_success
  assert_equal "$output" ""
  run fh tab list
  assert_success
  assert_equal "$(jq -r '.result.type' <<< "$output")" tab_list
  run fh pane list
  assert_failure 1
}

@test "FAKE_HERDR_FAIL takes a count: fake init starts the counts again, and a count that is not after=N or times=N is a usage error" {
  FH_EXTRA=(FAKE_HERDR_FAIL="workspace list:error:times=1")
  run fh workspace list
  assert_failure 1
  run fh workspace list
  assert_success
  fh fake init
  run fh workspace list
  assert_failure 1
  FH_EXTRA=(FAKE_HERDR_FAIL="workspace list:error:often=3")
  run --separate-stderr fh workspace list
  assert_failure 2
  assert_equal "$(printf '%s' "$stderr" | jq -r '.error.code')" fake_usage
}

@test "the worktree list follows git: a worktree made or removed by git shows up or goes, with no state to update" {
  local wt
  wt=$(make_worktree feat/one)
  assert_equal "$(fq '.result.worktrees | length' worktree list --cwd "$main")" 2
  assert_equal "$(fq '.result.worktrees | map(select(.path == "'"$wt"'")) | .[0].branch' worktree list --cwd "$wt")" feat/one
  g -C "$main" worktree remove --force "$wt"
  assert_equal "$(fq '.result.worktrees | length' worktree list --cwd "$main")" 1
}

# --- the fake gh

fgh() {
  DT_PATH=$work/bin dt_clean FAKE_GH_LOG="$work/gh.log" "${FGH_EXTRA[@]}" -- gh "$@"
}

@test "fake gh answers pr list from the file named by FAKE_GH_PRS and logs the call" {
  printf '[{"number":7,"headRefOid":"abc"}]\n' > "$work/prs.json"
  FGH_EXTRA=(FAKE_GH_PRS="$work/prs.json")
  run fgh pr list --head feat/x --base main --state merged --json number,headRefOid
  assert_success
  assert_equal "$(printf '%s' "$output" | jq -c .)" '[{"number":7,"headRefOid":"abc"}]'
  assert_equal "$(cat "$work/gh.log")" 'pr list --head feat/x --base main --state merged --json number,headRefOid'
}

@test "fake gh answers an empty list without a file and applies --jq when it is given" {
  FGH_EXTRA=()
  run fgh pr list --state merged
  assert_success
  assert_equal "$(printf '%s' "$output" | jq -c .)" '[]'
  printf '[{"headRefName":"feat/x","state":"MERGED","number":3}]\n' > "$work/prs.json"
  FGH_EXTRA=(FAKE_GH_PRS="$work/prs.json")
  run fgh pr list --jq '.[] | [.headRefName, "#\(.number) \(.state)"] | @tsv'
  assert_success
  assert_equal "$output" $'feat/x\t#3 MERGED'
}

@test "fake gh exits 1 when FAKE_GH_FAIL=1, logs the call, and refuses a command it does not know" {
  FGH_EXTRA=(FAKE_GH_FAIL=1)
  run fgh pr list --head x
  assert_failure 1
  assert_equal "$(cat "$work/gh.log")" 'pr list --head x'
  FGH_EXTRA=()
  run fgh repo delete x
  assert_failure 2
}
