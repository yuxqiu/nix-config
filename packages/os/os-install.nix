# os-install <host> <[user@]address> [--keep-state] [nixos-anywhere flags...]
#
# Installs this flake's NixOS host on a remote machine with nixos-anywhere,
# which wipes it. Run from the flake root. The address must be a public IP of
# the machine (or a name resolving only to public IPs): the installer keeps
# only the machine's own network, so any other address is refused.
# Everything handed to the new system is prepared in a private directory on a
# tmpfs (/dev/shm) and is gone when the command exits.
#
# By default the host's age key is made here, granted access to the host's
# secrets, and copied onto the new system with --extra-files at the host's
# `sops.age.keyFile` (under `persistence.storage` on a host with an
# ephemeral root, where that directory is kept), so the host decrypts its
# secrets on first boot. A reinstall replaces the host's previous key. If the
# install fails, .sops.yaml and the secrets file are restored. It stops
# before wiping if the secrets file lacks a secret the host needs before users
# exist (a password hash), since that user would get no password.
#
# With --keep-state (a host with an ephemeral root, reinstalled from the machine
# it is replacing), the state the new system keeps is first copied from the
# running machine: every path in the host's `persistence.keptPaths` (the age
# key's directory among them), as one tar archive that keeps numeric owners,
# modes, ACLs and extended attributes. The key is reused (it must already have access), so
# .sops.yaml does not change. nixos-anywhere then runs without its reboot,
# the archive is unpacked as root into the new persistent filesystem, and the
# machine reboots. It stops before wiping if a kept path or the key is
# missing on the running machine.
{
  lib,
  callPackage,
  writeShellApplication,
  age,
  coreutils,
  gawk,
  getent,
  gnugrep,
  gnutar,
  grepcidr,
  jq,
  nixos-anywhere,
  openssh,
  sops-tools,
  yq-go,
}:
let
  nonPublic = import ../../lib/non-public-addresses.nix;
  nonPublicRanges = lib.concatStringsSep " " (nonPublic.ipv4 ++ nonPublic.ipv6);
