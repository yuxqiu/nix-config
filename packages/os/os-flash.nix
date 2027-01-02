# os-flash <host> <disk>
#
# Writes this flake's NixOS host, ready to boot, onto a removable disk
# attached to this machine (a USB stick, or an SD card in a reader), which
# is wiped. Run from the flake root, as a user who can sudo. For a machine
# whose disk can be moved here, such as a Raspberry Pi's card.
#
# The host needs a disko layout with one disk; disko-install formats the
# given device with it and installs the system with nixos-install, boot
# loader included. The host's age key is made on a tmpfs (/dev/shm), granted
# access to the host's secrets (in place of a previous key, as on a
# reinstall) before the system is built, and copied onto the disk at the
# host's `sops.age.keyFile` (under `persistence.storage` on a host with an
# ephemeral root, where that directory is kept), so the host decrypts its
# secrets on first boot. If the flash fails, .sops.yaml and the secrets file
# are restored. It stops before changing anything if the secrets file lacks
# a secret the host needs before users exist (a password hash).
#
# A host of another architecture needs this machine to run its programs in a
# chroot (nixos-install runs the boot loader install inside the new root):
# binfmt_misc emulation registered with the F flag
# (`boot.binfmt.preferStaticEmulators`).
{
  callPackage,
  writeShellApplication,
  age,
  coreutils,
  disko,
  gawk,
  git,
  gnugrep,
  jq,
  openssh,
  sops-tools,
  stdenv,
  util-linux,
  yq-go,
}:
callPackage ../../lib/completion { } (writeShellApplication {
  name = "os-flash";
  runtimeInputs = [
    age
    coreutils
    gawk
    git
    gnugrep
    jq
    openssh
    sops-tools
    util-linux
    yq-go
  ];
  text =
    builtins.readFile ./_lib/host.sh
    + builtins.readFile ./_lib/complete.sh
    + ''
      # A disk os-flash may write: a whole disk, attached over USB or an
      # SD/MMC card slot (the kernel's mmcblkN; its eMMC boot areas
      # mmcblkNbootM are not offered). Prints nothing for any other.
      removable_disk() {
        local name tran
        name="$(lsblk -dno KNAME "$1")"
        tran="$(lsblk -dno TRAN "$1")"
        [ "$(lsblk -dno TYPE "$1")" = disk ] || return 1
        [ "$tran" = usb ] || [[ $name =~ ^mmcblk[0-9]+$ ]]
      }

      # `os-flash __complete WORD...` (lib/completion/completion.zsh): the
      # host, then a removable disk with its size and model.
      if [ "''${1-}" = __complete ]; then
        shift
        case $# in
          1) complete_flake_hosts ;;
          2)
            while read -r path; do
              removable_disk "$path" &&
                printf '%s\t%s\n' "$path" "$(lsblk -dno SIZE,MODEL "$path" | awk '{ $1 = $1; print }')"
            done < <(lsblk -dnpo PATH)
            ;;
        esac
        exit 0
      fi

      if [ $# -ne 2 ] || [[ "$1" == -* ]] || [[ "$2" == -* ]]; then
        echo "Usage: os-flash <host> <disk>" >&2
        echo "Example: os-flash ficus /dev/sdb" >&2
        exit 1
      fi
      host="$1"

      # Everything is checked before anything changes.
      host_files "$host"
      load_host_facts "$host"
      mapfile -t disk_names < <(jq -r '.diskoDisks[]' <<<"$facts")
      [ "''${#disk_names[@]}" -eq 1 ] ||
        die "$host's disko layout must describe exactly one disk to flash, not ''${#disk_names[@]} (''${disk_names[*]})"
      disk_name="''${disk_names[0]}"
      require_user_secrets

      system="$(jq -r .system <<<"$facts")"
      # os-flash is built for the machine it runs on (modules/nix/os.nix).
      here=${stdenv.hostPlatform.system}
      if [ "$system" != "$here" ]; then
        registration="/proc/sys/fs/binfmt_misc/$system"
        if ! [ -r "$registration" ] || ! grep -qx enabled "$registration"; then
          die "$host is $system; this $here machine has no binfmt_misc emulation for it (boot.binfmt.emulatedSystems)"
        fi
        grep -q '^flags: .*F' "$registration" ||
          die "$host is $system; its emulation here is not registered with the F flag, so it cannot run inside the new root (set boot.binfmt.preferStaticEmulators = true)"
      fi

      # A /dev/disk/by-id link works too.
      device="$(realpath -e "$2")" || die "$2 does not exist"
      [ -b "$device" ] || die "$device is not a block device"
      [ "$(lsblk -dno TYPE "$device")" = disk ] || die "$device is not a whole disk; give the disk, not a partition"
      removable_disk "$device" || die "$device is neither a USB disk nor an SD/MMC card"
      mounted="$(lsblk -nro MOUNTPOINTS "$device" | sed '/^$/d' | tr '\n' ' ')"
      [ -z "$mounted" ] || die "$device has mounted filesystems or swap ($mounted); unmount them first"
      held="$(lsblk -nro KNAME "$device" | while read -r part; do ls "/sys/class/block/$part/holders"; done)"
      [ -z "$held" ] || die "$device is in use by $held (an open encrypted volume, RAID or LVM); close it first"

      # A system that fails to evaluate fails here, before the key is made.
      nix eval --raw ".#nixosConfigurations.$host.config.system.build.toplevel.drvPath" >/dev/null

      lsblk -o NAME,MODEL,SIZE,TRAN,FSTYPE,LABEL "$device" >&2
      echo >&2
      echo "This writes $host onto $device. Everything on $device is lost." >&2
      name="''${device##*/}"
      printf 'Type %s to continue: ' "$name" >&2
      read -r answer || die "no answer; nothing changed"
      [ "$answer" = "$name" ] || die "the answer was not $name; nothing changed"

      # tmpfs, so the private key never touches this machine's disk. Only
      # this user can enter it; make_key writes the key as root, so the copy
      # on the new disk is root's.
      work="$(mktemp -d -p /dev/shm os-flash.XXXXXXXX)"
      # The new system's / during the install: disko mounts the host's /
      # there (from its layout) and the disk below it; disko-install
      # unmounts them all and removes the directory. Not under $work: Nix
      # refuses a store whose parent directories others cannot read.
      root="$(mktemp -d -p /dev/shm os-flash-root.XXXXXXXX)"
      chmod 755 "$root"
      flashed=""
      cleanup() {
        [ -n "$flashed" ] || restore_sops_files "$work" Flash
        # The key first: nothing is ever mounted under $work.
        sudo rm -rf "$work"
        # After a failed install: what is still mounted at or below $root,
        # deepest first. A mount that will not come off is reported, and
        # --one-file-system keeps rm off it.
        findmnt -rn -o TARGET \
          | awk -v r="$root" '$0 == r || index($0, r "/") == 1' \
          | sort -r \
          | while read -r mount; do
            sudo umount "$mount" || echo "could not unmount $mount; unmount it by hand" >&2
          done
        sudo rm -rf --one-file-system "$root"
      }
      trap cleanup EXIT

      key_dir="$(dirname "$key_file")"
      key="$work/root$storage$key_file"
      make_key "$key" sudo
      # Before the build: the re-encrypted secrets file is part of the system.
      grant_new_host_key "$work" "$key"

      # The flake with every locked input, private ones included, fetched as
      # this user and copied to the store; root's disko-install then
      # evaluates that copy and fetches nothing.
      flake="$(nix flake archive --json . | jq -r .path)"
      sudo ${disko}/bin/disko-install \
        --flake "path:$flake#$host" \
        --disk "$disk_name" "$device" \
        --mount-point "$root" \
        --extra-files "$work/root$storage$key_dir" "$storage$key_dir"
      flashed=1

      echo
      echo "Flashed $host onto $device; its age key is on the disk and can read $secrets."
      echo "Commit .sops.yaml and $secrets, then boot the disk in its machine."
      echo "The host has new SSH host keys: if ssh knew it before, remove the old one with ssh-keygen -f $(known_hosts_file "$host") -R <name>."
    '';
})
