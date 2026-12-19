# bash completion for a tool that answers `<tool> __complete WORD...`;
# completion.nix adds the `complete -F` line for the tool below. WORD... are
# the words after the tool's name, the last one being typed. The tool prints
# one candidate per line as value TAB description, `@hosts` to add ssh hosts
# ([user@]host), `@files` to add files and `@dirs` to add directories; this
# only hands them to bash.
# bash passes the tool's name as $1.
_complete_with_tool() {
  local cur=${COMP_WORDS[COMP_CWORD]} out
  out=$("$1" __complete "${COMP_WORDS[@]:1:COMP_CWORD}" 2>/dev/null) || return
  mapfile -t COMPREPLY < <(compgen -W "$(grep -v '^@' <<<"$out" | cut -f1)" -- "$cur")
  if grep -qx @files <<<"$out"; then
    compopt -o filenames
    mapfile -t -O "${#COMPREPLY[@]}" COMPREPLY < <(compgen -f -- "$cur")
  fi
  if grep -qx @dirs <<<"$out"; then
    compopt -o filenames
    mapfile -t -O "${#COMPREPLY[@]}" COMPREPLY < <(compgen -d -- "$cur")
  fi
  if grep -qx @hosts <<<"$out"; then
    # known_hosts -a: include the Host aliases in ssh config, as ssh's
    # completion does. It does not split off a typed user@ itself: -c gives
    # it the host part and -p puts the user@ back in front.
    if [[ $cur == *@* ]]; then
      _comp_compgen -a -c "${cur#*@}" known_hosts -a -p "${cur%%@*}@"
    else
      _comp_compgen -a known_hosts -a -- "$cur"
    fi
  fi
}
