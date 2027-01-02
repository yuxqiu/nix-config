# git wip push|pull [HOST:DIR]: push the current branch to, or pull it back
# from, a private `<name>-wip` GitHub repo, or HOST:DIR/<name>.git over SSH
# (DIR as in scp, relative to the home directory there). A push creates the
# repo if it is missing. The clone keeps no remote for it, so the wip copy
# stays out of `git fetch --all`, `git branch -a` and `git log --all`.

usage() {
  echo "usage: git wip push|pull [HOST:DIR]"
}

# `git wip __complete WORD...`: WORD... are the words after `wip`, the last one
# being typed (possibly empty). Prints one candidate per line as value TAB
# description; a line `@hosts` asks the shell to add its ssh hosts, each
# followed by a colon.
complete_words() {
  case $# in
    1)
      printf '%s\t%s\n' \
        push "push the current branch to its wip repo" \
        pull "pull the current branch back from its wip repo"
      ;;
    2)
      # DIR is on HOST, and completion makes no connection.
      if [[ ($1 == push || $1 == pull) && $2 != *:* ]]; then echo @hosts; fi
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
# The colon after HOST; an IPv6 address has its own inside brackets.
if [[ $# -eq 1 && ! $1 =~ ^(([^:@]*@)?\[[^]]+\]|[^:]+):(.*)$ ]]; then
  echo "git wip: '$1' names no directory on the host" >&2
  usage >&2
  exit 2
fi

branch=$(git symbolic-ref --quiet --short HEAD) || {
  echo "git wip: HEAD is detached; switch to a branch first" >&2
  exit 1
}

if origin=$(git remote get-url origin 2>/dev/null); then
  name=$(basename "$origin" .git)
else
  origin=$(git rev-parse --show-toplevel)
  name=$(basename "$origin")
fi
# Each wip repo records its source, so a same-named repo from another project
# is never pushed into or pulled from.
desc="wip of $origin"

if [[ $# -eq 0 ]]; then
  repo="$(gh api user --jq .login)/$name-wip"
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
  serve=()
else
  host=${BASH_REMATCH[1]}
  dir=${BASH_REMATCH[3]}
  path=${dir:+${dir%/}/}$name.git
  # git quotes the path for the remote shell, which then does not expand `~`.
  path=${path#\~/}
  if [[ $path == \~* ]]; then
    echo "git wip: '$1': give another user's directory as an absolute path" >&2
    exit 2
  fi
  url="$host:$path"
  # git runs this on HOST with the path as its argument, so the check, the
  # creation and the transfer share one connection. stdout is git's protocol.
  if [[ $action == push ]]; then
    option=--receive-pack
    service=receive-pack
    when_missing="{ git init -q --bare \"\$1\" >&2 && printf %s ${desc@Q} >\"\$1/description\"; }"
  else
    option=--upload-pack
    service=upload-pack
    missing="git wip: no repo $url to pull from"
    when_missing="{ echo ${missing@Q} >&2; false; }"
  fi
  other="git wip: $url exists but is not the wip repo of $origin"
  serve=("$option=wip() { [ -d \"\$1\" ] || $when_missing || exit 1; [ \"\$(cat \"\$1/description\")\" = ${desc@Q} ] || { echo ${other@Q} >&2; exit 1; }; git $service \"\$1\"; }; wip")
fi

# The wip repo carries no tags, in either direction.
case $action in
  push) git push --no-follow-tags "${serve[@]}" "$url" "$branch" ;;
  pull) git pull --no-tags "${serve[@]}" "$url" "$branch" ;;
esac
