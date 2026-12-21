#!/usr/bin/env bats
# Proves the requirement "A new worktree is seeded without the network" of the spec shell-test-harness, the seven
# scenarios of `tests/deps.sh --from <checkout>` (the eighth, "The hook seeds a new worktree", is in worktree-hooks.bats).
#
# Everything runs on scratch directories (tests/helpers/seed.sh): a scratch copy of tests/deps.sh with a deps.txt of two
# synthetic libraries (https://example.invalid/<name>.git, pinned to the commits of two scratch git repositories) and a
# scratch source checkout that holds those repositories in its tests/.lib. This repository's own tests/.lib is never read
# or written: the script computes its paths from where it sits, so a copy replaces only the copy's libraries.
# "No network call" is proved by the PATH of the run: a git that logs every call and refuses the words clone, fetch,
# pull, push, ls-remote, remote and submodule, every URL and every protocol but file, and a curl, wget and ssh that
# fail; the tests also run with an https proxy that refuses every connection, as the spec says.
#
# A `[ ... ]` on a line of its own fails the test; one in an && list does not, so the checks below are never chained.

load ../helpers/bats/load

bats_require_minimum_version 1.5.0

setup() {
  require_tool git
  setup_scratch
  umask 0027
  dt_seed_setup "$BATS_TEST_TMPDIR/seed"
  src=$DT_SEED_SRC
  tree=$DT_SEED_TREE
  lib=$tree/tests/.lib
}

# seed [ARGS...]: tests/deps.sh --from <the source checkout> in the scratch tree, under the caller's umask
seed() { dt_seed_run "$tree/tests/deps.sh" --from "$src" "$@"; }

# head_of DIR: the commit that a library is at
head_of() { dt_seed_git -C "$1" rev-parse HEAD; }

# listing DIR: the names in DIR on one line (dot files included)
listing() { find "$1" -mindepth 1 -maxdepth 1 -printf '%f\n' | LC_ALL=C sort | tr '\n' ' '; }

# libs_snapshot: the snapshot of each library that is in the tree's tests/.lib (not of tests/.lib itself, whose own
# time changes while a run makes and removes its temporary directory there)
libs_snapshot() {
  local n
  for n in libone libtwo; do
    if [ -d "$lib/$n" ]; then
      printf '== %s\n' "$n"
      dt_seed_snapshot "$lib/$n"
    fi
  done
}

# reset_lib: an empty tests/.lib in the scratch tree
reset_lib() {
  rm -rf -- "$lib"
  mkdir -p -- "$lib"
}

# a library of the tree, copied from the source, at the pinned commit
copy_into_tree() { # NAME
  cp -R -- "$src/tests/.lib/$1" "$lib/$1"
}

# elsewhere_library: a real library outside the source and the tree, a copy of libtwo; prints its path
elsewhere_library() {
  mkdir -p -- "$BATS_TEST_TMPDIR/elsewhere"
  cp -R -- "$src/tests/.lib/libtwo" "$BATS_TEST_TMPDIR/elsewhere/lib"
  printf '%s\n' "$BATS_TEST_TMPDIR/elsewhere/lib"
}

# pin_libone_to COMMIT
pin_libone_to() {
  sed -i "s/^libone \(.*\) [0-9a-f]\{40\}\$/libone \1 $1/" "$tree/tests/deps.txt"
}

@test "Libraries at the pinned commit are copied: both are seeded, with an https proxy that refuses every connection" {
  local n before
  before=$(dt_seed_snapshot "$src")
  run seed
  assert_success
  assert_line --regexp '^libone v1\.0\.0 [0-9a-f]{7}: seeded'
  assert_line --regexp '^libtwo v2\.0\.0 [0-9a-f]{7}: seeded'
  for n in libone libtwo; do
    assert_equal "$(head_of "$lib/$n")" "$(dt_seed_pin "$n")"
    [ -d "$lib/$n/.git" ]
    [ ! -L "$lib/$n" ]
    [ ! -L "$lib/$n/.git" ]
    assert_equal "$(dt_seed_git -C "$lib/$n" status --porcelain)" ""
    assert_equal "$(cat "$lib/$n/sub/deeper/b.bash")" "b of $n"
  done
  # a copy, not a link, and nothing left behind
  assert_equal "$(listing "$lib")" "libone libtwo "
  # the source was only read: not a mode, a time or an index entry changed
  assert_equal "$(dt_seed_snapshot "$src")" "$before"
}

