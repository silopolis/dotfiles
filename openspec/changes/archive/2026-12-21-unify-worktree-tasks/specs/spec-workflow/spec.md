## ADDED Requirements

### Requirement: A worker is closed only after its session export

This repository SHALL define the project hooks `scm:worktree:hook:post-create` and `scm:worktree:hook:pre-remove` in `mise.toml`, both calling `scripts/worktree-hooks.sh`.
The `pre-remove` hook SHALL refuse a removal unless `<worktree>/.state/export-commit` exists and holds either `none` or the hash of a commit that is an ancestor of `origin/main`, SHALL say what to write when it refuses, and SHALL NOT give way to `WT_FORCE`.
The section Workflow of `AGENTS.md` SHALL describe the worker flow of the global tasks: one `scm:worktree:new` call opens the worktree, its linked workspace and the agent; the orchestrator writes `.state/export-commit` after the export is committed and pushed; `scm:worktree:done` closes the worker's tab and workspace by id and removes the worktree; no closing uses `--group`, and no worktree holds two agents.


#### Scenario: The hooks are defined

- **WHEN** `mise tasks ls` runs at the repository root
- **THEN** it lists `scm:worktree:hook:post-create` and `scm:worktree:hook:pre-remove`


#### Scenario: No marker refuses

- **WHEN** `scripts/worktree-hooks.sh pre-remove` runs in a scratch worktree with no `.state/export-commit`
- **THEN** it exits 1 and its message names `.state/export-commit` and the value `none`


#### Scenario: The word none passes

- **WHEN** the file holds `none`
- **THEN** it exits 0


#### Scenario: A pushed export passes

- **WHEN** the file holds the hash of a commit that is in `origin/main` of the scratch repository
- **THEN** it exits 0


#### Scenario: An export that is not in origin/main is refused

- **WHEN** the file holds the hash of a commit that is only on the worker's branch
- **THEN** it exits 1 and its message says the export is not in `origin/main` yet


#### Scenario: A bad marker is refused

- **WHEN** the file holds text that is neither `none` nor a commit of the repository
- **THEN** it exits 1


#### Scenario: A forced removal does not skip the guard

- **WHEN** the scratch worktree has no marker and `WT_FORCE=1` is set
- **THEN** the hook still exits 1


#### Scenario: AGENTS.md documents the flow

- **WHEN** `sed -n '/^## Workflow/,$p' AGENTS.md | rg -c -e 'export-commit'`, the same with `-e 'scm:worktree:done'`, and the same with `-e '--group'` run after the build
- **THEN** each prints a count of at least 1


<!-- vim: set ts=2 sts=2 sw=2 et endofline fixendofline spell spl=en : -->
