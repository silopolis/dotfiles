# Brief: lead the design of the change unify-worktree-tasks

Written by the orchestrator agent of this repository, on 2026-11-25, for the agent that leads this change (suggested name `chezmoi-wt-lead`, plan mode first, model Opus 5.5).
The change does not exist yet: it is a line of `TODO.md` (section "Planned order of changes", the rest list), registered by the user on 2026-11-25 from three requests on the global `scm:worktree:*` tasks.
Your job is to check the requests against the tree, take the open decisions with the user, and produce the proposal, the design, the delta specs and the tasks.
This file is the operational complement to the change: once its artifacts exist, they are the contract.
Corrected on 2026-12-15 after the lead's first reading, which found seven points that did not hold against the tree (the request on forced removal, the forwarding of `done --force`, the observation date of `worktree open`, what `herdr worktree remove` does, the `--group` flag, what moves from `add-agent-launch-tasks`, the files touched and the test coverage).
It sits in your worktree's `.state/briefs/unify-worktree-tasks/brief.md` (git-ignored, deleted with the worktree); your first commit on the change copies it to `openspec/changes/unify-worktree-tasks/brief.md`, so it holds nothing private and you must keep it so.

## Where you work

- A worktree under the worktrees root (`scm_worktrees_root` in `lib/scm.sh`) on a branch started from `main`, opened as a linked worktree workspace grouped under the primary workspace of this repository; the orchestrator creates both and gives you the exact path in the first message; if you find yourself in the main checkout, stop and say so.
- Do not close, rename or type into a workspace, tab or pane you did not open, and never run `herdr workspace close`, `herdr worktree remove` or any other mutating herdr command: the orchestrator closes your workspace when you are finished and exported.
- You start in plan mode; the user switches you to build mode for the artifacts.
  You write no task code and no test: this session ends at reviewed artifacts.
  A separate build session applies them later.
- The read-only guard and opencode may ask for approval on commands or on external directories (the worktrees root, `~`); the user answers in your pane.
- This repository is public: no secret values, no private hosts or IP addresses, no employer or client details; name only darse, cem, bosco, greffe, opencode-readonly-guard and the Neovim configuration repository, call any other "a fleet repository"; no names of agents or workspaces of other projects.

## What the user decided on 2026-11-25 (do not reopen without a reason)

- One worker layout for the fleet, with just enough options to accommodate the variations of the repositories.
- A worker's worktree opens as a linked herdr worktree workspace grouped under the workspace of the repository's main checkout, and the worker agent's working directory is the worktree.
- Where the worker agent runs is chosen by an option: in a tab of the main checkout's workspace (working directory in the worktree; the linked workspace then keeps a plain shell on the worktree), or in the linked workspace itself (this repository's rule since 2026-11-23, in `AGENTS.md`, section Workflow).
  You propose the default, with its reasons.
- The cleanup closes the linked workspace by id and never with `--group`, which closes the primary workspace and every other worker (rule of 2026-11-23, verified on 2026-11-24).
- The change is shell only, so it does not wait for `add-repo-roadmap` (the language rule for Python in the global tasks): mainly `home/dot_config/mise/lib/scm.sh` and `home/dot_config/mise/tasks/scm/worktree/`, and also `agent:dispatch`, `mise.toml`, the tests and `AGENTS.md` (decisions 10, 12 and 13).
- Added on 2026-11-27: a new worktree must not make the user approve a download each time.
  Today every builder of this repository asks for the go to run `mise run test:deps` (three pinned bats libraries into the git-ignored `tests/.lib`); the user wants it pre-seeded when the worktree is created, through a step that a repository opts into (decision 14).
- It takes the "Grouping and cleanup (added 2026-11-23)" part of the change `add-agent-launch-tasks`; that change keeps the first-prompt delivery and the launch flow and builds on this one.

## The three requests (summaries; the originals are not in your worktree)

### Integration branch from a project setting (the Neovim configuration repository, 2026-11-17)

