#compdef ssh-copy-id-general=ssh-copy-id
# ssh-copy-id-general passes its arguments to ssh-copy-id, so it completes as
# ssh-copy-id: the service name above makes zsh's _ssh do that.
_ssh "$@"
