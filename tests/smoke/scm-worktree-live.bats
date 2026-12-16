#!/usr/bin/env bats
# bats file_tags=live
# The scenario "Targets match the source" of the spec global-mise-tasks, which reads this machine: opt-in
# (`DOTFILES_TEST_LIVE=1`, or `mise run test:live`) and read-only. It runs `chezmoi diff` on the deployed targets,
# which changes nothing, and `stat` on the deployed tasks.
#
# It is strict, as the spec is: `chezmoi diff` must print nothing, mode lines included. It is RED on the machine
# that the change was written on, and stays red until group 12 of the change unify-worktree-tasks has deployed the
# helper and the five tasks: the deployed directories and files are group-writable (0775 and 0664), while chezmoi
# gives them the modes of its umask (0750 and 0640), and from part 2 on the source also runs ahead of the deployed
# tasks. The deployment of group 12 applies the helper, the tasks and their directories (`~/.config/mise/lib`,
# `~/.config/mise/tasks` and the directories below it), with the user present, and then this file passes.
# Never apply anything to make it green: this test only reads, and a red here means that the deployment is due.
#
# Without `-r`, `chezmoi diff` of a directory reports the directory alone: the first test is the command of the
# spec as it stands, the second one adds `-r` so that the files and the directories below are compared as well.

load ../helpers/bats/load

setup() {
  require_live
  require_tool chezmoi
  conf=$DOTFILES_TEST_REAL_HOME/.config/mise
  [ -f "$conf/lib/scm.sh" ] || skip "the helper is not deployed on this machine"
}

# diff_of ARGS...: what `chezmoi diff` prints for the targets, every line of it
diff_of() {
  run env HOME="$DOTFILES_TEST_REAL_HOME" "$DT_TOOL_CHEZMOI" -S "$DOTFILES_TEST_SOURCE" \
    diff --exclude=externals,scripts --no-pager --use-builtin-diff --color=false "$@"
  assert_success
  printf '%s\n' "$output"
}

@test "Targets match the source: chezmoi diff of the two directories prints nothing" {
  assert_equal "$(diff_of "$conf/lib" "$conf/tasks")" ""
}

@test "Targets match the source: chezmoi diff -r of the two directories prints nothing for the files and the directories below" {
  assert_equal "$(diff_of -r "$conf/lib" "$conf/tasks")" ""
}

@test "Targets match the source: each deployed task has an executable mode" {
  local f mode
  for f in "$conf"/tasks/scm/worktree/* "$conf"/tasks/agent/dispatch; do
    mode=$(stat -c '%a' "$f")
    [ $((8#$mode & 8#100)) -ne 0 ] || fail "the task $(basename "$f") has the mode $mode"
  done
  assert_equal "$(find "$conf/tasks/scm/worktree" -type f | wc -l)" 4
}
