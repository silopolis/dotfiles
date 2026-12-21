#!/usr/bin/env bats
# Proves the scenario "Relative brief is refused" of the spec global-mise-tasks, and the other refusals and the
# flow of agent:dispatch as they are today (the requirement "Dispatching an agent"), and the five scenarios of the
# requirement "One writer per worktree" that the change unify-worktree-tasks adds (group 10): a dispatch into a
# linked worktree that already has an agent is refused, creating nothing, through scm_agents_in.
#
# The target workspace is the primary workspace of the fake herdr (id w1, labelled with the directory name of the
# scratch clone, "clone"); every call that the task makes is in the call log of the fake. The fake is the only
# herdr that these tests can reach (the harness runs the task under env -i, with a bin directory that links it).

load ../helpers/bats/load

bats_require_minimum_version 1.5.0

setup() {
  require_tool usage git jq mise
  setup_scratch
  dt_scm_setup "$BATS_TEST_TMPDIR/scm"
  brief=$BATS_TEST_TMPDIR/brief.md
  printf 'Do the thing.\n' > "$brief"
}

# dispatch [VAR=value ...] CWD NAME [ARGS...]: agent:dispatch to the primary workspace, with --cwd CWD and --name NAME
dispatch() {
  local lead=()
  while [[ ${1:-} =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; do
    lead+=("$1")
    shift
  done
  local cwd=$1 name=$2
  shift 2
  dt_scm_task ${lead[@]+"${lead[@]}"} agent:dispatch --workspace clone --cwd "$cwd" --name "$name" --brief "$brief" "$@"
}

# agent NAME STATUS CWD: an agent of the fake, working in CWD (a new tab of the primary workspace); no call is logged
agent() {
  dt_scm_herdr fake agent "$1" "$2" "$3" > /dev/null
}

# calls_matching ERE: how many calls of the fake's log match
calls_matching() {
  dt_scm_calls | grep -c -E "$1" || true
}

# nothing_created: the log holds no tab created, no agent started and no prompt sent, and the fake refused nothing
nothing_created() {
  assert_equal "$(calls_matching '^(tab create|agent start|agent prompt) ')" 0
  assert_not_exist "$DT_SCM_HERDR/refused.log"
}

# tabs: how many tabs the fake holds
tabs() {
  dt_scm_herdr tab list | jq -r '.result.tabs | length'
}

@test "Relative brief is refused: dispatch exits 1 saying the brief must be an absolute path, and creates no tab" {
  run dt_scm_task agent:dispatch --workspace x --cwd /tmp --name test-agent --brief brief.md
  assert_failure 1
  assert_output --partial 'must be an absolute path'
  assert_equal "$(dt_scm_calls | grep -c 'tab create' || true)" 0
  assert_equal "$(dt_scm_herdr tab list | jq -r '.result.tabs | length')" 1
}

@test "Relative brief is refused: nothing reaches herdr before the refusals of the arguments" {
  run dt_scm_task agent:dispatch --workspace clone --cwd "$DT_SCM_CLONE" --name Bad_Name --brief "$brief"
  assert_failure 1
  assert_output --partial "bad agent name 'Bad_Name'"
  run dt_scm_task agent:dispatch --workspace clone --cwd "$DT_SCM_CLONE" --name ok-name --brief "$BATS_TEST_TMPDIR/absent.md"
  assert_failure 1
  assert_output --partial 'does not exist'
  run dt_scm_task agent:dispatch --workspace clone --cwd "$BATS_TEST_TMPDIR/absent" --name ok-name --brief "$brief"
  assert_failure 1
  assert_output --partial "directory '$BATS_TEST_TMPDIR/absent' does not exist"
  assert_not_exist "$DT_SCM_HERDR/calls.log"
}

@test "dispatch refuses a workspace that is not found, and an agent name that exists, creating no tab" {
  run dt_scm_task agent:dispatch --workspace nowhere --cwd "$DT_SCM_CLONE" --name probe --brief "$brief"
  assert_failure 1
  assert_output --partial "herdr workspace 'nowhere' not found"
  dt_scm_herdr fake agent probe idle "$DT_SCM_CLONE" > /dev/null
  run dt_scm_task agent:dispatch --workspace clone --cwd "$DT_SCM_CLONE" --name probe --brief "$brief"
  assert_failure 1
  assert_output --partial "an agent named 'probe' already exists"
  assert_equal "$(dt_scm_calls | grep -c 'tab create' || true)" 0
}

@test "dispatch creates a tab in the workspace, starts the agent in its root pane, sends the brief, and prints the name" {
  run --separate-stderr dt_scm_task agent:dispatch --workspace clone --cwd "$DT_SCM_CLONE" --name probe --brief "$brief" --label shown
  assert_success
  assert_equal "$output" probe
  assert_equal "$(dt_scm_herdr tab list | jq -r '.result.tabs | map(select(.label == "shown")) | length')" 1
  assert_equal "$(dt_scm_herdr agent get probe | jq -r '.result.agent.cwd')" "$DT_SCM_CLONE"
  assert_equal "$(dt_scm_calls | grep -c '^tab create --workspace w1 --cwd .* --label shown --no-focus$')" 1
  assert_equal "$(dt_scm_calls | grep -c '^agent start probe --kind opencode --pane ')" 1
  assert_equal "$(dt_scm_calls | grep -c '^agent prompt probe Read and execute the brief at .* --wait --until working --timeout 20000$')" 1
  assert_equal "$(jq -r '.prompts[0].name' "$DT_SCM_HERDR/state.json")" probe
  assert_not_exist "$DT_SCM_HERDR/refused.log"
}

@test "dispatch --json prints the agent, workspace, tab, pane and brief" {
  run --separate-stderr dt_scm_task agent:dispatch --workspace w1 --cwd "$DT_SCM_CLONE" --name probe --brief "$brief" --json
  assert_success
  assert_equal "$(jq -r '[.agent, .workspace, .brief] | join(",")' <<< "$output")" "probe,w1,$brief"
  assert_equal "$(jq -r '.tab | startswith("w1:t")' <<< "$output")" true
}

@test "when the agent cannot start, dispatch closes the tab it created and says so" {
  run dt_scm_task FAKE_HERDR_FAIL="agent start" agent:dispatch --workspace clone --cwd "$DT_SCM_CLONE" --name probe --brief "$brief"
  assert_failure 1
  assert_output --partial "the tab it created was closed"
  assert_equal "$(dt_scm_calls | grep -c '^tab close w1:t')" 1
  assert_equal "$(dt_scm_herdr tab list | jq -r '.result.tabs | length')" 1
  assert_not_exist "$DT_SCM_HERDR/refused.log"
}

# --- One writer per worktree (group 10)

@test "A second agent is refused: a worktree that has an agent exits 1 naming it, and nothing is created" {
  local wt before pane
  wt=$(dt_scm_worktree feat/one)
  agent first working "$wt"
  pane=$(dt_scm_herdr agent get first | jq -r '.result.agent.pane_id')
  before=$(tabs)
  run dispatch "$wt" second
  assert_failure 1
  assert_output --partial "'first' (pane $pane, working)"
  assert_output --partial "$wt"
  assert_equal "$(calls_matching '^tab create ')" 0
  nothing_created
  assert_equal "$(tabs)" "$before"
  assert_equal "$(dt_scm_herdr agent list | jq -r '.result.agents | map(.name) | join(",")')" first
}

@test "A second agent is refused: whatever the state of the agent, and every agent of the worktree is named" {
  local wt
  wt=$(dt_scm_worktree feat/one)
  agent first idle "$wt"
  agent second done "$wt/sub"
  agent third unknown "$wt/sub/deeper"
  agent fourth blocked "$wt"
  run dispatch "$wt" fifth
  assert_failure 1
  assert_output --partial 'first'
  assert_output --partial 'second'
  assert_output --partial 'third'
  assert_output --partial 'fourth'
  nothing_created
}

@test "A second agent is refused: with --json, with a label and with another kind the refusal is the same" {
  local wt
  wt=$(dt_scm_worktree feat/one)
  agent first working "$wt"
  run --separate-stderr dispatch "$wt" second --json --label shown --kind opencode
  assert_failure 1
  assert_output ''
  [[ $stderr == *first* ]]
  nothing_created
}

@test "A second agent is refused: the refusals of the arguments come first, with no call to herdr" {
  local wt
  wt=$(dt_scm_worktree feat/one)
  agent first working "$wt"
  run dt_scm_task agent:dispatch --workspace clone --cwd "$wt" --name second --brief brief.md
  assert_failure 1
  assert_output --partial 'must be an absolute path'
  run dt_scm_task agent:dispatch --workspace clone --cwd "$wt" --name Bad_Name --brief "$brief"
  assert_failure 1
  assert_output --partial "bad agent name 'Bad_Name'"
  assert_not_exist "$DT_SCM_HERDR/calls.log"
}

@test "A second agent is refused: a worktree with no agent is dispatched into, so the refusal is the agent and not the worktree" {
  local wt
  wt=$(dt_scm_worktree feat/one)
  agent elsewhere working "$DT_SCM_DIR/elsewhere"
  run --separate-stderr dispatch "$wt" second
  assert_success
  assert_equal "$output" second
  assert_equal "$(calls_matching '^tab create ')" 1
  assert_equal "$(dt_scm_herdr agent get second | jq -r '.result.agent.cwd')" "$wt"
  assert_not_exist "$DT_SCM_HERDR/refused.log"
}

@test "A second agent is refused: the agent of another worktree, and the one of the main checkout, do not count" {
  local one two
  one=$(dt_scm_worktree feat/one)
  two=$(dt_scm_worktree feat/two)
  agent main-agent working "$DT_SCM_CLONE"
  agent first working "$one"
  run --separate-stderr dispatch "$two" second
  assert_success
  assert_equal "$(dt_scm_herdr agent get second | jq -r '.result.agent.cwd')" "$two"
  run dispatch "$one" third
  assert_failure 1
  assert_output --partial 'first'
  refute_output --partial 'main-agent'
}

@test "A subdirectory counts: an agent below the worktree root refuses a dispatch to the root" {
  local wt
  wt=$(dt_scm_worktree feat/one)
  agent deep working "$wt/src/deep"
  run dispatch "$wt" second
  assert_failure 1
  assert_output --partial 'deep'
  nothing_created
}

@test "A subdirectory counts: the foreground directory of an agent counts as well as its working directory" {
  local wt state=$DT_SCM_HERDR/state.json
  wt=$(dt_scm_worktree feat/one)
  agent fg idle "$DT_SCM_DIR/elsewhere"
  jq --arg d "$wt/deep" '
    (.agents | map(select(.name == "fg")) | .[0].pane_id) as $p
    | .panes |= map(if .pane_id == $p then .foreground_cwd = $d else . end)' "$state" > "$BATS_TEST_TMPDIR/state.new"
  mv -f -- "$BATS_TEST_TMPDIR/state.new" "$state"
  run dispatch "$wt" second
  assert_failure 1
  assert_output --partial 'fg'
  nothing_created
}

@test "A subdirectory counts: a dispatch to a subdirectory checks the whole worktree, the root and the other subdirectories" {
  local wt
  wt=$(dt_scm_worktree feat/one)
  mkdir -p -- "$wt/sub" "$wt/other"
  agent atroot working "$wt"
  run dispatch "$wt/sub" second
  assert_failure 1
  assert_output --partial 'atroot'
  assert_output --partial "$wt"
  nothing_created
  rm -rf -- "$DT_SCM_HERDR"
  agent sibling working "$wt/other"
  run dispatch "$wt/sub" second
  assert_failure 1
  assert_output --partial 'sibling'
  nothing_created
}

@test "A subdirectory counts: a dispatch through a link to the worktree is checked as the worktree" {
  local wt
  wt=$(dt_scm_worktree feat/one)
  ln -s -- "$wt" "$BATS_TEST_TMPDIR/link"
  agent first working "$wt"
  run dispatch "$BATS_TEST_TMPDIR/link" second
  assert_failure 1
  assert_output --partial 'first'
  nothing_created
}

@test "A shared prefix does not count: an agent in <worktree>-other, or in another worktree whose name starts the same, is not a writer" {
  local wt
  wt=$(dt_scm_worktree feat/one)
  dt_scm_worktree feat/one-two > /dev/null
  agent other working "$wt-other"
  agent sibling working "$DT_SCM_ROOT/t-one-two"
  run --separate-stderr dispatch "$wt" second
  assert_success
  assert_equal "$output" second
  assert_equal "$(calls_matching '^tab create ')" 1
}

@test "The main checkout is exempt: an agent in the main checkout does not refuse a dispatch to it" {
  agent orchestrator working "$DT_SCM_CLONE"
  run --separate-stderr dispatch "$DT_SCM_CLONE" second
  assert_success
  assert_equal "$output" second
  assert_equal "$(calls_matching '^tab create ')" 1
  assert_equal "$(dt_scm_herdr agent get second | jq -r '.result.agent.cwd')" "$DT_SCM_CLONE"
}

@test "The main checkout is exempt: a subdirectory of it too, and its agents are not even listed" {
  mkdir -p -- "$DT_SCM_CLONE/sub"
  agent orchestrator working "$DT_SCM_CLONE/sub"
  run --separate-stderr dispatch FAKE_HERDR_FAIL='agent list' "$DT_SCM_CLONE/sub" second
  assert_success
  assert_equal "$output" second
  assert_equal "$(calls_matching '^agent list$')" 0
}

@test "The main checkout is exempt: reached through a link, a relative path or a subdirectory it is still the main checkout" {
  local plain=$BATS_TEST_TMPDIR
  ln -s -- "$DT_SCM_CLONE" "$plain/mainlink"
  mkdir -p -- "$DT_SCM_CLONE/sub"
  agent orchestrator working "$DT_SCM_CLONE"
  run --separate-stderr dispatch "$plain/mainlink" via-link
  assert_success
  run --separate-stderr dispatch "$DT_SCM_CLONE/sub/../sub" via-dots
  assert_success
  assert_equal "$(calls_matching '^tab create ')" 2
  assert_equal "$(calls_matching '^agent list$')" 0
}

@test "Outside git: a directory that is not in a git repository is not checked" {
  local plain=$BATS_TEST_TMPDIR/plain
  mkdir -p -- "$plain"
  run ! git -C "$plain" rev-parse --git-dir
  agent first working "$plain"
  run --separate-stderr dispatch "$plain" second
  assert_success
  assert_equal "$output" second
  assert_equal "$(calls_matching '^agent list$')" 0
}

@test "A missing name falls back to the pane: the refusal names the pane id of an agent that has no name" {
  local wt pane state=$DT_SCM_HERDR/state.json
  wt=$(dt_scm_worktree feat/one)
  agent unnamed idle "$wt"
  pane=$(dt_scm_herdr agent get unnamed | jq -r '.result.agent.pane_id')
  jq '.agents[0].name = null' "$state" > "$BATS_TEST_TMPDIR/state.new"
  mv -f -- "$BATS_TEST_TMPDIR/state.new" "$state"
  run dispatch "$wt" second
  assert_failure 1
  assert_output --partial "pane $pane (idle)"
  refute_output --partial 'null'
  nothing_created
}

@test "Herdr unreadable: a herdr that fails, prints nothing or prints garbage at the agent list refuses, creating nothing" {
  local wt mode
  wt=$(dt_scm_worktree feat/one)
  # the same dispatch goes through when the list is readable, so the refusal is the unreadable list
  run --separate-stderr dispatch "$wt" control
  assert_success
  for mode in 'agent list' 'agent list:empty' 'agent list:garbage'; do
    rm -rf -- "$DT_SCM_HERDR"
    run dispatch "FAKE_HERDR_FAIL=$mode" "$wt" second
    assert_failure 1
    assert_output --partial 'agents'
    assert_output --partial "$wt"
    nothing_created
  done
}

@test "Herdr unreadable: the workspace and the name are looked up first, and a list that fails there is the old refusal" {
  local wt
  wt=$(dt_scm_worktree feat/one)
  run dispatch FAKE_HERDR_FAIL='workspace list' "$wt" second
  assert_failure 1
  assert_output --partial "herdr workspace 'clone' not found"
  nothing_created
}

@test "HERDR_ENV alone is not herdr: without herdr on PATH the dispatch to a worktree is refused before anything is created" {
  local wt
  wt=$(dt_scm_worktree feat/one)
  rm -f -- "$DT_SCM_BIN/herdr"
  run dispatch HERDR_ENV=1 "$wt" second
  assert_failure 1
  assert_output --partial 'herdr'
  refute_output --partial 'dispatched'
  assert_not_exist "$DT_SCM_HERDR/calls.log"
}

@test "The help of dispatch says what the check does, that the main checkout is exempt and that there is no override" {
  run dt_scm_task agent:dispatch --help
  assert_success
  # the help wraps its lines: compare it as one line, in lower case
  local flat
  flat=$(tr -s ' \n' '  ' <<< "${output,,}")
  [[ $flat == *'start an agent in another repository'* ]]
  [[ $flat == *'one agent per worktree'* ]]
  [[ $flat == *'inside a linked worktree'* ]]
  [[ $flat == *'refuses, creating nothing'* ]]
  [[ $flat == *'names each agent, or its pane when it has no name'* ]]
  [[ $flat == *'the main checkout is exempt'* ]]
  [[ $flat == *'there is no override'* ]]
  [[ $flat == *'started outside herdr is not seen'* ]]
  [[ $flat == *'cannot list its agents is a refusal'* ]]
}

@test "There is no override: the flags of dispatch are the seven of before" {
  run dt_scm_task agent:dispatch --help
  assert_success
  local flag
  for flag in --workspace --cwd --name --brief --label --kind --json; do
    assert_output --partial -- "$flag"
  done
  # the flag lines of the help: the seven, and --help
  assert_equal "$(grep -c -E '^ +(-[a-z], )?--[a-z]+' <<< "$output")" 8
}