in
callPackage ../../lib/completion { } (writeShellApplication {
  name = "os-install";
  # The commands run on the target over ssh are built here on purpose, with
  # every value quoted by `printf %q`.
  excludeShellChecks = [ "SC2029" ];
  runtimeInputs = [
    age
    coreutils
    gawk
    getent
    gnugrep
    gnutar
    grepcidr
    jq
    nixos-anywhere
    openssh
    sops-tools
    yq-go
  ];
  text =
    builtins.readFile ./_lib/host.sh
    + builtins.readFile ./_lib/complete.sh
    + ''
      # `os-install __complete WORD...` (lib/completion/completion.zsh): the host, the
      # target from ssh's hosts, then --keep-state until it is given.
      if [ "''${1-}" = __complete ]; then
        shift
        case $# in
          1) complete_flake_hosts ;;
          2) echo @hosts ;;
          *)
            [[ " ''${*:3:$#-3} " == *" --keep-state "* ]] ||
              printf '%s\t%s\n' --keep-state "copy the kept state from the running machine first"
            ;;
        esac
        exit 0
      fi

      if [ $# -lt 2 ] || [[ "$1" == -* ]] || [[ "$2" == -* ]]; then
        echo "Usage: os-install <host> <[user@]address> [--keep-state] [nixos-anywhere flags...]" >&2
        echo "Example: os-install dracaena root@<ip>" >&2
        exit 1
      fi
      host="$1"
      target="$2"
      shift 2
      keep_state=""
      flags=()
      for arg in "$@"; do
        case "$arg" in
          --keep-state) keep_state=1 ;;
          *) flags+=("$arg") ;;
        esac
      done
      if [ -n "$keep_state" ]; then
        for arg in "''${flags[@]}"; do
          case "$arg" in
            --phases*) echo "--keep-state sets nixos-anywhere's --phases itself" >&2; exit 1 ;;
          esac
        done
      fi

      # nixos-anywhere kexecs into its installer, which keeps only the
      # machine's own network: no VPN, nothing reached through a jump host. So
      # the target has to be a public address of the machine itself. Resolve it
      # as ssh would (aliases, HostName), then require every address it
      # resolves to to be outside lib/non-public-addresses.nix.
      # grepcidr exits 1 both for no match and for a pattern it rejects, so
      # anything it prints on stderr is a failure.
      is_public_address() {
        local status=0 err
        err="$(grepcidr -s -x -e ${lib.escapeShellArg nonPublicRanges} 2>&1 >/dev/null <<<"$1")" || status=$?
        [ -z "$err" ] || die "grepcidr could not check $1: $err"
        case $status in
          0) return 1 ;;
          1) return 0 ;;
          *) die "grepcidr could not check $1 (exit $status)" ;;
        esac
      }
      # awk reads to the end: leaving early could stop ssh with SIGPIPE.
      ssh_host="$(ssh -G "$target" | awk '$1 == "hostname" { print $2 }')"
      [ -n "$ssh_host" ] || die "could not resolve $target with ssh -G"
      mapfile -t addresses < <(getent ahosts "$ssh_host" | awk '{ print $1 }' | sort -u)
      [ "''${#addresses[@]}" -gt 0 ] || die "$target goes to $ssh_host, which does not resolve"
      for address in "''${addresses[@]}"; do
        is_public_address "$address" ||
          die "$target goes to $ssh_host ($address), not a public address; the installer nixos-anywhere boots into has only the machine's own network, so use the machine's public IP"
      done

      # Checked before nixos-anywhere wipes the target, not after.
      host_files "$host"
      load_host_facts "$host"
      require_user_secrets
      # A system that fails to evaluate fails here rather than after
      # nixos-anywhere has wiped the target. Without the hardware file it is
      # generated on the target first, so the system can only be evaluated then.
      if [ -e "$hardware" ]; then
        nix eval --raw ".#nixosConfigurations.$host.config.system.build.toplevel.drvPath" >/dev/null
      fi

      # tmpfs, so the private key and kept state never touch this machine's disk.
      work="$(mktemp -d -p /dev/shm os-install.XXXXXXXX)"
      installed=""
      wiping=""
      cleanup() {
        # Once nixos-anywhere has started, the target may be wiped: the copy of
        # its kept state is then the only one, so keep it rather than delete it.
        if [ -z "$installed" ] && [ -n "$wiping" ] && [ -f "$work/state.tar" ]; then
          kept_archive="$(mktemp -p /dev/shm "os-install-$host-state.XXXXXXXX.tar")"
          mv "$work/state.tar" "$kept_archive"
          chmod 600 "$kept_archive"
          echo "Install did not finish and $target may be wiped. Its kept state is in $kept_archive;" >&2
          echo "once the new system is installed and mounted at /mnt, restore it with:" >&2
          echo "  ssh $target \"tar -C /mnt$storage --numeric-owner --same-owner --xattrs --acls -xpf -\" < $kept_archive" >&2
        fi
        [ -n "$installed" ] || restore_sops_files "$work" Install
        rm -rf "$work"
      }
      trap cleanup EXIT

      if [ -n "$keep_state" ]; then
        [ -n "$storage" ] || die "--keep-state needs a host with an ephemeral root (persistence.storage)"
        mapfile -t kept < <(jq -r '.keptPaths[]' <<<"$facts")
        [ "''${#kept[@]}" -gt 0 ] || die "$host keeps no paths"

        # Read from the storage itself when the machine already has it: a kept
        # path can be a link into it (SSH host keys, modules/services/sshd.nix),
        # and the archive would hold the link instead of the file.
        quoted_storage="$(printf '%q' "$storage")"
        source="$(ssh "$target" "if mountpoint -q $quoted_storage; then echo $quoted_storage; else echo /; fi")" ||
          die "could not reach $target"
        quoted="$(printf '%q ' "''${kept[@]}")"
        missing="$(ssh "$target" "cd $(printf '%q' "$source") && for p in $quoted; do [ -e \".\$p\" ] || [ -L \".\$p\" ] || echo \"\$p\"; done")" ||
          die "could not reach $target"
        [ -z "$missing" ] || die "kept paths missing on $target in $source (create them there or drop them from the config):
      $missing"
        # The key's directory is kept.
        ssh "$target" "test -s $(printf '%q' "$source$key_file")" || die "no age key on $target at $source$key_file"

        # Member names are relative to $source, and unpack relative to the
        # new storage.
        members=()
        for p in "''${kept[@]}"; do members+=("''${p#/}"); done
        # The machine keeps running while this is read. GNU tar exits 1 when a
        # file changes as it reads it: fine for live logs (journald rotates a
        # damaged journal file), not for keys or service state, so anything
        # else that changed stops here. 2 or more is a fatal tar error.
        status=0
        ssh "$target" "tar -C $(printf '%q' "$source") --numeric-owner --xattrs --acls -cpf - -- $(printf '%q ' "''${members[@]}")" > "$work/state.tar" 2> "$work/tar.err" ||
          status=$?
        changed="$(sed -n 's/^tar: \(.*\): file changed as we read it$/\1/p' "$work/tar.err")"
        if [ "$status" -eq 1 ] && [ -n "$changed" ] && ! grep -qv '^var/log/' <<<"$changed" && [ "$(grep -vc 'file changed as we read it' "$work/tar.err")" -eq 0 ]; then
          echo "Logs changed while being copied (kept as read): $(tr '\n' ' ' <<<"$changed")"
        elif [ "$status" -ne 0 ]; then
          cat "$work/tar.err" >&2
          die "could not copy the kept state from $target (files other than logs changed, or tar failed; nothing was wiped)"
        fi
        install -d -m 700 "$work/key"
        tar -C "$work/key" -xf "$work/state.tar" "''${key_file#/}"
        recipient="$(age-keygen -y "$work/key/''${key_file#/}")"
        key_has_access "$recipient" || die "the kept key on $target has no access to $secrets; grant it with sops-update-key first"
        echo "Copied $(du -h "$work/state.tar" | cut -f1) of kept state from $target; reusing its age key."
        anywhere=(--phases "kexec,disko,install")
      else
        root="$work/root"
        # nixos-anywhere unpacks these under the new system's /, which is wiped
        # at boot on a host with an ephemeral root; the key's directory is kept, so
        # it goes on the storage.
        key="$root$storage$key_file"
        # sops-update-key reads the recipient from the key's .pub.
        make_key "$key"

        # A reinstall wipes the machine and its old key.
        grant_new_host_key "$work" "$key"
        anywhere=(--extra-files "$root")
      fi

      generate=()
      if [ ! -e "$hardware" ]; then
        generate=(--generate-hardware-config nixos-generate-config "$hardware")
      fi

      wiping=1
      nixos-anywhere "''${generate[@]}" "''${anywhere[@]}" --flake ".#$host" --target-host "$target" "''${flags[@]}"

      if [ -n "$keep_state" ]; then
        # The machine is still in nixos-anywhere's installer with the new system
        # mounted at /mnt; unpack as root so owners and modes come back as they
        # were, then reboot into it.
        ssh "$target" "tar -C $(printf '%q' "/mnt$storage") --numeric-owner --same-owner --xattrs --acls -xpf -" < "$work/state.tar" ||
          die "could not unpack the kept state on $target; it is still in the installer, nothing rebooted"
        # systemd unmounts everything itself; `umount -R /mnt` fails when /mnt
        # is not a mount point itself, as with root on tmpfs.
        ssh "$target" "systemctl reboot" || true
      fi
      installed=1

      # The installed system has a new SSH host key, unless the old ones were
      # kept.
      address="''${target#*@}"
      known_hosts="$(known_hosts_file "$address")"
      if [ -f "$known_hosts" ] && ! { [ -n "$keep_state" ] && printf '%s\n' "''${kept[@]}" | grep -q '^/etc/ssh/ssh_host_'; }; then
        ssh-keygen -f "$known_hosts" -R "$address" >/dev/null
      fi

      echo
      if [ -n "$keep_state" ]; then
        echo "Installed $host with its kept state and age key; .sops.yaml is unchanged."
      else
        echo "Installed $host; its age key is on the new system and can read $secrets."
        echo "Commit .sops.yaml and $secrets."
      fi
    '';
})
