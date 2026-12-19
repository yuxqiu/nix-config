# ssh-copy-id-general passes its arguments to ssh-copy-id, so it reuses the
# function bash-completion binds to ssh-copy-id, read from `complete -p`.
if _comp_load ssh-copy-id && [[ $(complete -p ssh-copy-id) =~ -F\ ([^ ]+) ]]; then
  complete -F "${BASH_REMATCH[1]}" ssh-copy-id-general
fi
