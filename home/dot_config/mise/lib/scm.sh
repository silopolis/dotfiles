# shellcheck shell=bash
# Shared helpers of the global scm:worktree:* and agent:dispatch mise tasks.
# Sourced, never executed. Generic: nothing here is specific to one repository.

scm_die() { echo "error: $*" >&2; exit 1; }
scm_warn() { echo "warning: $*" >&2; }
scm_info() { echo "$*" >&2; }

# Directory the task was started from (mise sets MISE_ORIGINAL_CWD).
scm_origin_dir() { printf '%s' "${MISE_ORIGINAL_CWD:-$PWD}"; }

# Common git dir of the repository containing $1.
scm_common_dir() {
  git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null
}

# Main checkout of the repository containing $1 (even when $1 is a worktree).
scm_main_checkout() {
  local common
  common=$(scm_common_dir "$1") || return 1
  dirname "$common"
}

# True when the project at $1 defines the mise task $2.
scm_has_task() {
  mise -C "$1" tasks ls --json 2>/dev/null | jq -e --arg t "$2" 'any(.[]; .name == $t)' >/dev/null 2>&1
}

# True when the mise config of the directory $1 is trusted.
scm_trusted() {
  mise -C "$1" trust --show 2>&1 | grep -q ': trusted$'
}

# Dies when the mise config of $1 exists but is untrusted: `mise tasks ls` and
# `mise vars` fail on it, so project hooks and settings would be skipped silently.
# (`mise run` itself trusts the config of the directory it runs in.)
scm_require_trusted() { # dir reason
  if mise -C "$1" trust --show 2>&1 | grep -q ': untrusted$'; then
    scm_die "the mise config of $1 is not trusted, $2. Review it, then run: mise trust '$1'"
  fi
}

# Value of the mise var $2 for the project at $1 (empty when unset).
scm_var() {
  mise -C "$1" vars --json 2>/dev/null | jq -r --arg k "$2" '.[$k] // empty' 2>/dev/null || true
}

# True when $1 is a valid short branch name: `git check-ref-format --branch` (which refuses a
# leading dash and would expand @{-1}) and the refs/heads/ form (which refuses @{ anywhere).
scm_valid_branch_name() {
  git check-ref-format --branch "$1" >/dev/null 2>&1 && git check-ref-format "refs/heads/$1" >/dev/null 2>&1
}

# The integration branch of the project at $1, the branch that task branches merge into: the
# mise var scm_integration_branch (a project value wins over a global one), default main.
# A value that is not a valid branch name is refused (status 1, naming the variable). The
# message goes to standard error, so a caller in $(...) still shows it: `ref=$(...) || exit 1`.
scm_integration_branch() { # main
  local branch
  branch=$(scm_var "$1" scm_integration_branch)
  branch=${branch:-main}
  if ! scm_valid_branch_name "$branch"; then
    echo "error: the mise var scm_integration_branch is '$branch', which is not a valid branch name" >&2
    return 1
  fi
  printf '%s' "$branch"
}

# Status 0 when the integration branch is merged and read locally, to be pushed later: the
# mise var scm_integration_local is true or 1; anything else, or unset, means origin/<branch>.
scm_integration_local() { # main
  case $(scm_var "$1" scm_integration_local) in
    true | 1) return 0 ;;
  esac
  return 1
}

# The integration ref of the project at $1: origin/<branch>, or <branch> when it is local.
# Status 1 (and a message) when the branch name is invalid.
scm_integration_ref() { # main
  local branch
  branch=$(scm_integration_branch "$1") || return 1
  if scm_integration_local "$1"; then
    printf '%s' "$branch"
  else
    printf 'origin/%s' "$branch"
  fi
}

# Repository name from the origin URL of $1 (empty without origin).
scm_repo_name() {
  local url name
  url=$(git -C "$1" remote get-url origin 2>/dev/null) || return 0
  name=${url%/}
  name=${name##*[/:]}
  printf '%s' "${name%.git}"
}

# Worktree name prefix. Chain: flag ($2), WORKTREES_PREFIX, project/global var
# scm_worktrees_prefix, then "{repo}". {repo} is the origin repository name
# (else the checkout directory), {dir} the checkout directory name.
scm_prefix() {
  local main=$1 flag=${2:-} pattern repo dir
  pattern=${flag:-${WORKTREES_PREFIX:-}}
  [[ -n $pattern ]] || pattern=$(scm_var "$main" scm_worktrees_prefix)
  [[ -n $pattern ]] || pattern='{repo}'
  dir=$(basename "$main")
  repo=$(scm_repo_name "$main")
  pattern=${pattern//\{repo\}/${repo:-$dir}}
  printf '%s' "${pattern//\{dir\}/$dir}"
}

scm_worktrees_root() {
  local root=${WORKTREES_ROOT:-$HOME/Work/trees}
  printf '%s' "${root/#\~/$HOME}"
}

# File where scm:worktree:new stores the herdr tab id (inside the worktree's git admin dir).
scm_tab_file() {
  local gitdir
  gitdir=$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null) || return 1
  printf '%s/herdr-tab' "$gitdir"
}

# File where scm:worktree:new stores the commit the branch starts from (same directory).
scm_base_file() {
  local gitdir
  gitdir=$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null) || return 1
  printf '%s/scm-base' "$gitdir"
}

# Commit the branch $3 of the worktree $2 (repository $1) started from: the scm-base file,
# else the creation entry of the branch reflog (reflog entries expire, 90 days by default).
# Fails when neither is there.
scm_branch_base() { # main path branch
  local main=$1 path=$2 branch=$3 file line
  file=$(scm_base_file "$path") || file=''
  if [[ -n $file && -s $file ]]; then
    head -n 1 "$file"
    return 0
  fi
  line=$(git -C "$main" reflog show --format='%H %gs' "refs/heads/$branch" -- 2>/dev/null | tail -n 1)
  [[ $line == *' branch: Created from '* ]] || return 1
  printf '%s\n' "${line%% *}"
}

