# Manual steps: the live check of the worker layout

These steps create and remove two throwaway worktrees and their workspaces in the user's herdr session, so they are not part of the read-only `mise run test:live`.
The build session runs them after the deployment (task 12.4), one step at a time, with the user present and his go before each step that changes state.

Rules for every step:

- Print ids, counts and states only.
  Never print an unfiltered herdr listing: select fields with `jq` (agent fields are under `.result.agent`, tabs under `.result.tab`, `herdr pane read` is not JSON).
- Never close a workspace, a tab or a pane that these steps did not open, never use `--group`, never use `herdr worktree remove`.
- When a step does not give the expected result, stop and say so; the rollback at the end tells how to clean up.
- Scratch files go in `.state/tmp/` of the build worktree.

## 0. Before

The tasks are deployed and the build session runs in a pane of its own workspace.

```sh
MAIN=$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")
herdr worktree list --cwd "$MAIN" | jq -c '{primary: .result.source.source_workspace_id, worktrees: [.result.worktrees[] | {branch, open: .open_workspace_id}]}' > .state/tmp/live-before-worktrees.json
PRIMARY=$(jq -r .primary .state/tmp/live-before-worktrees.json)
herdr tab list --workspace "$PRIMARY" | jq -S -c '[.result.tabs[] | .tab_id]' > .state/tmp/live-before-tabs.json
herdr agent list | jq -S -c --arg w "$PRIMARY" '[.result.agents[] | select(.workspace_id == $w) | {pane_id, agent_status}]' > .state/tmp/live-before-agents.json
herdr workspace list | jq '.result.workspaces | length' > .state/tmp/live-before-count.txt
```

Expected: `PRIMARY` is not empty, and the three files hold the primary workspace's tabs and the states of its agents (the orchestrator is one of them).

## 1. A repository that no workspace holds (read-only)

This answers the open question of the design: what `herdr worktree list --cwd` says for a repository with no workspace.

```sh
git init -q .state/tmp/live-norepo
herdr worktree list --cwd "$PWD/.state/tmp/live-norepo" 2>&1 | jq -c '{error: .error.code, source: .result.source.source_workspace_id}'
herdr workspace list | jq '.result.workspaces | length'
```

Expected: either an error code or an empty source, and the workspace count equal to `.state/tmp/live-before-count.txt`.
Record which one.
If the count changed, stop: the listing created a workspace, which the design assumes it never does.

## 2. Open only, then remove

```sh
mise run scm:worktree:new chore/wt-live-open --open --json | tee .state/tmp/live-open.json | jq -c '{workspace, placement}'
P=$(jq -r .path .state/tmp/live-open.json)
herdr worktree list --cwd "$MAIN" | jq -c '[.result.worktrees[] | select(.branch == "chore/wt-live-open") | {linked: .is_linked_worktree, open: .open_workspace_id}]'
herdr tab list --workspace "$PRIMARY" | jq -S -c '[.result.tabs[] | .tab_id]' | diff - .state/tmp/live-before-tabs.json && echo primary-tabs-unchanged
cat "$(git -C "$P" rev-parse --absolute-git-dir)/herdr-worker"
```

Expected: `workspace` holds an id and `placement` is empty; the list shows one linked entry whose `open` equals that id; the primary's tabs are unchanged; `herdr-worker` has the six keys, with `agent=` and `tab=` empty.

```sh
mkdir -p "$P/.state" && echo none > "$P/.state/export-commit"
mise run scm:worktree:rm wt-live-open
```

Expected: the message names the workspace it closes and what it holds (one tab, no agent); the workspace is gone from `herdr worktree list`; `git worktree list` and `git branch --list chore/wt-live-open` show nothing; the primary's tabs are unchanged.

## 3. An agent under main, a moved pane, the one-writer check, the export guard

The agent kind and the arguments after `--` are those of `AGENTS.md` (plan mode, the model the user names).

```sh
mise run scm:worktree:new chore/wt-live-main --agent-kind opencode --agent-in main --role live-main --json -- --agent plan --model <model> | tee .state/tmp/live-main.json | jq -c '{workspace, placement, tab, pane, agent}'
P=$(jq -r .path .state/tmp/live-main.json)
herdr agent get chezmoi-live-main | jq -c --arg p "$P" --arg w "$PRIMARY" '.result.agent | {in_primary: (.workspace_id == $w), in_worktree: (.cwd == $p), status: .agent_status}'
herdr tab list --workspace "$PRIMARY" | jq -c '.result.tabs | length'
```

