# the removal hooks get WT_FORCE=1 whether or not the removal is forced: scm_removal_env adds it without the condition
s/\[\[ -z \${11:-} \]\] || //
