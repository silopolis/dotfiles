# global-mise-tasks Specification

## Purpose

The global mise tasks this repository deploys for any git repository: creating, removing, cleaning and listing worktrees (`scm:worktree:*`), the herdr workspace, tab and agent of a worker that go with a worktree, and dispatching an agent into another repository's herdr workspace (`agent:dispatch`), with their safety rules, project hooks and settings.

In the scenarios below, the scratch repository is made by `tests/helpers/scm.sh`: a clone of a bare `origin` with the branches `main` and `dev`, under the test's own temporary directory, with `WORKTREES_ROOT` inside it, the tasks copied from `home/dot_config/mise/` into a scratch `MISE_CONFIG_DIR`, `mise` confined to a scratch home, and `HERDR_ENV` unset unless a scenario uses the fake herdr.
'The fake herdr' is `tests/helpers/fake-herdr`, a test double first on `PATH` that keeps its state under the test's directory, logs every call, and holds a primary workspace open on the main checkout unless the scenario says otherwise; 'the fake gh' is `tests/helpers/fake-gh`.
'A project setting' is a `[vars]` entry of a trusted `mise.toml` committed in the scratch repository, and 'a global setting' is one of the scratch `MISE_CONFIG_DIR/config.toml`.

## Requirements

### Requirement: Global tasks are deployed and listed

The repository SHALL deploy the helper `~/.config/mise/lib/scm.sh` and the global file tasks `scm:worktree:new`, `scm:worktree:rm`, `scm:worktree:done`, `scm:worktree:ls` (aliases `scm:wt:new`, `scm:wt:rm`, `scm:wt:done`, `scm:wt:ls`) and `agent:dispatch`, the tasks executable.

#### Scenario: Tasks are listed

- **WHEN** `mise tasks ls --global` runs from a directory with no project config
- **THEN** it lists `agent:dispatch`, `scm:worktree:done`, `scm:worktree:ls`, `scm:worktree:new` and `scm:worktree:rm`

#### Scenario: Aliases resolve

- **WHEN** `mise run scm:wt:ls --no-pr` runs in the scratch repository
- **THEN** it exits 0 and prints the same table as `mise run scm:worktree:ls --no-pr`

#### Scenario: Targets match the source

- **WHEN** `chezmoi diff --exclude=externals,scripts ~/.config/mise/lib ~/.config/mise/tasks` runs
- **THEN** it prints nothing, and `stat -c '%a' ~/.config/mise/tasks/scm/worktree/*` shows an executable mode for each task

### Requirement: Tasks are generic and clean

The helper and tasks SHALL pass `shellcheck -x` and SHALL hold no home path, user name, host name or credential, since they ship in a public repository.

#### Scenario: shellcheck is clean

- **WHEN** `shellcheck -x` runs on `dot_config/mise/lib/scm.sh` and every file under `dot_config/mise/tasks/`
- **THEN** it exits 0

#### Scenario: Nothing machine-specific

- **WHEN** `rg -n -e "$HOME" -e "$USER" dot_config/mise/lib dot_config/mise/tasks` runs
- **THEN** it prints nothing

### Requirement: Creating a worktree

`scm:worktree:new <type>/<stem>` SHALL create the branch from `--base` (default the integration ref, which is `origin/main` unless a project setting says otherwise) in a worktree at `<root>/<prefix>-<stem>`, where `<root>` is `WORKTREES_ROOT` (default: the worktrees root of the helper, `scm_worktrees_root`) and `<prefix>` comes from `--prefix`, then `WORKTREES_PREFIX`, then the mise var `scm_worktrees_prefix` (with `{repo}` and `{dir}` expanded), then the origin repository name.
It SHALL fetch `origin` only when the base starts with `origin/`.
It SHALL refuse, creating nothing, when the branch exists locally or on origin, when the path exists, when the base does not exist, or when the repository defines its own `worktree:new` or `worktree:rm` task and `--generic` is not given.
It SHALL trust the new worktree with `mise trust` only when the source checkout is trusted, and SHALL record the commit the branch starts from.

#### Scenario: Happy path

- **WHEN** `mise run scm:worktree:new feat/demo --prefix demo` runs
- **THEN** it exits 0, prints `$WORKTREES_ROOT/demo-demo`, `git worktree list` shows that path on branch `feat/demo`, and `cat "$(git -C "$WORKTREES_ROOT/demo-demo" rev-parse --absolute-git-dir)/scm-base"` prints the commit of `origin/main`

#### Scenario: Duplicate branch is refused

- **WHEN** the same command runs a second time
- **THEN** it exits 1 with an error naming the existing branch, and `git worktree list | wc -l` is unchanged

#### Scenario: Repository with its own worktree task