Expected: the agent is named `chezmoi-live-main`, `placement` is `main`, the agent is in the primary workspace with its working directory in the worktree, and the primary has one tab more than in step 0.

One writer:

```sh
printf 'x\n' > .state/tmp/live-brief.md
mise run agent:dispatch --workspace "$PRIMARY" --cwd "$P" --name chezmoi-live-second --brief "$PWD/.state/tmp/live-brief.md"; echo "exit=$?"
herdr tab list --workspace "$PRIMARY" | jq -c '.result.tabs | length'
```

Expected: exit 1, the message names `chezmoi-live-main`, and the tab count is the same as before the dispatch.

The stale tab (the user moves the pane, or gives his go to run it):

```sh
OLD=$(cat "$(git -C "$P" rev-parse --absolute-git-dir)/herdr-tab")
herdr pane move "$(jq -r .pane .state/tmp/live-main.json)" --new-tab --workspace "$PRIMARY" --no-focus | jq -c '{moved: (.error == null)}'
herdr agent get chezmoi-live-main | jq -r '.result.agent.tab_id'
herdr tab get "$OLD" 2>&1 | jq -c '{error: .error.code, label: .result.tab.label}'
mise run scm:worktree:ls --no-pr --json | jq -c '.[] | select(.branch == "chore/wt-live-main") | {workspace, tab, agent}'
```

Expected: the agent's tab id differs from `OLD`; `OLD` is an error or another tab (record which, it is the finding of the fleet repository reproduced); `ls` shows the agent's current tab, not `OLD`.

The export guard and the closing:

```sh
mise run scm:worktree:rm wt-live-main; echo "exit=$?"
herdr agent get chezmoi-live-main | jq -c '{found: (.error == null)}'
```

Expected: exit 1 from the `pre-remove` hook, its message names `.state/export-commit` and `none`, the agent is still found, and nothing was closed.

```sh
mkdir -p "$P/.state" && echo none > "$P/.state/export-commit"
mise run scm:worktree:rm wt-live-main
herdr agent get chezmoi-live-main 2>&1 | jq -c '{error: .error.code}'
herdr tab list --workspace "$PRIMARY" | jq -S -c '[.result.tabs[] | .tab_id]' | diff - .state/tmp/live-before-tabs.json && echo primary-tabs-unchanged
herdr agent list | jq -S -c --arg w "$PRIMARY" '[.result.agents[] | select(.workspace_id == $w) | {pane_id, agent_status}]' | diff - .state/tmp/live-before-agents.json && echo primary-agents-unchanged
```

Expected: the message lists the agent's current tab and the linked workspace, and closes the tab (the moved one), then the workspace, with no `--group`; the agent name is `agent_not_found`; the primary's tabs and the states of its agents are the same as in step 0.

## 4. After

```sh
git worktree list | rg -c 'wt-live'
git branch --list 'chore/wt-live-*' | wc -l
herdr worktree list --cwd "$MAIN" | jq -c '[.result.worktrees[] | select(.branch | test("wt-live")) | .branch]'
herdr workspace list | jq '.result.workspaces | length' | diff - .state/tmp/live-before-count.txt && echo workspace-count-unchanged
```

Expected: the first prints nothing (no match), the second prints 0, the third prints `[]`, and the workspace count is the one of step 0.

## Rollback

If a step stops half way:

1. Find what exists: `git worktree list`, then `herdr worktree list --cwd "$MAIN" | jq -c '[.result.worktrees[] | select(.branch | test("wt-live")) | {branch, open: .open_workspace_id}]'`.
2. Close a leftover linked workspace by its id, and only that one: `herdr workspace close <id>`.
   Never the primary, never `--group`.
3. A leftover agent tab under `main`: `herdr tab close <tab id>` for the tab named by `herdr agent get chezmoi-live-main`, after checking that its panes are in the throwaway worktree.
4. Remove the worktree: write `none` to its `.state/export-commit`, then `mise run scm:worktree:rm <stem> --force`.
5. Repeat the checks of step 4.

<!-- vim: set ts=2 sts=2 sw=2 et endofline fixendofline spell spl=en : -->
