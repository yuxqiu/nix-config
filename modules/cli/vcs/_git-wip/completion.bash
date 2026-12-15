# bash completion for `git wip` (git's completion loads completions/git-wip and
# calls _git_wip with its words, cword, cur and __git_cmd_idx): the candidates
# come from `git-wip __complete` (git-wip.sh); this only hands them to bash,
# adding ssh hosts where it asks for them.
_git_wip() {
  local out
  out=$(git-wip __complete "${words[@]:__git_cmd_idx+1:cword-__git_cmd_idx}" 2>/dev/null) || return
  mapfile -t COMPREPLY < <(compgen -W "$(grep -v '^@hosts$' <<<"$out" | cut -f1)" -- "$cur")
  if grep -qx @hosts <<<"$out"; then
    # known_hosts -a: include the Host aliases in ssh config, as ssh's completion does
    _comp_compgen -a known_hosts -a -- "$cur"
  fi
}