- **WHEN** the scratch repository has a trusted `mise.toml` defining a task `worktree:new` and `mise run scm:worktree:new feat/other` runs
- **THEN** it exits 1 and tells to use that task or pass `--generic`

#### Scenario: A base that does not exist

- **WHEN** `mise run scm:worktree:new feat/x --base origin/nope` runs
- **THEN** it exits 1 with an error naming the base, and `git branch --list feat/x` prints nothing

### Requirement: Source checkout integrity

`scm:worktree:new`, `scm:worktree:rm` and `scm:worktree:done` SHALL check that the source checkout has no `core.worktree` setting, before and after their git steps, and when it has one SHALL report an incident and exit with status 3 without unsetting it.

#### Scenario: core.worktree is reported, not fixed

- **WHEN** `git config core.worktree /tmp` is set in the scratch repository's main checkout and `mise run scm:worktree:new feat/x` runs there
- **THEN** it exits 3 with a message starting with `INCIDENT: core.worktree`, creates no branch, and `git config --file .git/config --get core.worktree` still prints `/tmp`

### Requirement: Merge test

A branch SHALL count as merged when its tip is an ancestor of the integration ref, or when `gh` reports a merged pull request from that branch into the integration branch whose head commit equals the local tip.
`scm:worktree:rm` SHALL also accept a tip that is an ancestor of the main checkout's `HEAD`.
When `gh` is missing or fails, only the git tests SHALL apply.
The proof SHALL name the ref that matched (`in origin/dev`, `in dev`, `in HEAD`) or the pull request number.

#### Scenario: Squash-merged branch

- **WHEN** a worktree branch with one commit is squash-merged into `main` and pushed, a fake `gh` first on `PATH` answers `pr list` with `[{"number":7,"headRefOid":"<branch tip>"}]`, and `mise run scm:worktree:done <stem>` runs
- **THEN** it exits 0 and the worktree and its local branch are gone

#### Scenario: Commits after the merge keep the branch

- **WHEN** the same setup has one more local commit on the branch, so the fake answer's `headRefOid` is no longer the tip, and `mise run scm:worktree:done <stem>` runs
- **THEN** it exits 1 and the worktree is still listed by `git worktree list`

#### Scenario: No gh

- **WHEN** the squash-merged setup runs with a fake `gh` that exits 1
- **THEN** `mise run scm:worktree:done <stem>` exits 1 and its message says the pull request lookup was not available

#### Scenario: The proof names the ref

- **WHEN** a worktree branch with one commit is merged into `main` (fast-forward), pushed, and `mise run scm:worktree:done <stem>` runs
- **THEN** its standard error contains `merged (in origin/main)`

### Requirement: Removing a worktree

`scm:worktree:rm <target>` SHALL refuse a worktree with uncommitted or untracked files, or an unmerged branch, unless `--force` is given.
It SHALL then, in this order: run the project hook `scm:worktree:hook:pre-remove` when defined and refuse the removal when it fails, close the worker's herdr places (as "A worker is closed by id" states), run the project hook `scm:worktree:hook:post-remove` when defined, untrust the worktree, remove it, remove its local branch or keep a merged one under a rename (as "A merged branch can be kept under a rename" states), and prune; it SHALL never touch the remote branch.
`--keep-tab` SHALL keep every herdr place, the tab and the linked workspace.

#### Scenario: Dirty worktree is refused

- **WHEN** a file is added in a worktree and `mise run scm:worktree:rm <stem>` runs
- **THEN** it exits 1 and the worktree still exists

#### Scenario: Remote branch is kept

- **WHEN** a worktree branch is pushed, merged into `main`, and `mise run scm:worktree:rm <stem>` runs
- **THEN** it exits 0, the local branch is gone, and `git ls-remote --heads origin <branch>` still prints it

#### Scenario: A refusing pre-remove hook stops the removal

- **WHEN** the scratch repository has a trusted `mise.toml` with a task `scm:worktree:hook:pre-remove` that exits 1 after printing a line, a clean merged worktree exists with a worker made by the fake herdr, and `mise run scm:worktree:rm <stem>` runs
- **THEN** it exits 1 showing that line, the worktree and its branch still exist, and the fake herdr's log shows no `workspace close` and no `tab close`

#### Scenario: Order of the steps

- **WHEN** the hooks `pre-remove` and `post-remove` of the scratch repository each append their name to a file that the fake herdr also appends its `workspace close` calls to, and `mise run scm:worktree:rm <stem>` removes a merged worker's worktree
- **THEN** the file lists `pre-remove`, then `workspace close`, then `post-remove`

### Requirement: Cleaning merged worktrees

