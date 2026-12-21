## Context

The global tasks `scm:worktree:{new,rm,done,ls}` and `agent:dispatch` (`home/dot_config/mise/lib/scm.sh` and `home/dot_config/mise/tasks/`) were adopted on 2026-11-02 and have not changed since the move into `home/` on 2026-11-06.
They are 279 lines of helper and 449 lines of tasks, and no test covers any of the 20 scenarios of the `global-mise-tasks` spec: nothing under `tests/` calls `scm.sh`.

What the tasks do today, measured on the tree at c18da2b:

- `origin/main` and `--base main` are written on 15 lines of the helper and the four tasks: the default of `--base` (twice), the ancestry proof and the pull request proof of `scm_merged`, the fetch and the existence check of `done`, the ahead and behind counts of `ls`, and the messages of `done` and `rm`.
- `new --tab --workspace <id>` creates the worktree and then one plain tab in the named workspace (`herdr tab create`), starts the agent in it and writes the tab id once into `<gitdir>/herdr-tab`.
  `rm` and `done` close that tab by the stored id.
  Nothing makes a linked workspace, so `herdr worktree list` shows the branch with no `open_workspace_id`.
- `new` passes `WT_PATH`, `WT_BRANCH`, `WT_NAME`, `WT_STEM`, `WT_REPO` and `WT_ENV_FILE` to the hook `post-create`.
  `rm` passes `WT_PATH`, `WT_BRANCH`, `WT_NAME`, `WT_STEM`, `WT_REPO`, `WT_REASON` and `WT_TAB` to `post-remove`, before it untrusts and removes.
  `WT_ENV_FILE` is not among them, although the spec gives `post-remove` the variables of `post-create` "as well".
  `done --force` already passes `--force` to `rm`.
- `rm` accepts a branch merged into the main checkout's `HEAD` and then deletes the branch with `branch -D`; `done` needs `origin/main` or a merged pull request and dies when `origin/main` is missing.

What herdr 0.9.5 gives (the installed binary is the authority; nothing here was probed with a mutating command):

- `herdr worktree list --cwd <checkout>` gives `.result.source.source_workspace_id` (the primary workspace of the repository) and, for each worktree, `path`, `branch`, `label`, `is_linked_worktree` and `open_workspace_id`.
- `herdr worktree open --workspace <primary> --path <worktree> --label <text> --no-focus` accepts a worktree that git made, asked for no repository trust on 2026-11-23, and makes a linked workspace with one tab and one pane; the label names the workspace and the tab is labelled `1`.
  It has no `--env` option, while `herdr tab create` has one.
- `herdr worktree remove` removes the checkout itself ("Remove a worktree checkout"), so it would bypass the merge checks, the hooks and the order of `rm`.
- The help of `herdr workspace close <workspace_id>` lists no other option.
  The rule that `--group` closes the primary workspace and every linked one, and that it must never be added to get past the error `workspace_group_close_required`, is in the safety rules printed by `herdr --skill`; the observation of 2026-11-23 in `add-agent-launch-tasks/observations.md` agrees.
- `herdr agent list` and `herdr agent get <name>` give `name`, `pane_id`, `tab_id`, `workspace_id`, `cwd`, `foreground_cwd` and `agent_status`; a name follows the pane's current occupant and is cleared when the agent exits, and names were lost at the restarts of 2026-11-06, 2026-11-11 and 2026-11-23.
- `herdr pane move` can take a pane to another tab or workspace, so a tab id recorded once can go stale; an agent name follows its pane.

What mise and the suite give:

- One `mise vars --json` in a project directory already merges the global configuration: a project value wins over a global one (measured on 2026-12-15 in a scratch directory).
  So the chain "project var, then global var" asked for the integration branch is one call of `scm_var`, as for `scm_worktrees_prefix`.
- The tasks run through `usage bash`, and in a confined mise (scratch data directory) the `usage` shim does not resolve: a harness must link the real `usage`, `git`, `jq` and `mise` into a scratch `bin` directory and start the tasks under `env -i` (measured: `new`, `ls` and `rm` run from tasks copied into a scratch `MISE_CONFIG_DIR`).
- The suite has no helper for a scratch repository with a bare remote, no fake `herdr` and no fake `gh`; `tests/.lib` already holds the three pinned libraries in a copied worktree, with the source's mode 0775 and its timestamps.

What the first reading of the brief found not to hold (the brief was corrected on 2026-12-15): `WT_ENV_FILE` is not passed to `post-remove`; `done --force` already forwards `--force`; `add-agent-launch-tasks` has no requirement on grouping or cleanup, only a proposal bullet, and its `workspace:open` requirement still makes a plain workspace; `herdr worktree remove` removes the checkout; the `--group` option is absent from the help; `worktree open` was observed on 2026-11-23; the change also touches `agent:dispatch`, `mise.toml`, the tests and `AGENTS.md`; no test covers the 20 scenarios.

## Goals / Non-Goals

**Goals:**

- One worker layout for the fleet, with the variations of the repositories as settings and flags: the worktree opens as a linked herdr workspace grouped under the main checkout's workspace, the agent runs in a tab of the linked workspace or of the main one, and both are closed by id and never with `--group`.
- The integration branch is a project setting, on the remote or local, in `new`, `scm_merged`, `done`, `rm` and `ls`.
- The removal hooks learn whether the removal was forced, and a project hook can refuse a removal.
- A merged branch can be kept under a rename.
- Never two agents writing into one worktree.
- A new worktree of this repository holds its test libraries without a download.
- The 20 existing scenarios and every new one are proved by the bats suite, with a fake `herdr` and a fake `gh`.

**Non-Goals:**

- `agent:launch`, `workspace:open`, the first-prompt delivery and the Python library: they stay in `add-agent-launch-tasks`, which builds on this change.
- A release-aware cleanup, and a root of the worktrees read from a project variable (`ls --all` still reads `WORKTREES_ROOT` only); both noted by the requests and not asked.
- Any edit to the Neovim configuration repository or to a fleet repository: the orchestrator answers them.
- `--trust-repository`: the tasks never pass it.
- Probing herdr with a mutating command outside the live check, and any closing with `--group` or `herdr worktree remove`.

## Decisions

The numbers are those of the brief; the user took each one on 2026-12-15.
The names (flags, variables, files) are proposals that the review of this change may rename.

### 1. The integration ref: a branch setting and a local switch

- Two project variables, read with `scm_var` (so a global `[vars]` entry is the default of every repository, and no code is needed for it):
  - `scm_integration_branch`: the branch that task branches merge into, default `main`;
  - `scm_integration_local`: `true` or `1` when that branch is merged and read locally and pushed later; anything else, or unset, means `origin/<branch>`.
- Helpers in `scm.sh`: `scm_integration_branch <main>`, `scm_integration_local <main>` and `scm_integration_ref <main>` (`origin/<branch>`, or `<branch>` when local).
  A value that is not a valid branch name (`git check-ref-format --branch`) is refused, naming the variable.
- Every one of those lines uses the ref or the branch:
  - `new`: the `--base` default is `scm_integration_ref`; the `default=` of the `#USAGE` line goes, because `usage` fills a default and the task could not tell a given flag from the default; the fetch stays conditional on a base that starts with `origin/`.
  - `scm_merged`: the ancestry proof tests the ref and then the extra refs, the pull request proof runs `gh pr list --head <branch> --base <integration branch>`, and the proof text names the ref that matched (`in origin/dev`, `in dev`, `in HEAD`).
  - `done`: the fetch is skipped when the ref is local, the existence check and every message name the ref.
  - `rm`: the messages name the ref.
  - `ls`: ahead and behind are counted against the ref of each repository, and a column `AGAINST` names it (also in `--all`, where repositories differ).
- A local ref means that `done` accepts a merge that is not pushed: that is the choice of the repository that sets `scm_integration_local`, and a repository without it keeps the guard "in `origin/main` before the cleanup".
- Not added: an environment variable or a flag for the branch (nobody asked; `--base` still overrides in `new`).
- Alternatives considered:
  - One setting that accepts both refs (merged when in `origin/<branch>` or in `<branch>`): `done` here would then accept an unpushed merge, which loses the guard that `AGENTS.md` relies on, and the default base of `new` would be unclear.
  - One setting holding a ref (`scm_integration_ref`): the Neovim configuration repository already reads `scm_integration_branch` as a branch name, so it would carry two names for one fact.

### 2. Where the agent runs: `--agent-in linked|main`, default `linked`

- A flag `--agent-in <linked|main>` and a project variable `scm_agent_in`; the flag wins, then the variable, then `linked`.
- `linked`: the agent runs in a tab of the linked workspace; the workspace keeps its root tab, a plain shell on the worktree.
  `main`: the agent runs in a tab of the main checkout's workspace with its working directory in the worktree; the linked workspace keeps only its plain shell.
