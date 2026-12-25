# Shared by the os-* tools that take a host argument, prepended to each
# script's text: what their `__complete` offers for a host argument.

# complete_flake_hosts: the hosts of the flake in the current directory (the
# flake root, where the tools run), one per line as value TAB description:
# the directories under profiles/hosts/, which host_files (host.sh) also reads.
complete_flake_hosts() {
  local dir
  for dir in profiles/hosts/*/; do
    [ -d "$dir" ] || continue
    dir=${dir%/}
    printf '%s\t%s\n' "${dir##*/}" "flake host"
  done
}
