# git wip push|pull [HOST]: push the current branch to, or pull it back from,
# a private `<name>-wip` GitHub repo (remote `wip`), or HOST:wip/<name>.git
# over SSH (remote `wip-HOST`). The first push creates the repo and the remote;
# a pull adds the remote for a repo that already exists.

usage() {
  echo "usage: git wip push|pull [HOST]"
}

# `git wip __complete WORD...`: WORD... are the words after `wip`, the last one
# being typed (possibly empty). Prints one candidate per line as value TAB
# description; a line `@hosts` asks the shell to add its ssh hosts.
complete_words() {
  case $# in
    1)
      printf '%s\t%s\n' \
        push "push the current branch to its wip repo" \
        pull "pull the current branch back from its wip repo"
      ;;
    2)
      [[ $1 == push || $1 == pull ]] || return 0
      local key remote
      while read -r key; do
        remote=${key#remote.}
        remote=${remote%.url}
        printf '%s\t%s\n' "${remote#wip-}" "remote $remote"
      done < <(git config --name-only --get-regexp '^remote\.wip-.*\.url$' 2>/dev/null)
      echo @hosts
      ;;
  esac
}

case ${1-} in
  __complete)
    shift
    complete_words "$@"
    exit 0
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  push | pull)
    action=$1
    shift
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac
if [[ $# -gt 1 ]]; then
  usage >&2
  exit 2
fi
host=${1:-}
remote=wip${host:+-$host}

branch=$(git symbolic-ref --quiet --short HEAD) || {
  echo "git wip: HEAD is detached; switch to a branch first" >&2
  exit 1
}

if ! git remote get-url "$remote" >/dev/null 2>&1; then
  if origin=$(git remote get-url origin 2>/dev/null); then
    name=$(basename "$origin" .git)
  else
    origin=$(git rev-parse --show-toplevel)
    name=$(basename "$origin")
  fi
  # Each wip repo records its source, so a same-named repo from another
  # project is never pushed into or pulled from.
  desc="wip of $origin"

  if [[ -z $host ]]; then
    login=$(gh api user --jq .login)
    repo="$login/$name-wip"
    if existing=$(gh repo view "$repo" --json description --jq .description 2>/dev/null); then
      [[ $existing == "$desc" ]] || {
        echo "git wip: $repo exists but is not the wip repo of $origin" >&2
        exit 1
      }
    elif [[ $action == push ]]; then
      gh repo create "$repo" --private --description "$desc" >/dev/null
    else
      echo "git wip: no repo $repo to pull from" >&2
      exit 1
    fi
    url="git@github.com:$repo.git"
  else
    path="wip/$name.git"
    quoted_path=$(printf %q "$path")
    quoted_desc=$(printf %q "$desc")
    # The remote shell prints the repo's description, or nothing when there
    # is no repo; a push creates it first.
    if [[ $action == push ]]; then
      when_missing="git init -q --bare $quoted_path && printf %s $quoted_desc >$quoted_path/description && printf %s $quoted_desc"
    else
      when_missing=true
    fi
    # shellcheck disable=SC2029 # expanded locally on purpose
    existing=$(ssh "$host" "if [ -d $quoted_path ]; then cat $quoted_path/description; else $when_missing; fi")
    if [[ -z $existing ]]; then
      echo "git wip: no repo $host:$path to pull from" >&2
      exit 1
    fi
    [[ $existing == "$desc" ]] || {
      echo "git wip: $host:$path exists but is not the wip repo of $origin" >&2
      exit 1
    }
    url="$host:$path"
  fi

  # The remote gets a URL and no fetch refspec, so pushes and pulls create
  # no $remote/<branch> refs: the wip copy stays out of `git log`, `git
  # branch -a` and `git switch`'s remote branch lookup. `git pull` reads
  # it through FETCH_HEAD.
  git config "remote.$remote.url" "$url"
  # The wip remote carries no tags, so fetch.pruneTags would delete every
  # local tag on a fetch from it. It is only used explicitly, so plain
  # `git fetch` (fetch.all) skips it.
  git config "remote.$remote.pruneTags" false
  git config "remote.$remote.skipFetchAll" true
  # On a TTY, gh refuses to choose between two GitHub remotes.
  if [[ -z $host ]] && origin_url=$(git remote get-url origin 2>/dev/null) &&
    [[ $origin_url == *github.com* ]] &&
    ! git config --get-regexp '^remote\..*\.gh-resolved$' >/dev/null; then
    git config remote.origin.gh-resolved base
  fi
fi

# The wip repo carries no tags, in either direction.
case $action in
  push) git push --no-follow-tags "$remote" "$branch" ;;
  pull) git pull --no-tags "$remote" "$branch" ;;
esac