`scm:worktree:done` SHALL remove only worktrees whose branch is merged (against the integration ref) and has commits of its own since its recorded start commit (else since the creation entry of its reflog).
`--all-merged` SHALL skip, with the reason printed, every worktree whose branch has no commits of its own, whose start is unknown, that is dirty, or that is not merged.
`done <target>` on a branch with no commits of its own SHALL refuse and point to `scm:worktree:rm`.
It SHALL fetch `origin` unless the integration ref is local, and SHALL name the integration ref in every message, refusing when that ref does not exist.
It SHALL pass `--force`, `--keep-tab` and `--keep-merged-as` to `scm:worktree:rm`, and SHALL refuse `--all-merged` together with `--force`.

#### Scenario: Fresh worktree survives --all-merged

- **WHEN** `mise run scm:worktree:new feat/fresh` runs, then `mise run scm:worktree:done --all-merged`
- **THEN** the second command exits 0, prints a skip line for the fresh worktree saying it has no commits of its own, and the worktree is still listed by `git worktree list`

#### Scenario: Merged worktree is cleaned by --all-merged

- **WHEN** a worktree branch with one commit is merged into `main` (fast-forward), pushed, and `mise run scm:worktree:done --all-merged` runs
- **THEN** it exits 0, reports one cleaned, and the worktree is gone

#### Scenario: Explicit target without own commits

- **WHEN** `mise run scm:worktree:done fresh` runs on the fresh worktree
- **THEN** it exits 1 and its message names `scm:worktree:rm`

#### Scenario: Forcing all merged is refused

- **WHEN** a merged worktree exists and `mise run scm:worktree:done --all-merged --force` runs
- **THEN** it exits 1 with a message naming both options, and the worktree is still listed by `git worktree list`

### Requirement: Listing worktrees

`scm:worktree:ls` SHALL print one row per worktree of the current repository (with `--all`, of every repository with a worktree under the worktrees root) with branch, ahead and behind counts against the integration ref of that repository, dirty state, pull request, herdr tab and agent, the workspace open on the worktree and the ref the counts were taken against, and SHALL print JSON with `--json`.
The columns that existed before (`REPO NAME BRANCH AHEAD BEHIND DIRTY PR TAB AGENT`) SHALL keep their order, and `WORKSPACE` and `AGAINST` SHALL come after them (JSON keys `workspace` and `against`).
The tab and the agent SHALL come from a live herdr lookup of the worker, with the stored tab as a fallback.

#### Scenario: JSON listing

- **WHEN** one worktree exists and `mise run scm:worktree:ls --no-pr --json` runs
- **THEN** `jq length` on its output prints 2 (the main checkout and the worktree)

#### Scenario: Columns keep their order

- **WHEN** `mise run scm:worktree:ls --no-pr` runs with one worktree
- **THEN** the first line is `REPO NAME BRANCH AHEAD BEHIND DIRTY PR TAB AGENT WORKSPACE AGAINST` with its columns separated by blanks

#### Scenario: Counts follow the integration ref

- **WHEN** the project setting `scm_integration_branch = "dev"` is committed, a worktree branch is made from `origin/dev` with one commit, and `mise run scm:worktree:ls --no-pr --json` runs
- **THEN** that worktree's row has `ahead` 1, `behind` 0 and `against` `origin/dev`

#### Scenario: A worker is listed

- **WHEN** `mise run scm:worktree:new feat/w --agent-kind opencode --agent-name demo-w` ran with the fake herdr and `mise run scm:worktree:ls --no-pr --json` runs
- **THEN** that worktree's row has a `workspace` equal to the linked workspace the fake herdr opened and an `agent` that starts with `demo-w`

### Requirement: Dispatching an agent

`agent:dispatch` SHALL refuse an agent name that does not match `[a-z][a-z0-9_-]{0,31}`, a brief path that is not absolute or does not exist, a missing target directory, and an existing agent name; when the agent cannot start, it SHALL close the tab it created.

#### Scenario: Relative brief is refused

- **WHEN** `mise run agent:dispatch --workspace x --cwd /tmp --name test-agent --brief brief.md` runs
- **THEN** it exits 1 with an error saying the brief must be an absolute path, and no herdr tab is created

### Requirement: Project hooks

The tasks SHALL run the project tasks `scm:worktree:hook:post-create`, `scm:worktree:hook:pre-remove`, `scm:worktree:hook:post-remove` and `scm:worktree:hook:incident` when the project defines them, and SHALL do nothing otherwise.
Each hook SHALL receive exactly these variables:

- `post-create` (inside the new worktree): `WT_PATH`, `WT_BRANCH`, `WT_NAME`, `WT_STEM`, `WT_REPO`, `WT_ENV_FILE` and `WT_SOURCE` (the main checkout);
- `pre-remove` and `post-remove` (inside the worktree): `WT_PATH`, `WT_BRANCH`, `WT_NAME`, `WT_STEM`, `WT_REPO`, `WT_REASON` (`rm` or `done`), `WT_TAB`, `WT_WORKSPACE` and `WT_AGENT`, and `WT_FORCE` only when the removal is forced;
- `incident` (in the main checkout): `WT_INCIDENT`, `WT_INCIDENT_VALUE` and `WT_SOURCE`.

