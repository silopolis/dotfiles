# the integration ref is origin/main whatever the project settings say: scm_integration_ref prints it and returns at once
/^scm_integration_ref()/a\
  printf 'origin/main'; return 0