- Herdr stays opt-in, so a caller that wants only a worktree (the Neovim configuration repository's session tasks) gets no workspace:
  - `--open` opens the linked workspace and nothing else;
  - `--agent-kind <kind>` implies `--open` and makes the worker tab;
  - `--tab` means `--open --agent-in main` (a worker tab in the primary workspace, as today, now also with its linked workspace); `--tab` with `--agent-in linked` is refused.
- Why `linked` is the default:
  - one close by id removes the agent, its shell and its tab, so there is no second id that can go stale;
  - the main workspace keeps only the orchestrator and the user's tabs;
  - it is this repository's rule since 2026-11-23.
  The cost: a repository that wants the fleet layout sets `scm_agent_in = "main"` once.
- Alternatives considered:
  - Default `main`: the fleet layout by default, but every cleanup needs two closes and the worker tab is the id that goes stale after a `herdr pane move`.
  - `--tab` kept as a legacy plain tab with a warning: two layouts remain, which the user decided against.

### 3. Labels and agent names from patterns

- Flags `--task <id>` and `--role <role>`; project variables `scm_label_pattern` and `scm_agent_pattern`, both defaulting to `{name}`.
- Placeholders: `{repo}` (as for the prefix: the origin repository name, else the checkout directory), `{name}` (the worktree name, `<prefix>-<stem>`), `{stem}`, `{task}` and `{role}`.
  A pattern that uses `{task}` or `{role}` while the flag is missing is refused before anything is created.
- Precedence: `--label` and `--agent-name` win, then the pattern; a pattern is evaluated only when it is needed (the label pattern when a linked workspace is opened without `--label`, the agent pattern when an agent starts without `--agent-name`), so a call with no herdr flag never meets a missing `--role`.
- The label names both the linked workspace and the worker tab.
- An agent name from a pattern is lowercased and must then match `[a-z][a-z0-9_-]{0,31}`; it is refused otherwise, naming the pattern and the result.
  With no pattern set, today's derivation stays (the worktree name lowercased, sanitised, cut to 32 characters, prefixed `w-` when it starts with a digit), so existing callers see no change.
- Names taken: the agent name is checked with `herdr agent get` before anything is created (today `new` finds out after the worktree and the tab exist).
- Settings of the repositories (illustrative, each repository writes its own):
  - the fleet layout: `scm_label_pattern = "T-{task}-{role}"` and `scm_agent_pattern = "{repo}-t{task}-{role}"`, so `--task 036 --role lead` gives the tab `T-036-lead` and the agent `<repo>-t036-lead`;
  - this repository: `scm_agent_pattern = "chezmoi-{role}"`, because the origin repository name here (`dotfiles`) is not the prefix of its agents.
- Alternatives considered: names passed by the caller as today (the fleet builds its own strings; the pattern gives it one place), and the fleet format hard-coded (a generic task that carries one repository's convention, and still needs a prefix variable for this repository).

### 4. The linked workspace: our own git steps, then `herdr worktree open`

- `new` keeps its git steps (duplicate refusals, fetch, `git worktree add`, the start-commit file, `mise trust`, the `post-create` hook) and then opens the workspace:
  `herdr worktree open --workspace <primary> --path <worktree> --label <label> --no-focus`.
  The task never passes `--trust-repository`: when herdr asks for it, `new` fails after the worktree exists, says so, and leaves the choice to the user.
- The primary workspace is resolved before anything is created: from `herdr worktree list --cwd <main checkout>` (`.result.source.source_workspace_id`).
  When it is missing, `new` refuses and names what to do (open a workspace whose pane sits in the main checkout), and never lets herdr make a source workspace of its own, as on 2026-11-09.
  `--workspace <label|id>` stays as a check: it must resolve (`scm_workspace_id`) to the primary, else `new` refuses naming both.
  `HERDR_WORKSPACE_ID` is no longer read: run from a linked workspace it would name the wrong one.
- The id of the new workspace is read back from `herdr worktree list` (`open_workspace_id` of the path), because only the list's shape was measured; the nested fields of the `open` result are recorded by the live check.
- The worker tab, in either placement, is always made with `herdr tab create --workspace <linked or primary> --cwd <worktree> --label <label> --env ... --no-focus`, so the `--env` pairs and the lines of `WT_ENV_FILE` reach the agent; the root pane of the linked workspace never holds the agent.
  The cost: the linked workspace has two tabs under `linked`.
- Failures leave what exists in place and name it, as today (the worktree, the workspace, the tab).
- Alternatives considered:
  - The agent in the root pane of the linked workspace (done by hand on 2026-11-23): the env file and `--env` cannot reach it, so they would be refused or warned about, and the code has two paths.
  - `herdr worktree create`: herdr makes the branch, the worktree and the workspace, so the `post-create` hook, the start-commit file and the trust become afterthoughts, the base and the fetch are not ours, and on 2026-11-08 it failed with `not_git_worktree` when the primary's pane sat outside the repository.

### 5. A worker is recorded, found again and closed by id

- `new` writes `<gitdir>/herdr-worker`, lines `key=value` read without sourcing: `agent`, `placement`, `label`, `workspace` (the linked workspace's id), `primary` and `tab` (the worker tab).
  The ids are hints.
  `new` also writes `herdr-tab` with the worker tab, as today, so that an older copy of the tasks on another machine still closes the tab.
- At cleanup (`rm`, and `done` through it) the worker is found again:
  - the linked workspace is the `open_workspace_id` of the worktree's path in `herdr worktree list`, and it counts as opened by the tasks when the record exists (the path identifies it, so a renumbered id does not matter);
  - under `main`, the worker tab is the tab of `herdr agent get <name>`; when the name does not resolve (a restart cleared it), the candidates are the tabs of the primary workspace whose panes all have their working directory in the worktree: exactly one is closed, several are listed and left;
  - a worktree with only `herdr-tab` (made before this change) closes that tab as today, after a check that it still exists.
- Before anything is closed, `rm` prints what each place holds (tabs, panes, agent names and states), and refuses while an agent in a place to close is `working` or `blocked`, unless `--force`.
- The order in `rm`: refusals (dirty, unmerged, the name of a kept branch, then agents), the project hook `pre-remove` (decision 6), the worker tab (under `main`) by id, the linked workspace by `herdr workspace close <id>`, the hook `post-remove`, untrust, `git worktree remove`, the branch (decision 7), `git worktree prune`.
  The agent is stopped before git removes its directory, and `post-remove` sees a worktree that nothing writes into.
- Never closed: the primary workspace (`source_workspace_id`), a workspace that is not open on this path, a linked workspace with no record (a warning names it and the removal goes on, which is no regression from today), and the tab or workspace of the pane that runs the task (a warning, as today for the tab).
  Never `--group`, never `herdr worktree remove`.
  A closing that fails is a warning, as today, and the removal goes on.
- `--keep-tab` keeps every herdr place.
- Alternatives considered: trusting stored ids (the fleet measured them stale after a pane move), and a lookup by path only with no record (it cannot tell a workspace or tab the tasks opened from one the user opened).

### 6. A project hook can refuse the removal

- New generic hook `scm:worktree:hook:pre-remove`, run inside the worktree with the removal variables of decision 8 after the refusals and before anything is closed; a non-zero status refuses the removal (exit 1, the worktree untouched, nothing closed, the hook's message shown).
  Like `post-remove`, it is skipped with a warning when the worktree's mise configuration is untrusted and `--force` is given, and the removal refuses without `--force`.
- This repository's hook (`scripts/worktree-hooks.sh pre-remove`, called by the task of `mise.toml`) refuses unless `<worktree>/.state/export-commit` exists and holds either `none` or a commit that is an ancestor of `origin/main`.
  The orchestrator writes it after the worker's session is exported, committed and pushed; `none` is for a worker with nothing to export.
  `WT_FORCE` does not bypass it: writing `none` is the deliberate way out.
- Why: `done` now closes the worker's workspace, so a merged branch whose agent session was never exported would lose it; the manual order "export, then close, then `done`" is what `AGENTS.md` asks today and nothing enforced it.
- Alternatives considered: a hook that only checks that the marker file exists (it proves nothing about the export), and no hook here, with the orchestrator keeping the order by hand (the failure this change removes).

### 7. A merged branch kept under a rename

- A project variable `scm_keep_merged_as` and a flag `--keep-merged-as <pattern>` on `rm` and `done`; the flag wins; the placeholders are `{branch}` (for example `feat/x`) and `{stem}`; an empty flag is the same as no flag.
  The fleet repository sets `merged/{branch}`.
- It applies only to a branch that is merged by the proofs of decision 1 (or the main checkout's `HEAD` in `rm`); a forced removal of an unmerged branch still deletes it.
- Before anything is removed, the new name is checked: valid (`git check-ref-format --branch`), not an existing branch, and free of a directory-and-file conflict with an existing branch (`merged` as a branch blocks `merged/x`); a failing check refuses the removal and names the conflict.
- The rename (`git branch -m`) runs after `git worktree remove`; when it fails, the branch stays under its own name and a warning says so (never deleted instead).
- The remote branch is never touched, as today.
- Alternatives considered: a project variable only (a one-off cannot override it), and a flag only (forgetting it deletes the branch).

### 8. `WT_FORCE` for the removal hooks

- `rm` exports `WT_FORCE=1` to `pre-remove` and `post-remove` when it ran with `--force`, and leaves it unset otherwise; `done --force` reaches it because `done` passes `--force` to `rm`.
- `done --all-merged --force` is refused: `--all-merged` removes only worktrees that are clean and merged, so forcing them discards nothing, and every record would still say `forced`.
- The removal hooks receive the same variables: `WT_PATH`, `WT_BRANCH`, `WT_NAME`, `WT_STEM`, `WT_REPO`, `WT_REASON`, `WT_TAB`, `WT_WORKSPACE` (the linked workspace's id), `WT_AGENT` and `WT_FORCE`.
  `WT_ENV_FILE` stays a `post-create` variable: nothing writes an environment file at removal; the spec states each hook's list explicitly, which settles the mismatch found at the reading.
  `post-create` also receives `WT_SOURCE` (the main checkout), already given to `incident`.
- The `incident` hook does not receive `WT_FORCE`: it reports a checkout fault and is shared with `new`, where force means nothing.
- Alternatives considered: every hook of `rm` (the shared reporter would carry a variable that is empty elsewhere), and `post-remove` only (the new `pre-remove` could not see a forced removal).

### 9. One writer per worktree

- Helper `scm_agents_in <path>`: the live herdr agents whose `cwd` or `foreground_cwd` is the path or below it, as `name`, `pane`, `tab`, `workspace` and `status` (a pane id stands for a missing name).
  Shells without an agent are not listed; an agent started outside herdr is not seen, which the spec says.
- `agent:dispatch` refuses, creating nothing, when `--cwd` is inside a linked worktree that already has an agent, and names it; the main checkout is exempt, since the orchestrator lives there; there is no override.
- `new` cannot meet the case (the worktree is new); the helper is the shared check for any later start on an existing worktree, `agent:launch` of `add-agent-launch-tasks` first.
- Alternatives considered: a lock file in the git directory (stale after a crash or a herdr restart, and it needs an unlock), and no enforcement (the rule stays in `AGENTS.md` and the help only).

### 10. Compatibility with today's callers

Everything is additive:

| Caller or interface | After the change |
| --- | --- |
| The Neovim configuration repository's session tasks (`new --base --path`, `done` after a release) | Same calls and results; no herdr flag, so no workspace; once it sets `scm_integration_branch = "dev"`, `done` checks `origin/dev` |
| `new --tab --workspace <id>` | `--agent-in main`: a linked workspace plus the worker tab in the primary workspace; `--workspace` is now a check that must name the primary (refused otherwise, naming both); `HERDR_WORKSPACE_ID` is no longer read |
| `new --json` | The same keys with the same meaning (`tab` and `pane` are the worker's), plus `workspace` (the linked one) and `placement`; still several lines, since the one-line form and `prompt` belong to `add-agent-launch-tasks` |
| `ls` table and JSON | The same columns in the same order, then `WORKSPACE` and `AGAINST` (JSON: `workspace` and `against`); `TAB` and `AGENT` come from the live lookup, with `herdr-tab` as a fallback |
| `rm` and `done` | They close the worker's places (decision 5); `--keep-tab` keeps all of them; `herdr-tab` is still read |
| `post-remove` variables | The same seven, plus `WT_WORKSPACE`, `WT_AGENT` and `WT_FORCE` |
| `agent:dispatch` | Same flags and output, plus the refusal of decision 9 |

### 11. What moves from `add-agent-launch-tasks`

- That change has no requirement on grouping or cleanup; the bullet "Grouping and cleanup (added 2026-11-23)" of its proposal moves here, and it keeps the first-prompt delivery and the launch flow.
- This change edits only its `proposal.md` (decided with the user): the bullet becomes a pointer to this change, and the open questions name the overlaps for its plan lead:
  - the requirement "A workspace is built out of a worktree" makes a plain workspace, where this change opens a linked one with `herdr worktree open`;
  - the requirement "Unknown workspace is refused before anything is created" is now `new`'s rule for the primary workspace, and its scenario refers to `--tab` of today;
  - `new --json` gains `workspace` and `placement`, to keep when that change makes the output one line.
  The fate of "the tab closing in `scm:worktree:done` when a workspace is the unit", an open question there, is answered by decision 5.
- Its delta specs are not touched: this change adds a requirement instead of modifying "Dispatching an agent", so the archive order stays free (`add-repo-roadmap` modifies two other requirements and `add-incus-host-setup` adds one).

### 12. This repository's settings and `AGENTS.md`

- `mise.toml` gets `[vars]` with `scm_agent_pattern = "chezmoi-{role}"` (the default placement `linked` is this repository's rule, so `scm_agent_in` stays unset) and the two hook tasks of decisions 6 and 14, which call `scripts/worktree-hooks.sh`.
- The section Workflow of `AGENTS.md` is rewritten after the deployment and the live check (a task of this change, not before: until then it would describe tasks that are not deployed):
  - a worker is opened with one `new` call (`--agent-kind`, `--role`, the agent arguments after `--`), and the call prints the path, the workspace and the agent;
  - the orchestrator writes `.state/export-commit` after the export is committed and pushed, then runs `scm:worktree:done <branch>`, which closes the worker's tab and workspace by id and removes the worktree;
  - the rules stay: never `--group`, never two agents in one worktree, a finished agent is not left open; the manual `herdr workspace close <id>` stays for a workspace the tasks did not open.

### 13. Tests: the bats suite, the real `mise`, a fake `herdr` and a fake `gh`

- Files: `tests/unit/scm-worktree-*.bats` (one per area), and the helpers `tests/helpers/scm.sh` (scratch repository, bare origin with `main` and `dev`, the tasks copied from `home/dot_config/mise/` into a scratch `MISE_CONFIG_DIR` without the `executable_` prefix and with mode 0755, `env -i`, scratch `MISE_*` directories and `MISE_CEILING_PATHS`), `tests/helpers/fake-herdr` and `tests/helpers/fake-gh`.
  `usage` joins `DT_KNOWN_TOOLS`; a missing tool skips the test and names it.
- The fake `herdr` keeps its state in JSON under the test's directory, logs every call, answers with the measured shapes (`.result.worktrees[]`, `.result.source`, `.result.agent`, `.result.tab`, `.result.root_pane`), supports `pane move`, fails the test on any `--group` and on `worktree remove`, and answers `workspace_group_close_required` for a primary that has linked workspaces.
  The fake `gh` answers `pr list` from a fixture or exits 1.
- Coverage: the 20 existing scenarios first (green on the current code, the safety net under the rewrite), then every new scenario; a few mutants in `tests/mutants/scm/` (`--group` added, the integration ref ignored, `WT_FORCE` always set, the rename skipped, the one-writer check removed).
  `tests/README.md` gets a second scenario table for `global-mise-tasks`, and the spec's preamble (scratch directories under `/tmp/opencode`) is rewritten at the archive to the suite's rule (the test's own temporary directory), since a delta cannot change a preamble.
- The live check is manual, with the user present, because it creates real workspaces in his herdr session: `manual-steps.md` (one throwaway branch of this repository: `--open`, then `rm`; an agent under `main`, a `herdr pane move` by hand, then `rm`; read-only checks before and after that the primary workspace, its tabs and the orchestrator's agent are unchanged).
  The read-only `test:live` does not run it.
- Alternatives considered: only the new scenarios (the same files are rewritten with no net under them), and a stub `mise` (the project variables, the trust and the hooks, which the requests depend on, would never run for real).

### 14. A new worktree is pre-seeded without a download

- Generic: `new` passes `WT_SOURCE` (the main checkout) to the `post-create` hook, documented in its protocol.
- Project: `tests/deps.sh --from <checkout>` copies `<checkout>/tests/.lib/<name>` into `tests/.lib/<name>` for each library that sits there at the commit `tests/deps.txt` pins and has a clean work tree; it uses no network, copies with `cp -R` (the umask decides the modes, not the source's 0775), moves the copy into place only after checking its commit, prints which libraries it seeded and which it left, and exits 0 so that the creation goes on.
  A library that it left (a pin changed on the branch, a library missing from the source) is fetched by `mise run test:deps` as today.
- This repository's hook task `scm:worktree:hook:post-create` runs `scripts/worktree-hooks.sh post-create`, which is `tests/deps.sh --from "$WT_SOURCE"`.
- The pin check is the one `deps.sh` already does per library, so a pin that changed on the branch is detected without new code.
- Alternatives considered: a generic list of paths to copy (it cannot tell whether the copy matches the branch's pins, so a stale copy brings the download back), links into the main checkout's `tests/.lib` (the worktree follows `main`'s pins silently, and a fetch in one tree replaces the library of the other), and an online fetch in the hook (network for every worktree, and still a download).

## Specifications

- `global-mise-tasks`: modified "Creating a worktree", "Merge test", "Removing a worktree", "Cleaning merged worktrees", "Listing worktrees" and "Project hooks"; added "The integration ref comes from project settings", "A linked workspace opens only on request", "The primary workspace is resolved first", "The agent runs in the linked or the main workspace", "Labels and agent names come from patterns", "A worker is recorded and found again", "A worker is closed by id", "A forced removal tells the removal hooks", "A merged branch can be kept under a rename" and "One writer per worktree".
  "Dispatching an agent" is not modified, so the archive order with `add-agent-launch-tasks` is free.
- `shell-test-harness`: added "A new worktree is seeded without the network" and "The global tasks are tested".
- `spec-workflow`: added "A worker is closed only after its session export".

## Tests

- Unit (bats, scratch home): the helpers of `scm.sh` and the five tasks, on a scratch repository with a bare origin, `main` and `dev`, a project variable in a scratch `mise.toml`, the fake `herdr` and the fake `gh`; the options of `tests/deps.sh`; `scripts/worktree-hooks.sh` in a scratch worktree.
- Static: `shellcheck -x` on `scm.sh`, the tasks, the new script and the helpers; `bash -n`.
- Mutants: each makes at least one test fail (`mise run test:mutants`).
- Manual: the live check of `manual-steps.md`, with the user present, after the deployment.

## Risks / Trade-offs

- [Risk] A mistake in `scm.sh` breaks every worktree task on every machine at the next apply. → The 20 existing scenarios run first, green, on the unchanged code; the helper and the five tasks are deployed together as single targets with `--exclude=scripts` after a diff review; rollback is the revert and the same apply.
- [Risk] Closing a workspace or a tab that is not the worker's. → The primary workspace, a workspace not open on the worktree's path, and the pane that runs the task are never closed; under `main` only tabs whose panes are all in the worktree are candidates, one at a time; the fake `herdr` fails on `--group` and `worktree remove`; the live check compares the primary workspace's tabs and the orchestrator's agent before and after.
- [Risk] A callers' `new --tab` now needs the primary workspace to be known to herdr, and a workspace whose root pane sits outside the repository does not qualify (seen on 2026-11-08). → `new` resolves it first and refuses before creating anything, naming what to do; `AGENTS.md` already asks for a workspace on the main checkout.
- [Risk] `herdr worktree list` for a repository that no workspace holds is not measured (an error or an empty source). → Both count as "no primary workspace"; the live check records the answer.
- [Trade-off] Under `linked` the linked workspace has two tabs (the shell and the worker). → One close by id removes both; the agent always gets its environment.
- [Risk] A local integration ref lets `done` clean an unpushed merge. → Only a repository that sets `scm_integration_local` has it, and it is that repository's decision; the default keeps the guard.
- [Risk] The export guard of this repository blocks a removal that has nothing to export. → `none` in `.state/export-commit` is the written way out; the refusal says so.
- [Risk] A linked workspace opened by hand before this change has no record and stays open after `done`. → A warning names it; the manual close by id stays in `AGENTS.md`.
- [Risk] An agent name is lost after a herdr restart, so the worker tab is found by its panes' working directory. → Several candidates are listed and none closed, never guessed.
- [Limit] An agent started outside herdr is invisible to the one-writer check. → Stated in the spec; the rule in `AGENTS.md` remains.
- [Limit] The `--env` pairs reach only the worker tab, not the linked workspace's root shell. → Documented in the help.
- [Risk] Every test starts the real `mise` (about a second) and makes a scratch repository, so the new files add minutes to `mise run test`. → `run.sh` already runs files in parallel; the build session measures the added time at group 2 and reports it with the baseline.
- [Risk] The tasks and `herdr` versions drift (field names of `worktree list`). → The fake follows the measured shapes of 0.9.5, and the helpers read through `jq` with defaults that end in "no worker found", never in a close.

## Migration Plan

1. Build in a worktree: tests first for each group (`tests/run.sh <file>` fails), then the code, then green; `mise run test` and `mise run test:mutants` green; `shellcheck -x` and `bash -n` on every changed file.
2. Deploy the helper and the five tasks together, one `chezmoi apply --exclude=scripts` per target after a diff review and with the user's go; the repository-only files (`tests/`, `scripts/`, `mise.toml`) have no target.
   For the time between the deployment and the merge the live files are ahead of `main`: the build session asks for a quick merge, and touches no brew package.
3. Live check with the user present (`manual-steps.md`), then the rewrite of the section Workflow of `AGENTS.md`.
4. Existing worktrees: those made before the change have `herdr-tab` only (or a hand-opened linked workspace with no record) and are cleaned as before, with a warning for the workspace.
5. Rollback: revert the commits and apply the same targets again; a worktree made by the new `new` also has the `herdr-tab` file, so the old `rm` closes its worker tab; its linked workspace stays open and is closed by id by hand.
6. At the archive: fix the Purpose and the preamble of `global-mise-tasks` by hand (the three earlier archives dropped or moved them), and tick the cem checklist line if the orchestrator names one (none is known for this change).

## Open Questions

- The answer of `herdr worktree list --cwd <checkout>` for a repository that no workspace holds (an error or an empty source): the live check records it with the user present; the code treats both as "no primary workspace".
  Answered on 2026-12-21: an empty source, no error (section Results).
- Whether the Neovim configuration repository's own copy of these variables (`scm_integration_branch`) needs a note when it adopts `scm_integration_local`: the orchestrator answers the requesting repositories.
- Whether `ls --all` should read the worktrees root from a project variable: noted by the first request, not asked, left out.

## Results

The deployment and the live check of group 12, run on 2026-12-21 at the tip `787f1c4` (the change was already in `origin/main`), on herdr 0.9.5, with the user present and his go before each target and each step that changes state.
Ids, counts and states only; the full outputs are scratch files of the session.

The deployment (task 12.3):

- The six files and the five directories of decision A were applied one at a time with `chezmoi apply --exclude=scripts` (the directories with `--recursive=false`), in this order: `lib/scm.sh`, then `new`, `rm`, `done`, `ls`, `dispatch`, then `lib`, `tasks/scm/worktree`, `tasks/scm`, `tasks/agent` and `tasks`.
- Before the first apply, the diff held exactly those eleven targets: each live file had the hash of its source at `4e2a354` and the target had the hash of `787f1c4`, so the content changes are the change's own, and the modes are the ones of decision A (the directories and the files 0775 to 0750, `scm.sh` 0664 to 0640).
- `mise run scm:worktree:ls --no-pr` exited 0 after each apply, including the five that ran an old task against the new library (no function of the library was removed, and the old tasks never set `WT_FORCE`).
- At the end `chezmoi diff -r` of the two directories prints nothing, and the strict live test `smoke/scm-worktree-live.bats` passes its three tests.
- The first run of the new `ls` shows the columns `WORKSPACE` and `AGAINST` (`origin/main` for the two worktrees of the repository).

Step 1, the answer to the first Open Question: for a repository that no workspace holds, `herdr worktree list --cwd` exits 0 and prints a `worktree_list`.
Its `source` is an object with `repo_key`, `repo_name`, `repo_root` and `source_checkout_path` and no `source_workspace_id` key (an empty source, not an error), and `worktrees` holds one entry, the checkout itself (`is_linked_worktree` false), with no `open_workspace_id` key (absent, where the fake answers `null`).
The count of workspaces did not change (15 before and after).
The helpers read both with `// empty`, so this is "no primary workspace", as the design assumed; the listing creates nothing.

Step 2, open only, then remove:

- `new chore/wt-live-open --open --json` exited 0 and printed a workspace id and an empty `placement`; `worktree list` showed one linked entry open on that id; the primary workspace's tabs were unchanged; the record `herdr-worker` held its six keys with `agent=` and `tab=` empty; the new workspace had one tab.
- The `post-create` hook ran from the new worktree and printed the seeding line for each of the three libraries (`<name> <tag> <commit>: seeded from <the main checkout>/tests/.lib/<name>`), so the worktree had its test libraries without a network call.
- A new worktree has no `.state` folder, so the marker needs `mkdir -p` first (the refusal of the guard says what to write into the marker, not that the folder may be missing).
- `rm wt-live-open` with the marker `none` exited 0 and printed `herdr places of <name> to close:` with one line, the workspace with one tab and one pane and `no agent`, then the line of `pre-remove` (`<marker> holds none`), `closed workspace <id>`, `Deleted branch ...` and `removed ...; the remote branch is kept`.
  Afterwards `worktree list`, `git worktree list`, the branch and the directory showed nothing, and the primary's tabs were unchanged.

Step 3, an agent under main (throwaway agent `anthropic/claude-haiku-5-5`, the user's choice, started in plan mode):

- `new chore/wt-live-main --agent-kind opencode --agent-in main --role live-main` exited 0: placement `main`, a worker tab in the primary workspace, the agent named `chezmoi-live-main` (the project's `scm_agent_pattern`), and the seeding lines again.
  `agent get` showed the agent idle, in the primary workspace, with its working directory in the worktree; the primary had one tab more (5 against 4); the record held its six keys, all set.
- The one-writer check: `agent:dispatch --cwd <the worktree> --name chezmoi-live-second` exited 1 with nothing on standard output; the message names `chezmoi-live-main` with its pane and `idle`, says that there is one agent per worktree and that nothing was created; the tab count stayed 5 and no second agent existed.
- A real `pane move <pane> --new-tab --workspace <primary> --no-focus` exited 0 with a `pane_move` answer whose `move_result` holds, among other keys, `changed` true, `closed_tab_id` (the old tab), `previous_tab_id`, `previous_pane_id`, `previous_workspace_id` and `focused_pane_id`.
  Herdr closed the emptied old tab itself.
  The pane kept its id, so `pane get <that id>` still resolved and now named the new tab; `agent get` named the new tab; `tab get <stored tab>` was `tab_not_found`, so the `herdr-tab` file is stale after a real move, as the fleet repository observed, and the tasks find the tab by the agent's name.
  The label of the moved pane's tab was lost (the new tab has the default label, its number).
  `ls --json` showed the agent's current tab (its label) and `chezmoi-live-main:idle`, not the stored one.
  The environment of the moved pane was not read: its `HERDR_TAB_ID` is fixed when the pane starts, so it still names the old tab (inferred), which is the reason for the live lookup by pane id in `scm_worker_resolve`; the pane id itself stayed valid, so that lookup works after a move.
- The export guard: `rm wt-live-main` with no marker exited 1 after it had printed the places (the moved tab with its pane and agent, the linked workspace with one tab), the `pre-remove` refusal (it names the marker, says to write the hash of the export commit or `none`, and that `--force` does not skip the check), and `the pre-remove hook refused the removal of <worktree>; nothing was closed or removed`.
  The agent was still found, the tab and the workspace were open, the branch and the directory existed.
- With the marker `none`, `rm wt-live-main` exited 0: the same places, `<marker> holds none`, `closed tab <id>` (the moved one), `closed workspace <id>`, the branch deleted, the worktree removed; no `--group`, no `worktree remove`.
  `agent get` then gave `agent_not_found`, the primary's tabs equal the ones of step 0, and its agents are the same two panes in the same states except the orchestrator's pane, which was working at step 0 (it was answering the build session's report) and idle at the end: not a finding.

Step 4, after: no worktree and no branch of `wt-live`, no entry in `worktree list`, the directories gone, and 15 workspaces as at step 0.
The pane that ran the session (in its own linked workspace) was never touched and still resolved at the end.

Deviations and findings of the live check:

- The name that `rm` prints for a linked workspace is the `label` of `worktree list`, which for a linked workspace is not the label of the workspace but the name of the repository's folder (`chezmoi` in both runs): the workspace was opened with the label that `new` printed (`dotfiles-wt-live-main`), and `workspace list` says so.
  The note of part 1 ("a label that is the workspace's label when one is open") does not hold for a linked workspace opened with a label.
  Only the message is affected: the close is by id.
- Not measured: `ls` outside a running herdr (it needs a herdr that is not running, which this session could not arrange without a risk for the user's session), whether closing the last tab of a workspace closes the workspace (the tasks never rely on it: `rm` closes the tab, then the workspace), the shape of the `worktree open` answer (the task reads its status only), and whether herdr asks for the trust of a repository it has not seen.
- The text of task 12.3 (the helper and the five tasks, then a quick merge) is stale: the six files and the five directories were applied, and the merge into `main` had been done before the deployment, as the live check needs the change in `origin/main`.

## Build notes

What the builders found while building, with the part that found it.
Each is a deviation from the tasks or the design, or a fact that the design did not have.

Part 1 (the harness, the fakes and the 20 existing scenarios):

- The harness does not set `MISE_YES` (task 2.5 lists it).
  A first prototype passed a `MISE_CEILING_PATHS` with a `..` in it, which did not match any parent directory, so a scratch mise read the configuration of the machine and, with `MISE_YES=1`, began to install its tools into the scratch data directory (nothing outside the scratch directory was written, and the process was stopped).
  `dt_scm_setup` now resolves the directory, sets the ceiling to it, and `scm-worktree-harness.bats` asserts that `mise config ls` lists only files below it.
  Without `MISE_YES`, the tests that need a trusted configuration trust it by `mise trust` (`dt_scm_project_var`, `dt_scm_project_toml`).
- `dt_scm_setup` also unsets the `HERDR_*` variables of the process that calls it: `tests/run.sh` hides the secret-like names only, so the bats process of a test run from a herdr pane holds the pane's herdr variables.
  The environment array of the harness carries none either way, and a test proves both.
- `dt_scm_run` and `dt_scm_task` take leading `VAR=value` words and `-C DIR` (task 2.5 says `dt_scm_task ARGS`), so that one call can set `HERDR_ENV=1` or `FAKE_HERDR_FAIL=...`; the harness has more helpers than the task lists (`dt_scm_worktree`, `dt_scm_commit`, `dt_scm_project_toml`, `dt_scm_gh_prs`, `dt_scm_git`, `dt_scm_herdr`, `dt_scm_calls`, `dt_scm_refused`), and `dt_scm_merge_into` takes `--squash`.
- The fake herdr refuses every `worktree remove`, whatever its arguments: the real command has `--workspace` and `--force`, no `--path`, so the scenario "The fake refuses what the tasks must never do" would otherwise meet an unknown option.
  A refused call is in `refused.log` as well as in `calls.log`, so that a test can assert that the tasks made none.
  The `--group` refusal looks for the word anywhere in a `workspace close`.
- Shapes of herdr 0.9.5 measured with read-only commands and `jq` key selection: every answer is `{"id":"cli:<group>:<verb>","result":{"type":"<group>_list" | "workspace_info" | "tab_info" | "pane_info" | "agent_info" | "worktree_list" ...}}`; an error is `{"id":...,"error":{"code","message"}}` on standard error, nothing on standard output, status 1 (`agent_not_found`, `workspace_not_found`, `tab_not_found`); ids are `w1`, `w1:t2`, `w1:p3`; `worktree list` gives the branch as a short name and a label that is the workspace's label when one is open, else the directory name.
  What a real `worktree list` holds for a worktree with no open workspace (`null` or no key) was not measured: the fake answers `null`, and the helpers read with `// empty`.
  The shapes of `tab create`, `worktree open`, `workspace close`, `agent start` and `pane move` answers are the design's where it gives them (`.result.tab.tab_id`, `.result.root_pane.pane_id`) and guesses elsewhere: the tasks must not read them.
- The live scenario "Targets match the source" is kept strict, as the spec says, by decision of the user on 2026-12-16: `chezmoi diff` must print nothing, mode lines included.
  It is a live test that is known to be red on the machine until the deployment of group 12 (not a deviation): `smoke/scm-worktree-live.bats` fails two of its three tests today, and `mise run test:live` with it.
  Measured on 2026-12-16: the deployed directories are 0775 and chezmoi wants 0750, each of the six files shows a mode line when named (0664 and 0775 against 0640 and 0750), the content is equal; without `-r` the diff of a directory reports the directory alone, so the command of the scenario sees `~/.config/mise/lib` and `~/.config/mise/tasks` only, and `-r` adds `tasks/agent`, `tasks/scm`, `tasks/scm/worktree` and the six files.
  So group 12 applies the helper, the five tasks and these five directories with `chezmoi apply --exclude=scripts`, and the test is then green; nothing is applied to make it green earlier.
- The scenarios of the unchanged spec say `rg` and `/tmp/opencode`; the tests use `grep -F` (`rg` is a mise shim, not a tool the suite resolves) and the test's own temporary directory.

Part 2 (the git side: groups 3, 4 and 5):

- Group 3, the scenario "The default is main" is stated through the `against` key of `ls --json`, and `ls` is group 9: `scm-worktree-integration.bats` proves the default on `scm_integration_branch`, `scm_integration_local` and `scm_integration_ref` (`main`, not local, `origin/main`) and on the base of `new`; the `ls` form is to be added to task 9.1.
- A setting is read only where something needs it, so a bad `scm_integration_branch` is refused "before anything is created or removed" where a ref is wanted, and not elsewhere: `new` does not read it when `--base` is given (decision 10: the callers that pass `--base` keep working whatever the setting says), and `rm --force` without a kept-branch pattern reads no integration setting (the forced removal stays the way out of a broken configuration).
  `new` without `--base`, `done` (target and `--all-merged`), `rm` without `--force`, and `scm_merged` refuse it, naming `scm_integration_branch`.
- `scm_valid_branch_name` is `git check-ref-format --branch` and also `git check-ref-format refs/heads/<name>`: the first accepts `@{-1}` in a repository that has a previous branch, the second refuses `@{`.
- `scm_merged` resolves the integration ref and branch itself (one `scm_var` per variable, so three `mise vars` calls per proof), so its signature is unchanged; it returns 1 on a bad setting, which a `$(...)` caller cannot tell from "not merged", so each task resolves the ref in its own shell first (`ref=$(scm_integration_ref "$main") || exit 1`).
- `done` and `rm` read the setting of the main checkout with `scm_var`, which prints nothing for an untrusted configuration (`mise vars` fails): for such a repository the ref falls back to `origin/main` silently, where `new` refuses an untrusted main checkout.
  This is not changed here (a refusal would be a new rule for `done` and `rm`, which today never read the project's settings); the live check may want to see it.
- The messages: `done` says "the integration ref '<ref>' does not exist (the mise vars scm_integration_branch and scm_integration_local decide which ref it is)" and "could not fetch origin; checking against the local <ref>"; `rm` and `done` say "not in <ref>".
- Group 4, `scm_run_hook` runs every hook under `env -u WT_FORCE`, so a `WT_FORCE` in the caller's own environment (a hook of one removal that removes another worktree, say) never reaches `post-create`, `incident` or an unforced removal; only `scm_removal_env` sets it, and only for a forced removal.
- `scm_removal_env <array> <path> <branch> <name> <stem> <repo> <reason> <tab> <workspace> <agent> <force>` fills the array named by its first argument (a bash nameref), because a function cannot return an array; `rm` passes empty `WT_WORKSPACE` and `WT_AGENT` until group 8.
- `pre-remove` runs after the refusals (dirty, unmerged, untrusted configuration) and before the tab close, which today is still the last step of `rm` and moves in group 8; a failing `pre-remove` refuses the removal even with `--force`, and the messages of the untrusted case name both hooks.
- A worktree of a trusted checkout stays trusted whatever `mise trust --untrust` says (mise warns that the checkout is trusted): the untrusted case is reached with `mise trust --ignore <worktree>`, which is how the tests make it.
- `done --all-merged` used to leave a worktree whose removal `rm` refused out of both counts (`done: 0 cleaned, 0 skipped`, exit 0), which a refusing `pre-remove` hook makes a normal case: it now counts it as skipped and prints `skip <name>: the removal was refused or failed (see the messages above)`; the exit status stays 0.
- `new --help` lists the `post-create` variables through a `#USAGE long_about` line, and the `--force` help of `rm` and `done` says what it passes, as the tasks ask.
- Group 5, an empty `--keep-merged-as` is read as no flag (design decision 7: "the same as no flag"), so the project setting `scm_keep_merged_as` then applies; it cannot switch the setting off for one call.
- `scm_kept_branch_name <main> <branch> <pattern>` prints the name and returns 0, or prints the conflict on standard error and returns 1; it refuses, besides what the task asks (invalid name, existing branch, directory conflict in both directions), a name that still holds a `{` or `}` after the expansion, so that a mistyped placeholder (`{brnch}`) is refused instead of making a branch with braces in its name.
- With a pattern set, `rm` runs the merge test once: the unforced check that already accepted the branch is reused, and a forced removal runs it after the refusals (it may ask `gh`, and it reads the integration setting, so a bad `scm_integration_branch` is refused there); a branch that the test does not accept, or whose lookup was not available, is deleted as before.
- The name is checked before the trust check, `pre-remove` and every herdr call, and the check holds for `--force` too; `done` makes no check of its own, it passes the flag to `rm`, so a taken name stops `done <stem>` after its merge proof is printed and `done --all-merged` skips that worktree.
- The final line of `rm` says `branch kept as <name>` when the rename worked, and `kept branch '<old>' as '<new>'` is printed before it.

Part 3 (opening a worker: groups 6 and 7):

- Group 6, the helpers that read herdr are read only and never end in a close: each prints `error: ...` on standard error and returns (never exits), so `x=$(...) || exit 1` works, and none reads an answer that is empty, an error or not JSON as "nothing there".
  `scm_herdr_available` is `command -v herdr` and nothing else: `agent:dispatch` also accepts `HERDR_ENV=1`, which proves nothing about the binary that the tasks call by name.
  `scm_primary_workspace` is status 1 for a missing primary and for an unreadable answer alike (the design counts both as "no primary workspace"), with a different message for each.
  `scm_worktree_workspace` has three outcomes, because part 4 closes by it: status 0 and the id, status 1 and nothing when herdr answered and no workspace is open on the path, status 2 and a message when herdr could not be read.
  It compares the path as given and in its physical form, so a link in `WORKTREES_ROOT` does not hide a workspace.
  `scm_agents_in` prints one tab-separated line per agent (`name`, `pane`, `tab`, `workspace`, `status`; the pane id for an agent with no name) and is status 1 when herdr could not be read, which a caller that refuses on a found agent must not take for "none".
- The record of a worker (`scm_worker_write`, `scm_worker_get`, task 6.3) is `<gitdir>/herdr-worker`, one `key=value` line per key with a key of `[a-z][a-z0-9_]*`; in a value a backslash is written `\\` and a newline `\n`, everything else as it is, and nothing is ever sourced or evaluated.
  A write replaces the file whole (written aside, then moved), keys in the order given, so `new` writes it again as the worker grows; a read takes the last line of a key, ignores a line with no equals sign, and prints the value without a newline (a command substitution drops the trailing newlines of a value, so a caller that must keep them adds a character and cuts it, as the tests do).
- `scm_expand_pattern` is one pass over the pattern, not a series of `${pattern//\{task\}/$value}`: a value is never looked at again (a `{task}` inside a repository name stays text) and an `&` in a value is an `&` with bash 5.2 and later, where it would otherwise be replaced by the placeholder.
  Beyond the tasks, a `{word}` that is not one of the five placeholders is refused (status 2, the word printed), like a mistyped placeholder in a kept-branch pattern: `{taks}` would otherwise end up in a label; other braces are plain text.
  A missing value is status 1 and the name of the placeholder is printed, and an empty value counts as missing.
- `scm_agent_name` takes the pattern first (empty means "derive as before") and returns 1 and 2 as the expansion does, and 3 with the name the pattern made when that name is not valid, so the task can name the pattern and the result; `scm_valid_agent_name` is the rule `[a-z][a-z0-9_-]{0,31}` alone, for an explicit `--agent-name`, which is validated and not lowercased, as before.
- `scm_kept_branch_name` keeps its unquoted substitutions: the brief leaves that flaw to part 4.
- Group 7, the order of `new`: arguments, the trust of the main checkout, the base, `--generic`, the names (prefix, name, path); then every refusal of the herdr side (herdr on `PATH`, the primary workspace, the `--workspace` check, the placement, the label, the agent name, a name that a live agent holds); then the duplicate refusals and the fetch; then `git worktree add`, the start commit, the trust and `post-create`; then `herdr worktree open`, the record, the read-back of the workspace id, the record again, the worker tab, `herdr-tab`, the record again, the agent, the record again, the first prompt.
  The herdr refusals come before the duplicate refusals (they are local and cheap, and a git refusal then needs no herdr), which the tasks do not order.
- A call with no herdr flag reads no herdr setting: `scm_agent_in` is read only when a worker tab is made without `--agent-in` and without `--tab`, `scm_label_pattern` only when a workspace is opened without `--label`, `scm_agent_pattern` only when an agent starts without `--agent-name`; a bad value of `scm_agent_in` is refused naming it, and an `--agent-in` that is neither `linked` nor `main` is refused whatever the other flags.
  `--workspace`, `--label`, `--task`, `--role` and `--agent-in` alone call herdr no more than today (`--label` and `--workspace` were ignored without `--tab` before).
- The old `--workspace` check lost the name it reported: `workspace=$(scm_workspace_id "$workspace") || scm_die "... '$workspace' ..."` empties the variable before the message is built, so the message said `herdr workspace '' not found`; the scenario "Unknown workspace" asks for the name, so the check keeps the given value apart.
  A herdr that cannot list its workspaces gives the same refusal, and the message says so.
- A name that a live agent holds is looked up with `herdr agent get` (`scm_agent_taken`), and only the error code `agent_not_found` makes a name free: a herdr that fails with another error, prints nothing or prints what is not an agent refuses the call (nothing is created), where the tasks only name the taken case.
  An explicit `--agent-name` that is not valid is now refused before anything is created (it used to be refused after the worktree and the tab existed).
- The record is written as soon as the linked workspace exists, with `workspace=` empty, and written again after the read-back, after the worker tab and after the agent, so that a failure leaves on record what exists; `rm` of part 4 can then find the workspace by its path even when the id could not be read back.
  `agent=` is the name of an agent that started (empty when the start failed), `tab=` and `placement=` are empty until the worker tab exists, and with `--open` alone there is no worker tab, so `placement=` is empty there and in the JSON (`tab`, `pane` and `agent` are empty too): the placement says where the agent runs, and a `main` placement would let a later cleanup look for a tab in the primary workspace that nobody made.
  `herdr-tab` is written right after the tab is created, before the agent starts, as before.
- No existing test needed an update: `merged_worker` of `scm-worktree-hooks.bats` and the refused-name test of `scm-worktree-keep.bats` make a worker with `new --tab --workspace w1`, which still resolves (`w1` is the primary workspace of the fake), and the workers they make now also have a linked workspace that `rm` leaves open until group 8; the one test that sets `HERDR_WORKSPACE_ID` (the isolation proof of `scm-worktree-harness.bats`) sets it in the caller's environment only, and stays green.
- The fake herdr gained `:after=N` and `:times=N` after the mode of `FAKE_HERDR_FAIL` (for example `worktree list:garbage:after=1`: the first list answers, the second does not), each item with its own count in `fail-count.*` files of the fake's directory; `scm-fakes.bats` proves them.
  A scenario needed it: the primary workspace is resolved with one `worktree list` and the workspace id read back with a second.
- Not measured on the real herdr, as the brief says: the shape of the `worktree open` answer (the task reads only its status and its message), whether herdr asks for repository trust for a worktree of a repository it has not seen, and the `worktree list` answer for a repository with no workspace; group 12 records them.

Part 4 (closing a worker: groups 8 and 9):

- Group 8, the lookup is one snapshot and one decision.
  `scm_worker_snapshot <main>` reads `herdr worktree list --cwd`, `agent list`, `tab list` and `pane list` once each into one JSON object, a part being `null` when that read failed, printed nothing or printed what is not the list (`scm_herdr_global`, `scm_herdr_repo`, `_scm_herdr_array`).
  `scm_worker_resolve <path> <snapshot>` decides from the snapshot, the record, `herdr-tab` and the environment of the running pane, in one jq program (`_scm_worker_program`), and prints one JSON object; `scm_worker_find <array> <main> <path>` fills an associative array from it (keys in the comment of the function) and `scm_worker_describe <array>` prints what each place to close holds.
  `rm` calls `scm_worker_find`; `ls` (group 9) calls the same resolve with one snapshot for a whole listing, so that the two cannot decide differently.
- The snapshot goes to jq through standard input and the object of the four lists is written with `printf`, because one argument of a command cannot be longer than 128 KB on Linux and a herdr session with a few hundred panes has a longer pane list; the fake herdr had the same limit in its `reply` (an answer of 280 KB failed there) and now passes the object through a file; a test of `ls` with a 280 KB pane list pins it.
- A name that does not resolve is a readable `agent list` that lacks it; a read that failed, printed nothing or printed what is not a list is unknown, and the search by working directory does not run on it.
  The tasks use `agent list` and not `agent get <name>` here (a deviation of the letter of the brief, not of its rule): one read serves the whole snapshot, and a readable list that lacks the name says what `agent_not_found` says.
  Measurement behind the rule, by the orchestrator on 2026-12-18, read only: the real herdr 0.9.5 answers `herdr agent get <unknown name>` with status 1, nothing on standard output and the error code `agent_not_found` on standard error, and an existing agent's answer carries `.result.agent.name` (`scm_agent_taken` relies on it).
- Measured on 2026-12-19 on the real herdr 0.9.5 with read-only commands and `jq` key selection, no value printed: `pane list` panes carry `pane_id`, `tab_id`, `workspace_id`, `cwd`, `foreground_cwd` and `agent_status`; `tab list` tabs carry `tab_id`, `workspace_id` and `label`; `agent list` agents carry `name`, `pane_id`, `tab_id`, `workspace_id`, `cwd`, `foreground_cwd` and `agent_status`; `worktree list` carries `result.source.source_workspace_id` and, per worktree, `path`, `label` and `open_workspace_id`; `pane get <HERDR_PANE_ID>` of the pane that runs the session answers `.result.pane` with a `pane_id`, `tab_id` and `workspace_id` equal to `HERDR_PANE_ID`, `HERDR_TAB_ID` and `HERDR_WORKSPACE_ID` (no pane had moved, so the case after a `pane move` is not measured).
- What is closed is verified live, beyond the tasks:
  - the linked workspace is the one that `worktree list` says is open on the path, and only when a record exists (without one it is named in a warning and left); it is never the primary workspace, live or recorded, and never a workspace that holds the pane that runs the task;
  - a worker tab is closed only when it exists now and every one of its panes has its `cwd` or `foreground_cwd` in the worktree (state `foreign` otherwise: a warning, nothing closed), which also holds for the tab of an agent that was moved and for the `herdr-tab` fallback, the last resort; a stored tab that no longer exists is nothing to close;
  - a tab is not closed when it is the only tab of its workspace (closing it would close that workspace), nor when it is in the workspace that is closed anyway, and under `linked` no tab is closed at all (the workspace takes it);
  - with `--open` alone (`placement=` empty, no tab, no agent) and with a worktree that has no record and no `herdr-tab`, no tab is looked for.
  Several candidates are listed and none is closed; a lookup that could not be made says which, and closes nothing (`which tab`, `which workspace` in the warnings).
- The pane that runs the task is protected by the union of the variables and a live lookup: `HERDR_TAB_ID`, `HERDR_WORKSPACE_ID`, the workspace of `HERDR_TAB_ID` and the tab and workspace of `HERDR_PANE_ID` found in the pane list that the snapshot already holds (no extra call).
  The variables are fixed when the pane starts, so after a `pane move` they name where the pane was, which is why the live lookup was added; the live lookup can fail (a pane id that does not resolve, perhaps renumbered by a real move: not measured), which is why the variables stay.
  The union protects more places, never fewer; a place that is protected is left open with a warning that says to close it by hand.
- `rm` finds the worker after the refusals and the kept-name check, prints the places (`herdr places of <name> to close:`, the tab first), warns for each note, and refuses with `--force` as the way out: an agent that is `working` or `blocked` in a place to close, and a herdr that could not list its agents while a place is to be closed (whether one works there is unknown).
  `--keep-tab` still reads herdr, for the hook variables, prints `keeping the herdr places`, and refuses nothing (nothing is closed).
  The closes run between `pre-remove` and `post-remove` (tab, then workspace) with the ids found before `pre-remove`: they are not looked up again afterwards, so a `pre-remove` that takes long leaves a longer gap between the check and the close.
  Each close prints `closed tab <id>` or `closed workspace <id>`; a failing one prints `could not close ...` and the removal goes on.
- `WT_TAB` is the live worker tab (the `herdr-tab` content when none was found), `WT_WORKSPACE` the workspace open on the path when a record exists, `WT_AGENT` the agent name of the record (a name, not an id, so it is not checked against herdr).
- The removal tests of part 2 changed: `merged_worker` of `scm-worktree-hooks.bats` now also returns the linked workspace (`new --tab` opens one), the test of the nine variables expects `WT_WORKSPACE` to be that workspace, and "Order of the steps" adds the tab close and the workspace close to the order of the two hooks (the hooks append their names to the log of the fake).
- `scm_kept_branch_name` quotes the replacements of `{branch}` and `{stem}` (an ampersand in a branch name stays one with bash 5.2 and later); tests with an ampersand in `scm-worktree-keep.bats`.
- The scratch path that the redaction tool read as a home path in `scm-herdr-helpers.bats` was `$DT_SCM_DIR/home` on three lines (344, 410, 413), not line 379: it is `$DT_SCM_HOME` now.
- Mutant `scm-group-close` (`--group` added to the workspace close of `rm`): the fake refuses it, so 27 tests fail.
- Group 9, `ls` takes the same decision as `rm` from the same functions: one snapshot of `agent list`, `tab list` and `pane list` for the whole listing (also with `--all`), one `worktree list --cwd` for each repository, then `scm_worker_resolve` for each worktree, with no call of herdr of its own.
  "Herdr called once per listing" (task 9.2) is read as that: each of the four reads is made once for a listing, and the `worktree list` once for each repository that it lists, never once for each worktree; one call alone could not give the workspace, the agent and the tab.
  `HERDR_ENV` is no longer read: herdr on `PATH` is what makes `ls` call it, as for the other tasks, and without it TAB, AGENT and WORKSPACE are `-`.
- A column is `-` when there is nothing there and `?` when a read of herdr failed, printed nothing or printed what is not a list: TAB and AGENT are `?` when the agent list could not be read, WORKSPACE when the worktree list could not, TAB also when the tab list or the pane list could not.
  The JSON carries the same strings (`tab`, `agent` and `workspace` are strings, as before), which is a choice of this build: the tasks only say `-` for no herdr.
  The agent of a worktree is the one of its recorded name (`name:status`), else the first agent of the tab that was found (so a worktree made before the change, with only `herdr-tab`, still shows the agent of that tab, as it did), else `-`.
  The main checkout's row shows the workspace that herdr says is open on it (the primary workspace), and no tab and no agent.
- `AGAINST` is `scm_integration_ref` of the main checkout of each repository, so `ls --all` shows each repository's own ref.
  A setting that is not a branch name makes `ls` print a warning that names the variable and the repository, show `?` for the counts of its rows (`null` in the JSON) and `-` for the ref, and go on, where the tasks that create or remove something refuse (`ls` does neither, and `ls --all` must still list the other repositories); a ref that does not exist is named and its counts are `?`.
- The scenario "The default is main" is now proved through `ls --json` (`against` is `origin/main` for every row with no setting), the form that part 2 left for this group.

Part 5, group 10 (one writer per worktree; one session for each group from here on):

- The check sits in `agent:dispatch` after every refusal that is about the call's own arguments (the name, the absolute brief, the directory, herdr on `PATH` or `HERDR_ENV`), after the workspace lookup and after the check of the agent name, and just before `herdr tab create`.
  It is the only refusal that asks git and lists every agent of herdr, so it runs last, when everything cheaper has passed; the spec only asks that nothing is created, which holds in any order.
  No test pins the order against the workspace lookup and the name check.
- "Inside a linked worktree" is a git question: `git -C <cwd> rev-parse --path-format=absolute --git-dir --git-common-dir`, the two printed paths compared as strings (the absolute form is what makes the comparison reliable from a subdirectory and through a link); they differ only in a linked worktree.
  The check then runs on `git rev-parse --show-toplevel`, so a `--cwd` in a subdirectory is checked like the root, an agent in another subdirectory counts, and a `--cwd` reached through a link is checked as the worktree it points at (`scm_agents_in` compares the given path and its physical form).
  Not checked: the main checkout, in a subdirectory or through a link (its agents are not even listed), a directory outside git, and a directory that is inside a git directory and so has no work tree (`--show-toplevel` fails there).
  A submodule is not a linked worktree either (its git directory is its own), and a git that refuses a repository it does not trust prints nothing, which reads as "not in a repository"; neither was asked for.
- A herdr that cannot list its agents is a refusal that creates nothing (fail closed): `scm_agents_in` is status 1 and says so, and `agent:dispatch` adds `cannot tell whether the linked worktree '<root>' already has an agent`.
  A dispatch needs a working herdr anyway (the workspace lookup, the tab, the agent), so refusing costs nothing that a pass would have saved.
  Tested for a failing, an empty and a garbled `agent list`, against the same dispatch passing when the list is readable.
- `HERDR_ENV=1` alone, with no `herdr` on `PATH`, is still accepted by the gate of `agent:dispatch` and then refused by the workspace lookup (`herdr workspace '<label>' not found, or several share that label`, because `scm_workspace_id` calls `herdr` by name under `pipefail`), before the check and before anything is created.
  So the gate cannot let a dispatch pass without the check, and it is not changed; its message blames the workspace label for what is a missing binary.
  A test pins the refusal and the absence of any call.
- The refusal names each agent: `'<name>' (pane <id>, <status>)`, or `pane <id> (<status>)` for an agent that has no name (the scenario "A missing name falls back to the pane"), then says that there is one agent per worktree, that nothing was created and that there is no override; exit status 1.
  An agent counts whatever its status (idle, done and unknown too), since the spec lists no exception.
- `long_about` replaces the description in `--help` (it printed nothing of the description once added), so the text of the help starts with the description and then says what the check does, that the main checkout is exempt, that a directory outside git is not checked, that there is no override and that an agent started outside herdr is not seen.
  "No override" is proved twice: the help says it, and the flags of the task are the seven of before.
- Mutant `scm-one-writer-removed` (the condition of the check never holds): 10 tests fail, the 10 that expect the refusal (`scm-worktree-dispatch.bats`); the tests of the exempt cases and of the shared prefix still pass.
  Ten one-line sabotages of the check each fail at least one test (the agents listed in the `--cwd` instead of the root, the root taken as `--cwd`, the main checkout checked, the comparison inverted, an unreadable list read as "no agent", the absolute form dropped, the pane left out of the message, the unnamed fallback removed, only the first agent named, the refusal made a warning).
- `lib/scm.sh` is unchanged: `scm_agents_in` needed no fix.
  `agent:dispatch` keeps its own check of the agent name (`herdr agent get` that fails for any reason lets the name pass), which `new` replaced by `scm_agent_taken` in group 7; it is outside this group.

Part 5, group 11 (this repository's tooling: the seeding, the two hooks, `mise.toml`, the scenario table):

- Two counts of the tasks do not hold.
  "A new worktree is seeded without the network" has seven scenarios besides the hook (not eight), and "A worker is closed only after its session export" six besides the `mise tasks ls` and the `AGENTS.md` ones (not seven).
  `deps-from.bats` has the seven, `worktree-hooks.bats` the six, the hook scenario and the `mise tasks ls` one; the `AGENTS.md` one is group 13's.
- `tests/unit/runner.bats` tests nothing of `tests/deps.sh`, which the brief of the group said it did: the script had no test.
  `deps-from.bats` tests `--from`, and the fetch mode only as the control of the network probe (its `git clone` is refused and recorded); a real clone needs a network and is not tested.
- The helper `tests/helpers/seed.sh` is not in the tasks.
  It builds the scratch source checkout (two synthetic libraries, each a repository with the modes 0775 and 0664 of a group-writable checkout), the scratch tree with copies of `deps.sh` and of the hook script and a `deps.txt` pinned to the libraries, and the probe of "no network call": a `git` that logs every call and refuses the words clone, fetch, pull, push, ls-remote, remote and submodule, any URL and every protocol but file, and a `curl`, `wget` and `ssh` that fail.
  Both test files use it, and `dt_seed_probe` puts the probe in any `bin`, so the guard tests prove that `pre-remove` never fetches.
  No test runs the repository's own `scripts/worktree-hooks.sh` for a `post-create` or its own `tests/deps.sh`: that would replace the libraries that the run is using.
- `tests/deps.sh --from`, the arguments: none, or exactly `--from <directory>`.
  Any other call, including a bare argument that the script used to ignore, is refused with a usage message and exit 1 before anything is created; so is `--from` followed by a word that starts with a dash (a directory with such a name is written `./-name`).
  A directory that does not exist is refused too, naming it: the spec says "without a directory", and a typo that exits 0 would hide itself.
- `tests/deps.sh --from`, what is copied:
  - a library of the source counts only when it is a directory that is not a link, with a `.git` that is a directory (a `.git` file points at another repository, so the copy would depend on it), at the pinned commit, and with nothing in `git status --porcelain --ignored` (an untracked or an ignored file is a change; the three real libraries have none);
  - the copy is checked again after `cp -R` (not a link, at the pinned commit, clean) and only then moved into place; a link in the source is refused by both checks, so the test of the link was run with both removed;
  - the source is only read: git runs with `GIT_OPTIONAL_LOCKS=0`, so `git status` never rewrites the source's index (a test compares names, inodes, modes, sizes and times of the source before and after, on a source whose index has stale stat data);
  - a library of the tree at another commit is replaced when the source can give it, and kept and named as left when it cannot; one at its pin is not compared with the source and not touched (inodes and times unchanged).
- `tests/deps.sh --from`, the output: one line for each library, `<name> <tag> <commit>: seeded from <path>`, `already at the pinned commit` or `left, <why>`, and when any was left a last line that says to run `mise run test:deps`.
  The script has no explicit `exit 0` at its end: with it shellcheck reports SC2329 for `cleanup`, which only the exit trap calls; the status is that of the last command, 0.
  Measured on copies of the three real libraries (never on the real ones): all three seeded with modes 750 and 640 under umask 0027 from directories of 775 and files of 664, clean, and a second run says "already at the pinned commit" three times.
- `scripts/worktree-hooks.sh post-create` runs `tests/deps.sh --from "$WT_SOURCE"` from the script's own directory and passes its status on.
  With `WT_SOURCE` unset or empty it does nothing and prints nothing, which is what the deployed `new` gives it until group 12.
  A `WT_SOURCE` that is not a directory is the usage error of `deps.sh`, so the hook fails and `new` stops, naming the hook; only a hand-made call can cause it.
- `scripts/worktree-hooks.sh pre-remove`, the worktree and the marker:
  - the worktree is `WT_PATH`, else the work tree that holds the current directory (outside one, with no `WT_PATH`, it refuses);
  - the marker is a file whose first line, trimmed of blanks and a carriage return, is the whole answer, and only blank lines may follow it;
  - the accepted values are the word `none` in lower case, or 7 to 40 hexadecimal digits that resolve in the worktree to a commit whose hash starts with them and that is an ancestor of `refs/remotes/origin/main`.
    A ref name (`origin/main`, `HEAD`, `main`) is not a hash and is refused, and neither is a branch named like an abbreviated hash (git resolves the name to the branch, whose commit does not start with those digits);
  - a repository with no `origin/main` refuses, naming it, since it cannot show that the export was pushed.
- `scripts/worktree-hooks.sh pre-remove`, the refusal and the rest:
  - it never fetches: a push from another clone is refused until `git fetch origin` has been run in this repository, and the refusal says so (a test shows the refusal, that origin's remote-tracking ref did not move and that the probe saw no network call, then fetches with the real git and sees it pass);
  - the message names the worktree, the marker, what to write (the hash that `git rev-parse HEAD` prints in the checkout where the export was pushed, or `none` for a worker with nothing to export) and that `--force` does not skip the check; the script holds no reference to `WT_FORCE` outside its comments (a test greps for it) and a test runs it with `WT_FORCE=1` and with `WT_FORCE=0`;
  - the exit status is 1 for a refusal and 2 for a call that is not `post-create` or `pre-remove` with nothing after it;
  - on a pass it prints one line on standard error, naming `none` or the short hash.
- `mise.toml`: `[vars] scm_agent_pattern = "chezmoi-{role}"` and the two tasks, `run = "scripts/worktree-hooks.sh post-create"` and `... pre-remove`, with no `dir` (the tasks run `mise -C <worktree> run`, which runs a task in its project directory).
  `worktree-hooks.bats` runs the whole chain in the harness on a scratch repository that holds this repository's `mise.toml` without its `[tools]` (a run with tools would install them): `new` seeds the new worktree through the hook, `rm --force` of a worktree with no marker is refused by `pre-remove` and passes once `none` is written, and `done` of a merged worktree is stopped the same way and passes with the hash of a pushed export.
- The scenario table of `tests/README.md` has 84 rows (the 7 scenarios of the requirements that the change leaves alone, plus the 77 of its delta), in the order of the specification as it will stand after the archive.
  A script of the session (not committed) checks that each row names a file that exists and holds a test whose name starts with the scenario's title: 84 rows, 0 problems, no duplicate and no scenario of the delta missing.
  The names of the tests of groups 2 to 10 already started with the scenario titles, so none was renamed; "Targets match the source" is proved by `smoke/scm-worktree-live.bats`, strict, so its row says that it is red until the deployment.
  The rows of the five `scm` mutants in `tests/mutants/README.md` were in already.
- Sabotages instead of a mutant (the tasks name none): 16 one-line edits of `tests/deps.sh` (the index lock, the modes kept by `cp -a`, the commit not compared, the status not read, the ignored files not counted, the link and the `.git` file accepted, the copy not checked, a library not replaced, the hint removed, an option after `--from` accepted, the temporary directory left, a left library made a failure, a network call added, the library at its pin not recognised, a source that is not a directory accepted) and 18 of `scripts/worktree-hooks.sh` (`none` not special, `WT_FORCE` honoured, ref names accepted, the hash prefix not compared, the ancestry skipped, the local `main` used, a fetch added, a missing `origin/main` accepted, a second line ignored, an unset `WT_SOURCE` not ignored, `deps.sh` looked up in the current directory, its status swallowed, `WT_PATH` ignored, the usage status 1, a refusal that exits 0, the word `none` missing from the message, a carriage return not trimmed, a directory accepted as the marker) each fail at least one test.
  Two of them passed at first and made a test stricter: the link (the two checks cover each other) and the word `none` in the message (the second mention of it covered the first; the test now pins "or the word none when this worker has nothing to export").
- The whole suite and the mutants are not run by this session, as the brief says: the orchestrator measures them on an exported copy of the commit.
  This session ran its own files (`deps-from.bats` 26 tests, `worktree-hooks.bats` 29, `runner.bats` 8: 63, 0 failures, 3 jobs, 48 s together) and the quick checks.

Group 12 (the rebase, the deployment and the live check; the results are in the section Results):

- The branch was rebased on `main` on 2026-12-21, before the deployment, so the commits that the session exports of the build quote are, after the rebase, the second hash of each pair: `cea801a` became `ca42c9f`, `ee733ca` `8539145`, `793ba06` `bfa98b7`, `21b601b` `30a976d`, `fd194d5` `2dd6f31`, `2d86973` `63d5a48`, `304b781` `eee0d2d`, `2e9a03e` `4867ae3`, `ac3de01` `9c1ab54`, `087adbf` `86e2869`, `926c145` `efcb67d`, `6a0d26d` `a273e77`, `a03af60` `531fecc`, `3273913` `cb6ebcc`, `d1460b1` `dac5635`, `386fc0a` `ca2ff27`, `c08109e` `b58194b`, `6329422` `c9988ac`, `69d3d7c` `bb899dd` and `b0a1122` `787f1c4`.

Group 13 (the documents, the report and the archive):

- The commands list of `AGENTS.md` had no line on `mise run test:deps`, which task 13.1 and group 11 assumed: the line was added to the entry on the suite, with the pre-seeding by the `post-create` hook.
- The section Workflow gained what the live check found: a new worktree has no `.state` folder, so the marker `.state/export-commit` is written after `mkdir -p`; and the hook never fetches, so a push from another clone needs `git fetch origin` first.
- No test of the suite reads the specs or the scenario tables of `tests/README.md`, which task 13.4 and the brief assumed: the recount was `rg -c` on both sides (84 and 84), the order of the 84 rows compared with the order of the scenarios of the merged spec (identical), and the throwaway script of group 11 on the merged spec (84 rows, 0 problems, no scenario missing).
- `openspec archive` merged the deltas (10 requirements added and 6 modified in `global-mise-tasks`, 2 added in `shell-test-harness`, 1 in `spec-workflow`; 84 scenarios in the first) and dropped the preamble of the delta of `global-mise-tasks` and of the delta of `shell-test-harness`: a text that sits under the header `## MODIFIED Requirements` or `## ADDED Requirements` and belongs to no requirement is not carried over.
  Fixed by hand: the preamble of `global-mise-tasks` is now the delta's three paragraphs (the scratch repository, the fake herdr and fake gh, the project and global setting) in place of the sentence on `/tmp/opencode`, its Purpose names the herdr places of a worker, `shell-test-harness` has the delta's sentence as a bullet of its list of definitions, the blank lines before `## Requirements` and the first requirement are back in the three specs, and no spec ends with a blank line after its modeline.
- The prose of `tests/README.md` on the second scenario table said "once the change is archived" and now says that it is.
- Comments in the tests that say "until group 12 has deployed" (`smoke/scm-worktree-live.bats`) and "before the change rewrites them" are left as they were written: they are history, and no code changes in this group.

<!-- vim: set ts=2 sts=2 sw=2 et endofline fixendofline spell spl=en : -->