A failing `pre-remove` SHALL refuse the removal; a failing `post-create` SHALL stop `new` and leave the worktree in place; a failing `post-remove` SHALL only warn.

#### Scenario: post-create hook runs

- **WHEN** the scratch repository has a trusted `mise.toml`, committed and pushed to `main`, with a task `scm:worktree:hook:post-create` that writes `$WT_STEM` to a file in the test's directory, and `mise run scm:worktree:new feat/hooked` runs
- **THEN** that file contains `hooked`

#### Scenario: post-create knows the main checkout

- **WHEN** the same hook also writes `$WT_SOURCE` to a file
- **THEN** that file contains the path of the main checkout, not of the new worktree

#### Scenario: The removal hooks receive their variables

- **WHEN** a trusted hook `scm:worktree:hook:post-remove` writes the sorted names of the variables that start with `WT_` to a file and `mise run scm:worktree:rm <stem>` removes a merged worker's worktree
- **THEN** the file lists `WT_AGENT`, `WT_BRANCH`, `WT_NAME`, `WT_PATH`, `WT_REASON`, `WT_REPO`, `WT_STEM`, `WT_TAB` and `WT_WORKSPACE`, and neither `WT_FORCE` nor `WT_ENV_FILE`

#### Scenario: No hook defined

- **WHEN** the scratch repository defines none of the hooks and `mise run scm:worktree:rm <stem>` removes a merged worktree
- **THEN** it exits 0 and prints no hook message

### Requirement: The integration ref comes from project settings

The mise vars `scm_integration_branch` and `scm_integration_local`, read with `scm_var` (so a project value wins over a global one), SHALL give the integration ref that `new`, `scm_merged`, `done`, `rm` and `ls` use: `origin/<branch>`, or `<branch>` when `scm_integration_local` is `true` or `1`; the branch defaults to `main`.
`new --base` SHALL still win.
A branch name that `git check-ref-format --branch` refuses SHALL be refused, naming the variable, before anything is created or removed.

#### Scenario: The default is main

- **WHEN** no setting exists and `mise run scm:worktree:ls --no-pr --json` runs
- **THEN** every row has `against` equal to `origin/main`

#### Scenario: The integration branch comes from a project setting

- **WHEN** the project setting `scm_integration_branch = "dev"` is committed, `origin/dev` is one commit ahead of `origin/main`, and `mise run scm:worktree:new feat/b` runs
- **THEN** it exits 0 and the `scm-base` file of the worktree holds the commit of `origin/dev`, not of `origin/main`

#### Scenario: The flag still wins

- **WHEN** the same setting is committed and `mise run scm:worktree:new feat/c --base origin/main` runs
- **THEN** the `scm-base` file holds the commit of `origin/main`

#### Scenario: A global setting is the default of every repository

- **WHEN** the global setting `scm_integration_branch = "dev"` is set and a repository without its own setting runs `mise run scm:worktree:new feat/g`
- **THEN** the base is `origin/dev`, and with a project setting `scm_integration_branch = "main"` the base is `origin/main`

#### Scenario: A local integration branch

- **WHEN** the project settings `scm_integration_branch = "dev"` and `scm_integration_local = "true"` are committed, the local `dev` is one commit ahead of `origin/dev`, and `mise run scm:worktree:new feat/l` runs
- **THEN** the `scm-base` file holds the commit of the local `dev`

#### Scenario: Merge proof against the integration branch

- **WHEN** the project setting `scm_integration_branch = "dev"` is committed, a worktree branch with one commit is merged into `origin/dev` only, and `mise run scm:worktree:done <stem>` runs
- **THEN** it exits 0 and its standard error contains `merged (in origin/dev)`; without the setting the same command exits 1 and its message names `origin/main`

#### Scenario: A local merge is cleaned without a push

- **WHEN** both local settings are committed, a worktree branch is merged with `--no-ff` into the local `dev` and nothing is pushed, and `mise run scm:worktree:done <stem>` runs
- **THEN** it exits 0 and its standard error contains `merged (in dev)`

#### Scenario: The pull request proof names the integration branch

- **WHEN** the project setting `scm_integration_branch = "dev"` is committed, a branch is not in `origin/dev`, and `mise run scm:worktree:done <stem>` runs with the fake gh
- **THEN** the fake gh's log shows `--base dev` and not `--base main`

#### Scenario: A missing integration ref is refused

- **WHEN** the project setting `scm_integration_branch = "nope"` is committed and `mise run scm:worktree:done <stem>` runs
- **THEN** it exits 1 with a message naming `origin/nope`, and the worktree is still listed by `git worktree list`

