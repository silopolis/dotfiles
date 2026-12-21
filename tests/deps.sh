#!/usr/bin/env bash
# Fetch the pinned bats helper libraries into tests/.lib (`mise run test:deps`), or seed them from another checkout.
#
#   tests/deps.sh                  fetch what is missing, online
#   tests/deps.sh --from CHECKOUT  copy what CHECKOUT already holds, with no network
#
# tests/deps.txt lists each library with its URL, its tag and the commit the tag resolves to.
# For each line, in both modes:
#   - a library already at its pinned commit is left alone, with no network call.
#
# Fetching (no option), for a library that is not at its pinned commit:
#   - the tag is cloned shallow into a temporary directory below tests/.lib,
#     the commit it resolves to is compared with the pinned one, and only on a match
#     the directory is moved into place;
#   - a failed fetch or a different commit removes the temporary directory and exits 1
#     with one message that names the library, the tag and, for a mismatch, both commits.
#
# Seeding (--from CHECKOUT, which a new worktree's post-create hook calls with the main checkout), for a library
# that is not at its pinned commit:
#   - CHECKOUT/tests/.lib/<name> is copied when it is a directory of its own (not a link) with a git directory of
#     its own (not a file that points elsewhere), at the pinned commit, with a clean work tree (no change, no
#     untracked file, no ignored file);
#   - the copy is made with cp -R into a temporary directory below tests/.lib, so the umask of the caller decides its
#     modes and the source's are not kept; its commit and its work tree are checked again, and only then it is moved
#     into place, replacing a library that was at another commit;
#   - any other library is left, with a line that says why, and `mise run test:deps` fetches it later;
#   - the source is only read (git runs with its optional locks off, so it never refreshes the source's index);
#   - no network call is made: the only git commands are rev-parse and status, and the URLs and tags of deps.txt are
#     checked for their form and used for nothing else;
#   - the output is one line per library (`<name> <tag> <commit>: seeded, already at the pinned commit, or left, <why>`)
#     and, when some were left, a last line that says to run `mise run test:deps`;
#   - it ends with exit 0 whether it seeded some libraries or none, so that a hook that calls it goes on, and with
#     exit 1 on a usage error (`--from` without a directory, with another option or argument, or with something that
#     is not a directory: a directory whose name starts with a dash is written ./-name) or a malformed deps.txt.
#
# The fetch is anonymous: git runs under `env -i` with a scratch home, no system or user
# configuration (so no credential helper and no rewrite rule), no terminal prompt, and none
# of the variables of the calling shell except the proxy and certificate settings that a
# network behind a proxy needs. A token variable of the shell is never sent to a host.
# Everything this script writes sits below tests/.lib, inside the repository.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
lib=$here/.lib
deps=$here/deps.txt

die() {
  printf 'deps.sh: %s\n' "$*" >&2
  exit 1
}

usage() {
  printf 'usage: tests/deps.sh [--from CHECKOUT]\n' >&2
  exit 1
}

# The only arguments: none (fetch), or --from and one directory (seed).
from=''
case ${1:-} in
  '') [ $# -eq 0 ] || usage ;;
  --from)
    [ $# -eq 2 ] && [ -n "$2" ] && [ "${2#-}" = "$2" ] || usage
    [ -d "$2" ] || die "$2 is not a directory"
    from=$(cd -- "$2" && pwd -P)
    ;;
  *) usage ;;
esac

command -v git > /dev/null 2>&1 || die 'git is not installed'
[ -r "$deps" ] || die "cannot read $deps"
mkdir -p -- "$lib"

work=$(mktemp -d "$lib/.tmp.XXXXXX")
cleanup() {
  case $work in
    "$lib"/.tmp.*) rm -rf -- "$work" ;;
  esac
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -m 0700 -- "$work/home"

# The environment of every git call: nothing from the shell but PATH and the network settings.
# GIT_OPTIONAL_LOCKS=0 keeps `git status` from refreshing, so from rewriting, the index of a checkout it only reads.
envargs=(PATH="$PATH" HOME="$work/home" LANG=C GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_TERMINAL_PROMPT=0 GIT_OPTIONAL_LOCKS=0)
for v in http_proxy https_proxy all_proxy no_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY \
  SSL_CERT_FILE SSL_CERT_DIR CURL_CA_BUNDLE GIT_SSL_CAINFO; do
  if [ -n "${!v:-}" ]; then
    envargs+=("$v=${!v}")
  fi
