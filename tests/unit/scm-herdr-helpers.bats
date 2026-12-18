#!/usr/bin/env bats
# Proves the herdr helpers of home/dot_config/mise/lib/scm.sh that the task new (group 7), rm and done (group 8), ls
# (group 9) and agent:dispatch (group 10) build on: scm_herdr_available, scm_primary_workspace, scm_worktree_workspace,
# scm_agents_in (tasks 6.2) and, added by group 7 for the task new, scm_agent_taken, the record of a worker scm_worker_write and scm_worker_get (6.3), and the patterns
# scm_expand_pattern, scm_valid_agent_name and scm_agent_name (6.4).
#
# Each helper runs in the world of tests/helpers/scm.sh, against the fake herdr: a herdr that fails, prints nothing or
# prints something that is not JSON is a case of every helper that reads an answer, and none of them may then say
# "nothing there" (a lookup that failed is not an empty one) or make anything (no helper here creates or closes).
#
# The contracts, as tested:
#   scm_herdr_available                 0 when herdr resolves on PATH, else 1
#   scm_primary_workspace MAIN          prints the source workspace id; 1 and `error:` when none or unreadable
#   scm_worktree_workspace MAIN PATH    prints the workspace open on PATH; 1 none is open, 2 herdr could not be read
#   scm_agents_in PATH                  lines name, pane, tab, workspace, status (tab separated); 1 when unreadable
#   scm_agent_taken NAME                0 a live agent holds the name, 1 none does (herdr says agent_not_found), 2 unknown
#   scm_worker_write PATH KEY=VALUE...  replaces <gitdir>/herdr-worker; scm_worker_get PATH KEY prints a value, or 1
#   scm_expand_pattern PATTERN K=V...   the expansion; 1 a placeholder has no value (its name is printed), 2 unknown
#   scm_agent_name PATTERN K=V...       the agent name; 1 and 2 as above, 3 the result is not a valid name (printed)

load ../helpers/bats/load

bats_require_minimum_version 1.5.0

setup() {
  require_tool usage git jq mise
  setup_scratch
  dt_scm_setup "$BATS_TEST_TMPDIR/scm"
}