#### Scenario: A bad branch name is refused

- **WHEN** the project setting `scm_integration_branch = "bad..name"` is committed and `mise run scm:worktree:new feat/x` runs
- **THEN** it exits 1 with a message naming `scm_integration_branch`, and `git branch --list feat/x` prints nothing

### Requirement: A linked workspace opens only on request

`scm:worktree:new` SHALL call herdr only when `--open`, `--agent-kind` or `--tab` is given.
It SHALL then open the worktree as a linked workspace of the primary workspace with `herdr worktree open --workspace <primary> --path <worktree> --label <label> --no-focus`, SHALL never pass `--trust-repository`, SHALL read the new workspace's id back from `herdr worktree list`, and SHALL refuse, creating nothing, when herdr is not available.
When herdr fails after the worktree exists, it SHALL exit 1, leave what exists in place and name it.

#### Scenario: No flag, no herdr call

- **WHEN** `mise run scm:worktree:new feat/p` runs with the fake herdr first on `PATH`
- **THEN** it exits 0 and the fake herdr's log is empty

#### Scenario: Open only

- **WHEN** `mise run scm:worktree:new feat/o --open --json` runs with the fake herdr
- **THEN** the fake herdr's log shows one `worktree open` with the primary workspace, the worktree path and `--no-focus` and without `--trust-repository`, no `tab create`, and `jq -r .workspace` on the output prints the id of the linked workspace

#### Scenario: Herdr missing

- **WHEN** `mise run scm:worktree:new feat/n --open` runs with no `herdr` on `PATH`
- **THEN** it exits 1 with a message naming herdr, and `git branch --list feat/n` prints nothing

#### Scenario: Herdr fails after the worktree exists

- **WHEN** the fake herdr fails `worktree open` and `mise run scm:worktree:new feat/f --open` runs
- **THEN** it exits 1, its message names the worktree path, and `git worktree list` still shows it

### Requirement: The primary workspace is resolved first

`scm:worktree:new` SHALL resolve the primary workspace of the repository (the source workspace of `herdr worktree list --cwd <main checkout>`) before it creates anything, SHALL refuse when there is none, saying that a workspace whose pane sits in the main checkout is needed, and SHALL never let herdr make a source workspace of its own.
`--workspace <label|id>` SHALL be a check: it must resolve to the primary workspace, else `new` refuses and names both values.
`HERDR_WORKSPACE_ID` SHALL NOT be read.

#### Scenario: No primary workspace

- **WHEN** the fake herdr reports no source workspace and `mise run scm:worktree:new feat/a --open` runs
- **THEN** it exits 1 naming the missing workspace, no branch and no directory exist for `feat/a`, and the fake herdr's log shows no `worktree open`

#### Scenario: Unknown workspace

- **WHEN** `mise run scm:worktree:new feat/b --tab --workspace nope` runs with the fake herdr, which knows no workspace `nope`
- **THEN** it exits 1, its message contains `herdr workspace 'nope' not found`, and `git worktree list` and `git branch --list feat/b` show nothing new

#### Scenario: Another workspace than the primary

- **WHEN** the fake herdr also holds a workspace labelled `other` and `mise run scm:worktree:new feat/c --open --workspace other` runs
- **THEN** it exits 1 with a message naming `other` and the primary workspace, and nothing is created

#### Scenario: The environment variable is ignored

- **WHEN** `HERDR_WORKSPACE_ID` names the workspace `other` and `mise run scm:worktree:new feat/d --open --json` runs with the fake herdr
- **THEN** the fake herdr's log shows `worktree open` with the primary workspace

### Requirement: The agent runs in the linked or the main workspace

`scm:worktree:new` SHALL start the agent in a worker tab made with `herdr tab create --cwd <worktree> --label <label> --env ... --no-focus`, with the `--env` pairs and the lines of the hook's environment file, in the linked workspace (`--agent-in linked`) or in the primary workspace (`--agent-in main`).
The placement SHALL come from `--agent-in`, else `--tab` (which means `main`), else the mise var `scm_agent_in`, else `linked`; `--tab` with `--agent-in linked` SHALL be refused before anything is created.
`--agent-kind` SHALL imply `--open`, and `--tab` without `--agent-kind` SHALL make the worker tab and start no agent.
The agent SHALL never start in the root pane of the linked workspace, which stays a plain shell on the worktree.
The JSON output SHALL keep `path`, `branch`, `name`, `tab`, `pane` and `agent` (the worker tab's and the agent's), and add `workspace` and `placement`.

#### Scenario: Default placement is linked

- **WHEN** `mise run scm:worktree:new feat/a --agent-kind opencode --agent-name demo-a --json` runs with the fake herdr
- **THEN** the fake herdr's log shows `tab create` in the linked workspace and one `agent start` on the pane of that new tab, `jq -r .placement` prints `linked`, and the root pane of the linked workspace holds no agent

