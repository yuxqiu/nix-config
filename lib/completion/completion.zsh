# zsh completion for a tool that answers `<tool> __complete WORD...`;
# completion.nix adds the `#compdef <tool>` line above. WORD... are the words
# after the tool's name, the last one being typed. The tool prints one
# candidate per line as value TAB description, `@hosts` to add ssh hosts
# ([user@]host), `@files` to add files and `@dirs` to add directories; this
# only hands them to zsh.

local -a lines candidates
local line ret=1 hosts=0 files=0 dirs=0
lines=("${(@f)$($service __complete "${(@)words[2,CURRENT]}" 2>/dev/null)}")
for line in $lines; do
  case $line in
    '') ;;
    @hosts) hosts=1 ;;
    @files) files=1 ;;
    @dirs) dirs=1 ;;
    # _describe reads value:description; a colon in the value is escaped.
    *) candidates+=("${${line%%$'\t'*}//:/\\:}:${line#*$'\t'}") ;;
  esac
done
(( $#candidates )) && _describe -t values $service candidates && ret=0
(( files )) && _files && ret=0
(( dirs )) && _files -/ && ret=0
if (( hosts )); then
  # A typed user@ stays; the host after it is completed.
  compset -P '*@'
  _hosts && ret=0
fi
return ret