# helper [VAR=value ...] FUNCTION [ARGS...]: a function of lib/scm.sh, run in the world of the harness, in the clone
helper() {
  local lead=()
  while [[ ${1:-} =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; do
    lead+=("$1")
    shift
  done
  dt_scm_run ${lead[@]+"${lead[@]}"} bash -c '. "$MISE_CONFIG_DIR/lib/scm.sh"; "$@"' _ "$@"
}

# calls_other_than PATTERN: how many calls of the fake's log do not match the pattern
calls_other_than() {
  dt_scm_calls | grep -c -v -e "$1" || true
}

# open_worktree STEM: a worktree t-STEM made by the task new (no herdr), then opened as a workspace by the fake;
# sets WT (the path) and WS (the id of the workspace the fake made)
open_worktree() {
  WT=$(dt_scm_worktree "feat/$1")
  WS=$(dt_scm_herdr worktree open --workspace w1 --path "$WT" --label "label-$1" --no-focus | jq -r '.result.workspace.workspace_id')
}

# --- scm_herdr_available

@test "scm_herdr_available: succeeds when herdr is on PATH, and makes no call" {
  run helper scm_herdr_available
  assert_success
  assert_not_exist "$DT_SCM_HERDR/calls.log"
}

@test "scm_herdr_available: fails when herdr is not on PATH" {
  rm -f -- "$DT_SCM_BIN/herdr"
  run helper scm_herdr_available
  assert_failure 1
}

# --- scm_primary_workspace

@test "scm_primary_workspace: prints the source workspace of the repository, from a worktree list of the main checkout" {
  run --separate-stderr helper scm_primary_workspace "$DT_SCM_CLONE"
  assert_success
  assert_output w1
  assert_equal "$(dt_scm_calls)" "worktree list --cwd $DT_SCM_CLONE"
}

@test "scm_primary_workspace: no workspace on the main checkout is status 1 and a message that names the checkout, and nothing is made" {
  run --separate-stderr helper FAKE_HERDR_NO_PRIMARY=1 scm_primary_workspace "$DT_SCM_CLONE"
  assert_failure 1
  assert_output ''
  [[ $stderr == error:* ]]
  [[ $stderr == *"$DT_SCM_CLONE"* ]]
  [[ $stderr == *workspace* ]]
  assert_equal "$(calls_other_than '^worktree list ')" 0
  assert_not_exist "$DT_SCM_HERDR/refused.log"
}

@test "scm_primary_workspace: a herdr that fails, prints nothing or prints garbage is no primary workspace, never a guess" {
  local mode
  for mode in 'worktree list' 'worktree list:empty' 'worktree list:garbage'; do
    run --separate-stderr helper "FAKE_HERDR_FAIL=$mode" scm_primary_workspace "$DT_SCM_CLONE"
    assert_failure 1
    assert_output ''
    [[ $stderr == error:* ]]
  done
  assert_equal "$(calls_other_than '^worktree list ')" 0
}

@test "scm_primary_workspace: a source workspace that is not an id is refused" {
  run --separate-stderr dt_scm_run bash -c '
    . "$MISE_CONFIG_DIR/lib/scm.sh"
    herdr() { printf "%s\n" "{\"result\":{\"source\":{\"source_workspace_id\":{\"x\":1}},\"worktrees\":[]}}"; }
    scm_primary_workspace "$1"' _ "$DT_SCM_CLONE"
  assert_failure 1
  assert_output ''
}

# --- scm_worktree_workspace

@test "scm_worktree_workspace: prints the workspace open on the path" {
  open_worktree a
  run --separate-stderr helper scm_worktree_workspace "$DT_SCM_CLONE" "$WT"
  assert_success
  assert_output "$WS"
}

@test "scm_worktree_workspace: a worktree with no workspace is status 1 and prints nothing, which is not an error" {
  WT=$(dt_scm_worktree feat/a)
  run --separate-stderr helper scm_worktree_workspace "$DT_SCM_CLONE" "$WT"
  assert_failure 1
  assert_output ''
  assert_equal "$stderr" ''
}

@test "scm_worktree_workspace: a path that git does not list is status 1" {
  run --separate-stderr helper scm_worktree_workspace "$DT_SCM_CLONE" "$DT_SCM_ROOT/nowhere"
  assert_failure 1
  assert_output ''
}

@test "scm_worktree_workspace: a trailing slash and a path through a symbolic link find the same workspace" {
  open_worktree a
  run --separate-stderr helper scm_worktree_workspace "$DT_SCM_CLONE" "$WT/"
  assert_success
  assert_output "$WS"
  ln -s "$DT_SCM_ROOT" "$DT_SCM_DIR/alias-root"
  run --separate-stderr helper scm_worktree_workspace "$DT_SCM_CLONE" "$DT_SCM_DIR/alias-root/t-a"
  assert_success
  assert_output "$WS"
}

@test "scm_worktree_workspace: a path that only starts like the worktree's is not the worktree" {
  open_worktree a
  run --separate-stderr helper scm_worktree_workspace "$DT_SCM_CLONE" "$WT-other"
  assert_failure 1
  run --separate-stderr helper scm_worktree_workspace "$DT_SCM_CLONE" "$DT_SCM_ROOT/t-"
  assert_failure 1
}

@test "scm_worktree_workspace: a herdr that fails, prints nothing or prints garbage is status 2 with a message, not 'no workspace'" {
  local mode
  open_worktree a
  for mode in 'worktree list' 'worktree list:empty' 'worktree list:garbage'; do
    run --separate-stderr helper "FAKE_HERDR_FAIL=$mode" scm_worktree_workspace "$DT_SCM_CLONE" "$WT"
    assert_failure 2
    assert_output ''
    [[ $stderr == error:* ]]
  done
}

# --- scm_agents_in

# agents_in PATH: the lines of scm_agents_in
agents_in() {
  helper scm_agents_in "$1"
}

@test "scm_agents_in: lists name, pane, tab, workspace and status of the agents in the path and below it" {
  open_worktree a
  dt_scm_herdr fake agent first working "$WT" > /dev/null
  dt_scm_herdr fake agent second idle "$WT/sub/dir" > /dev/null
  run --separate-stderr agents_in "$WT"
  assert_success
  assert_equal "$(wc -l <<< "$output")" 2
  local first
  first=$(dt_scm_herdr agent get first | jq -r '.result.agent | [.name, .pane_id, .tab_id, .workspace_id, .agent_status] | @tsv')
  assert_equal "$(sed -n 1p <<< "$output")" "$first"
  [[ $(sed -n 1p <<< "$output") == "first"$'\t'*$'\t'*$'\t'w1$'\t'"working" ]]
  [[ $(sed -n 2p <<< "$output") == "second"$'\t'*$'\t'*$'\t'w1$'\t'"idle" ]]
}

@test "scm_agents_in: a path that only shares a prefix does not count, a trailing slash does not matter" {
  open_worktree a
  dt_scm_herdr fake agent other idle "$WT-other" > /dev/null
  dt_scm_herdr fake agent inside idle "$WT" > /dev/null
  run --separate-stderr agents_in "$WT/"
  assert_success
  assert_equal "$(wc -l <<< "$output")" 1
  [[ $output == "inside"$'\t'* ]]
  run --separate-stderr agents_in "$WT-oth"
  assert_success
  assert_output ''
}

# set_foreground NAME DIR: the foreground working directory of the pane of the agent NAME, in the state of the fake
set_foreground() {
  local state=$DT_SCM_HERDR/state.json tmp=$BATS_TEST_TMPDIR/state.new
  jq --arg n "$1" --arg d "$2" '
    (.agents | map(select(.name == $n)) | .[0].pane_id) as $p
    | .panes |= map(if .pane_id == $p then .foreground_cwd = $d else . end)' "$state" > "$tmp"
  mv -f -- "$tmp" "$state"
}

@test "scm_agents_in: the foreground working directory counts as well as the working directory" {
  open_worktree a
  # only the foreground directory is in the path
  dt_scm_herdr fake agent fg idle "$DT_SCM_DIR/elsewhere" > /dev/null
  set_foreground fg "$WT/deep"
  # only the working directory is in the path
  dt_scm_herdr fake agent cw idle "$WT" > /dev/null
  set_foreground cw "$DT_SCM_DIR/elsewhere"
  # neither is
  dt_scm_herdr fake agent far idle "$DT_SCM_DIR/elsewhere" > /dev/null
  run --separate-stderr agents_in "$WT"
  assert_success
  assert_equal "$(wc -l <<< "$output")" 2
  [[ $(cut -f1 <<< "$output" | sort | tr '\n' ' ') == 'cw fg ' ]]
}

@test "scm_agents_in: an agent without a name is listed by its pane id" {
  open_worktree a
  dt_scm_herdr fake agent unnamed idle "$WT" > /dev/null
  local pane state=$DT_SCM_HERDR/state.json tmp=$BATS_TEST_TMPDIR/state.new
  pane=$(dt_scm_herdr agent get unnamed | jq -r '.result.agent.pane_id')
  jq '.agents[0].name = null' "$state" > "$tmp"
  mv -f -- "$tmp" "$state"
  run --separate-stderr agents_in "$WT"
  assert_success
  [[ $output == "$pane"$'\t'"$pane"$'\t'* ]]
}

@test "scm_agents_in: no agent in the path is status 0 and nothing printed" {
  open_worktree a
  dt_scm_herdr fake agent main-agent idle "$DT_SCM_CLONE" > /dev/null
  run --separate-stderr agents_in "$WT"
  assert_success
  assert_output ''
  assert_equal "$stderr" ''
}

@test "scm_agents_in: a herdr that fails, prints nothing or prints garbage is status 1 with a message, not 'no agent'" {
  local mode
  open_worktree a
  dt_scm_herdr fake agent first idle "$WT" > /dev/null
  for mode in 'agent list' 'agent list:empty' 'agent list:garbage'; do
    run --separate-stderr helper "FAKE_HERDR_FAIL=$mode" scm_agents_in "$WT"
    assert_failure 1
    assert_output ''
    [[ $stderr == error:* ]]
  done
}

@test "scm_agents_in: an empty path is refused" {
  run --separate-stderr agents_in ''
  assert_failure 2
  assert_output ''
}

# --- scm_agent_taken

@test "scm_agent_taken: status 0 when a live agent holds the name, status 1 when none does, both silent, and one call that asks for the name alone" {
  dt_scm_herdr fake agent demo-t idle "$DT_SCM_CLONE" > /dev/null
  run --separate-stderr helper scm_agent_taken demo-t
  assert_success
  assert_output ''
  assert_equal "$stderr" ''
  run --separate-stderr helper scm_agent_taken other
  assert_failure 1
  assert_output ''
  assert_equal "$stderr" ''
  assert_equal "$(dt_scm_calls)" "$(printf 'agent get demo-t\nagent get other')"
}

@test "scm_agent_taken: a herdr that fails with another error, prints nothing or prints garbage is status 2 with a message, never a free name" {
  local mode
  dt_scm_herdr fake agent demo-t idle "$DT_SCM_CLONE" > /dev/null
  for mode in 'agent get' 'agent get:empty' 'agent get:garbage' 'agent get:error=agent_pane_busy'; do
    run --separate-stderr helper "FAKE_HERDR_FAIL=$mode" scm_agent_taken demo-t
    assert_failure 2
    assert_output ''
    [[ $stderr == error:* ]]
    [[ $stderr == *demo-t* ]]
  done
}

@test "scm_agent_taken: the error code agent_not_found is what herdr says for a free name" {
  run --separate-stderr helper "FAKE_HERDR_FAIL=agent get:error=agent_not_found" scm_agent_taken demo-t
  assert_failure 1
  assert_equal "$stderr" ''
}

# --- the record of a worker

record_file() { # PATH
  printf '%s/herdr-worker' "$(dt_scm_git -C "$1" rev-parse --absolute-git-dir)"
}

# assert_value PATH KEY EXPECTED: the value of the key, byte for byte (an x is added to both sides, since a command
# substitution would drop the trailing newlines of a value)
assert_value() {
  local out
  out=$(helper scm_worker_get "$1" "$2"; printf x) || return 1
  assert_equal "$out" "$3x"
}

@test "scm_worker_write: writes one key=value line per key, in the order given, in the git directory of the worktree" {
  WT=$(dt_scm_worktree feat/rec)
  run helper scm_worker_write "$WT" agent=demo-r placement=main label= workspace=w2 primary=w1 tab=w1:t2
  assert_success
  assert_equal "$(cat "$(record_file "$WT")")" "$(printf 'agent=demo-r\nplacement=main\nlabel=\nworkspace=w2\nprimary=w1\ntab=w1:t2')"
  assert_equal "$(dirname "$(record_file "$WT")")" "$(dt_scm_git -C "$WT" rev-parse --absolute-git-dir)"
  assert_not_exist "$WT/herdr-worker"
}

@test "scm_worker_write: a second write replaces the file, and leaves no temporary file" {
  WT=$(dt_scm_worktree feat/rec)
  helper scm_worker_write "$WT" agent=one tab=w1:t2
  helper scm_worker_write "$WT" agent=two
  assert_equal "$(cat "$(record_file "$WT")")" 'agent=two'
  assert_equal "$(ls "$(dirname "$(record_file "$WT")")" | grep -c 'herdr-worker')" 1
}

@test "scm_worker_get: reads a value back, an empty value is status 0 with nothing printed, a missing key or file is status 1" {
  WT=$(dt_scm_worktree feat/rec)
  run helper scm_worker_get "$WT" agent
  assert_failure 1
  helper scm_worker_write "$WT" agent=demo-r label= placement=main
  run helper scm_worker_get "$WT" agent
  assert_success
  assert_output demo-r
  run helper scm_worker_get "$WT" label
  assert_success
  assert_output ''
  run helper scm_worker_get "$WT" workspace
  assert_failure 1
  assert_output ''
  # a key is matched whole, not as a prefix or a pattern
  run helper scm_worker_get "$WT" agen
  assert_failure 1
  run helper scm_worker_get "$WT" 'a*'
  assert_failure 1
}

@test "scm_worker_get: outside a git worktree is status 1" {
  run helper scm_worker_get "$DT_SCM_DIR/home" agent
  assert_failure 1
}

@test "scm_worker_write and scm_worker_get: a value with a quote, a dollar, a backtick, a backslash or an equals sign comes back as it went in, and nothing is run" {
  WT=$(dt_scm_worktree feat/rec)
  local sentinel=$BATS_TEST_TMPDIR/ran value key=0
  local values=(
    "it's \"quoted\""
    '$HOME and ${PATH} and $(touch '"$sentinel"')'
    '`touch '"$sentinel"'`'
    'back\slash and \n and \\ and trailing\'
    'a=b=c'
    '; touch '"$sentinel"'; #'
    '  spaced  '
    '*?[x]~'
  )
  for value in "${values[@]}"; do
    key=$((key + 1))
    helper scm_worker_write "$WT" "k$key=$value" "other=untouched"
    assert_value "$WT" "k$key" "$value"
    assert_value "$WT" other untouched
  done
  assert_not_exist "$sentinel"
}

@test "scm_worker_write and scm_worker_get: a newline is stored on the line of its key and read back as a newline, a trailing one included" {
  WT=$(dt_scm_worktree feat/rec)
  local value=$'first\nsecond\n\nfourth\n'
  helper scm_worker_write "$WT" "multi=$value" after=1
  assert_equal "$(wc -l < "$(record_file "$WT")")" 2
  assert_value "$WT" multi "$value"
  assert_value "$WT" after 1
  # a value that already holds the two characters backslash and n is not turned into a newline
  helper scm_worker_write "$WT" 'text=one\ntwo' 'nl='$'one\ntwo'
  assert_value "$WT" text 'one\ntwo'
  assert_value "$WT" nl $'one\ntwo'
}

@test "scm_worker_get: a file written by hand is read line by line and never evaluated" {
  WT=$(dt_scm_worktree feat/rec)
  local sentinel=$BATS_TEST_TMPDIR/ran
  printf 'cmd=$(touch %s)\nnoeq\nticks=`touch %s`\nlast=a\nlast=b\n  =odd\nno newline at the end=x' "$sentinel" "$sentinel" > "$(record_file "$WT")"
  assert_value "$WT" cmd "\$(touch $sentinel)"
  assert_value "$WT" ticks "\`touch $sentinel\`"
  # the last of two lines with the same key wins, and a line with no equals sign is ignored
  assert_value "$WT" last b
  run helper scm_worker_get "$WT" noeq
  assert_failure 1
  assert_value "$WT" 'no newline at the end' x
  assert_not_exist "$sentinel"
}

@test "scm_worker_write: a key that is not [a-z][a-z0-9_]* or an argument with no equals sign is refused, and the file is untouched" {
  WT=$(dt_scm_worktree feat/rec)
  helper scm_worker_write "$WT" agent=keep
  local arg
  for arg in 'Agent=x' '1a=x' 'a-b=x' '=x' 'noequals' 'a b=x'; do
    run --separate-stderr helper scm_worker_write "$WT" ok=1 "$arg"
    assert_failure 2
    [[ $stderr == error:* ]]
    assert_equal "$(cat "$(record_file "$WT")")" 'agent=keep'
  done
}

@test "scm_worker_write: outside a git worktree is refused and writes nothing" {
  run --separate-stderr helper scm_worker_write "$DT_SCM_DIR/home" agent=x
  assert_failure 1
  [[ $stderr == error:* ]]
  assert_not_exist "$DT_SCM_DIR/home/herdr-worker"
}

# --- patterns

expand() { helper scm_expand_pattern "$@"; }

@test "scm_expand_pattern: replaces {repo}, {name}, {stem}, {task} and {role}, each as often as the pattern uses it" {
  run expand '{repo}/{name}/{stem}/{task}/{role}/{name}' repo=r name=n stem=s task=t role=o
  assert_success
  assert_output 'r/n/s/t/o/n'
  run expand 'T-{task}-{role}' task=036 role=lead repo=r name=n stem=s
  assert_success
  assert_output 'T-036-lead'
}

@test "scm_expand_pattern: a pattern with no placeholder is the pattern, and an empty pattern is empty" {
  run expand 'plain-text'
  assert_success
  assert_output 'plain-text'
  run expand ''
  assert_success
  assert_output ''
}

@test "scm_expand_pattern: an ampersand in a value is an ampersand, whatever the shell's pattern substitution does with it" {
  run expand '{repo}-{task}' repo='a&b' task='&&' name=n stem=s
  assert_success
  assert_output 'a&b-&&'
  run expand 'x&{name}&y' name=n repo=r stem=s
  assert_success
  assert_output 'x&n&y'
  run expand '{role}' role='\&' repo=r name=n stem=s
  assert_success
  assert_output '\&'
}

@test "scm_expand_pattern: a value is never expanded again, so a placeholder inside a value stays text" {
  run expand '{name}-{task}' name='{task}' task=5 repo=r stem=s
  assert_success
  assert_output '{task}-5'
  run expand '{repo}{role}' repo='{role}' role=x name=n stem=s
  assert_success
  assert_output '{role}x'
}

@test "scm_expand_pattern: a placeholder with no value is status 1 and its name is printed, the first one in the pattern" {
  run expand 'T-{task}-{role}' repo=r name=n stem=s
  assert_failure 1
  assert_output task
  run expand 'T-{task}-{role}' repo=r name=n stem=s task=1
  assert_failure 1
  assert_output role
  # an empty value is as good as none
  run expand '{role}' role= repo=r name=n stem=s
  assert_failure 1
  assert_output role
}

@test "scm_expand_pattern: a missing value matters only for a placeholder the pattern uses" {
  run expand '{repo}-{name}' repo=r name=n
  assert_success
  assert_output 'r-n'
}

@test "scm_expand_pattern: an unknown placeholder is status 2 and its name is printed; other braces are plain text" {
  run expand '{repo}-{taks}' repo=r name=n stem=s task=1 role=o
  assert_failure 2
  assert_output taks
  run expand 'a{ b } {} {1x} c{' repo=r name=n stem=s task=1 role=o
  assert_success
  assert_output 'a{ b } {} {1x} c{'
}

@test "scm_valid_agent_name: [a-z][a-z0-9_-]{0,31} and nothing else" {
  local ok bad
  for ok in a a1 demo-name under_score z0123456789012345678901234567890; do
    run helper scm_valid_agent_name "$ok"
    assert_success
  done
  for bad in '' 1a -a _a Demo 'a b' 'a.b' 'a/b' a0123456789012345678901234567890123 $'ab\n'; do
    run helper scm_valid_agent_name "$bad"
    assert_failure 1
  done
}

@test "scm_agent_name: with no pattern the name is the worktree name lowercased, sanitised and cut to 32 characters, as before" {
  run helper scm_agent_name '' name=demo-Mixed.Case
  assert_success
  assert_output demo-mixed-case
  run helper scm_agent_name '' name=9lives
  assert_success
  assert_output w-9lives
  run helper scm_agent_name '' name=origin-a-very-long-worktree-name-that-goes-on
  assert_success
  assert_output origin-a-very-long-worktree-name
  assert_equal "${#output}" 32
  run helper scm_agent_name '' name='UP per_ok-1'
  assert_success
  assert_output up-per_ok-1
  # a digit start makes the w- prefix, and the cut applies after it
  run helper scm_agent_name '' name=1234567890123456789012345678901234567890
  assert_success
  assert_output w-123456789012345678901234567890
  # a name with nothing to derive from is status 1, naming the placeholder
  run helper scm_agent_name ''
  assert_failure 1
  assert_output name
}

@test "scm_agent_name: a pattern is expanded and lowercased" {
  run helper scm_agent_name '{repo}-t{task}-{role}' repo=Origin name=n stem=s task=036 role=Lead
  assert_success
  assert_output origin-t036-lead
}

@test "scm_agent_name: a pattern that makes an invalid name is status 3 and the name it made is printed" {
  run helper scm_agent_name '{name}-{role}-with-a-very-long-tail' repo=r name=origin-s stem=s role=lead
  assert_failure 3
  assert_output origin-s-lead-with-a-very-long-tail
  run helper scm_agent_name '{task}x' repo=r name=n stem=s task=9
  assert_failure 3
  assert_output 9x
  run helper scm_agent_name '{name}' repo=r name='a.b' stem=s
  assert_failure 3
  assert_output a.b
}

@test "scm_agent_name: a pattern with a missing value or an unknown placeholder is status 1 or 2, as scm_expand_pattern says" {
  run helper scm_agent_name 'x-{role}' repo=r name=n stem=s
  assert_failure 1
  assert_output role
  run helper scm_agent_name 'x-{nope}' repo=r name=n stem=s role=o
  assert_failure 2
  assert_output nope
}