#### Scenario: Placement main

- **WHEN** `mise run scm:worktree:new feat/b --agent-kind opencode --agent-in main --json` runs with the fake herdr
- **THEN** the fake herdr's log shows `tab create` in the primary workspace with the worktree as `--cwd`, `jq -r .placement` prints `main`, and `jq -r .workspace` prints the linked workspace

#### Scenario: Tab means main

- **WHEN** `mise run scm:worktree:new feat/c --tab --json` runs with the fake herdr, then `mise run scm:worktree:new feat/d --tab --agent-in linked` runs
- **THEN** the first exits 0 with a worker tab in the primary workspace and a linked workspace, and the second exits 1 naming both options and creating nothing

#### Scenario: The project setting and the flag

- **WHEN** the project setting `scm_agent_in = "main"` is committed and `mise run scm:worktree:new feat/e --agent-kind opencode --json` runs, then the same with `--agent-in linked`
- **THEN** the first prints `main` and the second `linked` in `jq -r .placement`

#### Scenario: The environment reaches the agent

- **WHEN** `mise run scm:worktree:new feat/f --agent-kind opencode --env A=1` runs with a `post-create` hook that writes `B=2` to its environment file and the fake herdr
- **THEN** the `tab create` call of the fake herdr's log carries `--env A=1` and `--env B=2`, and the `worktree open` call carries no `--env`

### Requirement: Labels and agent names come from patterns

`scm:worktree:new` SHALL take the label of the linked workspace and of the worker tab, and the agent's name, from `--label` and `--agent-name` when given, else from the mise vars `scm_label_pattern` and `scm_agent_pattern`, both defaulting to `{name}`.
The label pattern SHALL be evaluated only when a linked workspace is opened and `--label` is not given, and the agent pattern only when an agent starts and `--agent-name` is not given; a call that uses no herdr flag evaluates neither.
The placeholders SHALL be `{repo}`, `{name}` (the worktree name), `{stem}`, `{task}` (from `--task`) and `{role}` (from `--role`); an evaluated pattern that uses `{task}` or `{role}` while the flag is missing SHALL be refused before anything is created.
An agent name made from a pattern SHALL be lowercased and then match `[a-z][a-z0-9_-]{0,31}`, else be refused naming the pattern and the result; with no pattern set, the name SHALL be derived from the worktree name as before.
A name that a live agent already holds SHALL be refused before anything is created.

#### Scenario: Patterns with a task and a role

- **WHEN** the project settings `scm_label_pattern = "T-{task}-{role}"` and `scm_agent_pattern = "{repo}-t{task}-{role}"` are committed and `mise run scm:worktree:new feat/p --agent-kind opencode --task 036 --role lead` runs with the fake herdr
- **THEN** the fake herdr's log shows the label `T-036-lead` on `worktree open` and on `tab create`, and an agent named `<repo>-t036-lead` in lower case

#### Scenario: A missing flag is refused

- **WHEN** the same settings are committed and `mise run scm:worktree:new feat/q --agent-kind opencode --task 036` runs
- **THEN** it exits 1 naming `--role`, and `git branch --list feat/q` prints nothing

#### Scenario: The flags win

- **WHEN** the same settings are committed and `mise run scm:worktree:new feat/r --agent-kind opencode --label mine --agent-name my-agent` runs
- **THEN** the label is `mine` and the agent is `my-agent`

#### Scenario: An invalid result is refused

- **WHEN** the project setting `scm_agent_pattern = "{name}-{role}-with-a-very-long-tail"` is committed and `mise run scm:worktree:new feat/s --agent-kind opencode --role lead` runs
- **THEN** it exits 1 naming the pattern and the name it made, and nothing is created

#### Scenario: A taken name is refused first

- **WHEN** the fake herdr already holds an agent `demo-t` and `mise run scm:worktree:new feat/t --agent-kind opencode --agent-name demo-t` runs
- **THEN** it exits 1, and `git worktree list` and `git branch --list feat/t` show nothing new

#### Scenario: Without a pattern the name is derived as before

- **WHEN** `mise run scm:worktree:new feat/Mixed.Case --agent-kind opencode --prefix demo` runs with the fake herdr
- **THEN** the agent's name is `demo-mixed-case`

### Requirement: A worker is recorded and found again

When it makes a linked workspace, `scm:worktree:new` SHALL write `<gitdir>/herdr-worker` with the lines `agent=`, `placement=`, `label=`, `workspace=` (the linked workspace), `primary=` and `tab=` (the worker tab), and, when it made a worker tab, `<gitdir>/herdr-tab` with that tab's id.
`scm:worktree:rm` and `scm:worktree:ls` SHALL find the worker again in herdr and SHALL use the stored ids only as hints:

