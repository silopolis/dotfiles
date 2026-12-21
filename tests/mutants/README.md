# Mutants: proof that a suite can fail

A suite that cannot fail is not a proof.
`mise run test:mutants` (`tests/mutants/run.sh`) runs each suite against a deliberately broken copy of the code under test and checks how many tests fail.
`mise run test` does not run them.

For each row of the table, the script copies `.chezmoiroot` and `home/` into a scratch directory, changes one file of the copy, and runs `tests/run.sh` on the named test files with `DOTFILES_TEST_SOURCE` pointing at the copy.
The repository itself is never changed: the script compares `git status --porcelain` before and after.
A mutant that changes nothing is an error, so that a stale mutant cannot pass for a proof.

Changes: `replace <file>` puts a file of this directory over the target, and `sed <file>` applies a sed script of this directory to it.
Expected failures: `exactly N` for a mutant whose failures are counted one by one, `at least N` for the others.

| Mutant | Tests run | File changed | Change | Failures |
| --- | --- | --- | --- | --- |
| wrapper-broken | tests/unit/agent-env.bats | home/dot_config/shell/rc.d/445-tools_opencode.sh | replace wrapper/broken.sh | exactly 9 |
| startup-cache-name-only | tests/unit/completion-cache.bats | home/dot_config/shell/rc.d/335-shell_completion_cache.sh | sed startup/cache-name-only.sed | at least 6 |
| startup-generator-prints | tests/smoke/startup-silent.bats | home/dot_config/shell/rc.d/335-shell_completion_cache.sh | sed startup/generator-prints.sed | at least 3 |
| startup-rc-twice | tests/smoke/startup-single.bats | home/dot_config/shell/profile | sed startup/rc-twice.sed | at least 2 |
| startup-refresh-ignored | tests/unit/completion-cache.bats tests/smoke/startup-cache.bats | home/dot_config/shell/rc.d/335-shell_completion_cache.sh | sed startup/refresh-ignored.sed | at least 4 |
| install-run-ignores-dry-run | tests/unit/install-scripts-isolated.bats | home/.chezmoitemplates/script-lib.sh | sed install/run-ignores-dry-run.sed | at least 10 |
| install-need-always-ok | tests/unit/install-scripts-isolated.bats | home/.chezmoitemplates/script-lib.sh | sed install/need-always-ok.sed | at least 9 |
| install-limits-lower | tests/unit/install-scripts-isolated.bats | home/.chezmoiscripts/run_onchange_before_02-system-limits.sh.tmpl | sed install/limits-lower.sed | at least 3 |
| install-session-weakens | tests/unit/install-scripts-isolated.bats | home/.chezmoiscripts/run_onchange_before_03-session-defaults.sh.tmpl | sed install/session-weakens.sed | at least 4 |
| startup-unset-removed | tests/smoke/startup-behaviour.bats | home/dot_config/shell/rc.d/010-env_user.sh | sed startup/unset-removed.sed | at least 4 |
| env-path-no-clean | tests/unit/path-helper.bats tests/unit/env-path-files.bats tests/smoke/environment-path.bats | home/dot_config/shell/rc.d/035-env_path_helper.sh | sed env/path-no-clean.sed | at least 8 |
| env-lc-all-forced | tests/unit/locale.bats tests/smoke/environment-locale.bats | home/dot_config/shell/rc.d/020-env_defaults.sh | sed env/lc-all-forced.sed | at least 10 |
| env-keys-at-startup | tests/smoke/environment-keys.bats tests/smoke/startup-behaviour.bats | home/dot_config/shell/rc.d/010-env_user.sh | sed env/keys-at-startup.sed | at least 3 |
| env-desktop-full-pass | tests/smoke/environment-desktop.bats tests/smoke/startup-single.bats | home/dot_config/shell/profile | sed env/desktop-full-pass.sed | at least 4 |
| env-shellrc-no-guard | tests/smoke/environment-shellrc.bats | home/dot_config/shell/shellrc | sed env/shellrc-no-guard.sed | at least 4 |
| env-highlighting-not-last | tests/unit/rc-d-files.bats | home/dot_config/shell/rc.d/999-highlighting.sh | sed env/highlighting-not-last.sed | at least 1 |
| env-history-no-merge | tests/unit/history.bats | home/dot_config/shell/rc.d/320-shell_history.sh | sed env/history-no-merge.sed | at least 2 |
| env-history-merge-unchecked | tests/unit/history.bats | home/dot_config/shell/rc.d/320-shell_history.sh | sed env/history-merge-unchecked.sed | at least 1 |
| env-umask-in-startup | tests/smoke/environment-umask.bats | home/dot_config/shell/rc.d/020-env_defaults.sh | sed env/umask-in-startup.sed | at least 3 |
| nvim-dev-no-refusal | tests/unit/nvim-dev.bats | home/dot_local/bin/executable_nvim-dev | sed nvim-dev/no-refusal.sed | exactly 3 |
| scm-integration-ignored | tests/unit/scm-worktree-integration.bats | home/dot_config/mise/lib/scm.sh | sed scm/integration-ignored.sed | at least 17 |
| scm-force-always | tests/unit/scm-worktree-hooks.bats | home/dot_config/mise/lib/scm.sh | sed scm/force-always.sed | at least 4 |
| scm-rename-skipped | tests/unit/scm-worktree-keep.bats | home/dot_config/mise/tasks/scm/worktree/executable_rm | sed scm/rename-skipped.sed | at least 12 |
| scm-group-close | tests/unit/scm-worktree-close.bats | home/dot_config/mise/tasks/scm/worktree/executable_rm | sed scm/group-close.sed | at least 27 |
| scm-one-writer-removed | tests/unit/scm-worktree-dispatch.bats | home/dot_config/mise/tasks/agent/executable_dispatch | sed scm/one-writer-removed.sed | at least 10 |

