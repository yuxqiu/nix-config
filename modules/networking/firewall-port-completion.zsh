#compdef firewall-port
# zsh completion for firewall-port: the candidates come from
# `firewall-port __complete` (firewall.nix); this only hands them to zsh.

local -a lines candidates
local line
lines=("${(@f)$(firewall-port __complete "${(@)words[2,CURRENT]}" 2>/dev/null)}")
for line in $lines; do
  [[ -n $line ]] || continue
  # _describe reads value:description; a colon in the value is escaped.
  candidates+=("${${line%%$'\t'*}//:/\\:}:${line#*$'\t'}")
done
(( $#candidates )) && _describe -t firewall-port firewall-port candidates
