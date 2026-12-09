# bash completion for vm-run: the candidates and what goes where come from
# `vm-run __complete` (_launcher.nix); this only hands them to bash.
_vm_run() {
  local cur=${COMP_WORDS[COMP_CWORD]} out
  out=$(vm-run __complete "${COMP_WORDS[@]:1:COMP_CWORD}" 2>/dev/null) || return
  if [[ $out == @dirs ]]; then
    compopt -o filenames
    mapfile -t COMPREPLY < <(compgen -d -- "$cur")
    return
  fi
  mapfile -t COMPREPLY < <(compgen -W "$(cut -f1 <<<"$out")" -- "$cur")
}
complete -F _vm_run vm-run