The wrapper mutant replaces the `opencode` function with `opencode() { command env opencode "$@"; }`, which hands the whole environment to the binary.
Three checks fail in each of the three shells: the synthetic set is not removed, a variable added later is not removed, and the secret-named names do not disappear from the list of what the stub sees.

The startup mutants and what they break:
- `startup-cache-name-only` keys the cache on the tool name only, so a tool that moved or was replaced keeps its cache file: the "tool resolves to another file", "header follows the new real path" and "tool newer than the cache" checks fail in zsh and in bash (6).
- `startup-generator-prints` makes the regeneration of a completion script print, so the silent-startup tests that start a home with a cold cache fail: the cold start under a terminal, and the two interactive starts without a terminal (3); the non-interactive login shells load the environment part only since group 6 of `correct-shell-environment`, so they no longer run a generator.
- `startup-rc-twice` makes `profile` source the shared configuration for an interactive login shell on top of the rc file of the shell, so `zsh -l -i` and `bash -l -i` make two passes (2).
- `startup-refresh-ignored` makes `SHELL_COMPLETION_REFRESH=1` regenerate nothing: the refresh check of the unit file and of the smoke file fail in each shell (4).
- `startup-unset-removed` stops `rc.d/010-env_user.sh` from dropping the inherited variable: three private-environment checks and the desktop replay check fail (4).

The environment mutants and what they break:
- `env-path-no-clean` makes `_path_clean` return at once, so `PATH` keeps its duplicates, its missing directories and its empty entries: the helper's own `_path_clean` checks, the base `PATH` check, the unclean-start checks (no duplicate and no missing directory in any kind, an inherited directory that does not exist is dropped) and the four nested-shell checks fail (ten, plus the two `shellcheck` checks, which see an unreachable line).
- `env-lc-all-forced` puts the old `LC_ALL` default back after `LANGUAGE`, so the locale of the session is overridden again: the unit checks of the filter and of the defaults, the check that the file sets no `LC_ALL`, the two "no forced LC_ALL" smoke checks, the check of a missing inherited locale and the check of the man alias fail (14, 12 when `fr_FR.UTF-8` is not generated).
- `env-keys-at-startup` makes `010-env_user.sh` source the private file again after it unsets the revoked variable: the desktop replay and the non-interactive login kinds export the two synthetic names again, so the "every shell kind" check, the check of the desktop replay of that file and the desktop replay check of `startup-behaviour.bats` fail (3); an interactive shell still ends without them, because `446-tools_secrets.sh` unsets the inherited copies after `010` ran.
- `env-desktop-full-pass` makes the non-interactive branch of `profile` run a whole `rc.d` pass (the debug line of `shellrc`, then every file) instead of sourcing `shell/environment`: the desktop replay, `zsh -l -c` and `bash -l -c` print an `rc.d` line and no `environment` line and export the names of the aliases file and of the interactive files again, so the "No rc.d pass" check, the "no longer gets" check, the first-entry check and the "only env_ files" check of `environment-desktop.bats`, and the two non-interactive login checks of `startup-single.bats`, fail (6).
  A mutant that sources `shellrc` there would be no mutant: once `shellrc` has its guard it returns at once in that branch.