@test "Libraries at the pinned commit are copied: no network call is made, and the probe does catch one" {
  run seed
  assert_success
  assert_equal "$(dt_seed_violations)" ""
  # the probe was in the way of every git call that the script made
  [ -n "$(dt_seed_calls)" ]
  # the control: the fetch mode of the same script reaches for the network, and the probe stops it and says so
  reset_lib
  run dt_seed_run "$tree/tests/deps.sh"
  assert_failure 1
  assert_output --partial 'cannot be fetched'
  assert_equal "$(dt_seed_violations | grep -c '^git .*clone' || true)" 1
  [ ! -e "$lib/libone" ]
}

@test "Libraries at the pinned commit are copied: a relative checkout with a trailing slash, from another directory" {
  run dt_seed_run -C "$tree/tests" ./deps.sh --from ../../source/
  assert_success
  assert_line --regexp '^libone .*: seeded'
  assert_line --regexp '^libtwo .*: seeded'
  assert_equal "$(head_of "$lib/libone")" "$(dt_seed_pin libone)"
}

@test "Libraries at the pinned commit are copied: a library of the tree at another commit is replaced, and its stale file does not survive" {
  copy_into_tree libone
  dt_seed_git -C "$lib/libone" commit -q --allow-empty -m stale
  printf 'old\n' > "$lib/libone/STALE"
  [ "$(head_of "$lib/libone")" != "$(dt_seed_pin libone)" ]
  run seed
  assert_success
  assert_line --regexp '^libone .*: seeded'
  assert_equal "$(head_of "$lib/libone")" "$(dt_seed_pin libone)"
  [ ! -e "$lib/libone/STALE" ]
  assert_equal "$(listing "$lib")" "libone libtwo "
}

@test "Libraries at the pinned commit are copied: a copy that is not at the pinned commit is never moved into place" {
  local real_cp
  real_cp=$(dt_find_tool cp)
  # a cp that adds a commit to what it copied, as a source that moved while it was read would
  rm -f -- "$DT_SEED_BIN/cp"
  cat > "$DT_SEED_BIN/cp" << EOF
#!/bin/sh
"$real_cp" "\$@" || exit \$?
for last; do :; done
git -C "\$last" -c user.name=t -c user.email=t@invalid commit -q --allow-empty -m tamper
EOF
  chmod 0755 -- "$DT_SEED_BIN/cp"
  run seed
  assert_success
  assert_line --regexp '^libone .*left'
  assert_line --regexp '^libtwo .*left'
  assert_output --partial 'mise run test:deps'
  assert_equal "$(listing "$lib")" ""
}

@test "Libraries at the pinned commit are copied: a copy that fails leaves nothing in place and no temporary directory" {
  rm -f -- "$DT_SEED_BIN/cp"
  printf '#!/bin/sh\necho "cp: refused by the test" >&2\nexit 1\n' > "$DT_SEED_BIN/cp"
  chmod 0755 -- "$DT_SEED_BIN/cp"
  run seed
  assert_success
  assert_line --regexp '^libone .*left'
  assert_line --regexp '^libtwo .*left'
  assert_equal "$(listing "$lib")" ""
}

@test "A library at another commit is left: the source holds another commit than the pin, and the other library is seeded" {
  dt_seed_git -C "$src/tests/.lib/libtwo" commit -q --allow-empty -m 'another commit'
  run seed
  assert_success
  [ ! -e "$lib/libtwo" ]
  assert_equal "$(head_of "$lib/libone")" "$(dt_seed_pin libone)"
  assert_line --regexp '^libone .*: seeded'
  assert_line --regexp '^libtwo .*left'
  assert_output --partial 'mise run test:deps'
  assert_equal "$(listing "$lib")" "libone "
}

