#compdef vm-run
# zsh completion for vm-run: the candidates and what goes where come from
# `vm-run __complete` (_launcher.nix); this only hands them to zsh.

local -a lines candidates
local line
lines=("${(@f)$(vm-run __complete "${(@)words[2,CURRENT]}" 2>/dev/null)}")
if [[ ${lines[1]} == @dirs ]]; then
  _files -/
  return
fi
for line in $lines; do
  [[ -n $line ]] || continue
  # _describe reads value:description; a colon in the value is escaped.
  candidates+=("${${line%%$'\t'*}//:/\\:}:${line#*$'\t'}")
done
(( $#candidates )) && _describe -t vm-run vm-run candidates