- the linked workspace is the `open_workspace_id` of the worktree's path in `herdr worktree list`, and it counts as opened by the tasks when the record exists;
- under `main`, the worker tab is the tab of the recorded agent name; when the name does not resolve, the candidates are the tabs of the primary workspace whose panes all have their working directory in the worktree, of which exactly one is used and several are listed and left;
- a worktree with only `herdr-tab` uses that tab when it still exists.

#### Scenario: The record

- **WHEN** `mise run scm:worktree:new feat/r --agent-kind opencode --agent-name demo-r --agent-in main` runs with the fake herdr
- **THEN** the `herdr-worker` file of the worktree's git directory holds one line each for `agent=demo-r`, `placement=main`, `label=`, `workspace=`, `primary=` and `tab=`, and the `herdr-tab` file holds the worker tab's id

#### Scenario: A moved worker is still found

- **WHEN** a worker was made under `main`, the fake herdr moves the agent's pane to another tab, and `mise run scm:worktree:rm <stem>` runs on the merged worktree
- **THEN** the fake herdr's log shows `tab close` for the tab that holds the agent now, not for the tab stored in `herdr-tab`

#### Scenario: The name is gone

- **WHEN** the same setup has the fake herdr forget the agent's name and `mise run scm:worktree:rm <stem>` runs
- **THEN** the one tab of the primary workspace whose panes are all in the worktree is closed; with a second such tab, no tab is closed and both are named in the message

#### Scenario: A worktree from before the change

- **WHEN** a worktree has only a `herdr-tab` file naming a tab that the fake herdr holds, and `mise run scm:worktree:rm <stem>` runs on it merged
- **THEN** that tab is closed, no workspace is closed, and the worktree is gone

### Requirement: A worker is closed by id

`scm:worktree:rm` SHALL, before anything is removed, print what each herdr place of the worker holds (tabs, panes, agent names and states) and SHALL refuse while an agent there is `working` or `blocked`, unless `--force` is given.
It SHALL close the worker tab (under `main`) with `herdr tab close <id>` and then the linked workspace with `herdr workspace close <id>`, after `pre-remove` and before `post-remove` and git.
It SHALL NOT call `herdr workspace close` with `--group`, SHALL NOT call `herdr worktree remove`, SHALL NOT close the primary workspace, a workspace that is not open on the worktree's path, a linked workspace that has no record (it warns and names it), or the tab or workspace of the pane that runs the task (it warns).
A closing that fails SHALL be a warning and the removal SHALL go on.

#### Scenario: Linked placement

- **WHEN** a worker was made with `--agent-kind opencode` (placement `linked`) and `mise run scm:worktree:rm <stem>` runs on the merged worktree
- **THEN** the fake herdr's log shows one `workspace close` of the linked workspace, with no `--group`, no `worktree remove` and no `tab close`, the primary workspace is still open in the fake's state, and the worktree is gone

#### Scenario: Main placement

- **WHEN** a worker was made with `--agent-in main` and `mise run scm:worktree:rm <stem>` runs on the merged worktree
- **THEN** the log shows `tab close` of the worker tab, then `workspace close` of the linked workspace, and the primary workspace and its other tabs are still open

#### Scenario: A working agent is refused

- **WHEN** the fake herdr reports the worker's agent as `working` and `mise run scm:worktree:rm <stem>` runs, then the same with `--force`
- **THEN** the first exits 1 naming the agent and its state, with nothing closed and the worktree still listed, and the second closes the worker and removes the worktree

#### Scenario: A linked workspace nobody recorded

- **WHEN** a worktree was made without herdr, the fake herdr holds a linked workspace open on its path, and `mise run scm:worktree:rm <stem>` runs on the merged worktree
- **THEN** it exits 0, warns naming that workspace, the log shows no `workspace close`, and the worktree is gone

#### Scenario: The task's own tab is not closed

- **WHEN** `HERDR_TAB_ID` names the worker tab of a `main` worker and `mise run scm:worktree:rm <stem>` runs
- **THEN** that tab is not closed, a warning says to close it by hand, and the linked workspace is closed

#### Scenario: Keep the herdr places

- **WHEN** `mise run scm:worktree:rm <stem> --keep-tab` runs on a merged worker
- **THEN** the log shows no `tab close` and no `workspace close`, and the worktree is gone

#### Scenario: Never the group

- **WHEN** `mise run scm:worktree:rm <stem>` closes the worker of any scenario of this requirement
- **THEN** the fake herdr's log of that scenario holds no call with `--group`, no `worktree remove` and no `workspace close` of the primary workspace's id, and the fake itself exits 1 on each of those calls so that a task that makes one fails its test

### Requirement: A forced removal tells the removal hooks

