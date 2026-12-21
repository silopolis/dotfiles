# spec-workflow Specification

## Purpose

How work on this public dotfiles repository is planned, recorded and checked: a dated audit baseline with numbered findings, one OpenSpec change per unit of work, an agent guide with safety rules, and writing that is safe to publish.

## Requirements

### Requirement: Dated audit baseline

The repository SHALL keep dated audits under `docs/audits/`, each finding carrying a stable identifier that changes cite.

#### Scenario: A change cites its findings

- **WHEN** a session opens any change under `openspec/changes/`
- **THEN** its proposal names the audit findings (`Fnn`) it addresses, each identifier existing in `docs/audits/2026-10-30-environment.md`, or states that it is a process change with no finding

### Requirement: One OpenSpec change per unit of work

Work on this repository SHALL be planned, applied and archived as OpenSpec changes, one change per working session.

#### Scenario: Changes validate

- **WHEN** `openspec validate --all --strict` runs at the repository root
- **THEN** it exits 0

#### Scenario: A fresh session can start from the repository alone

- **WHEN** a session starts with no prior context
- **THEN** `AGENTS.md`, `openspec list` and the cited audit findings are enough to run `/opsx-apply <change>` or `/opsx-continue <change>`

### Requirement: Agent guide with safety rules

The repository SHALL have a root `AGENTS.md` stating where things live, how to check changes, and which operations need the user's explicit approval (full apply, sudo, writes outside `$HOME`, uninstalls, deletions, commits, pushes).

#### Scenario: Unsafe operations are listed

- **WHEN** `grep -c -E 'dry-run|sudo|commit' AGENTS.md` runs
- **THEN** it prints a count of at least 3

### Requirement: Public writing

Every committed file SHALL be safe to publish: no secret values, no token scopes, no private hosts or IP addresses, no employer or client details.
A committed file MAY name a secret variable only when the name is publicly well known, meaning a name that a provider documents as its convention and that public repositories already carry; a name specific to the workstation or chosen by the user SHALL stay out.
When in doubt, the file SHALL describe the variable and leave the name out.

#### Scenario: Documentation pattern check

- **WHEN** the documentation and spec files are searched for private IP ranges, email addresses other than the public author address, and token-like strings
- **THEN** nothing is found

#### Scenario: Variable names are public conventions

- **WHEN** `rg -o -w '[A-Z][A-Z0-9_]*(TOKEN|SECRET|PASSWORD|PASSWD|API_?KEY|ACCESS_?KEY)' --glob '!memory/**' --glob '!openspec/changes/archive/**' --glob '!docs/audits/**' .` runs
- **THEN** every name it prints is one that a provider documents as its convention, or a synthetic `DEMO_` name used by a test, and none is specific to the workstation

### Requirement: Repository files are not targets

Repository-level files (agent guide, docs, specs, tooling) SHALL never be deployed to the home directory.

#### Scenario: Managed list excludes repository files

- **WHEN** `chezmoi managed | grep -E '^(AGENTS\.md|docs|openspec)'` runs
- **THEN** it prints nothing

<!-- vim: set ts=2 sts=2 sw=2 et endofline fixendofline spell spl=en : -->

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