@test "A library at another commit is left: a pin that the source does not hold" {
  pin_libone_to 0123456789abcdef0123456789abcdef01234567
  run seed
  assert_success
  [ ! -e "$lib/libone" ]
  assert_line --regexp '^libone .*left'
  assert_line --regexp '^libtwo .*: seeded'
  assert_output --partial 'mise run test:deps'
}

@test "A library at another commit is left: a stale library of the tree that the source cannot replace stays as it was" {
  local before
  copy_into_tree libone
  dt_seed_git -C "$lib/libone" commit -q --allow-empty -m stale
  dt_seed_git -C "$src/tests/.lib/libone" commit -q --allow-empty -m 'another commit'
  before=$(dt_seed_snapshot "$lib/libone")
  run seed
  assert_success
  assert_line --regexp '^libone .*left'
  assert_line --regexp '^libtwo .*: seeded'
  assert_equal "$(dt_seed_snapshot "$lib/libone")" "$before"
}

@test "A modified source library is left: a tracked file that was edited" {
  printf 'edited\n' >> "$src/tests/.lib/libtwo/load.bash"
  run seed
  assert_success
  [ ! -e "$lib/libtwo" ]
  assert_line --regexp '^libtwo .*left'
  assert_line --regexp '^libone .*: seeded'
  assert_equal "$(head_of "$lib/libone")" "$(dt_seed_pin libone)"
  assert_output --partial 'mise run test:deps'
}

@test "A modified source library is left: an untracked file, a staged change, a deleted file and an ignored file each leave a library" {
  printf 'new\n' > "$src/tests/.lib/libone/untracked.txt"
  run seed
  assert_success
  assert_line --regexp '^libone .*left'
  [ ! -e "$lib/libone" ]
  rm -f -- "$src/tests/.lib/libone/untracked.txt"
  reset_lib

  printf 'staged\n' > "$src/tests/.lib/libone/staged.txt"
  dt_seed_git -C "$src/tests/.lib/libone" add staged.txt
  run seed
  assert_success
  assert_line --regexp '^libone .*left'
  [ ! -e "$lib/libone" ]
  dt_seed_git -C "$src/tests/.lib/libone" reset -q --hard
  rm -f -- "$src/tests/.lib/libone/staged.txt"
  reset_lib

  rm -f -- "$src/tests/.lib/libone/sub/a.bash"
  run seed
  assert_success
  assert_line --regexp '^libone .*left'
  [ ! -e "$lib/libone" ]
  dt_seed_git -C "$src/tests/.lib/libone" checkout -q -- sub/a.bash
  reset_lib

  printf '*.log\n' > "$src/tests/.lib/libone/.git/info/exclude"
  printf 'ignored\n' > "$src/tests/.lib/libone/debug.log"
  run seed
  assert_success
  assert_line --regexp '^libone .*left'
  [ ! -e "$lib/libone" ]
  rm -f -- "$src/tests/.lib/libone/debug.log"
  reset_lib

  # the control: with the changes undone, the same source is seeded
  run seed
  assert_success
  assert_line --regexp '^libone .*: seeded'
  assert_line --regexp '^libtwo .*: seeded'
}

@test "A modified source library is left: a library that is not a repository is left, and the other is seeded" {
  rm -rf -- "$src/tests/.lib/libone/.git"
  run seed
  assert_success
  assert_line --regexp '^libone .*left'
  assert_line --regexp '^libtwo .*: seeded'
  [ ! -e "$lib/libone" ]
}

@test "A modified source library is left: a library that is a link to a repository at the pinned commit is left, never linked" {
  local other
  other=$(elsewhere_library)
  rm -rf -- "$src/tests/.lib/libone"
  ln -s -- "$other" "$src/tests/.lib/libone"
  # the link passes every check of the commit and of the work tree: only its being a link refuses it
  pin_libone_to "$(head_of "$other")"
  run seed
  assert_success
  assert_line --regexp '^libone .*left'
  [ ! -e "$lib/libone" ]
  [ ! -L "$lib/libone" ]
  assert_line --regexp '^libtwo .*: seeded'
}