done

clean_git() {
  env -i "${envargs[@]}" git -c credential.helper= "$@" < /dev/null
}

limit=()
if command -v timeout > /dev/null 2>&1; then
  limit=(timeout 180)
fi

# repository_state DIR COMMIT: why the directory DIR is not a library at COMMIT with a clean work tree, or nothing.
repository_state() {
  local dir=$1 pin=$2 have changes
  if [ -L "$dir/.git" ] || [ ! -d "$dir/.git" ]; then
    printf 'it has no git directory of its own'
    return 0
  fi
  have=$(clean_git -C "$dir" rev-parse HEAD 2> /dev/null || true)
  if [ -z "$have" ]; then
    printf 'its repository cannot be read'
  elif [ "$have" != "$pin" ]; then
    printf 'it is at %s, not at the pinned commit' "${have:0:7}"
  elif ! changes=$(clean_git -C "$dir" status --porcelain --ignored 2> /dev/null); then
    printf 'its work tree cannot be read'
  elif [ -n "$changes" ]; then
    printf 'it has local changes'
  fi
}

left_count=0

# seed_library: copy $from/tests/.lib/$name into place when it is at the pinned commit with a clean work tree.
# Prints one line, and counts the library as left when it is.
seed_library() {
  local src=$from/tests/.lib/$name copy=$work/$name why=''
  if [ -L "$src" ]; then
    why="tests/.lib/$name of the source is a link"
  elif [ ! -d "$src" ]; then
    why="the source has no tests/.lib/$name"
  else
    why=$(repository_state "$src" "$commit")
    [ -z "$why" ] || why="tests/.lib/$name of the source: $why"
  fi
  if [ -z "$why" ]; then
    if ! cp -R -- "$src" "$copy"; then
      why='the copy failed'
    elif [ -L "$copy" ] || [ -n "$(repository_state "$copy" "$commit")" ]; then
      why='the copy is not at the pinned commit with a clean work tree'
    fi
  fi
  if [ -n "$why" ]; then
    rm -rf -- "$copy"
    left_count=$((left_count + 1))
    printf '%s %s %s: left, %s\n' "$name" "$tag" "${commit:0:7}" "$why"
    return 0
  fi
  rm -rf -- "${target:?}"
  mv -- "$copy" "$target"
  printf '%s %s %s: seeded from %s\n' "$name" "$tag" "${commit:0:7}" "$src"
}

while read -r name url tag commit extra; do
  case $name in
    '' | '#'*) continue ;;
  esac
  [[ $name =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die "deps.txt: bad library name '$name'"
  [[ $url =~ ^https://[A-Za-z0-9._/-]+$ ]] || die "deps.txt: $name: the URL must be https"
  [[ $tag =~ ^[A-Za-z0-9._-]+$ ]] || die "deps.txt: $name: bad tag"
  [[ $commit =~ ^[0-9a-f]{40}$ ]] || die "deps.txt: $name: the commit must be 40 hexadecimal digits"
  [ -z "$extra" ] || die "deps.txt: $name: more than four fields"

  target=$lib/$name
  if [ -d "$target/.git" ]; then
    have=$(clean_git -C "$target" rev-parse HEAD 2> /dev/null || true)
    if [ "$have" = "$commit" ]; then
      printf '%s %s %s: already at the pinned commit\n' "$name" "$tag" "${commit:0:7}"
      continue
    fi
  fi

  if [ -n "$from" ]; then
    seed_library
    continue
  fi

  if ! "${limit[@]}" env -i "${envargs[@]}" git -c credential.helper= clone --quiet --depth 1 --branch "$tag" -- "$url" "$work/$name" 2> "$work/err"; then
    die "$name $tag is missing and cannot be fetched: run mise run test:deps again online ($(tail -n 1 "$work/err"))"
  fi
  got=$(clean_git -C "$work/$name" rev-parse HEAD)
  if [ "$got" != "$commit" ]; then
    die "$name $tag resolves to $got but tests/deps.txt pins $commit"
  fi
  rm -rf -- "${target:?}"
  mv -- "$work/$name" "$target"
  printf '%s %s %s: fetched\n' "$name" "$tag" "${commit:0:7}"
done < "$deps"

if [ "$left_count" -gt 0 ]; then
  printf 'deps.sh: %d of the libraries were left: run mise run test:deps to fetch them\n' "$left_count"
fi
