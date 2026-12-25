# ficus's microSD card, as `disko.devices`: the FAT partition the Pi firmware
# boots from, mounted at /boot, and one btrfs partition holding the store and
# the kept state (`storage`) as separate subvolumes. `firmware` is a
# directory (Pi firmware, config.txt, U-Boot) copied to /boot when the card
# is formatted; the boot loader adds the extlinux menu and the kernels
# (boot.nix). disko.nix uses it for the host; os-flash formats a card with it.
{
  device,
  storage,
  firmware,
}:
let
  waitForPartition = import ../../../lib/disko-wait-for-partition.nix;
in
{
  disk.sd = {
    inherit device;
    type = "disk";
    content = {
      type = "gpt";
      # MBR slot 1 is the FAT partition, slot 2 the GPT's 0xEE entry
      # (`sgdisk -h 1:EE`); disko then sets the type and active flag of slot 1.
      # disko's default (true, 0xEE first) writes `sgdisk -h 1"<device>"`
      # with no space, which fails, and its later sfdisk steps then retype
      # the protective 0xEE entry, so the disk reads as one MBR partition
      # (lib/types/gpt.nix, also on upstream master). disko's
      # example/hybrid-mbr.nix uses false.
      efiGptPartitionFirst = false;
      partitions = {
        boot = {
          # First, so it is partition 1 of the hybrid MBR below.
          priority = 1;
          # Holds about nine kernels: each takes ~100 MB (the 71 MB 6.18 Image,
          # its initrd and the Pi 4 device tree). disko.nix sets how many
          # generations the boot menu keeps.
          size = "1G";
          # Microsoft basic data: a plain FAT partition.
          type = "0700";
          # Bit 2, legacy BIOS bootable: U-Boot's distro boot scans the
          # partitions with it for extlinux.conf (doc/develop/distro.rst).
          attributes = [ 2 ];
          # Pi 4 boot EEPROMs older than the 2020-09-03 release read only an
          # MBR; later ones also read GPT (rpi-eeprom
          # firmware-2711/release-notes.md, 2020-09-14: "Add support GPT and
          # Hybrid MBR partition tables"). A hybrid MBR lists this partition
          # there as FAT32 (LBA), active, next to the GPT, so either boots.
          hybrid = {
            mbrPartitionType = "0x0c";
            mbrBootableFlag = true;
          };
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            # Only root reads the kernels and the boot menu.
            mountOptions = [ "umask=0077" ];
            preCreateHook = waitForPartition;
            # Copies the firmware whenever disko mounts the card (os-flash
            # does it once, when it formats); the running system never
            # updates it, like the SD image's (the Pi 4's boot EEPROM is
            # separate). The target comes from the mount table, not from
            # `disko.rootMountPoint`: disko-install renders the hooks with the
            # default root (/mnt) and reuses them under its own root
            # (install-cli.nix, `modifiedDisks`). `$device` is set by disko.
            postMountHook = ''
              mapfile -t targets < <(findmnt -rn -o TARGET --source "$device")
              if [ "''${#targets[@]}" -ne 1 ]; then
                echo "firmware copy: $device is mounted at ''${#targets[@]} places, expected 1" >&2
                exit 1
              fi
              cp -r ${firmware}/. "''${targets[0]}/"
            '';
          };
        };
        root = {
          size = "100%";
          content = {
            type = "btrfs";
            preCreateHook = waitForPartition;
            subvolumes = {
              "@nix" = {
                mountpoint = "/nix";
                mountOptions = [
                  "compress=zstd"
                  "noatime"
                ];
              };
              "@persist" = {
                mountpoint = storage;
                mountOptions = [
                  "compress=zstd"
                  "noatime"
                ];
              };
            };
          };
        };
      };
    };
  };
  # / is a tmpfs, as at boot (where nixos.ephemeral-root defines it, with
  # mkForce over this entry). Listed so that disko mounts it at the install
  # root before the card: what the install writes outside the card goes
  # into that tmpfs, and disko-install's closing `umount -R` takes it down
  # with the card. disko unmounts whatever was mounted there before it
  # wipes the disk, so the install root cannot be prepared outside disko.
  nodev."/" = {
    fsType = "tmpfs";
    mountOptions = [
      "defaults"
      "mode=755"
    ];
  };
}