@test "A modified source library is left: a library whose .git is a file that points elsewhere is left, so no copy depends on another repository" {
  local other
  other=$(elsewhere_library)
  rm -rf -- "$src/tests/.lib/libone"
  cp -R -- "$other" "$src/tests/.lib/libone"
  rm -rf -- "$src/tests/.lib/libone/.git"
  printf 'gitdir: %s/.git\n' "$other" > "$src/tests/.lib/libone/.git"
  pin_libone_to "$(head_of "$other")"
  # the work tree and the git directory agree and are at the pin, as for a library of a linked work tree
  assert_equal "$(head_of "$src/tests/.lib/libone")" "$(dt_seed_pin libone)"
  run seed
  assert_success
  assert_line --regexp '^libone .*left'
  [ ! -e "$lib/libone" ]
  assert_line --regexp '^libtwo .*: seeded'
}

@test "The umask decides the modes: directories 0775 and files 0664 in the source give 750 and 640 under 0027, 755 and 644 under 0022, 700 and 600 under 0077" {
  local m dirmode filemode execmode
  assert_equal "$(stat -c '%a' "$src/tests/.lib/libone")" 775
  assert_equal "$(stat -c '%a' "$src/tests/.lib/libone/sub")" 775
  assert_equal "$(stat -c '%a' "$src/tests/.lib/libone/load.bash")" 664
  assert_equal "$(stat -c '%a' "$src/tests/.lib/libone/sub/run")" 775
  for m in 0027 0022 0077; do
    reset_lib
    umask "$m"
    run seed
    assert_success
    case $m in
      0027) dirmode=750 filemode=640 execmode=750 ;;
      0022) dirmode=755 filemode=644 execmode=755 ;;
      0077) dirmode=700 filemode=600 execmode=700 ;;
    esac
    assert_equal "$(stat -c '%a' "$lib/libone")" "$dirmode"
    assert_equal "$(stat -c '%a' "$lib/libtwo")" "$dirmode"
    assert_equal "$(stat -c '%a' "$lib/libone/sub/deeper")" "$dirmode"
    assert_equal "$(stat -c '%a' "$lib/libone/load.bash")" "$filemode"
    assert_equal "$(stat -c '%a' "$lib/libone/sub/run")" "$execmode"
    # the copy is clean under every umask: the executable bit, the only mode that git tracks, was kept
    assert_equal "$(dt_seed_git -C "$lib/libone" status --porcelain)" ""
  done
}

@test "A library already at its pin is not touched: its inodes and times are unchanged, and the output says so" {
  local before
  copy_into_tree libone
  before=$(dt_seed_snapshot "$lib/libone")
  # the source holds nothing for libone: a library at its pin does not even look there
  rm -rf -- "$src/tests/.lib/libone"
  sleep 0.05
  run seed
  assert_success
  assert_line --regexp '^libone v1\.0\.0 [0-9a-f]{7}: already at the pinned commit'
  assert_line --regexp '^libtwo .*: seeded'
  assert_equal "$(dt_seed_snapshot "$lib/libone")" "$before"
}

@test "A library already at its pin is not touched: a second run changes nothing and seeds nothing" {
  local before
  run seed
  assert_success
  before=$(libs_snapshot)
  sleep 0.05
  run seed
  assert_success
  assert_line --regexp '^libone .*: already at the pinned commit'
  assert_line --regexp '^libtwo .*: already at the pinned commit'
  refute_output --partial 'seeded'
  assert_equal "$(libs_snapshot)" "$before"
}

@test "A source without libraries: no tests/.lib at all, and both libraries are left and named" {
  rm -rf -- "$src/tests"
  run seed
  assert_success
  assert_line --regexp '^libone .*left'
  assert_line --regexp '^libtwo .*left'
  assert_output --partial 'mise run test:deps'
  assert_equal "$(listing "$lib")" ""
}

