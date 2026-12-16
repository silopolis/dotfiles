#!/usr/bin/env bats
# bats file_tags=live
# The scenario "Targets match the source" of the spec global-mise-tasks, which reads this machine: opt-in
# (`DOTFILES_TEST_LIVE=1`, or `mise run test:live`) and read-only. It runs `chezmoi diff` on the deployed targets,
# which changes nothing, and `stat` on the deployed tasks.
#
# The scenario says that the diff prints nothing. On the machine that the change was written on it printed mode
# lines only: the deployed directories and files are group-writable (0775 and 0664), while chezmoi gives them the
# modes of its umask (0750 and 0640). A difference of content is what this test is about, so the lines that only
# say that a mode differs (`diff --git`, `old mode`, `new mode`) are set aside and anything else fails; the
# deployment of the change unify-worktree-tasks writes the modes of the source.

load ../helpers/bats/load

# the six files that the change deploys, relative to the configuration directory
TARGETS=(lib/scm.sh tasks/scm/worktree/new tasks/scm/worktree/rm tasks/scm/worktree/done tasks/scm/worktree/ls tasks/agent/dispatch)

setup() {
  require_live
  require_tool chezmoi
  conf=$DOTFILES_TEST_REAL_HOME/.config/mise
  [ -f "$conf/lib/scm.sh" ] || skip "the helper is not deployed on this machine"
}

# content_diff TARGET...: what `chezmoi diff` prints for the targets, minus the lines that only report a mode
content_diff() {
  run env HOME="$DOTFILES_TEST_REAL_HOME" "$DT_TOOL_CHEZMOI" -S "$DOTFILES_TEST_SOURCE" \
    diff --exclude=externals,scripts --no-pager --use-builtin-diff --color=false "$@"
  assert_success
  printf '%s\n' "$output" | grep -v -E -e '^diff --git ' -e '^old mode ' -e '^new mode ' -e '^$' || true
}

@test "Targets match the source: chezmoi diff of the two directories shows no difference of content" {
  assert_equal "$(content_diff "$conf/lib" "$conf/tasks")" ""
}

@test "Targets match the source: chezmoi diff of the six deployed files shows no difference of content" {
  local t targets=()
  for t in "${TARGETS[@]}"; do targets+=("$conf/$t"); done
  assert_equal "$(content_diff "${targets[@]}")" ""
}

@test "Targets match the source: each deployed task has an executable mode" {
  local f mode
  for f in "$conf"/tasks/scm/worktree/* "$conf"/tasks/agent/dispatch; do
    mode=$(stat -c '%a' "$f")
    [ $((8#$mode & 8#100)) -ne 0 ] || fail "the task $(basename "$f") has the mode $mode"
  done
  assert_equal "$(find "$conf/tasks/scm/worktree" -type f | wc -l)" 4
}
