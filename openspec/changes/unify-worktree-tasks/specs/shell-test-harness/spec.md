## ADDED Requirements

In the scenarios below, a scratch copy of `tests/deps.sh` runs with a `deps.txt` of two synthetic libraries whose URLs are `https://example.invalid/<name>.git` and whose pinned commits are those of two scratch git repositories, so no real library, tag or network is needed; 'the source checkout' is a scratch directory whose `tests/.lib/<name>` holds those repositories.


### Requirement: A new worktree is seeded without the network

`tests/deps.sh --from <checkout>` SHALL copy `<checkout>/tests/.lib/<name>` into `tests/.lib/<name>` for each library of `tests/deps.txt` that is absent or not at its pinned commit and that sits in the checkout at the pinned commit with a clean work tree, using no network; it SHALL copy with the umask of the caller (not the source's modes), move a copy into place only after checking its commit, print which libraries it seeded and which it left, and exit 0 when it seeded some or none, so that a hook that calls it goes on; a library that it left SHALL be fetched by `mise run test:deps` as before.
`--from` without a directory, or with another option, SHALL exit 1 with a usage message.
This repository's `scm:worktree:hook:post-create` task SHALL call it with `WT_SOURCE`.


#### Scenario: Libraries at the pinned commit are copied

- **WHEN** `tests/deps.sh --from <source checkout>` runs with `https_proxy=http://127.0.0.1:9` in a tree whose `tests/.lib` is empty
- **THEN** it exits 0, `git -C tests/.lib/<name> rev-parse HEAD` prints the pinned commit for both libraries, and its output says that both were seeded


#### Scenario: A library at another commit is left

- **WHEN** the pinned commit of one library differs from the source's, and the command runs
- **THEN** it exits 0, that library has no `tests/.lib/<name>` directory, the other is seeded, and the output names the left one and says to run `mise run test:deps`


#### Scenario: A modified source library is left

- **WHEN** a file of the source's library is modified and the command runs
- **THEN** that library is left and named, and the other is seeded


#### Scenario: The umask decides the modes

- **WHEN** the source's library directories have mode 0775 and the command runs under umask 0027
- **THEN** `stat -c '%a' tests/.lib/<name>` prints 750


#### Scenario: A library already at its pin is not touched

- **WHEN** `tests/.lib/<name>` is already at the pinned commit and the command runs
- **THEN** its inode and modification time are unchanged, and the output says it is already at the pinned commit


#### Scenario: A source without libraries

- **WHEN** the source checkout has no `tests/.lib`
- **THEN** the command exits 0 and names both libraries as left


#### Scenario: Bad usage

- **WHEN** `tests/deps.sh --from` runs without a directory
- **THEN** it exits 1 and prints a usage message


#### Scenario: The hook seeds a new worktree

- **WHEN** `scripts/worktree-hooks.sh post-create` runs in a scratch copy of this repository with `WT_SOURCE` set to a checkout that holds the pinned libraries
- **THEN** `tests/.lib` of the copy holds them at the pinned commits, and the run made no network call


### Requirement: The global tasks are tested

The suite SHALL prove the helper `home/dot_config/mise/lib/scm.sh` and the tasks `scm:worktree:{new,rm,done,ls}` and `agent:dispatch` in `tests/unit/scm-worktree-*.bats`, with the helpers `tests/helpers/scm.sh`, `tests/helpers/fake-herdr` and `tests/helpers/fake-gh`, running the real `git`, `jq`, `mise` and `usage` in a scratch home under `env -i`, with the tasks copied from `home/dot_config/mise/` into a scratch `MISE_CONFIG_DIR` (without the `executable_` prefix, mode 0755).
A missing tool SHALL skip the test and name the tool.
The fake herdr SHALL answer with the shapes of herdr 0.9.5, log every call, and SHALL exit 1 on `workspace close --group`, on `worktree remove` and on a close of the primary workspace.
Every scenario of the `global-mise-tasks` spec SHALL be mapped to its test in a second scenario table of `tests/README.md`, and each mutant of `tests/mutants/scm/` SHALL make at least one test fail.


#### Scenario: Every scenario is mapped

- **WHEN** `rg -c '^#### Scenario' openspec/specs/global-mise-tasks/spec.md` runs after this change is archived, and the rows of the `global-mise-tasks` table of `tests/README.md` are counted
- **THEN** the number of rows equals the count


#### Scenario: A missing tool skips

- **WHEN** a test file of the global tasks runs with a `PATH` that has no `usage`
- **THEN** its tests are skipped and the output names `usage`


#### Scenario: The fake refuses what the tasks must never do

- **WHEN** `fake-herdr workspace close w1 --group` and `fake-herdr worktree remove --path /x` run against a state with a primary workspace
- **THEN** both exit 1 and the log of the fake records them


#### Scenario: The real repository is untouched

- **WHEN** `tests/run.sh tests/unit/scm-worktree-*.bats` runs
- **THEN** `git worktree list` and `git status --short` of the repository that holds the suite print the same before and after, and the canary scan of the run prints 0


#### Scenario: The mutants

- **WHEN** `mise run test:mutants` runs
- **THEN** it exits 0, and the mutants of `tests/mutants/scm/` (`--group` added to the close, the integration ref ignored, `WT_FORCE` always set, the rename skipped, the one-writer check removed) each make at least one test fail


#### Scenario: shellcheck

- **WHEN** `shellcheck -x` runs on `tests/helpers/scm.sh`, `tests/helpers/fake-herdr`, `tests/helpers/fake-gh` and `scripts/worktree-hooks.sh`
- **THEN** it exits 0


<!-- vim: set ts=2 sts=2 sw=2 et endofline fixendofline spell spl=en : -->
