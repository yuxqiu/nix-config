# bash completion for `git wip` (git's completion loads completions/git-wip and
# calls _git_wip with its words, cword, cur and __git_cmd_idx): the candidates
# come from `git-wip __complete` (git-wip.sh); this only hands them to bash,
# adding ssh hosts, each with a colon, where it asks for them.
_git_wip() {
  local out candidate
  # No argument is a local file, which bash offers when nothing else matches.
  compopt +o bashdefault +o default
  out=$(git-wip __complete "${words[@]:__git_cmd_idx+1:cword-__git_cmd_idx}" 2>/dev/null) || return
  COMPREPLY=()
  # Not `compgen -W`, which expands $(...) in the candidates.
  while IFS=$'\t' read -r candidate _; do
    [[ -n $candidate && $candidate == "$cur"* ]] && COMPREPLY+=("$candidate")
  done < <(grep -v '^@hosts$' <<<"$out")
  if grep -qx @hosts <<<"$out"; then
    # known_hosts -a: include the Host aliases in ssh config, as ssh's
    # completion does. It does not split off a typed user@ itself: -c gives
    # it the host part and -p puts the user@ back in front.
    local -a hosts=()
    if [[ $cur == *@* ]]; then
      _comp_compgen -v hosts -c "${cur#*@}" known_hosts -a -p "${cur%%@*}@"
    else
      _comp_compgen -v hosts known_hosts -a -- "$cur"
    fi
    COMPREPLY+=("${hosts[@]/%/:}")
    compopt -o nospace
  fi
}