- `env-shellrc-no-guard` removes the interactive guard of `shellrc`, so a non-interactive shell that sources it, or the bash that sshd starts for a command and that reads `~/.bashrc`, runs the whole `rc.d`: the four checks of `environment-shellrc.bats` fail (4).
- `env-highlighting-not-last` turns the `source` line of `999-highlighting.sh` into a no-op, so the last `rc.d` file in name order no longer sources zsh-syntax-highlighting: the "last file" check of `rc-d-files.bats` fails (1).
- `env-umask-in-startup` appends `umask 0022` to `020-env_defaults.sh`, an `env_` file that the desktop replay and the interactive shells all load, so each of them ends its startup with 0022 whatever umask it started with: the three kinds of `environment-umask.bats` fail on the 0027 start (3).
- `env-history-no-merge` makes the merge write the new history file as it is, so the entries of a legacy file that a trim turned back into a regular file are dropped when the link is put back: the two "merge after a trim" checks, zsh and bash, and the five failed-merge checks, whose last step expects the next start to merge, fail (7).
- `env-history-merge-unchecked` removes the `pipefail` line of the migration: the zsh merge is a pipeline, so an `awk` that prints part of its output and then fails leaves a partial file with a status of 0, which replaces the new history and loses its lines: the "part of its output" check of the failed-merge scenario fails (1).
  The two checks of an `awk` that fails with nothing printed still pass, because the guard against an empty output holds; the line that the mutant removes is what catches a partial output.

The live tests have no mutant: `smoke/*-live.bats` read this machine, and a change of the code under test cannot make them fail on a copy of the source.
The two checks of `environment-live.bats` that wait for a new login (`DOTFILES_TEST_AFTER_LOGIN=1`) are the same: what they prove is the state of the session, not a file of the source; the function that counts the names has its own unit test, on a synthetic file and a synthetic process.

The install-script mutants and what they break:
- `install-run-ignores-dry-run` makes `run()` of the shared helper execute whatever the dry-run switch says, so every dry-run check that goes through `run` fails: the apt update, the limits install, the brew file install, the mise reshim, the bat cache, the VSCodium install and the brew completions link (10).
- `install-need-always-ok` makes `need()` succeed for a missing tool, so the checks of a script that must skip when a tool is absent fail: mise, pipx, jq, kubectl, kubectl-krew, vim, bat and codium (9).
- `install-limits-lower` makes the limits script declare half of the soft limit, so a file that already matches no longer does, and the content that is written is no longer the declared one (3).
- `install-session-weakens` makes the session defaults script treat every live umask as one it may replace, so a stricter umask in the comment field is overwritten instead of left: the scenario "A stricter live value is left" (the comment-field umask and the home mode), the check of the left umask entries (its first case, the stricter one), and the checks of a stricter sudo umask, read directly and read through sudo, fail (4).

The development command mutant and what it breaks:
- `nvim-dev-no-refusal` removes the `exit 1` of `nvim-dev`, so a missing profile prints its message and then starts `nvim` anyway: the three checks of a refusal fail, the missing profile, the dangling symlink and the profile that exists only outside `XDG_CONFIG_HOME` (3).

The global worktree task mutants and what they break (they change `lib/scm.sh` or a task of `home/dot_config/mise/tasks/scm/worktree/`, and run the `scm-worktree-*.bats` files that name the behaviour):
- `scm-integration-ignored` makes `scm_integration_ref` print `origin/main` and return at once, whatever the project and global settings say: every check that sets `scm_integration_branch` or `scm_integration_local` fails, the base of `new` (project, global and local settings), the proof of `done` and `rm` against `origin/dev` and against a local `dev`, the refusal of a missing or a bad ref, and the messages that name the ref (17).
- `scm-force-always` makes `scm_removal_env` add `WT_FORCE=1` whether or not the removal is forced, so the hooks of a normal removal see a forced one: the two checks of the nine variables (no `WT_FORCE` among them), the check of a normal removal and the check of a `done` without `--force` fail (4); the checks of a forced removal still pass.
- `scm-rename-skipped` makes `rm` take the deleting branch whatever the pattern says, so a merged branch is deleted although its new name was chosen and checked: every check that expects the kept branch fails, with the project setting, the flag, `done` passing the flag down, `done --all-merged`, a forced removal, the failed-rename warning and the checks that the branch is still checked out while the hooks run (12); the refusals, which stop before the rename, still pass.
- `scm-group-close` makes `rm` close the linked workspace with `--group`, the option that closes the primary workspace and every linked one: the fake herdr refuses it (status 1, a line in its refusal log), so the close fails, `rm` warns and goes on, and every check that expects the workspace close in the call log fails, as does every check that the fake refused nothing (27)
- `scm-one-writer-removed` makes the condition of the one-writer check of `agent:dispatch` never hold, so a dispatch into a linked worktree that already has an agent is not refused: it creates its tab and starts a second agent there, and every check that expects the refusal (the second agent, a subdirectory, the foreground directory, a link, an agent without a name, an agent list that cannot be read) fails (10); the checks that expect no refusal (the main checkout, a shared prefix, outside git) still pass

<!-- vim: set ts=2 sts=2 sw=2 et endofline fixendofline spell spl=en : -->
