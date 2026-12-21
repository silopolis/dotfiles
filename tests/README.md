# Tests

The proof of this repository's shell code: the wrapper that keeps secrets out of an agent's environment, the shell startup, the chezmoi install scripts, and the global worktree tasks (`scm:worktree:*`, `agent:dispatch`) with the project hooks of this repository.
It is a bats suite, run with one command, in a scratch home, with a JUnit report.
Nothing here is deployed: `tests/` sits outside `home/`, so chezmoi never sees it.

## Run it

- `mise install` once, and `mise run test:deps` once (it fetches the pinned helper libraries into `tests/.lib`, anonymously, and does nothing when they are already there).
  The runner is pinned under its long name, `aqua:bats-core/bats-core`: `mise install bats` with the short name would install a second copy, so use `mise install` as it is.
- `mise run test` runs the unit and smoke levels and writes `tests/.reports/report.xml`.
- `mise run test:live` runs everything, including the tests that read this machine (serial).
- `mise run test:mutants` proves that each suite can fail (see `mutants/README.md`).
- `tests/run.sh [bats options] [paths]` is what the tasks call; it works from any directory and takes test files or directories to run only those.
- `tests/deps.sh --from <checkout>` seeds `tests/.lib` from the `tests/.lib` of another checkout of this repository, with no network call: a library is copied (with the umask of the caller, not the source's modes) only when the checkout holds it at the commit that `deps.txt` pins with a clean work tree, and any other library is left for `mise run test:deps`.
  A new worktree is seeded this way: the `post-create` hook of `mise.toml` (`scripts/worktree-hooks.sh`) runs it with the main checkout.
  It replaces a library of this tree that is at another commit, so run it while no test run is using the libraries; the tests of it work on scratch copies (`helpers/seed.sh`).

The run prints `jobs: <n>` first, then the TAP lines, then the numbers of tests, failures and skips and the result of the canary scan.
It exits 0 when every test passes or is skipped.

## Levels

### Unit

One file or one rendered script runs under `env -i` with a scratch home.
Every tool it calls is a stub, and nothing reaches the network.
The shell is real (zsh, bash), the tools are not.
A file takes seconds.
Where a unit test needs a real utility (`git`, `jq`, `unzip`, `python3`, `shellcheck`, a second bash, `hostnamectl`, `lscpu`) it finds it at run time and skips, naming it, when it is absent.

### Smoke

Real interactive shells start on a scratch render of the shell targets, under a pseudo-terminal when the check is about a terminal, or a real tool runs in a sandbox of scratch directories (the real `mise reshim`).
It runs by default and may take a few seconds per file.
The render is one apply of the shell targets into an empty scratch destination, with a generated configuration and the scripts, externals and encrypted files left out; `helpers/render.sh` is the only place of the suite that applies anything.
`smoke/render.bats` tests the render itself: synthetic identity values and no encryption key, no external and no encrypted file, no need of `hostnamectl` or `lscpu`, and a new destination of mode 0750 that the real home never sees.
The tests that read this machine are the smoke files named `*-live.bats`, tagged `live`, and skipped unless `DOTFILES_TEST_LIVE=1`.

### E2E

An apply into a scratch destination or a disposable machine, opt-in.
It is defined here and has no directory and no test yet: bats 1.14 errors on an empty suite, and none of the three ported suites belongs at this level.

## The install-script harness

Both modes put a logging stub first on `PATH` for each tool the install scripts call (`sudo`, `apt-get`, `dpkg-query`, `brew`, `pipx`, `mise`, `kubectl`, `kubectl-krew`, `codium`, `vim`, `gh`, `rustup`, `bat`, `unzip`, `chezmoi`, `curl`, `python3`, `chfn`, `getent`, `visudo`, `locale-gen`, `locale`).
A script passes when it exits 0 and both the sudo log and the refused-command log are empty.

### Isolated mode

A scratch `HOME` (a copy of the fixture's home directory), a `PATH` of the stubs and of a curated directory of base utilities only, and standard input from `/dev/null`: the script can call nothing but stubs.
A stub logs its arguments and answers from the fixture directory.
A fixture may also answer for `sudo` itself (exit status 99 leaves the answer to the stub), `-t TOOL` stubs one more tool for a run (a base utility such as `chmod`), and `-M MODE[:PATH]` sets the mode of the scratch home or of a path below it.
It refuses a script whose `use_tool_dirs` lists a real directory, because a real `/usr/bin` in front of the stubs would let real tools run.

### Live read-only mode

The real `HOME` and `PATH`.
The stub forwards an allow-list of read-only calls to the real tool (`brew list`, `brew completions state`, `mise ls`, `pipx list`, `codium --list-extensions` and the like, and a few calls it rewrites into a harmless form) and refuses and logs everything else.
`sudo` is a logging stub in both modes: it never elevates.
Live mode is used only by the live tests.

## The global-task harness

The tests of the global mise tasks (`scm:worktree:{new,rm,done,ls}`, `agent:dispatch` and the helper `lib/scm.sh`) run the real `git`, `jq`, `mise` and `usage`, because the project variables, the trust and the hooks that the tasks depend on must run for real.
`helpers/scm.sh` builds, below the test's own directory, a bare `origin` with `main` and `dev`, a clone of it, a scratch `MISE_CONFIG_DIR` that holds the helper and the tasks copied from the source under test (`DOTFILES_TEST_SOURCE`), and a `bin` directory that is the whole `PATH`: links to the real tools, and the two fakes under the names `herdr` and `gh`.
The tasks run under `env -i`, with no `HERDR_` variable and no configuration of the machine; the tasks deployed under `~/.config/mise` are never run.
Nothing reaches the live herdr: `helpers/fake-herdr` keeps its state in JSON under the test's directory, logs every call, and exits 1 on `workspace close --group`, on `worktree remove` and on a close of the primary workspace; `helpers/fake-gh` answers `pr list` from a file.
A test that must show that no network was reached puts a probe in its `bin` (`dt_seed_probe` of `helpers/seed.sh`): a `git` that logs its calls and refuses the commands and the URLs that could reach a network, and a `curl`, `wget` and `ssh` that fail.
`tests/deps.sh --from` and `scripts/worktree-hooks.sh` are tested on scratch copies of themselves (`helpers/seed.sh`: two synthetic libraries pinned to scratch repositories, a source checkout that holds them, and a tree that holds the copies); a test never runs the repository's own `tests/deps.sh`, which would replace the libraries the run is using.
Each mutant of `mutants/scm/` breaks the helper or a task, and makes at least one test of these files fail (see `mutants/README.md`).

## Isolation rules

- Every test runs the code under test under `env -i`, with a scratch home below `BATS_TEST_TMPDIR`; the real home is read only by the live tests.
- `run.sh` runs bats with a scratch `HOME` and `TMPDIR`, with the exported variables whose names match the secret pattern removed (the names are computed at the call and never printed), and with `PARALLEL=--will-cite` for that process only.
- A test never applies (except the render of the smoke level), installs, uninstalls or calls `sudo`.
  The dry-run variable of the install scripts is set on a rendered script run by the harness, and nowhere else.
- A shell started on the render has mise confined to its scratch home (`MISE_CEILING_PATHS` and friends), so a scratch home that sits inside a repository, because `TMPDIR` points there, reads no configuration above it.
- Names and canaries are built at run time from parts: no committed file holds a secret-looking name or a canary value.
  After each run `run.sh` scans the report and the output for the canaries of the run and fails when it finds one; the lines of the output that hold one are dropped from what is shown.

## Variables

| Variable | Meaning |
| --- | --- |
| `DOTFILES_TEST_LIVE` | `1` runs the tests that read this machine, serially; they skip without it |
| `DOTFILES_TEST_AFTER_LOGIN` | `1`, together with `DOTFILES_TEST_LIVE=1`, runs the two live checks that only a new login can satisfy (`smoke/environment-live.bats`: umask `0027` in the user manager, `plasmashell` and a new shell, and no name of the private file in the user manager and in the ancestors of the test); it means that the deployment of the change `correct-shell-environment` is done and the machine was rebooted, and without it they skip, naming it, so that `mise run test:live` stays green before the deployment; run it in a terminal where `secrets load` was not typed |
| `DOTFILES_TEST_BASE_REF` | a git ref to render and compare with (`startup-compare.bats`); the tests skip without it |
| `DOTFILES_TEST_BASE_ALLOW` | a file, one name per line (an alias, a function or a variable name, or a whole listing line): the differences with the base ref that the change claims; the two names of the synthetic private file are always added to it, at run time |
| `DOTFILES_TEST_SOURCE` | the tree under test, a directory that holds `.chezmoiroot` and `home/`; the repository by default, a scratch copy for a mutant |
| `DOTFILES_TEST_TMPDIR` | where `run.sh` makes its scratch directory (default `TMPDIR`, then `/tmp`) |
| `DOTFILES_TEST_REPORTS` | where the report and the output are written (default `tests/.reports`) |
| `DOTFILES_TEST_JOBS` | the number of parallel jobs (default: the cores, at most 8; always 1 for a live run) |

`run.sh` also sets `DOTFILES_TEST_REAL_HOME` and `DOTFILES_TEST_REAL_CONFIG` for the live tests, and two counts of the secret-like names of the real environment (taken before anything is hidden, never the names).

Tools are looked up once, by `run.sh` (or by the suite setup when a file is run with `bats` alone), before the home is replaced by a scratch home, and handed to the tests as `DT_TOOL_<NAME>`.
The lookup reads `PATH` only, and asks `mise` for a shim, passing over one that is dead (a shim of a tool that is not active in the directory): a `PATH` without the tool makes it missing, and the tests that need it skip and name it.
The helpers also read three variables that a test may set for one call: `DT_TIMEOUT` (seconds, default 60, after which a started command is killed and the test fails instead of hanging the run), `DT_START_PATH` (the `PATH` of a shell started on the render) and `DT_RENDER_PATH` (the `PATH` of a render of an install script).

## Layout

- `run.sh`, `deps.sh`, `deps.txt`: the entry point, and the pinned helper libraries (name, URL, tag, commit; a moved tag fails the fetch); `deps.sh` fetches them, or seeds them from another checkout with `--from`.
- `unit/`, `smoke/`: the `.bats` files, one per area.
  The global worktree tasks have `unit/scm-worktree-{new,hooks,merge,ls,dispatch,static,integration,keep,herdr,close}.bats` (one per area of the tasks), `unit/scm-herdr-helpers.bats` (the helpers of `lib/scm.sh` that read herdr), `unit/scm-fakes.bats` and `unit/scm-worktree-harness.bats` (the two fakes and the harness themselves) and `smoke/scm-worktree-live.bats` (the deployed targets, tagged `live`).
  `unit/deps-from.bats` tests `tests/deps.sh --from` and `unit/worktree-hooks.bats` the two hooks of this repository (`scripts/worktree-hooks.sh`) and their tasks in `mise.toml`.
- `helpers/*.sh`: plain bash that calls no bats function and reads no bats variable, so that another runner can reuse it: `common.sh` (tool lookup, shells, GNU time), `scratch.sh` (scratch homes, the `env -i` and pseudo-terminal runners), `synth.sh` (synthetic names and canaries), `fixtures.sh` and `script-fixtures.sh` (stubs and fixtures made at run time), `render.sh` (the scratch render and the shells started on it), `kinds.sh` (the thirteen shell kinds of the environment tests, and the counts they print), `compare.sh`, `timing.sh`, `scripts.sh` (render the install scripts, read the data), `harness.sh` and `stub` (the two modes), `session-probe.sh` (the probe of `manual-steps.md` of the change `correct-shell-environment`, which prints counts and modes for the user's live checks), `live.sh` (the lines of that probe that the live tests reuse, the walk up the parent chain and the count of the names of a private file that a process holds), `scm.sh` (the harness of the global tasks: a scratch repository with a bare origin, the tasks copied into a scratch mise configuration, `env -i`) and `seed.sh` (the scratch world of the seeding tests, and the probe that proves that no network was reached).
- `helpers/fake-herdr`, `helpers/fake-gh`: the test doubles of `herdr` and `gh` that the harness puts in the `PATH` of the tasks, bash and `jq` scripts that are run, never sourced; the header of each is its reference.
- `helpers/bats/`: the bats glue only: `load.bash` (libraries and the `require_*` skips), `scripts.bash`, `setup_suite.bash`.
- `fixtures/`: small synthetic files (each under 4 KiB).
- `mutants/`: the deliberately broken copies of the code under test, and their README.
- `.lib/` and `.reports/` are git-ignored.

## Other suites

Planned suites keep their own paths and runners; they are classified here and not moved.

| Path | Level | Runner |
| --- | --- | --- |
| `tests/global-mise-tasks/` (Python `unittest`) | unit, with fakes for the provider, chezmoi and herdr; the age round trip is smoke | `python3 -m unittest discover` |
| `tests/machine/` (a machine harness) | its pytest tests against a fake engine are unit; the stages run in guests are e2e | `uv run pytest`, `mise run machine:*` |

A fake that one of those suites keeps under a scratch path of its own is theirs to change; the rule of this suite is a scratch directory from the test's own temporary directory.

## Platform

Linux only: the wrapper stub reads `/proc`, and the tests use GNU `stat`, `touch` and `find`.
GNU parallel runs the tests of `--jobs` when it is found, and GNU time times the startup when it is found (by a path resolved at run time, because `time` is a reserved word in both shells); `date` is the fallback.

## Scenarios

Each scenario of the specifications that this suite proves, with the file that proves it, or the reason it is manual.
The rows of this table equal the number of scenarios of `openspec/specs/agent-environment/spec.md`, `shell-startup/spec.md`, `install-scripts/spec.md` and `shell-environment/spec.md`, and of the one requirement of `neovim-config/spec.md` that a test proves, the development command (the other requirements of that specification are checked by hand with chezmoi).
The ids in parentheses are the names that the old scratch harness gave its cases: each test name of the isolated, render and live files starts with one, except three live cases that were renamed, `bat-live-scratch` (the test `live bat-scratch`), `vimrc-no-N` (`live vimrc`) and `mise-pending` (`live mise-pending`).

| Specification | Scenario | Proof |
| --- | --- | --- |
| agent-environment | Defined in both shells | `unit/agent-env.bats` (the `zsh`, `bash` and `brewbash` tests named `... defined as a function`) |
| agent-environment | Sourcing prints nothing and runs nothing | `unit/agent-env.bats` (sourcing prints nothing, sourcing runs nothing) |
| agent-environment | Syntax and target | `unit/agent-env.bats` (`bash -n`, `zsh -n`) and `smoke/agent-env-live.bats` (the deployed target equals the source) |
| agent-environment | Interactive shells load it | `smoke/agent-env-interactive.bats` |
| agent-environment | The synthetic set is removed | `unit/agent-env.bats` (synthetic set removed, canary scan) |
| agent-environment | A variable added later is covered | `unit/agent-env.bats` (variable added later is covered) |
| agent-environment | No name is written in the file | `unit/agent-env.bats` (no name of a variable is written in the file) and `smoke/agent-env-live.bats` (names of the environment file) |
| agent-environment | A multi-line value does not break the call | `unit/agent-env.bats` (multi-line value) |
| agent-environment | Non-matching names survive | `unit/agent-env.bats` (non-matching names survive) |
| agent-environment | The calling shell keeps its variables | `unit/agent-env.bats` (calling shell keeps its variables) |
| agent-environment | No lowercase secret is hiding | `smoke/agent-env-live.bats` (counts taken by `run.sh` before it hides anything) |
| agent-environment | Arguments are unchanged | `unit/agent-env.bats` (five arguments, glob, empty, quote and dollar arguments) |
| agent-environment | Exit status | `unit/agent-env.bats` (exit status 7 comes back) |
| agent-environment | No recursion | `unit/agent-env.bats` (no recursion) |
| agent-environment | Bypass keeps the environment | `unit/agent-env.bats` (bypass keeps the environment) |
| agent-environment | Documented | `unit/agent-env.bats` (`AGENTS.md` documents the bypass) |
| agent-environment | Live agent process | manual: a herdr tab where the user types `secrets load`, then a probe agent, counted by process id |
| agent-environment | opencode still works | manual: the probe agent of the live check |
| agent-environment | The probe tab is removed | manual: the probe agent of the live check |
| shell-startup | Interactive startup time | `smoke/startup-live.bats` (median of 7 alternating rounds) |
| shell-startup | Login startup time | `smoke/startup-live.bats` (same rounds) |
| shell-startup | Login zsh | `smoke/startup-single.bats` |
| shell-startup | The other interactive shells | `smoke/startup-single.bats` |
| shell-startup | Non-interactive login shells | `smoke/startup-single.bats` (zsh and bash: no `rc.d` pass and one environment line) |
| shell-startup | Completion dump | `smoke/startup-single.bats` (five alternating starts) |
| shell-startup | No output with a terminal | `smoke/startup-silent.bats` |
| shell-startup | No output without a terminal | `smoke/startup-silent.bats` |
| shell-startup | Debug output | `smoke/startup-silent.bats` (debug output is on standard error only) |
| shell-startup | Cache hit | `smoke/startup-cache.bats` and `unit/completion-cache.bats` |
| shell-startup | Tool changed | `unit/completion-cache.bats` (tool resolves to another file, tool newer than the cache, an unrelated cache file is left as it was) |
| shell-startup | Failing generator | `unit/completion-cache.bats` (failing generator, empty output, older file kept) |
| shell-startup | Completion still works | `smoke/startup-behaviour.bats` (registrations with the cache filled) |
| shell-startup | Refresh | `smoke/startup-cache.bats` and `unit/completion-cache.bats` |
| shell-startup | Private environment | `smoke/startup-behaviour.bats` (three shells: no name of the private file exported at startup, the revoked name unset) |
| shell-startup | opencode function | `smoke/startup-behaviour.bats` (zsh and bash) |
| shell-startup | Aliases and functions | `smoke/startup-behaviour.bats` (every unconditional name is defined) and, against another ref, `smoke/startup-compare.bats` |
| shell-startup | Desktop session environment | `smoke/startup-behaviour.bats` and, against another ref, `smoke/startup-compare.bats` |
| shell-startup | Interactive login shell | `smoke/startup-behaviour.bats` (PATH of login and plain shells) and, against another ref, `smoke/startup-compare.bats` |
| shell-startup | shellcheck | `unit/aliases.bats` |
| shell-startup | Commands that take arguments | `unit/aliases.bats` (bare shells that source the file, not interactive ones) |
| shell-startup | Minimal environment | `smoke/startup-behaviour.bats` (bash login on a bare terminal) |
| install-scripts | Run each script on the provisioned laptop | `smoke/install-scripts-live.bats` (the ten live runs) |
| install-scripts | Second run in a row | `unit/install-scripts-isolated.bats` (`again-*`, `again-session` among them) |
| install-scripts | Undeclared brew package | `unit/install-scripts-isolated.bats` (`br-drift`) |
| install-scripts | Undeclared pipx venv | `unit/install-scripts-isolated.bats` (`px-miss`: no uninstall call, and the output names the undeclared venv) |
| install-scripts | Undeclared krew plugin | `unit/install-scripts-isolated.bats` (`kr-miss`) |
| install-scripts | Stale mise shim | `smoke/mise-reshim.bats` |
| install-scripts | The mise script refreshes the shims | `unit/install-scripts-isolated.bats` (`mi-reshim`) |
| install-scripts | Nothing to clean on the provisioned laptop | `smoke/install-scripts-live.bats` (`reshim-noop-here`) |
| install-scripts | Limits already match | `unit/install-scripts-isolated.bats` (`lim-match`) |
| install-scripts | Declared value lower than the live one | `unit/install-scripts-isolated.bats` (`lim-lower`, `lim-inf`) |
| install-scripts | Declared value higher than the live one | `unit/install-scripts-isolated.bats` (`lim-absent`, `lim-old`, with the content written) |
| install-scripts | No terminal | `unit/install-scripts-isolated.bats` (standard input is `/dev/null` in every run; `dec-absent`) |
| install-scripts | Input change re-renders the script | `unit/install-scripts-render.bats` (`trigger-matrix`) |
| install-scripts | Unrelated change leaves the script alone | `unit/install-scripts-render.bats` (`trigger-matrix`, `bat-inputs`) |
| install-scripts | No escaped template actions | `unit/install-scripts-render.bats` (`no-escaped`) |
| install-scripts | No literal home or source path | `unit/install-scripts-render.bats` (`no-literal-path`) |
| install-scripts | No absolute path in the pipx spec file | `unit/install-scripts-render.bats` (`pipx-no-abs`) |
| install-scripts | apt only on the Debian family | `unit/install-scripts-render.bats` (`apt-guard`) |
| install-scripts | Tool appears | `unit/install-scripts-render.bats` (`flip-*`) |
| install-scripts | A file that is not executable does not count | `unit/install-scripts-render.bats` (`noexec-pipx`) |
| install-scripts | Rendering does not depend on PATH | `unit/install-scripts-render.bats` (`path-*`) |
| install-scripts | Missing tool is a skip | `unit/install-scripts-isolated.bats` (`mi-none`, `px-nopipx`, `px-nojq`, `kr-nokubectl`, `kr-nokrewbin`, `vm-novim`, `bat-none`, `vs-nocodium`) |
| install-scripts | Tool provided by a mise shim | `unit/install-scripts-isolated.bats` (`px-shim`) and `unit/install-scripts-render.bats` (`flip-kubectl`) |
| install-scripts | Default list | `unit/install-scripts-render.bats` (`dirs-default`) |
| install-scripts | Additional directories | `unit/install-scripts-render.bats` (`dirs-extra`) |
| install-scripts | Override | `unit/install-scripts-render.bats` (`dirs-override`) |
| install-scripts | Bad entry | `unit/install-scripts-render.bats` (`dirs-bad`) |
| install-scripts | Local config wins | `unit/install-scripts-render.bats` (`dirs-config`) |
| install-scripts | A tool in an added directory | `unit/install-scripts-render.bats` (`dirs-flip`) |
| install-scripts | Same directories at run time | `unit/install-scripts-isolated.bats` (`px-extra-dir`) |
| install-scripts | PATH helper | `unit/install-scripts-render.bats` (`usedirs-helper`) |
| install-scripts | Rendered script holds no home path | `unit/install-scripts-render.bats` (`dirs-no-home`) |
| install-scripts | Isolated runs cannot reach real tools | `unit/install-scripts-isolated.bats` (`guard-real`) and `unit/harness.bats` |
| install-scripts | Declarations | `unit/install-scripts-render.bats` (`tools-declared`) |
| install-scripts | What the next apply installs on the provisioned laptop | `smoke/install-scripts-live.bats` (`mise-pending`) |
| install-scripts | Vundle commands under plain Ex mode | `smoke/install-scripts-live.bats` (the repository vimrc under the real Vundle) |
| install-scripts | Extension already installed | `unit/install-scripts-isolated.bats` (`vs-ok`, `vs-case`) |
| install-scripts | Extension missing | `unit/install-scripts-isolated.bats` (`vs-missing`) |
| install-scripts | Identification | `unit/install-scripts-isolated.bats` (`vs-newvsix`, `vs-fb-json`, `vs-fb-name`) |
| install-scripts | Unreadable archive | `unit/install-scripts-isolated.bats` (`vs-badzip`) |
| install-scripts | Listing fails | `unit/install-scripts-isolated.bats` (`vs-listfail`) |
| install-scripts | One failed install | `unit/install-scripts-isolated.bats` (`vs-fail`) |
| install-scripts | Provisioned laptop | `smoke/install-scripts-live.bats` (`live-20-vscodium`, `vscodium-calls`) |
| install-scripts | Linux list | `unit/install-scripts-render.bats` (`krew-lists`) and `unit/install-scripts-isolated.bats` (`kr-ok`) |
| install-scripts | macOS list | `unit/install-scripts-render.bats` (`krew-lists`) and `unit/install-scripts-isolated.bats` (`kr-darwin`) |
| install-scripts | Moving a plugin between lists | `unit/install-scripts-render.bats` (`krew-lists`) |
| install-scripts | Dry run of the brew script | `unit/install-scripts-isolated.bats` (`br-dry`, `br-nobrew-dry`, `br-completions-dry`) |
| install-scripts | Dry-run variable under chezmoi | `unit/install-scripts-isolated.bats` (`dry-chezmoi`) |
| install-scripts | shellcheck on rendered scripts | `unit/install-scripts-static.bats` |
| install-scripts | Everything already set | `unit/install-scripts-isolated.bats` (`ses-set`) |
| install-scripts | Nothing set yet | `unit/install-scripts-isolated.bats` (`ses-nothing` for the recorded calls and their order, `ses-effects`, `ses-locale-append`, `ses-locale-active`) |
| install-scripts | Other GECOS entries are kept | `unit/install-scripts-isolated.bats` (`ses-other-kept`, `ses-other-same`) |
| install-scripts | A stricter live value is left | `unit/install-scripts-isolated.bats` (`ses-stricter`, `ses-other-left`, `ses-sudo-stricter`) |
| install-scripts | An invalid sudoers file is never installed | `unit/install-scripts-isolated.bats` (`ses-invalid-sudoers`) |
| install-scripts | A system without the tools | `unit/install-scripts-isolated.bats` (`ses-no-chfn`, `ses-no-getent`, `ses-no-sudoers-dir`, `ses-no-visudo`, `ses-no-locale-gen`, `ses-no-locale`) |
| install-scripts | Dry run | `unit/install-scripts-isolated.bats` (`ses-dry`) |
| install-scripts | A sudoers file that only root can read | `unit/install-scripts-isolated.bats` (`ses-root-same`, `ses-root-differs`, `ses-root-stricter`, `ses-root-dry`) |
| install-scripts | The sudoers file cannot be compared | `unit/install-scripts-isolated.bats` (`ses-root-fails`, `ses-root-force`) |
| install-scripts | A failing tool changes nothing | `unit/install-scripts-isolated.bats` (`ses-getent`, `ses-locale-query`, `ses-tmp`, `ses-locale-gen-file`, `ses-no-sudo`, `ses-invalid-sudoers`, and the failed writes `ses-chfn-fails`, `ses-sudo-fails`, `ses-locale-install-fails`, `ses-locale-gen-fails`, `ses-chmod-fails`) |
| install-scripts | Data checked at render time | `unit/install-scripts-render.bats` (`session-render`, `session-tools`, and the trigger `trigger-matrix` rows of the session data) |
| shell-environment | No rc.d pass in the desktop replay | `smoke/environment-desktop.bats` and `smoke/startup-single.bats` |
| shell-environment | What the session keeps | `smoke/environment-desktop.bats` |
| shell-environment | What the session no longer gets | `smoke/environment-desktop.bats` |
| shell-environment | Only env_ files hold the environment | `smoke/environment-desktop.bats` (the static search, and the test that the search finds what it must) |
| shell-environment | A login sh loads nothing | `smoke/environment-desktop.bats` (skipped, naming it, where `sh` is bash) |
| shell-environment | Every shell kind | `smoke/environment-keys.bats` |
| shell-environment | Inherited copies are dropped | `smoke/environment-keys.bats` |
| shell-environment | The revoked variable stays unset | `smoke/environment-keys.bats` |
| shell-environment | Load in the calling shell and its children | `unit/secrets.bats` (zsh and bash) |
| shell-environment | A child shell keeps what its parent loaded | `unit/secrets.bats` |
| shell-environment | Unload and status | `unit/secrets.bats` |
| shell-environment | No private file | `unit/secrets.bats` |
| shell-environment | No name in the repository | `unit/secrets.bats` (the `rg` half) and `smoke/environment-live.bats` (the names of the private file, kept in memory) |
| shell-environment | No duplicates and no missing directory | `smoke/environment-path.bats` |
| shell-environment | Inherited entries are kept | `smoke/environment-path.bats` |
| shell-environment | User bin directories first | `smoke/environment-path.bats` and `smoke/environment-desktop.bats` (the first entry) |
| shell-environment | Nested shells do not grow PATH | `smoke/environment-path.bats` |
| shell-environment | The helper | `unit/path-helper.bats` and `unit/env-path-files.bats` |
| shell-environment | No forced LC_ALL | `unit/locale.bats` and `smoke/environment-locale.bats` |
| shell-environment | No locale warnings from the user's files | `smoke/environment-locale.bats` (`perl -e1` in every kind) |
| shell-environment | An inherited missing locale is dropped | `unit/locale.bats` and `smoke/environment-locale.bats` |
| shell-environment | Default when LANG is unset | `unit/locale.bats` |
| shell-environment | The man alias takes effect | `smoke/environment-locale.bats` |
| shell-environment | Non-interactive source | `smoke/environment-shellrc.bats` |
| shell-environment | bash started for an ssh command | `smoke/environment-shellrc.bats` |
| shell-environment | Last file | `unit/rc-d-files.bats` |
| shell-environment | Paths | `unit/history.bats` |
| shell-environment | First start moves the legacy file | `unit/history.bats` |
| shell-environment | Two shells at once | `unit/history.bats` |
| shell-environment | Merge after a trim | `unit/history.bats` |
| shell-environment | A failed merge loses nothing | `unit/history.bats` |
| shell-environment | Source and removal list | `unit/rc-d-files.bats` |
| shell-environment | Startup leaves the umask alone | `smoke/environment-umask.bats` (the desktop replay, `zsh -i` and `bash -l -i`, started with 0027 and with 0002) |
| shell-environment | After the next login | `smoke/environment-live.bats`, opt-in with `DOTFILES_TEST_LIVE=1` and `DOTFILES_TEST_AFTER_LOGIN=1` |
| shell-environment | The live session holds no key | `smoke/environment-live.bats`, opt-in with `DOTFILES_TEST_LIVE=1` and `DOTFILES_TEST_AFTER_LOGIN=1` |
| neovim-config | Starts the development profile | `unit/nvim-dev.bats` (starts nvim with `NVIM_APPNAME=nvim-dev` and the arguments unchanged) |
| neovim-config | Arguments and status come back unchanged | `unit/nvim-dev.bats` (the awkward arguments, no argument, the exit status of nvim) |
| neovim-config | The profile follows the XDG directory | `unit/nvim-dev.bats` (the two `XDG_CONFIG_HOME` checks) |
| neovim-config | A missing profile is refused | `unit/nvim-dev.bats` (a missing profile, a profile that is a symlink to nothing) |
| neovim-config | Works without aliases and in the usual shells | `unit/nvim-dev.bats` (runs under sh, dash and bash, runs as a program found on `PATH`) |
| neovim-config | Portable and published as it is | `unit/nvim-dev.bats` (first line and syntax, shellcheck, no home path and no e-mail address) |
| neovim-config | The target is managed and executable | `unit/nvim-dev.bats` (`chezmoi dump` of the target) |

### The global mise tasks

A second table, for `openspec/specs/global-mise-tasks/spec.md` as it stands once the change `unify-worktree-tasks` is archived: the 7 scenarios of the requirements that the change leaves alone and the 77 of its delta, one row for each, with the file that proves it.
The test names of those files start with the title of their scenario, so `grep '^@test "<title>'` finds them.
The rows equal the number of scenarios of the specification, which `rg -c '^#### Scenario' openspec/specs/global-mise-tasks/spec.md` counts after the archive.
The scenarios that the change adds to `shell-test-harness` and `spec-workflow` are proved by `unit/scm-fakes.bats` and `unit/scm-worktree-harness.bats` (the fakes, the harness and its isolation), `unit/scm-worktree-static.bats` and the `shellcheck` tests of the other files (static checks), `unit/deps-from.bats` (`tests/deps.sh --from`), `unit/worktree-hooks.bats` (the two hooks and their tasks in `mise.toml`) and the mutants of `mutants/scm/`.

| Specification | Scenario | Proof |
| --- | --- | --- |
| global-mise-tasks | Tasks are listed | `unit/scm-worktree-new.bats` |
| global-mise-tasks | Aliases resolve | `unit/scm-worktree-new.bats` |
| global-mise-tasks | Targets match the source | `smoke/scm-worktree-live.bats`, opt-in with `DOTFILES_TEST_LIVE=1`; strict, so red while a deployed target differs from the source in content or mode, until the deployment of the change |
| global-mise-tasks | shellcheck is clean | `unit/scm-worktree-static.bats` |
| global-mise-tasks | Nothing machine-specific | `unit/scm-worktree-new.bats` |
| global-mise-tasks | Happy path | `unit/scm-worktree-new.bats` |
| global-mise-tasks | Duplicate branch is refused | `unit/scm-worktree-new.bats` |
| global-mise-tasks | Repository with its own worktree task | `unit/scm-worktree-new.bats` |
| global-mise-tasks | A base that does not exist | `unit/scm-worktree-integration.bats` |
| global-mise-tasks | core.worktree is reported, not fixed | `unit/scm-worktree-new.bats` |
| global-mise-tasks | Squash-merged branch | `unit/scm-worktree-merge.bats` |
| global-mise-tasks | Commits after the merge keep the branch | `unit/scm-worktree-merge.bats` |
| global-mise-tasks | No gh | `unit/scm-worktree-merge.bats` |
| global-mise-tasks | The proof names the ref | `unit/scm-worktree-integration.bats` |
| global-mise-tasks | Dirty worktree is refused | `unit/scm-worktree-merge.bats` |
| global-mise-tasks | Remote branch is kept | `unit/scm-worktree-merge.bats` |
| global-mise-tasks | A refusing pre-remove hook stops the removal | `unit/scm-worktree-hooks.bats` |
| global-mise-tasks | Order of the steps | `unit/scm-worktree-close.bats` and `unit/scm-worktree-hooks.bats` |
| global-mise-tasks | Fresh worktree survives --all-merged | `unit/scm-worktree-merge.bats` |
| global-mise-tasks | Merged worktree is cleaned by --all-merged | `unit/scm-worktree-merge.bats` |
| global-mise-tasks | Explicit target without own commits | `unit/scm-worktree-merge.bats` |
| global-mise-tasks | Forcing all merged is refused | `unit/scm-worktree-hooks.bats` |
| global-mise-tasks | JSON listing | `unit/scm-worktree-ls.bats` |
| global-mise-tasks | Columns keep their order | `unit/scm-worktree-ls.bats` |
| global-mise-tasks | Counts follow the integration ref | `unit/scm-worktree-ls.bats` |
| global-mise-tasks | A worker is listed | `unit/scm-worktree-ls.bats` |
| global-mise-tasks | Relative brief is refused | `unit/scm-worktree-dispatch.bats` |
| global-mise-tasks | post-create hook runs | `unit/scm-worktree-hooks.bats` |
| global-mise-tasks | post-create knows the main checkout | `unit/scm-worktree-hooks.bats` |
| global-mise-tasks | The removal hooks receive their variables | `unit/scm-worktree-close.bats` and `unit/scm-worktree-hooks.bats` |
| global-mise-tasks | No hook defined | `unit/scm-worktree-hooks.bats` |
| global-mise-tasks | The default is main | `unit/scm-worktree-integration.bats` and `unit/scm-worktree-ls.bats` |
| global-mise-tasks | The integration branch comes from a project setting | `unit/scm-worktree-integration.bats` |
| global-mise-tasks | The flag still wins | `unit/scm-worktree-integration.bats` |
| global-mise-tasks | A global setting is the default of every repository | `unit/scm-worktree-integration.bats` |
| global-mise-tasks | A local integration branch | `unit/scm-worktree-integration.bats` |
| global-mise-tasks | Merge proof against the integration branch | `unit/scm-worktree-integration.bats` |
| global-mise-tasks | A local merge is cleaned without a push | `unit/scm-worktree-integration.bats` |
| global-mise-tasks | The pull request proof names the integration branch | `unit/scm-worktree-integration.bats` |
| global-mise-tasks | A missing integration ref is refused | `unit/scm-worktree-integration.bats` |
| global-mise-tasks | A bad branch name is refused | `unit/scm-worktree-integration.bats` |
| global-mise-tasks | No flag, no herdr call | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | Open only | `unit/scm-worktree-close.bats` and `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | Herdr missing | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | Herdr fails after the worktree exists | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | No primary workspace | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | Unknown workspace | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | Another workspace than the primary | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | The environment variable is ignored | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | Default placement is linked | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | Placement main | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | Tab means main | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | The project setting and the flag | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | The environment reaches the agent | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | Patterns with a task and a role | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | A missing flag is refused | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | The flags win | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | An invalid result is refused | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | A taken name is refused first | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | Without a pattern the name is derived as before | `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | The record | `unit/scm-worktree-close.bats` and `unit/scm-worktree-herdr.bats` |
| global-mise-tasks | A moved worker is still found | `unit/scm-worktree-close.bats` |
| global-mise-tasks | The name is gone | `unit/scm-worktree-close.bats` |
| global-mise-tasks | A worktree from before the change | `unit/scm-worktree-close.bats` |
| global-mise-tasks | Linked placement | `unit/scm-worktree-close.bats` |
| global-mise-tasks | Main placement | `unit/scm-worktree-close.bats` |
| global-mise-tasks | A working agent is refused | `unit/scm-worktree-close.bats` |
| global-mise-tasks | A linked workspace nobody recorded | `unit/scm-worktree-close.bats` |
| global-mise-tasks | The task's own tab is not closed | `unit/scm-worktree-close.bats` |
| global-mise-tasks | Keep the herdr places | `unit/scm-worktree-close.bats` |
| global-mise-tasks | Never the group | `unit/scm-worktree-close.bats` |
| global-mise-tasks | A forced removal | `unit/scm-worktree-hooks.bats` |
| global-mise-tasks | A normal removal | `unit/scm-worktree-hooks.bats` |
| global-mise-tasks | done --force | `unit/scm-worktree-hooks.bats` |
| global-mise-tasks | The project setting keeps the branch | `unit/scm-worktree-keep.bats` |
| global-mise-tasks | The flag wins | `unit/scm-worktree-keep.bats` |
| global-mise-tasks | An unmerged branch is still deleted | `unit/scm-worktree-keep.bats` |
| global-mise-tasks | A taken name refuses the removal | `unit/scm-worktree-keep.bats` |
| global-mise-tasks | A directory conflict refuses the removal | `unit/scm-worktree-keep.bats` |
| global-mise-tasks | A second agent is refused | `unit/scm-worktree-dispatch.bats` |
| global-mise-tasks | A subdirectory counts | `unit/scm-worktree-dispatch.bats` |
| global-mise-tasks | A shared prefix does not count | `unit/scm-worktree-dispatch.bats` |
| global-mise-tasks | The main checkout is exempt | `unit/scm-worktree-dispatch.bats` |
| global-mise-tasks | A missing name falls back to the pane | `unit/scm-worktree-dispatch.bats` |

<!-- vim: set ts=2 sts=2 sw=2 et endofline fixendofline spell spl=en : -->