- That repository integrates on `dev` and releases on `main`, and reads the integration branch from the mise var `scm_integration_branch`.
- Asked: a helper `scm_integration_branch` in `lib/scm.sh` with the chain of `scm_prefix` (the project var through `scm_var`, then the global var of the same name, then `main`); then `new` (`--base` defaults to `origin/<integration branch>`, the flag still wins, the fetch condition stays `origin/*`), `scm_merged` (the ancestry proof against `origin/<integration branch>` plus the extra refs, the pull request proof with `--base <integration branch>`, the proof text names the ref that matched), `done` and `rm` (the existence check and every message name the integration branch), `ls` (ahead and behind against it, the header says which).
- Not asked: a release-aware cleanup.
  Points left to this repository: whether a global var may change the default for every repository; `scm_worktrees_root` reads `WORKTREES_ROOT` only while that repository also has its own override variable, so `ls --all` misses a root set only there (noted, no change asked); a spec scenario "The integration branch comes from a project setting".
- Its brief said this repository had no shell test harness: that is out of date, the bats suite exists (`tests/README.md`).

### Forced removal told to the hooks (the Neovim configuration repository, 2026-11-24)

- `rm` runs the project hook `scm:worktree:hook:post-remove` before it removes the worktree, with `WT_BRANCH`, `WT_NAME`, `WT_PATH`, `WT_REASON` (`rm` or `done`), `WT_REPO`, `WT_STEM` and `WT_TAB` (the request also listed `WT_ENV_FILE`, which `rm` does not pass, although the spec gives `post-remove` the variables of `post-create` "as well": a mismatch for this change to settle); the hook cannot know whether `--force` was given, and that repository's telemetry wants a field `forced`.
- Asked: export `WT_FORCE=1` to the project hooks that `rm` runs (at least `post-remove`) when `rm`, or `done` which calls it, ran with `--force`; leave it unset otherwise; nothing else changes.
  Points left to this repository: all hooks of `rm` or only `post-remove`; `done --force` already forwards `--force` to `rm`, so `rm` alone sets the variable; a spec scenario "A forced removal tells the project hook".

### The worker layout and a local integration branch (a fleet repository, 2026-11-25)

- Its layout: a linked worktree workspace grouped under the main checkout's workspace, which keeps a plain shell tab on the worktree; the worker in a tab of the main workspace labelled `T-NNN-<role>` (for example `T-036-lead`) with its working directory in the worktree; the agent named `<repo>-tNNN-<role>`, because agent names are server-wide; the orchestrator in the first pane of the main workspace; never more than one agent writing into a worktree at any time, so a second agent must not be started on a worktree that already has one.
- What it measured with `new`, `rm` and `done`: `new --tab --workspace <main> --label ... --agent-kind opencode --agent-name ...` made the worktree and a plain tab in the main workspace with the agent, but no linked workspace, so `herdr worktree list` showed the branch with no `open_workspace_id`; the tab id recorded in `<gitdir>/herdr-tab` was stale after a `herdr pane move` of the worker, so `rm` would close nothing or the wrong tab; `rm` and `done` leave the linked workspace, which `herdr worktree remove --workspace <linked id>` removes; `done` needs the branch in `origin/main` or a merged pull request, while that repository merges task branches locally into `dev` with `--no-ff` and pushes only on the user's word, so `done` never applies there; `rm` accepts a branch merged into the main checkout's `HEAD` but deletes the local branch, which that repository keeps under the name `merged/<branch>`.
- What worked: the first prompt with `--wait --until working` was taken at once.
- The orchestrator checked these claims in the code (the tab created with `herdr tab create`, the id stored once and closed by `rm`, `branch -D`, `origin/main` in `done`, `ls` and `scm_merged`), except the stale tab id after a pane move, which nobody reproduced here.

## What you decide (with the user, one question at a time, each with options, cost and your recommendation)

