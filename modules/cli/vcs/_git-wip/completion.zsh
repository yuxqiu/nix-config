#compdef git-wip
#description push or pull the current branch to a private wip repo
# zsh completion for `git wip` (zsh's _git loads _git-* files from fpath): the
# candidates come from `git-wip __complete` (git-wip.sh); this only hands them
# to zsh, adding ssh hosts, each with a colon, where it asks for them.

local -a lines candidates
local line ret=1 hosts=0
lines=("${(@f)$(git-wip __complete "${(@)words[2,CURRENT]}" 2>/dev/null)}")
for line in $lines; do
  [[ -n $line ]] || continue
  if [[ $line == @hosts ]]; then
    hosts=1
    continue
  fi
  # _describe reads value:description; a colon in the value is escaped.
  candidates+=("${${line%%$'\t'*}//:/\\:}:${line#*$'\t'}")
done
(( $#candidates )) && _describe -t wip-remotes 'wip remote' candidates && ret=0
if (( hosts )); then
  # A typed user@ stays; the host after it is completed.
  compset -P '*@'
  _hosts -S : && ret=0
fi
return ret