@test "A source without libraries: an empty tests/.lib is the same" {
  rm -rf -- "$src/tests/.lib/libone" "$src/tests/.lib/libtwo"
  run seed
  assert_success
  assert_line --regexp '^libone .*left'
  assert_line --regexp '^libtwo .*left'
  assert_output --partial 'mise run test:deps'
  assert_equal "$(listing "$lib")" ""
}

@test "A source without libraries: a source with one of the two seeds that one and leaves the other" {
  rm -rf -- "$src/tests/.lib/libone"
  run seed
  assert_success
  assert_line --regexp '^libone .*left'
  assert_line --regexp '^libtwo .*: seeded'
  assert_equal "$(listing "$lib")" "libtwo "
}

@test "A source without libraries: a checkout of the tree itself changes nothing and loses no library" {
  local before
  copy_into_tree libone
  dt_seed_git -C "$lib/libone" commit -q --allow-empty -m stale
  before=$(libs_snapshot)
  run dt_seed_run "$tree/tests/deps.sh" --from "$tree"
  assert_success
  assert_line --regexp '^libone .*left'
  assert_line --regexp '^libtwo .*left'
  assert_equal "$(libs_snapshot)" "$before"
}

@test "Bad usage: --from without a directory exits 1 with a usage message, and nothing is run or written" {
  run dt_seed_run "$tree/tests/deps.sh" --from
  assert_failure 1
  assert_output --partial 'usage: tests/deps.sh [--from CHECKOUT]'
  run dt_seed_run "$tree/tests/deps.sh" --from ''
  assert_failure 1
  assert_output --partial 'usage:'
  assert_equal "$(listing "$lib")" ""
  [ ! -e "$DT_SEED_LOG" ]
}

@test "Bad usage: --from with another option, a second argument, an unknown option or a directory that does not exist exits 1" {
  run dt_seed_run "$tree/tests/deps.sh" --from --verbose
  assert_failure 1
  assert_output --partial 'usage:'
  run seed --verbose
  assert_failure 1
  assert_output --partial 'usage:'
  run dt_seed_run "$tree/tests/deps.sh" "$src"
  assert_failure 1
  assert_output --partial 'usage:'
  run dt_seed_run "$tree/tests/deps.sh" --verbose
  assert_failure 1
  assert_output --partial 'usage:'
  run dt_seed_run "$tree/tests/deps.sh" --from "$BATS_TEST_TMPDIR/does-not-exist"
  assert_failure 1
  assert_output --partial 'is not a directory'
  run dt_seed_run "$tree/tests/deps.sh" --from "$tree/tests/deps.txt"
  assert_failure 1
  assert_output --partial 'is not a directory'
  assert_equal "$(listing "$lib")" ""
  [ ! -e "$DT_SEED_LOG" ]
}

@test "Bad usage: a malformed deps.txt is an error in the seeding mode too, and names the file" {
  sed -i 's/ [0-9a-f]\{40\}$/ not-a-commit/' "$tree/tests/deps.txt"
  run seed
  assert_failure 1
  assert_output --partial 'deps.txt'
  assert_equal "$(listing "$lib")" ""
}

@test "the header of tests/deps.sh names --from, the umask, the libraries it leaves, the missing network and both exit statuses" {
  run head -n 50 "$DT_TESTS_DIR/deps.sh"
  assert_success
  assert_output --partial '--from'
  assert_output --partial 'umask'
  assert_output --partial 'no network'
  assert_output --partial 'left'
  assert_output --partial 'mise run test:deps'
  assert_output --partial 'exit 0'
  assert_output --partial 'exit 1'
}

@test "shellcheck: tests/deps.sh and the helper tests/helpers/seed.sh are clean" {
  require_tool shellcheck
  run bash -n "$DT_TESTS_DIR/deps.sh"
  assert_success
  run "$DT_TOOL_SHELLCHECK" -x "$DT_TESTS_DIR/deps.sh" "$DT_HELPERS_DIR/seed.sh"
  assert_success
  assert_output ""
}
