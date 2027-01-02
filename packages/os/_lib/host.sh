# Shared by the os-* tools that give a host its age key (make_key,
# grant_host_key), prepended to each script's text.
# Run from the flake root; `nix` comes from PATH, the system's Nix, matching
# its daemon. Needs jq, yq (yq-go), grep, age and sops-update-key on PATH;
# known_hosts_file also ssh and awk.

die() {
  echo "${0##*/}: $*" >&2
  exit 1
}

# Sets the host's files in this flake (dir, secrets, hardware) and stops if
# the host directory, its secrets file or .sops.yaml is missing. The paths are
# the ones flake/nixos.nix (hostFile) reads for every host.
host_files() {
  dir="profiles/hosts/$1"
  secrets="$dir/secrets/$1.yaml"
  # import-tree skips paths containing "/_", so the raw NixOS module that
  # nixos-generate-config writes doesn't break the flake;
  # flake/nixos.nix imports it into the host.
  # shellcheck disable=SC2034 # not every tool that includes this file reads it
  hardware="$dir/_hardware-configuration.nix"
  [ -d "$dir" ] || die "no $dir; run from the flake root after creating the host"
  [ -f "$secrets" ] || die "no $secrets; create it with: sops-update admin $secrets"
  [ -f .sops.yaml ] || die "no .sops.yaml; run from the flake root"
}

# Evaluates the host's `hostFacts` (modules/base/nixos/host-facts.nix) once
# into `facts`, and sets key_file and storage (empty without an ephemeral root).
load_host_facts() {
  facts="$(nix --extra-experimental-features 'nix-command flakes' eval --json ".#nixosConfigurations.$1.config.hostFacts")" ||
    die "could not evaluate $1 (error above)"
  key_file="$(jq -r .keyFile <<<"$facts")"
  storage="$(jq -r '.storage.mountPoint // ""' <<<"$facts")"
  case "$key_file" in
    /*) ;;
    *) die "unexpected sops.age.keyFile for $1: '$key_file'" ;;
  esac
}

# Prints the secrets the host needs before users exist that $secrets lacks,
# one per line.
missing_user_secrets() {
  local name
  while IFS= read -r name; do
    NAME="$name" yq -e 'has(strenv(NAME))' "$secrets" >/dev/null || echo "$name"
  done < <(jq -r '.secretsNeededForUsers[]' <<<"$facts")
}

# Whether the age recipient $1 is named in .sops.yaml, so sops-update-key
# has granted it access.
key_has_access() {
  grep -Fq "$1" .sops.yaml
}

# grant_host_key <key>: gives the host key <key> (read from <key>.pub) access
# to $secrets. A file the admin key alone can read has no host key yet; any
# other already names the host's previous key, which a host with a new key no
# longer holds, so the new key takes its place and access.
grant_host_key() {
  if [ "$(yq '.sops.age | length' "$secrets")" -gt 1 ]; then
    sops-update-key replace admin "$1" "$secrets"
  else
    sops-update-key add admin "$1" "$secrets"
  fi
}

# The file ssh keeps the keys of host $1 in (ssh_config(5), UserKnownHostsFile;
# its first one).
known_hosts_file() {
  ssh -G "$1" | awk '$1 == "userknownhostsfile" { print $2 }'
}

# write_key_pub <key> [command prefix...]: writes <key>.pub, the key's
# recipient, readable by everyone. The prefix (e.g. sudo) runs each step; the
# sops module writes the same file on activation.
write_key_pub() {
  local key="$1"
  shift
  # The inner script expands its own arguments.
  # shellcheck disable=SC2016
  "$@" sh -c '"$1" -y "$2" > "$2.pub" && chmod 644 "$2.pub"' sh "$(command -v age-keygen)" "$key"
}

# make_key <key> [command prefix...]: makes a post-quantum age key, readable
# only by its owner, and its .pub.
make_key() {
  local key="$1"
  shift
  "$@" install -d -m 755 "$(dirname "$key")"
  # age-keygen prints the public key on stderr.
  # shellcheck disable=SC2016
  "$@" sh -c 'umask 077 && "$1" -pq -o "$2" 2>/dev/null' sh "$(command -v age-keygen)" "$key"
  write_key_pub "$key" "$@"
}

# require_user_secrets: stops if $secrets lacks a secret the host needs
# before users exist (missing_user_secrets).
require_user_secrets() {
  local missing_secrets
  mapfile -t missing_secrets < <(missing_user_secrets)
  [ "${#missing_secrets[@]}" -eq 0 ] ||
    die "$secrets lacks secrets $host needs before users exist, so those users would have no password: ${missing_secrets[*]}; add them with: sops-update admin $secrets"
}

# grant_new_host_key <work> <key>: gives the new host key <key> access to
# $secrets, after copying .sops.yaml and $secrets to <work>/backup for
# restore_sops_files.
grant_new_host_key() {
  install -d -m 700 "$1/backup"
  cp .sops.yaml "$1/backup/.sops.yaml"
  cp "$secrets" "$1/backup/secrets.yaml"
  grant_host_key "$2"
}

# restore_sops_files <work> <what>: puts back the files grant_new_host_key
# copied to <work>/backup, if it ran; <what> names the step that did not
# finish.
restore_sops_files() {
  [ -f "$1/backup/.sops.yaml" ] || return 0
  cp "$1/backup/.sops.yaml" .sops.yaml
  cp "$1/backup/secrets.yaml" "$secrets"
  echo "$2 did not finish; restored .sops.yaml and $secrets" >&2
}
