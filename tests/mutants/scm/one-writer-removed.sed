# the one-writer check never runs: the condition that says the target is a linked worktree never holds, so a dispatch into a worktree that already has an agent goes through and creates its tab
s/^if ((\${#gitdirs\[@\]} == 2))/if false \&\& ((${#gitdirs[@]} == 2))/
