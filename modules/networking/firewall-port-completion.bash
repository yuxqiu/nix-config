# bash completion for firewall-port: the candidates come from
# `firewall-port __complete` (firewall.nix); this only hands them to bash.
_firewall_port() {
  local cur=${COMP_WORDS[COMP_CWORD]} out
  out=$(firewall-port __complete "${COMP_WORDS[@]:1:COMP_CWORD}" 2>/dev/null) || return
  mapfile -t COMPREPLY < <(compgen -W "$(cut -f1 <<<"$out")" -- "$cur")
}
complete -F _firewall_port firewall-port
