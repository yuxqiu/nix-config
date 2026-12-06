# VM test: disko formats partitions only after udev has created their
# /dev/disk/by-partlabel links. Each filesystem's preCreateHook runs
# `udevadm wait "$device"`, which returns once the link exists and udevd has
# initialized it. The test lays out an empty disk with dracaena's layout
# (profiles/hosts/dracaena/_disko-layout.nix: ESP plus btrfs with @nix and
# @persist) and checks that the waits ran on the label paths, mkfs succeeded,
# and both are mounted by label.
{
  pkgs,
  disko,
}:
let
  scripts =
    (pkgs.nixos {
      imports = [ disko ];
      disko.devices = import ../profiles/hosts/dracaena/_disko-layout.nix {
        device = "/dev/vdb";
        storage = "/persist";
      };
      boot.loader.grub.enable = false;
      fileSystems."/" = {
        device = "none";
        fsType = "tmpfs";
      };
      # A throwaway test VM has no state to migrate, so it follows the
      # current release.
      system.stateVersion = pkgs.lib.trivial.release;
    }).config.system.build;
in
pkgs.testers.runNixOSTest {
  name = "disko-wait";
  globalTimeout = 300;

  nodes.machine = {
    virtualisation.emptyDiskImages = [ 1024 ];
    environment.systemPackages = [ pkgs.btrfs-progs ];
  };

  testScript = ''
    machine.wait_for_unit("multi-user.target")

    with subtest("each partition is formatted after its label link exists"):
        out = machine.succeed("${scripts.formatScript} 2>&1")
        assert "waited for /dev/disk/by-partlabel/disk-main-ESP" in out, out
        assert "waited for /dev/disk/by-partlabel/disk-main-root" in out, out
        machine.succeed("blkid -o value -s TYPE /dev/disk/by-partlabel/disk-main-ESP | grep -x vfat")
        machine.succeed("blkid -o value -s TYPE /dev/disk/by-partlabel/disk-main-root | grep -x btrfs")

    with subtest("the layout mounts by label"):
        machine.succeed("${scripts.mountScript}")
        machine.succeed("findmnt -n -o FSTYPE /mnt/boot | grep -x vfat")
        machine.succeed("findmnt -n -o FSTYPE,FSROOT /mnt/nix | grep -x 'btrfs /@nix'")
        machine.succeed("findmnt -n -o FSTYPE,FSROOT /mnt/persist | grep -x 'btrfs /@persist'")
  '';
}
