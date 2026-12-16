#!/usr/bin/env bats
# Proves the scenario "shellcheck is clean" of the spec global-mise-tasks, for the helper and the five tasks, and
# the same for the shell files that the tests of the global tasks add (the harness and the two fakes): `bash -n`
# and `shellcheck -x` exit 0 on each, and the helper and the tasks hold no home path, host name or credential
# (they ship in a public repository). Nothing is run.

load ../helpers/bats/load

setup() {
  require_tool shellcheck
  src=$(dt_source_file dot_config/mise)
}

check_file() { # FILE: bash -n, then shellcheck -x
  run bash -n "$1"
  assert_success
  run "$DT_TOOL_SHELLCHECK" -x "$1"
  assert_success
  assert_output ""
}

@test "shellcheck is clean: the helper lib/scm.sh" {
  check_file "$src/lib/scm.sh"
}

@test "shellcheck is clean: every task under tasks/" {
  local f n=0
  while IFS= read -r f; do
    check_file "$f"
    n=$((n + 1))
  done < <(find "$src/tasks" -type f | sort)
  assert_equal "$n" 5
}

@test "shellcheck is clean: the harness tests/helpers/scm.sh and the two fakes" {
  check_file "$DT_HELPERS_DIR/scm.sh"
  check_file "$DT_HELPERS_DIR/fake-herdr"
  check_file "$DT_HELPERS_DIR/fake-gh"
}

@test "the tasks are bash run through usage, and the helper is sourced, never run: the first lines say so" {
  local f
  while IFS= read -r f; do
    assert_equal "$(head -n 1 "$f")" '#!/usr/bin/env -S usage bash'
  done < <(find "$src/tasks" -type f | sort)
  assert_equal "$(head -n 1 "$src/lib/scm.sh")" '# shellcheck shell=bash'
}

@test "the helper and the tasks hold no e-mail address, no token-looking string and no absolute home path" {
  run grep -rnE -e '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' -e '(ghp|gho|ghs|github_pat)_[A-Za-z0-9_]{10,}' -e '/home/[a-z]|/Users/[A-Za-z]' \
    "$src/lib" "$src/tasks"
  assert_failure 1
  assert_output ""
}