# Whether the branch $3 of the worktree $2 (repository $1) has commits of its own since
# its start. Status 0: yes; 1: no; 2: unknown (no start commit on record).
scm_own_commits() { # main path branch
  local base count
  base=$(scm_branch_base "$1" "$2" "$3") || return 2
  count=$(git -C "$1" rev-list --count "$base..refs/heads/$3" 2>/dev/null) || return 2
  ((count > 0)) || return 1
}

# Whether the branch $2 of the repository $1 is merged; prints the proof. Proofs, in order:
# its tip is an ancestor of the integration ref (scm_integration_ref) or of one of the extra
# refs, and the proof names the ref that matched (in origin/dev, in dev, in HEAD); else GitHub
# has a merged pull request from that branch into the integration branch whose head commit is
# the local tip (squash and rebase merges). The tip must match, so commits added after the
# merge keep the branch, and a pull request from a fork that reuses the branch name does not
# count. A bad integration setting is status 1 with its message: callers check it first
# (`scm_integration_ref "$main" >/dev/null || exit 1`), since $(...) hides an exit.
# Status 0: merged; 1: not merged; 2: not merged by git, and the pull request lookup was not
# available (gh missing, offline, not logged in, not a GitHub repository).
scm_merged() { # main branch [extra-ref...]
  local main=$1 branch=$2 tip ref prs number integration ibranch
  shift 2
  integration=$(scm_integration_ref "$main") || return 1
  ibranch=$(scm_integration_branch "$main") || return 1
  tip=$(git -C "$main" rev-parse --verify --quiet "refs/heads/$branch^{commit}") || return 1
  for ref in "$integration" "$@"; do
    git -C "$main" rev-parse --verify --quiet "$ref^{commit}" >/dev/null || continue
    if git -C "$main" merge-base --is-ancestor "$tip" "$ref"; then
      printf 'in %s\n' "$ref"
      return 0
    fi
  done
  command -v gh >/dev/null 2>&1 || return 2
  prs=$(cd "$main" && timeout 15 gh pr list --head "$branch" --base "$ibranch" --state merged \
    --json number,headRefOid </dev/null 2>/dev/null) || return 2
  number=$(jq -r --arg tip "$tip" 'first(.[] | select(.headRefOid == $tip) | .number) // empty' \
    <<<"$prs" 2>/dev/null) || return 2
  [[ -n $number ]] || return 1
  printf 'pull request #%s\n' "$number"
}

# Suffix for a refusal after scm_merged returned status $1.
scm_merged_hint() {
  [[ $1 == 2 ]] && printf ' (the pull request lookup was not available)'
  return 0
}