`scm:worktree:rm` SHALL export `WT_FORCE=1` to the hooks `pre-remove` and `post-remove` when it ran with `--force`, and SHALL leave `WT_FORCE` unset otherwise; `scm:worktree:done --force` SHALL reach the same result through `rm`.
The hook `incident` SHALL NOT receive `WT_FORCE`.

#### Scenario: A forced removal

- **WHEN** hooks `pre-remove` and `post-remove` write `${WT_FORCE:-unset}` to two files and `mise run scm:worktree:rm <stem> --force` runs on a dirty worktree
- **THEN** both files contain `1`

#### Scenario: A normal removal

- **WHEN** the same hooks run for `mise run scm:worktree:rm <stem>` on a clean merged worktree
- **THEN** both files contain `unset`

#### Scenario: done --force

- **WHEN** the same hooks run for `mise run scm:worktree:done <stem> --force` on a dirty worktree
- **THEN** both files contain `1` and the hook of `post-remove` also saw `WT_REASON=done`

### Requirement: A merged branch can be kept under a rename

`scm:worktree:rm` and `scm:worktree:done` SHALL keep a merged branch under the name that `--keep-merged-as <pattern>` gives, else the mise var `scm_keep_merged_as`, instead of deleting it; the placeholders are `{branch}` and `{stem}`, and an empty flag counts as none.
It SHALL apply only to a branch that the merge test accepts, so a forced removal of an unmerged branch still deletes it.
Before anything is removed, the new name SHALL be checked (a valid branch name, no existing branch of that name, no conflict between a branch and a directory of branch names), and a failing check SHALL refuse the removal naming the conflict.
The rename SHALL run after the worktree is removed; when it fails, the branch SHALL stay under its own name with a warning.
The remote branch SHALL never be touched.

#### Scenario: The project setting keeps the branch

- **WHEN** the project setting `scm_keep_merged_as = "merged/{branch}"` is committed, `feat/k` is pushed and merged, and `mise run scm:worktree:done k` runs
- **THEN** it exits 0, `git branch --list merged/feat/k` lists the branch, `git branch --list feat/k` prints nothing, and `git ls-remote --heads origin feat/k` still prints it

#### Scenario: The flag wins

- **WHEN** the same setting is committed and `mise run scm:worktree:rm k --keep-merged-as "kept-{stem}"` runs on a merged branch
- **THEN** the branch is kept as `kept-k` and `merged/feat/k` does not exist

#### Scenario: An unmerged branch is still deleted

- **WHEN** the same setting is committed and `mise run scm:worktree:rm u --force` runs on an unmerged branch `feat/u`
- **THEN** `git branch --list 'feat/u' 'merged/feat/u'` prints nothing

#### Scenario: A taken name refuses the removal

- **WHEN** the branch `merged/feat/k` exists and `mise run scm:worktree:rm k` runs with the same setting on a merged `feat/k`
- **THEN** it exits 1 naming `merged/feat/k`, and the worktree and `feat/k` still exist

#### Scenario: A directory conflict refuses the removal

- **WHEN** a branch named `merged` exists and the same setting is in force
- **THEN** `mise run scm:worktree:rm k` exits 1 naming the conflict with `merged`, and the worktree still exists

### Requirement: One writer per worktree

A helper of `scm.sh` SHALL list the live herdr agents whose working directory, or foreground working directory, is the path of a worktree or below it (a path that only shares a prefix does not count), and `agent:dispatch` SHALL use it to refuse, creating nothing and naming the agent, a target directory inside a linked worktree that already has one.
The main checkout SHALL be exempt, and there SHALL be no override.
An agent started outside herdr is not seen.

#### Scenario: A second agent is refused

- **WHEN** the fake herdr holds an agent named `first` whose working directory is a linked worktree and `mise run agent:dispatch --workspace <ws> --cwd <that worktree> --name second --brief <abs file>` runs
- **THEN** it exits 1 naming `first`, and the fake herdr's log shows no `tab create`

#### Scenario: A subdirectory counts

- **WHEN** the agent's working directory is a subdirectory of the worktree and the dispatch targets the worktree root
- **THEN** it exits 1 naming that agent

#### Scenario: A shared prefix does not count

- **WHEN** an agent works in a directory whose path starts with the worktree's path followed by other characters (`<worktree>-other`)
- **THEN** the dispatch is not refused

#### Scenario: The main checkout is exempt

- **WHEN** an agent works in the main checkout and `mise run agent:dispatch` targets the main checkout
- **THEN** the one-writer check does not refuse it

#### Scenario: A missing name falls back to the pane

- **WHEN** the agent in the worktree has no name
- **THEN** the refusal names its pane id

<!-- vim: set ts=2 sts=2 sw=2 et endofline fixendofline spell spl=en : -->
