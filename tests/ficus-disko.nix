# VM test: ficus's card layout (profiles/hosts/ficus/_disko-layout.nix) on an
# empty disk, with its scripts made the way disko-install makes them. The
# check is the partition table the Pi boots from: a GPT whose MBR is a hybrid
# one, FAT partition 1 in slot 1 as type 0x0c and active, the GPT's 0xEE
# entry in slot 2. Then that blkid still reads the disk as GPT (so the
# by-partlabel links exist), every format step ran after its wait, the
# filesystems mount by label under a tmpfs /, and the firmware is copied to
# the card's /boot.
{
  pkgs,
  disko,
}:
let
  inherit (pkgs) lib;
  installRoot = "/run/card";
  firmware = pkgs.writeTextDir "start4.elf" "test firmware\n";
  system = pkgs.nixos {
    imports = [ disko ];
    disko.devices = import ../profiles/hosts/ficus/_disko-layout.nix {
      device = "/dev/vdb";
      storage = "/persist";
      inherit firmware;
    };
    boot.loader.grub.enable = false;
    fileSystems."/" = {
      device = "none";
      fsType = "tmpfs";
    };
    # A throwaway test VM has no state to migrate, so it follows the
    # current release.
    system.stateVersion = lib.trivial.release;
  };
  # As os-flash's disko-install makes them: the host's disks, evaluated with
  # the default root, set again under --mount-point (install-cli.nix,
  # `diskoSystem`), and the scripts built with the given pkgs (the patch in
  # flake/packages.nix; here the test machine's, which runs them).
  scripts =
    (system.extendModules {
      modules = [
        {
          disko.rootMountPoint = installRoot;
          disko.devices.disk = lib.mkVMOverride (
            lib.filterAttrsRecursive (n: _: !lib.hasPrefix "_" n) system.config.disko.devices.disk
          );
        }
      ];
    }).config.disko.devices._scripts
      { inherit pkgs; };
in
pkgs.testers.runNixOSTest {
  name = "ficus-disko";
  globalTimeout = 300;

  nodes.machine = {
    virtualisation.emptyDiskImages = [ 2048 ];
    environment.systemPackages = [
      pkgs.btrfs-progs
      pkgs.gptfdisk
    ];
  };

  testScript = ''
    machine.wait_for_unit("multi-user.target")

    with subtest("formatting succeeds, each step after its label link exists"):
        out = machine.succeed("${scripts.formatScript} 2>&1")
        assert "waited for /dev/disk/by-partlabel/disk-sd-boot" in out, out
        assert "waited for /dev/disk/by-partlabel/disk-sd-root" in out, out

    with subtest("hybrid MBR: slot 1 FAT32 (LBA) active, slot 2 the GPT's 0xEE"):
        mbr = machine.succeed("sfdisk --label-nested dos --dump /dev/vdb")
        print(mbr)
        entries = [l for l in mbr.splitlines() if l.startswith("/dev/vdb")]
        assert len(entries) == 2, entries
        assert entries[0].startswith("/dev/vdb1 ") and "type=c" in entries[0] and "bootable" in entries[0], entries
        assert entries[1].startswith("/dev/vdb2 ") and "type=ee" in entries[1], entries
        machine.succeed("test \"$(blkid -p -o value -s PTTYPE /dev/vdb)\" = gpt")
        machine.succeed("sgdisk --verify /dev/vdb")

    with subtest("filesystems are made and mount by label"):
        machine.succeed("blkid -o value -s TYPE /dev/disk/by-partlabel/disk-sd-boot | grep -x vfat")
        machine.succeed("blkid -o value -s TYPE /dev/disk/by-partlabel/disk-sd-root | grep -x btrfs")
        machine.succeed("${scripts.mountScript}")
        machine.succeed("findmnt -n -o FSTYPE ${installRoot} | grep -x tmpfs")
        machine.succeed("findmnt -n -o FSTYPE ${installRoot}/boot | grep -x vfat")
        machine.succeed("findmnt -n -o FSTYPE,FSROOT ${installRoot}/nix | grep -x 'btrfs /@nix'")
        machine.succeed("findmnt -n -o FSTYPE,FSROOT ${installRoot}/persist | grep -x 'btrfs /@persist'")

    with subtest("the firmware is on the card's /boot, nothing under /mnt"):
        machine.succeed("cmp ${firmware}/start4.elf ${installRoot}/boot/start4.elf")
        machine.fail("test -e /mnt")
  '';
}