# Name under which the merged branch $2 of the repository $1 is kept, from the pattern $3:
# {branch} is the branch (feat/x) and {stem} the part after its first slash, slashes turned
# into dashes (x), as in the worktree name. Prints the name (status 0). Status 1 and the
# conflict on standard error when the name cannot be created: a placeholder that is neither
# of the two is left over, it is not a valid branch name, a branch of that name exists, a
# branch holds one of its directory parts (merged blocks merged/x), or branches exist below
# it (merged/x blocks merged). Nothing is created here.
scm_kept_branch_name() { # main branch pattern
  local main=$1 branch=$2 name stem parent
  stem=${branch#*/}
  stem=${stem//\//-}
  # The replacements are quoted: with bash 5.2 and later an unquoted ampersand in a replacement is the
  # matched text (patsub_replacement), and git accepts an ampersand in a branch name.
  name=${3//\{branch\}/"$branch"}
  name=${name//\{stem\}/"$stem"}
  if [[ $name == *[{}]* ]]; then
    echo "'$name' holds a placeholder that is neither {branch} nor {stem}" >&2
    return 1
  fi
  if ! scm_valid_branch_name "$name"; then
    echo "'$name' is not a valid branch name" >&2
    return 1
  fi
  if git -C "$main" show-ref --verify --quiet "refs/heads/$name"; then
    echo "a branch named '$name' already exists" >&2
    return 1
  fi
  parent=$name
  while [[ $parent == */* ]]; do
    parent=${parent%/*}
    if git -C "$main" show-ref --verify --quiet "refs/heads/$parent"; then
      echo "'$name' cannot be a branch: '$parent' is a branch, not a directory of branch names" >&2
      return 1
    fi
  done
  if [[ -n $(git -C "$main" for-each-ref --count=1 --format=x "refs/heads/$name") ]]; then
    echo "'$name' cannot be a branch: branches exist under '$name/'" >&2
    return 1
  fi
  printf '%s' "$name"
}

# Run the project hook task $2 (if the project at $1 defines it) with the
# remaining arguments as VAR=value environment entries. Returns the task's status.
# WT_FORCE is removed from the inherited environment first: only a forced removal sets it
# (scm_removal_env), so a caller's own WT_FORCE never reaches a hook.
scm_run_hook() {
  local dir=$1 task=$2
  shift 2
  scm_has_task "$dir" "$task" || return 0
  env -u WT_FORCE "$@" mise -C "$dir" run "$task" >&2
}

# Build in the array named $1 the environment of the removal hooks pre-remove and post-remove,
# as VAR=value entries for scm_run_hook: WT_PATH, WT_BRANCH, WT_NAME, WT_STEM, WT_REPO,
# WT_REASON (rm or done), WT_TAB, WT_WORKSPACE and WT_AGENT, and WT_FORCE=1 only when $11 is
# not empty (a forced removal). WT_ENV_FILE is not one of them: nothing writes it at removal.
scm_removal_env() { # array path branch name stem repo reason tab workspace agent force
  local -n _scm_env=$1
  _scm_env=("WT_PATH=$2" "WT_BRANCH=$3" "WT_NAME=$4" "WT_STEM=$5" "WT_REPO=$6" "WT_REASON=$7"
    "WT_TAB=$8" "WT_WORKSPACE=$9" "WT_AGENT=${10}")
  [[ -z ${11:-} ]] || _scm_env+=("WT_FORCE=1")
}

# Report the core.worktree incident on the checkout $1 (value $2) and exit with status 3.
# Never unsets the value: the cause is not established, so it is evidence (see the git
# hygiene incident noted in the roadmap).
scm_report_incident() { # main value
  local main=$1 value=$2
  {
    echo "INCIDENT: core.worktree is set on the source checkout $main"
    echo "  value: $value"
    echo "  It was NOT unset: inspect it with"
    echo "    git config --show-origin --file '$main/.git/config' --get core.worktree"
  } >&2
  scm_run_hook "$main" scm:worktree:hook:incident \
    "WT_INCIDENT=core.worktree" "WT_INCIDENT_VALUE=$value" "WT_SOURCE=$main" || true
  if [[ ${HERDR_ENV:-} == 1 ]]; then
    herdr notification show "INCIDENT: core.worktree" --body "set on $main" --sound request >/dev/null 2>&1 || true
  fi
  exit 3
}

# Fail (status 3) when the source checkout has a core.worktree setting.
scm_check_source() { # main
  local value
  value=$(git config --file "$(scm_common_dir "$1")/config" --get core.worktree 2>/dev/null || true)
  [[ -z $value ]] || scm_report_incident "$1" "$value"
}

# Main checkout of the repository containing $1, after the integrity check. A bad
# core.worktree makes git itself fail in the checkout, so when git cannot run, the
# nearest .git/config is read directly before giving up.
scm_preflight() { # dir
  local dir=$1 main d value
  if main=$(scm_main_checkout "$dir"); then
    scm_check_source "$main"
    printf '%s' "$main"
    return 0
  fi
  d=$(cd "$dir" 2>/dev/null && pwd -P) || scm_die "$dir does not exist"
  while [[ $d != / ]]; do
    if [[ -f $d/.git/config ]]; then
      value=$(git config --file "$d/.git/config" --get core.worktree 2>/dev/null || true)
      [[ -z $value ]] || scm_report_incident "$d" "$value"
      break
    fi
    d=$(dirname "$d")
  done
  scm_die "$dir is not inside a working git repository"
}

# Resolve a worktree from a stem, name, branch or path. Prints "path<TAB>branch".
# Never matches the main checkout.
scm_find_worktree() {
  local main=$1 target=$2 path branch line found=() key
  target=${target%/}
  while IFS= read -r line; do
    case $line in
      "worktree "*) path=${line#worktree }; branch='' ;;
      "branch "*) branch=${line#branch refs/heads/} ;;
      "")
        if [[ -n ${path:-} && $path != "$main" ]]; then
          key=$(basename "$path")
          if [[ $path == "$target" || $key == "$target" || $key == *"-$target" \
                || ${branch:-} == "$target" || ${branch:-} == */"$target" ]]; then
            found+=("$path"$'\t'"${branch:-}")
          fi
        fi
        path=''
        ;;
    esac
  done < <(git -C "$main" worktree list --porcelain; echo)
  if ((${#found[@]} == 0)); then
    return 1
  elif ((${#found[@]} > 1)); then
    scm_warn "'$target' is ambiguous:"
    printf '  %s\n' "${found[@]%%$'\t'*}" >&2
    return 2
  fi
  printf '%s\n' "${found[0]}"
}

# Start a herdr agent in a freshly created pane. A new tab's shell needs a moment before
# herdr accepts the start ("agent_pane_busy: not an available shell"), so retry that
# error for up to about 20 seconds; any other error is final.
scm_start_agent() { # name kind pane [agent args...]
  local name=$1 kind=$2 pane=$3 out i
  shift 3
  local args=()
  (($#)) && args=(-- "$@")
  for ((i = 0; i < 40; i++)); do
    if out=$(herdr agent start "$name" --kind "$kind" --pane "$pane" "${args[@]}" 2>&1); then
      return 0
    fi
    [[ $out == *agent_pane_busy* ]] || break
    sleep 0.5
  done
  printf '%s\n' "$out" >&2
  return 1
}

# Send the first prompt to a freshly started agent and check that it was taken up.
# A prompt sent while the TUI is still starting is lost although herdr reports success, so
# submit with --wait --until working (herdr answers agent_prompt_stalled when the agent
# never starts working) and retry. An agent that answers in under a second without
# being seen working would get the prompt twice; a first prompt is a brief, so it works.
scm_prompt_agent() { # name text
  local name=$1 text=$2 out i
  for ((i = 0; i < 6; i++)); do
    if out=$(herdr agent prompt "$name" "$text" --wait --until working --timeout 20000 2>&1); then
      return 0
    fi
    [[ $out == *agent_prompt_stalled* || $out == *timeout* ]] || break
    sleep 2
  done
  printf '%s\n' "$out" >&2
  return 1
}

# Workspace id for a label or id ($1), via herdr.
scm_workspace_id() {
  local want=$1 ids
  ids=$(herdr workspace list 2>/dev/null | jq -r --arg w "$want" \
    '.result.workspaces[] | select(.workspace_id == $w or .label == $w) | .workspace_id') || return 1
  [[ -n $ids && $(wc -l <<<"$ids") -eq 1 ]] || return 1
  printf '%s' "$ids"
}

# Status 0 when herdr resolves on PATH: the tasks call it by name, and never through HERDR_ENV or
# HERDR_BIN_PATH. A herdr that is installed but not answering shows at the first call.
scm_herdr_available() {
  command -v herdr >/dev/null 2>&1
}

# The primary workspace of the repository whose main checkout is $1: the source workspace of
# `herdr worktree list --cwd`, the one whose pane sits in the main checkout. Prints its id. Status 1
# and an `error:` line when there is none, or when herdr fails, prints nothing or prints what is not
# JSON: all of these count as "no primary workspace" (an unmeasured answer is no reason to guess).
# Read only: it never makes a workspace, and never lets herdr make a source workspace of its own.
scm_primary_workspace() { # main
  local main=$1 out id
  if ! out=$(herdr worktree list --cwd "$main" 2>/dev/null) || [[ -z $out ]]; then
    echo "error: herdr did not answer a worktree list of $main, so its primary workspace is unknown" >&2
    return 1
  fi
  if ! id=$(jq -r '.result.source.source_workspace_id | select(type == "string" and length > 0)' <<<"$out" 2>/dev/null); then
    echo "error: herdr's worktree list of $main could not be read, so its primary workspace is unknown" >&2
    return 1
  fi
  if [[ -z $id ]]; then
    echo "error: herdr has no workspace open on the main checkout $main; open one whose pane sits in $main, then retry" >&2
    return 1
  fi
  printf '%s' "$id"
}

# The workspace open on the worktree at $2 (repository $1), from `herdr worktree list`: its
# `open_workspace_id`. The path is matched as given and in its physical form, so a link in the path
# does not hide the workspace. Prints the id (status 0). Status 1 and nothing printed when herdr
# answered and no workspace is open there; status 2 and an `error:` line when herdr failed, printed
# nothing or printed what is not a worktree list (a lookup that failed is not an empty one: a caller
# that closes by it must treat the two differently).
scm_worktree_workspace() { # main path
  local main=$1 path=${2%/} phys out id
  phys=$(cd -P -- "$path" 2>/dev/null && pwd -P) || phys=$path
  if ! out=$(herdr worktree list --cwd "$main" 2>/dev/null) || [[ -z $out ]] \
    || ! id=$(jq -r --arg a "$path" --arg b "$phys" '
        (.result.worktrees | arrays) // error("no worktree list")
        | map(select(.path == $a or .path == $b)) | .[0].open_workspace_id
        | select(type == "string" and length > 0)' <<<"$out" 2>/dev/null); then
    echo "error: herdr could not tell which workspace is open on $path" >&2
    return 2
  fi
  [[ -n $id ]] || return 1
  printf '%s' "$id"
}

# The live herdr agents whose working directory, or foreground working directory, is the path $1 or
# below it. Prints one line per agent, fields separated by a tab: name (the pane id when the agent
# has none), pane, tab, workspace and status. A path that only shares a prefix (<path>-other) is not
# below it. Status 0 with nothing printed when there is none; status 1 and an `error:` line when
# herdr failed, printed nothing or printed what is not an agent list (never read that as "no agent");
# status 2 for an empty path. An agent started outside herdr is not seen.
scm_agents_in() { # path
  local path=${1%/} phys out
  if [[ -z $path ]]; then
    echo "error: scm_agents_in needs a path" >&2
    return 2
  fi
  phys=$(cd -P -- "$path" 2>/dev/null && pwd -P) || phys=$path
  if ! out=$(herdr agent list 2>/dev/null) || [[ -z $out ]]; then
    echo "error: herdr could not list its agents, so the agents in $path are unknown" >&2
    return 1
  fi
  jq -r --arg a "$path" --arg b "$phys" '
    def below($p): . == $p or startswith($p + "/");
    (.result.agents | arrays) // error("no agent list")
    | .[] | select(type == "object")
    | select(((.cwd // "") | below($a) or below($b)) or ((.foreground_cwd // "") | below($a) or below($b)))
    | [(if (.name // "") == "" then (.pane_id // "") else .name end),
       (.pane_id // ""), (.tab_id // ""), (.workspace_id // ""), (.agent_status // "unknown")] | @tsv' \
    <<<"$out" 2>/dev/null || {
    echo "error: herdr's agent list could not be read, so the agents in $path are unknown" >&2
    return 1
  }
}

# Whether a live herdr agent holds the name $1, from `herdr agent get`. Status 0: one does. Status 1:
# none does, and only the error code agent_not_found says so. Status 2 and an `error:` line when herdr
# failed with another error, printed nothing or printed what is not an agent: the name may be taken
# or free, and a caller that is about to make something must not guess.
scm_agent_taken() { # name
  local name=$1 out code
  if out=$(herdr agent get "$name" 2>&1); then
    if jq -e --arg n "$name" '.result.agent.name == $n' >/dev/null 2>&1 <<<"$out"; then
      return 0
    fi
    echo "error: herdr's answer about an agent named '$name' could not be read, so it is not known whether the name is free" >&2
    return 2
  fi
  code=$(jq -r '.error.code // empty' <<<"$out" 2>/dev/null) || code=''
  [[ $code != agent_not_found ]] || return 1
  echo "error: herdr could not tell whether an agent named '$name' exists${out:+ ($out)}" >&2
  return 2
}

# File where scm:worktree:new records the worker it made (inside the worktree's git admin dir).
scm_worker_file() { # path
  local gitdir
  gitdir=$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null) || return 1
  printf '%s/herdr-worker' "$gitdir"
}

# The record is one line per key, `key=value`, a key being [a-z][a-z0-9_]*. In a value a backslash is
# written `\\` and a newline `\n`; everything else is written as it is. The file is read line by line
# and never sourced or evaluated, so a quote, a dollar or a backtick in a value is only text.
_scm_worker_encode() { # text
  local s=$1 out='' c i bs=$'\\'
  for ((i = 0; i < ${#s}; i++)); do
    c=${s:i:1}
    case $c in
      "$bs") out+="$bs$bs" ;;
      $'\n') out+="${bs}n" ;;
      *) out+=$c ;;
    esac
  done
  printf '%s' "$out"
}

_scm_worker_decode() { # text
  local s=$1 out='' c i bs=$'\\'
  for ((i = 0; i < ${#s}; i++)); do
    c=${s:i:1}
    if [[ $c == "$bs" ]]; then
      case ${s:i+1:1} in
        "$bs")
          out+=$bs
          i=$((i + 1))
          ;;
        n)
          out+=$'\n'
          i=$((i + 1))
          ;;
        *) out+=$bs ;;
      esac
    else
      out+=$c
    fi
  done
  printf '%s' "$out"
}

# Write the record of the worker of the worktree $1: the keys given as key=value arguments, in that
# order, replacing the file whole (written aside, then moved). A key that is not [a-z][a-z0-9_]* or an
# argument with no equals sign is refused (status 2) before anything is written; status 1 and an
# `error:` line when $1 is not a git worktree or the file cannot be written.
scm_worker_write() { # path key=value...
  local path=$1 file tmp kv
  shift
  file=$(scm_worker_file "$path") || {
    echo "error: $path is not a git worktree, so no worker record can be written there" >&2
    return 1
  }
  for kv in "$@"; do
    if [[ $kv != *=* || ! ${kv%%=*} =~ ^[a-z][a-z0-9_]*$ ]]; then
      echo "error: scm_worker_write: '$kv' is not key=value with a key of [a-z][a-z0-9_]*" >&2
      return 2
    fi
  done
  tmp=$file.tmp.$$
  if ! {
    for kv in "$@"; do
      printf '%s=%s\n' "${kv%%=*}" "$(_scm_worker_encode "${kv#*=}")"
    done
  } >"$tmp" || ! mv -f -- "$tmp" "$file"; then
    rm -f -- "$tmp"
    echo "error: could not write $file" >&2
    return 1
  fi
}

# Print the value of the key $2 in the record of the worker of the worktree $1, as it was given to
# scm_worker_write (no newline added: a command substitution drops the trailing newlines of a value,
# so a caller that must keep them reads into a file, or adds a character and cuts it). Status 1 and
# nothing printed when there is no record, no such key or $1 is not a worktree; an empty value is
# status 0. The last line of a key wins, and a line with no equals sign is ignored.
scm_worker_get() { # path key
  local file line hit=1 value=''
  file=$(scm_worker_file "$1") || return 1
  [[ -f $file ]] || return 1
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line == *=* ]] || continue
    if [[ ${line%%=*} == "$2" ]]; then
      value=${line#*=}
      hit=0
    fi
  done <"$file"
  ((hit == 0)) || return 1
  _scm_worker_decode "$value"
}

# Expand the placeholders {repo}, {name}, {stem}, {task} and {role} of the pattern $1 with the values
# given as key=value arguments, in one pass over the pattern: a value is never looked at again, so a
# placeholder inside a value stays text, and an ampersand in a value stays an ampersand (the shell's
# own pattern substitution replaces it by the match with bash 5.2 and later). Prints the result
# (status 0). Status 1 and the name of the first placeholder with no value (or an empty one) on
# standard output; status 2 and the name of the first unknown {placeholder}. Braces that do not
# make a {word} are plain text.
scm_expand_pattern() { # pattern key=value...
  local rest=$1 out='' kv name value
  local -A values=()
  local re='^([A-Za-z_][A-Za-z0-9_]*)\}'
  shift
  for kv in "$@"; do
    values[${kv%%=*}]=${kv#*=}
  done
  while [[ $rest == *'{'* ]]; do
    out+=${rest%%\{*}
    rest=${rest#*\{}
    if [[ $rest =~ $re ]]; then
      name=${BASH_REMATCH[1]}
      rest=${rest#"$name}"}
      case $name in
        repo | name | stem | task | role) ;;
        *)
          printf '%s' "$name"
          return 2
          ;;
      esac
      value=${values[$name]-}
      if [[ -z $value ]]; then
        printf '%s' "$name"
        return 1
      fi
      out+=$value
    else
      out+='{'
    fi
  done
  printf '%s' "$out$rest"
}

# Status 0 when $1 is a valid herdr agent name: [a-z][a-z0-9_-]{0,31}.
scm_valid_agent_name() {
  [[ $1 =~ ^[a-z][a-z0-9_-]{0,31}$ ]]
}

# The name of the agent to start. With no pattern ($1 empty) it is derived from the worktree name
# (name=...) as always: lowercased, anything but a-z 0-9 _ - turned into a dash, cut to 32 characters,
# prefixed w- when it starts with a digit. With a pattern it is the expansion (scm_expand_pattern,
# same arguments), lowercased, and it must then be a valid name. Prints the name (status 0). Status 1
# and 2 as scm_expand_pattern (the placeholder's name is printed; with no pattern and no name=, name);
# status 3 and the name that the pattern made when it is not valid.
scm_agent_name() { # pattern key=value...
  local pattern=$1 agent='' rc kv
  shift
  if [[ -z $pattern ]]; then
    for kv in "$@"; do
      [[ $kv != name=* ]] || agent=${kv#name=}
    done
    if [[ -z $agent ]]; then
      printf 'name'
      return 1
    fi
    agent=$(tr '[:upper:]' '[:lower:]' <<<"$agent" | tr -c 'a-z0-9_\n-' '-' | cut -c1-32)
    [[ $agent =~ ^[a-z] ]] || agent="w-$agent"
    printf '%s' "${agent:0:32}"
    return 0
  fi
  agent=$(scm_expand_pattern "$pattern" "$@") || {
    rc=$?
    printf '%s' "$agent"
    return "$rc"
  }
  agent=${agent,,}
  printf '%s' "$agent"
  scm_valid_agent_name "$agent" || return 3
}

# --- Finding a worker again, for rm, done and ls (decision 5 of the change unify-worktree-tasks)
#
# The ids that scm:worktree:new stores (the record herdr-worker, the file herdr-tab) are hints: what rm closes is
# found again in herdr, and a read of herdr that failed is not an empty one. The reads are one snapshot (the four
# lists of herdr, each null in it when that read failed, printed nothing or printed what is not a list), and one jq
# program decides what the worker is from the snapshot, the record and the environment of the running pane, so
# that rm (one worktree) and ls (a whole listing, one snapshot) decide the same way.

# The array of one herdr list: $1 is its key in `.result`, the rest is the herdr command. Prints it (compact);
# status 1 when herdr failed, printed nothing or printed what is not an answer with that array.
_scm_herdr_array() { # key herdr-args...
  local key=$1 out
  shift
  out=$(herdr "$@" 2>/dev/null) || return 1
  [[ -n $out ]] || return 1
  jq -ec --arg k "$key" '.result[$k] | arrays' <<<"$out" 2>/dev/null
}

# {agents, tabs, panes} of the whole herdr session, each null when its read failed.
scm_herdr_global() {
  local agents tabs panes
  agents=$(_scm_herdr_array agents agent list) || agents=null
  tabs=$(_scm_herdr_array tabs tab list) || tabs=null
  panes=$(_scm_herdr_array panes pane list) || panes=null
  # each part is compact JSON or null, so the object is written by hand: a list can be too long for an argument of jq
  printf '{"agents":%s,"tabs":%s,"panes":%s}\n' "$agents" "$tabs" "$panes"
}

# {worktrees, primary} of the repository whose main checkout is $1, from one `herdr worktree list`: the worktrees
# array and the source workspace ("" when herdr answered and there is none), both null when the read failed.
scm_herdr_repo() { # main
  local out
  if out=$(herdr worktree list --cwd "$1" 2>/dev/null) && [[ -n $out ]] \
    && jq -ec '.result.worktrees | arrays' <<<"$out" >/dev/null 2>&1; then
    jq -c '{worktrees: .result.worktrees, primary: (.result.source.source_workspace_id | if type == "string" then . else "" end)}' <<<"$out"
  else
    printf '%s\n' '{"worktrees":null,"primary":null}'
  fi
}

# The snapshot of herdr for the repository whose main checkout is $1: the four reads in one JSON object. A
# herdr that is not on PATH gives four nulls, like one that fails.
scm_worker_snapshot() { # main
  local global repo
  if scm_herdr_available; then
    global=$(scm_herdr_global)
    repo=$(scm_herdr_repo "$1")
  else
    global='{"agents":null,"tabs":null,"panes":null}'
    repo='{"worktrees":null,"primary":null}'
  fi
  jq -sc 'add' <<<"$global"$'\n'"$repo"
}

# The record of the worker of the worktree $1 as a JSON object, or null when there is none.
_scm_worker_record_json() { # path
  local file k v args=()
  file=$(scm_worker_file "$1") || file=''
  if [[ -z $file || ! -f $file ]]; then
    printf null
    return 0
  fi
  for k in agent placement label workspace primary tab; do
    v=$(scm_worker_get "$1" "$k") || v=''
    args+=(--arg "r$k" "$v")
  done
  jq -nc "${args[@]}" '{agent: $ragent, placement: $rplacement, label: $rlabel, workspace: $rworkspace, primary: $rprimary, tab: $rtab}'
}

# The jq program of scm_worker_resolve. Input: the snapshot (a long list does not go through an argument of jq); variables:
# $rec (the record or null),
# $path and $phys (the worktree as given and in its physical form), $stored_tab (the file herdr-tab, may be empty),
# $env_tab, $env_ws and $env_pane (the pane that runs the task: where it started, and its id).
_scm_worker_program() {
  cat <<'JQEOF'
. as $snap
| def below($p): . != null and . != "" and (. == $p or startswith($p + "/"));
def inwt: ((.cwd // "") | (below($path) or below($phys))) or ((.foreground_cwd // "") | (below($path) or below($phys)));
def nonempty: map(select(. != null and . != ""));
def q: if . == "" then "" else " '\(.)'" end;
def panes_in_tab($t): ($snap.panes // []) | map(select(.tab_id == $t) | .pane_id);
def agent_entry: {name: (if (.name // "") == "" then (.pane_id // "") else .name end), pane: (.pane_id // ""), status: (.agent_status // "unknown")};
def tabinfo($id; $how):
  (($snap.tabs // []) | map(select(.tab_id == $id)) | .[0]) as $t
  | if $t == null then {state: "gone", id: $id, how: $how}
    else {state: (if (($snap.panes // []) | map(select(.tab_id == $id)) | (length > 0 and all(inwt))) then "found" else "foreign" end),
          id: $id, how: $how, workspace: ($t.workspace_id // ""), label: ($t.label // "")} end;

$snap.tabs as $tabs
| $snap.panes as $panes
| $snap.agents as $agents
| ($rec != null) as $hasrec
| ($rec.placement // "") as $placement
| ($rec.agent // "") as $aname
| ($rec.primary // "") as $recprim
| (if $stored_tab != "" then $stored_tab else ($rec.tab // "") end) as $hint
| ($snap.worktrees == null and $snap.primary == null and $agents == null and $tabs == null and $panes == null) as $down
# the workspace open on the path now, and the primary workspace of the repository
| (if $snap.worktrees == null then {state: "unknown"}
   else ($snap.worktrees | map(select(.path == $path or .path == $phys)) | .[0].open_workspace_id
         | if type == "string" and length > 0 then {state: "found", id: .} else {state: "none"} end) end) as $ws
| (if $snap.primary == null then {state: "unknown"}
   elif $snap.primary == "" then {state: "none"}
   else {state: "found", id: $snap.primary} end) as $prim
# the agent of the record, by its name: only a readable list that lacks the name says that the name is gone
| (if $aname == "" then {state: "none"}
   elif $agents == null then {state: "unknown", name: $aname}
   else ($agents | map(select(.name == $aname)) | .[0]) as $a
        | if $a == null then {state: "gone", name: $aname}
          else {state: "found", name: $aname, status: ($a.agent_status // "unknown"), pane: ($a.pane_id // ""),
                tab: ($a.tab_id // ""), workspace: ($a.workspace_id // "")} end end) as $agent
# where a worker tab may be: none (no worker tab was made), linked (in the linked workspace, which goes whole),
# main (in the primary workspace), legacy (only the file herdr-tab, made before the record existed)
| (if ($hasrec | not) then (if $stored_tab != "" then "legacy" else "none" end)
   elif $placement == "linked" then "linked"
   elif $placement == "main" then "main"
   elif $placement == "" and $aname == "" and ($rec.tab // "") == "" and $stored_tab == "" then "none"
   elif $placement == "" then "legacy"
   else "other" end) as $mode
# the worker tab: the tab of the agent's name; when the name is gone (a readable list without it) the one tab of
# the primary workspace whose panes are all in the worktree; the stored tab last. Each is checked live.
| (if $mode == "main" and $prim.state == "found" and $panes != null
   then ($panes | map(select(.workspace_id == $prim.id)) | group_by(.tab_id) | map(select(all(inwt)) | .[0].tab_id))
   elif $mode == "main" then null
   else [] end) as $cands
| (if $tabs == null or $panes == null then {state: "unknown"}
   elif $mode == "none" or $mode == "other" then {state: "none"}
   elif $agent.state == "found" then tabinfo($agent.tab; "agent")
   elif $agent.state == "unknown" then {state: "unknown"}
   elif $cands == null then (if $hint != "" then tabinfo($hint; "stored") else {state: "unknown"} end)
   elif ($cands | length) == 1 then tabinfo($cands[0]; "cwd")
   elif ($cands | length) > 1 then {state: "ambiguous", candidates: $cands}
   elif $hint != "" then tabinfo($hint; "stored")
   else {state: "none"} end) as $tab
# the pane that runs the task, looked up live, and the places that hold it
| (if $env_pane == "" or $panes == null then null else ($panes | map(select(.pane_id == $env_pane)) | .[0]) end) as $self
| ([$env_tab, ($self.tab_id // "")] | nonempty) as $ptabs
| ([$env_ws, ($self.workspace_id // ""),
    (if $env_tab == "" or $tabs == null then "" else (($tabs | map(select(.tab_id == $env_tab)) | .[0].workspace_id) // "") end)]
   | nonempty) as $pws
# what is closed: the linked workspace only when a record says the tasks opened it
| (if $ws.state == "found" then
     if ($hasrec | not) then
       {id: "", note: "workspace \($ws.id) is open on \($path) and no record says that the tasks opened it, so it is left open; close it by hand with: herdr workspace close \($ws.id)"}
     elif ($prim.state == "found" and $prim.id == $ws.id) or $ws.id == $recprim then
       {id: "", note: "workspace \($ws.id) is the primary workspace; it is never closed"}
     elif ($pws | any(. == $ws.id)) then
       {id: "", note: "workspace \($ws.id) holds the pane that runs this task, so it is not closed; close it by hand with: herdr workspace close \($ws.id)"}
     else {id: $ws.id, note: null} end
   elif $ws.state == "unknown" and ($hasrec or $stored_tab != "") and ($down | not) then
     {id: "", note: "herdr could not tell which workspace is open on \($path), so no workspace is closed"}
   else {id: "", note: null} end) as $cw
| (if ($mode != "main" and $mode != "legacy") then {id: "", note: null}
   elif $tab.state == "unknown" then
     (if $down then {id: "", note: null} else {id: "", note: "herdr could not tell which tab is the worker tab of \($path), so no tab is closed"} end)
   elif $tab.state == "ambiguous" then
     {id: "", note: "several tabs of the primary workspace hold only panes of \($path) (\($tab.candidates | join(", "))): none is closed; close the right one by hand with: herdr tab close <id>"}
   elif $tab.state == "foreign" then
     {id: "", note: "tab \($tab.id) holds a pane that is not in this worktree, so it is not closed; close it by hand with: herdr tab close \($tab.id)"}
   elif $tab.state != "found" then {id: "", note: null}
   elif $cw.id != "" and $tab.workspace == $cw.id then {id: "", note: null}
   elif ($ptabs | any(. == $tab.id)) then
     {id: "", note: "tab \($tab.id) is the one that runs this task, so it is not closed; close it by hand with: herdr tab close \($tab.id)"}
   elif (($tabs | map(select(.workspace_id == $tab.workspace)) | length) < 2) then
     {id: "", note: "tab \($tab.id) is the only tab of workspace \($tab.workspace), so closing it would close the workspace; it is not closed"}
   else {id: $tab.id, note: null} end) as $ct
| ([(if $cw.id != "" then
       {kind: "workspace", id: $cw.id,
        label: ((($snap.worktrees // []) | map(select(.open_workspace_id == $cw.id)) | .[0].label) // ""),
        tabs: (($tabs // []) | map(select(.workspace_id == $cw.id) | {id: .tab_id, label: (.label // ""), panes: panes_in_tab(.tab_id)})),
        agents: (($agents // []) | map(select(.workspace_id == $cw.id) | agent_entry))}
     else empty end),
    (if $ct.id != "" then
       {kind: "tab", id: $ct.id, label: $tab.label, tabs: [{id: $ct.id, label: $tab.label, panes: panes_in_tab($ct.id)}],
        agents: (($agents // []) | map(select(.tab_id == $ct.id) | agent_entry))}
     else empty end)] | reverse) as $places
| {reached: ($down | not), record: $hasrec, placement: $placement, agent: $agent, workspace: $ws, primary: $prim, tab: $tab,
   close_workspace: $cw.id, close_tab: $ct.id,
   notes: (if $down and ($hasrec or $stored_tab != "")
           then ["herdr cannot be reached (it is not on PATH, or it did not answer), so the herdr places of this worker are not looked up or closed; close them by hand if they are open"]
           else ([$cw.note, $ct.note] | map(select(. != null))) end),
   places: $places,
   blocking: [$places[] | . as $pl | $pl.agents[] | select(.status == "working" or .status == "blocked") | {name, status, place: "\($pl.kind) \($pl.id)"}],
   agents_unknown: ($agents == null and ($places | length) > 0),
   agents_known: ($agents != null),
   tab_agent: (if ($tab.state == "found" or $tab.state == "foreign")
               then (($agents // []) | map(select(.tab_id == $tab.id)) | .[0] | if . == null then null else agent_entry end)
               else null end),
   wt_tab: (if ($tab.state == "found" or $tab.state == "foreign") then $tab.id else $hint end),
   wt_workspace: (if $hasrec and $ws.state == "found" then $ws.id else "" end),
   wt_agent: $aname}
JQEOF
}

# What the worker of the worktree $1 is, decided from the snapshot $2 (scm_worker_snapshot, or the pieces of one
# listing): one JSON object, see the program above for its keys. It reads the record and herdr-tab of the
# worktree and HERDR_PANE_ID, HERDR_TAB_ID and HERDR_WORKSPACE_ID, the pane that runs the task, which are never closed.
scm_worker_resolve() { # path snapshot
  local path=${1%/} snap=$2 phys rec tabfile stored=''
  phys=$(cd -P -- "$path" 2>/dev/null && pwd -P) || phys=$path
  rec=$(_scm_worker_record_json "$path")
  tabfile=$(scm_tab_file "$path" 2>/dev/null) || tabfile=''
  if [[ -n $tabfile && -f $tabfile ]]; then
    IFS= read -r stored <"$tabfile" || true
  fi
  jq -c --argjson rec "$rec" --arg path "$path" --arg phys "$phys" --arg stored_tab "$stored" \
    --arg env_tab "${HERDR_TAB_ID:-}" --arg env_ws "${HERDR_WORKSPACE_ID:-}" --arg env_pane "${HERDR_PANE_ID:-}" \
    "$(_scm_worker_program)" <<<"$snap"
}

# Find the worker of the worktree $3 (repository $2) in herdr and fill the associative array named by $1
# (declare it first: `declare -A worker`). Read only: it never closes anything. Every key is set, empty when it
# has no value:
#   herdr            ok, down (herdr answered nothing) or missing (not on PATH)
#   record           1 when scm:worktree:new recorded a worker here
#   placement        the recorded placement (linked, main, or empty)
#   agent, agent_state, agent_status   the recorded agent name; none, found, gone (a readable list lacks it) or
#                    unknown; its state in herdr
#   workspace_state, workspace         found, none or unknown for the workspace open on the path now; its id
#   tab_state, tab   the worker tab as found: found, foreign (it holds a pane outside the worktree), gone,
#                    ambiguous, none or unknown; its id when it exists
#   close_workspace, close_tab         the ids that rm may close, after every rule (never the primary workspace, a
#                    workspace that no record names, a tab or workspace of the pane that runs the task, a tab that is
#                    not wholly in the worktree, the only tab of a workspace)
#   wt_tab, wt_workspace, wt_agent     what the removal hooks receive
#   agents_unknown   1 when a place is to be closed and herdr could not list its agents
#   blocking         one line per agent that is working or blocked in a place to be closed: name, state, place (tabs)
#   notes            one warning per line: what is not closed, and why
#   json             the whole answer of scm_worker_resolve
scm_worker_find() { # array main path
  local -n _scm_w=$1
  local main=$2 path=$3 snap json k v
  _scm_w=()
  for k in herdr record placement agent agent_state agent_status workspace_state workspace tab_state tab close_workspace \
    close_tab wt_tab wt_workspace wt_agent agents_unknown blocking notes json; do
    _scm_w["$k"]=''
  done
  snap=$(scm_worker_snapshot "$main")
  if ! json=$(scm_worker_resolve "$path" "$snap") || [[ -z $json ]]; then
    _scm_w["notes"]="the herdr places of this worker could not be worked out, so none is closed"
    _scm_w["herdr"]=down
    return 0
  fi
  while IFS=$'\t' read -r k v; do
    [[ -z $k ]] || _scm_w["$k"]=$v
  done < <(jq -r '[
      ["record", (if .record then "1" else "" end)], ["placement", .placement],
      ["agent", (.agent.name // "")], ["agent_state", .agent.state], ["agent_status", (.agent.status // "")],
      ["workspace_state", .workspace.state], ["workspace", (.workspace.id // "")], ["tab_state", .tab.state],
      ["tab", (if (.tab.state == "found" or .tab.state == "foreign") then .tab.id else "" end)],
      ["close_workspace", .close_workspace], ["close_tab", .close_tab], ["wt_tab", .wt_tab],
      ["wt_workspace", .wt_workspace], ["wt_agent", .wt_agent], ["agents_unknown", (if .agents_unknown then "1" else "" end)]
    ] | .[] | @tsv' <<<"$json")
  _scm_w["json"]=$json
  _scm_w["notes"]=$(jq -r '.notes | join("\n")' <<<"$json")
  _scm_w["blocking"]=$(jq -r '.blocking[] | [.name, .status, .place] | @tsv' <<<"$json")
  if ! scm_herdr_available; then
    _scm_w["herdr"]=missing
  elif [[ $(jq -r '.reached' <<<"$json") == true ]]; then
    _scm_w["herdr"]=ok
  else
    _scm_w["herdr"]=down
  fi
}

# Print what each herdr place that rm would close holds, from the answer of scm_worker_find in the array named
# by $1: the workspace with its tabs and panes, the tab with its panes, and the agents with their states. Prints
# nothing when there is no place.
scm_worker_describe() { # array
  local -n _scm_d=$1
  [[ -n ${_scm_d[json]:-} ]] || return 0
  jq -r 'def q: if . == "" then "" else " '"'"'\(.)'"'"'" end;
    .places[]
    | (if .kind == "workspace" then
         "  workspace \(.id)\(.label | q): "
         + (if (.tabs | length) == 0 then "no tab listed"
            else ([.tabs[] | "tab \(.id)\(.label | q) (panes \(.panes | join(", ")))"] | join(", ")) end)
       else "  tab \(.id)\(.label | q): panes \(.tabs[0].panes | join(", "))" end)
      + (if (.agents | length) == 0 then "; no agent"
         else "; agents " + ([.agents[] | "\(.name) (\(.status))"] | join(", ")) end)' <<<"${_scm_d[json]}"
}
