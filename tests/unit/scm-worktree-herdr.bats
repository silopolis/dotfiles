#!/usr/bin/env bats
# Proves the requirements of the spec global-mise-tasks that concern the herdr side of the task new: "A linked
# workspace opens only on request", "The primary workspace is resolved first", "The agent runs in the linked or the
# main workspace", "Labels and agent names come from patterns", and the scenario "The record" of "A worker is
# recorded and found again" (finding the worker again, and closing it, is the business of rm and ls: group 8 and 9).
# Each test name starts with the title of its scenario; the tests that follow a title with a colon prove what the
# scenario leaves to the code (a failing herdr, a missing value, the order of the refusals).
#
# The herdr is the fake of tests/helpers/fake-herdr, first on PATH as `herdr`: it keeps its state in the test's
# directory, logs every call (dt_scm_calls), and never lets a close past the checks of the tasks. The real herdr is
# never reached: the PATH of the harness holds the fake only. The scratch repository is `clone`, its repository name
# is `origin`, the primary workspace of the fake is w1, a linked workspace that `worktree open` makes is w2, and the
# worktrees are <root>/t-<stem> (new_task gives the prefix t).
#
# "Nothing is created" is checked by nothing_made: no branch, no worktree, no directory, and no call of the fake
# that writes (open, create, start, prompt, close, move).

load ../helpers/bats/load

bats_require_minimum_version 1.5.0

setup() {
  require_tool usage git jq mise
  setup_scratch
  dt_scm_setup "$BATS_TEST_TMPDIR/scm"
}