1. The integration ref: a branch name from `scm_integration_branch`, compared on the remote (`origin/<branch>`, the Neovim case) or locally (`<branch>`, the fleet repository's case that never pushes before a merge); one setting or two, and their names.
2. The agent placement option: its name, its values, its default, and how `--tab` of today maps onto it.
3. Tab labels and agent names: derived by the task from a task id and a role (`T-NNN-<role>`, `<repo>-tNNN-<role>`), passed by the caller as today, or both; how this repository's own names (`<repo>-<role>` for a change) fit.
4. How the linked workspace is made: `herdr worktree create` (herdr makes the git worktree) or the task's own `git worktree add` followed by `herdr worktree open --workspace <main> --path <worktree>` (observed to work on 2026-11-23, and it keeps the post-create hook, the mise trust and the start-commit file of `new`).
5. How a worker is found and closed: record the agent name and look the tab and the workspace up again at cleanup (`herdr agent get`, `herdr worktree list`) instead of trusting a stored tab id; `herdr workspace close <id>` then git (`herdr worktree remove` removes the checkout itself, "Remove a worktree checkout" in the 0.9.5 help, so it would bypass the merge checks of `done`); never `--group` (the 0.9.5 help of `herdr workspace close` lists no option; the rule comes from the observation of 2026-11-23 in `add-agent-launch-tasks/observations.md`, whose source is not recorded: keep the rule and never probe it by closing a workspace); refuse the primary workspace and a workspace that the tasks did not open.
6. The hook that refuses the closing before a session export is committed (from `add-agent-launch-tasks`: the generic tasks only call a project hook; an option to weigh is a marker file in the worktree's git-ignored `.state/` written by the orchestrator and checked by a `pre-remove` hook of this repository).
7. A merged branch kept under a rename (`merged/<branch>`) instead of deleted: a flag, a project var, or both.
8. `WT_FORCE` for every hook of `rm`, and `done --force`.
9. One writer per worktree: how `new` or a second start detects an agent already working in a worktree, and what it refuses.
10. Compatibility with today's callers: the Neovim repository's session tasks (they pass `--base` and `--path` and clean up with `done` after a release), `agent:dispatch`, the JSON of `new`, the columns of `ls`.
11. What moves from `add-agent-launch-tasks`: it has no requirement on grouping or cleanup, only the proposal bullet "Grouping and cleanup (added 2026-11-23)", and its `workspace:open` requirement still creates a plain workspace; the edit of its proposal, and of that requirement or a note that this change supersedes it (made by you after the user's OK, in this change's commits).
12. The update of this repository's `AGENTS.md` (section Workflow, the worker rule) to the fleet layout: a task of this change.
13. Tests (no test covers the 20 scenarios of `global-mise-tasks` today): the bats suite with a fake `herdr` and a fake `gh` on `PATH`, a scratch repository with a bare remote, `main` and `dev`, and a project var in a scratch `.mise.toml`; which part of the live check (one throwaway worktree and workspace) is automated and which is the user's.
14. Pre-seeding what a repository needs in a new worktree (the user's request of 2026-11-27): this repository's `tests/.lib` copied or linked from the main checkout when it holds the same pinned commits, or fetched by the project's post-create hook; which one, how a pin that changed on the branch is detected, and what the global task does versus the project hook.

## What to do

1. Plan mode: read (list below), say in a few lines what does not hold against the tree (counts and facts re-measured: the orchestrator's briefs have been wrong about the tree before), send chezmoi-orch one line when reading is done.
2. The decisions above with the user; record the answers in the design.
3. Build mode after the user's switch: create the change (`openspec new change unify-worktree-tasks`, or the `/opsx-propose` flow), then `proposal.md`, `design.md` (context, goals and non-goals, decisions with alternatives, risks, migration and rollback, how it is tested), the delta specs (`global-mise-tasks`: the integration ref, the layout option, the lookup and closing of a worker, the hooks, `WT_FORCE`, the kept branch, one writer per worktree), `tasks.md` (small tasks, each with its test, grouped so that a fresh build session can pick it up cold), the edit of `add-agent-launch-tasks/proposal.md`, and the line of `TODO.md` updated to point at the change.
4. Validate: `openspec validate --all --strict` passes, the redaction tool's `--check` file by file on the new files reports nothing, `gitleaks dir` on the change folder; propose the commit messages to the user (`type(domain:subject): imperative lowercase summary`, English, at most 80 characters, counted; domain `chezmoi:spec`), commit only on his word with `env -u GITHUB_TOKEN HK_STASH=none /home/linuxbrew/.linuxbrew/bin/git commit`, never `git commit | head`, staging by explicit paths.
5.
   Stop there: you never apply, merge or push.
   Rebase on `main`, validate again, and report with the last commit hash; the orchestrator measures the commits on an exported copy (`git archive <hash>`), fast-forwards `main` and pushes on the user's word, and it answers the requesting repositories itself.

## Read first, in this order

1. `AGENTS.md` (safety rules, writing for a public repository, conventions, the zsh pitfalls, the Workflow section on workers and their cleanup).
2. `TODO.md`, the line of `unify-worktree-tasks` and the one of `add-agent-launch-tasks` below it.
3. `openspec/specs/global-mise-tasks/spec.md`, then the change `add-agent-launch-tasks` (`proposal.md`, its delta specs, `observations.md`: what seven real launches showed, including the `herdr worktree open` result fields and the first cleanup), then the delta of `add-repo-roadmap` on `global-mise-tasks`.
4. The tasks as they are: `home/dot_config/mise/lib/scm.sh`, `home/dot_config/mise/tasks/scm/worktree/executable_{new,done,rm,ls}`, `home/dot_config/mise/tasks/agent/executable_dispatch` (chezmoi source names: the targets drop the `executable_` prefix); none of them changed between 2026-11-24 and 2026-12-14.
5. `tests/README.md` and `tests/helpers/` (how tests are laid out and what a stub tool looks like), `mise.toml`.
6. `herdr --help` and the help of `herdr worktree` (and its `create`, `open`, `remove`, `list`), `herdr workspace`, `herdr tab`, `herdr pane`, `herdr agent` (the installed binary, 0.9.5 on 2026-11-25, is the authority); never run a mutating herdr command to probe it.

## Rules

- Markdown: one sentence per line, no em or en dashes, no emoji, sentence-case headings, the vim modeline as the last line.
- Shell: an agent's shell is zsh: see the four habits in `AGENTS.md`, plus `2>&1 >/dev/null | next` also pipes standard output, a variable holding several words does not split, and several tool calls sent together run in parallel (a command that depends on another's effect goes in the same shell line).
- `rtk` condenses some outputs: use `/usr/bin/grep -a` and `/usr/bin/ls` for counts that decide something.
- Your process holds none of the secret-named variables, but a command can still print private values: never print the environment, `chezmoi data`, `chezmoi dump-config`, `systemctl --user show-environment` or an unfiltered herdr listing; select fields with `jq` (agent fields are under `.result.agent`, tabs under `.result.tab`, `herdr pane read` is not JSON).
- Anything that uses sudo, writes outside `$HOME`, installs, uninstalls or deletes needs the user's explicit go.
  Your scratch goes in `.state/tmp/` of your worktree (mode 0700), not in `/tmp/opencode`; `.state/journal.md` is the orchestrator's.
- One agent of this repository at a time while memory is tight (the machine has 16 GB and swaps): do not start sub-agents.
- Cut your session at a section boundary when your context nears 70% (`tokenscope` works): write a hand-off note into `.state/briefs/unify-worktree-tasks/` and tell the orchestrator.

## Reporting

- One short line at each of: reading done (with what does not hold), decisions taken, artifacts ready for review (with the validation result), blocked (say on what), with `herdr agent prompt chezmoi-orch "<one line>"`; if the name does not resolve, find the pane of the orchestrator in the primary workspace (`herdr worktree list --cwd <your worktree>` names the workspace open on the main checkout) and prompt it by pane id; `herdr agent prompt` refuses a blocked agent, so write the line in your own pane as well when the orchestrator waits for the user.
- Send with the last report the frictions you met with the tooling, and anything that made a private value inferable in your transcript, so that your export is masked before it is committed.
- Your session export is done at the end, when the user asks, following `memory/sessions/README.md`.

<!-- vim: set ts=2 sts=2 sw=2 et endofline fixendofline spell spl=en : -->
