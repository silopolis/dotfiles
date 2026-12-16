#!/usr/bin/env bats
# Proves the scenario "Relative brief is refused" of the spec global-mise-tasks, and the other refusals and the
# flow of agent:dispatch as they are today (the requirement "Dispatching an agent"), on the task as it is: the
# change unify-worktree-tasks adds a refusal to it (one writer per worktree), and these tests are the net.
#
# The target workspace is the primary workspace of the fake herdr (id w1, labelled with the directory name of the
# scratch clone, "clone"); every call that the task makes is in the call log of the fake.

load ../helpers/bats/load

bats_require_minimum_version 1.5.0

setup() {
  require_tool usage git jq mise
  setup_scratch
  dt_scm_setup "$BATS_TEST_TMPDIR/scm"
  brief=$BATS_TEST_TMPDIR/brief.md
  printf 'Do the thing.\n' > "$brief"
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
