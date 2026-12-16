## Why

The global tasks `scm:worktree:{new,rm,done,ls}` and `agent:dispatch` serve every repository of the fleet, and three repositories asked on 2026-11-17, 2026-11-24 and 2026-11-25 for what they do not do yet.
The user registered one change for them on 2026-11-25, with one rule: one worker layout for the fleet, with just enough options for the variations of the repositories.

- **The integration branch is `origin/main` everywhere.**
  The Neovim configuration repository integrates on `dev` and releases on `main`, and a fleet repository merges task branches locally into `dev` and pushes only on the user's word, so `done` never applies there.
  The default base of `new`, the merge proofs, the checks and messages of `done` and `rm`, and the counts of `ls` all name `origin/main`, 15 times on 14 lines, and the pull request proof also hard-codes `--base main`.
- **A worker is a plain tab, not a grouped workspace.**
  `new --tab` makes the worktree and one tab in the main checkout's workspace, so herdr lists the branch with no workspace of its own.
  The tab id is stored once, and `rm` closes it by that id: after a `herdr pane move` of the worker it closes nothing or the wrong tab.
  The linked workspace that herdr groups under the main one is made by hand (this repository's rule since 2026-11-23) and closed by hand, by id and never with `--group`, which closes the primary workspace and every other worker.
- **Hooks know too little.**
  The hook `post-remove` cannot tell whether `--force` was given, a project cannot refuse a removal (nothing stops `done` from closing an agent whose session was never exported), a merged branch is deleted where one repository keeps it under `merged/<branch>`, and nothing stops a second agent from starting in a worktree that already has one.
- **Every new worktree asks for a download.**
  Each builder of this repository asks for the user's go to run `mise run test:deps`, which fetches three pinned bats libraries into the git-ignored `tests/.lib` (the user's request of 2026-11-27).
- **No test covers the tasks.**
  The 20 scenarios of the `global-mise-tasks` spec have no test, and the bats suite that now exists (`tests/README.md`) is the place for one.

Source: audit `docs/audits/2026-10-30-environment.md`, section 2.7 (mise) and the process rows of the change map; the requests of the Neovim configuration repository (2026-11-17, integration branch; 2026-11-24, forced removal) and of a fleet repository (2026-11-25, worker layout and local integration branch); the decisions of the user of 2026-11-25 and 2026-11-27 in `brief.md`; the decisions taken with him on 2026-12-15, recorded in `design.md`.

## What Changes

- **The integration ref is a project setting.**
  `scm_integration_branch` (default `main`) and `scm_integration_local` (compare `<branch>` instead of `origin/<branch>`), read like `scm_worktrees_prefix`; `new`, `scm_merged`, `done`, `rm` and `ls` use the ref, the proof text names the ref that matched, and `ls` gets an `AGAINST` column.
- **One worker layout.**
  `new` opens the worktree as a linked herdr workspace of the main checkout's workspace (`--open`, implied by `--agent-kind` and `--tab`), resolving the primary workspace before it creates anything, and starts the agent in a tab with its environment, chosen by `--agent-in linked|main` (default `linked`, `--tab` meaning `main`, `scm_agent_in` per repository).
  Tab labels and agent names come from `--task`, `--role` and the patterns `scm_label_pattern` and `scm_agent_pattern`.
- **A worker is recorded, found again and closed by id.**
  `new` records the agent, the placement and the workspace; `rm` and `done` look the worker up again in herdr, print what they close, refuse while an agent there is working or blocked, close the worker tab and the linked workspace by id, and never use `--group`, never `herdr worktree remove`, never close the primary workspace or a workspace they did not open.
- **Hooks.**
  A new `scm:worktree:hook:pre-remove` can refuse a removal; the removal hooks receive `WT_FORCE=1` when `rm` or `done` ran with `--force`, plus `WT_WORKSPACE` and `WT_AGENT`; `post-create` receives `WT_SOURCE`; the variables of each hook are listed in the spec; `done --all-merged --force` is refused.
- **A merged branch can be kept under a rename** (`scm_keep_merged_as`, `--keep-merged-as`, for example `merged/{branch}`).
- **One writer per worktree.**
  `agent:dispatch` refuses a linked worktree that already has a live herdr agent, through a helper that later starts will share.
- **This repository's own tooling.**
  `tests/deps.sh --from <checkout>` seeds `tests/.lib` from the main checkout, without the network, for each library at its pinned commit; `scripts/worktree-hooks.sh` and two tasks of `mise.toml` call it from `post-create` and check from `pre-remove` that `.state/export-commit` holds `none` or a commit already in `origin/main`.
- **Tests.**
  `tests/unit/scm-worktree-*.bats` with a scratch repository (bare origin, `main` and `dev`), the real `mise` and `usage`, a fake `herdr` and a fake `gh`, the 20 existing scenarios and every new one, a few mutants, and a manual live check (`manual-steps.md`) with the user present.
- **Documents.**
  The section Workflow of `AGENTS.md` follows the tasks (after the deployment), the proposal of `add-agent-launch-tasks` points here for its grouping and cleanup part and names two overlapping requirements for its plan lead, and the line of `TODO.md` points at this change.
- **Non-goals.**
  `agent:launch`, `workspace:open` and the first-prompt delivery (`add-agent-launch-tasks`, which builds on this change); a release-aware cleanup; a worktrees root read from a project variable; any edit to another repository; `--trust-repository`.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `global-mise-tasks`: the creating, merge test, removing, cleaning, listing and hook requirements change as above, and ten requirements are added (the integration ref, the linked workspace on request, the primary workspace resolved first, the placement, the patterns, the record and lookup of a worker, the closing by id, the forced removal, the kept branch, one writer per worktree).
- `shell-test-harness`: a new worktree is seeded without the network, and the global tasks are tested.
- `spec-workflow`: a worker is closed only after its session export.

## Impact

- Changed: `home/dot_config/mise/lib/scm.sh` and `home/dot_config/mise/tasks/scm/worktree/executable_{new,rm,done,ls}` (five deployed targets with the helper), `home/dot_config/mise/tasks/agent/executable_dispatch` (the one-writer check only).
- New, outside the source state (no ignore entry): `tests/unit/scm-worktree-*.bats`, `tests/helpers/scm.sh`, `tests/helpers/fake-herdr`, `tests/helpers/fake-gh`, `tests/mutants/scm/`, `scripts/worktree-hooks.sh`; changed: `tests/deps.sh`, `tests/README.md`, `mise.toml`, `AGENTS.md`, `TODO.md` and `openspec/changes/add-agent-launch-tasks/proposal.md`.
- Archive order is free: this change modifies requirements that no other open change touches (`add-repo-roadmap` modifies "Global tasks are deployed and listed" and "Tasks are generic and clean", `add-agent-launch-tasks` modifies "Dispatching an agent", `add-incus-host-setup` adds one requirement), and it adds the one-writer rule as a new requirement instead of editing "Dispatching an agent".
  Implementation order: this change before `add-agent-launch-tasks`, which builds on it; it does not wait for `add-repo-roadmap` (shell only).
- Deployment: the helper and the five tasks are deployed together as single targets with `--exclude=scripts`, after a diff review and with the user's go; no sudo, no write outside `$HOME`, no brew or mise change.
  The live check creates and removes one throwaway worktree and its workspaces in the user's herdr session, with his go.
- Public repository: the variables, flags and hook names are generic; no secret value, no host, no name of another project, and the fleet repository is only named as "a fleet repository".

<!-- vim: set ts=2 sts=2 sw=2 et endofline fixendofline spell spl=en : -->