# new_task [VAR=value ...] BRANCH [ARGS...]: the task new, prefix t (the worktree is <root>/t-<stem>)
new_task() {
  local lead=()
  while [[ ${1:-} =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; do
    lead+=("$1")
    shift
  done
  dt_scm_task ${lead[@]+"${lead[@]}"} scm:worktree:new "$1" --prefix t "${@:2}"
}

# the calls of the fake that write
WRITES='^(worktree open|tab create|agent start|agent prompt|workspace close|tab close|pane move)'

# nothing_made BRANCH DIRECTORY: a refused new made no branch, no worktree and no directory, and no write call
nothing_made() {
  assert_equal "$(dt_scm_git branch --list "$1" | wc -l)" 0
  assert_equal "$(dt_scm_git worktree list | wc -l)" 1
  assert_not_exist "$DT_SCM_ROOT/$2"
  assert_equal "$(dt_scm_calls | grep -c -E "$WRITES" || true)" 0
  assert_not_exist "$DT_SCM_HERDR/refused.log"
}

# calls_matching PATTERN: how many calls of the fake match the extended pattern
calls_matching() {
  dt_scm_calls | grep -c -E "$1" || true
}

# record_of WORKTREE: the worker record file of the worktree's git directory
record_of() {
  printf '%s/herdr-worker' "$(dt_scm_git -C "$1" rev-parse --absolute-git-dir)"
}

# value_of WORKTREE KEY: a key of the record, read with the helper
value_of() {
  dt_scm_run bash -c '. "$MISE_CONFIG_DIR/lib/scm.sh"; scm_worker_get "$1" "$2"' _ "$1" "$2"
}

# --- A linked workspace opens only on request

@test "No flag, no herdr call: new exits 0 and the fake herdr's log does not exist" {
  run --separate-stderr new_task feat/p
  assert_success
  assert_output "$DT_SCM_ROOT/t-p"
  assert_not_exist "$DT_SCM_HERDR/calls.log"
  assert_not_exist "$(record_of "$DT_SCM_ROOT/t-p")"
}

@test "No flag, no herdr call: --workspace, --label, --task, --role and --agent-in alone call nothing, evaluate no pattern and read no setting" {
  dt_scm_project_toml "$(printf '[vars]\nscm_label_pattern = '"'"'T-{task}-{role}'"'"'\nscm_agent_pattern = '"'"'{role}'"'"'\nscm_agent_in = '"'"'sideways'"'"'\n')"
  run --separate-stderr new_task feat/p --workspace nope --label mine --agent-in main --json
  assert_success
  assert_not_exist "$DT_SCM_HERDR/calls.log"
  assert_equal "$(jq -r '[.workspace, .placement, .tab, .pane, .agent] | join("|")' <<< "$output")" '||||'
  assert_equal "$(jq -r '.path' <<< "$output")" "$DT_SCM_ROOT/t-p"
}

@test "Open only: one worktree open with the primary workspace, the path, the label and --no-focus, no tab, no agent, no --trust-repository" {
  run --separate-stderr new_task feat/o --open --json
  assert_success
  local ws
  ws=$(jq -r .workspace <<< "$output")
  assert_equal "$ws" w2
  assert_equal "$(calls_matching '^worktree open ')" 1
  assert_equal "$(calls_matching "^worktree open --workspace w1 --path $DT_SCM_ROOT/t-o --label t-o --no-focus\$")" 1
  assert_equal "$(calls_matching '^tab create')" 0
  assert_equal "$(calls_matching '^agent ')" 0
  assert_equal "$(calls_matching 'trust-repository')" 0
  assert_not_exist "$DT_SCM_HERDR/refused.log"
  # the id comes from the worktree list, which says the workspace is open on the path
  assert_equal "$(dt_scm_herdr worktree list --cwd "$DT_SCM_CLONE" | jq -r --arg p "$DT_SCM_ROOT/t-o" '.result.worktrees[] | select(.path == $p) | .open_workspace_id')" "$ws"
  assert_equal "$(jq -r '[.tab, .pane, .agent, .placement] | join("|")' <<< "$output")" '|||'
  # the workspace keeps its root tab and nothing else
  assert_equal "$(dt_scm_herdr tab list --workspace "$ws" | jq '.result.tabs | length')" 1
}

@test "Open only: --label names the workspace, and the pattern default is the worktree name" {
  run --separate-stderr new_task feat/o --open --label 'my label'
  assert_success
  assert_equal "$(calls_matching "^worktree open --workspace w1 --path $DT_SCM_ROOT/t-o --label my label --no-focus\$")" 1
}

@test "Herdr missing: --open, --agent-kind and --tab exit 1 naming herdr, and create nothing" {
  rm -f -- "$DT_SCM_BIN/herdr"
  local flag
  for flag in --open '--agent-kind opencode' --tab; do
    # shellcheck disable=SC2086
    run new_task feat/n $flag
    assert_failure 1
    assert_output --partial 'herdr'
    nothing_made feat/n t-n
  done
}

@test "Herdr fails after the worktree exists: a failing worktree open exits 1, names the worktree, leaves it in place and writes no record" {
  run new_task FAKE_HERDR_FAIL="worktree open" feat/f --open
  assert_failure 1
  assert_output --partial "$DT_SCM_ROOT/t-f"
  assert_equal "$(dt_scm_git worktree list | grep -c 't-f')" 1
  assert_equal "$(dt_scm_git branch --list feat/f | wc -l)" 1
  assert_not_exist "$(record_of "$DT_SCM_ROOT/t-f")"
  assert_equal "$(calls_matching 'trust-repository')" 0
}

@test "Herdr fails after the worktree exists: a workspace id that cannot be read back leaves a record, so that rm can find the workspace by its path" {
  local mode
  for mode in error empty garbage; do
    rm -rf -- "$DT_SCM_HERDR"
    run new_task "FAKE_HERDR_FAIL=worktree list:$mode:after=1" "feat/f$mode" --open
    assert_failure 1
    assert_output --partial "$DT_SCM_ROOT/t-f$mode"
    assert_output --partial 'workspace'
    assert_equal "$(dt_scm_git worktree list | grep -c "t-f$mode")" 1
    # the workspace was opened and nobody knows its id: the record says the tasks made it
    assert_equal "$(calls_matching '^worktree open ')" 1
    assert_equal "$(value_of "$DT_SCM_ROOT/t-f$mode" primary)" w1
    assert_equal "$(value_of "$DT_SCM_ROOT/t-f$mode" label)" "t-f$mode"
    assert_equal "$(value_of "$DT_SCM_ROOT/t-f$mode" workspace)" ''
  done
}

@test "Herdr fails after the worktree exists: a failing worker tab names the worktree and the linked workspace, and the record keeps the workspace" {
  run new_task FAKE_HERDR_FAIL="tab create" feat/f --agent-kind opencode --agent-name demo-f
  assert_failure 1
  assert_output --partial "$DT_SCM_ROOT/t-f"
  assert_output --partial w2
  assert_equal "$(dt_scm_git worktree list | grep -c 't-f')" 1
  assert_equal "$(value_of "$DT_SCM_ROOT/t-f" workspace)" w2
  assert_equal "$(value_of "$DT_SCM_ROOT/t-f" tab)" ''
  assert_equal "$(value_of "$DT_SCM_ROOT/t-f" agent)" ''
  assert_not_exist "$(dt_scm_git -C "$DT_SCM_ROOT/t-f" rev-parse --absolute-git-dir)/herdr-tab"
  assert_equal "$(calls_matching '^agent start')" 0
}

@test "Herdr fails after the worktree exists: a worker tab whose answer is empty or not JSON is a failure that names what exists" {
  local mode
  for mode in empty garbage; do
    rm -rf -- "$DT_SCM_HERDR"
    run new_task "FAKE_HERDR_FAIL=tab create:$mode" "feat/g$mode" --tab
    assert_failure 1
    assert_output --partial "$DT_SCM_ROOT/t-g$mode"
    assert_output --partial 'workspace w2'
    assert_equal "$(dt_scm_git worktree list | grep -c "t-g$mode")" 1
    assert_equal "$(calls_matching '^agent start')" 0
  done
}

@test "Herdr fails after the worktree exists: a failing agent start names the worker tab and keeps it in the record" {
  run --separate-stderr new_task FAKE_HERDR_FAIL="agent start" feat/f --agent-kind opencode --agent-name demo-f --json
  assert_failure 1
  [[ $stderr == *"$DT_SCM_ROOT/t-f"* ]]
  local tab
  tab=$(value_of "$DT_SCM_ROOT/t-f" tab)
  [[ -n $tab ]]
  [[ $stderr == *"$tab"* ]]
  assert_equal "$(cat "$(dt_scm_git -C "$DT_SCM_ROOT/t-f" rev-parse --absolute-git-dir)/herdr-tab")" "$tab"
  assert_equal "$(value_of "$DT_SCM_ROOT/t-f" agent)" ''
  assert_equal "$(value_of "$DT_SCM_ROOT/t-f" placement)" linked
}

# --- The primary workspace is resolved first

@test "No primary workspace: --open, --tab and --agent-kind exit 1 naming the missing workspace, and nothing is created or opened" {
  local flag
  for flag in --open --tab '--agent-kind opencode'; do
    # shellcheck disable=SC2086
    run new_task FAKE_HERDR_NO_PRIMARY=1 feat/a $flag
    assert_failure 1
    assert_output --partial 'workspace'
    assert_output --partial "$DT_SCM_CLONE"
    nothing_made feat/a t-a
    assert_equal "$(calls_matching '^worktree open')" 0
  done
}

@test "No primary workspace: a herdr whose worktree list fails, prints nothing or prints garbage is no primary workspace, and nothing is created" {
  local mode
  for mode in 'worktree list' 'worktree list:empty' 'worktree list:garbage'; do
    rm -rf -- "$DT_SCM_HERDR"
    run new_task "FAKE_HERDR_FAIL=$mode" feat/a --open
    assert_failure 1
    assert_output --partial 'workspace'
    nothing_made feat/a t-a
  done
}

@test "Unknown workspace: --workspace nope exits 1 with the name in the message, and nothing is created" {
  run new_task feat/b --tab --workspace nope
  assert_failure 1
  assert_output --partial "herdr workspace 'nope' not found"
  nothing_made feat/b t-b
}

@test "Unknown workspace: a herdr that cannot list its workspaces refuses as well" {
  local mode
  for mode in 'workspace list' 'workspace list:empty' 'workspace list:garbage'; do
    rm -rf -- "$DT_SCM_HERDR"
    run new_task "FAKE_HERDR_FAIL=$mode" feat/b --open --workspace w1
    assert_failure 1
    assert_output --partial "herdr workspace 'w1' not found"
    nothing_made feat/b t-b
  done
}

@test "Another workspace than the primary: --workspace other exits 1 naming other and the primary workspace, and nothing is created" {
  dt_scm_herdr fake workspace other "$DT_SCM_DIR" > /dev/null
  run new_task feat/c --open --workspace other
  assert_failure 1
  assert_output --partial 'other'
  assert_output --partial 'w1'
  assert_output --partial 'primary'
  nothing_made feat/c t-c
}

@test "Another workspace than the primary: the primary named by its id or its label is accepted" {
  run --separate-stderr new_task feat/c1 --open --workspace w1
  assert_success
  run --separate-stderr new_task feat/c2 --open --workspace clone
  assert_success
  assert_equal "$(calls_matching '^worktree open --workspace w1 ')" 2
}

@test "The environment variable is ignored: HERDR_WORKSPACE_ID naming another workspace changes nothing, the open goes to the primary" {
  dt_scm_herdr fake workspace other "$DT_SCM_DIR" > /dev/null
  run --separate-stderr new_task HERDR_WORKSPACE_ID=w2 feat/d --open --json
  assert_success
  assert_equal "$(calls_matching "^worktree open --workspace w1 --path $DT_SCM_ROOT/t-d ")" 1
  assert_equal "$(calls_matching '^worktree open --workspace w2')" 0
  # and a variable that names nothing is as harmless, with --tab
  run --separate-stderr new_task HERDR_WORKSPACE_ID=nope feat/e --tab
  assert_success
}

@test "The environment variable is ignored: run from a linked worktree, the worktree goes under the primary workspace of the repository" {
  run --separate-stderr new_task feat/first --open
  assert_success
  DT_SCM_CWD=$DT_SCM_ROOT/t-first run --separate-stderr new_task HERDR_WORKSPACE_ID=w2 feat/second --open
  assert_success
  assert_equal "$(calls_matching "^worktree open --workspace w1 --path $DT_SCM_ROOT/t-second ")" 1
}

# --- The agent runs in the linked or the main workspace

@test "Default placement is linked: the worker tab is made in the linked workspace, the agent starts in its root pane and the linked workspace's own root pane holds none" {
  run --separate-stderr new_task feat/a --agent-kind opencode --agent-name demo-a --json
  assert_success
  local ws tab pane
  ws=$(jq -r .workspace <<< "$output")
  tab=$(jq -r .tab <<< "$output")
  pane=$(jq -r .pane <<< "$output")
  assert_equal "$ws" w2
  assert_equal "$(jq -r .placement <<< "$output")" linked
  assert_equal "$(jq -r .agent <<< "$output")" demo-a
  assert_equal "$(calls_matching "^tab create --workspace $ws --cwd $DT_SCM_ROOT/t-a --label t-a --no-focus\$")" 1
  assert_equal "$(calls_matching '^agent start ')" 1
  assert_equal "$(calls_matching "^agent start demo-a --kind opencode --pane $pane\$")" 1
  assert_equal "$(dt_scm_herdr agent get demo-a | jq -r '[.result.agent.workspace_id, .result.agent.tab_id] | join(" ")')" "$ws $tab"
  # two tabs in the linked workspace, and the agent is in the second one
  assert_equal "$(dt_scm_herdr tab list --workspace "$ws" | jq '.result.tabs | length')" 2
  assert_equal "$(dt_scm_herdr pane list --workspace "$ws" | jq '[.result.panes[] | select(.agent != null)] | length')" 1
  assert_equal "$(dt_scm_herdr pane list --workspace "$ws" | jq -r --arg t "$tab" '.result.panes[] | select(.agent != null) | .tab_id')" "$tab"
  # nothing was added to the primary workspace, and the fake refused nothing
  assert_equal "$(dt_scm_herdr tab list --workspace w1 | jq '.result.tabs | length')" 1
  assert_equal "$(calls_matching 'trust-repository')" 0
  assert_not_exist "$DT_SCM_HERDR/refused.log"
}

@test "Default placement is linked: the JSON keeps path, branch, name, tab, pane and agent, adds workspace and placement, and stays on several lines" {
  run --separate-stderr new_task feat/a --agent-kind opencode --agent-name demo-a --json
  assert_success
  assert_equal "$(jq -r 'keys | join(",")' <<< "$output")" 'agent,branch,name,pane,path,placement,tab,workspace'
  assert_equal "$(jq -r '.path' <<< "$output")" "$DT_SCM_ROOT/t-a"
  assert_equal "$(jq -r '.branch' <<< "$output")" feat/a
  assert_equal "$(jq -r '.name' <<< "$output")" t-a
  [[ $(wc -l <<< "$output") -gt 1 ]]
}

@test "Placement main: the worker tab is made in the primary workspace with the worktree as its directory, the placement is main and the workspace is the linked one" {
  run --separate-stderr new_task feat/b --agent-kind opencode --agent-in main --agent-name demo-b --json
  assert_success
  local ws
  ws=$(jq -r .workspace <<< "$output")
  assert_equal "$ws" w2
  assert_equal "$(jq -r .placement <<< "$output")" main
  assert_equal "$(calls_matching "^tab create --workspace w1 --cwd $DT_SCM_ROOT/t-b --label t-b --no-focus\$")" 1
  assert_equal "$(calls_matching '^tab create ')" 1
  assert_equal "$(dt_scm_herdr agent get demo-b | jq -r '.result.agent.workspace_id')" w1
  assert_equal "$(dt_scm_herdr tab list --workspace "$ws" | jq '.result.tabs | length')" 1
  assert_equal "$(dt_scm_herdr tab list --workspace w1 | jq '.result.tabs | length')" 2
}

@test "Tab means main: --tab makes a worker tab in the primary workspace and a linked workspace, and starts no agent" {
  run --separate-stderr new_task feat/c --tab --json
  assert_success
  assert_equal "$(jq -r .placement <<< "$output")" main
  assert_equal "$(jq -r .workspace <<< "$output")" w2
  assert_equal "$(jq -r .agent <<< "$output")" ''
  [[ $(jq -r .tab <<< "$output") == w1:* ]]
  assert_equal "$(calls_matching '^worktree open ')" 1
  assert_equal "$(calls_matching "^tab create --workspace w1 --cwd $DT_SCM_ROOT/t-c ")" 1
  assert_equal "$(calls_matching '^agent start')" 0
}

@test "Tab means main: --tab with --agent-in linked exits 1 naming both options, and creates nothing" {
  run new_task feat/d --tab --agent-in linked
  assert_failure 1
  assert_output --partial '--tab'
  assert_output --partial '--agent-in'
  nothing_made feat/d t-d
  # also with an agent, and whatever the project setting says
  dt_scm_project_var scm_agent_in linked
  run new_task feat/d --tab --agent-kind opencode --agent-in linked
  assert_failure 1
  nothing_made feat/d t-d
}

@test "Tab means main: --tab with --agent-kind starts the agent in the primary workspace, and --agent-in main with --tab is accepted" {
  run --separate-stderr new_task feat/e --tab --agent-kind opencode --agent-name demo-e --agent-in main --json
  assert_success
  assert_equal "$(jq -r .placement <<< "$output")" main
  assert_equal "$(dt_scm_herdr agent get demo-e | jq -r '.result.agent.workspace_id')" w1
}

@test "Tab means main: an --agent-in that is neither linked nor main is refused, and creates nothing" {
  run new_task feat/d --open --agent-in sideways
  assert_failure 1
  assert_output --partial 'sideways'
  assert_output --partial '--agent-in'
  nothing_made feat/d t-d
}

@test "The project setting and the flag: scm_agent_in decides the placement, and --agent-in wins over it" {
  dt_scm_project_var scm_agent_in main
  run --separate-stderr new_task feat/e --agent-kind opencode --agent-name demo-e --json
  assert_success
  assert_equal "$(jq -r .placement <<< "$output")" main
  run --separate-stderr new_task feat/f --agent-kind opencode --agent-name demo-f --agent-in linked --json
  assert_success
  assert_equal "$(jq -r .placement <<< "$output")" linked
}

@test "The project setting and the flag: --tab wins over a setting of linked, a global setting is the default, and a project setting wins over it" {
  dt_scm_project_var scm_agent_in linked
  run --separate-stderr new_task feat/g --tab --json
  assert_success
  assert_equal "$(jq -r .placement <<< "$output")" main
  dt_scm_project_toml ''
  dt_scm_global_var scm_agent_in main
  run --separate-stderr new_task feat/h --agent-kind opencode --agent-name demo-h --json
  assert_success
  assert_equal "$(jq -r .placement <<< "$output")" main
  dt_scm_project_var scm_agent_in linked
  run --separate-stderr new_task feat/i --agent-kind opencode --agent-name demo-i --json
  assert_success
  assert_equal "$(jq -r .placement <<< "$output")" linked
}

@test "The project setting and the flag: a setting that is neither linked nor main is refused naming scm_agent_in, and creates nothing" {
  dt_scm_project_var scm_agent_in sideways
  run new_task feat/j --agent-kind opencode
  assert_failure 1
  assert_output --partial 'scm_agent_in'
  assert_output --partial 'sideways'
  nothing_made feat/j t-j
  # --agent-in names the placement, so the setting is not read
  run --separate-stderr new_task feat/k --agent-kind opencode --agent-name demo-k --agent-in linked
  assert_success
}

@test "The environment reaches the agent: --env pairs and the hook's environment file go to the worker tab, and the workspace open carries none" {
  dt_scm_project_toml "$(printf '[tasks."scm:worktree:hook:post-create"]\nrun = '"'"'echo B=2 >> "$WT_ENV_FILE"'"'"'\n')"
  run --separate-stderr new_task feat/f --agent-kind opencode --agent-name demo-f --env A=1
  assert_success
  assert_equal "$(calls_matching '^tab create .* --env A=1 --env B=2 --no-focus$')" 1
  assert_equal "$(dt_scm_calls | grep '^worktree open' | grep -c -e '--env' || true)" 0
  assert_equal "$(jq -c '[.panes[] | select(._env | length > 0) | ._env] | .[0]' "$DT_SCM_HERDR/state.json")" '["A=1","B=2"]'
}

@test "The agent keeps its arguments after -- and the first prompt, which goes through the unchanged prompt helper" {
  run --separate-stderr new_task feat/g --agent-kind opencode --agent-name demo-g --prompt 'do the work' -- --agent plan
  assert_success
  assert_equal "$(calls_matching '^agent start demo-g --kind opencode --pane [^ ]+ -- --agent plan$')" 1
  assert_equal "$(calls_matching '^agent prompt demo-g do the work --wait --until working --timeout 20000$')" 1
  assert_equal "$(jq -r '.prompts[0].text' "$DT_SCM_HERDR/state.json")" 'do the work'
}

@test "The agent keeps its arguments after -- and the first prompt: a prompt that cannot be sent is a warning, and new still succeeds" {
  run --separate-stderr new_task FAKE_HERDR_FAIL="agent prompt" feat/g --agent-kind opencode --agent-name demo-g --prompt 'do the work'
  assert_success
  [[ $stderr == *"could not send the prompt to 'demo-g'"* ]]
}

# --- Labels and agent names come from patterns

patterns() {
  dt_scm_project_toml "$(printf '[vars]\nscm_label_pattern = '"'"'T-{task}-{role}'"'"'\nscm_agent_pattern = '"'"'{repo}-t{task}-{role}'"'"'\n')"
}

@test "Patterns with a task and a role: the label is on the workspace and the worker tab, the agent name is made from the pattern" {
  patterns
  run --separate-stderr new_task feat/p --agent-kind opencode --task 036 --role lead --json
  assert_success
  assert_equal "$(calls_matching '^worktree open .* --label T-036-lead --no-focus$')" 1
  assert_equal "$(calls_matching '^tab create .* --label T-036-lead --no-focus$')" 1
  assert_equal "$(jq -r .agent <<< "$output")" origin-t036-lead
  assert_equal "$(calls_matching '^agent start origin-t036-lead ')" 1
}

@test "Patterns with a task and a role: a role keeps its case in the label and is lowercased in the agent name" {
  patterns
  run --separate-stderr new_task feat/p --agent-kind opencode --task 036 --role Lead --json
  assert_success
  assert_equal "$(calls_matching '^worktree open .* --label T-036-Lead --no-focus$')" 1
  assert_equal "$(jq -r .agent <<< "$output")" origin-t036-lead
}

@test "Patterns with a task and a role: an ampersand in a value is an ampersand in the label" {
  dt_scm_project_var scm_label_pattern 'T-{task}-{role}'
  run --separate-stderr new_task feat/p --open --task 036 --role 'a&b'
  assert_success
  assert_equal "$(calls_matching '^worktree open .* --label T-036-a&b --no-focus$')" 1
}

@test "Patterns with a task and a role: {repo}, {name} and {stem} are the repository, the worktree name and its stem, and a global pattern is the default" {
  dt_scm_global_var scm_label_pattern '{repo}/{name}/{stem}'
  run --separate-stderr new_task feat/p-q --open
  assert_success
  assert_equal "$(calls_matching '^worktree open .* --label origin/t-p-q/p-q --no-focus$')" 1
  dt_scm_project_var scm_label_pattern 'project-{stem}'
  run --separate-stderr new_task feat/r --open
  assert_success
  assert_equal "$(calls_matching '^worktree open .* --label project-r --no-focus$')" 1
}

@test "A missing flag is refused: a pattern that uses {role} without --role exits 1 naming --role, and nothing is created" {
  patterns
  run new_task feat/q --agent-kind opencode --task 036
  assert_failure 1
  assert_output --partial '--role'
  nothing_made feat/q t-q
  run new_task feat/q --agent-kind opencode --role lead
  assert_failure 1
  assert_output --partial '--task'
  nothing_made feat/q t-q
}

@test "A missing flag is refused: the label pattern counts as soon as a linked workspace opens, the agent pattern only when an agent starts" {
  dt_scm_project_toml "$(printf '[vars]\nscm_label_pattern = '"'"'{role}'"'"'\nscm_agent_pattern = '"'"'x-{role}'"'"'\n')"
  run new_task feat/r --open
  assert_failure 1
  assert_output --partial '--role'
  nothing_made feat/r t-r
  # with a label that does not need the role, --open evaluates no agent pattern
  run --separate-stderr new_task feat/q --open --label mine
  assert_success
  assert_equal "$(calls_matching '^worktree open .* --label mine --no-focus$')" 1
}

@test "The flags win: --label and --agent-name are used as given, and the patterns are not evaluated, so no --task or --role is needed" {
  patterns
  run --separate-stderr new_task feat/r --agent-kind opencode --label mine --agent-name my-agent --json
  assert_success
  assert_equal "$(calls_matching '^worktree open .* --label mine --no-focus$')" 1
  assert_equal "$(calls_matching '^tab create .* --label mine --no-focus$')" 1
  assert_equal "$(jq -r .agent <<< "$output")" my-agent
}

@test "An invalid result is refused: a pattern that makes a name longer than 32 characters exits 1 naming the pattern and the name, and nothing is created" {
  dt_scm_project_var scm_agent_pattern '{name}-{role}-with-a-very-long-tail'
  # no --prefix: the worktree name is origin-s, so the name that the pattern makes is 35 characters long
  run dt_scm_task scm:worktree:new feat/s --agent-kind opencode --role lead
  assert_failure 1
  assert_output --partial '{name}-{role}-with-a-very-long-tail'
  assert_output --partial 'origin-s-lead-with-a-very-long-tail'
  nothing_made feat/s origin-s
}

@test "An invalid result is refused: a name that starts with a digit or holds a dot, and a placeholder that does not exist" {
  dt_scm_project_var scm_agent_pattern '{task}-x'
  run new_task feat/s --agent-kind opencode --task 5
  assert_failure 1
  assert_output --partial '5-x'
  nothing_made feat/s t-s
  dt_scm_project_var scm_agent_pattern '{taks}'
  run new_task feat/s --agent-kind opencode --task 5
  assert_failure 1
  assert_output --partial '{taks}'
  nothing_made feat/s t-s
  dt_scm_project_var scm_label_pattern 'T-{taks}'
  run new_task feat/s --open
  assert_failure 1
  assert_output --partial '{taks}'
  nothing_made feat/s t-s
}

@test "An invalid result is refused: an --agent-name that is not valid is refused before the worktree is made" {
  local bad
  for bad in Bad_Name 1abc 'a.b' a0123456789012345678901234567890123; do
    run new_task feat/s --agent-kind opencode --agent-name "$bad"
    assert_failure 1
    assert_output --partial "bad agent name '$bad'"
    nothing_made feat/s t-s
  done
}

@test "A taken name is refused first: an agent that holds the name stops new before the worktree, the workspace or the tab exist" {
  dt_scm_herdr fake agent demo-t idle "$DT_SCM_CLONE" > /dev/null
  run new_task feat/t --agent-kind opencode --agent-name demo-t
  assert_failure 1
  assert_output --partial 'demo-t'
  nothing_made feat/t t-t
}

@test "A taken name is refused first: the name that a pattern made counts as well" {
  dt_scm_project_var scm_agent_pattern 'p-{role}'
  dt_scm_herdr fake agent p-lead idle "$DT_SCM_CLONE" > /dev/null
  run new_task feat/t --agent-kind opencode --role lead
  assert_failure 1
  assert_output --partial 'p-lead'
  nothing_made feat/t t-t
}

@test "A taken name is refused first: a herdr that cannot answer the question refuses too, and an unknown agent is a free name" {
  local mode
  for mode in 'agent get' 'agent get:empty' 'agent get:garbage'; do
    rm -rf -- "$DT_SCM_HERDR"
    run new_task "FAKE_HERDR_FAIL=$mode" feat/t --agent-kind opencode --agent-name demo-t
    assert_failure 1
    assert_output --partial 'demo-t'
    nothing_made feat/t t-t
  done
  rm -rf -- "$DT_SCM_HERDR"
  run --separate-stderr new_task FAKE_HERDR_FAIL="agent get:error=agent_not_found" feat/t --agent-kind opencode --agent-name demo-t
  assert_success
  assert_equal "$(calls_matching '^agent start demo-t ')" 1
}

@test "A taken name is refused first: a name is only looked up when an agent will start" {
  dt_scm_herdr fake agent demo-t idle "$DT_SCM_CLONE" > /dev/null
  run --separate-stderr new_task feat/t --open --agent-name demo-t
  assert_success
  assert_equal "$(calls_matching '^agent get')" 0
}

@test "Without a pattern the name is derived as before: the worktree name lowercased, with anything else turned into a dash" {
  run --separate-stderr dt_scm_task scm:worktree:new feat/Mixed.Case --prefix demo --agent-kind opencode --json
  assert_success
  assert_equal "$(jq -r .agent <<< "$output")" demo-mixed-case
  assert_equal "$(calls_matching '^agent start demo-mixed-case ')" 1
}

# --- A worker is recorded and found again

@test "The record: the file holds one line for each of agent, placement, label, workspace, primary and tab, and herdr-tab holds the worker tab" {
  run --separate-stderr dt_scm_task scm:worktree:new feat/r --prefix demo --agent-kind opencode --agent-name demo-r --agent-in main --json
  assert_success
  local wt=$DT_SCM_ROOT/demo-r tab ws
  tab=$(jq -r .tab <<< "$output")
  ws=$(jq -r .workspace <<< "$output")
  local gitdir
  gitdir=$(dt_scm_git -C "$wt" rev-parse --absolute-git-dir)
  assert_equal "$(cat "$gitdir/herdr-worker")" "$(printf 'agent=demo-r\nplacement=main\nlabel=demo-r\nworkspace=%s\nprimary=w1\ntab=%s' "$ws" "$tab")"
  assert_equal "$(cat "$gitdir/herdr-tab")" "$tab"
  [[ $tab == w1:* ]]
  assert_equal "$ws" w2
}

@test "The record: with the default placement the tab is the linked workspace's worker tab" {
  run --separate-stderr new_task feat/r --agent-kind opencode --agent-name demo-r --json
  assert_success
  local wt=$DT_SCM_ROOT/t-r
  assert_equal "$(value_of "$wt" placement)" linked
  assert_equal "$(value_of "$wt" tab)" "$(jq -r .tab <<< "$output")"
  [[ $(value_of "$wt" tab) == w2:* ]]
  assert_equal "$(cat "$(dt_scm_git -C "$wt" rev-parse --absolute-git-dir)/herdr-tab")" "$(jq -r .tab <<< "$output")"
}

@test "The record: --open alone records the workspace and no worker, and writes no herdr-tab" {
  run --separate-stderr new_task feat/r --open --json
  assert_success
  local wt=$DT_SCM_ROOT/t-r
  assert_equal "$(cat "$(record_of "$wt")")" "$(printf 'agent=\nplacement=\nlabel=t-r\nworkspace=w2\nprimary=w1\ntab=')"
  assert_not_exist "$(dt_scm_git -C "$wt" rev-parse --absolute-git-dir)/herdr-tab"
}

@test "The record: a label with a quote, a dollar, a backslash and a newline is stored and read back as text, and nothing is run" {
  local label=$'q"uo\'te $(touch '"$BATS_TEST_TMPDIR"'/ran) `x` \\back\nsecond line'
  run --separate-stderr new_task feat/r --open --label "$label"
  assert_success
  local out
  out=$(value_of "$DT_SCM_ROOT/t-r" label; printf x)
  assert_equal "$out" "${label}x"
  assert_not_exist "$BATS_TEST_TMPDIR/ran"
  assert_equal "$(wc -l < "$(record_of "$DT_SCM_ROOT/t-r")")" 6
}

# --- the options

@test "the help of new names every flag of the herdr side, and no longer names HERDR_WORKSPACE_ID" {
  run dt_scm_task scm:worktree:new --help
  assert_success
  local flag
  for flag in --open --tab --workspace --label --env --agent-kind --agent-name --agent-in --task --role; do
    assert_output --partial -- "$flag"
  done
  refute_output --partial 'HERDR_WORKSPACE_ID'
  assert_output --partial 'scm_label_pattern'
  assert_output --partial 'scm_agent_pattern'
  assert_output --partial 'scm_agent_in'
}
