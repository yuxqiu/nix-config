# bash completion for a tool that answers `<tool> __complete WORD...`;
# default.nix adds the `complete -F` line for the tool below. WORD... are
# the words after the tool's name, the last one being typed. The tool prints
# one candidate per line as value TAB description, `@hosts` to add ssh hosts
# ([user@]host), `@files` to add files and `@dirs` to add directories; this
# only hands them to bash.
# bash passes the tool's name as $1.
_complete_with_tool() {
  local cur prev words cword comp_args out candidate
  # A `host:/path` is one word to the tool, although bash splits at the colon.
  _comp_initialize -n : -- "$@" || return
  out=$("$1" __complete "${words[@]:1:cword}" 2>/dev/null) || return
  COMPREPLY=()
  # Not `compgen -W`, which expands $(...) in the candidates.
  while IFS=$'\t' read -r candidate _; do
    [[ -n $candidate && $candidate == "$cur"* ]] && COMPREPLY+=("$candidate")
  done < <(grep -v '^@' <<<"$out")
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
  _comp_ltrim_colon_completions "$cur"
}
